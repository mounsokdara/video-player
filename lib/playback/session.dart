import 'dart:io';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'package:video_player_app/native/android_bridge.dart';
import 'package:video_player_app/core/crash.dart';
import 'package:video_player_app/playback/engine.dart';
import 'package:video_player_app/core/models.dart';
import 'package:video_player_app/settings/settings.dart';

class MiniMemory {
  MiniMemory._();
  static double w = 168;
  static double? dx;
  static double? dy;
  static bool parked = false;
  static int parkSide = 0;

  static void reset() {
    w = 168;
    dx = null;
    dy = null;
    parked = false;
    parkSide = 0;
  }
}

class PlaybackSession {
  static PlaybackEngine? controller;
  static VideoItem? item;
  static List<VideoItem> playlist = [];
  static final Set<String> deletedPaths = <String>{};
  static int index = 0;
  static bool keepAlive = false;
  static bool hideMiniPlayer = false;
  static bool transferring = false;
  static bool replacing = false;
  static bool dockFull = false;
  static final ValueNotifier<double> dockProgress = ValueNotifier<double>(0);
  static VoidCallback? dockExpand;
  static VoidCallback? dockCloser;
  static double speed = 1;
  static AspectMode aspect = AspectMode.fit;
  static VoidCallback? onMutated;
  static Timer? sleepTimer;
  static Duration? sleepLeft;

  static bool _endedLatch = false;
  static bool _busy = false;
  static int _queuedDelta = 0;
  static int _failStreak = 0;
  static VoidCallback? _hook;
  static bool _away = false;
  static DateTime _notifyAt = DateTime.fromMillisecondsSinceEpoch(0);
  static bool _notifyPlaying = false;
  static String _notifyTitle = '';

  static const _endSlop = Duration(milliseconds: 400);

  static bool get active => keepAlive && controller != null && item != null;
  static bool get away => _away;

  static String hwdecName({bool forceSoftware = false}) => _hwdec(forceSoftware: forceSoftware);

  static String _hwdec({bool forceSoftware = false}) {
    if (forceSoftware || appSettings.decoder == DecoderMode.sw || !appSettings.hwPriority) {
      return 'no';
    }
    if (appSettings.decoder == DecoderMode.hw) return 'mediacodec-copy';
    return 'auto-copy';
  }

  static Future<PlaybackEngine> openWithFallback(VideoItem next, {bool forceSoftware = false}) async {
    try {
      return await _openOnce(next.path, hwdec: _hwdec(forceSoftware: forceSoftware));
    } catch (e, s) {
      // A file no extractor can read (AVI, FLV, ...) is unsupported, not a crash: no retry, no report.
      if (isUnsupportedFile(e, next.path)) rethrow;
      if (forceSoftware || _hwdec(forceSoftware: forceSoftware) == 'no') {
        CrashLog.record('PLAY', '$e', s);
        rethrow;
      }
      try {
        return await _openOnce(next.path, hwdec: 'no');
      } catch (e2, s2) {
        if (!isUnsupportedFile(e2, next.path)) CrashLog.record('PLAY', '$e2', s2);
        rethrow;
      }
    }
  }

  static Future<PlaybackEngine> _openOnce(String path, {required String hwdec}) async {
    final c = PlaybackEngine();
    try {
      await c.open(path, hwdec: hwdec);
      if (c.value.hasError) {
        throw StateError(c.value.errorDescription ?? 'Source error');
      }
      return c;
    } catch (e) {
      try {
        await c.close();
      } catch (_) {}
      rethrow;
    }
  }

  static void _listen() {
    _unlisten();
    final c = controller;
    if (c == null) return;
    void hook() => _onTick();
    _hook = hook;
    c.addListener(hook);
  }

  static void _unlisten() {
    final h = _hook;
    if (h != null) {
      try {
        controller?.removeListener(h);
      } catch (_) {}
    }
    _hook = null;
  }

  static void _onTick() {
    if (!keepAlive || _busy) return;
    final c = controller;
    if (c == null) return;
    try {
      if (c.value.hasError) {
        unawaited(_onSourceError(c.value.errorDescription));
        return;
      }
      if (c.value.completed) {
        unawaited(onEnded());
        return;
      }
      if (!c.value.isInitialized) return;
      final dur = c.value.duration;
      if (dur > Duration.zero &&
          c.value.position >= dur - _endSlop &&
          !c.value.isPlaying &&
          c.wantPlay) {
        unawaited(onEnded());
      }
      if (_away) notePlayback(c);
    } catch (e, s) {
      CrashLog.record('SESSION', '$e', s);
    }
  }

  static Future<void> _onSourceError(String? desc) async {
    if (_busy || !keepAlive) return;
    final current = item;
    final text = desc ?? '';
    if (current != null && _hwdec() != 'no') {
      await CrashLog.breadcrumb('Retry software decoder ${current.path}');
      final list = playlist;
      final at = index;
      final ok = await swapTo(current, list: list, at: at, forceSoftware: true);
      if (ok) return;
    }
    await CrashLog.breadcrumb('Source error ${item?.path}: $text');
    await skip(1, fromError: true);
    if (_failStreak >= playlist.length) {
      CrashLog.record('PLAY', text.isEmpty ? 'Source error' : text, null);
    }
  }

  static void bind(PlaybackEngine c, VideoItem next) {
    controller = c;
    item = next;
  }

  static void claim({
    required PlaybackEngine c,
    required VideoItem item,
    required List<VideoItem> list,
    required int at,
    required double speed,
    required AspectMode aspect,
  }) {
    controller = c;
    PlaybackSession.item = item;
    playlist = List<VideoItem>.from(list);
    index = at;
    PlaybackSession.speed = speed;
    PlaybackSession.aspect = aspect;
    keepAlive = true;
    hideMiniPlayer = false;
    _endedLatch = false;
    _failStreak = 0;
    _listen();
  }

  static PlaybackEngine? take() {
    _unlisten();
    keepAlive = false;
    transferring = false;
    _endedLatch = false;
    return controller;
  }

  static Future<void> stop() async {
    keepAlive = false;
    _unlisten();
    _endedLatch = false;
    _busy = false;
    _queuedDelta = 0;
    _failStreak = 0;
    _away = false;
    sleepTimer?.cancel();
    sleepTimer = null;
    sleepLeft = null;
    MiniMemory.reset();
    _notifyAt = DateTime.fromMillisecondsSinceEpoch(0);
    _notifyPlaying = false;
    _notifyTitle = '';
    final dying = controller;
    controller = null;
    item = null;
    playlist = [];
    deletedPaths.clear();
    onMutated?.call();
    try {
      await dying?.pause();
    } catch (_) {}
    await Future<void>.delayed(const Duration(milliseconds: 80));
    try {
      await dying?.close();
    } catch (_) {}
    await AndroidBridge.stopBackground();
    await AndroidBridge.abandonAudioFocus();
  }

  static void armSleep(Duration total) {
    sleepTimer?.cancel();
    sleepLeft = total;
    sleepTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      final left = sleepLeft;
      if (left == null) {
        t.cancel();
        return;
      }
      final next = left - const Duration(seconds: 1);
      if (next <= Duration.zero) {
        t.cancel();
        sleepTimer = null;
        sleepLeft = null;
        unawaited(_onSleepFire());
        return;
      }
      sleepLeft = next;
      onMutated?.call();
    });
  }

  static void cancelSleep() {
    sleepTimer?.cancel();
    sleepTimer = null;
    sleepLeft = null;
    onMutated?.call();
  }

  static Future<void> _onSleepFire() async {
    try {
      await controller?.pause();
    } catch (_) {}
    final closer = dockCloser;
    if (closer != null) {
      closer();
    } else {
      await stop();
    }
    try {
      appNavigator.currentState?.popUntil((r) => r.isFirst);
    } catch (_) {}
  }

  static Future<void> onAway({
    PlaybackEngine? engine,
    String? title,
    String? artist,
  }) async {
    if (_away) return;
    final c = engine ?? controller;
    if (c == null) return;
    _away = true;
    final name = title ?? item?.title ?? 'Video Player';
    final sub = artist ?? item?.folderName ?? 'Video Player';
    final keep = appSettings.backgroundPlay && c.wantPlay;
    if (!keep) {
      try {
        await c.pause();
      } catch (_) {}
      await AndroidBridge.abandonAudioFocus();
      await AndroidBridge.stopBackground();
      return;
    }
    await AndroidBridge.requestAudioFocus();
    await AndroidBridge.startBackground(
      title: name,
      artist: sub,
      playing: true,
      positionMs: c.value.position.inMilliseconds,
      durationMs: c.value.duration.inMilliseconds,
    );
    if (!c.value.isPlaying) {
      try {
        await c.play();
      } catch (_) {}
    }
  }

  static Future<void> onBack({PlaybackEngine? engine}) async {
    if (!_away) return;
    _away = false;
    _notifyAt = DateTime.fromMillisecondsSinceEpoch(0);
    await AndroidBridge.stopBackground();
  }

  static void notePlayback(PlaybackEngine c, {String? title, String? artist, bool force = false}) {
    if (!_away || !appSettings.backgroundPlay) return;
    unawaited(syncNotification(engine: c, title: title, artist: artist, force: force));
  }

  static Future<void> syncNotification({
    PlaybackEngine? engine,
    String? title,
    String? artist,
    bool force = false,
  }) async {
    if (!appSettings.backgroundPlay) {
      await AndroidBridge.stopBackground();
      return;
    }
    if (!_away) return;
    final c = engine ?? controller;
    if (c == null) {
      await AndroidBridge.stopBackground();
      return;
    }
    final playing = c.wantPlay;
    final name = title ?? item?.title ?? 'Video Player';
    final now = DateTime.now();
    final changed = playing != _notifyPlaying || name != _notifyTitle;
    if (!force && !changed && now.difference(_notifyAt) < const Duration(milliseconds: 800)) {
      return;
    }
    _notifyAt = now;
    _notifyPlaying = playing;
    _notifyTitle = name;
    await AndroidBridge.updateBackground(
      title: name,
      artist: artist ?? item?.folderName ?? 'Video Player',
      playing: playing,
      positionMs: c.value.position.inMilliseconds,
      durationMs: c.value.duration.inMilliseconds,
    );
  }

  static Future<void> applyOutput(PlaybackEngine c, VideoItem next) async {
    try {
      await c.setLooping(appSettings.playMode == PlayMode.repeatOne);
    } catch (_) {}
    try {
      await c.applyTempo(rate: speed, pitchShift: appSettings.pitchShift);
    } catch (_) {}
    await AndroidBridge.applyEqualizer(
      enabled: appSettings.eqEnabled,
      bands: appSettings.eqBands,
      bassOn: appSettings.bassBoostOn,
      bass: appSettings.bassBoost,
      surroundOn: appSettings.surroundOn,
      surround: appSettings.surround,
    );
    await AndroidBridge.setStereoVolume(appSettings.audioBalanceLeft, appSettings.audioBalanceRight);
    if (_away && appSettings.backgroundPlay) {
      await syncNotification(engine: c, title: next.title, artist: next.folderName, force: true);
    }
  }

  static Future<void> onEnded() async {
    if (_endedLatch || _busy || !keepAlive) return;
    _endedLatch = true;
    switch (appSettings.playMode) {
      case PlayMode.repeatOne:
        try {
          await controller?.seekTo(Duration.zero);
          await controller?.play();
        } catch (_) {}
        _endedLatch = false;

      case PlayMode.noAutoplay:
        return;

      case PlayMode.loopAll:
        await skip(1, fromEnd: true);

      case PlayMode.shuffle:
        await skip(1, fromEnd: true);

      case PlayMode.order:
        if (appSettings.autoPlayNext) {
          await skip(1, fromEnd: true);
        }
    }
  }

  static int nextIndex({required int delta}) {
    final list = playlist;
    if (list.isEmpty || delta == 0) return index;
    final mode = appSettings.playMode;
    final n = list.length;
    if (delta > 0 && mode == PlayMode.shuffle) {
      if (n == 1) return 0;
      var r = math.Random().nextInt(n);
      if (r == index) r = (r + 1) % n;
      return r;
    }
    final raw = index + delta;
    if (mode == PlayMode.loopAll) return ((raw % n) + n) % n;
    return math.max(0, math.min(n - 1, raw));
  }

  static bool isDeleted(String? path) => path != null && deletedPaths.contains(path);

  static bool isMissingSource(String path) {
    if (path.isEmpty) return true;
    if (deletedPaths.contains(path)) return true;
    if (path.startsWith('content:') ||
        path.startsWith('http://') ||
        path.startsWith('https://') ||
        path.startsWith('android.resource:')) {
      return false;
    }
    try {
      return !File(path).existsSync();
    } catch (_) {
      return true;
    }
  }

  /// The file is there but no extractor can read it (AVI, FLV, ...): unsupported, not deleted.
  static bool isUnsupportedFile(Object e, String path) {
    if (!e.toString().toLowerCase().contains('failed to instantiate extractor')) return false;
    if (path.startsWith('android.resource:')) return false;
    // Another app handed this over, and a content: address cannot be checked as a file.
    if (path.startsWith('content:')) return true;
    try {
      return File(path).existsSync();
    } catch (_) {
      return false;
    }
  }

  static bool isMissingOpenError(Object e) {
    final s = e.toString().toLowerCase();
    return s.contains('failed to instantiate extractor') ||
        s.contains('nosuchfile') ||
        s.contains('enoent') ||
        s.contains('no such file') ||
        s.contains('file not found') ||
        s.contains('cannot open file') ||
        s.contains('read-only file system');
  }

  static void appendToPlaylist(Iterable<VideoItem> items) {
    // Append-only: this must never replace, reorder, or drop anything
    // already queued, it only ever adds videos that truly aren't there yet.
    // Path is the identity check, applied twice - once to decide what's new,
    // once more over the merged result - so nothing already in the playlist
    // can end up duplicated even if it slipped in by some other path.
    final seen = <String>{for (final v in playlist) if (v.path.isNotEmpty) v.path};
    final add = <VideoItem>[];
    for (final v in items) {
      if (v.path.isEmpty) continue;
      if (seen.add(v.path)) add.add(v);
    }
    if (add.isEmpty) return;
    final merged = [...playlist, ...add];
    final recheck = <String>{};
    playlist = [for (final v in merged) if (v.path.isEmpty || recheck.add(v.path)) v];
    onMutated?.call();
  }

  static bool isInPlaylist(String path) => playlist.any((v) => v.path == path);

  static void removeFromPlaylist(Iterable<String> paths) {
    final drop = paths.toSet();
    if (drop.isEmpty) return;
    // `item` (the actually-playing video) is tracked separately from
    // `playlist` and isn't driven by it, so the currently-playing entry can
    // be removed from the list like any other without touching playback -
    // same as how a deleted-from-disk file keeps playing "from memory"
    // while disappearing from the queue. Refusing to remove it here used to
    // silently no-op the whole request whenever it targeted the playing
    // video, which is exactly the video this menu is most often opened for.
    final keepPlaying = item?.path;
    final wasPlayingAt = keepPlaying != null ? playlist.indexWhere((v) => v.path == keepPlaying) : -1;
    final before = playlist.length;
    playlist = [for (final v in playlist) if (!drop.contains(v.path)) v];
    if (playlist.length == before) return;
    if (keepPlaying != null) {
      final i = playlist.indexWhere((v) => v.path == keepPlaying);
      if (i >= 0) {
        index = i;
      } else if (playlist.isNotEmpty) {
        // The playing video itself was removed from the list; land the
        // cursor near where it used to sit so "up next" still makes sense.
        index = wasPlayingAt.clamp(0, playlist.length - 1);
      } else {
        index = 0;
      }
    } else if (index >= playlist.length) {
      index = playlist.isEmpty ? 0 : playlist.length - 1;
    }
    onMutated?.call();
  }

  static List<MapEntry<int, VideoItem>> removedSince(List<VideoItem> before) {
    final now = {for (final v in playlist) v.path};
    return [
      for (var i = 0; i < before.length; i++)
        if (!now.contains(before[i].path)) MapEntry(i, before[i]),
    ];
  }

  static void restoreToPlaylist(List<MapEntry<int, VideoItem>> entries) {
    if (entries.isEmpty) return;
    final keepPlaying = item?.path;
    final next = List<VideoItem>.from(playlist);
    final seen = {for (final v in next) v.path};
    for (final e in entries) {
      if (!seen.add(e.value.path)) continue;
      next.insert(e.key.clamp(0, next.length), e.value);
    }
    playlist = next;
    if (keepPlaying != null) {
      final i = playlist.indexWhere((v) => v.path == keepPlaying);
      if (i >= 0) index = i;
    }
    onMutated?.call();
  }

  static void markDeleted(Iterable<String> paths) {
    for (final path in paths) {
      if (path.isEmpty) continue;
      deletedPaths.add(path);
    }
    final current = item?.path;
    final before = playlist.length;
    playlist = [
      for (final v in playlist)
        if (v.path == current || !deletedPaths.contains(v.path)) v,
    ];
    if (playlist.length != before) {
      if (current != null) {
        final i = playlist.indexWhere((v) => v.path == current);
        if (i >= 0) index = i;
      } else if (index >= playlist.length) {
        index = playlist.isEmpty ? 0 : playlist.length - 1;
      }
      onMutated?.call();
    }
  }

  static void _dropDeletedExcept(String? keepPath) {
    final before = playlist.length;
    playlist = [
      for (final v in playlist)
        if (v.path == keepPath || !deletedPaths.contains(v.path)) v,
    ];
    if (keepPath != null) {
      final i = playlist.indexWhere((v) => v.path == keepPath);
      if (i >= 0) index = i;
      else if (index >= playlist.length) {
        index = playlist.isEmpty ? 0 : playlist.length - 1;
      }
    } else if (index >= playlist.length) {
      index = playlist.isEmpty ? 0 : playlist.length - 1;
    }
    if (playlist.length != before) onMutated?.call();
  }

  static void pruneDeleted({String? keepPath}) {
    final keep = keepPath ?? item?.path;
    for (final v in List<VideoItem>.from(playlist)) {
      if (v.path == keep) continue;
      if (deletedPaths.contains(v.path)) continue;
      try {
        if (!File(v.path).existsSync()) deletedPaths.add(v.path);
      } catch (_) {
        deletedPaths.add(v.path);
      }
    }
    _dropDeletedExcept(keep);
  }

  static Future<void> skip(int delta, {bool fromEnd = false, bool fromError = false}) async {
    if (_busy) {
      if (!fromEnd && !fromError) _queuedDelta += delta;
      return;
    }
    if (controller == null && item == null) return;
    final list = playlist;
    if (list.isEmpty) return;

    var next = nextIndex(delta: delta);
    if (next == index && delta < 0 && !fromEnd && !fromError) {
      try {
        await controller?.seekTo(Duration.zero);
        if (!(controller?.value.isPlaying ?? false)) await controller?.play();
      } catch (_) {}
      return;
    }
    if (fromError && next == index && list.length > 1) {
      next = (index + 1) % list.length;
    }
    if (next == index && !fromError) return;
    if (fromError) {
      _failStreak++;
      if (_failStreak >= list.length) return;
    } else {
      _failStreak = 0;
    }
    final leaving = item?.path;
    final ok = await swapTo(list[next], list: list, at: next);
    if (ok && leaving != null && deletedPaths.contains(leaving)) {
      _dropDeletedExcept(item?.path);
      onMutated?.call();
    }
    if (!ok && list.length > 1 && _failStreak < list.length) {
      await skip(1, fromError: true);
    }
    final queued = _queuedDelta;
    _queuedDelta = 0;
    if (queued != 0) await skip(queued);
  }

  static Future<bool> swapTo(VideoItem next, {required List<VideoItem> list, required int at, bool forceSoftware = false}) async {
    if (_busy) return false;
    if (isMissingSource(next.path) && next.path != item?.path) {
      markDeleted([next.path]);
      return false;
    }
    _busy = true;
    _endedLatch = true;
    final existing = controller;
    _unlisten();
    PlaybackEngine? created;
    try {
      late final PlaybackEngine engine;
      if (existing != null && existing.hasPlayer) {
        engine = existing;
        try {
          await engine.open(next.path, hwdec: _hwdec(forceSoftware: forceSoftware));
        } catch (_) {
          if (forceSoftware || _hwdec(forceSoftware: forceSoftware) == 'no') rethrow;
          await engine.open(next.path, hwdec: 'no');
        }
      } else {
        engine = await openWithFallback(next, forceSoftware: forceSoftware);
        created = engine;
      }
      await AndroidBridge.requestAudioFocus();
      controller = engine;
      item = next;
      playlist = [
        for (final v in list)
          if (v.path == next.path || !deletedPaths.contains(v.path)) v,
      ];
      final at2 = playlist.indexWhere((v) => v.path == next.path);
      index = at2 >= 0 ? at2 : 0;
      keepAlive = true;
      _failStreak = 0;
      _listen();
      await engine.play();
      _endedLatch = false;
      pruneDeleted(keepPath: next.path);
      onMutated?.call();
      await AndroidBridge.preparePreview(next.path);
      await applyOutput(engine, next);
      return true;
    } catch (e, s) {
      if (isUnsupportedFile(e, next.path)) {
        await CrashLog.breadcrumb('Open skipped unsupported ${next.path}: $e');
      } else if (isMissingOpenError(e) || isMissingSource(next.path)) {
        markDeleted([next.path]);
        await CrashLog.breadcrumb('Open skipped missing ${next.path}: $e');
      } else {
        CrashLog.record('PLAY', '$e', s);
      }
      if (created != null) {
        try {
          await created.close();
        } catch (_) {}
      }
      controller = existing;
      keepAlive = existing != null;
      if (existing != null) _listen();
      return false;
    } finally {
      _busy = false;
    }
  }
}
