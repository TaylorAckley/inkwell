// flutter_markdown_plus and flutter_math_fork still build on flutter/material.dart,
// whose ThemeData differs from material_ui's. Move to material_ui once they do.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';

/// The desktop preview's colours (src/styles.css), so a document looks the
/// same on the phone.
class InkwellPalette {
  const InkwellPalette({
    required this.background,
    required this.fg,
    required this.heading,
    required this.muted,
    required this.accent,
    required this.accentSoft,
    required this.border,
    required this.borderStrong,
    required this.activeLine,
    required this.selection,
    required this.codeBg,
    required this.codeFg,
    required this.synKeyword,
    required this.synString,
    required this.synNumber,
    required this.synComment,
    required this.synFunction,
    required this.synType,
    required this.synProperty,
  });

  final Color background;
  final Color fg;
  final Color heading;
  final Color muted;
  final Color accent;
  final Color accentSoft;
  final Color border;
  final Color borderStrong;
  final Color activeLine;
  final Color selection;
  final Color codeBg;
  final Color codeFg;
  final Color synKeyword;
  final Color synString;
  final Color synNumber;
  final Color synComment;
  final Color synFunction;
  final Color synType;
  final Color synProperty;

  static const light = InkwellPalette(
    background: Color(0xFFFFFFFF),
    fg: Color(0xFF1F2328),
    heading: Color(0xFF0B0D12),
    muted: Color(0xFF6B7280),
    accent: Color(0xFF2F5BD3),
    accentSoft: Color(0x402F5BD3),
    border: Color(0x14000000),
    borderStrong: Color(0x2E000000),
    activeLine: Color(0x06000000),
    selection: Color(0x2E2F5BD3),
    codeBg: Color(0x0B000000),
    codeFg: Color(0xFFA2410F),
    synKeyword: Color(0xFF7C3AED),
    synString: Color(0xFF1A7F37),
    synNumber: Color(0xFFB45309),
    synComment: Color(0xFF8B949E),
    synFunction: Color(0xFF2457C5),
    synType: Color(0xFF0E7490),
    synProperty: Color(0xFF946100),
  );

  static const dark = InkwellPalette(
    background: Color(0xFF1A1A1E),
    fg: Color(0xFFE4E4E9),
    heading: Color(0xFFF5F5F7),
    muted: Color(0xFF8A8A96),
    accent: Color(0xFF7C9DFF),
    accentSoft: Color(0x597C9DFF),
    border: Color(0x12FFFFFF),
    borderStrong: Color(0x29FFFFFF),
    activeLine: Color(0x08FFFFFF),
    selection: Color(0x477C9DFF),
    codeBg: Color(0x0EFFFFFF),
    codeFg: Color(0xFFF0B989),
    synKeyword: Color(0xFFC6A5FF),
    synString: Color(0xFF9FD59B),
    synNumber: Color(0xFFF3B47A),
    synComment: Color(0xFF6C707D),
    synFunction: Color(0xFF82B0FF),
    synType: Color(0xFF6FD6CF),
    synProperty: Color(0xFFE8C47F),
  );

  static InkwellPalette of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? dark : light;

  /// highlight.js scopes mapped onto the palette, as the desktop does.
  Map<String, TextStyle> get syntaxTheme {
    final keyword = TextStyle(color: synKeyword);
    final string = TextStyle(color: synString);
    final number = TextStyle(color: synNumber);
    final comment = TextStyle(color: synComment, fontStyle: FontStyle.italic);
    final function = TextStyle(color: synFunction);
    final type = TextStyle(color: synType);
    final property = TextStyle(color: synProperty);
    return {
      'keyword': keyword,
      'selector-tag': keyword,
      'built_in': keyword,
      'tag': keyword,
      'name': keyword,
      'meta-keyword': keyword,
      'string': string,
      'regexp': string,
      'addition': string,
      'symbol': string,
      'template-string': string,
      'number': number,
      'literal': number,
      'bullet': number,
      'comment': comment,
      'quote': comment,
      'deletion': comment,
      'title': function,
      'title.function_': function,
      'section': function,
      'type': type,
      'title.class_': type,
      'attr': property,
      'attribute': property,
      'property': property,
      'variable': property,
      'template-variable': property,
      'selector-class': property,
      'selector-id': property,
      'meta': TextStyle(color: muted),
      'emphasis': const TextStyle(fontStyle: FontStyle.italic),
      'strong': const TextStyle(fontWeight: FontWeight.w700),
    };
  }
}

ThemeData buildTheme(Brightness brightness) {
  final c = brightness == Brightness.dark ? InkwellPalette.dark : InkwellPalette.light;
  final scheme = ColorScheme.fromSeed(seedColor: c.accent, brightness: brightness).copyWith(
    primary: c.accent,
    surface: c.background,
    onSurface: c.fg,
  );
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: c.background,
    appBarTheme: AppBarTheme(
      backgroundColor: c.background,
      foregroundColor: c.heading,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0.5,
      shadowColor: c.borderStrong,
      titleTextStyle: TextStyle(color: c.heading, fontSize: 18, fontWeight: FontWeight.w600),
    ),
    textSelectionTheme: TextSelectionThemeData(selectionColor: c.selection, selectionHandleColor: c.accent),
  );
}

const String monospace = 'monospace';

/// The desktop preview's typography, sized for a phone.
MarkdownStyleSheet inkwellStyleSheet(ThemeData theme, InkwellPalette c) {
  final body = TextStyle(fontSize: 16, height: 1.6, color: c.fg);
  final heading = TextStyle(color: c.heading, fontWeight: FontWeight.w600, height: 1.25, letterSpacing: -0.2);
  return MarkdownStyleSheet.fromTheme(theme).copyWith(
    p: body,
    a: body.copyWith(color: c.accent),
    em: const TextStyle(fontStyle: FontStyle.italic),
    strong: TextStyle(fontWeight: FontWeight.w600, color: c.heading),
    del: const TextStyle(decoration: TextDecoration.lineThrough),
    code: TextStyle(fontFamily: monospace, fontSize: 14, color: c.codeFg, backgroundColor: c.codeBg),
    h1: heading.copyWith(fontSize: 30, letterSpacing: -0.4),
    h2: heading.copyWith(fontSize: 23),
    h3: heading.copyWith(fontSize: 19),
    h4: heading.copyWith(fontSize: 16.5),
    h5: heading.copyWith(fontSize: 15, color: c.muted),
    h6: heading.copyWith(fontSize: 15, color: c.muted),
    blockSpacing: 14,
    listBullet: body.copyWith(color: c.muted),
    checkbox: body.copyWith(color: c.accent),
    blockquote: body.copyWith(color: c.muted),
    blockquotePadding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
    blockquoteDecoration: BoxDecoration(
      color: c.activeLine,
      border: Border(left: BorderSide(color: c.accentSoft, width: 3)),
    ),
    codeblockPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    codeblockDecoration: BoxDecoration(
      color: c.codeBg,
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: c.border),
    ),
    horizontalRuleDecoration: BoxDecoration(border: Border(top: BorderSide(color: c.borderStrong))),
    tableHead: body.copyWith(fontSize: 15, fontWeight: FontWeight.w600, color: c.heading),
    tableBody: body.copyWith(fontSize: 15),
    tableHeadAlign: TextAlign.left,
    tableBorder: TableBorder.all(color: c.border),
    // Intrinsic widths make wide tables scroll sideways instead of squashing.
    tableColumnWidth: const IntrinsicColumnWidth(),
    tableCellsPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    tableHeadCellsDecoration: BoxDecoration(color: c.activeLine),
  );
}
