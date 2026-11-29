import 'package:markdown/markdown.dart' as md;

/// GitHub-flavoured Markdown plus what the desktop preview adds: `$math$`,
/// `$$display math$$` and `$$` blocks. HTML comments are hidden and `<br>`
/// breaks the line; other raw HTML shows as written.
final md.ExtensionSet inkwellExtensions = md.ExtensionSet(
  [
    const HtmlCommentBlockSyntax(),
    const MathBlockSyntax(),
    ...md.ExtensionSet.gitHubFlavored.blockSyntaxes,
  ],
  [
    HtmlTweaksSyntax(),
    MathInlineSyntax(),
    ...md.ExtensionSet.gitHubFlavored.inlineSyntaxes,
  ],
);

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
/// like "$5 and $10" stay text.
class MathInlineSyntax extends md.InlineSyntax {
  MathInlineSyntax()
      : super(r'\$\$([^\n$]+?)\$\$|\$(?![\s$])((?:\\.|[^\\$\n])+?)(?<![\s\\])\$(?!\d)', startCharacter: 0x24);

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

/// A block that is only an HTML comment, which renders as nothing.
class HtmlCommentBlockSyntax extends md.BlockSyntax {
  const HtmlCommentBlockSyntax();

  static final RegExp _start = RegExp(r'^ {0,3}<!--');

  @override
  RegExp get pattern => _start;

  @override
  md.Node? parse(md.BlockParser parser) {
    while (!parser.isDone) {
      final line = parser.current.content;
      parser.advance();
      if (line.contains('-->')) break;
    }
    return null;
  }
}
