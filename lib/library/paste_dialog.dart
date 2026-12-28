import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:wakelock_plus/wakelock_plus.dart';

import 'package:video_player_app/core/widgets.dart' show notifyNameTooLong;
import 'package:video_player_app/library/file_transfer.dart';
import 'package:video_player_app/library/library.dart';
import 'package:video_player_app/main.dart' show library;
import 'package:video_player_app/native/android_bridge.dart';

const _dialogSwap = Duration(milliseconds: 250);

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
    // Set before the first frame: a job that ends right away must still close this dialog.
    job.hidden.value = false;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PopScope(canPop: false, child: _PasteDialog(job: job)),
    );
  }

  job.onNameTooLong = () {
    if (context.mounted) notifyNameTooLong(context);
  };

  // One dialog at a time: close the progress dialog, ask about the conflict,
  // then bring the progress dialog back.
  job.onConflict = (srcPath, destDir, isDir, label) async {
    final name = p.basename(srcPath);
    final canKeepBoth = keepBothName(destDir, name, isDir: isDir) != null;
    final reopen = !job.hidden.value;
    if (reopen) {
      job.hidden.value = true;
      rootNav.pop();
      await Future<void>.delayed(_dialogSwap);
    }
    var choice = const ConflictChoice(ConflictAction.cancel);
    while (context.mounted) {
      final destIsDir = FileSystemEntity.isDirectorySync(p.join(destDir, name));
      choice = await askConflictDialog(context, label,
          cut: job.cut, isDir: isDir, destIsDir: destIsDir, canKeepBoth: canKeepBoth);
      if (choice.action != ConflictAction.cancel) break;
      if (!context.mounted || await confirmCancelProcess(context, job.cut)) break;
    }
    if (reopen && choice.action != ConflictAction.cancel && context.mounted) {
      await Future<void>.delayed(_dialogSwap);
      showUi();
    }
    return choice;
  };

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

  var res = PasteResult()
    ..failed = 1
    ..failedPath = dir;
  try {
    res = await library.pasteInto(dir, job: job);
  } catch (_) {
    // Fall through with the failed result so the dialog and notification are always cleaned up.
  } finally {
    job.progress.removeListener(progListener);
    try {
      await AndroidBridge.cancelTransferNotification();
    } catch (_) {}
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
  }
  return res;
}

/// Asks whether to stop the whole copy / move. Returns true for Yes.
Future<bool> confirmCancelProcess(BuildContext context, bool cut) async {
  final yes = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AlertDialog(
      title: Text(cut ? 'Cancel moving?' : 'Cancel copying?'),
      content: const Text('Files that are already finished stay in the destination. The file in progress is removed.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('No')),
        TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Yes')),
      ],
    ),
  );
  return yes ?? false;
}

Future<ConflictChoice> askConflictDialog(
  BuildContext context,
  String name, {
  required bool cut,
  required bool isDir,
  required bool destIsDir,
  required bool canKeepBoth,
  bool rename = false,
}) async {
  // A file and a folder never replace each other, and renaming never replaces a folder.
  final canReplace = isDir == destIsDir && !(rename && destIsDir);
  var action = canReplace
      ? ConflictAction.replace
      : canKeepBoth
          ? ConflictAction.keepBoth
          : ConflictAction.skip;
  var applyAll = false;
  final scroll = ScrollController();
  final res = await showDialog<ConflictChoice>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 40, vertical: 16),
        title: Text(destIsDir ? 'Folder already exists' : 'File already exists'),
        // Title and buttons stay put; the choices scroll when the screen is short.
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400, maxHeight: 360),
          child: Scrollbar(
          controller: scroll,
          thumbVisibility: true,
          child: Material(
            type: MaterialType.transparency,
            child: SingleChildScrollView(
              controller: scroll,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name, maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 8),
                  for (final (value, label, hint) in [
                    (
                      ConflictAction.replace,
                      rename ? 'Replace' : (cut ? 'Move and replace' : 'Copy and replace'),
                      canReplace ? null : (rename && destIsDir ? 'A folder is never replaced' : 'A file and a folder cannot replace each other'),
                    ),
                    (ConflictAction.skip, isDir ? 'Skip this folder' : 'Skip this file', null),
                    (
                      ConflictAction.keepBoth,
                      rename ? 'Keep both' : (cut ? 'Move but keep both files' : 'Copy but keep both files'),
                      canKeepBoth ? null : 'File name is too long to rename',
                    ),
                  ])
                    RadioListTile<ConflictAction>(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text(label),
                      subtitle: hint == null ? null : Text(hint),
                      value: value,
                      groupValue: action,
                      onChanged: (value == ConflictAction.keepBoth && !canKeepBoth) || (value == ConflictAction.replace && !canReplace)
                          ? null
                          : (v) => setLocal(() => action = v!),
                    ),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: const Text('Apply to subsequent conflicts'),
                    value: applyAll,
                    onChanged: (v) => setLocal(() => applyAll = v ?? false),
                  ),
                ],
              ),
            ),
          ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, const ConflictChoice(ConflictAction.cancel)),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, ConflictChoice(action, applyToAll: applyAll)),
            child: const Text('OK'),
          ),
        ],
      ),
    ),
  );
  return res ?? const ConflictChoice(ConflictAction.cancel);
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
  bool _confirming = false;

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
    if (_confirming) {
      return AlertDialog(
        title: Text(job.cut ? 'Cancel moving?' : 'Cancel copying?'),
        content: Text(
          'Files that are already finished stay in the destination. The file in progress is removed.',
          style: TextStyle(color: cs.onSurfaceVariant),
        ),
        actions: [
          TextButton(
            onPressed: () => setState(() => _confirming = false),
            child: const Text('No'),
          ),
          TextButton(
            onPressed: () {
              setState(() {
                _confirming = false;
                _cancelling = true;
              });
              job.cancel();
            },
            child: const Text('Yes'),
          ),
        ],
      );
    }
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
          onPressed: _cancelling ? null : () => setState(() => _confirming = true),
          child: Text(_cancelling ? 'Cancelling…' : 'Cancel'),
        ),
      ],
    );
  }
}
