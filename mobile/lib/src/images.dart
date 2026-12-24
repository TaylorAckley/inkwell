// flutter_markdown_plus and flutter_math_fork still build on flutter/material.dart,
// whose ThemeData differs from material_ui's. Move to material_ui once they do.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import 'theme.dart';

/// Web and data: images load, SVG included. Images stored next to the file
/// can't: Android only lets the viewer read the one file it was given.
Widget documentImage(Uri uri, {String? alt, double? width}) {
  final missing = _MissingImage(alt: alt);
  switch (uri.scheme) {
    case 'http':
    case 'https':
      final url = uri.toString();
      Widget svg() => SvgPicture.network(url, width: width, errorBuilder: (_, _, _) => missing);
      if (uri.path.toLowerCase().endsWith('.svg')) return svg();
      // Badges are often SVG without saying so in the link, so an image
      // Flutter can't decode gets a second try as one.
      return Image.network(url, width: width, errorBuilder: (_, _, _) => svg());
    case 'data':
      try {
        final data = uri.data!;
        final bytes = data.contentAsBytes();
        if (data.mimeType == 'image/svg+xml') {
          return SvgPicture.memory(bytes, width: width, errorBuilder: (_, _, _) => missing);
        }
        return Image.memory(bytes, width: width, errorBuilder: (_, _, _) => missing);
      } on FormatException {
        return missing;
      }
    default:
      return missing;
  }
}

class _MissingImage extends StatelessWidget {
  const _MissingImage({required this.alt});

  final String? alt;

  @override
  Widget build(BuildContext context) {
    final palette = InkwellPalette.of(context);
    final label = alt == null || alt!.isEmpty ? 'Image' : alt!;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: palette.activeLine,
        border: Border.all(color: palette.border),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.image_not_supported_outlined, size: 16, color: palette.muted),
          const SizedBox(width: 6),
          Flexible(child: Text(label, style: TextStyle(color: palette.muted, fontSize: 14))),
        ],
      ),
    );
  }
}
