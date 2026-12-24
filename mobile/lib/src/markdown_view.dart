import 'dart:async';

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

import 'anchors.dart';
import 'html.dart';
import 'images.dart';
import 'inline_text.dart';
import 'syntax.dart';
import 'theme.dart';

/// A rendered Markdown document in the desktop preview's style.
///
/// [anchors] holds the keys of [data]'s headings for `#heading` links. Make
/// it from the same text (the headings of `DocumentParts.of(data)`), and a
/// new one whenever [data] changes.
class MarkdownView extends StatelessWidget {
  const MarkdownView({super.key, required this.data, required this.anchors, this.onTapLink});

  final String data;
  final HeadingAnchors anchors;
  final MarkdownTapLinkCallback? onTapLink;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = InkwellPalette.of(context);
    final styles = inkwellStyleSheet(theme, palette);
    final headings = _HeadingBuilder(anchors, palette, onTapLink);
    return MarkdownBody(
      key: ObjectKey(anchors),
      data: data,
      extensionSet: inkwellExtensions,
      styleSheet: styles,
      // Quotes, code blocks and heading rules span the page.
      fitContent: false,
      builders: {
        for (final tag in headingTags) tag: headings,
        'code': _CodeBuilder(palette),
        'sub': _ScriptBuilder(anchors, styles.p!, onTapLink),
        'sup': _ScriptBuilder(anchors, styles.p!, onTapLink),
        mathTag: _MathBuilder(palette, styles.p!),
      },
      imageBuilder: (uri, title, alt) => documentImage(uri, alt: alt, width: widthFromImageTitle(title)),
      onTapLink: onTapLink,
    );
  }
}

/// Headings with a key, so links can scroll to them. h1 and h2 are underlined
/// as on the desktop.
class _HeadingBuilder extends MarkdownElementBuilder {
  _HeadingBuilder(this.anchors, this.palette, this.onTapLink);

  final HeadingAnchors anchors;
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
      key: anchors.register(),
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
    final cls = element.attributes['class'];
    var code = element.textContent;
    // Only code blocks have a language class or a line break.
    if (cls == null && !code.contains('\n')) return null;
    if (code.endsWith('\n')) code = code.substring(0, code.length - 1);
    final language = cls != null && cls.startsWith('language-') ? cls.substring('language-'.length) : null;
    if (language == 'math') {
      return Padding(
        padding: const EdgeInsets.all(12),
        child: _displayMath(code, TextStyle(fontSize: 16, color: palette.fg), palette),
      );
    }
    final base = TextStyle(fontFamily: monospace, fontSize: 13.5, height: 1.5, color: palette.fg);
    // Full width, so the button sits in the corner next to short code too.
    return SizedBox(
      width: double.infinity,
      child: Stack(
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            // Room on the right to scroll a long line clear of the button.
            padding: const EdgeInsets.fromLTRB(16, 12, 48, 12),
            child: Text.rich(highlightCode(code, language, base, palette.syntaxTheme)),
          ),
          Positioned(top: 2, right: 2, child: _CopyButton(code, palette)),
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

  final HeadingAnchors anchors;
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
