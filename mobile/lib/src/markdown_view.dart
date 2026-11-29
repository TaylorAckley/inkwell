// flutter_markdown_plus and flutter_math_fork still build on flutter/material.dart,
// whose ThemeData differs from material_ui's. Move to material_ui once they do.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:re_highlight/languages/all.dart';
import 'package:re_highlight/re_highlight.dart';

import 'anchors.dart';
import 'syntax.dart';
import 'theme.dart';

/// A rendered Markdown document in the desktop preview's style.
///
/// [anchors] holds the keys of [data]'s headings for `#heading` links. Make
/// it from the same text (`HeadingAnchors(headingTexts(data))`), and a new
/// one whenever [data] changes.
class MarkdownView extends StatelessWidget {
  const MarkdownView({super.key, required this.data, required this.anchors, this.onTapLink});

  final String data;
  final HeadingAnchors anchors;
  final MarkdownTapLinkCallback? onTapLink;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = InkwellPalette.of(context);
    final headings = _HeadingBuilder(anchors, palette);
    return MarkdownBody(
      key: ObjectKey(anchors),
      data: data,
      extensionSet: inkwellExtensions,
      styleSheet: inkwellStyleSheet(theme, palette),
      builders: {
        for (final tag in headingTags) tag: headings,
        'code': _CodeBuilder(palette),
        mathTag: _MathBuilder(palette),
      },
      imageBuilder: (uri, title, alt) => _image(uri, alt, palette),
      onTapLink: onTapLink,
    );
  }
}

/// Headings as plain text with a key, so links can scroll to them. h1 and h2
/// are underlined as on the desktop.
class _HeadingBuilder extends MarkdownElementBuilder {
  _HeadingBuilder(this.anchors, this.palette);

  final HeadingAnchors anchors;
  final InkwellPalette palette;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final text = element.textContent;
    final underline = element.tag == 'h1' || element.tag == 'h2';
    return Container(
      key: anchors.register(),
      margin: const EdgeInsets.only(top: 10),
      padding: underline ? const EdgeInsets.only(bottom: 6) : EdgeInsets.zero,
      decoration: underline ? BoxDecoration(border: Border(bottom: BorderSide(color: palette.border))) : null,
      child: Text(text, style: preferredStyle),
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
    final cls = element.attributes['class'];
    var code = element.textContent;
    // Only code blocks have a language class or a line break.
    if (cls == null && !code.contains('\n')) return null;
    if (code.endsWith('\n')) code = code.substring(0, code.length - 1);
    final language = cls != null && cls.startsWith('language-') ? cls.substring('language-'.length) : null;
    if (language == 'math') {
      return Padding(padding: const EdgeInsets.all(12), child: mathWidget(code, display: true, palette: palette));
    }
    final base = TextStyle(fontFamily: monospace, fontSize: 13.5, height: 1.5, color: palette.fg);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Text.rich(highlightCode(code, language, base, palette.syntaxTheme)),
    );
  }
}

class _MathBuilder extends MarkdownElementBuilder {
  _MathBuilder(this.palette);

  final InkwellPalette palette;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final display = element.attributes['display'] == 'true';
    final math = mathWidget(element.textContent, display: display, palette: palette);
    return display ? SizedBox(width: double.infinity, child: Center(child: math)) : math;
  }
}

/// TeX via flutter_math_fork, scrolling sideways when wide. TeX it can't
/// parse shows as written.
Widget mathWidget(String tex, {required bool display, required InkwellPalette palette}) {
  return SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Math.tex(
      tex,
      mathStyle: display ? MathStyle.display : MathStyle.text,
      textStyle: TextStyle(fontSize: 17, color: palette.fg),
      onErrorFallback: (error) => Text(tex, style: TextStyle(fontFamily: monospace, color: palette.codeFg)),
    ),
  );
}

final Highlight _highlight = Highlight()..registerLanguages(builtinAllLanguages);

/// [code] as highlighted spans when [language] is one highlight.js knows,
/// otherwise plain.
TextSpan highlightCode(String code, String? language, TextStyle base, Map<String, TextStyle> theme) {
  final name = language?.toLowerCase();
  if (name == null || _highlight.getLanguage(name) == null) return TextSpan(text: code, style: base);
  try {
    final renderer = TextSpanRenderer(base, theme);
    _highlight.highlight(code: code, language: name).render(renderer);
    return renderer.span ?? TextSpan(text: code, style: base);
  } catch (_) {
    return TextSpan(text: code, style: base);
  }
}

/// Web and data: images load. Images stored next to the file can't: Android
/// only lets the viewer read the one file it was given.
Widget _image(Uri uri, String? alt, InkwellPalette palette) {
  Widget missing() => _MissingImage(alt: alt, palette: palette);
  switch (uri.scheme) {
    case 'http':
    case 'https':
      return Image.network(uri.toString(), errorBuilder: (_, _, _) => missing());
    case 'data':
      final data = uri.data;
      if (data == null) return missing();
      return Image.memory(data.contentAsBytes(), errorBuilder: (_, _, _) => missing());
    default:
      return missing();
  }
}

class _MissingImage extends StatelessWidget {
  const _MissingImage({required this.alt, required this.palette});

  final String? alt;
  final InkwellPalette palette;

  @override
  Widget build(BuildContext context) {
    final label = alt == null || alt!.isEmpty ? 'Image' : alt!;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: palette.activeLine,
        border: Border.all(color: palette.border),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.image_not_supported_outlined, size: 16, color: palette.muted),
          const SizedBox(width: 6),
          Flexible(child: Text(label, style: TextStyle(color: palette.muted, fontSize: 14))),
        ],
      ),
    );
  }
}
