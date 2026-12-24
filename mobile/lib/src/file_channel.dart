import 'package:flutter/services.dart';

/// A file from the Android side: its name and bytes, or why it couldn't be
/// read (`too_large`, `unreadable`).
class OpenedFile {
  const OpenedFile({
    required this.name,
    this.uri,
    this.bytes,
    this.error,
    this.superseded = false,
  });

  final String name;

  /// The content:// link to it. Shared text has none.
  final String? uri;
  final Uint8List? bytes;
  final String? error;

  /// Another file started loading after this one, so this one is stale.
  final bool superseded;

  static OpenedFile? fromMessage(Object? message) {
    if (message is! Map) return null;
    final name = message['name'];
    final bytes = message['bytes'];
    final error = message['error'];
    final uri = message['uri'];
    return OpenedFile(
      name: name is String && name.isNotEmpty ? name : 'Untitled',
      uri: uri is String ? uri : null,
      bytes: bytes is Uint8List ? bytes : null,
      error: error is String ? error : null,
      superseded: message['superseded'] == true,
    );
  }
}

/// The `app.inkwell.viewer/files` channel to MainActivity.kt.
class FileChannel {
  FileChannel([MethodChannel? channel]) : _channel = channel ?? const MethodChannel(name);

  static const String name = 'app.inkwell.viewer/files';

  final MethodChannel _channel;

  /// [onLoading] when a file starts loading (opened from another app while
  /// running, or picked, but not from [openFile]); [onOpened] when a file
  /// opened from another app has loaded. Picked files come back from
  /// [pickFile] instead.
  void listen({required VoidCallback onLoading, required ValueChanged<OpenedFile> onOpened}) {
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'fileLoading':
          onLoading();
        case 'fileOpened':
          final file = OpenedFile.fromMessage(call.arguments);
          if (file != null) onOpened(file);
      }
      return null;
    });
  }

  void dispose() => _channel.setMethodCallHandler(null);

  /// The file the app was opened with, or null when started from the launcher.
  Future<OpenedFile?> initialFile() async => OpenedFile.fromMessage(await _channel.invokeMethod<Object?>('initialFile'));

  /// The file at [uri], which was opened before.
  Future<OpenedFile?> openFile(String uri) async =>
      OpenedFile.fromMessage(await _channel.invokeMethod<Object?>('openFile', uri));

  /// Asks Android to let the app read [uri] after a restart too, and returns
  /// whether it does. It does for files that were picked in the app, but
  /// seldom for those opened with it.
  Future<bool> keepFile(String uri) async => await _channel.invokeMethod<bool>('keepFile', uri) ?? false;

  /// Gives up the access that was kept to [uri].
  Future<void> forgetFile(String uri) => _channel.invokeMethod<void>('forgetFile', uri);

  /// A private folder for the app's own files, which isn't backed up.
  Future<String?> storageFolder() => _channel.invokeMethod<String>('storageFolder');

  /// A file from the system picker, or null when the picker was cancelled.
  Future<OpenedFile?> pickFile() async => OpenedFile.fromMessage(await _channel.invokeMethod<Object?>('pickFile'));
}
