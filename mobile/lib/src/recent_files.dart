import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'document.dart';
import 'file_channel.dart';

/// A file that was opened before.
class RecentFile {
  const RecentFile({
    required this.id,
    required this.name,
    this.title,
    this.uri,
    this.reopenable = false,
    required this.hash,
    required this.opened,
    this.copied,
    this.position,
  });

  /// Names its copy.
  final String id;
  final String name;

  /// Its first heading, which tells one README.md from another.
  final String? title;

  /// See [OpenedFile.uri] and [OpenedFile.reopenable].
  final String? uri;
  final bool reopenable;

  final String hash;
  final DateTime opened;

  /// When a copy was kept, if there is one.
  final DateTime? copied;

  /// Where the reader left off, or null at the top.
  final ReadingPosition? position;

  RecentFile _with({DateTime? opened, required ReadingPosition? position}) => RecentFile(
        id: id,
        name: name,
        title: title,
        uri: uri,
        reopenable: reopenable,
        hash: hash,
        opened: opened ?? this.opened,
        copied: copied,
        position: position,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'title': title,
        'uri': uri,
        'reopenable': reopenable,
        'hash': hash,
        'opened': opened.millisecondsSinceEpoch,
        'copied': copied?.millisecondsSinceEpoch,
        'position': position?.toJson(),
      };

  static RecentFile? fromJson(Object? json) => switch (json) {
        {
          'id': final String id,
          'name': final String name,
          'title': final String? title,
          'uri': final String? uri,
          'reopenable': final bool reopenable,
          'hash': final String hash,
          'opened': final int opened,
          'copied': final int? copied,
          'position': final Object? position,
        } =>
          RecentFile(
            id: id,
            name: name,
            title: title,
            uri: uri,
            reopenable: reopenable,
            hash: hash,
            opened: DateTime.fromMillisecondsSinceEpoch(opened),
            copied: copied == null ? null : DateTime.fromMillisecondsSinceEpoch(copied),
            position: ReadingPosition.fromJson(position),
          ),
        _ => null,
      };
}

/// The files opened last, newest first, and where the reader was in them.
///
/// Android seldom lets the app read a file again that another app opened it
/// with, so a copy is kept of those. It's all in one folder: `recent.json`
/// and the copies. The list is read again before each change, because the
/// app can be open twice: from the launcher and on top of another app.
class RecentFiles {
  RecentFiles._(this._folder, this._files);

  /// As many as the desktop app.
  static const int max = 12;

  final Directory _folder;
  final FileChannel _files;

  /// The copies being written and deleted, one after the other.
  Future<void> _copying = Future.value();

  /// Null if there's nowhere to keep them.
  static Future<RecentFiles?> open(FileChannel files) async {
    try {
      final storage = await files.storageFolder();
      if (storage == null) return null;
      final folder = Directory('$storage/recent')..createSync(recursive: true);
      return RecentFiles._(folder, files).._deleteStrayCopies();
    } on Exception catch (e) {
      debugPrint("Couldn't open the recent files. $e");
      return null;
    }
  }

  File get _index => File('${_folder.path}/recent.json');

  File _copy(String id) => File('${_folder.path}/$id.md');

  List<RecentFile> list() {
    try {
      if (!_index.existsSync()) return [];
      final json = jsonDecode(_index.readAsStringSync());
      return [if (json is List) ...json.map(RecentFile.fromJson).nonNulls];
    } on Exception catch (e) {
      debugPrint("Couldn't read the recent files. $e");
      return [];
    }
  }

  /// Returns whether that worked. If not, such as when the storage is full,
  /// the old list still needs its copies and links.
  bool _save(List<RecentFile> files) {
    try {
      // Written next to it and then moved, so it's never half written.
      File('${_index.path}.new')
        ..writeAsStringSync(jsonEncode(files))
        ..renameSync(_index.path);
      return true;
    } on Exception catch (e) {
      debugPrint("Couldn't save the recent files. $e");
      return false;
    }
  }

  /// Asks to keep access to [file], and returns whether it can still be read
  /// later. Then [add] or [discard] it.
  Future<bool> keepAccess(OpenedFile file) async {
    try {
      return file.uri != null && await _files.keepFile(file.uri!);
    } on Exception catch (e) {
      debugPrint("Couldn't keep access to ${file.name}. $e");
      return false;
    }
  }

  /// Gives up the access to [file] again, unless it's in the list.
  void discard(OpenedFile file) {
    if (file.uri case final uri? when !list().any((recent) => recent.uri == uri)) _giveUp(uri);
  }

  /// Puts [file], which was read successfully, at the top of the list. If it
  /// was there already, it keeps its reading position. A copy is kept too,
  /// unless it's [reopenable].
  RecentFile add(OpenedFile file, {String? title, bool reopenable = false}) {
    final bytes = file.bytes!;
    final hash = _hash(bytes);
    final files = list();
    // The same file can have another link when it's opened another way.
    final index = files.indexWhere(
      (other) => (file.uri != null && other.uri == file.uri) || (other.name == file.name && other.hash == hash),
    );
    final old = index < 0 ? null : files.removeAt(index);
    // Don't trade a link that keeps working for one that doesn't.
    final keepLink = old != null && old.reopenable && old.uri != file.uri && !reopenable;
    final now = DateTime.now();
    final recent = RecentFile(
      id: old?.id ?? now.microsecondsSinceEpoch.toRadixString(36),
      name: file.name,
      title: title,
      uri: keepLink ? old.uri : file.uri,
      reopenable: reopenable || keepLink,
      hash: hash,
      opened: now,
      copied: reopenable ? null : now,
      position: old?.position,
    );
    files.insert(0, recent);
    if (!_save(files.take(max).toList())) {
      if (reopenable) discard(file);
      return recent;
    }

    if (reopenable) {
      _deleteCopy(recent.id);
    } else {
      _writeCopy(recent, bytes, old: old);
    }
    if (old != null && old.uri != recent.uri) _forgetLink(old);
    files.skip(max).forEach(_forget);
    return recent;
  }

  /// Puts [file] at the top of the list again. Returns it as it is there now.
  /// If it was removed in the meantime, it stays that way: its copy is gone.
  RecentFile reopened(RecentFile file) {
    final files = list();
    final index = files.indexWhere((other) => other.id == file.id);
    if (index < 0) return file;
    final current = files.removeAt(index);
    final recent = current._with(opened: DateTime.now(), position: current.position);
    _save([recent, ...files]);
    return recent;
  }

  void savePosition(String id, ReadingPosition? position) {
    final files = list();
    final index = files.indexWhere((file) => file.id == id);
    if (index < 0) return;
    files[index] = files[index]._with(position: position);
    _save(files);
  }

  void remove(RecentFile file) {
    if (_save(list().where((other) => other.id != file.id).toList())) _forget(file);
  }

  /// The copy of [file], or null if there is none.
  Future<Uint8List?> readCopy(RecentFile file) async {
    await _copying;
    try {
      return await _copy(file.id).readAsBytes();
    } on Exception {
      return null;
    }
  }

  void _forget(RecentFile file) {
    _forgetLink(file);
    _deleteCopy(file.id);
  }

  void _forgetLink(RecentFile file) {
    if (file.uri case final uri? when file.reopenable) _giveUp(uri);
  }

  void _giveUp(String uri) {
    _files.forgetFile(uri).catchError((Object e) => debugPrint("Couldn't give up access to a file. $e"));
  }

  /// If that fails, such as when the storage is full, [file] couldn't be opened
  /// again. The list goes back to the [old] entry if that still can, or none.
  void _writeCopy(RecentFile file, Uint8List bytes, {RecentFile? old}) => _queue(() async {
        final copy = _copy(file.id);
        final half = File('${copy.path}.new');
        try {
          await half.writeAsBytes(bytes, flush: true);
          await half.rename(copy.path);
        } on Exception {
          if (await half.exists()) await half.delete();
          final previous = file.reopenable || await copy.exists() ? old : null;
          _save([
            for (final other in list())
              if (other.id != file.id) other else ?previous,
          ]);
          rethrow;
        }
      });

  void _deleteCopy(String id) => _queue(() async {
        final copy = _copy(id);
        if (await copy.exists()) await copy.delete();
      });

  /// Deletes copies that aren't in the list. There are some if the app was
  /// stopped while it was writing or deleting one. Not recent ones: the other
  /// running app may have added them since the list was read.
  void _deleteStrayCopies() => _queue(() async {
        final listed = [_index.path, for (final file in list()) _copy(file.id).path];
        // A file is listed before its copy is written, however long that takes.
        final known = {for (final path in listed) ...[path, '$path.new']};
        final anHourAgo = DateTime.now().subtract(const Duration(hours: 1));
        await for (final file in _folder.list()) {
          if (file is! File || known.contains(file.path)) continue;
          if ((await file.lastModified()).isBefore(anHourAgo)) await file.delete();
        }
      });

  void _queue(Future<void> Function() change) {
    _copying = _copying.then((_) => change()).catchError((Object e) => debugPrint("Couldn't change a copy. $e"));
  }
}

/// 64-bit FNV-1a, to tell whether two files are the same.
String _hash(Uint8List bytes) {
  var hash = 0xcbf29ce484222325;
  for (final byte in bytes) {
    hash = (hash ^ byte) * 0x100000001b3;
  }
  return '${bytes.length}-${hash.toRadixString(16)}';
}
