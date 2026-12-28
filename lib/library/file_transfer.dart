import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

/// Android allows at most 255 bytes in a file name (UTF-8), so it must be lower than 256.
const maxNameBytes = 255;
const nameTooLongMessage = 'Your file name is too long. It must be lower than 256 bytes long.';

int utf8Bytes(String text) => utf8.encode(text).length;

class PasteProgress {
  const PasteProgress({
    this.name = '',
    this.done = 0,
    this.total = 0,
    this.item = 0,
    this.items = 0,
    this.elapsedMs = 0,
    this.bytesPerSec = 0,
  });
  final String name;
  final int done;
  final int total;
  final int item;
  final int items;
  final int elapsedMs;
  final int bytesPerSec;
  double get fraction => total > 0 ? (done / total).clamp(0.0, 1.0) : 0.0;
}

enum ConflictAction { replace, skip, keepBoth, cancel }

class ConflictChoice {
  const ConflictChoice(this.action, {this.applyToAll = false});
  final ConflictAction action;
  final bool applyToAll;
}

class PasteResult {
  int failed = 0;
  int skipped = 0;
  /// Items refused because they would delete or contain themselves (a folder into itself, or replacing the folder that holds the source).
  int blocked = 0;
  String? blockedPath;
  String? failedPath;
  bool cancelled = false;
  final List<String> completedSources = [];
  final List<(String, String)> moved = [];
  final List<(String, String)> copiedFiles = [];
  bool get ok => failed == 0 && !cancelled;
}

class PasteJob {
  PasteJob({required this.cut});
  final bool cut;
  bool _cancelled = false;
  bool get cancelled => _cancelled;
  final ValueNotifier<PasteProgress> progress = ValueNotifier(const PasteProgress());
  final ValueNotifier<bool> hidden = ValueNotifier(false);
  bool keepAwake = false;
  /// Asks the user what to do when the destination already exists.
  Future<ConflictChoice> Function(String srcPath, String dir, bool isDir)? onConflict;
  /// Called when a file is skipped because its keep-both name would not fit in 255 bytes.
  VoidCallback? onNameTooLong;
  /// Choice the user made with "Apply to subsequent conflicts".
  ConflictChoice? sticky;
  void cancel() => _cancelled = true;

  Future<ConflictChoice> askConflict(String srcPath, String dir, bool isDir) async {
    final ask = onConflict;
    if (ask == null) return const ConflictChoice(ConflictAction.keepBoth);
    return ask(srcPath, dir, isDir);
  }
}

class _Cancel implements Exception {
  const _Cancel();
}

Future<int> _sizeOf(String path) async {
  try {
    if (FileSystemEntity.isDirectorySync(path)) {
      var total = 0;
      await for (final e in Directory(path).list(recursive: true, followLinks: false)) {
        if (e is File) {
          try {
            total += await e.length();
          } catch (_) {}
        }
      }
      return total;
    }
    return await File(path).length();
  } catch (_) {
    return 0;
  }
}

/// The name keep-both saves under, or null when it would be over the byte limit.
String? keepBothName(String dir, String name, {required bool isDir}) {
  final keepName = p.basename(uniqueDest(dir, name, isDir: isDir));
  return utf8Bytes(keepName) <= maxNameBytes ? keepName : null;
}

const _doubleExtensions = ['.tar.gz', '.tar.bz2', '.tar.xz', '.tar.zst', '.tar.lz', '.tar.lzma', '.tar.z'];

(String, String) _splitName(String name, {required bool isDir}) {
  if (isDir) return (name, '');
  final lower = name.toLowerCase();
  for (final ext in _doubleExtensions) {
    if (lower.endsWith(ext) && name.length > ext.length) {
      return (name.substring(0, name.length - ext.length), name.substring(name.length - ext.length));
    }
  }
  return (p.basenameWithoutExtension(name), p.extension(name));
}

String uniqueDest(String dir, String name, {required bool isDir}) {
  var dest = p.join(dir, name);
  if (!_exists(dest)) return dest;
  final (stem, ext) = _splitName(name, isDir: isDir);
  var n = 1;
  while (true) {
    dest = p.join(dir, '$stem ($n)$ext');
    if (!_exists(dest)) return dest;
    n++;
  }
}

/// Name for a copy pasted into its own folder: clip_copy(1).mp4, or null when it would be over the byte limit.
String? sameFolderCopyName(String dir, String name, {required bool isDir}) {
  final (stem, ext) = _splitName(name, isDir: isDir);
  var n = 1;
  while (_exists(p.join(dir, '${stem}_copy($n)$ext'))) {
    n++;
  }
  final copyName = '${stem}_copy($n)$ext';
  return utf8Bytes(copyName) <= maxNameBytes ? copyName : null;
}

bool _exists(String path) => FileSystemEntity.typeSync(path, followLinks: false) != FileSystemEntityType.notFound;

Future<bool> dirIsWritable(String dir) async {
  try {
    final d = Directory(dir);
    if (!await d.exists()) return false;
    final probe = File(p.join(dir, '.vp_write_${DateTime.now().microsecondsSinceEpoch}'));
    await probe.writeAsBytes(const [0], flush: true);
    await probe.delete();
    return true;
  } catch (_) {
    return false;
  }
}

Future<PasteResult> transferAll(List<String> sources, String dir, PasteJob job) async {
  final result = PasteResult();
  final totals = <String, int>{};
  var total = 0;
  for (final s in sources) {
    if (job.cancelled) break;
    totals[s] = await _sizeOf(s);
    total += totals[s]!;
  }
  var done = 0;
  var lastTick = 0;
  final clock = Stopwatch()..start();

  void tick(String name, int item, {bool force = false}) {
    if (!force && clock.elapsedMilliseconds - lastTick < 100) return;
    lastTick = clock.elapsedMilliseconds;
    final ms = clock.elapsedMilliseconds.clamp(1, 1 << 30);
    final bps = (done * 1000) ~/ ms;
    job.progress.value = PasteProgress(
      name: name,
      done: done,
      total: total,
      item: item,
      items: sources.length,
      elapsedMs: ms,
      bytesPerSec: bps,
    );
  }

  // Entries (files and folders) this item created, removed again when it is cancelled or fails.
  // Anything that was already there is never in this list, so it is never deleted by a failed paste.
  var made = <String>[];
  // Entries left alone because a file and a folder share a name.
  var mergeSkipped = 0;

  String tmpName(String dest) =>
      p.join(p.dirname(dest), '.${p.basename(dest)}.${DateTime.now().microsecondsSinceEpoch}.vp_tmp');

  /// Puts a finished copy in place. A file replaces a file in one rename. Anything else is removed only now,
  /// after the copy is complete.
  void swapIn(String tmp, String dest) {
    final old = FileSystemEntity.typeSync(dest, followLinks: false);
    final fresh = FileSystemEntity.typeSync(tmp, followLinks: false);
    if (old == FileSystemEntityType.file && fresh == FileSystemEntityType.file) {
      File(tmp).renameSync(dest);
      return;
    }
    if (old == FileSystemEntityType.directory) {
      Directory(dest).deleteSync(recursive: true);
    } else if (old != FileSystemEntityType.notFound) {
      File(dest).deleteSync();
    }
    if (fresh == FileSystemEntityType.directory) {
      Directory(tmp).renameSync(dest);
    } else {
      File(tmp).renameSync(dest);
    }
  }

  Future<void> copyFile(File src, String dest, int item) async {
    Directory(p.dirname(dest)).createSync(recursive: true);
    final existing = FileSystemEntity.typeSync(dest, followLinks: false);
    if (existing == FileSystemEntityType.directory) {
      mergeSkipped++;
      return;
    }
    // A file that is already there stays untouched until the new copy is complete.
    final replacing = existing != FileSystemEntityType.notFound;
    final target = replacing ? tmpName(dest) : dest;
    if (!replacing) made.add(dest);
    final out = File(target).openWrite();
    // A failed open is reported through flush/close below; keep it from also escaping as an unhandled error.
    unawaited(out.done.then<void>((_) {}, onError: (Object _) {}));
    var sinceFlush = 0;
    var finished = false;
    try {
      await for (final chunk in src.openRead()) {
        if (job.cancelled) throw const _Cancel();
        out.add(chunk);
        done += chunk.length;
        sinceFlush += chunk.length;
        if (sinceFlush >= 4 * 1024 * 1024) {
          await out.flush();
          sinceFlush = 0;
        }
        tick(p.basename(src.path), item);
      }
      await out.flush();
      finished = true;
    } finally {
      await out.close();
      if (!finished && replacing) {
        try {
          File(target).deleteSync();
        } catch (_) {}
      }
    }
    try {
      File(target).setLastModifiedSync(src.lastModifiedSync());
    } catch (_) {}
    if (replacing) swapIn(target, dest);
    result.copiedFiles.add((src.path, dest));
  }

  Future<void> copyDir(Directory src, String dest, int item) async {
    final existing = FileSystemEntity.typeSync(dest, followLinks: false);
    if (existing == FileSystemEntityType.notFound) {
      Directory(dest).createSync(recursive: true);
      made.add(dest);
    } else if (existing != FileSystemEntityType.directory) {
      mergeSkipped++;
      return;
    }
    await for (final e in src.list(followLinks: false)) {
      if (job.cancelled) throw const _Cancel();
      final target = p.join(dest, p.basename(e.path));
      if (e is File) {
        await copyFile(e, target, item);
      } else if (e is Directory) {
        await copyDir(e, target, item);
      }
    }
  }

  void removePartial(String dest) {
    try {
      if (FileSystemEntity.isDirectorySync(dest)) {
        Directory(dest).deleteSync(recursive: true);
      } else if (File(dest).existsSync()) {
        File(dest).deleteSync();
      }
    } catch (_) {}
  }

  void undoCreated() {
    for (final path in made.reversed) {
      removePartial(path);
    }
    result.copiedFiles.removeWhere((c) => made.any((m) => c.$2 == m || p.isWithin(m, c.$2)));
  }

  for (var i = 0; i < sources.length; i++) {
    if (job.cancelled) break;
    final src = sources[i];
    final isDir = FileSystemEntity.isDirectorySync(src);
    if (!isDir && !File(src).existsSync()) {
      result.failed++;
      result.failedPath ??= src;
      continue;
    }
    if (isDir && (p.equals(src, dir) || p.isWithin(src, dir))) {
      result.blocked++;
      result.blockedPath ??= src;
      continue;
    }
    if (job.cut && p.equals(p.dirname(src), dir)) {
      result.completedSources.add(src);
      continue;
    }
    var dest = p.join(dir, p.basename(src));
    var replacing = false;
    if (!job.cut && p.equals(p.dirname(src), dir)) {
      // Pasting into the same folder never asks: replace would delete the source itself.
      final copyName = sameFolderCopyName(dir, p.basename(src), isDir: isDir);
      if (copyName == null) {
        job.onNameTooLong?.call();
        result.skipped++;
        continue;
      }
      dest = p.join(dir, copyName);
    } else if (_exists(dest)) {
      final choice = job.sticky ?? await job.askConflict(src, dir, isDir);
      if (choice.action == ConflictAction.cancel || job.cancelled) {
        job.cancel();
        break;
      }
      if (choice.applyToAll) job.sticky = ConflictChoice(choice.action, applyToAll: true);
      if (choice.action == ConflictAction.skip) {
        result.skipped++;
        continue;
      }
      if (choice.action == ConflictAction.replace) {
        if (p.equals(dest, src) || p.isWithin(dest, src)) {
          // The folder to replace holds the source: replacing it would delete the source too.
          result.blocked++;
          result.blockedPath ??= dest;
          continue;
        }
        replacing = true;
      } else {
        // Keep both: save under a free name. A name over the byte limit is skipped.
        final keepName = keepBothName(dir, p.basename(src), isDir: isDir);
        if (keepName == null) {
          job.onNameTooLong?.call();
          result.skipped++;
          continue;
        }
        dest = p.join(dir, keepName);
      }
    }
    tick(p.basename(src), i + 1, force: true);

    // Folder onto folder: the two are merged, nothing in the destination is deleted.
    final merge = replacing && isDir && FileSystemEntity.isDirectorySync(dest);

    if (job.cut && !merge) {
      try {
        // Renaming a file over a file replaces it in one step, so the old file is never missing.
        if (isDir) {
          await Directory(src).rename(dest);
        } else {
          await File(src).rename(dest);
        }
        done += totals[src] ?? 0;
        result.moved.add((src, dest));
        result.completedSources.add(src);
        tick(p.basename(src), i + 1, force: true);
        continue;
      } catch (_) {
      }
    }

    made = <String>[];
    mergeSkipped = 0;
    // Replacing copies to a temporary name first and swaps it in only after the copy is complete.
    final target = (replacing && !merge) ? tmpName(dest) : dest;
    try {
      if (isDir) {
        await copyDir(Directory(src), target, i + 1);
      } else {
        await copyFile(File(src), target, i + 1);
      }
      if (target != dest) {
        swapIn(target, dest);
        for (var k = 0; k < result.copiedFiles.length; k++) {
          final c = result.copiedFiles[k];
          if (c.$2 == target || p.isWithin(target, c.$2)) {
            result.copiedFiles[k] = (c.$1, dest + c.$2.substring(target.length));
          }
        }
      }
      if (mergeSkipped > 0) result.skipped++;
      if (job.cut) {
        // Entries that could not be merged stay in the source, so it is kept.
        if (mergeSkipped == 0) {
          try {
            if (isDir) {
              Directory(src).deleteSync(recursive: true);
            } else {
              File(src).deleteSync();
            }
          } catch (_) {}
          result.moved.add((src, dest));
        }
      }
      result.completedSources.add(src);
    } on _Cancel {
      undoCreated();
      break;
    } catch (_) {
      undoCreated();
      result.failed++;
      result.failedPath ??= dir;
    }
  }
  result.cancelled = job.cancelled;
  tick('', sources.length, force: true);
  return result;
}
