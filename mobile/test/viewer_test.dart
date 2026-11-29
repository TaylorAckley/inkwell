import 'dart:convert';

import 'package:flutter/services.dart';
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
}
