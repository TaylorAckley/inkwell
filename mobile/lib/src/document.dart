import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:markdown/markdown.dart' as md;

import 'anchors.dart';
import 'syntax.dart';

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

/// A part of the page that's laid out on its own, so that only the parts near
/// the screen need to be. Each is a top-level element of the document, or a
/// slice of one that can get very long.
sealed class DocumentBlock {
  const DocumentBlock();
}

/// A paragraph, heading, table and so on.
class ElementBlock extends DocumentBlock {
  const ElementBlock(this.element);

  final md.Element element;
}

/// A further part of a long table, with the [header] again, so it's also in
/// view further down.
class TableSliceBlock extends DocumentBlock {
  TableSliceBlock(this.header, this.body);

  final List<md.Element> header;
  final md.Element body;

  /// The header in it is a copy, because what links scroll to has a key that
  /// belongs to the element. It's only made for the parts that are drawn, and
  /// only kept while they are.
  md.Element get table {
    var table = _table?.target;
    if (table == null) {
      table = md.Element('table', [...header.map(_copy), body]);
      _table = WeakReference(table);
    }
    return table;
  }

  WeakReference<md.Element>? _table;
}

md.Node _copy(md.Node node) => node is md.Element
    ? (md.Element(node.tag, node.children?.map(_copy).toList())..attributes.addAll(node.attributes))
    : node;

/// Slice [index] of a long code block.
class CodeSliceBlock extends DocumentBlock {
  const CodeSliceBlock(this.code, this.index);

  final LongCode code;
  final int index;

  bool get isFirst => index == 0;
  bool get isLast => index == code.slices.length - 1;
}

/// A code block too long to lay out, or highlight, in one go.
class LongCode {
  const LongCode({required this.text, required this.language, required this.slices, required this.longestLine});

  final String text;
  final String? language;
  final List<String> slices;

  /// The length of the longest line, which sets how far all slices scroll.
  final int longestLine;
}

class Heading {
  const Heading({required this.element, required this.block, required this.slug});

  final md.Element element;

  /// The index of the block it's in.
  final int block;

  /// What `#links` call it.
  final String slug;

  /// 1 to 6.
  int get level => int.parse(element.tag.substring(1));

  /// Its text, without formatting.
  String get text => element.textContent;
}

/// A place in a document, as the block at the top of the screen. It's counted
/// from the heading above it, so that it's still right after an edit elsewhere.
class ReadingPosition {
  const ReadingPosition({required this.block, this.heading, this.afterHeading = 0, required this.fraction});

  /// The index of the block, for when the heading is gone.
  final int block;

  /// The slug of the last heading at or above it, and how many blocks it is
  /// after that heading's.
  final String? heading;
  final int afterHeading;

  /// How much of the block is above the top of the screen, from 0 to 1.
  final double fraction;

  Map<String, Object?> toJson() =>
      {'block': block, 'heading': heading, 'afterHeading': afterHeading, 'fraction': fraction};

  static ReadingPosition? fromJson(Object? json) => switch (json) {
        {
          'block': final int block,
          'heading': final String? heading,
          'afterHeading': final int afterHeading,
          'fraction': final num fraction,
        } =>
          ReadingPosition(
            block: block,
            heading: heading,
            afterHeading: afterHeading,
            fraction: fraction.toDouble().clamp(0, 1),
          ),
        _ => null,
      };
}

/// A parsed document.
class MarkdownDocument {
  const MarkdownDocument({
    required this.blocks,
    required this.headings,
    required this.footnotes,
    required this.footnoteRefs,
    required this.isLong,
  });

  final List<DocumentBlock> blocks;

  /// Every heading, in document order.
  final List<Heading> headings;

  /// The footnotes at the end of the document, as `li` elements by id (`fn-1`).
  final Map<String, md.Element> footnotes;

  /// Each footnote reference, by id (`fnref-1`), and the index of its block.
  final Map<String, ({md.Element element, int block})> footnoteRefs;

  /// Whether laying out all of it at once would be noticeably slow.
  final bool isLong;

  factory MarkdownDocument.parse(String markdown) {
    final blocks = [
      for (final node in parseMarkdown(markdown))
        if (node is md.Element) ..._split(node),
    ];
    final headings = <(md.Element, int)>[];
    final footnotes = <String, md.Element>{};
    final footnoteRefs = <String, ({md.Element element, int block})>{};

    void walk(md.Element element, int block) {
      if (headingTags.contains(element.tag)) headings.add((element, block));
      if (element.attributes['id'] case final id?) {
        if (element.tag == 'li') footnotes[id] = element;
        if (element.tag == 'a') footnoteRefs[id] = (element: element, block: block);
      }
      for (final child in element.children ?? const <md.Node>[]) {
        if (child is md.Element) walk(child, block);
      }
    }

    for (final (index, block) in blocks.indexed) {
      if (block is ElementBlock) walk(block.element, index);
      if (block is TableSliceBlock) walk(block.body, index);
    }
    final slugs = headingSlugs(headings.map((heading) => heading.$1.textContent));
    return MarkdownDocument(
      blocks: blocks,
      headings: [
        for (final (index, (element, block)) in headings.indexed)
          Heading(element: element, block: block, slug: slugs[index]),
      ],
      footnotes: footnotes,
      footnoteRefs: footnoteRefs,
      isLong: markdown.length > 32 * 1024,
    );
  }

  /// The position with [fraction] of [block] above the top of the screen.
  ReadingPosition positionAt(int block, double fraction) {
    final index = headings.lastIndexWhere((heading) => heading.block <= block);
    if (index < 0) return ReadingPosition(block: block, fraction: fraction);
    final heading = headings[index];
    return ReadingPosition(
      block: block,
      heading: heading.slug,
      afterHeading: block - heading.block,
      fraction: fraction,
    );
  }

  /// The index of the block that [position] is in. The document may have
  /// changed since. It must have blocks.
  int blockAt(ReadingPosition position) {
    var block = position.block;
    var end = blocks.length;
    final index = headings.indexWhere((heading) => heading.slug == position.heading);
    if (index >= 0) {
      final start = headings[index].block;
      block = start + position.afterHeading;
      // Not past its section, if that got shorter.
      end = headings.skip(index).map((heading) => heading.block).firstWhere((next) => next > start, orElse: () => end);
    }
    return block.clamp(0, end - 1);
  }

  /// The document in a file's bytes. Throws [FormatException] for binary files.
  factory MarkdownDocument.fromBytes(Uint8List bytes) => MarkdownDocument.parse(stripFrontMatter(decodeText(bytes)));

  /// [MarkdownDocument.fromBytes], on another isolate when it takes long
  /// enough to freeze the screen.
  static Future<MarkdownDocument> load(Uint8List bytes) async => bytes.length > 64 * 1024
      ? await Isolate.run(() => MarkdownDocument.fromBytes(bytes))
      : MarkdownDocument.fromBytes(bytes);
}

const int _listSlice = 20;
const int _tableSlice = 50;
const int _codeSlice = 100;

/// [element] as blocks: itself, or slices of it when it's long.
Iterable<DocumentBlock> _split(md.Element element) sync* {
  final children = element.children ?? const <md.Node>[];
  switch (element.tag) {
    case 'section':
      for (final child in children) {
        if (child is md.Element) yield* _split(child);
      }
    case 'ul' || 'ol' when children.length > _listSlice:
      final start = int.parse(element.attributes['start'] ?? '1');
      for (var i = 0; i < children.length; i += _listSlice) {
        final slice = md.Element(element.tag, children.sublist(i, math.min(i + _listSlice, children.length)));
        if (element.tag == 'ol') slice.attributes['start'] = '${start + i}';
        yield ElementBlock(slice);
      }
    case 'table':
      yield* _splitTable(element);
    case 'pre':
      yield* _splitCode(element);
    default:
      yield ElementBlock(element);
  }
}

/// A long table as several.
Iterable<DocumentBlock> _splitTable(md.Element table) sync* {
  final parts = table.children!.cast<md.Element>();
  final rows = parts.last.children ?? const <md.Node>[];
  // Not worth a second header for a few rows more.
  if (parts.last.tag != 'tbody' || rows.length <= _tableSlice * 1.5) {
    yield ElementBlock(table);
    return;
  }
  final header = parts.sublist(0, parts.length - 1);
  for (var i = 0; i < rows.length; i += _tableSlice) {
    final body = md.Element('tbody', rows.sublist(i, math.min(i + _tableSlice, rows.length)));
    yield i == 0 ? ElementBlock(md.Element('table', [...header, body])) : TableSliceBlock(header, body);
  }
}

Iterable<DocumentBlock> _splitCode(md.Element pre) sync* {
  final text = pre.textContent.replaceFirst(RegExp(r'\n$'), '');
  final lines = text.split('\n');
  final language = codeLanguage(pre.children!.first);
  if (lines.length <= _codeSlice * 1.5 || language == 'math') {
    yield ElementBlock(pre);
    return;
  }
  final slices = <String>[];
  for (var start = 0; start < lines.length;) {
    var end = math.min(start + _codeSlice, lines.length);
    // Slices are highlighted separately, so end at a blank line if there's
    // one near: it's less likely to be inside a comment or a string.
    if (end < lines.length) {
      for (var i = end - 1; i > start + _codeSlice * 3 ~/ 4; i--) {
        if (lines[i].trim().isEmpty) {
          end = i + 1;
          break;
        }
      }
    }
    slices.add(lines.sublist(start, end).join('\n'));
    start = end;
  }
  final longestLine = lines.fold(0, (longest, line) => math.max(longest, line.length));
  final code = LongCode(text: text, language: language, slices: slices, longestLine: longestLine);
  for (var i = 0; i < slices.length; i++) {
    yield CodeSliceBlock(code, i);
  }
}
