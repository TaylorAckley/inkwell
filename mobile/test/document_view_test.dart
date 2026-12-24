// The same Material as the app, see lib/main.dart.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkwell_viewer/main.dart';
import 'package:inkwell_viewer/src/document.dart';
import 'package:inkwell_viewer/src/document_view.dart';
import 'package:inkwell_viewer/src/file_channel.dart';
import 'package:inkwell_viewer/src/markdown_view.dart';

import 'helpers.dart';

/// Sections 0 to [sections] - 1, about 300 bytes each.
String long(int sections) => [
      for (var i = 0; i < sections; i++) '## Section $i\n\n${'Words to fill up section $i. ' * 9}',
    ].join('\n\n');

DocumentViewState view(WidgetTester tester) => tester.state(find.byType(DocumentView));

ScrollPosition position(WidgetTester tester) =>
    tester.state<ScrollableState>(find.descendant(of: find.byType(DocumentView), matching: find.byType(Scrollable)).first).position;

/// Runs [action], which waits for frames, to its end.
Future<void> settle(WidgetTester tester, Future<void> action) async {
  var done = false;
  action.whenComplete(() => done = true);
  while (!done) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  await tester.pumpAndSettle();
}

/// Waits for a document parsed on another isolate.
Future<void> waitForDocument(WidgetTester tester) async {
  for (var i = 0; i < 500 && find.byType(CircularProgressIndicator).evaluate().isNotEmpty; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

/// What's copied from now on.
List<String> mockClipboard(WidgetTester tester) {
  final copied = <String>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map)['text'] as String);
    return null;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
  return copied;
}

void main() {
  group('a long document', () {
    testWidgets('is laid out only around the screen', (tester) async {
      await open(tester, long(200));
      final drawn = find.byType(MarkdownElementView, skipOffstage: false).evaluate().length;
      expect(drawn, inInclusiveRange(5, 60));
    });

    testWidgets('starts at the top and ends at the bottom', (tester) async {
      await open(tester, long(200));
      expect(position(tester).pixels, 0);
      expect(position(tester).minScrollExtent, 0);
    });

    testWidgets('jumps to a heading far away, and back', (tester) async {
      await open(tester, long(200));
      await settle(tester, view(tester).scrollToHeading(150));
      expect(tester.takeException(), isNull);
      expect(text('Section 150').hitTestable(), findsOneWidget);
      expect(text('Section 149').hitTestable(), findsNothing);
      expect(view(tester).currentHeading(), 150);

      // Both ways from there still work.
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 300));
      await tester.pumpAndSettle();
      expect(text('Section 149').hitTestable(), findsOneWidget);

      await settle(tester, view(tester).scrollToFragment('section-0'));
      expect(text('Section 0').hitTestable(), findsOneWidget);
      expect(view(tester).currentHeading(), 0);
    });

    testWidgets('fills the screen after a jump to its last heading', (tester) async {
      await open(tester, long(200));
      await settle(tester, view(tester).scrollToHeading(199));
      expect(text('Section 199').hitTestable(), findsOneWidget);
      expect(position(tester).pixels, position(tester).maxScrollExtent);
      final end = tester.getRect(find.textContaining('up section 199', findRichText: true)).bottom;
      final screen = tester.getRect(find.byType(DocumentView)).bottom;
      expect(end, closeTo(screen - 48, 1));
    });

    testWidgets('does not overshoot a short last section after a tall block', (tester) async {
      final list = [for (var i = 0; i < 20; i++) '- Item $i ${'and more ' * 30}'].join('\n');
      await open(tester, '${long(100)}\n\n$list\n\n## Last\n\nThe end.\n\nReally.');
      var done = false;
      view(tester).scrollToFragment('last').whenComplete(() => done = true);
      while (!done) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      // It's there right away, without sliding back from past the end.
      await tester.pump(const Duration(milliseconds: 16));
      expect(text('Last').hitTestable(), findsOneWidget);
      final top = tester.getTopLeft(text('Last')).dy;
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(text('Last')).dy, top);
      expect(position(tester).pixels, position(tester).maxScrollExtent);
    });

    testWidgets("a footnote's ↩ finds its way back", (tester) async {
      await open(tester, 'Claim[^a].\n\n${long(200)}\n\n[^a]: Note.\n');
      await settle(tester, view(tester).scrollToHeading(199));
      await tester.tapOnText(find.textRange.ofSubstring('↩'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Claim', findRichText: true).hitTestable(), findsOneWidget);
    });
  });

  group('copying a selection', () {
    Future<String> copyAll(WidgetTester tester) async {
      final copied = mockClipboard(tester);
      final region = tester.state<SelectableRegionState>(find.byType(SelectableRegion));
      region.selectAll();
      await tester.pump();
      region.contextMenuButtonItems.firstWhere((item) => item.type == ContextMenuButtonType.copy).onPressed!();
      await tester.pumpAndSettle();
      return copied.single;
    }

    testWidgets('gets all of a short document', (tester) async {
      await open(tester, long(60));
      expect(text('Section 59').hitTestable(), findsNothing);
      final copied = await copyAll(tester);
      expect(copied, startsWith('Section 0\n\nWords to fill up section 0.'));
      expect(copied, contains('section 29.\n\nSection 30\n\nWords'));
      expect(copied, endsWith('Words to fill up section 59.'));
    });

    testWidgets('keeps spaces at the end', (tester) async {
      await open(tester, '```\nx  \n```');
      expect(await copyAll(tester), 'x  ');
    });

    testWidgets('keeps a line break at the end of a part of long code', (tester) async {
      final code = [for (var i = 0; i < 180; i++) i == 99 ? '' : 'line $i'].join('\n');
      await open(tester, '```\n$code\n```');
      expect(await copyAll(tester), code);
    });

    testWidgets('gets only what was selected', (tester) async {
      await open(tester, 'First words here.\n\nSecond words here.\n\nThird.');
      final copied = mockClipboard(tester);
      final first = tester.getRect(text('First words here.'));
      final second = tester.getRect(text('Second words here.'));
      final finger = await tester.startGesture(first.centerLeft + const Offset(5, 0));
      await tester.pump(const Duration(seconds: 1));
      await finger.moveTo(second.centerLeft + const Offset(5, 0));
      await tester.pump();
      await finger.up();
      await tester.pumpAndSettle();
      await tester.tap(text('Copy'));
      await tester.pumpAndSettle();
      expect(copied, ['First words here.\n\nSecond']);
    });

    testWidgets('keeps every line of long code', (tester) async {
      final code = [for (var i = 0; i < 250; i++) 'line $i'].join('\n');
      await open(tester, 'Before\n\n```\n$code\n```\n\nAfter');
      expect(await copyAll(tester), 'Before\n\n$code\n\nAfter');
    });
  });

  group('parsed in the background', () {
    // Over the size that's parsed right away.
    final big = '# Big\n\n${long(400)}';

    testWidgets('a big file opens', (tester) async {
      mockAndroid(tester, initial: file('big.md', big));
      await tester.pumpWidget(InkwellViewerApp(files: FileChannel()));
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await waitForDocument(tester);
      expect(text('Big'), findsOneWidget);
    });

    testWidgets('a big binary file is refused', (tester) async {
      mockAndroid(tester, initial: {'name': 'photo.md', 'bytes': Uint8List(100 * 1024)});
      await tester.pumpWidget(InkwellViewerApp(files: FileChannel()));
      await waitForDocument(tester);
      expect(find.textContaining("doesn't look like text", findRichText: true), findsOneWidget);
    });

    testWidgets('a file that breaks the parser shows an error', (tester) async {
      mockAndroid(tester, initial: file('deep.md', '>' * 80000));
      await tester.pumpWidget(InkwellViewerApp(files: FileChannel()));
      await waitForDocument(tester);
      expect(find.textContaining("Inkwell couldn't show deep.md"), findsOneWidget);
    });

    testWidgets('a file opened meanwhile wins', (tester) async {
      mockAndroid(tester, initial: file('big.md', big));
      await tester.pumpWidget(InkwellViewerApp(files: FileChannel()));
      await tester.pump();
      await fromAndroid(tester, 'fileLoading');
      await fromAndroid(tester, 'fileOpened', file('small.md', '# Small'));
      await tester.pumpAndSettle();
      expect(text('Small'), findsOneWidget);

      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 500)));
      await tester.pumpAndSettle();
      expect(text('Small'), findsOneWidget);
      expect(text('Big'), findsNothing);
    });

    testWidgets('a file still being read keeps the spinner up', (tester) async {
      mockAndroid(tester, initial: file('big.md', big));
      await tester.pumpWidget(InkwellViewerApp(files: FileChannel()));
      await tester.pump();
      await fromAndroid(tester, 'fileLoading');
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 500)));
      await tester.pump();
      expect(text('Big'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    });
  });

  testWidgets('a footnote in the header of a long table works in every copy of it', (tester) async {
    final rows = [for (var i = 0; i < 120; i++) '| row $i |'].join('\n');
    final document = '| Name[^a] |\n| - |\n$rows\n\n[^a]: The note';
    expect(MarkdownDocument.parse(document).footnoteRefs['fnref-a']!.block, 0);

    tester.view.physicalSize = const Size(1200, 24000);
    addTearDown(tester.view.resetPhysicalSize);
    await open(tester, document);
    expect(tester.takeException(), isNull);
    expect(find.byType(Table), findsNWidgets(3));
    await tester.tap(find.descendant(of: find.byType(Table).last, matching: text('1')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byType(BottomSheet), matching: find.textContaining('The note', findRichText: true)), findsOneWidget);
  });

  testWidgets('a long code block scrolls sideways as one and copies whole', (tester) async {
    final copied = mockClipboard(tester);
    tester.view.physicalSize = const Size(1200, 9000);
    addTearDown(tester.view.resetPhysicalSize);

    final code = [for (var i = 0; i < 180; i++) 'final line$i = $i;${i == 5 ? ' // ${'long ' * 40}' : ''}'].join('\n');
    await open(tester, '```dart\n$code\n```');
    expect(find.byType(CodeSliceView), findsNWidgets(2));
    // Nothing between the slices.
    expect(tester.getRect(find.byType(CodeSliceView).at(1)).top, tester.getRect(find.byType(CodeSliceView).first).bottom);

    ScrollController sideways(int slice) => tester
        .widget<SingleChildScrollView>(
          find.descendant(of: find.byType(CodeSliceView).at(slice), matching: find.byType(SingleChildScrollView)),
        )
        .controller!;
    await tester.drag(find.byType(CodeSliceView).at(1), const Offset(-250, 0));
    await tester.pumpAndSettle();
    expect(sideways(1).offset, greaterThan(100));
    expect(sideways(0).offset, sideways(1).offset);

    await tester.tap(find.byTooltip('Copy code'));
    await tester.pump(const Duration(seconds: 2));
    expect(copied, [code]);
  });

  group('MarkdownDocument splits', () {
    List<ElementBlock> blocks(String markdown) => MarkdownDocument.parse(markdown).blocks.cast<ElementBlock>();

    test('long lists, and numbers go on', () {
      final slices = blocks([for (var i = 0; i < 45; i++) '${i + 3}. Item $i'].join('\n'));
      expect([for (final slice in slices) slice.element.attributes['start']], ['3', '23', '43']);
      expect([for (final slice in slices) slice.element.children!.length], [20, 20, 5]);
    });

    test('long tables, each with the header', () {
      String table(int rows) => '| Name |\n| - |\n${[for (var i = 0; i < rows; i++) '| row $i |'].join('\n')}';
      expect(blocks(table(60)), hasLength(1));
      final [first, ...others] = MarkdownDocument.parse(table(120)).blocks;
      expect(others, hasLength(2));
      final tables = [(first as ElementBlock).element, for (final other in others) (other as TableSliceBlock).table];
      expect(tables.every((table) => table.textContent.startsWith('Name')), isTrue);
      expect(tables.last.textContent, endsWith('row 119'));
    });

    test('long code, at a blank line if there is one near', () {
      final lines = [for (var i = 0; i < 260; i++) i == 90 ? '' : 'line $i'];
      final document = MarkdownDocument.parse('```\n${lines.join('\n')}\n```');
      final code = (document.blocks.first as CodeSliceBlock).code;
      expect([for (final slice in code.slices) slice.split('\n').length], [91, 100, 69]);
      expect(code.slices.join('\n'), lines.join('\n'));
      expect(code.text, lines.join('\n'));
    });

    test('raw HTML and footnotes into their parts', () {
      final document = MarkdownDocument.parse('<div>\n<h1>A</h1>\n<h2>B</h2>\n</div>\n\nx[^1]\n\n[^1]: Note');
      expect([for (final block in document.blocks) (block as ElementBlock).element.tag], ['h1', 'h2', 'p', 'ol']);
      expect([for (final heading in document.headings) heading.block], [0, 1]);
      expect(document.footnoteRefs['fnref-1']!.block, 2);
      expect(document.footnotes.keys, ['fn-1']);
    });
  });

  test('time does not run away on long paragraphs and code', () {
    // Each took over ten seconds when time grew with the square of the length.
    final watch = Stopwatch()..start();
    MarkdownDocument.parse([for (var i = 0; i < 6000; i++) '$i INFO user_id=$i [ok] *x_y_z* path=/api/v1/items'].join('\n'));
    MarkdownDocument.parse('```\n${'x\n' * 300000}```');
    MarkdownDocument.parse('| ${'*w* ' * 5000}|\n| - |\n${'| x |\n' * 20000}');
    highlightCode('{"id": 1, "ok": true},\n' * 4000, 'json', const TextStyle(), const {});
    expect(watch.elapsed, lessThan(const Duration(seconds: 6)));
  });
}
