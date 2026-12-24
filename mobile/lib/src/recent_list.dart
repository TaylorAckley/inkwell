// flutter_markdown_plus and flutter_math_fork still build on flutter/material.dart,
// whose ThemeData differs from material_ui's. Move to material_ui once they do.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'recent_files.dart';
import 'theme.dart';

/// A row for each of the recent [files].
class RecentList extends StatelessWidget {
  const RecentList({super.key, required this.files, required this.onOpen, required this.onRemove});

  final List<RecentFile> files;
  final ValueChanged<RecentFile> onOpen;
  final ValueChanged<RecentFile> onRemove;

  @override
  Widget build(BuildContext context) {
    final palette = InkwellPalette.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final file in files)
          ListTile(
            key: ValueKey(file.id),
            contentPadding: const EdgeInsetsDirectional.only(start: 24, end: 12),
            leading: Icon(Icons.description_outlined, color: palette.muted),
            title: Text(file.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(
              [_when(context, file.opened), ?file.title].join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 14, color: palette.muted),
            ),
            trailing: IconButton(
              onPressed: () => onRemove(file),
              tooltip: 'Remove from recent',
              icon: const Icon(Icons.close, size: 20),
              color: palette.muted,
            ),
            onTap: () => onOpen(file),
          ),
      ],
    );
  }
}

String _when(BuildContext context, DateTime opened) {
  final localizations = MaterialLocalizations.of(context);
  final now = DateTime.now();
  if (DateUtils.isSameDay(opened, now)) {
    return localizations.formatTimeOfDay(
      TimeOfDay.fromDateTime(opened),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
  }
  if (DateUtils.isSameDay(opened, DateUtils.addDaysToDate(now, -1))) return 'Yesterday';
  return localizations.formatShortDate(opened);
}
