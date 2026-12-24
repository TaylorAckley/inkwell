// flutter_markdown_plus and flutter_math_fork still build on flutter/material.dart,
// whose ThemeData differs from material_ui's. Move to material_ui once they do.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:url_launcher/url_launcher.dart';

import 'anchors.dart';
import 'document.dart';
import 'file_channel.dart';
import 'markdown_view.dart';
import 'sheets.dart';
import 'syntax.dart';

/// The one screen: the open document, or a prompt to open one.
class ViewerPage extends StatefulWidget {
  const ViewerPage({super.key, required this.files});

  final FileChannel files;

  @override
  State<ViewerPage> createState() => _ViewerPageState();
}

class _ViewerPageState extends State<ViewerPage> {
  final ScrollController _scroll = ScrollController();
  bool _loading = true;
  String? _name;
  String? _markdown;
  String? _error;
  DocumentParts? _parts;
  HeadingAnchors? _anchors;

  @override
  void initState() {
    super.initState();
    widget.files.listen(onLoading: () => setState(() => _loading = true), onOpened: _show);
    _open(widget.files.initialFile, initial: true);
  }

  @override
  void dispose() {
    widget.files.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Opens the file from [source]. Null means nothing to open: started from
  /// the launcher ([initial]) or the picker was cancelled.
  Future<void> _open(Future<OpenedFile?> Function() source, {bool initial = false}) async {
    try {
      final file = await source();
      if (!mounted) return;
      if (file != null) {
        _show(file);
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

  void _show(OpenedFile file) {
    // A slow load (a OneDrive download, say) that finished after a newer one.
    if (file.superseded) return;
    // An outline or footnote sheet belongs to the document being replaced.
    Navigator.of(context).popUntil((route) => route.isFirst);
    String? markdown;
    DocumentParts? parts;
    String? error;
    final bytes = file.bytes;
    if (file.error == 'too_large') {
      error = '${file.name} is over ${maxDocumentBytes ~/ (1024 * 1024)} MB, too big to open here.';
    } else if (file.error != null || bytes == null) {
      error = "Inkwell couldn't read ${file.name}.";
    } else {
      try {
        markdown = markdownFromBytes(bytes);
        parts = DocumentParts.of(markdown);
      } on FormatException catch (e) {
        markdown = null;
        error = '${file.name}: ${e.message}';
      }
    }
    setState(() {
      _loading = false;
      _name = file.name;
      _markdown = markdown;
      _parts = parts;
      _anchors = parts == null ? null : HeadingAnchors(parts.headings.map((heading) => heading.text));
      _error = error;
    });
    if (markdown != null && _scroll.hasClients) _scroll.jumpTo(0);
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
      final footnotes = _parts?.footnotes;
      final footnote = footnotes?[fragment] ?? footnotes?[decodeFragment(fragment)];
      if (footnote != null) {
        await showFootnote(context, label: text, footnote: footnote, onTapLink: _onTapLink);
      } else {
        await _scrollTo(_anchors?.contextFor(fragment));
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

  Future<void> _scrollTo(BuildContext? target) async {
    if (target == null) return;
    await Scrollable.ensureVisible(target, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
  }

  Future<void> _openOutline() async {
    final anchors = _anchors!;
    final index = await showOutline(context, headings: _parts!.headings, current: _currentHeading());
    // Another file may have opened while the outline was up.
    if (index != null && mounted && anchors == _anchors) await _scrollTo(anchors.contextAt(index));
  }

  /// The heading of the section at the top of the screen, or -1 above the first.
  int _currentHeading() {
    // Where scrolling to a heading lands is rounded, so allow a little.
    final top = _scroll.offset + 8;
    var current = -1;
    for (var i = 0; i < _parts!.headings.length; i++) {
      final heading = _anchors!.contextAt(i)?.findRenderObject();
      if (heading == null) continue;
      if (RenderAbstractViewport.of(heading).getOffsetToReveal(heading, 0).offset > top) break;
      current = i;
    }
    return current;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_name ?? 'Inkwell', overflow: TextOverflow.ellipsis),
        actions: [
          if (_parts?.headings.isNotEmpty ?? false)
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
    final markdown = _markdown;
    if (markdown == null) {
      final error = _error;
      return _Prompt(
        icon: error == null ? Icons.description_outlined : Icons.error_outline,
        title: error == null ? 'Open a Markdown file' : "Couldn't open this file",
        body: error ?? 'Use "Open with" from OneDrive, Files or an email, or pick a file here.',
        onOpen: _pick,
      );
    }
    final anchors = _anchors!;
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Scrollbar(
      controller: _scroll,
      child: SingleChildScrollView(
        controller: _scroll,
        padding: EdgeInsets.fromLTRB(20, 12, 20, 48 + bottom),
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: SelectionArea(child: MarkdownView(data: markdown, anchors: anchors, onTapLink: _onTapLink)),
          ),
        ),
      ),
    );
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
