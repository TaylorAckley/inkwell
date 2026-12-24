import 'package:flutter_test/flutter_test.dart';
import 'package:inkwell_viewer/src/html.dart';
import 'package:inkwell_viewer/src/syntax.dart';
import 'package:markdown/markdown.dart' as md;

/// [markdown]'s nodes as compact HTML, without the wrapper around a raw HTML
/// block or the line breaks the package's own renderer adds.
String parsed(String markdown) {
  String write(md.Node node) {
    if (node is! md.Element) return node.textContent;
    final children = (node.children ?? const []).map(write).join();
    if (node.tag == 'section') return children;
    final attributes = node.attributes.entries.map((a) => ' ${a.key}="${a.value}"').join();
    return '<${node.tag}$attributes>$children</${node.tag}>';
  }

  return parseMarkdown(markdown).map(write).join();
}

void main() {
  group('HTML blocks', () {
    test('keep their text, headings, links and images', () {
      final out = parsed(
        '<div align="center">\n  <img src="https://x.test/logo.png" alt="Logo" width="40">\n'
        '  <h1>Title</h1>\n  <p>By <a href="https://x.test">me</a> &amp; <b>co</b></p>\n</div>\n\nAfter',
      );
      expect(out, contains('<img src="https://x.test/logo.png" alt="Logo" title="${imageTitleForWidth(40)}"></img>'));
      expect(out, contains('<h1>Title</h1><p>By <a href="https://x.test">me</a> & <strong>co</strong></p>'));
      expect(out, endsWith('<p>After</p>'));
    });

    test('<details> shows its summary and contents, with Markdown in them', () {
      expect(
        parsed('<details><summary>More</summary>\n\nHidden **text**.\n\n</details>'),
        '<p><strong>More</strong></p><p>Hidden <strong>text</strong>.</p>',
      );
    });

    test('inside lists and quotes', () {
      expect(parsed('> <p>quoted</p>'), '<blockquote><p>quoted</p></blockquote>');
      expect(parsed('- item\n  <div>in list</div>'), contains('<p>in list</p>'));
    });

    test('lists, code and rules', () {
      expect(parsed('<ol start="3"><li>a</li><li>b</li></ol>'), '<ol start="3"><li><p>a</p></li><li><p>b</p></li></ol>');
      expect(parsed('<ol start="x"><li>a</li></ol>'), '<ol><li><p>a</p></li></ol>');
      expect(parsed('<pre>one\n  two</pre>'), '<pre><code>one\n  two\n</code></pre>');
      expect(parsed('a\n\n<hr>\n\nb'), '<p>a</p><hr></hr><p>b</p>');
    });

    test('table rows are padded to the same length', () {
      expect(
        parsed('<table><tr><th>A</th><th align="right">B</th></tr><tr><td>1</td></tr></table>'),
        '<table><thead><tr><th>A</th><th align="right">B</th></tr></thead><tbody><tr><td>1</td><td></td></tr></tbody></table>',
      );
    });

    test('a table in a table becomes text, which is all a cell can hold', () {
      final out = parsed('<table><tr><td><table><tr><td>inner</td></tr></table></td></tr></table>');
      expect('<table>'.allMatches(out).length, 1);
      expect(out, contains('inner'));
    });

    test('scripts and styles are dropped', () {
      expect(parsed('<script>\nalert(1)\n</script>\n\n<style>\np { color: red }\n</style>\n\nText'), '<p>Text</p>');
    });

    test('very deep nesting is cut off instead of overflowing the stack', () {
      expect(parsed('${'<div>' * 5000}deep${'</div>' * 5000}\n\nAfter'), '<p>After</p>');
    });
  });

  group('inline HTML', () {
    test('formats like Markdown', () {
      expect(parsed('Press <kbd>Ctrl</kbd>+<B>P</B>'), '<p>Press <code>Ctrl</code>+<strong>P</strong></p>');
      expect(parsed('H<sub>2</sub>O, x<sup>2</sup>'), '<p>H<sub>2</sub>O, x<sup>2</sup></p>');
      expect(parsed('<a href="https://x.test">a *link*</a>'), '<p><a href="https://x.test">a <em>link</em></a></p>');
      expect(parsed('Pic <img src="https://x.test/a.png">'), '<p>Pic <img src="https://x.test/a.png"></img></p>');
    });

    test('drops tags it only needs the text of, and unpaired ones', () {
      expect(parsed('a <span style="color: red">red</span> word'), '<p>a red word</p>');
      expect(parsed('an <b>unclosed tag'), '<p>an unclosed tag</p>');
    });

    test('leaves code, comparisons, generics and email links alone', () {
      expect(parsed('`<b>x</b>`'), '<p><code><b>x</b></code></p>');
      expect(parsed('a < b and List<T>'), '<p>a < b and List<T></p>');
      expect(parsed('<a@b.test>'), contains('mailto:a@b.test'));
    });
  });

  test('image widths survive the trip through the title', () {
    expect(widthFromImageTitle(imageTitleForWidth(48)), 48);
    expect(widthFromImageTitle('A title'), isNull);
    expect(widthFromImageTitle(null), isNull);
  });
}
