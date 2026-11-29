import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:inkwell_viewer/src/document.dart';

Uint8List bytes(List<int> list) => Uint8List.fromList(list);

void main() {
  group('decodeText', () {
    test('reads UTF-8 with and without a byte-order mark', () {
      expect(decodeText(bytes(utf8.encode('# Café'))), '# Café');
      expect(decodeText(bytes([0xEF, 0xBB, 0xBF, ...utf8.encode('# Hi')])), '# Hi');
    });

    test('reads UTF-16 with a byte-order mark', () {
      expect(decodeText(bytes([0xFF, 0xFE, 0x23, 0x00, 0xE9, 0x00])), '#é');
      expect(decodeText(bytes([0xFE, 0xFF, 0x00, 0x23, 0x00, 0xE9])), '#é');
    });

    test('replaces invalid UTF-8 instead of failing', () {
      expect(decodeText(bytes([0x61, 0xFF, 0x62])), 'a�b');
    });

    test('refuses binary files', () {
      expect(() => decodeText(bytes([0x89, 0x50, 0x4E, 0x47, 0x00, 0x00])), throwsFormatException);
    });

    test('reads an empty file', () {
      expect(decodeText(bytes([])), '');
    });
  });

  group('stripFrontMatter', () {
    test('removes a leading YAML block', () {
      expect(stripFrontMatter('---\ntitle: x\ntags: [a]\n---\n# Body'), '# Body');
      expect(stripFrontMatter('---\r\ntitle: x\r\n...\r\n# Body'), '# Body');
      expect(stripFrontMatter('---\n---\nBody'), 'Body');
    });

    test('leaves other documents alone', () {
      expect(stripFrontMatter('# Title\n\n---\n\nMore'), '# Title\n\n---\n\nMore');
      expect(stripFrontMatter('---\nno closing line'), '---\nno closing line');
      expect(stripFrontMatter(' ---\na: b\n---\n'), ' ---\na: b\n---\n');
    });
  });
}
