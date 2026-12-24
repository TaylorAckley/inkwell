import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkwell_viewer/main.dart';
import 'package:inkwell_viewer/src/file_channel.dart';

const MethodChannel channel = MethodChannel(FileChannel.name);

Map<String, Object?> file(String name, String text) => {'name': name, 'bytes': Uint8List.fromList(utf8.encode(text))};

/// Answers the channel like MainActivity.kt: [initial] for initialFile,
/// [picked] for pickFile, and [readable] for openFile, by link. Access to the
/// links in [lasting] can be kept. Without a [storage] folder there are no
/// recent files. Returns the calls it gets.
List<MethodCall> mockAndroid(
  WidgetTester tester, {
  Object? initial,
  Object? picked,
  Map<String, Object?> readable = const {},
  Set<String> lasting = const {},
  FutureOr<String>? storage,
}) {
  final calls = <MethodCall>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (call) async {
    calls.add(call);
    switch (call.method) {
      case 'initialFile':
        return initial;
      case 'pickFile':
        if (picked != null) await fromAndroid(tester, 'fileLoading');
        return picked;
      case 'openFile':
        return readable[call.arguments] ?? {'name': 'x', 'uri': call.arguments, 'error': 'unreadable'};
      case 'keepFile':
        return lasting.contains(call.arguments);
      case 'storageFolder':
        return await storage;
    }
    return null;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  return calls;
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
