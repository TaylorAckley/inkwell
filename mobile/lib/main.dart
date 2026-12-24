// flutter_markdown_plus and flutter_math_fork still build on flutter/material.dart,
// whose ThemeData differs from material_ui's. Move to material_ui once they do.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'src/file_channel.dart';
import 'src/theme.dart';
import 'src/viewer_page.dart';

void main() => runApp(InkwellViewerApp(files: FileChannel()));

class InkwellViewerApp extends StatelessWidget {
  const InkwellViewerApp({super.key, required this.files});

  final FileChannel files;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Inkwell',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      home: ViewerPage(files: files),
    );
  }
}
