import 'package:flutter/gestures.dart';
// flutter_markdown_plus and flutter_math_fork still build on flutter/material.dart,
// whose ThemeData differs from material_ui's. Move to material_ui once they do.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:markdown/markdown.dart' as md;

import 'html.dart';
import 'images.dart';
import 'syntax.dart';
import 'theme.dart';

/// Inline Markdown ([nodes]) as one run of text in [style]. For the places
/// flutter_markdown_plus doesn't draw itself: headings and footnotes.
class InlineText extends StatefulWidget {
  const InlineText(this.nodes, {super.key, required this.style, this.onTapLink});

  final List<md.Node> nodes;
  final TextStyle style;
  final MarkdownTapLinkCallback? onTapLink;

  @override
  State<InlineText> createState() => _InlineTextState();
}

class _InlineTextState extends State<InlineText> {
  final List<TapGestureRecognizer> _recognizers = [];

  void _disposeRecognizers() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _disposeRecognizers();
    final palette = InkwellPalette.of(context);
    return Text.rich(TextSpan(children: _spans(widget.nodes, widget.style, null, palette)));
  }

  List<InlineSpan> _spans(List<md.Node>? nodes, TextStyle style, GestureRecognizer? link, InkwellPalette palette) => [
        for (final node in nodes ?? const <md.Node>[])
          if (node is md.Element)
            ..._element(node, style, link, palette)
          else
            TextSpan(text: node.textContent.replaceAll(_softBreak, ' '), style: style, recognizer: link),
      ];

  static final RegExp _softBreak = RegExp(r' ?\n *');

  List<InlineSpan> _element(md.Element e, TextStyle style, GestureRecognizer? link, InkwellPalette palette) {
    List<InlineSpan> children(TextStyle style) => _spans(e.children, style, link, palette);
    switch (e.tag) {
      case 'em':
        return children(style.copyWith(fontStyle: FontStyle.italic));
      case 'strong':
        return children(style.copyWith(fontWeight: FontWeight.w700));
      case 'del':
        return children(style.copyWith(decoration: TextDecoration.lineThrough));
      case 'code':
        final code = style.copyWith(
          fontFamily: monospace,
          fontSize: style.fontSize! * 0.875,
          letterSpacing: 0,
          color: link == null ? palette.codeFg : null,
          backgroundColor: palette.codeBg,
        );
        return [TextSpan(text: e.textContent, style: code, recognizer: link)];
      case 'a':
        final onTap = widget.onTapLink;
        final href = e.attributes['href'];
        final recognizer = TapGestureRecognizer()
          ..onTap = onTap == null ? null : () => onTap(e.textContent, href, e.attributes['title'] ?? '');
        _recognizers.add(recognizer);
        return _spans(e.children, style.copyWith(color: palette.accent), recognizer, palette);
      case 'br':
        return [TextSpan(text: '\n', style: style)];
      case 'sub' || 'sup':
        return [
          scriptSpan(Text.rich(TextSpan(children: children(scriptStyle(style)))), style, superscript: e.tag == 'sup'),
        ];
      case mathTag:
        return [inlineMathSpan(e.textContent, style, palette)];
      case 'img':
        final uri = Uri.tryParse(e.attributes['src'] ?? '');
        if (uri == null) return const [];
        final image = documentImage(uri, alt: e.attributes['alt'], width: widthFromImageTitle(e.attributes['title']));
        return [WidgetSpan(alignment: PlaceholderAlignment.middle, child: image)];
    }
    return children(style);
  }
}

/// Sub- and superscript text is smaller than the [style] around it.
TextStyle scriptStyle(TextStyle style) => style.copyWith(fontSize: style.fontSize! * 0.72);

/// [child] raised or lowered in a line of text in [style]. Android's fonts
/// lack the OpenType features for it.
InlineSpan scriptSpan(Widget child, TextStyle style, {required bool superscript}) => WidgetSpan(
      alignment: PlaceholderAlignment.baseline,
      baseline: TextBaseline.alphabetic,
      child: _InSpan(
        child: Transform.translate(offset: Offset(0, style.fontSize! * (superscript ? -0.38 : 0.16)), child: child),
      ),
    );

/// TeX that flows with a line of text in [style]. Wider than the line, it
/// shrinks to fit. TeX that can't be parsed shows as written.
InlineSpan inlineMathSpan(String tex, TextStyle style, InkwellPalette palette) => WidgetSpan(
      alignment: PlaceholderAlignment.baseline,
      baseline: TextBaseline.alphabetic,
      child: _InSpan(
        child: _NoDryBaseline(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: texWidget(tex, MathStyle.text, style, palette),
          ),
        ),
      ),
    );

/// Text inside a [WidgetSpan]. The span already grows with the phone's text
/// size, so without this the text in it would grow twice.
class _InSpan extends StatelessWidget {
  const _InSpan({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => MediaQuery.withNoTextScaling(child: child);
}

/// Answers "unknown" when a parent asks for [child]'s baseline before laying
/// it out. Tables do, to size their columns, and flutter_math_fork throws.
/// The baseline used once laid out is still the real one.
class _NoDryBaseline extends SingleChildRenderObjectWidget {
  const _NoDryBaseline({required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderNoDryBaseline();
}

class _RenderNoDryBaseline extends RenderProxyBox {
  @override
  double? computeDryBaseline(BoxConstraints constraints, TextBaseline baseline) => null;
}

/// TeX sized to match text in [style].
Widget texWidget(String tex, MathStyle mathStyle, TextStyle style, InkwellPalette palette) => Math.tex(
      tex,
      mathStyle: mathStyle,
      textStyle: TextStyle(fontSize: style.fontSize! * 1.06, color: style.color),
      onErrorFallback: (error) => Text(tex, style: TextStyle(fontFamily: monospace, color: palette.codeFg)),
    );
