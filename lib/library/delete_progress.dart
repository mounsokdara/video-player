import 'dart:async';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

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

/// The system's name for the storage when [path] is the root of one, null for every other path.
/// Internal storage, SD cards and USB drives are all treated the same.
String? rootStorageName(String path) {
  for (final v in library.volumes) {
    if (v.path.isNotEmpty && p.equals(v.path, path)) return v.description;
  }
  return null;
}

class RootDeleteGuard {
  RootDeleteGuard(this.paths, this.videos);
  final List<String> paths;
  final List<VideoItem> videos;
}

enum _RootChoice { cancel, skipMounted, proceed }

class _RootDecision {
  const _RootDecision(this.choice, {this.onlyVideos = true});
  final _RootChoice choice;
  final bool onlyVideos;
}

/// Asks before a storage root is deleted. Returns what is left to delete, or null when the user backs out.
Future<RootDeleteGuard?> guardRootDelete(
  BuildContext context, {
  required List<String> paths,
  required List<VideoItem> videos,
}) async {
  final roots = <String, String>{};
  for (final path in paths) {
    final name = rootStorageName(path);
    if (name != null) roots[path] = name;
  }
  if (roots.isEmpty) return RootDeleteGuard(paths, videos);
  final decision = await showDialog<_RootDecision>(
    context: context,
    barrierDismissible: false,
    useRootNavigator: true,
    builder: (_) => _RootDeleteDialog(typeText: roots.values.toSet().join(', ')),
  );
  if (decision == null || decision.choice == _RootChoice.cancel) return null;
  final rest = paths.where((x) => !roots.containsKey(x)).toList();
  final vids = List<VideoItem>.from(videos);
  // "Skip mounted" leaves every storage root out and keeps the other selected items.
  for (final root in decision.choice == _RootChoice.skipMounted ? const <String>[] : roots.keys) {
    if (decision.onlyVideos) {
      for (final v in library.videos) {
        if (p.isWithin(root, v.path) && !vids.any((x) => x.id == v.id)) vids.add(v);
      }
    } else {
      rest.add(root);
    }
  }
  if (rest.isEmpty && vids.isEmpty) return null;
  return RootDeleteGuard(rest, vids);
}

class _RootDeleteDialog extends StatefulWidget {
  const _RootDeleteDialog({required this.typeText});
  final String typeText;

  @override
  State<_RootDeleteDialog> createState() => _RootDeleteDialogState();
}

class _RootDeleteDialogState extends State<_RootDeleteDialog> {
  static const _wait = 5;
  bool _know = false;
  bool _onlyVideos = true;
  int _left = _wait;
  Timer? _timer;

  // Checking the box starts the countdown, unchecking it resets it.
  void _setKnow(bool on) {
    _timer?.cancel();
    setState(() {
      _know = on;
      _left = _wait;
    });
    if (!on) return;
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return;
      setState(() => _left--);
      if (_left <= 0) t.cancel();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  // Shrinks a label rather than breaking a word.
  Widget _label(String text) => FittedBox(fit: BoxFit.scaleDown, child: Text(text, textAlign: TextAlign.center));

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ready = _know && _left <= 0;
    final dark = scheme.brightness == Brightness.dark;
    return AlertDialog(
      title: Text('WARNING', style: TextStyle(color: scheme.error, fontWeight: FontWeight.w800)),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Deleting ${widget.typeText} folders or mounted storage is going to delete all your file in your device storage! '
              'Are you sure you wanna do this right aways? and it cannot be undone',
            ),
            const SizedBox(height: 16),
            const Text('Check this box to confirm', style: TextStyle(fontWeight: FontWeight.w700)),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              dense: true,
              value: _know,
              onChanged: (v) => _setKnow(v ?? false),
              title: const Text('I know what im doing'),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              dense: true,
              value: _onlyVideos,
              onChanged: (v) => setState(() => _onlyVideos = v ?? true),
              title: const Text('Continue & delete only video file'),
            ),
          ],
        ),
      ),
      // One row with equal widths, so the buttons never stack on narrow screens.
      actionsPadding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
      actions: [
        Row(
          spacing: 6,
          children: [
            Expanded(
              child: TextButton(
                style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 4)),
                onPressed: () => Navigator.pop(context, const _RootDecision(_RootChoice.cancel)),
                child: _label('Cancel'),
              ),
            ),
            Expanded(
              child: FilledButton(
                style: FilledButton.styleFrom(
                  // Dark red from the theme when enabled; the locked state keeps the default Material grey.
                  backgroundColor: dark ? scheme.errorContainer : scheme.error,
                  foregroundColor: dark ? scheme.onErrorContainer : scheme.onError,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                ),
                onPressed: ready ? () => Navigator.pop(context, _RootDecision(_RootChoice.proceed, onlyVideos: _onlyVideos)) : null,
                child: _label(_know && _left > 0 ? 'Continue $_left' : 'Continue'),
              ),
            ),
            Expanded(
              child: FilledButton.tonal(
                style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 4)),
                onPressed: () => Navigator.pop(context, _RootDecision(_RootChoice.skipMounted, onlyVideos: _onlyVideos)),
                child: _label('Skip\nmounted'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
