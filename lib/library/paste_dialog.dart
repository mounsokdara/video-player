import 'dart:async';

import 'package:flutter/material.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'package:video_player_app/library/file_transfer.dart';
import 'package:video_player_app/library/library.dart';
import 'package:video_player_app/main.dart' show library;
import 'package:video_player_app/native/android_bridge.dart';

PasteJob? _activeJob;
BuildContext? _activeCtx;

Future<PasteResult> pasteWithProgress(BuildContext context, String dir) async {
  if (!await dirIsWritable(dir)) {
    return PasteResult()
      ..failed = 1
      ..failedPath = dir;
  }
  final job = PasteJob(cut: library.clipCut);
  _activeJob = job;
  _activeCtx = context;
  final rootNav = Navigator.of(context, rootNavigator: true);

  void showUi() {
    if (!context.mounted) return;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PopScope(canPop: false, child: _PasteDialog(job: job)),
    );
  }

  showUi();
  unawaited(AndroidBridge.showTransferNotification(
    title: job.cut ? 'Moving files' : 'Copying files',
    text: 'Starting…',
    progress: 0,
    max: 100,
  ));

  late final VoidCallback progListener;
  progListener = () {
    final v = job.progress.value;
    final pct = v.total > 0 ? (v.done * 100 ~/ v.total) : 0;
    unawaited(AndroidBridge.showTransferNotification(
      title: job.cut ? 'Moving files' : 'Copying files',
      text: '${v.item}/${v.items}  ${formatBytes(v.done)}/${formatBytes(v.total)}  ${_speed(v.bytesPerSec)}',
      progress: pct,
      max: 100,
    ));
  };
  job.progress.addListener(progListener);

  final res = await library.pasteInto(dir, job: job);
  job.progress.removeListener(progListener);
  await AndroidBridge.cancelTransferNotification();
  if (job.keepAwake) {
    try {
      await WakelockPlus.disable();
    } catch (_) {}
  }
  if (context.mounted && !job.hidden.value) {
    rootNav.pop();
  }
  _activeJob = null;
  _activeCtx = null;
  return res;
}

void revealTransferUi() {
  final job = _activeJob;
  final ctx = _activeCtx;
  if (job == null || ctx == null || !ctx.mounted) return;
  if (!job.hidden.value) return;
  job.hidden.value = false;
  showDialog<void>(
    context: ctx,
    barrierDismissible: false,
    builder: (_) => PopScope(canPop: false, child: _PasteDialog(job: job)),
  );
}

void cancelActiveTransfer() {
  _activeJob?.cancel();
}

String _speed(int bps) {
  if (bps <= 0) return '—/s';
  return '${formatBytes(bps)}/s';
}

String _timer(int ms) {
  final s = (ms / 1000).floor();
  final m = s ~/ 60;
  final r = s % 60;
  if (m > 0) return '${m}m ${r.toString().padLeft(2, '0')}s';
  return '${r}s';
}

class _PasteDialog extends StatefulWidget {
  const _PasteDialog({required this.job});
  final PasteJob job;

  @override
  State<_PasteDialog> createState() => _PasteDialogState();
}

class _PasteDialogState extends State<_PasteDialog> {
  bool _cancelling = false;

  @override
  void initState() {
    super.initState();
    widget.job.hidden.value = false;
  }

  Future<void> _setKeepAwake(bool v) async {
    setState(() => widget.job.keepAwake = v);
    try {
      if (v) {
        await WakelockPlus.enable();
      } else {
        await WakelockPlus.disable();
      }
    } catch (_) {}
  }

  void _runInBackground() {
    widget.job.hidden.value = true;
    Navigator.of(context, rootNavigator: true).pop();
  }

  @override
  Widget build(BuildContext context) {
    final job = widget.job;
    final cs = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(job.cut ? 'Moving' : 'Copying'),
      content: ValueListenableBuilder<PasteProgress>(
        valueListenable: job.progress,
        builder: (_, v, _) {
          final frac = v.total > 0 ? v.fraction : null;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (v.items > 0)
                Text(
                  '${v.item.clamp(0, v.items)} / ${v.items} files',
                  style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
                ),
              const SizedBox(height: 4),
              Text(
                v.name.isEmpty ? 'Preparing…' : v.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 12),
              LinearProgressIndicator(value: frac),
              const SizedBox(height: 10),
              Text(
                v.total > 0
                    ? '${formatBytes(v.done)} / ${formatBytes(v.total)}  (${(frac! * 100).round()}%)'
                    : 'Calculating size…',
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(child: Text('Speed  ${_speed(v.bytesPerSec)}', style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant))),
                  Text('Time  ${_timer(v.elapsedMs)}', style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
                ],
              ),
              const SizedBox(height: 8),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text('Keep screen on'),
                value: job.keepAwake,
                onChanged: (v) => unawaited(_setKeepAwake(v ?? false)),
              ),
            ],
          );
        },
      ),
      actions: [
        TextButton(
          onPressed: _runInBackground,
          child: const Text('Background'),
        ),
        TextButton(
          onPressed: _cancelling
              ? null
              : () {
                  setState(() => _cancelling = true);
                  job.cancel();
                },
          child: Text(_cancelling ? 'Cancelling…' : 'Cancel'),
        ),
      ],
    );
  }
}
