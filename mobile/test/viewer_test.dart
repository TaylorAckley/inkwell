import 'dart:convert';

// The same Material as the app, see lib/main.dart.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkwell_viewer/main.dart';
import 'package:inkwell_viewer/src/file_channel.dart';

const MethodChannel channel = MethodChannel(FileChannel.name);

const String sample = r'''
---
title: Front matter
---
# Heading One

Some **bold** text, `code`, a [link](#heading-two) and $x^2$.

## Heading Two

| Name | Value |
| ---- | ----- |
| Cell | 1     |

- [x] done
- [ ] todo

```dart
void main() => print('hi');
```

```mermaid
graph TD; A-->B
```

$$
\frac{a}{b}
$$

> A quote

Footnote[^1].

[^1]: The note.

![Local picture](images/pic.png)

<!-- hidden comment -->
''';

Map<String, Object?> file(String name, String text) => {'name': name, 'bytes': Uint8List.fromList(utf8.encode(text))};

/// Answers the channel like MainActivity.kt: [initial] for initialFile,
/// [picked] for pickFile.
void mockAndroid(WidgetTester tester, {Object? initial, Object? picked}) {
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (call) async {
    switch (call.method) {
      case 'initialFile':
        return initial;
      case 'pickFile':
        return picked;
    }
    return null;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
}

/// A message from MainActivity.kt to Dart, such as fileOpened.
Future<void> fromAndroid(WidgetTester tester, String method, [Object? arguments]) async {
  final message = const StandardMethodCodec().encodeMethodCall(MethodCall(method, arguments));
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(channel.name, message, (_) {});
}

/// Opens [markdown] in a fresh app.
Future<void> open(WidgetTester tester, String markdown) async {
  mockAndroid(tester, initial: file('notes.md', markdown));
  await tester.pumpWidget(InkwellViewerApp(files: FileChannel()));
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

final String filler = List.filled(80, 'Filler paragraph.').join('\n\n');

Finder text(String value) => find.text(value, findRichText: true);

void main() {
  testWidgets('started from the launcher, it asks for a file', (tester) async {
    mockAndroid(tester);
    await tester.pumpWidget(InkwellViewerApp(files: FileChannel()));
    await tester.pumpAndSettle();

    expect(text('Open a Markdown file'), findsOneWidget);
    expect(text('Open file'), findsOneWidget);
  });

  testWidgets('renders the file it was opened with', (tester) async {
    mockAndroid(tester, initial: file('notes.md', sample));
    await tester.pumpWidget(InkwellViewerApp(files: FileChannel()));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(text('notes.md'), findsOneWidget);
    expect(text('Heading One'), findsOneWidget);
    expect(text('Heading Two'), findsOneWidget);
    expect(text('Cell'), findsOneWidget);
    expect(text('Local picture'), findsOneWidget);
    expect(find.textContaining('Front matter', findRichText: true), findsNothing);
    expect(find.textContaining('hidden comment', findRichText: true), findsNothing);
    expect(find.textContaining('graph TD', findRichText: true), findsOneWidget);
  });

  testWidgets('a #heading link scrolls to the heading', (tester) async {
    final long = '[Go to end](#the-end)\n\n${List.filled(80, 'Filler paragraph.').join('\n\n')}\n\n## The End\n';
    mockAndroid(tester, initial: file('long.md', long));
    await tester.pumpWidget(InkwellViewerApp(files: FileChannel()));
    await tester.pumpAndSettle();

    expect(text('The End').hitTestable(), findsNothing);
    await tester.tap(text('Go to end'));
    await tester.pumpAndSettle();
    expect(text('The End').hitTestable(), findsOneWidget);
  });

  testWidgets('#heading links still scroll after the theme changes', (tester) async {
    final long = '[Go to end](#the-end)\n\n${List.filled(80, 'Filler paragraph.').join('\n\n')}\n\n## The End\n';
    mockAndroid(tester, initial: file('long.md', long));
    await tester.pumpWidget(InkwellViewerApp(files: FileChannel()));
    await tester.pumpAndSettle();

    // Switching to dark makes flutter_markdown_plus reparse the document.
    tester.platformDispatcher.platformBrightnessTestValue = .dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    await tester.pumpAndSettle();

    await tester.tap(text('Go to end'));
    await tester.pumpAndSettle();
    expect(text('The End').hitTestable(), findsOneWidget);
  });

  testWidgets('ignores a slow load that a newer one overtook', (tester) async {
    mockAndroid(tester, initial: file('first.md', '# First'));
    await tester.pumpWidget(InkwellViewerApp(files: FileChannel()));
    await tester.pumpAndSettle();

    await fromAndroid(tester, 'fileLoading');
    await fromAndroid(tester, 'fileOpened', {...file('stale.md', '# Stale'), 'superseded': true});
    await tester.pump();
    expect(text('Stale'), findsNothing);

    await fromAndroid(tester, 'fileOpened', file('newest.md', '# Newest'));
    await tester.pumpAndSettle();
    expect(text('Newest'), findsOneWidget);
  });

  testWidgets('shows why a file could not be opened', (tester) async {
    mockAndroid(tester, initial: {'name': 'huge.md', 'error': 'too_large'});
    await tester.pumpWidget(InkwellViewerApp(files: FileChannel()));
    await tester.pumpAndSettle();

    expect(text("Couldn't open this file"), findsOneWidget);
    expect(find.textContaining('too big', findRichText: true), findsOneWidget);
  });

  testWidgets('opens a file picked from the system picker', (tester) async {
    mockAndroid(tester, picked: file('picked.md', '# Picked'));
    await tester.pumpWidget(InkwellViewerApp(files: FileChannel()));
    await tester.pumpAndSettle();

    await tester.tap(text('Open file'));
    await tester.pumpAndSettle();
    expect(text('Picked'), findsOneWidget);
    expect(text('picked.md'), findsOneWidget);
  });

  testWidgets('switches to a file opened from another app while running', (tester) async {
    mockAndroid(tester, initial: file('first.md', '# First'));
    await tester.pumpWidget(InkwellViewerApp(files: FileChannel()));
    await tester.pumpAndSettle();

    await fromAndroid(tester, 'fileLoading');
    await tester.pump();
    await fromAndroid(tester, 'fileOpened', file('second.md', '# Second'));
    await tester.pumpAndSettle();

    expect(text('Second'), findsOneWidget);
    expect(text('First'), findsNothing);
  });

  testWidgets('inline math stays in its sentence', (tester) async {
    await open(tester, r'Before $x^2$ after.');
    // One run of text, with the math as an object in it.
    expect(find.textContaining(RegExp('^Before \uFFFC after\\.\$'), findRichText: true), findsOneWidget);
  });

  testWidgets('math works in tables, headings and large text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await open(tester, '# Sum \$\\sum_i x_i\$\n\n| \$a\$ | b |\n| - | - |\n| 1 | \$\\frac{1}{2}\$ and H<sub>2</sub>O |');
    expect(find.textContaining(r'\sum', findRichText: true), findsNothing);
  });

  testWidgets('headings and quotes span the page', (tester) async {
    await open(tester, '# Hi\n\n> Quote\n\n${'word ' * 60}');
    final page = tester.getSize(find.textContaining('word word', findRichText: true)).width;
    final rule = find.ancestor(of: text('Hi'), matching: find.byType(DecoratedBox)).first;
    final quote = find.ancestor(of: text('Quote'), matching: find.byType(DecoratedBox)).first;
    expect(tester.getSize(rule).width, greaterThanOrEqualTo(page));
    expect(tester.getSize(quote).width, greaterThanOrEqualTo(page));
  });

  testWidgets('links in headings work', (tester) async {
    await open(tester, '# See [the end](#the-end)\n\n$filler\n\n## The End\n');
    await tester.tapOnText(find.textRange.ofSubstring('the end'));
    await tester.pumpAndSettle();
    expect(text('The End').hitTestable(), findsOneWidget);
  });

  testWidgets('a footnote opens over the page, and its links work', (tester) async {
    await open(tester, 'Claim[^a].\n\n$filler\n\n## Proof\n\n$filler\n\n[^a]: Some *note*, see [proof](#proof).\n');
    await tester.tap(text('1').hitTestable());
    await tester.pumpAndSettle();
    expect(text('Footnote 1'), findsOneWidget);
    Finder inSheet(String value) =>
        find.descendant(of: find.byType(BottomSheet), matching: find.textContaining(value, findRichText: true));
    expect(inSheet('Some note, see proof.'), findsOneWidget);
    expect(inSheet('↩'), findsNothing);
    expect(text('Proof').hitTestable(), findsNothing);

    await tester.tapOnText(find.textRange.ofSubstring('proof', descendentOf: find.byType(BottomSheet)));
    await tester.pumpAndSettle();
    expect(text('Footnote 1'), findsNothing);
    expect(text('Proof').hitTestable(), findsOneWidget);
  });

  testWidgets("a footnote's ↩ goes back to where it was used", (tester) async {
    await open(tester, '$filler\n\nClaim[^a].\n\n$filler\n\n[^a]: Note.\n');
    await tester.scrollUntilVisible(find.textContaining('↩', findRichText: true), 2000, maxScrolls: 20);
    await tester.pumpAndSettle();
    expect(find.textContaining('Claim', findRichText: true).hitTestable(), findsNothing);
    await tester.tapOnText(find.textRange.ofSubstring('↩'));
    await tester.pumpAndSettle();
    expect(text('1').hitTestable(), findsOneWidget);
  });

  testWidgets('the outline lists the headings and jumps to one', (tester) async {
    await open(tester, '# Top\n\n$filler\n\n## Middle `code`\n\n$filler\n\n## Last\n\n$filler');
    await tester.tap(find.byTooltip('Outline'));
    await tester.pumpAndSettle();
    await tester.tap(text('Middle code').hitTestable());
    await tester.pumpAndSettle();
    expect(text('Middle code').hitTestable(), findsOneWidget);
    expect(text('Last').hitTestable(), findsNothing);

    // Opened again, it marks the section on screen.
    await tester.tap(find.byTooltip('Outline'));
    await tester.pumpAndSettle();
    final selected = find.byWidgetPredicate((w) => w is Semantics && w.properties.selected == true && w.properties.button == true);
    expect(find.descendant(of: selected, matching: text('Middle code')), findsOneWidget);
  });

  testWidgets('a file opened from another app closes the outline', (tester) async {
    await open(tester, '# First');
    await tester.tap(find.byTooltip('Outline'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);

    await fromAndroid(tester, 'fileOpened', file('second.md', '# Second'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(text('Second'), findsOneWidget);
  });

  testWidgets('no outline button without headings', (tester) async {
    await open(tester, 'Just text.');
    expect(find.byTooltip('Outline'), findsNothing);
  });

  testWidgets('copies a code block', (tester) async {
    String? copied;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));

    await open(tester, '```sh\nnpm install\nnpm run dev\n```');
    await tester.tap(find.byTooltip('Copy code'));
    await tester.pump();
    expect(copied, 'npm install\nnpm run dev');
    expect(find.byTooltip('Copied'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(find.byTooltip('Copy code'), findsOneWidget);
  });

  testWidgets('shows raw HTML and SVG images', (tester) async {
    final svg = base64.encode(utf8.encode('<svg xmlns="http://www.w3.org/2000/svg" width="300" height="300"/>'));
    await open(tester, '<div align="center">\n<img src="data:image/svg+xml;base64,$svg" width="48">\n<h1>Logo</h1>\n</div>');
    expect(text('Logo'), findsOneWidget);
    expect(find.byType(SvgPicture), findsOneWidget);
    expect(tester.getSize(find.byType(SvgPicture)).width, 48);
    expect(find.byTooltip('Outline'), findsOneWidget);
  });
}
