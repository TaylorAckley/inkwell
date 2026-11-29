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

    test('<br> breaks the line', () {
      // The HTML renderer puts a newline after each <br />.
      expect(html('one<br>two<BR/>three'), contains('<p>one<br />\ntwo<br />\nthree</p>'));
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
    });

    test('repeated headings get numbered', () {
      final anchors = HeadingAnchors()
        ..register('Intro')
        ..register('Intro')
        ..register('Intro');
      expect(anchors.slugs, ['intro', 'intro-1', 'intro-2']);
    });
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
