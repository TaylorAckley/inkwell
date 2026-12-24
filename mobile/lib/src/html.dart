import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;
import 'package:markdown/markdown.dart' as md;

// Raw HTML as Markdown nodes, so the renderer draws it like the rest of the
// document. It would otherwise drop HTML blocks without a trace.
//
// Tags with a Markdown equivalent become it. Other tags are dropped and their
// contents kept, except for the ones in `_dropped`.

/// Inline tags, and the Markdown element each becomes (null: just its contents).
const Map<String, String?> _inlineTags = {
  'b': 'strong',
  'strong': 'strong',
  'i': 'em',
  'em': 'em',
  'cite': 'em',
  'var': 'em',
  's': 'del',
  'strike': 'del',
  'del': 'del',
  'code': 'code',
  'kbd': 'code',
  'samp': 'code',
  'tt': 'code',
  'sub': 'sub',
  'sup': 'sup',
  'a': 'a',
  'abbr': null,
  'big': null,
  'font': null,
  'ins': null,
  'label': null,
  'mark': null,
  'picture': null,
  'q': null,
  'small': null,
  'span': null,
  'time': null,
  'u': null,
};

/// Tags whose contents aren't text to read.
const Set<String> _dropped = {
  'iframe', 'math', 'noscript', 'object', 'script', 'select', 'style', 'svg', 'template', 'textarea', 'title', //
};

const Set<String> _headings = {'h1', 'h2', 'h3', 'h4', 'h5', 'h6'};

/// Deeper nesting than this is dropped, so a hostile file can't overflow the stack.
const int _maxDepth = 100;

final RegExp _space = RegExp(r'[ \t\r\n\f]+');

/// A block of raw HTML.
class HtmlBlockSyntax extends md.BlockSyntax {
  const HtmlBlockSyntax();

  static const md.HtmlBlockSyntax _html = md.HtmlBlockSyntax();

  @override
  RegExp get pattern => _html.pattern;

  @override
  bool canEndBlock(md.BlockParser parser) => _html.canEndBlock(parser);

  @override
  md.Node? parse(md.BlockParser parser) {
    final source = _html.parseChildLines(parser).map((line) => line.content).join('\n');
    final blocks = _blocks(html.parseFragment(source).nodes, 0);
    // A lone closing tag, such as </details> after a blank line, is nothing.
    return blocks.isEmpty ? null : md.Element('section', blocks);
  }
}

/// Raw HTML inside a paragraph: `<kbd>Ctrl</kbd>`, `<img …>` and so on, with
/// Markdown still working between the tags. Comments are hidden and `<br>`
/// breaks the line. Unknown tags, such as the `<T>` in `List<T>`, show as
/// written.
class HtmlInlineSyntax extends md.InlineSyntax {
  HtmlInlineSyntax()
      : super(
          '<!--[\\s\\S]*?-->'
          '|<br\\s*/?>'
          '|(<img(?=[\\s/])$_attributes>)'
          '|(<($_names)(?=[\\s>])$_attributes>)([\\s\\S]*?)</\\3\\s*>'
          // Opening or closing tags without their other half.
          '|</?(?:$_names)(?=[\\s/>])$_attributes>',
          startCharacter: 0x3C,
          caseSensitive: false,
        );

  static final String _names = _inlineTags.keys.join('|');
  static const String _attributes = '''(?:"[^"]*"|'[^']*'|[^<>"'])*''';

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final tag = match[3]?.toLowerCase();
    if (match[1] case final image?) {
      if (_image(_element(image)) case final node?) parser.addNode(node);
    } else if (tag != null) {
      final target = _inlineTags[tag];
      final contents = match[4]!;
      final children = target == 'code'
          ? <md.Node>[md.Text(contents)]
          : md.InlineParser(contents, parser.document).parse();
      _wrap(_element(match[2]!), target, children).forEach(parser.addNode);
    } else if (match[0]!.toLowerCase().startsWith('<br')) {
      parser.addNode(md.Element.empty('br'));
    }
    return true;
  }

  static dom.Element _element(String tag) => html.parseFragment(tag).children.first;
}

/// [nodes] as block elements, with runs of text and inline tags as paragraphs.
List<md.Node> _blocks(List<dom.Node> nodes, int depth) {
  if (depth > _maxDepth) return [];
  final out = <md.Node>[];
  var run = <md.Node>[];
  void endRun() {
    if (run.any(_isVisible)) out.add(md.Element('p', run));
    run = [];
  }

  for (final node in nodes) {
    if (node is dom.Element && !_isInline(node)) {
      endRun();
      out.addAll(_block(node, depth + 1));
    } else {
      run.addAll(_inline([node], depth + 1));
    }
  }
  endRun();
  return out;
}

bool _isInline(dom.Element e) =>
    _inlineTags.containsKey(e.localName) || const {'br', 'img', 'input', 'source', 'wbr'}.contains(e.localName);

bool _isVisible(md.Node node) => switch (node) {
      md.Element(tag: 'img') => true,
      md.Element(:final children?) => children.any(_isVisible),
      _ => node.textContent.trim().isNotEmpty,
    };

List<md.Node> _block(dom.Element e, int depth) {
  final tag = e.localName!;
  if (_dropped.contains(tag)) return [];
  if (_headings.contains(tag) || tag == 'summary') {
    final children = _inline(e.nodes, depth);
    if (!children.any(_isVisible)) return [];
    return [tag == 'summary' ? md.Element('p', [md.Element('strong', children)]) : md.Element(tag, children)];
  }
  switch (tag) {
    case 'ul' || 'ol':
      final list = md.Element(tag, [for (final item in e.children) md.Element('li', _blocks(item.nodes, depth + 1))]);
      final start = int.tryParse(e.attributes['start'] ?? '');
      if (tag == 'ol' && start != null) list.attributes['start'] = '$start';
      return [list];
    case 'blockquote':
      return [md.Element(tag, _blocks(e.nodes, depth))];
    case 'pre':
      // The renderer tells a code block from inline code by its line break.
      final code = md.Element.text('code', '${e.text.trimRight()}\n');
      final language = e.querySelector('code')?.className ?? '';
      if (language.startsWith('language-')) code.attributes['class'] = language;
      return [md.Element(tag, [code])];
    case 'hr':
      return [md.Element.empty(tag)];
    case 'table':
      return _table(e, depth);
  }
  return _blocks(e.nodes, depth);
}

/// A table whose rows all have the same number of cells and whose cells hold
/// only inline content, which is all the renderer can draw.
List<md.Node> _table(dom.Element table, int depth) {
  final out = <md.Node>[];
  final rows = <dom.Element>[];
  for (final child in table.children) {
    switch (child.localName) {
      case 'tr':
        rows.add(child);
      case 'thead' || 'tbody' || 'tfoot':
        rows.addAll(child.children.where((e) => e.localName == 'tr'));
      case 'caption':
        out.addAll(_blocks(child.nodes, depth));
    }
  }
  final columns = rows.fold(0, (most, row) => row.children.length > most ? row.children.length : most);
  if (columns == 0) return out;

  md.Element convert(dom.Element row, String tag) {
    final cells = [
      for (final cell in row.children)
        _withAlign(md.Element(tag, _inline(cell.nodes, depth)), cell.attributes['align']?.toLowerCase()),
    ];
    while (cells.length < columns) {
      cells.add(md.Element(tag, []));
    }
    return md.Element('tr', cells);
  }

  final hasHeader = rows.first.children.every((cell) => cell.localName == 'th');
  final body = [for (final row in hasHeader ? rows.skip(1) : rows) convert(row, 'td')];
  out.add(md.Element('table', [
    if (hasHeader) md.Element('thead', [convert(rows.first, 'th')]),
    if (body.isNotEmpty) md.Element('tbody', body),
  ]));
  return out;
}

md.Element _withAlign(md.Element cell, String? align) {
  if (const {'left', 'center', 'right'}.contains(align)) cell.attributes['align'] = align!;
  return cell;
}

/// [nodes] as inline elements. Blocks among them are reduced to their text.
List<md.Node> _inline(List<dom.Node> nodes, int depth) {
  if (depth > _maxDepth) return [];
  final out = <md.Node>[];
  for (final node in nodes) {
    if (node is dom.Text) {
      out.add(md.Text(node.data.replaceAll(_space, ' ')));
    } else if (node is dom.Element && !_dropped.contains(node.localName)) {
      final tag = node.localName!;
      if (tag == 'br') {
        out.add(md.Element.empty('br'));
      } else if (tag == 'img') {
        if (_image(node) case final image?) out.add(image);
      } else if (_inlineTags.containsKey(tag)) {
        out.addAll(_wrap(node, _inlineTags[tag], _inline(node.nodes, depth + 1)));
      } else {
        // Keep the words of neighbouring blocks apart.
        out.addAll([md.Text(' '), ..._inline(node.nodes, depth + 1), md.Text(' ')]);
      }
    }
  }
  return out;
}

/// [children] in the Markdown element [target], or as they are without one.
List<md.Node> _wrap(dom.Element source, String? target, List<md.Node> children) {
  final href = source.attributes['href'];
  if (target == null || children.isEmpty || (target == 'a' && href == null)) return children;
  // The renderer styles code by its text, so `<kbd><b>P</b></kbd>` is just P.
  final element = target == 'code'
      ? md.Element.text(target, children.map((node) => node.textContent).join().replaceAll(_space, ' '))
      : md.Element(target, children);
  if (target == 'a') element.attributes['href'] = href!;
  return [element];
}

md.Element? _image(dom.Element source) {
  final src = source.attributes['src'];
  if (src == null || src.isEmpty) return null;
  final image = md.Element.empty('img')..attributes['src'] = src;
  if (source.attributes['alt'] case final alt?) image.attributes['alt'] = alt;
  final width = double.tryParse((source.attributes['width'] ?? '').replaceFirst(RegExp(r'px$'), ''));
  if (width != null && width > 0) image.attributes['title'] = imageTitleForWidth(width);
  return image;
}

/// The renderer hands an image's title to our image builder but not its other
/// attributes, so an HTML image's width travels as the title, which the
/// viewer doesn't otherwise show.
String imageTitleForWidth(double width) => 'width=$width';

double? widthFromImageTitle(String? title) =>
    title != null && title.startsWith('width=') ? double.tryParse(title.substring('width='.length)) : null;
