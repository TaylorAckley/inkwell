// flutter_markdown_plus and flutter_math_fork still build on flutter/material.dart,
// whose ThemeData differs from material_ui's. Move to material_ui once they do.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'anchors.dart';
import 'document.dart';
import 'document_view.dart';
import 'file_channel.dart';
import 'sheets.dart';

/// The one screen: the open document, or a prompt to open one.
class ViewerPage extends StatefulWidget {
  const ViewerPage({super.key, required this.files});

  final FileChannel files;

  @override
  State<ViewerPage> createState() => _ViewerPageState();
}

class _ViewerPageState extends State<ViewerPage> {
  bool _loading = true;
  int _loads = 0;
  String? _name;
  String? _error;
  MarkdownDocument? _document;

  /// The view of [_document]; a new one for each document.
  GlobalKey<DocumentViewState> _view = GlobalKey();

  @override
  void initState() {
    super.initState();
    widget.files.listen(onLoading: _startLoading, onOpened: _show);
    _open(widget.files.initialFile, initial: true);
  }

  @override
  void dispose() {
    widget.files.dispose();
    super.dispose();
  }

  /// Returns the number of this load, which is the last one if it's still
  /// [_loads] when it's done.
  int _startLoading() {
    setState(() => _loading = true);
    return ++_loads;
  }

  /// Opens the file from [source]. Null means nothing to open: started from
  /// the launcher ([initial]) or the picker was cancelled.
  Future<void> _open(Future<OpenedFile?> Function() source, {bool initial = false}) async {
    try {
      final file = await source();
      if (!mounted) return;
      if (file != null) {
        await _show(file);
      } else if (initial) {
        setState(() => _loading = false);
      }
    } on Exception catch (e) {
      if (!mounted) return;
      const message = "Couldn't open the file.";
      debugPrint('$message $e');
      if (initial) {
        setState(() {
          _loading = false;
          _error = message;
        });
      } else {
        _snack(message);
      }
    }
  }

  Future<void> _show(OpenedFile file) async {
    // A slow load (a OneDrive download, say) that finished after a newer one.
    if (file.superseded) return;
    final load = _startLoading();
    MarkdownDocument? document;
    String? error;
    final bytes = file.bytes;
    if (file.error == 'too_large') {
      error = '${file.name} is over ${maxDocumentBytes ~/ (1024 * 1024)} MB, too big to open here.';
    } else if (file.error != null || bytes == null) {
      error = "Inkwell couldn't read ${file.name}.";
    } else {
      try {
        document = await MarkdownDocument.load(bytes);
      } on FormatException catch (e) {
        error = '${file.name}: ${e.message}';
      } catch (e) {
        // Thousands of nested quotes overflow the stack, for one.
        debugPrint("Couldn't parse ${file.name}. $e");
        error = "Inkwell couldn't show ${file.name}.";
      }
      // Another file started loading while this one was being parsed.
      if (!mounted || load != _loads) return;
    }
    // An outline or footnote sheet belongs to the document being replaced.
    Navigator.of(context).popUntil((route) => route.isFirst);
    setState(() {
      _loading = false;
      _name = file.name;
      _error = error;
      _document = document;
      _view = GlobalKey();
    });
  }

  void _pick() => _open(widget.files.pickFile);

  void _snack(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _onTapLink(String text, String? href, String title) async {
    if (href == null || href.isEmpty) return;
    if (href.startsWith('#')) {
      final fragment = href.substring(1);
      final footnotes = _document!.footnotes;
      final footnote = footnotes[fragment] ?? footnotes[decodeFragment(fragment)];
      if (footnote != null) {
        await showFootnote(context, label: text, footnote: footnote, onTapLink: _onTapLink);
      } else {
        await _view.currentState?.scrollToFragment(fragment);
      }
      return;
    }
    final uri = Uri.tryParse(href);
    if (uri == null || !const {'http', 'https', 'mailto', 'tel'}.contains(uri.scheme)) {
      _snack("Links to other files can't be opened here.");
      return;
    }
    var opened = false;
    try {
      opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } on Exception {
      opened = false;
    }
    if (!opened && mounted) _snack("Couldn't open $href");
  }

  Future<void> _openOutline() async {
    final view = _view;
    final current = view.currentState?.currentHeading() ?? -1;
    final index = await showOutline(context, headings: _document!.headings, current: current);
    // Another file may have opened while the outline was up.
    if (index != null && view == _view) await view.currentState?.scrollToHeading(index);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_name ?? 'Inkwell', overflow: TextOverflow.ellipsis),
        actions: [
          if (_document?.headings.isNotEmpty ?? false)
            IconButton(
              onPressed: _loading ? null : _openOutline,
              tooltip: 'Outline',
              icon: const Icon(Icons.toc),
            ),
          IconButton(
            onPressed: _loading ? null : _pick,
            tooltip: 'Open file',
            icon: const Icon(Icons.folder_open_outlined),
          ),
        ],
      ),
      body: _body(context),
    );
  }

  Widget _body(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    final document = _document;
    if (document == null) {
      final error = _error;
      return _Prompt(
        icon: error == null ? Icons.description_outlined : Icons.error_outline,
        title: error == null ? 'Open a Markdown file' : "Couldn't open this file",
        body: error ?? 'Use "Open with" from OneDrive, Files or an email, or pick a file here.',
        onOpen: _pick,
      );
    }
    return DocumentView(key: _view, document: document, onTapLink: _onTapLink);
  }
}

class _Prompt extends StatelessWidget {
  const _Prompt({required this.icon, required this.title, required this.body, required this.onOpen});

  final IconData icon;
  final String title;
  final String body;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: theme.colorScheme.primary),
            const SizedBox(height: 16),
            Text(title, style: theme.textTheme.titleLarge, textAlign: TextAlign.center),
            const SizedBox(height: 8),
            Text(body, style: theme.textTheme.bodyMedium, textAlign: TextAlign.center),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: onOpen,
              icon: const Icon(Icons.folder_open_outlined),
              label: const Text('Open file'),
            ),
          ],
        ),
      ),
    );
  }
}
