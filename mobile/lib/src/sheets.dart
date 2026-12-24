import 'dart:math' as math;

// flutter_markdown_plus and flutter_math_fork still build on flutter/material.dart,
// whose ThemeData differs from material_ui's. Move to material_ui once they do.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;

import 'document.dart';
import 'inline_text.dart';
import 'recent_files.dart';
import 'recent_list.dart';
import 'theme.dart';

/// The document's [headings] in a bottom sheet, with the [current] one marked
/// (-1 for none). Returns the index of the one tapped, if any.
Future<int?> showOutline(BuildContext context, {required List<Heading> headings, required int current}) {
  return showModalBottomSheet<int>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => _Outline(headings: headings, current: current),
  );
}

class _Outline extends StatefulWidget {
  const _Outline({required this.headings, required this.current});

  final List<Heading> headings;
  final int current;

  @override
  State<_Outline> createState() => _OutlineState();
}

class _OutlineState extends State<_Outline> {
  ScrollController? _scroll;

  @override
  void dispose() {
    _scroll?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = InkwellPalette.of(context);
    final headings = widget.headings;
    // Rows of one height, so the list can open at the current heading.
    final rowHeight = math.max(48.0, MediaQuery.textScalerOf(context).scale(16) * 2);
    // Open with a few rows of context above the current heading.
    _scroll ??= ScrollController(initialScrollOffset: math.max(0, widget.current - 3) * rowHeight);
    // Documents often start at h2; indent from the shallowest level used.
    final topLevel = headings.map((heading) => heading.level).reduce(math.min);
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
      child: ListView.builder(
        controller: _scroll,
        shrinkWrap: true,
        padding: EdgeInsets.only(bottom: 8 + MediaQuery.paddingOf(context).bottom),
        itemExtent: rowHeight,
        itemCount: headings.length,
        itemBuilder: (context, index) {
          final Heading(:level, :text) = headings[index];
          final selected = index == widget.current;
          return Semantics(
            button: true,
            selected: selected,
            child: InkWell(
              onTap: () => Navigator.pop(context, index),
              child: Container(
                color: selected ? palette.selection : null,
                alignment: AlignmentDirectional.centerStart,
                padding: EdgeInsetsDirectional.only(start: 24 + 16.0 * (level - topLevel), end: 24),
                child: Text(
                  text.trim().isEmpty ? '(untitled)' : text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: level == topLevel ? FontWeight.w600 : FontWeight.w400,
                    color: selected ? palette.accent : palette.fg,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// The recent [files] in a bottom sheet. Returns the one tapped, if any.
Future<RecentFile?> showRecent(
  BuildContext context, {
  required List<RecentFile> files,
  required ValueChanged<RecentFile> onRemove,
}) {
  final shown = [...files];
  return showModalBottomSheet<RecentFile>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
        child: SingleChildScrollView(
          padding: EdgeInsets.only(bottom: 8 + MediaQuery.paddingOf(context).bottom),
          child: RecentList(
            files: shown,
            onOpen: (file) => Navigator.pop(context, file),
            onRemove: (file) {
              onRemove(file);
              setState(() => shown.remove(file));
              if (shown.isEmpty) Navigator.pop(context);
            },
          ),
        ),
      ),
    ),
  );
}

/// One footnote in a bottom sheet, so reading it doesn't lose your place.
/// [footnote] is its `li` element. Links in it close the sheet first.
Future<void> showFootnote(
  BuildContext context, {
  required String label,
  required md.Element footnote,
  required MarkdownTapLinkCallback onTapLink,
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) {
      final palette = InkwellPalette.of(context);
      final style = TextStyle(fontSize: 16, height: 1.6, color: palette.fg);
      return ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(24, 0, 24, 24 + MediaQuery.paddingOf(context).bottom),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Footnote $label', style: TextStyle(fontSize: 14, color: palette.muted)),
              for (final block in footnote.children ?? const <md.Node>[])
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: InlineText(
                    _withoutBackLinks(block),
                    style: style,
                    onTapLink: (text, href, title) {
                      Navigator.pop(context);
                      onTapLink(text, href, title);
                    },
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}

/// [block]'s contents without the ↩ links back to the text.
List<md.Node> _withoutBackLinks(md.Node block) => [
      if (block is md.Element)
        for (final node in block.children ?? const <md.Node>[])
          if (node is! md.Element || node.attributes['class'] != 'footnote-backref') node,
      if (block is! md.Element) block,
    ];
