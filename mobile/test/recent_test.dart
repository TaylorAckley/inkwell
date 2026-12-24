import 'dart:async';
import 'dart:io';

// The same Material as the app, see lib/main.dart.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkwell_viewer/main.dart';
import 'package:inkwell_viewer/src/document.dart';
import 'package:inkwell_viewer/src/document_view.dart';
import 'package:inkwell_viewer/src/file_channel.dart';
import 'package:inkwell_viewer/src/recent_files.dart';
import 'package:inkwell_viewer/src/recent_list.dart';

import 'helpers.dart';

/// [sections] sections of three blocks: heading, paragraph, paragraph.
String book(int sections, {String title = 'Chapter'}) =>
    [for (var i = 0; i < sections; i++) '## $title $i\n\n${'First words $i. ' * 20}\n\n${'Second words $i. ' * 20}'].join('\n\n');

OpenedFile opened(String name, String text, {String? uri}) =>
    OpenedFile(name: name, bytes: file(name, text)['bytes']! as Uint8List, uri: uri);

/// [file] with a link, as MainActivity.kt sends it.
Map<String, Object?> linked(String name, String text) => {...file(name, text), 'uri': 'content://files/$name'};

void main() {
  late Directory storage;
  setUp(() => storage = Directory.systemTemp.createTempSync('inkwell'));
  tearDown(() => storage.deleteSync(recursive: true));

  /// A list in [storage] on its own, and the links it gave up access to.
  Future<(RecentFiles, List<String> Function())> openList(WidgetTester tester) async {
    final calls = mockAndroid(tester, storage: storage.path);
    final files = (await tester.runAsync(() => RecentFiles.open(FileChannel())))!;
    return (files, () => [for (final call in calls) if (call.method == 'forgetFile') call.arguments as String]);
  }

  List<String> copies() => [
        for (final file in Directory('${storage.path}/recent').listSync())
          if (file.path.endsWith('.md')) (file as File).readAsStringSync(),
      ]..sort();

  /// Lets the app read and write its files. Not until it has settled if it's
  /// [loading], because the spinner never does.
  Future<void> disk(WidgetTester tester, {bool loading = false}) async {
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump();
    }
    if (!loading) await tester.pumpAndSettle();
  }

  Future<List<MethodCall>> start(
    WidgetTester tester, {
    Object? initial,
    Object? picked,
    Map<String, Object?> readable = const {},
    Set<String> lasting = const {},
  }) async {
    // Stop the app that ran before, if any.
    await tester.pumpWidget(const SizedBox());
    final calls = mockAndroid(
      tester,
      initial: initial,
      picked: picked,
      readable: readable,
      lasting: lasting,
      storage: storage.path,
    );
    await tester.pumpWidget(InkwellViewerApp(key: UniqueKey(), files: FileChannel()));
    await disk(tester);
    expect(tester.takeException(), isNull);
    return calls;
  }

  group('the list', () {
    testWidgets('has the newest first, up to twelve', (tester) async {
      final (files, forgotten) = await openList(tester);
      for (var i = 0; i < 14; i++) {
        files.add(opened('$i.md', 'Text $i', uri: 'content://$i'), reopenable: true);
      }
      expect([for (final file in files.list()) file.name], [for (var i = 13; i > 1; i--) '$i.md']);
      expect(forgotten(), ['content://0', 'content://1']);
    });

    testWidgets('has a file once, however it was opened', (tester) async {
      final (files, forgotten) = await openList(tester);
      final first = files.add(opened('a.md', 'A', uri: 'content://picker/a'), reopenable: true);
      files.savePosition(first.id, const ReadingPosition(block: 3, fraction: .5));
      files.add(opened('b.md', 'B', uri: 'content://b'));
      // Not the lasting link this time.
      final again = files.add(opened('a.md', 'A', uri: 'content://mail/a'));
      expect(again.id, first.id);
      expect(again.position!.block, 3);
      expect(again.uri, 'content://picker/a');
      expect(again.reopenable, isTrue);
      expect(files.list(), hasLength(2));
      expect(forgotten(), isEmpty);

      // Another file with the same name.
      files.add(opened('a.md', 'Other', uri: 'content://mail/a2'));
      expect(files.list(), hasLength(3));
    });

    testWidgets('keeps copies only of files that cannot be read again', (tester) async {
      final (files, _) = await openList(tester);
      await tester.runAsync(() async {
        final mail = files.add(opened('mail.md', 'Mail', uri: 'content://mail'));
        final picked = files.add(opened('picked.md', 'Picked', uri: 'content://picked'), reopenable: true);
        expect(await files.readCopy(mail), 'Mail'.codeUnits);
        expect(await files.readCopy(picked), isNull);
        expect(copies(), ['Mail']);

        // Changed since: the copy too.
        files.add(opened('mail.md', 'Mail 2', uri: 'content://mail'));
        expect(await files.readCopy(mail), 'Mail 2'.codeUnits);

        // Picked now, so the copy isn't needed any more.
        files.add(opened('mail.md', 'Mail 2', uri: 'content://picked/mail'), reopenable: true);
        expect(await files.readCopy(mail), isNull);
        expect(copies(), isEmpty);
      });
    });

    testWidgets('copies a file again when access to its link has ended', (tester) async {
      final (files, _) = await openList(tester);
      await tester.runAsync(() async {
        files.add(opened('a.md', 'A', uri: 'content://a'), reopenable: true);
        // Another app opened it, for now.
        final again = files.add(opened('a.md', 'A', uri: 'content://a'));
        expect(again.reopenable, isFalse);
        expect(await files.readCopy(again), 'A'.codeUnits);

        // Another link to it lasted, as far as is known.
        files.add(opened('b.md', 'B', uri: 'content://picker/b'), reopenable: true);
        final b = files.add(opened('b.md', 'B', uri: 'content://mail/b'));
        expect(b.uri, 'content://picker/b');
        expect(await files.readCopy(b), 'B'.codeUnits);
      });
    });

    testWidgets('keeps everything it needs when it cannot be saved', (tester) async {
      final (files, forgotten) = await openList(tester);
      await tester.runAsync(() async {
        final mail = files.add(opened('mail.md', 'Mail', uri: 'content://mail'));
        final picked = files.add(opened('picked.md', 'Picked', uri: 'content://picked'), reopenable: true);
        expect(copies(), isEmpty);
        await files.readCopy(mail);
        // In the way of the new list, like a full disk.
        Directory('${storage.path}/recent/recent.json.new').createSync();
        files
          ..add(opened('mail.md', 'Mail', uri: 'content://picked/mail'), reopenable: true)
          ..remove(mail)
          ..remove(picked);
        expect(await files.readCopy(mail), 'Mail'.codeUnits);
        expect([for (final file in files.list()) file.uri], ['content://picked', 'content://mail']);
        // Only the link that isn't in the list.
        expect(forgotten(), ['content://picked/mail']);
      });
    });

    testWidgets('leaves out a file that cannot be copied', (tester) async {
      final (files, _) = await openList(tester);
      await tester.runAsync(() async {
        final one = files.add(opened('one.md', 'One', uri: 'content://one'));
        // In the way of the copy, like a full disk.
        final path = '${storage.path}/recent/${one.id}.md';
        Directory('$path/full').createSync(recursive: true);
        expect(await files.readCopy(one), isNull);
        expect(files.list(), isEmpty);
        expect(File('$path.new').existsSync(), isFalse);
      });
    });

    testWidgets('keeps the older copy when a newer one cannot be written', (tester) async {
      final (files, _) = await openList(tester);
      await tester.runAsync(() async {
        final old = files.add(opened('mail.md', 'Old', uri: 'content://mail'));
        await files.readCopy(old);
        files.add(opened('mail.md', 'New', uri: 'content://mail'));
        Directory('${storage.path}/recent/${old.id}.md.new').createSync();
        expect(await files.readCopy(old), 'Old'.codeUnits);
        expect(files.list().single.hash, old.hash);
        expect(files.list().single.copied, isNotNull);
      });
    });

    testWidgets('does not bring back a file that was removed while it opened', (tester) async {
      final (one, _) = await openList(tester);
      final (two, _) = await openList(tester);
      final mail = one.add(opened('mail.md', 'Mail', uri: 'content://mail'));
      two.remove(mail);
      one.reopened(mail);
      expect(one.list(), isEmpty);
    });

    testWidgets('forgets a removed file', (tester) async {
      final (files, forgotten) = await openList(tester);
      await tester.runAsync(() async {
        final mail = files.add(opened('mail.md', 'Mail', uri: 'content://mail'));
        final picked = files.add(opened('picked.md', 'Picked', uri: 'content://picked'), reopenable: true);
        files
          ..remove(mail)
          ..remove(picked);
        expect(await files.readCopy(mail), isNull);
      });
      expect(files.list(), isEmpty);
      expect(copies(), isEmpty);
      expect(forgotten(), ['content://picked']);
    });

    testWidgets('survives a damaged file, and deletes stray copies', (tester) async {
      final folder = Directory('${storage.path}/recent')..createSync();
      File('${folder.path}/recent.json').writeAsStringSync('[{"id": 3}, "x", {');
      File('${folder.path}/stray.md')
        ..writeAsStringSync('Stray')
        ..setLastModifiedSync(DateTime.now().subtract(const Duration(days: 1)));
      final (files, _) = await openList(tester);
      expect(files.list(), isEmpty);
      await tester.runAsync(() => files.readCopy(files.add(opened('a.md', 'A'))));
      expect(files.list().single.name, 'a.md');
      expect(copies(), ['A']);
    });

    testWidgets('is shared by two running apps', (tester) async {
      final (one, _) = await openList(tester);
      final (two, _) = await openList(tester);
      one.add(opened('one.md', '1', uri: 'content://1'), reopenable: true);
      two.add(opened('two.md', '2', uri: 'content://2'), reopenable: true);
      one.add(opened('three.md', '3', uri: 'content://3'), reopenable: true);
      expect([for (final file in one.list()) file.name], ['three.md', 'two.md', 'one.md']);
    });

    testWidgets('leaves the copies alone that another running app is adding', (tester) async {
      final folder = Directory('${storage.path}/recent')..createSync();
      File('${folder.path}/a.md').writeAsStringSync('Not in the list yet');
      File('${folder.path}/b.md.new').writeAsStringSync('Half');
      final (files, _) = await openList(tester);
      await tester.runAsync(() => files.readCopy(files.add(opened('c.md', 'C'))));
      expect(copies(), ['C', 'Not in the list yet']);
      expect(File('${folder.path}/b.md.new').existsSync(), isTrue);
    });

    testWidgets('leaves a copy alone that took very long to write', (tester) async {
      final (files, _) = await openList(tester);
      late RecentFile mail;
      await tester.runAsync(() => files.readCopy(mail = files.add(opened('mail.md', 'Mail', uri: 'content://mail'))));
      // As it was before the copy got its name.
      final copy = File('${storage.path}/recent/${mail.id}.md');
      final half = copy.renameSync('${copy.path}.new')
        ..setLastModifiedSync(DateTime.now().subtract(const Duration(days: 1)));
      final (other, _) = await openList(tester);
      await tester.runAsync(() => other.readCopy(mail));
      expect(half.existsSync(), isTrue);
    });
  });

  group('a reading position', () {
    MarkdownDocument parse(String text) => MarkdownDocument.parse(text);

    test('is the same block in the same document', () {
      final document = parse('Intro\n\n${book(5)}');
      for (var block = 0; block < document.blocks.length; block++) {
        expect(document.blockAt(document.positionAt(block, .5)), block);
      }
    });

    test('moves along with its section', () {
      final position = parse(book(5)).positionAt(3 * 3 + 2, .25);
      expect(position.heading, 'chapter-3');
      final edited = parse('# New title\n\nNew intro\n\n${book(5)}');
      expect(edited.blockAt(position), 2 + 3 * 3 + 2);
    });

    test('stays in its section when that gets shorter', () {
      final position = parse('# A\n\n1\n\n2\n\n3\n\n# B\n\nb').positionAt(3, 0);
      expect(parse('# A\n\n1\n\n# B\n\nb').blockAt(position), 1);
    });

    test('is still inside the document when its heading is gone', () {
      final position = parse(book(5)).positionAt(14, 0);
      expect(parse('Short').blockAt(position), 0);
      expect(parse(book(2, title: 'Part')).blockAt(position), 5);
    });

    test('survives being saved', () {
      const position = ReadingPosition(block: 7, heading: 'a', afterHeading: 2, fraction: .25);
      expect(ReadingPosition.fromJson(position.toJson())!.toJson(), position.toJson());
      expect(ReadingPosition.fromJson({'block': 'x'}), isNull);
      expect(ReadingPosition.fromJson(null), isNull);
    });
  });

  group('picks up where the reader left off', () {
    final where = find.textContaining('Second words 40.', findRichText: true);

    /// Scrolls to section 40 and a bit further, and returns where that is.
    Future<double> read(WidgetTester tester) async {
      final view = tester.state<DocumentViewState>(find.byType(DocumentView));
      view.scrollToFragment('chapter-40');
      await tester.pumpAndSettle();
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -130));
      await tester.pumpAndSettle();
      expect(where.hitTestable(), findsOneWidget);
      return tester.getTopLeft(where).dy;
    }

    Future<void> background(WidgetTester tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
    }

    for (final (size, sections) in [('short', 45), ('long', 120)]) {
      testWidgets('in a $size document, after a restart', (tester) async {
        expect(MarkdownDocument.parse(book(sections)).isLong, size == 'long');
        await start(tester, initial: linked('book.md', book(sections)));
        final top = await read(tester);
        await background(tester);

        await start(tester, initial: linked('book.md', book(sections)));
        expect(tester.getTopLeft(where).dy, closeTo(top, 1));
        // Both ways from there still work.
        await tester.drag(find.byType(CustomScrollView), const Offset(0, 400));
        await tester.pumpAndSettle();
        expect(find.textContaining('Second words 39.', findRichText: true).hitTestable(), findsOneWidget);
      });
    }

    testWidgets('at the end', (tester) async {
      await start(tester, initial: linked('book.md', book(45)));
      final last = find.textContaining('Second words 44.', findRichText: true);
      tester.state<DocumentViewState>(find.byType(DocumentView)).scrollToFragment('chapter-44');
      await tester.pumpAndSettle();
      final bottom = tester.getBottomLeft(last).dy;
      await background(tester);
      await start(tester, initial: linked('book.md', book(45)));
      expect(tester.getBottomLeft(last).dy, closeTo(bottom, 1));
    });

    testWidgets('on another size of screen', (tester) async {
      await start(tester, initial: linked('book.md', book(45)));
      await read(tester);
      await background(tester);
      tester.view.physicalSize = const Size(1400, 2600);
      addTearDown(tester.view.resetPhysicalSize);
      await start(tester, initial: linked('book.md', book(45)));
      expect(where.hitTestable(), findsOneWidget);
    });

    testWidgets('after opening another file in between', (tester) async {
      await start(tester, initial: linked('book.md', book(45)));
      final top = await read(tester);
      await fromAndroid(tester, 'fileLoading');
      await fromAndroid(tester, 'fileOpened', linked('other.md', '# Other'));
      await disk(tester);
      expect(text('Other'), findsOneWidget);
      await fromAndroid(tester, 'fileLoading');
      await fromAndroid(tester, 'fileOpened', linked('book.md', book(45)));
      await disk(tester);
      expect(tester.getTopLeft(where).dy, closeTo(top, 1));
    });

    testWidgets('but at the top if they went back there', (tester) async {
      await start(tester, initial: linked('book.md', book(45)));
      await read(tester);
      tester.state<DocumentViewState>(find.byType(DocumentView)).scrollToFragment('chapter-0');
      await tester.pumpAndSettle();
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 400));
      await tester.pumpAndSettle();
      await background(tester);
      await start(tester, initial: linked('book.md', book(45)));
      expect(text('Chapter 0').hitTestable(), findsOneWidget);
    });
  });

  group('from the launcher', () {
    testWidgets('lists the recent files, and back returns to them', (tester) async {
      await start(tester, initial: linked('one.md', '# First file'));
      await start(tester, initial: linked('two.md', 'No heading'));
      await start(tester, readable: {'content://files/one.md': linked('one.md', '# First file')});
      expect(text('Recent'), findsOneWidget);
      expect(tester.getTopLeft(text('two.md')).dy, lessThan(tester.getTopLeft(text('one.md')).dy));
      expect(find.textContaining(' · First file'), findsOneWidget);
      expect(find.byTooltip('Recent files'), findsNothing);

      await tester.tap(text('one.md'));
      await disk(tester);
      expect(text('First file'), findsOneWidget);
      // It could still be read, so this isn't the copy.
      expect(find.textContaining('Copy from'), findsNothing);

      await tester.binding.handlePopRoute();
      await disk(tester);
      expect(text('Recent'), findsOneWidget);
      expect(tester.getTopLeft(text('one.md')).dy, lessThan(tester.getTopLeft(text('two.md')).dy));
    });

    testWidgets('opens the copy of a file that cannot be read any more', (tester) async {
      await start(tester, initial: linked('mail.md', '# From a mail'));
      await start(tester);
      await tester.tap(text('mail.md'));
      await disk(tester);
      expect(text('From a mail'), findsOneWidget);
      expect(find.textContaining('Copy from'), findsOneWidget);
    });

    testWidgets('says so when a picked file is gone', (tester) async {
      await start(tester, initial: linked('picked.md', '# Picked'), lasting: {'content://files/picked.md'});
      await start(tester);
      await tester.tap(text('picked.md'));
      await disk(tester);
      expect(find.textContaining("can't read picked.md any more"), findsOneWidget);
      // It stays in the list: it may only be offline.
      await tester.binding.handlePopRoute();
      await disk(tester);
      expect(text('picked.md'), findsOneWidget);
    });

    testWidgets('going back while a file loads cancels it', (tester) async {
      await start(tester, initial: linked('one.md', '# One'));
      await start(tester);
      await fromAndroid(tester, 'fileLoading');
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await tester.binding.handlePopRoute();
      await disk(tester);
      expect(text('Recent'), findsOneWidget);
      await fromAndroid(tester, 'fileOpened', linked('slow.md', '# Slow'));
      await disk(tester);
      expect(text('Slow'), findsNothing);
      expect(text('Recent'), findsOneWidget);
    });

    testWidgets('a slow file does not replace one that was opened after going back', (tester) async {
      await start(tester, initial: file('Shared text', '# Shared'));
      await start(tester);
      await fromAndroid(tester, 'fileLoading');
      await tester.pump();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      // Its copy is still being read when the slow file arrives.
      await tester.tap(text('Shared text'));
      await tester.pump();
      await fromAndroid(tester, 'fileOpened', linked('slow.md', '# Slow'));
      await disk(tester);
      expect(text('Shared'), findsOneWidget);
      expect(text('Slow'), findsNothing);
    });

    testWidgets('a file that another app opens during the start is shown', (tester) async {
      final ready = Completer<String>();
      mockAndroid(tester, storage: ready.future);
      await tester.pumpWidget(InkwellViewerApp(key: UniqueKey(), files: FileChannel()));
      await fromAndroid(tester, 'fileLoading');
      ready.complete(storage.path);
      await disk(tester, loading: true);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await fromAndroid(tester, 'fileOpened', linked('one.md', '# One'));
      await disk(tester);
      expect(text('One'), findsOneWidget);
      // Still started from the launcher.
      await tester.binding.handlePopRoute();
      await disk(tester);
      expect(text('Recent'), findsOneWidget);
    });

    testWidgets('removes a file from the list', (tester) async {
      await start(tester, initial: linked('one.md', '# One'));
      await start(tester);
      await tester.tap(find.byTooltip('Remove from recent'));
      await disk(tester);
      expect(text('one.md'), findsNothing);
      expect(text('Open a Markdown file'), findsOneWidget);
      expect(copies(), isEmpty);
    });
  });

  group('with a file from another app', () {
    testWidgets('back leaves the app', (tester) async {
      final popped = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        popped.add(call.method);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
      await start(tester, initial: linked('one.md', '# One'));
      popped.clear();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(popped, contains('SystemNavigator.pop'));
      expect(text('One'), findsOneWidget);
    });

    testWidgets('opens the copy when started again without access to it', (tester) async {
      await start(tester, initial: linked('mail.md', '# From a mail'));
      await start(tester, initial: {'name': 'mail.md', 'uri': 'content://files/mail.md', 'error': 'unreadable'});
      expect(text('From a mail'), findsOneWidget);
      expect(find.textContaining('Copy from'), findsOneWidget);
    });

    testWidgets('opens the copy when the file has become too big', (tester) async {
      await start(tester, initial: linked('log.md', '# Small'));
      final tooBig = {'name': 'log.md', 'uri': 'content://files/log.md', 'error': 'too_large'};
      await start(tester, readable: {'content://files/log.md': tooBig});
      await tester.tap(text('log.md'));
      await disk(tester);
      expect(text('Small'), findsOneWidget);
      expect(find.textContaining('Copy from'), findsOneWidget);
    });

    testWidgets('says so when a file has become too big and there is no copy', (tester) async {
      const link = 'content://files/log.md';
      await start(tester, initial: linked('log.md', '# Small'), lasting: {link});
      await start(tester, readable: {link: {'name': 'log.md', 'uri': link, 'error': 'too_large'}});
      await tester.tap(text('log.md'));
      await disk(tester);
      expect(find.textContaining('too big to open here'), findsOneWidget);
    });

    testWidgets('says so when it cannot be read and is not known', (tester) async {
      await start(tester, initial: {'name': 'new.md', 'uri': 'content://files/new.md', 'error': 'unreadable'});
      expect(find.textContaining("couldn't read new.md"), findsOneWidget);
    });

    testWidgets('the other recent files are a tap away', (tester) async {
      await start(tester, initial: linked('one.md', '# One'));
      expect(find.byTooltip('Recent files'), findsNothing);
      await start(tester, initial: linked('two.md', '# Two'));
      await tester.tap(find.byTooltip('Recent files'));
      await tester.pumpAndSettle();
      final sheet = find.byType(RecentList);
      expect(find.descendant(of: sheet, matching: text('two.md')), findsNothing);
      await tester.tap(find.descendant(of: sheet, matching: text('one.md')));
      await disk(tester);
      expect(text('One'), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
    });

    testWidgets('a file that is not text is not remembered', (tester) async {
      final calls = await start(
        tester,
        initial: {'name': 'photo.md', 'bytes': Uint8List(100), 'uri': 'content://photo'},
        lasting: {'content://photo'},
      );
      expect(find.textContaining("doesn't look like text"), findsOneWidget);
      expect([for (final call in calls) call.method], isNot(contains('keepFile')));
      await start(tester);
      expect(text('Open a Markdown file'), findsOneWidget);
    });
  });
}
