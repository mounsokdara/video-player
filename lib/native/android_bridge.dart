import 'dart:typed_data';

import 'package:flutter/services.dart';

import 'package:video_player_app/core/models.dart';

class AndroidBridge {
  AndroidBridge._();
  static const _ch = MethodChannel('app.videoplayer/android');
  static const _ev = EventChannel('app.videoplayer/events');

  static Stream<Map<String, dynamic>>? _events;

  static Stream<Map<String, dynamic>> events() {
    if (_events == null) {
      final raw = _ev.receiveBroadcastStream().map((e) {
        if (e is Map) return Map<String, dynamic>.from(e);
        return <String, dynamic>{'type': '$e'};
      }).handleError((_) {});
      _events = raw.asBroadcastStream(onCancel: (_) {});
      _events!.listen((_) {});
    }
    return _events!;
  }

  static Future<bool> openRoute(String route) async {
    try {
      return await _ch.invokeMethod<bool>('openActivity', {'route': route}) ?? false;
    } catch (_) {
      return false;
    }
  }

  static const _capEv = EventChannel('app.videoplayer/captions');
  static Stream<Map<String, dynamic>>? _captionEvents;

  static Stream<Map<String, dynamic>> captionEvents() {
    if (_captionEvents == null) {
      final raw = _capEv
          .receiveBroadcastStream()
          .map((e) => e is Map ? Map<String, dynamic>.from(e) : <String, dynamic>{'type': '$e'})
          .handleError((_) {});
      _captionEvents = raw.asBroadcastStream(onCancel: (_) {});
      _captionEvents!.listen((_) {});
    }
    return _captionEvents!;
  }

  static Future<String> launchState() async {
    try {
      return await _ch.invokeMethod<String>('launchState') ?? 'launcher';
    } catch (_) {
      return 'launcher';
    }
  }

  static Future<void> finishViewer() async {
    try {
      await _ch.invokeMethod<bool>('finishViewer');
    } catch (_) {}
  }

  static Future<bool> openWithOtherApp(String path) async {
    try {
      return await _ch.invokeMethod<bool>('openWithOtherApp', {'path': path}) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> sharePaths(List<String> paths) async {
    if (paths.isEmpty) return false;
    try {
      return await _ch.invokeMethod<bool>('sharePaths', {'paths': paths}) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> openCaptionSettings() async {
    try {
      await _ch.invokeMethod<bool>('openCaptionSettings');
    } catch (_) {}
  }

  static Future<Map<String, dynamic>> captionStyle() async {
    try {
      final r = await _ch.invokeMethod<Map<Object?, Object?>>('captionStyle');
      return r == null ? <String, dynamic>{} : Map<String, dynamic>.from(r);
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  static Future<Map<String, dynamic>> liveCaptionStatus() async {
    try {
      final r = await _ch.invokeMethod<Map<Object?, Object?>>('liveCaptionStatus');
      return r == null ? <String, dynamic>{} : Map<String, dynamic>.from(r);
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  static Future<bool> liveCaptionStart(String path, int positionMs) async {
    try {
      return await _ch.invokeMethod<bool>('liveCaptionStart', {'path': path, 'positionMs': positionMs}) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> liveCaptionPlayhead(int positionMs) async {
    try {
      await _ch.invokeMethod<bool>('liveCaptionPlayhead', {'positionMs': positionMs});
    } catch (_) {}
  }

  static Future<void> liveCaptionStop({bool release = false}) async {
    try {
      await _ch.invokeMethod<bool>('liveCaptionStop', {'release': release});
    } catch (_) {}
  }

  static Future<int> sdkInt() async {
    try {
      return await _ch.invokeMethod<int>('sdkInt') ?? 0;
    } catch (_) {
      return 0;
    }
  }

  static Future<bool> hasAllFilesAccess() async {
    try {
      return await _ch.invokeMethod<bool>('hasAllFilesAccess') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> openFolderAccess(String path) async {
    try {
      return await _ch.invokeMethod<bool>('openFolderAccess', {'path': path}) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> requestAllFilesAccess() async {
    try {
      await _ch.invokeMethod('requestAllFilesAccess');
    } catch (_) {}
  }

  static Future<bool> canManageMedia() async {
    try {
      return await _ch.invokeMethod<bool>('canManageMedia') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> requestManageMedia() async {
    try {
      await _ch.invokeMethod('requestManageMedia');
    } catch (_) {}
  }

  static Future<List<StorageVolumeInfo>> listStorageVolumes() async {
    try {
      final raw = await _ch.invokeMethod<List<dynamic>>('listStorageVolumes') ?? [];
      return raw.map((e) {
        final m = Map<String, dynamic>.from(e as Map);
        return StorageVolumeInfo(
          path: m['path'] as String? ?? '',
          description: m['description'] as String? ?? 'Storage',
          isPrimary: m['isPrimary'] as bool? ?? false,
          isRemovable: m['isRemovable'] as bool? ?? false,
          isSd: m['isSd'] as bool? ?? false,
          isUsb: m['isUsb'] as bool? ?? false,
          state: m['state'] as String? ?? 'mounted',
        );
      }).where((v) => v.path.isNotEmpty).toList();
    } catch (_) {
      return [];
    }
  }

  static Future<List<Map<String, dynamic>>> listVideoFiles(
    String path, {
    bool includeHidden = false,
    bool hiddenOnly = false,
    bool skipNomedia = true,
  }) async {
    try {
      final raw = await _ch.invokeMethod<List<dynamic>>('listVideoFiles', {
        'path': path,
        'includeHidden': includeHidden,
        'hiddenOnly': hiddenOnly,
        'skipNomedia': skipNomedia,
      }) ?? [];
      return raw.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } catch (_) {
      return [];
    }
  }

  static Future<String?> pickTextFile() async {
    try {
      return await _ch.invokeMethod<String>('pickTextFile');
    } on PlatformException catch (e) {
      throw e.message ?? 'Could not read the file';
    }
  }

  static Future<bool> deletePath(String path) async {
    try {
      return await _ch.invokeMethod<bool>('deletePath', {'path': path}) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> deletePaths(List<String> paths) async {
    if (paths.isEmpty) return true;
    try {
      return await _ch.invokeMethod<bool>('deletePaths', {'paths': paths}) ?? false;
    } catch (_) {
      var ok = true;
      for (final path in paths) {
        if (!await deletePath(path)) ok = false;
      }
      return ok;
    }
  }

  static Future<String?> renamePath(String path, String name) async {
    try {
      return await _ch.invokeMethod<String>('renamePath', {'path': path, 'name': name});
    } catch (_) {
      return null;
    }
  }

  static Future<void> scanPaths(List<String> paths) async {
    try {
      await _ch.invokeMethod<void>('scanPaths', {'paths': paths});
    } catch (_) {}
  }

  static Future<int> fileSize(String path) async {
    try {
      return await _ch.invokeMethod<int>('fileSize', {'path': path}) ?? 0;
    } catch (_) {
      return 0;
    }
  }

  static Future<List<Map<String, dynamic>>> listIndexedVideos() async {
    try {
      final raw = await _ch.invokeMethod<List<dynamic>>('listIndexedVideos') ?? [];
      return raw.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> setOrientation(String mode) async {
    try {
      await _ch.invokeMethod('setOrientation', {'mode': mode});
    } catch (_) {}
  }

  static Future<void> setKeepScreenOn(bool on) async {
    try {
      await _ch.invokeMethod('setKeepScreenOn', {'on': on});
    } catch (_) {}
  }

  static Future<void> enterPip() async {
    try {
      await _ch.invokeMethod('enterPip');
    } catch (_) {}
  }

  static Future<void> setPipEnabled(bool on) async {
    try {
      await _ch.invokeMethod('setPipEnabled', {'on': on});
    } catch (_) {}
  }

  static Future<void> setPlaying(bool on) async {
    try {
      await _ch.invokeMethod('setPlaying', {'on': on});
    } catch (_) {}
  }

  static Future<void> applyEqualizer({
    required bool enabled,
    required List<int> bands,
    required bool bassOn,
    required int bass,
    required bool surroundOn,
    required int surround,
  }) async {
    try {
      await _ch.invokeMethod('applyEqualizer', {
        'enabled': enabled,
        'bands': bands,
        'bassOn': bassOn,
        'bass': bass,
        'surroundOn': surroundOn,
        'surround': surround,
      });
    } catch (_) {}
  }

  static Future<void> preparePreview(String path) async {
    try {
      await _ch.invokeMethod('preparePreview', {'path': path});
    } catch (_) {}
  }

  static Future<void> requestAudioFocus() async {
    try {
      await _ch.invokeMethod('requestAudioFocus');
    } catch (_) {}
  }

  static Future<void> abandonAudioFocus() async {
    try {
      await _ch.invokeMethod('abandonAudioFocus');
    } catch (_) {}
  }

  static Future<void> setForceAlwaysPlay(bool on) async {
    try {
      await _ch.invokeMethod('setForceAlwaysPlay', {'on': on});
    } catch (_) {}
  }

  static Future<void> showTransferNotification({
    required String title,
    required String text,
    required int progress,
    required int max,
  }) async {
    try {
      await _ch.invokeMethod('showTransferNotification', {
        'title': title,
        'text': text,
        'progress': progress,
        'max': max,
      });
    } catch (_) {}
  }

  static Future<void> cancelTransferNotification() async {
    try {
      await _ch.invokeMethod('cancelTransferNotification');
    } catch (_) {}
  }

  static Future<void> setStereoVolume(double left, double right) async {
    try {
      await _ch.invokeMethod('setStereoVolume', {
        'left': left.clamp(0.0, 1.0).toDouble(),
        'right': right.clamp(0.0, 1.0).toDouble(),
      });
    } catch (_) {}
  }

  static Future<void> startBackground({
    required String title,
    String? artist,
    bool playing = true,
    int positionMs = 0,
    int durationMs = 0,
  }) async {
    try {
      await _ch.invokeMethod('startBackground', {
        'title': title,
        'artist': artist ?? 'Video Player',
        'playing': playing,
        'positionMs': positionMs,
        'durationMs': durationMs,
      });
    } catch (_) {}
  }

  static Future<void> updateBackground({
    required String title,
    String? artist,
    bool playing = true,
    int positionMs = 0,
    int durationMs = 0,
  }) async {
    try {
      await _ch.invokeMethod('updateBackground', {
        'title': title,
        'artist': artist ?? 'Video Player',
        'playing': playing,
        'positionMs': positionMs,
        'durationMs': durationMs,
      });
    } catch (_) {}
  }

  static Future<void> stopBackground() async {
    try {
      await _ch.invokeMethod('stopBackground');
    } catch (_) {}
  }

  static Future<String?> saveScreenshotFile(String path, {String? title, required ScreenshotFormat format}) async {
    try {
      return await _ch.invokeMethod<String>('saveScreenshotFile', {
        'title': title ?? 'frame',
        'path': path,
        'ext': format.ext,
        'mime': format.mime,
      });
    } catch (_) {
      return null;
    }
  }

  static Future<String?> extractFrame({required String path, required ScreenshotFormat format, String? title, int positionMs = 0}) async {
    try {
      return await _ch.invokeMethod<String>('extractFrame', {
        'title': title ?? 'frame',
        'path': path,
        'positionMs': positionMs,
        'ext': format.ext,
        'mime': format.mime,
      });
    } catch (_) {
      return null;
    }
  }

  static Future<Uint8List?> thumbnailBytes(String path, {int size = 240}) async {
    try {
      final raw = await _ch.invokeMethod('thumbnailBytes', {
        'path': path,
        'size': size,
      });
      if (raw is Uint8List) return raw;
      if (raw is List<int>) return Uint8List.fromList(raw);
    } catch (_) {}
    return null;
  }

  static Future<Uint8List?> previewFrame({required String path, required int positionMs, int longEdge = 180}) async {
    try {
      final raw = await _ch.invokeMethod('previewFrame', {
        'path': path,
        'positionMs': positionMs,
        'longEdge': longEdge,
      });
      if (raw is Uint8List) return raw;
      if (raw is List<int>) return Uint8List.fromList(raw);
    } catch (_) {}
    return null;
  }

  static Future<Map<String, dynamic>?> mediaInfo(String path) async {
    try {
      final raw = await _ch.invokeMethod('mediaInfo', {'path': path});
      if (raw is Map) return Map<String, dynamic>.from(raw);
    } catch (_) {}
    return null;
  }

  static Future<Map<String, String>?> pendingOpen() async {
    try {
      final raw = await _ch.invokeMethod('pendingOpen');
      if (raw is Map) {
        final path = raw['path']?.toString();
        if (path == null || path.isEmpty) return null;
        final name = raw['name']?.toString();
        return {
          'path': path,
          if (name != null && name.isNotEmpty) 'name': name,
        };
      }
      if (raw is String && raw.isNotEmpty) return {'path': raw};
    } catch (_) {}
    return null;
  }

  static Future<String?> displayName(String path) async {
    try {
      return await _ch.invokeMethod<String>('displayName', {'path': path});
    } catch (_) {
      return null;
    }
  }

  static Future<void> toast(String msg) async {
    try {
      await _ch.invokeMethod('toast', {'msg': msg});
    } catch (_) {}
  }

  static Future<String?> lastCrash() async {
    try {
      return await _ch.invokeMethod<String>('lastCrash');
    } catch (_) {
      return null;
    }
  }

  static Future<void> applySystemBars({required bool lightIcons, required bool contrast, required bool hide}) async {
    try {
      await _ch.invokeMethod('applySystemBars', {
        'lightIcons': lightIcons,
        'contrast': contrast,
        'hide': hide,
      });
    } catch (_) {}
  }

  static Future<String> readDebugLog() async {
    try {
      return await _ch.invokeMethod<String>('readDebugLog') ?? '';
    } catch (_) {
      return '';
    }
  }

  static Future<String> peekCrash() async {
    try {
      return await _ch.invokeMethod<String>('peekCrash') ?? '';
    } catch (_) {
      return '';
    }
  }

  static Future<void> debugLog(String line) async {
    try {
      await _ch.invokeMethod('debugLog', {'line': line});
    } catch (_) {}
  }

  static Future<void> clearLogs() async {
    try {
      await _ch.invokeMethod('clearLogs');
    } catch (_) {}
  }

  static Future<void> breadcrumb(String action) async {
    try {
      await _ch.invokeMethod('breadcrumb', {'action': action});
    } catch (_) {}
  }

  static Future<bool> pickerAllowMultiple() async {
    try {
      return await _ch.invokeMethod<bool>('pickerAllowMultiple') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> completePick({String? path, List<String>? paths}) async {
    try {
      return await _ch.invokeMethod<bool>('completePick', {
            'path': path,
            'paths': paths,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> cancelPick() async {
    try {
      await _ch.invokeMethod('cancelPick');
    } catch (_) {}
  }
}
