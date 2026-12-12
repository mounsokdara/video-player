import 'package:flutter/material.dart';

import 'package:video_player_app/core/models.dart';
import 'package:video_player_app/library/library.dart';
import 'package:video_player_app/main.dart' show library;

Future<bool> deleteWithProgress(
  BuildContext context, {
  List<String> paths = const [],
  List<VideoItem> videos = const [],
}) async {
  final total = paths.length + videos.length;
  if (total == 0) return true;
  final needsAccess = videos.isNotEmpty || paths.any((x) => !isAppDataPath(x));
  if (needsAccess && !await library.requireAllFilesForOperation()) return false;
  if (!context.mounted) return false;
  final done = ValueNotifier<int>(0);
  final nav = Navigator.of(context, rootNavigator: true);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    useRootNavigator: true,
    builder: (_) => PopScope(canPop: false, child: _DeleteDialog(done: done, total: total)),
  );
  var ok = true;
  try {
    for (final path in paths) {
      if (!await library.deletePath(path)) ok = false;
      done.value++;
    }
    for (final v in videos) {
      if (!await library.deleteVideos([v])) ok = false;
      done.value++;
    }
  } finally {
    if (nav.canPop()) nav.pop();
  }
  return ok;
}

class _DeleteDialog extends StatelessWidget {
  const _DeleteDialog({required this.done, required this.total});

  final ValueNotifier<int> done;
  final int total;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Deleting'),
      content: ValueListenableBuilder<int>(
        valueListenable: done,
        builder: (_, n, __) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            LinearProgressIndicator(value: total > 0 ? n / total : null),
            const SizedBox(height: 12),
            Text('$n of $total'),
          ],
        ),
      ),
    );
  }
}
