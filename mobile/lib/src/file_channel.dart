import 'package:flutter/services.dart';

/// A file from the Android side: its name and bytes, or why it couldn't be
/// read (`too_large`, `unreadable`).
class OpenedFile {
  const OpenedFile({required this.name, this.bytes, this.error, this.superseded = false});

  final String name;
  final Uint8List? bytes;
  final String? error;

  /// Another file started loading after this one, so this one is stale.
  final bool superseded;

  static OpenedFile? fromMessage(Object? message) {
    if (message is! Map) return null;
    final name = message['name'];
    final bytes = message['bytes'];
    final error = message['error'];
    return OpenedFile(
      name: name is String && name.isNotEmpty ? name : 'Untitled',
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
  /// running, or picked); [onOpened] when a file opened from another app has
  /// loaded. Picked files come back from [pickFile] instead.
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

  /// A file from the system picker, or null when the picker was cancelled.
  Future<OpenedFile?> pickFile() async => OpenedFile.fromMessage(await _channel.invokeMethod<Object?>('pickFile'));
}
