// flutter_markdown_plus and flutter_math_fork still build on flutter/material.dart,
// whose ThemeData differs from material_ui's. Move to material_ui once they do.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'anchors.dart';
import 'document.dart';
import 'document_view.dart';
import 'file_channel.dart';
import 'recent_files.dart';
import 'recent_list.dart';
import 'sheets.dart';
import 'theme.dart';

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

  /// The last load that Android started: the file the app was opened with, or
  /// one that was picked or opened since.
  int _androidLoad = 0;
  String? _name;
  String? _error;
  MarkdownDocument? _document;

  /// The entry of [_document] in the recent files.
  RecentFile? _current;

  /// Whether [_document] is the copy of a file that can't be read any more.
  bool _isCopy = false;

  /// Whether the app was started from the launcher, not to open a file. Going
  /// back from a document then goes to the recent files.
  bool _fromLauncher = false;

  RecentFiles? _recentFiles;
  List<RecentFile> _recent = [];
  late final Future<void> _recentReady = _loadRecent();
  late final AppLifecycleListener _lifecycle;

  /// The view of [_document]; a new one for each document.
  GlobalKey<DocumentViewState> _view = GlobalKey();

  @override
  void initState() {
    super.initState();
    widget.files.listen(onLoading: () => _androidLoad = _startLoading(), onOpened: _onOpened);
    // Android may stop the app at any time once it's in the background.
    _lifecycle = AppLifecycleListener(onInactive: _savePosition, onResume: _refreshRecent);
    _open(widget.files.initialFile, initial: true);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    widget.files.dispose();
    super.dispose();
  }

  Future<void> _loadRecent() async {
    _recentFiles = await RecentFiles.open(widget.files);
    if (mounted) _refreshRecent();
  }

  void _refreshRecent() => setState(() => _recent = _recentFiles?.list() ?? []);

  void _savePosition() {
    final view = _view.currentState;
    final current = _current;
    if (view != null && current != null) _recentFiles?.savePosition(current.id, view.position());
  }

  /// Returns the number of this load, which is the last one if it's still
  /// [_loads] when it's done.
  int _startLoading() {
    // The view of the document is about to go.
    _savePosition();
    setState(() => _loading = true);
    return ++_loads;
  }

  /// Opens the file from [source]. Null means nothing to open: started from
  /// the launcher ([initial]) or the picker was cancelled.
  Future<void> _open(Future<OpenedFile?> Function() source, {bool initial = false}) async {
    final load = _loads;
    try {
      final file = await source();
      if (!mounted) return;
      if (file != null) {
        await _onOpened(file);
      } else if (initial) {
        await _recentReady;
        if (!mounted) return;
        setState(() {
          // Unless another app has opened a file by now.
          if (load == _loads) _loading = false;
          _fromLauncher = true;
        });
      }
    } on Exception catch (e) {
      if (!mounted) return;
      const message = "Couldn't open the file.";
      debugPrint('$message $e');
      if (initial && load == _loads) {
        setState(() {
          _loading = false;
          _error = message;
        });
      } else {
        _snack(message);
      }
    }
  }

  /// Opens a recent file: the file itself if it can still be read, otherwise
  /// the copy of it.
  Future<void> _openRecent(RecentFile recent) async {
    final load = _startLoading();
    OpenedFile? file;
    if (recent.uri case final uri?) {
      try {
        file = await widget.files.openFile(uri);
      } on Exception catch (e) {
        debugPrint("Couldn't open ${recent.name} again. $e");
      }
      if (!mounted || load != _loads) return;
    }
    if (file != null && file.error == null) return _show(file);

    final bytes = await _recentFiles?.readCopy(recent);
    if (!mounted || load != _loads) return;
    if (bytes == null && file != null && file.error != 'unreadable') return _show(file);
    await _show(
      OpenedFile(name: recent.name, bytes: bytes, error: bytes == null ? 'gone' : null),
      copyOf: bytes == null ? null : recent,
    );
  }

  /// Shows a file that Android loaded, unless it was a slow load (a OneDrive
  /// download, say) that finished after a newer one, or after going back.
  Future<void> _onOpened(OpenedFile file) async {
    if (!file.superseded && _androidLoad == _loads) await _show(file);
  }

  /// Shows [file], or why it can't be. It's the copy that was kept of
  /// [copyOf], if that's given.
  Future<void> _show(OpenedFile file, {RecentFile? copyOf}) async {
    final load = _startLoading();
    if (file.error == 'unreadable' && file.uri != null) {
      // Android's app switcher opens the app with the same file again, after
      // the access to it has ended.
      await _recentReady;
      if (!mounted || load != _loads) return;
      final recent = _recentFiles?.list().where((recent) => recent.uri == file.uri).firstOrNull;
      if (recent != null) return _openRecent(recent);
    }
    MarkdownDocument? document;
    String? error;
    final bytes = file.bytes;
    if (file.error == 'too_large') {
      error = '${file.name} is over ${maxDocumentBytes ~/ (1024 * 1024)} MB, too big to open here.';
    } else if (file.error == 'gone') {
      error = "Inkwell can't read ${file.name} any more. It may have been moved or deleted, or need a connection.";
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
      await _recentReady;
      // Another file started loading while this one was being parsed.
      if (!mounted || load != _loads) return;
    }
    RecentFile? current;
    final recentFiles = _recentFiles;
    if (document != null && recentFiles != null) {
      if (copyOf != null) {
        current = recentFiles.reopened(copyOf);
      } else {
        final reopenable = await recentFiles.keepAccess(file);
        if (!mounted || load != _loads) {
          if (reopenable) recentFiles.discard(file);
          return;
        }
        final title = document.headings.firstOrNull?.text.trim();
        current = recentFiles.add(file, title: title == null || title.isEmpty ? null : title, reopenable: reopenable);
      }
    }
    // An outline or footnote sheet belongs to the document being replaced.
    Navigator.of(context).popUntil((route) => route.isFirst);
    setState(() {
      _loading = false;
      _name = file.name;
      _error = error;
      _document = document;
      _current = current;
      _isCopy = copyOf != null;
      _view = GlobalKey();
      _recent = _recentFiles?.list() ?? [];
    });
  }

  /// Whether the recent files are showing, or the prompt when there are none.
  bool get _isHome => !_loading && _document == null && _error == null;

  void _goHome() {
    _savePosition();
    _loads++; // Whatever is loading isn't wanted any more.
    setState(() {
      _loading = false;
      _name = null;
      _error = null;
      _document = null;
      _current = null;
      _recent = _recentFiles?.list() ?? [];
    });
  }

  void _removeRecent(RecentFile file) {
    _recentFiles?.remove(file);
    _refreshRecent();
  }

  /// The recent files besides the one that's open.
  List<RecentFile> get _otherRecent => _recent.where((file) => file.id != _current?.id).toList();

  Future<void> _showRecent() async {
    final file = await showRecent(context, files: _otherRecent, onRemove: _removeRecent);
    if (file != null && mounted) await _openRecent(file);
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
    final copied = _isCopy && !_loading ? _current?.copied : null;
    return PopScope(
      canPop: !_fromLauncher || _isHome,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _goHome();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_name ?? 'Inkwell', overflow: TextOverflow.ellipsis),
              if (copied != null)
                Text(
                  'Copy from ${MaterialLocalizations.of(context).formatShortDate(copied)}',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, color: InkwellPalette.of(context).muted),
                ),
            ],
          ),
          actions: [
            if (_document?.headings.isNotEmpty ?? false)
              IconButton(
                onPressed: _loading ? null : _openOutline,
                tooltip: 'Outline',
                icon: const Icon(Icons.toc),
              ),
            if (!_isHome && _otherRecent.isNotEmpty)
              IconButton(
                onPressed: _loading ? null : _showRecent,
                tooltip: 'Recent files',
                icon: const Icon(Icons.history),
              ),
            IconButton(
              onPressed: _loading ? null : _pick,
              tooltip: 'Open file',
              icon: const Icon(Icons.folder_open_outlined),
            ),
          ],
        ),
        body: _body(context),
      ),
    );
  }

  Widget _body(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    final document = _document;
    if (document == null) {
      final error = _error;
      if (error == null && _recent.isNotEmpty) {
        return _Home(files: _recent, onOpen: _openRecent, onRemove: _removeRecent, onPick: _pick);
      }
      return _Prompt(
        icon: error == null ? Icons.description_outlined : Icons.error_outline,
        title: error == null ? 'Open a Markdown file' : "Couldn't open this file",
        body: error ?? 'Use "Open with" from OneDrive, Files or an email, or pick a file here.',
        onOpen: _pick,
      );
    }
    return DocumentView(
      key: _view,
      document: document,
      initialPosition: _current?.position,
      onTapLink: _onTapLink,
    );
  }
}

/// The recent files, when the app was started from the launcher.
class _Home extends StatelessWidget {
  const _Home({required this.files, required this.onOpen, required this.onRemove, required this.onPick});

  final List<RecentFile> files;
  final ValueChanged<RecentFile> onOpen;
  final ValueChanged<RecentFile> onRemove;
  final VoidCallback onPick;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: EdgeInsets.only(top: 12, bottom: 24 + MediaQuery.paddingOf(context).bottom),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: _OpenButton(onPressed: onPick),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 24, 24, 4),
                child: Semantics(header: true, child: Text('Recent', style: Theme.of(context).textTheme.titleMedium)),
              ),
              RecentList(files: files, onOpen: onOpen, onRemove: onRemove),
            ],
          ),
        ),
      ),
    );
  }
}

class _OpenButton extends StatelessWidget {
  const _OpenButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => FilledButton.icon(
        onPressed: onPressed,
        icon: const Icon(Icons.folder_open_outlined),
        label: const Text('Open file'),
      );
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
            _OpenButton(onPressed: onOpen),
          ],
        ),
      ),
    );
  }
}
