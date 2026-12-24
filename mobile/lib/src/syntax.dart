import 'dart:convert';

import 'package:markdown/markdown.dart' as md;

import 'html.dart';

/// GitHub-flavoured Markdown plus what the desktop preview adds: `$math$`,
/// `$$display math$$`, `$$` blocks and raw HTML (see html.dart).
final md.ExtensionSet inkwellExtensions = md.ExtensionSet(
  [
    const HtmlCommentBlockSyntax(),
    const LineBreakBlockSyntax(),
    const MathBlockSyntax(),
    const HtmlBlockSyntax(),
    ...md.ExtensionSet.gitHubFlavored.blockSyntaxes,
    // The standard syntaxes, but for the last one.
    const md.EmptyBlockSyntax(),
    const md.SetextHeaderSyntax(),
    const md.HeaderSyntax(),
    const md.CodeBlockSyntax(),
    const md.BlockquoteSyntax(),
    const md.HorizontalRuleSyntax(),
    const md.UnorderedListSyntax(),
    const md.OrderedListSyntax(),
    const md.LinkReferenceDefinitionSyntax(),
    const ParagraphSyntax(),
  ],
  [
    HtmlInlineSyntax(),
    MathInlineSyntax(),
    ...md.ExtensionSet.gitHubFlavored.inlineSyntaxes,
  ],
);

/// [markdown] as the elements flutter_markdown_plus draws.
List<md.Node> parseMarkdown(String markdown) => md.Document(
      extensionSet: inkwellExtensions,
      withDefaultBlockSyntaxes: false,
      encodeHtml: false,
    ).parseLines(const LineSplitter().convert(markdown));

/// A paragraph, ended early when it gets extremely long: a log file, say,
/// that has no blank lines. The time to parse the text in a paragraph grows
/// with the square of its length.
class ParagraphSyntax extends md.ParagraphSyntax {
  const ParagraphSyntax();

  static const int _maxLength = 16 * 1024;

  @override
  md.Node? parse(md.BlockParser parser) {
    final text = StringBuffer(parser.current.content);
    parser.advance();
    while (!parser.isDone && text.length < _maxLength) {
      final next = interruptedBy(parser);
      // The lines so far are a heading, underlined with === or ---.
      if (next is md.SetextHeaderSyntax) return null;
      if (next != null) break;
      text.write('\n${parser.current.content}');
      parser.advance();
    }
    return md.Element('p', [md.UnparsedContent(text.toString().trimRight())]);
  }
}

const Set<String> headingTags = {'h1', 'h2', 'h3', 'h4', 'h5', 'h6'};

/// The language of a fenced code block's `code` element, if it has one.
String? codeLanguage(md.Node code) {
  final cls = code is md.Element ? code.attributes['class'] : null;
  return cls != null && cls.startsWith('language-') ? cls.substring('language-'.length) : null;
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
