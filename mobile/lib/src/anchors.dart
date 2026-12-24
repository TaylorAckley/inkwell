import 'package:flutter/widgets.dart';

// Rust's char::is_alphanumeric, which the desktop slugs with: Alphabetic
// (letters plus vowel signs such as Devanagari ि) or Numeric.
final RegExp _slugChar = RegExp(r'[\p{Alphabetic}\p{N} _-]', unicode: true);

/// GitHub-style heading slug, the same as the desktop app's: lowercase,
/// punctuation dropped, spaces to dashes.
String slugify(String text) {
  final out = StringBuffer();
  for (final rune in text.toLowerCase().runes) {
    final char = String.fromCharCode(rune);
    if (_slugChar.hasMatch(char)) out.write(char == ' ' ? '-' : char);
  }
  return out.toString();
}

/// The headings of one document, so `#heading` links can scroll to them.
/// Repeated headings get `-1`, `-2`, … like on the desktop.
///
/// The slugs are worked out up front from the document's heading texts (see
/// `DocumentParts` in syntax.dart). The renderer then asks for one key per
/// heading with [register], in document order. flutter_markdown_plus reparses
/// on theme and stylesheet changes, so [register] cycles: every pass over the
/// document gets the same key for the same heading.
class HeadingAnchors {
  HeadingAnchors(Iterable<String> headings) {
    final nextSuffix = <String, int>{};
    for (final text in headings) {
      final base = slugify(text);
      var slug = base;
      var n = nextSuffix[base] ?? 0;
      if (n > 0 || _keys.containsKey(slug)) {
        do {
          n++;
          slug = '$base-$n';
        } while (_keys.containsKey(slug));
      }
      nextSuffix[base] = n;
      final key = GlobalKey(debugLabel: slug);
      _keys[slug] = key;
      _order.add(key);
    }
  }

  final Map<String, GlobalKey> _keys = {};
  final List<GlobalKey> _order = [];
  final Map<String, GlobalKey> _footnoteRefs = {};
  int _next = 0;

  /// The slugs, in document order.
  Iterable<String> get slugs => _keys.keys;

  /// The key for the next heading the renderer draws.
  GlobalKey register() {
    if (_order.isEmpty) return GlobalKey();
    final key = _order[_next];
    _next = (_next + 1) % _order.length;
    return key;
  }

  /// The key for a footnote reference (`fnref-1`), so the note can link back.
  GlobalKey footnoteRef(String id) => _footnoteRefs[id] ??= GlobalKey(debugLabel: id);

  /// The rendered heading at [index] in document order, if any.
  BuildContext? contextAt(int index) => _order[index].currentContext;

  /// The rendered heading or footnote reference for a link fragment (without
  /// the `#`), if any.
  BuildContext? contextFor(String fragment) {
    final slug = decodeFragment(fragment);
    final key = _keys[slug] ?? _keys[slug.toLowerCase()] ?? _footnoteRefs[fragment];
    return key?.currentContext;
  }
}

/// [fragment] without %-escapes, or as written when they're malformed.
String decodeFragment(String fragment) {
  try {
    return Uri.decodeComponent(fragment);
  } catch (_) {
    return fragment;
  }
}
