import 'dart:math' as math;

// flutter_markdown_plus and flutter_math_fork still build on flutter/material.dart,
// whose ThemeData differs from material_ui's. Move to material_ui once they do.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';

import 'anchors.dart';
import 'document.dart';
import 'markdown_view.dart';
import 'theme.dart';

/// A document as a scrolling page. A long one is laid out only around the
/// part on screen. A short one is laid out whole, so that "Select all" gets
/// all of it.
///
/// The page is two lists back to back: the blocks before [_center], growing
/// upwards, and the rest, growing downwards. Jumping somewhere far away makes
/// that the center, instead of laying out everything on the way there.
class DocumentView extends StatefulWidget {
  const DocumentView({super.key, required this.document, this.initialPosition, this.onTapLink});

  final MarkdownDocument document;

  /// Where to start, if not at the top.
  final ReadingPosition? initialPosition;
  final MarkdownTapLinkCallback? onTapLink;

  @override
  State<DocumentView> createState() => DocumentViewState();
}

class DocumentViewState extends State<DocumentView> {
  static const double _top = 12;
  static const double _bottom = 48;

  final ScrollController _scroll = ScrollController();
  final Anchors _anchors = Anchors();

  /// How far each long code block is scrolled sideways.
  final Map<LongCode, ValueNotifier<double>> _codeScroll = Map.identity();

  /// The line breaks after the last block copied so far.
  String _lineBreaks = '';

  late BlockContext _block;
  int _center = 0;

  // New keys for each center, since the lists then hold other blocks.
  Key _centerKey = UniqueKey();
  GlobalKey _before = GlobalKey();
  GlobalKey _after = GlobalKey();

  /// Whether it's still on its way to the initial position. It isn't shown
  /// until then, which takes a few frames.
  bool _restoring = false;

  @override
  void initState() {
    super.initState();
    final position = widget.initialPosition;
    if (position != null && widget.document.blocks.isNotEmpty) {
      _center = widget.document.blockAt(position);
      _restoring = true;
      _restore(position.fraction);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final theme = Theme.of(context);
    final palette = InkwellPalette.of(context);
    _block = BlockContext(
      styles: MarkdownStyleSheet.fromTheme(theme).merge(inkwellStyleSheet(theme, palette)),
      palette: palette,
      anchors: _anchors,
      onTapLink: (text, href, title) => widget.onTapLink?.call(text, href, title),
    );
  }

  @override
  void dispose() {
    _scroll.dispose();
    for (final offset in _codeScroll.values) {
      offset.dispose();
    }
    super.dispose();
  }

  /// Scrolls until [fraction] of the center block is above the screen.
  Future<void> _restore(double fraction) async {
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    final block = _laidOut().firstWhere((block) => block.index == _center);
    final offset = _scroll.offset + block.top + (block.bottom - block.top) * fraction;
    _scroll.jumpTo(math.min(offset, _scroll.position.maxScrollExtent));
    await _fillScreen();
    if (mounted) setState(() => _restoring = false);
  }

  /// Where the document is scrolled to, or null at the top.
  ReadingPosition? position() {
    if (_restoring) return widget.initialPosition;
    // Not a block with only a sliver of a pixel left on screen.
    final block = _laidOut().where((block) => block.bottom > 1 && block.bottom > block.top).firstOrNull;
    if (block == null) return null;
    final fraction = math.max(0.0, -block.top / (block.bottom - block.top));
    return block.index == 0 && fraction == 0 ? null : widget.document.positionAt(block.index, fraction);
  }

  /// Scrolls to the heading at [index] in the document's headings.
  Future<void> scrollToHeading(int index) {
    final heading = widget.document.headings[index];
    return _scrollTo(heading.block, _anchors.of(heading.element));
  }

  /// Scrolls to what a `#fragment` link points at, if there is such a thing.
  Future<void> scrollToFragment(String fragment) async {
    final MarkdownDocument(:headings, :footnoteRefs) = widget.document;
    final slug = decodeFragment(fragment);
    var index = headings.indexWhere((heading) => heading.slug == slug);
    if (index < 0) index = headings.indexWhere((heading) => heading.slug == slug.toLowerCase());
    if (index >= 0) {
      await scrollToHeading(index);
    } else if (footnoteRefs[fragment] case (:final element, :final block)?) {
      await _scrollTo(block, _anchors.of(element));
    }
  }

  /// The index of the heading of the section at the top of the screen, or -1
  /// above the first.
  int currentHeading() {
    // Where scrolling to a heading lands is rounded, so allow a little.
    const top = 8.0;
    final headings = widget.document.headings;
    final onTop = _laidOut().where((block) => block.bottom > top).firstOrNull;
    if (onTop == null) return -1;
    return headings.lastIndexWhere((heading) {
      if (heading.block != onTop.index) return heading.block < onTop.index;
      final box = _anchors.of(heading.element).currentContext?.findRenderObject();
      return box is RenderBox && _topOf(box) <= top;
    });
  }

  /// Scrolls to [target] in [block], or to the block if it has no such widget.
  Future<void> _scrollTo(int block, GlobalKey target) async {
    var duration = const Duration(milliseconds: 250);
    if (!_laidOut().any((laidOut) => laidOut.index == block)) {
      await _moveCenter(block);
      duration = Duration.zero;
    }
    final context = target.currentContext;
    if (context == null || !context.mounted) return;
    await Scrollable.ensureVisible(context, duration: duration, curve: Curves.easeOut);
    if (duration == Duration.zero) await _fillScreen();
  }

  /// Puts [block] at the top of the screen, wherever it is.
  Future<void> _moveCenter(int block) async {
    setState(() {
      _center = block;
      _centerKey = UniqueKey();
      _before = GlobalKey();
      _after = GlobalKey();
    });
    _scroll.jumpTo(0);
    await WidgetsBinding.instance.endOfFrame;
  }

  /// A center near the end of the document can leave the bottom of the screen
  /// empty. Picks one further up, at the end of the scroll range.
  Future<void> _fillScreen() async {
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || _center == 0) return;
    final blocks = _laidOut().toList();
    final height = _scroll.position.viewportDimension;
    final end = blocks.last.bottom + _bottomPadding;
    if (blocks.last.index != widget.document.blocks.length - 1 || end >= height) return;
    final center = blocks.lastWhere((block) => end - block.top >= height, orElse: () => blocks.first);
    await _moveCenter(center.index);
    // Not to maxScrollExtent: that's an estimate while the end isn't laid out.
    final offset = end - center.top - height + (center.index == 0 ? _top : 0);
    if (mounted) _scroll.jumpTo(math.max(0, offset));
  }

  double get _bottomPadding => _bottom + MediaQuery.paddingOf(context).bottom;

  /// The blocks that are laid out, in document order, and where they are from
  /// the top of the screen.
  Iterable<({int index, double top, double bottom})> _laidOut() {
    ({int index, double top, double bottom}) place(int index, RenderBox box) {
      final top = _topOf(box);
      return (index: index, top: top, bottom: top + box.size.height);
    }

    return [
      ..._childrenOf(_before).map((child) => place(_center - 1 - child.$1, child.$2)).toList().reversed,
      ..._childrenOf(_after).map((child) => place(_center + child.$1, child.$2)),
    ];
  }

  /// The laid out children of a list, with their indices in it. Not the ones
  /// it only keeps alive because they hold part of the selection.
  static Iterable<(int, RenderBox)> _childrenOf(GlobalKey list) sync* {
    final sliver = list.currentContext?.findRenderObject();
    if (sliver is! RenderSliverMultiBoxAdaptor) return;
    for (var child = sliver.firstChild; child != null; child = sliver.childAfter(child)) {
      yield (sliver.indexOf(child), child);
    }
  }

  double _topOf(RenderBox box) => box.localToGlobal(Offset.zero, ancestor: RenderAbstractViewport.of(box)).dy;

  Widget _buildBlock(int index) {
    final block = widget.document.blocks[index];
    final spaceAbove = index == 0 ? 0.0 : _block.styles.blockSpacing!;
    final lineBreaks = block is CodeSliceBlock && !block.isLast ? '\n' : '\n\n';
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: _CopiedText(
          change: (text) {
            _lineBreaks = lineBreaks;
            return '$text$lineBreaks';
          },
          child: switch (block) {
            ElementBlock(:final element) || TableSliceBlock(table: final element) =>
              MarkdownElementView(element, block: _block, spaceAbove: spaceAbove),
            CodeSliceBlock(:final code, :final isFirst) => CodeSliceView(
                block,
                block: _block,
                scroll: _codeScroll[code] ??= ValueNotifier(0),
                spaceAbove: isFirst ? spaceAbove : 0,
              ),
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final blocks = widget.document.blocks.length;
    return Opacity(
      opacity: _restoring ? 0 : 1,
      child: SelectionArea(
        child: _CopiedText(
          // The blocks have all been copied by now. Nothing follows the last one.
          change: (text) => text.substring(0, text.length - _lineBreaks.length),
          child: Scrollbar(
            controller: _scroll,
            child: CustomScrollView(
              controller: _scroll,
              center: _centerKey,
              scrollCacheExtent: widget.document.isLong
                  ? const ScrollCacheExtent.viewport(1)
                  : const ScrollCacheExtent.pixels(1e7), // All of it.
              slivers: [
                SliverPadding(
                  // None while this list is empty, or the page would scroll past its top.
                  padding: EdgeInsets.fromLTRB(20, _center == 0 ? 0 : _top, 20, 0),
                  sliver: SliverList.builder(
                    key: _before,
                    itemCount: _center,
                    itemBuilder: (context, index) => _buildBlock(_center - 1 - index),
                  ),
                ),
                SliverPadding(
                  key: _centerKey,
                  padding: EdgeInsets.fromLTRB(20, _center == 0 ? _top : 0, 20, _bottomPadding),
                  sliver: SliverList.builder(
                    key: _after,
                    itemCount: math.max(0, blocks - _center),
                    itemBuilder: (context, index) => _buildBlock(_center + index),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Changes what's copied from a selection in [child]. Flutter joins the text
/// of selected widgets without anything in between, not even a line break.
class _CopiedText extends StatefulWidget {
  const _CopiedText({required this.change, required this.child});

  final String Function(String text) change;
  final Widget child;

  @override
  State<_CopiedText> createState() => _CopiedTextState();
}

class _CopiedTextState extends State<_CopiedText> {
  late final _CopiedTextDelegate _delegate = _CopiedTextDelegate((text) => widget.change(text));

  @override
  void dispose() {
    _delegate.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SelectionContainer(delegate: _delegate, child: widget.child);
}

class _CopiedTextDelegate extends StaticSelectionContainerDelegate {
  _CopiedTextDelegate(this.change);

  final String Function(String text) change;

  @override
  SelectedContent? getSelectedContent() {
    final content = super.getSelectedContent();
    if (content == null || content.plainText.isEmpty) return content;
    return SelectedContent(plainText: change(content.plainText));
  }
}
