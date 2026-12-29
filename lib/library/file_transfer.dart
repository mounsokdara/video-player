import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:video_player_app/library/paste_temps.dart';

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
  /// Entries left alone because a file and a folder have the same name.
  int clashed = 0;
  String? failedPath;
  bool cancelled = false;
  final List<String> completedSources = [];
  final List<(String, String)> moved = [];
  final List<(String, String)> copiedFiles = [];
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
  Future<ConflictChoice> Function(String srcPath, String dir, bool isDir, String label)? onConflict;
  /// Called when a file is skipped because its keep-both name would not fit in 255 bytes.
  VoidCallback? onNameTooLong;
  /// Choice the user made with "Apply to subsequent conflicts".
  ConflictChoice? sticky;
  void cancel() => _cancelled = true;

  Future<ConflictChoice> askConflict(String srcPath, String dir, bool isDir, String label) async {
    final ask = onConflict;
    if (ask == null) return const ConflictChoice(ConflictAction.keepBoth);
    return ask(srcPath, dir, isDir, label);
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

Future<int> _fileCount(String path) async {
  try {
    if (!FileSystemEntity.isDirectorySync(path)) return 1;
    return await Directory(path).list(recursive: true, followLinks: false).where((e) => e is File).length;
  } catch (_) {
    return 0;
  }
}

/// Copy, cut and paste rules:
/// - A folder is always a folder. Folder onto folder merges them without asking, even when the source is inside
///   the destination. Every file that clashes inside them is asked about on its own.
/// - A file replaces only a file. A file and a folder with one name never replace each other.
/// - One entry at a time: each answer is carried out before the next question.
/// - Nothing is removed until what takes its place is complete, and no folder is deleted unless it is empty
///   or is this paste's own temporary copy.
Future<PasteResult> transferAll(List<String> sources, String dir, PasteJob job) async {
  final result = PasteResult();
  final totals = <String, int>{};
  var total = 0;
  // Files in the whole paste, and how many have been reached. Neither restarts after a question.
  var files = 0;
  var reached = 0;
  for (final s in sources) {
    if (job.cancelled) break;
    files += await _fileCount(s);
    totals[s] = await _sizeOf(s);
    total += totals[s]!;
  }
  var done = 0;
  var lastTick = 0;
  var serial = 0;
  final clock = Stopwatch()..start();

  void tick(String name, {bool force = false}) {
    if (!force && clock.elapsedMilliseconds - lastTick < 100) return;
    lastTick = clock.elapsedMilliseconds;
    final ms = clock.elapsedMilliseconds.clamp(1, 1 << 30);
    final bps = (done * 1000) ~/ ms;
    job.progress.value = PasteProgress(
      name: name,
      done: done,
      total: total,
      item: reached,
      items: files,
      elapsedMs: ms,
      bytesPerSec: bps,
    );
  }

  FileSystemEntityType typeOf(String path) => FileSystemEntity.typeSync(path, followLinks: false);

  Future<void> copyFile(File src, String dest, List<(String, String)> copied) async {
    final out = File(dest).openWrite();
    // A failed open is reported through flush/close below; keep it from also escaping as an unhandled error.
    unawaited(out.done.then<void>((_) {}, onError: (Object _) {}));
    var sinceFlush = 0;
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
        tick(p.basename(src.path));
      }
      await out.flush();
    } finally {
      await out.close();
    }
    try {
      File(dest).setLastModifiedSync(src.lastModifiedSync());
    } catch (_) {}
    copied.add((src.path, dest));
  }

  Future<void> copyDir(Directory src, String dest, List<(String, String)> copied) async {
    Directory(dest).createSync();
    // Listed up front, so the copy never walks into entries made while it runs.
    final entries = await src.list(followLinks: false).toList();
    for (final e in entries) {
      if (job.cancelled) throw const _Cancel();
      final target = p.join(dest, p.basename(e.path));
      if (e is File) {
        await copyFile(e, target, copied);
      } else if (e is Directory) {
        await copyDir(e, target, copied);
      }
    }
  }

  /// Removes this paste's own temporary copy. Never call it on anything the user made.
  void discard(String temp) {
    try {
      if (typeOf(temp) == FileSystemEntityType.directory) {
        Directory(temp).deleteSync(recursive: true);
      } else if (typeOf(temp) != FileSystemEntityType.notFound) {
        File(temp).deleteSync();
      }
    } catch (_) {}
  }

  String tempIn(String parent) => p.join(parent, '.vp_paste_${DateTime.now().microsecondsSinceEpoch}_${serial++}');

  void renameEntry(String from, String to) {
    switch (typeOf(from)) {
      case FileSystemEntityType.directory:
        Directory(from).renameSync(to);
      case FileSystemEntityType.link:
        Link(from).renameSync(to);
      default:
        File(from).renameSync(to);
    }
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
    if (!job.cut && p.equals(p.dirname(src), dir)) {
      // Pasting into the same folder never asks: the copy gets its own name.
      final copyName = sameFolderCopyName(dir, p.basename(src), isDir: isDir);
      if (copyName == null) {
        job.onNameTooLong?.call();
        result.skipped++;
        continue;
      }
      dest = p.join(dir, copyName);
    }

    var leftBehind = 0;
    // True once a nested copy has been read in full, so its bytes are not counted twice.
    var counted = false;

    void record(String origin, String to) {
      if (job.cut) {
        result.moved.add((origin, to));
      } else if (FileSystemEntity.isDirectorySync(to)) {
        for (final e in Directory(to).listSync(recursive: true, followLinks: false)) {
          if (e is File) result.copiedFiles.add((p.join(origin, p.relative(e.path, from: to)), e.path));
        }
      } else {
        result.copiedFiles.add((origin, to));
      }
    }

    /// Handles one entry completely before looking at the next: ask if it clashes, then copy or move it.
    /// [move] takes [from] away, [origin] is the path the user picked it by.
    Future<void> walk(String from, String to, String rel, String origin, bool move) async {
      if (job.cancelled) throw const _Cancel();
      final type = typeOf(from);
      if (type == FileSystemEntityType.link && !move) return;
      final fromDir = type == FileSystemEntityType.directory;
      final old = typeOf(to);
      final toDir = old == FileSystemEntityType.directory;

      Future<void> children() async {
        final entries = Directory(from).listSync(followLinks: false)..sort((a, b) => a.path.compareTo(b.path));
        for (final e in entries) {
          final name = p.basename(e.path);
          await walk(e.path, p.join(to, name), p.join(rel, name), p.join(origin, name), move);
        }
        if (move) {
          try {
            Directory(from).deleteSync(); // Only succeeds when empty.
          } catch (_) {}
        }
      }

      if (fromDir && toDir) return children();

      if (old != FileSystemEntityType.notFound) {
        final parent = p.dirname(to);
        final choice = job.sticky ?? await job.askConflict(from, parent, fromDir, p.join(p.basename(src), rel.isEmpty ? null : rel));
        if (choice.action == ConflictAction.cancel || job.cancelled) {
          job.cancel();
          throw const _Cancel();
        }
        if (choice.applyToAll) job.sticky = ConflictChoice(choice.action, applyToAll: true);
        String? name;
        if (choice.action == ConflictAction.replace && fromDir == toDir) {
          name = p.basename(to);
        } else if (choice.action == ConflictAction.replace) {
          result.clashed++;
        } else if (choice.action == ConflictAction.keepBoth) {
          // A free name that no other entry coming from the same source folder uses.
          final (stem, ext) = _splitName(p.basename(to), isDir: fromDir);
          var n = 1;
          do {
            name = '$stem (${n++})$ext';
          } while (_exists(p.join(parent, name)) || _exists(p.join(p.dirname(from), name)));
          if (utf8Bytes(name) > maxNameBytes) {
            job.onNameTooLong?.call();
            name = null;
          }
        }
        if (name == null) {
          leftBehind++;
          result.skipped++;
          if (!counted) done += await _sizeOf(from);
          reached += await _fileCount(from);
          return;
        }
        to = p.join(parent, name);
      }

      if (!fromDir) reached++;
      tick(p.basename(from), force: true);
      if (move) {
        final size = counted ? 0 : await _sizeOf(from);
        final inside = fromDir ? await _fileCount(from) : 0;
        try {
          // A file renamed over a file replaces it in one step, so the old file is never missing.
          renameEntry(from, to);
          done += size;
          reached += inside;
          record(origin, to);
          return;
        } on FileSystemException {
          // Another volume cannot be renamed into: copy below.
        }
      }
      if (fromDir) {
        Directory(to).createSync();
        return children();
      }
      // The destination is touched only once the copy is complete.
      final temp = tempIn(p.dirname(to));
      await PasteTemps.add(temp);
      try {
        await copyFile(File(from), temp, []);
        File(temp).renameSync(to);
      } finally {
        discard(temp);
        await PasteTemps.removeIfGone(temp);
      }
      if (move) {
        try {
          File(from).deleteSync();
        } catch (_) {
          leftBehind++;
        }
      }
      record(origin, to);
    }

    var from = src;
    var move = job.cut;
    String? temp;
    try {
      // Only a folder holding its own name again (T/T/T) would be written into while it is read.
      // Step it out of the way first: a cut renames it, a copy reads it into a temporary folder.
      if (isDir && p.isWithin(dest, src) && _exists(p.join(src, p.relative(src, from: dest)))) {
        if (job.cut) {
          // A visible name, so nothing is hidden if the app is killed here.
          from = uniqueDest(dir, p.basename(src), isDir: true);
          Directory(src).renameSync(from);
        } else {
          temp = tempIn(dir);
          await PasteTemps.add(temp);
          await copyDir(Directory(src), temp, []);
          // Entries are moved out of it from here on, so it is never swept at startup.
          await PasteTemps.forget(temp);
          from = temp;
          move = true;
          counted = true;
        }
      }
      await walk(from, dest, '', src, move);
      if (leftBehind == 0) result.completedSources.add(src);
    } on _Cancel {
      break;
    } catch (_) {
      result.failed++;
      result.failedPath ??= dir;
    } finally {
      if (temp != null) {
        discard(temp);
        await PasteTemps.removeIfGone(temp);
      }
      // Put back what was left in a folder that was stepped out.
      if (job.cut && from != src && typeOf(from) != FileSystemEntityType.notFound && !_exists(src)) {
        Directory(p.dirname(src)).createSync(recursive: true);
        Directory(from).renameSync(src);
      }
    }
  }
  result.cancelled = job.cancelled;
  tick('', force: true);
  return result;
}
