import 'dart:convert';
import 'dart:typed_data';

/// The largest file the viewer opens. The Android side enforces it while
/// reading; this is the same limit for the message.
const int maxDocumentBytes = 5 * 1024 * 1024;

/// A file's bytes as text: UTF-8 (with or without a byte-order mark), or
/// UTF-16 when it starts with one. Invalid UTF-8 becomes U+FFFD rather than
/// failing, since a viewer should show what it can.
///
/// Throws [FormatException] for files that look binary (NUL characters near
/// the start), such as an image picked by mistake.
String decodeText(Uint8List bytes) {
  final String text;
  if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
    text = _utf16(bytes, 2, littleEndian: true);
  } else if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
    text = _utf16(bytes, 2, littleEndian: false);
  } else {
    final hasBom = bytes.length >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF;
    text = utf8.decode(Uint8List.sublistView(bytes, hasBom ? 3 : 0), allowMalformed: true);
  }
  final probe = text.length < 8000 ? text.length : 8000;
  for (var i = 0; i < probe; i++) {
    if (text.codeUnitAt(i) == 0) {
      throw const FormatException("This file doesn't look like text.");
    }
  }
  return text;
}

String _utf16(Uint8List bytes, int start, {required bool littleEndian}) {
  final units = <int>[];
  for (var i = start; i + 1 < bytes.length; i += 2) {
    units.add(littleEndian ? bytes[i] | bytes[i + 1] << 8 : bytes[i] << 8 | bytes[i + 1]);
  }
  return String.fromCharCodes(units);
}

final RegExp _frontMatter = RegExp(r'^---[ \t]*\r?\n(?:[\s\S]*?\r?\n)?(?:---|\.\.\.)[ \t]*(?:\r?\n|$)');

/// [text] without a leading YAML front matter block (`---` … `---`), which
/// the desktop preview hides too.
String stripFrontMatter(String text) {
  final match = _frontMatter.matchAsPrefix(text);
  return match == null ? text : text.substring(match.end);
}

/// The Markdown to render for a file's bytes.
String markdownFromBytes(Uint8List bytes) => stripFrontMatter(decodeText(bytes));
