import 'package:flutter/widgets.dart';

final RegExp _slugChar = RegExp(r'[\p{L}\p{N} _-]', unicode: true);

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

/// The headings of one rendered document, so `#heading` links can scroll to
/// them. Repeated headings get `-1`, `-2`, … like on the desktop.
///
/// Make a new one for every render: keys are handed out in document order.
class HeadingAnchors {
  final Map<String, GlobalKey> _keys = {};

  /// A key for the next heading, whose text is [text].
  GlobalKey register(String text) {
    final base = slugify(text);
    var slug = base;
    for (var n = 1; _keys.containsKey(slug); n++) {
      slug = '$base-$n';
    }
    return _keys[slug] = GlobalKey(debugLabel: slug);
  }

  /// The slugs registered so far, in document order.
  Iterable<String> get slugs => _keys.keys;

  /// The on-screen heading for a link fragment (without the `#`), if any.
  BuildContext? contextFor(String fragment) {
    String slug;
    try {
      slug = Uri.decodeComponent(fragment);
    } catch (_) {
      // Malformed %-escapes: look the fragment up as written.
      slug = fragment;
    }
    return _keys[slug]?.currentContext ?? _keys[slug.toLowerCase()]?.currentContext;
  }
}
