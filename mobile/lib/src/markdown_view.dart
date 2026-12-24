import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
// flutter_markdown_plus and flutter_math_fork still build on flutter/material.dart,
// whose ThemeData differs from material_ui's. Move to material_ui once they do.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:re_highlight/languages/all.dart';
import 'package:re_highlight/re_highlight.dart';

import 'document.dart';
import 'html.dart';
import 'images.dart';
import 'inline_text.dart';
import 'syntax.dart';
import 'theme.dart';

/// What every block of one document needs to draw itself.
class BlockContext {
  BlockContext({required this.styles, required this.palette, required this.anchors, required this.onTapLink});

  final MarkdownStyleSheet styles;
  final InkwellPalette palette;
  final Anchors anchors;
  final MarkdownTapLinkCallback? onTapLink;

  late final Map<String, MarkdownElementBuilder> builders = {
    for (final tag in headingTags) tag: _HeadingBuilder(anchors, palette, onTapLink),
    'code': _CodeBuilder(palette),
    'sub': _ScriptBuilder(anchors, styles.p!, onTapLink),
    'sup': _ScriptBuilder(anchors, styles.p!, onTapLink),
    mathTag: _MathBuilder(palette, styles.p!),
  };
}

/// Keys for what links scroll to: headings, and footnote references by id
/// (`fnref-1`), so the note can link back.
class Anchors {
  final Map<md.Element, GlobalKey> _headings = Map.identity();
  final Map<String, GlobalKey> _footnoteRefs = {};

  GlobalKey heading(md.Element element) => _headings[element] ??= GlobalKey();

  GlobalKey footnoteRef(String id) => _footnoteRefs[id] ??= GlobalKey(debugLabel: id);
}

/// One element of a document in the desktop preview's style, with
/// [spaceAbove] it if it draws anything.
class MarkdownElementView extends StatefulWidget {
  const MarkdownElementView(this.element, {super.key, required this.block, required this.spaceAbove});

  final md.Element element;
  final BlockContext block;
  final double spaceAbove;

  @override
  State<MarkdownElementView> createState() => _MarkdownElementViewState();
}

class _MarkdownElementViewState extends State<MarkdownElementView> implements MarkdownBuilderDelegate {
  final List<TapGestureRecognizer> _recognizers = [];
  late List<Widget> _children;

  @override
  void initState() {
    super.initState();
    _draw();
  }

  @override
  void didUpdateWidget(MarkdownElementView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.element != oldWidget.element || widget.block != oldWidget.block) _draw();
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  void _disposeRecognizers() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();
  }

  void _draw() {
    _disposeRecognizers();
    final block = widget.block;
    _children = MarkdownBuilder(
      delegate: this,
      selectable: false,
      styleSheet: block.styles,
      imageDirectory: null,
      imageBuilder: (uri, title, alt) => documentImage(uri, alt: alt, width: widthFromImageTitle(title)),
      checkboxBuilder: null,
      bulletBuilder: null,
      builders: block.builders,
      paddingBuilders: const {},
      listItemCrossAxisAlignment: MarkdownListItemCrossAxisAlignment.baseline,
    ).build([widget.element]);
  }

  @override
  GestureRecognizer createLink(String text, String? href, String title) {
    final recognizer = TapGestureRecognizer()..onTap = () => widget.block.onTapLink?.call(text, href, title);
    _recognizers.add(recognizer);
    return recognizer;
  }

  @override
  TextSpan formatText(MarkdownStyleSheet styleSheet, String code) => TextSpan(style: styleSheet.code, text: code);

  @override
  Widget build(BuildContext context) {
    if (_children.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.only(top: widget.spaceAbove),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        // Quotes, code blocks and heading rules span the page.
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: _children,
      ),
    );
  }
}

/// Headings with a key, so links can scroll to them. h1 and h2 are underlined
/// as on the desktop.
class _HeadingBuilder extends MarkdownElementBuilder {
  _HeadingBuilder(this.anchors, this.palette, this.onTapLink);

  final Anchors anchors;
  final InkwellPalette palette;
  final MarkdownTapLinkCallback? onTapLink;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final underline = element.tag == 'h1' || element.tag == 'h2';
    return Container(
      key: anchors.heading(element),
      margin: const EdgeInsets.only(top: 10),
      padding: underline ? const EdgeInsets.only(bottom: 6) : EdgeInsets.zero,
      decoration: underline ? BoxDecoration(border: Border(bottom: BorderSide(color: palette.border))) : null,
      child: Semantics(
        header: true,
        child: InlineText(element.children ?? const [], style: preferredStyle!, onTapLink: onTapLink),
      ),
    );
  }
}

/// Fenced code blocks with syntax highlighting, and ```math blocks as math.
/// Inline `code` is left to the default rendering.
class _CodeBuilder extends MarkdownElementBuilder {
  _CodeBuilder(this.palette);

  final InkwellPalette palette;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final language = codeLanguage(element);
    var code = element.textContent;
    // Only code blocks have a language or a line break.
    if (language == null && !code.contains('\n')) return null;
    if (code.endsWith('\n')) code = code.substring(0, code.length - 1);
    if (language == 'math') {
      return Padding(
        padding: const EdgeInsets.all(12),
        child: _displayMath(code, TextStyle(fontSize: 16, color: palette.fg), palette),
      );
    }
    // Full width, so the button sits in the corner next to short code too.
    return SizedBox(
      width: double.infinity,
      child: Stack(
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: _codePadding,
            child: Text.rich(highlightCode(code, language, _codeStyle(palette), palette.syntaxTheme)),
          ),
          Positioned(top: 2, right: 2, child: _CopyButton(code, palette)),
        ],
      ),
    );
  }
}

// Room on the right to scroll a long line clear of the copy button.
const EdgeInsets _codePadding = EdgeInsets.fromLTRB(16, 12, 48, 12);

TextStyle _codeStyle(InkwellPalette palette) =>
    TextStyle(fontFamily: monospace, fontSize: 13.5, height: 1.5, color: palette.fg);

/// A slice of a long code block. The slices join up to look like one block:
/// [scroll] is how far they're all scrolled sideways.
class CodeSliceView extends StatefulWidget {
  const CodeSliceView(this.slice, {super.key, required this.block, required this.scroll, required this.spaceAbove});

  final CodeSliceBlock slice;
  final BlockContext block;
  final ValueNotifier<double> scroll;
  final double spaceAbove;

  @override
  State<CodeSliceView> createState() => _CodeSliceViewState();
}

class _CodeSliceViewState extends State<CodeSliceView> {
  late final ScrollController _controller = ScrollController(initialScrollOffset: widget.scroll.value);
  late TextSpan _code;
  bool _following = false;

  @override
  void initState() {
    super.initState();
    _highlight();
    _controller.addListener(_lead);
    widget.scroll.addListener(_follow);
  }

  @override
  void didUpdateWidget(CodeSliceView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.block != oldWidget.block) _highlight();
  }

  @override
  void dispose() {
    widget.scroll.removeListener(_follow);
    _controller.dispose();
    super.dispose();
  }

  void _highlight() {
    final palette = widget.block.palette;
    final CodeSliceBlock(:code, :index) = widget.slice;
    _code = highlightCode(code.slices[index], code.language, _codeStyle(palette), palette.syntaxTheme);
  }

  void _lead() {
    if (!_following) widget.scroll.value = _controller.offset;
  }

  void _follow() {
    if (!_controller.hasClients || _controller.offset == widget.scroll.value) return;
    _following = true;
    _controller.jumpTo(math.min(widget.scroll.value, _controller.position.maxScrollExtent));
    _following = false;
  }

  @override
  Widget build(BuildContext context) {
    final InkwellPalette(:codeBg, :border) = widget.block.palette;
    final CodeSliceBlock(:code, :isFirst, :isLast) = widget.slice;
    const radius = Radius.circular(8);
    // As wide as the longest line of all the slices, so they scroll as far.
    final character = TextPainter(
      text: TextSpan(text: '0', style: _codeStyle(widget.block.palette)),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final width = character.width * code.longestLine;
    character.dispose();
    return Container(
      margin: EdgeInsets.only(top: widget.spaceAbove),
      clipBehavior: Clip.hardEdge,
      decoration: BoxDecoration(
        color: codeBg,
        borderRadius: BorderRadius.vertical(top: isFirst ? radius : Radius.zero, bottom: isLast ? radius : Radius.zero),
        border: Border(
          left: BorderSide(color: border),
          right: BorderSide(color: border),
          top: isFirst ? BorderSide(color: border) : BorderSide.none,
          bottom: isLast ? BorderSide(color: border) : BorderSide.none,
        ),
      ),
      child: Stack(
        children: [
          SingleChildScrollView(
            controller: _controller,
            scrollDirection: Axis.horizontal,
            padding: _codePadding.copyWith(top: isFirst ? null : 0, bottom: isLast ? null : 0),
            child: ConstrainedBox(constraints: BoxConstraints(minWidth: width), child: Text.rich(_code)),
          ),
          if (isFirst) Positioned(top: 2, right: 2, child: _CopyButton(code.text, widget.block.palette)),
        ],
      ),
    );
  }
}

/// Copies a code block, which is fiddly to select by touch. Shows a tick for
/// a moment, as on the desktop.
class _CopyButton extends StatefulWidget {
  const _CopyButton(this.code, this.palette);

  final String code;
  final InkwellPalette palette;

  @override
  State<_CopyButton> createState() => _CopyButtonState();
}

class _CopyButtonState extends State<_CopyButton> {
  Timer? _reset;

  @override
  void dispose() {
    _reset?.cancel();
    super.dispose();
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.code));
    if (!mounted) return;
    _reset?.cancel();
    setState(() => _reset = Timer(const Duration(milliseconds: 1200), () => setState(() => _reset = null)));
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.palette;
    final copied = _reset != null;
    return IconButton(
      onPressed: _copy,
      tooltip: copied ? 'Copied' : 'Copy code',
      iconSize: 17,
      constraints: const BoxConstraints.tightFor(width: 40, height: 40),
      padding: EdgeInsets.zero,
      style: IconButton.styleFrom(
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        foregroundColor: copied ? palette.accent : palette.muted,
        // The block's colour made opaque, to cover code scrolled under it.
        backgroundColor: Color.alphaBlend(palette.codeBg, palette.background),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      ),
      icon: Icon(copied ? Icons.check : Icons.content_copy_outlined),
    );
  }
}

class _MathBuilder extends MarkdownElementBuilder {
  _MathBuilder(this.palette, this.body);

  final InkwellPalette palette;
  final TextStyle body;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final style = body.merge(parentStyle);
    if (element.attributes['display'] == 'true') {
      return SizedBox(width: double.infinity, child: Center(child: _displayMath(element.textContent, style, palette)));
    }
    // As text, the renderer joins it to the sentence around it. Any other
    // widget would push what follows onto a new line.
    return Text.rich(TextSpan(children: [inlineMathSpan(element.textContent, style, palette)]));
  }
}

/// Display math, scrolling sideways when wide.
Widget _displayMath(String tex, TextStyle style, InkwellPalette palette) => SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: texWidget(tex, MathStyle.display, style, palette),
    );

/// `<sub>` and `<sup>`, and footnote references, which are links in a `sup`.
class _ScriptBuilder extends MarkdownElementBuilder {
  _ScriptBuilder(this.anchors, this.body, this.onTapLink);

  final Anchors anchors;
  final TextStyle body;
  final MarkdownTapLinkCallback? onTapLink;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final style = body.merge(parentStyle);
    final Widget child;
    if (element.children case [md.Element(tag: 'a', attributes: {'id': final id, 'href': final href})]) {
      child = Semantics(
        key: anchors.footnoteRef(id),
        link: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => onTapLink?.call(element.textContent, href, ''),
          // One small digit is hard to hit, so its surroundings count too.
          child: Padding(
            padding: const EdgeInsets.fromLTRB(1, 10, 5, 10),
            child: InlineText(element.children!, style: scriptStyle(style)),
          ),
        ),
      );
    } else {
      child = InlineText(element.children ?? const [], style: scriptStyle(style), onTapLink: onTapLink);
    }
    return Text.rich(TextSpan(children: [scriptSpan(child, style, superscript: element.tag == 'sup')]));
  }
}

final Highlight _highlight = Highlight()..registerLanguages(builtinAllLanguages);

/// The most code to highlight in one go. re_highlight's time grows with the
/// square of the length: ten times this takes it ten seconds.
const int _maxHighlight = 16 * 1024;

/// [code] as highlighted spans when [language] is one highlight.js knows,
/// otherwise plain. Very long code is plain too.
TextSpan highlightCode(String code, String? language, TextStyle base, Map<String, TextStyle> theme) {
  final name = language?.toLowerCase();
  if (name == null || code.length > _maxHighlight || _highlight.getLanguage(name) == null) {
    return TextSpan(text: code, style: base);
  }
  try {
    final renderer = TextSpanRenderer(base, theme);
    _highlight.highlight(code: code, language: name).render(renderer);
    return renderer.span ?? TextSpan(text: code, style: base);
  } catch (_) {
    return TextSpan(text: code, style: base);
  }
}
