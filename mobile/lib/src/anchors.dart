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

/// The slugs of a document's [headings], in order. Repeated headings get
/// `-1`, `-2`, … like on the desktop.
List<String> headingSlugs(Iterable<String> headings) {
  final slugs = <String>{};
  final nextSuffix = <String, int>{};
  for (final text in headings) {
    final base = slugify(text);
    var slug = base;
    var n = nextSuffix[base] ?? 0;
    if (n > 0 || slugs.contains(slug)) {
      do {
        n++;
        slug = '$base-$n';
      } while (slugs.contains(slug));
    }
    nextSuffix[base] = n;
    slugs.add(slug);
  }
  return slugs.toList();
}

/// [fragment] without %-escapes, or as written when they're malformed.
String decodeFragment(String fragment) {
  try {
    return Uri.decodeComponent(fragment);
  } catch (_) {
    return fragment;
  }
}
