import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

/// Remembers the hidden partial copies a paste is writing, so ones left by a killed app get deleted.
/// Every entry carries the process id: another window of the running app must not touch a copy in progress.
class PasteTemps {
  PasteTemps._();

  static const _prefix = 'pasteTemp:';

  static String _key(String temp) => '$_prefix$pid:$temp';

  static Future<void> add(String temp) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key(temp), temp);
    } catch (_) {}
  }

  /// Forgets [temp] once it is gone. One that could not be deleted stays listed for the next start.
  static Future<void> removeIfGone(String temp) async {
    try {
      if (FileSystemEntity.typeSync(temp, followLinks: false) != FileSystemEntityType.notFound) return;
      await forget(temp);
    } catch (_) {}
  }

  static Future<void> forget(String temp) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_key(temp));
    } catch (_) {}
  }

  /// Deletes what earlier runs of the app left behind. Only listed paths are touched.
  static Future<void> sweep() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      for (final key in prefs.getKeys().toList()) {
        if (!key.startsWith(_prefix) || key.startsWith('$_prefix$pid:')) continue;
        final temp = prefs.getString(key);
        if (temp == null || !p.basename(temp).startsWith('.vp_paste_')) {
          await prefs.remove(key);
          continue;
        }
        try {
          final type = FileSystemEntity.typeSync(temp, followLinks: false);
          if (type == FileSystemEntityType.file) {
            await File(temp).delete();
          } else if (type == FileSystemEntityType.directory) {
            await Directory(temp).delete(recursive: true);
          } else if (!Directory(p.dirname(temp)).existsSync()) {
            continue; // The storage is not mounted: try again next start.
          }
          await prefs.remove(key);
        } catch (_) {}
      }
    } catch (_) {}
  }
}
