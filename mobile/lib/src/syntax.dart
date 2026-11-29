import 'dart:convert';

import 'package:markdown/markdown.dart' as md;

/// GitHub-flavoured Markdown plus what the desktop preview adds: `$math$`,
/// `$$display math$$` and `$$` blocks. HTML comments are hidden and `<br>`
/// breaks the line; other raw HTML shows as written.
final md.ExtensionSet inkwellExtensions = md.ExtensionSet(
  [
    const HtmlCommentBlockSyntax(),
    const LineBreakBlockSyntax(),
    const MathBlockSyntax(),
    ...md.ExtensionSet.gitHubFlavored.blockSyntaxes,
  ],
  [
    HtmlTweaksSyntax(),
    MathInlineSyntax(),
    ...md.ExtensionSet.gitHubFlavored.inlineSyntaxes,
  ],
);

/// [markdown] parsed the way flutter_markdown_plus parses it for rendering.
List<md.Node> parseMarkdown(String markdown) =>
    md.Document(extensionSet: inkwellExtensions, encodeHtml: false).parseLines(const LineSplitter().convert(markdown));

const Set<String> headingTags = {'h1', 'h2', 'h3', 'h4', 'h5', 'h6'};

/// The text of every heading in [markdown], in document order: the same
/// headings, with the same text, that the renderer draws.
List<String> headingTexts(String markdown) {
  final texts = <String>[];
  void walk(List<md.Node> nodes) {
    for (final node in nodes) {
      if (node is! md.Element) continue;
      if (headingTags.contains(node.tag)) {
        texts.add(node.textContent);
      } else if (node.children case final children?) {
        walk(children);
      }
    }
  }

  walk(parseMarkdown(markdown));
  return texts;
}

/// `math` elements carry TeX; `display` is `"true"` for display math.
const String mathTag = 'math';

md.Element _math(String tex, {required bool display}) {
  final element = md.Element.text(mathTag, tex.trim());
  if (display) element.attributes['display'] = 'true';
  return element;
}

/// A `$$` line, the TeX lines after it, and a closing `$$` line.
class MathBlockSyntax extends md.BlockSyntax {
  const MathBlockSyntax();

  static final RegExp _fence = RegExp(r'^ {0,3}\$\$\s*$');

  @override
  RegExp get pattern => _fence;

  @override
  md.Node parse(md.BlockParser parser) {
    parser.advance();
    final lines = <String>[];
    while (!parser.isDone) {
      final line = parser.current.content;
      parser.advance();
      if (_fence.hasMatch(line)) break;
      lines.add(line);
    }
    return md.Element('p', [_math(lines.join('\n'), display: true)]);
  }
}

/// `$$tex$$` (display) and `$tex$` (inline), with comrak's rules for single
/// dollars: no space just inside them and no digit right after, so prices
/// like "$5 and $10" stay text. `\$` inside either is an escaped dollar.
class MathInlineSyntax extends md.InlineSyntax {
  MathInlineSyntax()
      : super(
          r'\$\$((?:\\.|[^\\$\n])+?)\$\$|\$(?![\s$])((?:\\.|[^\\$\n])+?)(?<![\s\\])\$(?!\d)',
          startCharacter: 0x24,
        );

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final display = match[1] != null;
    parser.addNode(_math(match[1] ?? match[2]!, display: display));
    return true;
  }
}

/// Drops `<!-- comments -->` and turns `<br>` into a line break.
class HtmlTweaksSyntax extends md.InlineSyntax {
  HtmlTweaksSyntax() : super(r'<!--[\s\S]*?-->|<br\s*/?>', startCharacter: 0x3C, caseSensitive: false);

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    if (!match[0]!.startsWith('<!--')) parser.addNode(md.Element.empty('br'));
    return true;
  }
}

/// A block that starts with an HTML comment. The comment renders as nothing;
/// text after the closing `-->` on its last line renders as a paragraph.
class HtmlCommentBlockSyntax extends md.BlockSyntax {
  const HtmlCommentBlockSyntax();

  static final RegExp _start = RegExp(r'^ {0,3}<!--');

  @override
  RegExp get pattern => _start;

  @override
  md.Node? parse(md.BlockParser parser) {
    var first = true;
    while (!parser.isDone) {
      final line = parser.current.content;
      parser.advance();
      final end = line.indexOf('-->', first ? line.indexOf('<!--') + 4 : 0);
      first = false;
      if (end < 0) continue;
      final rest = line.substring(end + 3).trim();
      return rest.isEmpty ? null : md.Element('p', [md.UnparsedContent(rest)]);
    }
    return null;
  }
}

/// A line of only `<br>` tags, which would otherwise be an HTML block shown
/// as written.
class LineBreakBlockSyntax extends md.BlockSyntax {
  const LineBreakBlockSyntax();

  static final RegExp _line = RegExp(r'^ {0,3}(?:<br\s*/?>\s*)+$', caseSensitive: false);

  @override
  RegExp get pattern => _line;

  @override
  md.Node parse(md.BlockParser parser) {
    final count = RegExp('<br', caseSensitive: false).allMatches(parser.current.content).length;
    parser.advance();
    return md.Element('p', [for (var i = 0; i < count; i++) md.Element.empty('br')]);
  }
}
