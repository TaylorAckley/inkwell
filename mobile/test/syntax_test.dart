import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkwell_viewer/src/anchors.dart';
import 'package:inkwell_viewer/src/markdown_view.dart';
import 'package:inkwell_viewer/src/syntax.dart';
import 'package:markdown/markdown.dart' as md;

String html(String markdown) => md.markdownToHtml(markdown, extensionSet: inkwellExtensions);

void main() {
  group('math', () {
    test('inline and display dollars', () {
      expect(html(r'Area is $\pi r^2$.'), contains(r'<math>\pi r^2</math>'));
      expect(html(r'Sum: $$a + b$$'), contains('<math display="true">a + b</math>'));
    });

    test(r'$$ blocks', () {
      expect(html('\$\$\n\\frac{a}{b}\n\$\$\n\nAfter'), allOf(contains(r'<math display="true">\frac{a}{b}</math>'), contains('<p>After</p>')));
    });

    test(r'escaped dollars inside $$display math$$', () {
      expect(html(r'Cost: $$\text{cost \$5}$$'), contains(r'<math display="true">\text{cost \$5}</math>'));
    });

    test('prices and escaped dollars stay text', () {
      expect(html(r'It costs $5 and $10.'), isNot(contains('<math')));
      expect(html(r'Price: \$x\$'), isNot(contains('<math')));
      expect(html(r'Not math: $ x $'), isNot(contains('<math')));
    });

    test('dollars in code stay code', () {
      expect(html(r'Run `echo $HOME$`'), isNot(contains('<math')));
    });
  });

  group('html', () {
    test('comments are hidden', () {
      expect(html('Before\n\n<!-- a\nhidden note -->\n\nAfter'), isNot(contains('hidden')));
      expect(html('Inline <!-- gone --> text'), isNot(contains('gone')));
    });

    test('text after a closing comment is kept', () {
      expect(html('<!-- note -->Visible'), allOf(contains('<p>Visible</p>'), isNot(contains('note'))));
      expect(html('<!-- a\nb --> Shown **bold**'), contains('<p>Shown <strong>bold</strong></p>'));
    });

    test('<br> breaks the line', () {
      // The HTML renderer puts a newline after each <br />.
      expect(html('one<br>two<BR/>three'), contains('<p>one<br />\ntwo<br />\nthree</p>'));
    });

    test('a line of only <br> tags breaks lines instead of showing them', () {
      final out = html('<br>\n\nText\n\n<br/> <br>');
      expect(out, isNot(contains('&lt;br')));
      expect('<br />'.allMatches(out).length, 3);
    });
  });

  test('GitHub-flavoured extensions are on', () {
    final out = html('| a |\n| - |\n| b |\n\n- [x] done\n\n~~gone~~\n\nNote[^1].\n\n[^1]: Text.');
    expect(out, allOf(contains('<table>'), contains('checkbox'), contains('<del>gone</del>'), contains('footnote')));
  });

  group('slugify', () {
    test('matches the desktop app', () {
      expect(slugify('Hello, World!'), 'hello-world');
      expect(slugify('Café au lait'), 'café-au-lait');
      expect(slugify('snake_case and-dash'), 'snake_case-and-dash');
      // Vowel signs aren't letters, but the desktop keeps them.
      expect(slugify('हिंदी गाइड'), 'हिंदी-गाइड');
    });

    test('repeated headings get numbered', () {
      expect(HeadingAnchors(['Intro', 'Intro', 'Intro']).slugs, ['intro', 'intro-1', 'intro-2']);
      expect(HeadingAnchors(['Intro', 'Intro-1', 'Intro']).slugs, ['intro', 'intro-1', 'intro-2']);
    });

    test('many repeated headings stay fast', () {
      final anchors = HeadingAnchors(List.filled(20000, 'Intro'));
      expect(anchors.slugs.last, 'intro-19999');
    });

    test('every render pass gets the same keys', () {
      final anchors = HeadingAnchors(['A', 'B']);
      final first = [anchors.register(), anchors.register()];
      final second = [anchors.register(), anchors.register()];
      expect(second, first);
      expect(first.toSet().length, 2);
    });
  });

  test('DocumentParts finds the headings the renderer draws', () {
    const doc = '# One\n\n> ## Two *em*\n\n```\n# not a heading\n```\n\nThree\n=====\n\n- ### Four';
    final headings = DocumentParts.of(doc).headings;
    expect([for (final h in headings) (h.level, h.text)], [(1, 'One'), (2, 'Two em'), (1, 'Three'), (3, 'Four')]);
  });

  group('highlightCode', () {
    const base = TextStyle();

    test('highlights a known language', () {
      final span = highlightCode('final x = 1; // one', 'dart', base, const {'keyword': TextStyle(color: Color(0xFF000001))});
      expect(span.toPlainText(), 'final x = 1; // one');
      expect(span.children, isNotEmpty);
    });

    test('leaves unknown languages plain', () {
      final span = highlightCode('graph TD; A-->B', 'mermaid', base, const {});
      expect(span.toPlainText(), 'graph TD; A-->B');
      expect(span.children, isNull);
    });
  });
}
