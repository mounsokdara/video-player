import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:battery_plus/battery_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:screen_brightness/screen_brightness.dart';
import 'package:vibration/vibration.dart';
import 'package:video_player_app/library/delete_progress.dart';
import 'package:video_player_app/accessibility/live_caption/live_caption_overlay.dart';
import 'package:video_player_app/playback/engine.dart';
import 'package:volume_controller/volume_controller.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'package:video_player_app/native/android_bridge.dart';
import 'package:video_player_app/core/skeleton.dart';
import 'package:video_player_app/core/crash.dart';
import 'package:video_player_app/core/slide_snackbar.dart';
import 'package:video_player_app/core/developer_log.dart';
import 'package:video_player_app/player/hud.dart';
import 'package:video_player_app/core/insets.dart';
import 'package:video_player_app/library/library.dart';
import 'package:video_player_app/core/models.dart';
import 'package:video_player_app/player/render_sheet.dart';
import 'package:video_player_app/player/player_dock.dart';
import 'package:video_player_app/player/player_fx.dart';
import 'package:video_player_app/player/player_more.dart';
import 'package:video_player_app/player/player_picture.dart';
import 'package:video_player_app/settings/settings.dart';
import 'package:video_player_app/settings/settings_ui.dart';
import 'package:video_player_app/playback/session.dart';
import 'package:video_player_app/core/widgets.dart';
import 'package:video_player_app/core/reorder.dart';

part 'player_gestures.dart';
part 'player_sheets.dart';

class PlayerPage extends StatefulWidget {
  const PlayerPage({
    super.key,
    required this.playlist,
    required this.index,
    required this.onChanged,
    this.externalViewer = false,
    this.onExternalExit,
    this.dock,
  });
  final List<VideoItem> playlist;
  final int index;
  final VoidCallback onChanged;
  final bool externalViewer;
  final Future<void> Function()? onExternalExit;
  final PlayerDockLink? dock;

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  bool _inPip = false;
  // Sits above every page, sheet and dialog, so the PiP window only ever shows the video.
  OverlayEntry? _pipEntry;
  late int index;
  PlaybackEngine? vc;
  bool ready = false;
  bool showUi = true;
  bool locked = false;
  Timer? hideTimer;
  double brightness = 0.5;
  double volume = 0.5;
  String overlay = '';
  Timer? overlayTimer;
  bool speeding = false;
  double? abA;
  double? abB;
  Timer? clockTimer;
  Timer? persistTimer;
  DateTime now = DateTime.now();
  int battery = 100;
  late AspectMode aspect;
  double speed = 1;
  Offset? panStart;
  String panKind = '';
  double panBase = 0;
  bool night = false;
  bool mirror = false;
  bool invert = false;
  bool _lastPlaying = false;
  int _lastDurMs = -1;
  DateTime _lastUi = DateTime.fromMillisecondsSinceEpoch(0);
  StreamSubscription<Map<String, dynamic>>? events;
  double _zoomScale = 1;
  final _pts = <int, Offset>{};
  double _pinchBase = 1;
  double? _scrub;
  Uint8List? _previewBytes;
  double _previewAspect = 16 / 9;
  int _playerGen = 0;
  double? _systemBrightness;
  Offset _zoomPan = Offset.zero;
  Offset _pinchStartFocal = Offset.zero;
  Offset _pinchBasePan = Offset.zero;
  bool _pinching = false;
  bool _showZoomHud = false;
  Timer? _zoomHudTimer;
  Offset? _tapPos;
  bool _chromeHeld = false;
  // True while a full page is open on top: the player must not hide controls or system bars then.
  bool _covered = false;
  bool _uiBeforeTap = true;
  final _ripples = <RippleSpec>[];
  int _rippleSeq = 0;
  int _activeRipples = 0;
  int _leftCount = 0;
  int _rightCount = 0;
  bool _leftOn = false;
  bool _rightOn = false;
  bool _midOn = false;
  final _midBursts = <MidBurst>[];
  String? _currentSide;
  Timer? _leftHide;
  Timer? _rightHide;
  Timer? _midHide;
  DateTime _leftTap = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _rightTap = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _midTap = DateTime.fromMillisecondsSinceEpoch(0);
  String _gesture = '';
  DateTime? _gestureAt;
  bool _sawTwo = false;
  bool _previewBusy = false;
  double? _previewWant;
  bool _tapBurst = false;
  bool _ateTap = false;
  bool _handedOff = false;
  bool _endedLatch = false;

  bool _endArmed = false;
  int _armFromMs = -1;
  DateTime _openedAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime? _completedSince;
  Timer? _endRecheck;
  int _openFails = 0;
  bool _ytMax = false;
  bool _full = true;
  bool _ytQueue = false;
  late final AnimationController _ytMaxAnim;
  final GlobalKey _ytVideoKey = GlobalKey();
  final ScrollController _ytScroll = ScrollController();
  final ValueNotifier<int> _posTick = ValueNotifier<int>(0);
  late List<VideoItem> _queue;
  VoidCallback? _prevSessionMutated;
  VoidCallback? _wrappedMutated;

  VideoItem get item {
    if (_queue.isEmpty) {
      final s = PlaybackSession.item;
      if (s != null) return s;
      if (widget.playlist.isNotEmpty) {
        return widget.playlist[widget.index.clamp(0, widget.playlist.length - 1)];
      }
      throw StateError('Player queue is empty');
    }
    return _queue[index.clamp(0, _queue.length - 1)];
  }

  List<VideoItem> get list => _queue.isNotEmpty ? _queue : widget.playlist;
  bool get _watch => appSettings.playlistStyle == PlaylistUiStyle.youtube && _ytMaxAnim.value < 0.85;
  bool get _busyGesture => _pinching || _gesture == 'pan' || _gesture == 'hold' || _gesture == 'pinch';

  @override
  void initState() {
    super.initState();
    _ytMaxAnim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 320),
    );
    _ytMaxAnim.addListener(() {
      if (mounted) setState(() {});
    });
    _ytMaxAnim.addStatusListener((s) {
      if (s == AnimationStatus.completed || s == AnimationStatus.dismissed) {
        if (mounted) _applySystemUi();
      }
    });
    WidgetsBinding.instance.addObserver(this);
    _queue = List<VideoItem>.from(widget.playlist);
    _prevSessionMutated = PlaybackSession.onMutated;
    _wrappedMutated = () {
      _prevSessionMutated?.call();
      if (mounted) _syncPlaylistFromSession();
    };
    PlaybackSession.onMutated = _wrappedMutated;
    final dockLink = widget.dock;
    if (dockLink != null) {
      _full = dockLink.full;
      dockLink.next = _next;
      dockLink.prev = _prev;
      dockLink.detach = _detachForClose;
      dockLink.onFull = _onDockFull;
    }
    index = widget.index.clamp(0, widget.playlist.length - 1);
    // Keep PlaybackSession.playlist in step with the queue this player
    // actually opened with, right away - not just after the first reorder
    // or swipe-remove (_commitQueue) or on minimize/dispose (claim()).
    // Otherwise "Add/Remove from playlist" on an item visibly sitting in
    // Up Next checks PlaybackSession.isInPlaylist() against whatever queue
    // was left over from a previous video, so it can say "not in playlist"
    // for something the person is looking straight at in Up Next.
    PlaybackSession.playlist = List<VideoItem>.from(_queue);
    PlaybackSession.index = index;
    aspect = appSettings.aspect;
    speed = appSettings.rememberSpeed ? appSettings.speed : 1;
    night = appSettings.nightMode;
    mirror = appSettings.mirror;
    invert = appSettings.invertColors;
    bool kept = false;
    try {
      kept = PlaybackSession.controller != null &&
          PlaybackSession.controller!.hasPlayer &&
          PlaybackSession.controller!.value.isInitialized &&
          PlaybackSession.item?.path == widget.playlist[index].path;
    } catch (_) {
      kept = false;
    }
    PlaybackSession.transferring = false;
    if (kept) {
      vc = PlaybackSession.take();
      ready = true;
      speed = PlaybackSession.speed;
      aspect = PlaybackSession.aspect;
      vc?.addListener(_tick);
      _lastPlaying = vc?.value.isPlaying ?? false;
      _posTick.value = vc?.value.position.inMilliseconds ?? 0;
      _endedLatch = false;
      _endArmed = true;
      _openedAt = DateTime.now().subtract(const Duration(seconds: 5));
      _openFails = 0;
      final keptEngine = vc;
      if (keptEngine != null) PlaybackSession.bind(keptEngine, item);
      unawaited(WakelockPlus.enable());
      unawaited(AndroidBridge.setKeepScreenOn(true));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_hookBrightness());
      });
      unawaited(AndroidBridge.requestAudioFocus());
      unawaited(_applyEq());
      _syncPip();
      _applySystemUi();
      _applyRotation();
      _applySpeed();
      _armHide();
    } else {
      unawaited(_startNew());
    }
    clockTimer = Timer.periodic(const Duration(seconds: 20), (_) {
      if (!mounted) return;
      if (!appSettings.showClock && !appSettings.showBattery) return;
      setState(() => now = DateTime.now());
      Battery().batteryLevel.then((v) {
        if (mounted && v != battery) setState(() => battery = v);
      }).catchError((_) {});
    });
    persistTimer = Timer.periodic(const Duration(seconds: 4), (_) => _persistProgress());
    events = AndroidBridge.events().listen((e) {
      if (e['type'] == 'pip') {
        if (mounted) _setPip(e['on'] == true);
      } else if (e['type'] == 'media') {
        switch (e['action']) {
          case 'play':
            if (PlaybackSession.away && !appSettings.backgroundPlay) break;
            unawaited(AndroidBridge.requestAudioFocus());
            vc?.setVolume(1);
            unawaited(AndroidBridge.setStereoVolume(appSettings.audioBalanceLeft, appSettings.audioBalanceRight));
            unawaited(vc?.play() ?? Future<void>.value());
          case 'pause':
            vc?.pause();
          case 'duck':
            vc?.setVolume(0.2);
          case 'unduck':
            vc?.setVolume(1);
            unawaited(AndroidBridge.setStereoVolume(appSettings.audioBalanceLeft, appSettings.audioBalanceRight));
          case 'next':
            unawaited(_next());
          case 'prev':
            unawaited(_prev());
          case 'seek':
            final ms = e['positionMs'];
            if (ms is num) unawaited(vc?.seekTo(Duration(milliseconds: ms.round())) ?? Future<void>.value());
        }
      }
    });
  }

  void _setPip(bool on) {
    if (on == _inPip) return;
    if (on) {
      final overlay = Navigator.of(context, rootNavigator: true).overlay;
      if (overlay == null) return;
      setState(() => _inPip = true);
      final entry = OverlayEntry(
        builder: (context) => Material(color: Colors.black, child: _pipStage(vc, MediaQuery.sizeOf(context))),
      );
      _pipEntry = entry;
      overlay.insert(entry);
    } else {
      setState(() => _inPip = false);
      _removePipEntry();
    }
  }

  void _removePipEntry() {
    _pipEntry?.remove();
    _pipEntry = null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    DeveloperLog.lifecycle('state=${state.name}');
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      // Drop tap effects so none of them is drawn again when the player comes back.
      if (mounted) {
        setState(() {
          _ripples.clear();
          _activeRipples = 0;
          _midBursts.clear();
          _midHide?.cancel();
          _midOn = false;
          _resetSide('left');
          _resetSide('right');
        });
      }
      _persistProgress();
      unawaited(PlaybackSession.onAway(
        engine: vc,
        title: item.title,
        artist: item.folderName,
      ));
    } else if (state == AppLifecycleState.resumed) {
      unawaited(PlaybackSession.onBack(engine: vc));
      _applySystemUi();
    }
  }

  Future<void> _boot() async {
    await WakelockPlus.enable();
    await AndroidBridge.setKeepScreenOn(true);
    await AndroidBridge.setPlaying(false);
    await AndroidBridge.setPipEnabled(false);
    _applySystemUi();
    _applyRotation();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _hookBrightness();
      try {
        VolumeController.instance.showSystemUI = false;
        volume = await VolumeController.instance.getVolume();
      } catch (_) {}
      if (mounted) setState(() {});
    });
    await _openCurrent();
  }

  Future<void> _startNew() async {
    final other = PlaybackSession.controller;
    if (other != null && other != vc) {
      await PlaybackSession.stop();
    }
    if (mounted) await _boot();
  }

  void _applyRotation() {
    if (!_full) return;
    final m = switch (appSettings.rotation) {
      RotationLock.none => 'none',
      RotationLock.auto => 'sensor',
      RotationLock.autoVideo => _orientForVideo(),
      RotationLock.landscape => 'landscape',
      RotationLock.portrait => 'portrait',
      RotationLock.landscapeNormal => 'landscape_normal',
      RotationLock.landscapeReverse => 'landscape_reverse',
      RotationLock.portraitNormal => 'portrait_normal',
      RotationLock.portraitReverse => 'portrait_reverse',
    };
    AndroidBridge.setOrientation(m);
  }

  String _orientForVideo() {
    Size? s;
    try {
      s = vc?.value.size;
    } catch (_) {}
    if (s == null || s.width <= 0 || s.height <= 0) {
      if (item.width > 0 && item.height > 0) {
        s = Size(item.width.toDouble(), item.height.toDouble());
      }
    }
    if (s == null || s.width <= 0 || s.height <= 0) return 'none';
    if (s.width > s.height) return 'landscape_normal';
    if (s.width < s.height) return 'portrait_normal';
    return 'none';
  }

  void _applySystemUi() {
    if (!_full || _covered) return;
    SystemBars.alwaysHide = appSettings.alwaysHideNavBar;
    final sheetOpen = SystemBars.popupCount > 0;
    final hide = !sheetOpen && !_watch && (appSettings.alwaysHideNavBar || !showUi);
    SystemBars.setStrip(null);
    SystemBars.apply(icons: Brightness.light, contrast: _watch, hide: hide);
  }

  void _setYtMax(bool max) {
    if (max == _ytMax && (max ? _ytMaxAnim.isCompleted : _ytMaxAnim.isDismissed)) {
      return;
    }
    setState(() {
      _ytMax = max;
      if (!max) {
        _ytQueue = false;
        _resetZoom();
      }
      showUi = true;
    });
    if (max && _ytScroll.hasClients) {
      _ytScroll.jumpTo(0);
    }
    if (appSettings.reduceMotion) {
      _ytMaxAnim.value = max ? 1 : 0;
    } else if (max) {
      unawaited(_ytMaxAnim.forward());
    } else {
      unawaited(_ytMaxAnim.reverse());
    }
    _applySystemUi();
    _armHide();
  }

  void _resetZoom() {
    _zoomScale = 1;
    _zoomPan = Offset.zero;
    _pinching = false;
    _showZoomHud = false;
    _zoomHudTimer?.cancel();
  }

  void _syncPip() {
    final playing = vc?.value.isPlaying ?? false;
    AndroidBridge.setPlaying(playing);
    AndroidBridge.setPipEnabled(_full && appSettings.autoMiniplayer && playing);
  }

  void _onDockFull(bool full) {
    if (full == _full) return;
    _full = full;
    if (full) {
      showUi = true;
      if (mounted) setState(() {});
      WakelockPlus.enable();
      AndroidBridge.setKeepScreenOn(true);
      _applySystemUi();
      _applyRotation();
      _syncPip();
      _armHide();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _full) unawaited(_hookBrightness());
      });
    } else {
      hideTimer?.cancel();
      locked = false;
      speeding = false;
      _gesture = '';
      _scrub = null;
      _previewBytes = null;
      _ytQueue = false;
      _ytMax = false;
      _ytMaxAnim.value = 0;
      _resetZoom();
      unawaited(_applySpeed());
      unawaited(_unhookBrightness());
      WakelockPlus.disable();
      AndroidBridge.setKeepScreenOn(false);
      AndroidBridge.setPipEnabled(false);
      AndroidBridge.setOrientation('none');
      SystemBars.alwaysHide = false;
      SystemBars.setStrip(SystemBars.homeStrip);
      final darkTheme = mounted && Theme.of(context).brightness == Brightness.dark;
      SystemBars.apply(icons: darkTheme ? Brightness.light : Brightness.dark, contrast: true, hide: false);
      if (mounted) setState(() {});
    }
  }

  void _detachForClose() {
    if (_handedOff) return;
    _handedOff = true;
    _endedLatch = true;
    _playerGen++;
    _endRecheck?.cancel();
    hideTimer?.cancel();
    persistTimer?.cancel();
    unawaited(_persistProgress());
    vc?.removeListener(_tick);
    vc = null;
    if (mounted) setState(() {});
  }

  Future<void> _applySpeed() async {
    final rate = speeding ? 2.0 : speed;
    try {
      await vc?.applyTempo(rate: rate, pitchShift: appSettings.pitchShift);
    } catch (e, s) {
      CrashLog.record('SPEED', '$e', s);
    }
  }

  Future<void> _persistProgress() async {
    final c = vc;
    if (c == null || !c.value.isInitialized) return;
    final dur = c.value.duration.inMilliseconds;
    if (dur <= 0) return;
    final p = (c.value.position.inMilliseconds / dur).clamp(0.0, 1.0).toDouble();
    if ((p - _lastSavedProgress).abs() < 0.002 && item.path == _lastSavedPath) return;
    _lastSavedProgress = p;
    _lastSavedPath = item.path;
    item.progress = p;
    appSettings.resumeMap[item.path] = p;
    await appSettings.saveResume();
  }

  double _lastSavedProgress = -1;
  String? _lastSavedPath;

  void _syncPlaylistFromSession({String? keepPath}) {
    final keep = keepPath ?? PlaybackSession.item?.path;
    final s = PlaybackSession.playlist.isNotEmpty
        ? PlaybackSession.playlist
        : List<VideoItem>.from(_queue.isNotEmpty ? _queue : widget.playlist);
    final next = [
      for (final v in s)
        if (v.path == keep || !PlaybackSession.isDeleted(v.path)) v,
    ];
    if (next.isEmpty && keep != null) {
      for (final v in s) {
        if (v.path == keep) {
          next.add(v);
          break;
        }
      }
    }
    if (next.isEmpty && _queue.isNotEmpty) {
      if (mounted) setState(() {});
      return;
    }
    if (next.isEmpty) return;
    _queue = next;
    if (keep != null) {
      final i = _queue.indexWhere((v) => v.path == keep);
      if (i >= 0) index = i;
    }
    if (index >= _queue.length) {
      index = _queue.isEmpty ? 0 : _queue.length - 1;
    }
    if (mounted) setState(() {});
  }

  Future<void> _openCurrent() async {
    final gen = ++_playerGen;
    ready = false;
    _endedLatch = false;
    _endArmed = false;
    _armFromMs = -1;
    _completedSince = null;
    _endRecheck?.cancel();
    _scrub = null;
    _previewBytes = null;
    _resetZoom();
    _pts.clear();
    _sawTwo = false;
    _gestureAt = null;
    _gesture = '';
    _posTick.value = 0;
    if (mounted) setState(() {});
    final leaving = PlaybackSession.item?.path;
    if (PlaybackSession.isMissingSource(item.path) && item.path != leaving) {
      PlaybackSession.markDeleted([item.path]);
      _syncPlaylistFromSession();
      if (list.length > 1 && appSettings.playMode != PlayMode.noAutoplay) {
        await _next();
      }
      return;
    }
    final existing = vc;
    PlaybackEngine? opened;
    try {
      await CrashLog.breadcrumb('Open video ${item.path}');
      late final PlaybackEngine engine;
      if (existing != null && existing.hasPlayer) {
        engine = existing;
        try {
          await engine.open(item.path, hwdec: PlaybackSession.hwdecName());
        } catch (_) {
          await engine.open(item.path, hwdec: 'no');
        }
      } else {
        engine = await PlaybackSession.openWithFallback(item);
        opened = engine;
        if (!mounted || gen != _playerGen) {
          try {
            await engine.close();
          } catch (_) {}
          return;
        }
        engine.addListener(_tick);
      }
      if (!mounted || gen != _playerGen) {
        if (opened != null) {
          try {
            await opened.close();
          } catch (_) {}
        }
        return;
      }
      if (appSettings.resumePlayback) {
        final p = appSettings.resumeMap[item.path] ?? item.progress;
        final dur = engine.value.duration;
        if (p > 0 && p < 0.97 && dur.inMilliseconds > 0) {
          await engine.seekTo(Duration(milliseconds: (dur.inMilliseconds * p).round()));
        }
      }
      await engine.setLooping(appSettings.playMode == PlayMode.repeatOne);
      if (engine.value.hasError) {
        throw StateError(engine.value.errorDescription ?? 'Player failed to start');
      }
      vc = engine;
      PlaybackSession.bind(engine, item);
      if (leaving != null && leaving != item.path) {
        if (PlaybackSession.isDeleted(leaving) || PlaybackSession.isMissingSource(leaving)) {
          PlaybackSession.markDeleted([leaving]);
        }
        PlaybackSession.pruneDeleted(keepPath: item.path);
      }
      _syncPlaylistFromSession(keepPath: item.path);
      _openFails = 0;
      _endedLatch = false;
      _openedAt = DateTime.now();
      await AndroidBridge.requestAudioFocus();
      await engine.play();
      _lastPlaying = engine.value.isPlaying;
      if (mounted) setState(() {});
      _posTick.value = engine.value.position.inMilliseconds;
      _syncPip();
      unawaited(_applySpeed());
      unawaited(AndroidBridge.preparePreview(item.path));
      unawaited(_applyEq());
      _applyRotation();
      if (mounted && gen == _playerGen) setState(() => ready = true);
      _armHide();
    } catch (e, s) {
      await CrashLog.breadcrumb('Open failed ${item.path}: $e');
      if (opened != null) {
        try {
          await opened.close();
        } catch (_) {}
        if (gen == _playerGen) vc = null;
      }
      if (mounted) setState(() => ready = false);
      if (mounted && gen == _playerGen) {
        final unsupported = PlaybackSession.isUnsupportedFile(e, item.path);
        final missing = !unsupported && (PlaybackSession.isMissingOpenError(e) || PlaybackSession.isMissingSource(item.path));
        if (missing) {
          PlaybackSession.markDeleted([item.path]);
        } else {
          SlideSnackBar.show(context, message: 'Unable to play video cuz your file is an unsupported format bro', behavior: SnackBarBehavior.floating);
        }
        _openFails++;
        if (_openFails < list.length && appSettings.playMode != PlayMode.noAutoplay) {
          await _next();
        } else if (!missing && !unsupported) {
          CrashLog.record('PLAY', '$e', s);
        }
      }
    }
  }

  void _tick() {
    final c = vc;
    if (c == null || !mounted) return;
    try {
      if (!c.value.isInitialized) return;
      if (c.value.hasError) {
        final desc = c.value.errorDescription ?? '';
        unawaited(CrashLog.breadcrumb('Source error ${item.path}: $desc'));
        if (!_endedLatch) {
          _endedLatch = true;
          DeveloperLog.player('next: source error ${c.value.errorDescription ?? ''}');
          unawaited(_next());
        }
        return;
      }
      final pos = c.value.position.inMilliseconds.toDouble();
      final posMs = c.value.position.inMilliseconds;
      final durMs = c.value.duration.inMilliseconds;
      if (durMs > 0) {
        final p = (pos / durMs).clamp(0.0, 1.0).toDouble();
        item.progress = p;
        appSettings.resumeMap[item.path] = p;
      }
      if (abA != null && abB != null && pos / 1000 >= abB!) {
        c.seekTo(Duration(milliseconds: (abA! * 1000).round()));
      }
      final playing = c.value.isPlaying;
      final nowTick = DateTime.now();
      if (durMs != _lastDurMs) {
        _lastDurMs = durMs;
        if (mounted) setState(() {});
      }
      if (playing != _lastPlaying) {
        _lastPlaying = playing;
        _syncPip();
        PlaybackSession.notePlayback(c, title: item.title, artist: item.folderName, force: true);
        if (mounted) setState(() {});
      } else if (PlaybackSession.away) {
        PlaybackSession.notePlayback(c, title: item.title, artist: item.folderName);
      }
      if (!_endArmed && ready && playing) {
        if (_armFromMs < 0) {
          _armFromMs = posMs;
        } else if ((posMs - _armFromMs).abs() >= 500) {
          _endArmed = true;
        }
      }
      if (_endedLatch && playing && !c.value.completed && durMs > 0 && posMs < durMs - 1500) {
        _endedLatch = false;
        _completedSince = null;
      }
      final hardEnd = c.value.completed && !playing && durMs > 0;
      final gateOk = _endArmed && nowTick.difference(_openedAt) >= const Duration(milliseconds: 1500);
      if (!_endedLatch && ready && (gateOk || hardEnd)) {
        final nearEnd = durMs > 0 && posMs >= durMs - 400;
        final completedSane = c.value.completed && (durMs <= 0 || posMs >= durMs - 3000);
        if (c.value.completed && !playing) {
          _completedSince ??= nowTick;
          if (!completedSane) {
            _endRecheck?.cancel();
            _endRecheck = Timer(const Duration(milliseconds: 2000), () {
              if (mounted) _tick();
            });
          }
        } else {
          _completedSince = null;
        }
        final completedHeld = _completedSince != null &&
            nowTick.difference(_completedSince!) >= const Duration(milliseconds: 1800);
        if (completedSane || completedHeld || (nearEnd && !playing)) {
          _endedLatch = true;
          DeveloperLog.player('next: ended pos=${posMs}ms dur=${durMs}ms completed=${c.value.completed}');
          _onEnded();
        }
      }
      if (nowTick.difference(_lastUi) >= const Duration(milliseconds: 200)) {
        _lastUi = nowTick;
        final ms = c.value.position.inMilliseconds;
        if (_posTick.value != ms) _posTick.value = ms;
      }
    } catch (e, s) {
      CrashLog.record('TICK', '$e', s);
    }
  }

  Future<void> _onEnded() async {
    switch (appSettings.playMode) {
      case PlayMode.repeatOne:
        await vc?.seekTo(Duration.zero);
        await vc?.play();
        _endedLatch = false;
      case PlayMode.noAutoplay:
        return;
      case PlayMode.loopAll:
      case PlayMode.order:
      case PlayMode.shuffle:
        if (appSettings.autoPlayNext || appSettings.playMode == PlayMode.loopAll || appSettings.playMode == PlayMode.shuffle) {
          await _next();
        }
    }
  }

  Future<void> _next() async {
    if (list.isEmpty) return;
    if (appSettings.playMode == PlayMode.shuffle) {
      index = math.Random().nextInt(list.length);
    } else {
      if (index >= list.length - 1) {
        if (appSettings.playMode == PlayMode.loopAll || _openFails > 0) {
          index = 0;
        } else {
          return;
        }
      } else {
        index += 1;
      }
    }
    await _openCurrent();
  }

  Future<void> _prev() async {
    if (list.isEmpty) return;
    if (index > 0) {
      index -= 1;
    } else if (appSettings.playMode == PlayMode.loopAll) {
      index = list.length - 1;
    } else {
      await vc?.seekTo(Duration.zero);
      return;
    }
    await _openCurrent();
  }

  void _setUi(bool on) {
    setState(() => showUi = on);
    _applySystemUi();
    if (on) _armHide();
  }

  void _armHide() {
    hideTimer?.cancel();
    if (locked || _covered || _chromeHeld || _scrub != null) return;
    hideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && _full && (vc?.value.isPlaying ?? false) && !locked && !_chromeHeld && _scrub == null) {
        _setUi(false);
      }
    });
  }

  Future<void> _openOverPlayer(Widget page) async {
    _covered = true;
    hideTimer?.cancel();
    // Otherwise the system UI callback hides the navigation bar again on the new page.
    SystemBars.alwaysHide = false;
    try {
      await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => page));
    } finally {
      _covered = false;
      if (mounted) {
        setState(() => showUi = !locked);
        _applySystemUi();
        _armHide();
      }
    }
  }

  Future<void> _openEqualizer() async {
    try {
      await CrashLog.breadcrumb('Open equalizer');
      if (!mounted) return;
      await _openOverPlayer(const EqualizerPage());
      await _applyEq();
    } catch (e, s) {
      CrashLog.record('EQ', '$e', s);
    }
  }

  void _holdChrome(bool on) {
    _chromeHeld = on;
    if (on) {
      hideTimer?.cancel();
    } else {
      _armHide();
    }
  }

  void _flash(String text) {
    if (!mounted) return;
    setState(() => overlay = text);
    overlayTimer?.cancel();
    overlayTimer = Timer(const Duration(milliseconds: 700), () {
      if (mounted) setState(() => overlay = '');
    });
  }

  Future<void> _applyEq() async {
    await AndroidBridge.applyEqualizer(
      enabled: appSettings.eqEnabled,
      bands: appSettings.eqBands,
      bassOn: appSettings.bassBoostOn,
      bass: appSettings.bassBoost,
      surroundOn: appSettings.surroundOn,
      surround: appSettings.surround,
    );
    await AndroidBridge.setStereoVolume(appSettings.audioBalanceLeft, appSettings.audioBalanceRight);
  }

  Future<void> _hookBrightness() async {
    try {
      _systemBrightness ??= await ScreenBrightness().system;
      brightness = await ScreenBrightness().application;
      if (appSettings.rememberBrightness && appSettings.brightness >= 0) {
        brightness = appSettings.brightness;
        await ScreenBrightness().setApplicationScreenBrightness(brightness);
      }
    } catch (_) {}
    if (mounted) setState(() {});
  }

  Future<void> _unhookBrightness() async {
    try {
      await ScreenBrightness().resetApplicationScreenBrightness();
    } catch (_) {}
  }

  Size _previewBox() {
    const edge = 168.0;
    final ar = _previewAspect.clamp(0.4, 2.4).toDouble();
    return ar >= 1 ? Size(edge, edge / ar) : Size(edge * ar, edge);
  }

  Widget _previewImage() {
    final box = _previewBox();
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 10)],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image.memory(
          _previewBytes!,
          width: box.width,
          height: box.height,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          filterQuality: FilterQuality.medium,
          isAntiAlias: true,
        ),
      ),
    );
  }

  Future<void> _commitSeek(PlaybackEngine c, Duration target) async {
    _posTick.value = target.inMilliseconds;
    if (mounted) {
      setState(() {
        _scrub = null;
        _previewBytes = null;
      });
    }
    await c.seekTo(target);
  }

  Future<void> _seekBy(int seconds) async {
    final c = vc;
    if (c == null) return;
    final next = c.value.position + Duration(seconds: seconds);
    final d = c.value.duration;
    await c.seekTo(next < Duration.zero ? Duration.zero : (next > d ? d : next));
  }

  @override
  void dispose() {
    if (PlaybackSession.onMutated == _wrappedMutated) {
      PlaybackSession.onMutated = _prevSessionMutated;
    }
    _wrappedMutated = null;
    _prevSessionMutated = null;
    _endRecheck?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    hideTimer?.cancel();
    overlayTimer?.cancel();
    clockTimer?.cancel();
    persistTimer?.cancel();
    events?.cancel();
    _zoomHudTimer?.cancel();
    _leftHide?.cancel();
    _rightHide?.cancel();
    _midHide?.cancel();
    final dockLink = widget.dock;
    if (dockLink != null && dockLink.onFull == _onDockFull) {
      dockLink.next = null;
      dockLink.prev = null;
      dockLink.detach = null;
      dockLink.onFull = null;
    }
    _ytMaxAnim.dispose();
    _ytScroll.dispose();
    _posTick.dispose();
    vc?.removeListener(_tick);
    _persistProgress();
    unawaited(_unhookBrightness());
    if (PlaybackSession.replacing) {
      vc = null;
    } else if (_handedOff) {
      if (!PlaybackSession.keepAlive) {
        final dying = vc;
        vc = null;
        try {
          dying?.close();
        } catch (_) {}
        unawaited(AndroidBridge.stopBackground());
        unawaited(AndroidBridge.abandonAudioFocus());
      }
    } else {
      var keep = false;
      try {
        keep = (appSettings.inAppMiniplayer || appSettings.backgroundPlay) &&
            vc != null &&
            PlaybackSession.item != null &&
            PlaybackSession.controller != null &&
            ready &&
            (vc?.value.isInitialized ?? false);
      } catch (_) {
        keep = false;
      }
    if (keep && vc != null) {
        PlaybackSession.claim(
          c: vc!,
          item: item,
          list: list,
          at: index,
          speed: speed,
          aspect: aspect,
        );
      } else if (PlaybackSession.controller == null) {
        vc = null;
      } else {
        PlaybackSession.keepAlive = false;
        final dying = vc;
        vc = null;
        try {
          dying?.close();
        } catch (_) {}
        unawaited(AndroidBridge.stopBackground());
        unawaited(AndroidBridge.abandonAudioFocus());
        unawaited(AndroidBridge.preparePreview(''));
      }
    }
    WakelockPlus.disable();
    AndroidBridge.setKeepScreenOn(false);
    AndroidBridge.setPlaying(false);
    AndroidBridge.setPipEnabled(false);
    AndroidBridge.setOrientation('none');
    _removePipEntry();
    SystemBars.alwaysHide = false;
    SystemBars.setStrip(SystemBars.homeStrip);
    SystemBars.apply(icons: Brightness.light, contrast: true, hide: false);
    super.dispose();
  }

  void _armMiniThenPop() {
    final dockLink = widget.dock;
    if (dockLink != null && !widget.externalViewer) {
      dockLink.requestMinimize?.call();
      return;
    }
    if (_handedOff) return;
    _handedOff = true;
    if (widget.externalViewer) {
      PlaybackSession.keepAlive = false;
      final exit = widget.onExternalExit;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (exit != null) {
          await exit();
        } else {
          try {
            await PlaybackSession.stop();
          } catch (_) {}
          await AndroidBridge.finishViewer();
        }
      });
      return;
    }
    final want = appSettings.inAppMiniplayer || appSettings.backgroundPlay;
    var keep = false;
    try {
      keep = want && vc != null && ready && (vc?.value.isInitialized ?? false);
    } catch (_) {
      keep = false;
    }
    if (keep && vc != null) {
      PlaybackSession.claim(
        c: vc!,
        item: item,
        list: list,
        at: index,
        speed: speed,
        aspect: aspect,
      );
    } else {
      PlaybackSession.keepAlive = false;
    }
    if (mounted) {
      setState(() {});
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.pop(context);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = vc;
    final size = MediaQuery.sizeOf(context);
    final pad = MediaQuery.viewPaddingOf(context);
    final dockLink = widget.dock;
    final Widget body;
    if (_inPip) {
      // The video lives in the overlay entry while in PiP, redraw it when the player changes.
      WidgetsBinding.instance.addPostFrameCallback((_) => _pipEntry?.markNeedsBuild());
      body = const ColoredBox(color: Colors.black);
    } else if (dockLink != null && dockLink.closing) {
      body = const ColoredBox(color: Colors.black);
    } else if (dockLink != null && dockLink.open.value < 0.35) {
      body = _dockStage(c, size);
    } else if (appSettings.playlistStyle == PlaylistUiStyle.youtube && _ytMaxAnim.value < 0.99) {
      body = _youtubePage(c, size, pad);
    } else {
      body = _fullScaffold(c, size, pad);
    }
    return PopScope(
      canPop: dockLink != null && !_full,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_ytQueue) {
          setState(() => _ytQueue = false);
          return;
        }
        if (appSettings.playlistStyle == PlaylistUiStyle.youtube &&
            (_ytMax || _ytMaxAnim.value > 0.01)) {
          _setYtMax(false);
          return;
        }
        _armMiniThenPop();
      },
      child: body,
    );
  }

  double get _dockFade {
    final d = widget.dock;
    if (d == null) return 1.0;
    return ((d.open.value - 0.35) / 0.65).clamp(0.0, 1.0).toDouble();
  }

  Widget _dockFadeUi(Widget w) {
    final f = _dockFade;
    if (f >= 0.999) return w;
    return IgnorePointer(ignoring: true, child: Opacity(opacity: f, child: w));
  }

  Widget _dockStage(PlaybackEngine? c, Size size) {
    Widget inner;
    try {
      if (c != null && c.video != null) {
        inner = _video(c, Size(math.max(size.width, 1.0), math.max(size.height, 1.0)), mini: true);
      } else {
        inner = const VideoLoading();
      }
    } catch (_) {
      inner = const SizedBox.shrink();
    }
    return ColoredBox(color: Colors.black, child: inner);
  }

  /// The system picture-in-picture window: video and caption text only.
  Widget _pipStage(PlaybackEngine? c, Size size) {
    return Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(
          color: Colors.black,
          child: c != null && c.video != null
              ? _video(c, size, mini: true, fitAs: AspectMode.fit)
              : const VideoLoading(),
        ),
        if (appSettings.liveCaption)
          Positioned(
            left: 4,
            right: 4,
            bottom: 4,
            child: LiveCaptionOverlay(path: item.path, position: _posTick, compact: true, textOnly: true),
          ),
      ],
    );
  }

  Widget _fullScaffold(PlaybackEngine? c, Size size, EdgeInsets pad) {
    return _playerChrome(
      _stage(c, size, pad, watch: false),
    );
  }

  bool get _portraitVideo {
    final s = _sourceVideoSize();
    return s.height > s.width;
  }

  Size _sourceVideoSize() {
    try {
      final s = vc?.value.size;
      if (s != null && s.width > 1 && s.height > 1) return s;
    } catch (_) {}
    if (item.width > 1 && item.height > 1) {
      return Size(item.width.toDouble(), item.height.toDouble());
    }
    return const Size(16, 9);
  }

  double _ytMaxAnimT() => Curves.easeInOutCubic.transform(_ytMaxAnim.value);

  double _ytPaneMaxH(Size screen, double topGap, double t) {
    final usable = (screen.height - topGap).clamp(120.0, screen.height);
    final w = screen.width;
    final src = _sourceVideoSize();
    final ar = src.width / math.max(src.height, 1.0);
    final fromVideo = w / ar;
    final natural = aspect == AspectMode.original
        ? fromVideo
        : (_portraitVideo ? w * 16 / 9 : w * 9 / 16);
    final cap916 = w * 16 / 9;
    final leave = ui.lerpDouble(math.min(128.0, usable * 0.18), 0, t)!;
    final watchH = math.min(natural, math.min(cap916, usable - leave)).clamp(math.min(120.0, usable), usable);
    return ui.lerpDouble(watchH, screen.height, t)!;
  }

  bool _ytWide(Size size) => size.width > size.height;

  Widget _youtubePage(PlaybackEngine? c, Size size, EdgeInsets pad) {
    if (_ytWide(size)) return _youtubeWide(c, size, pad);
    final t = _ytMaxAnimT();
    if (t > 0.001) return _youtubeMaxing(c, size, pad, t);
    return _youtubeTall(c, size, pad);
  }

  Widget _youtubeShell({
    required double t,
    required Widget body,
  }) {
    final light = Theme.of(context).brightness == Brightness.light;
    final watchLike = t < 0.85;
    final bg = Color.lerp(Colors.black, Color.lerp(Theme.of(context).colorScheme.surface, Colors.black, t)!, _dockFade)!;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemBars.overlay(icons: (watchLike && light) ? Brightness.dark : Brightness.light, contrast: watchLike),
      child: Scaffold(
        backgroundColor: bg,
        resizeToAvoidBottomInset: false,
        body: body,
      ),
    );
  }

  Widget _youtubeTall(PlaybackEngine? c, Size size, EdgeInsets pad) {
    final scheme = Theme.of(context).colorScheme;
    final maxH = _ytPaneMaxH(size, pad.top, 0);
    const minH = 96.0;
    return _youtubeShell(
      t: 0,
      body: Column(
        children: [
          if (pad.top > 0.5) SizedBox(height: pad.top),
          // Loose, not Expanded: with shrinkWrap the scroll view only takes
          // the height its content actually needs (video header + meta +
          // up-next header + however many queue tiles there are), instead
          // of always stretching to fill the rest of the screen and leaving
          // a big dead gap below a short queue. A queue long enough to
          // exceed the available space still scrolls normally, since the
          // Flexible still caps it at that space.
          Flexible(
            child: CustomScrollView(
              controller: _ytScroll,
              shrinkWrap: true,
              cacheExtent: 480,
              physics: const AlwaysScrollableScrollPhysics(parent: ClampingScrollPhysics()),
              clipBehavior: Clip.hardEdge,
              slivers: [
                SliverPersistentHeader(
                  pinned: true,
                  delegate: _YtVideoHeader(
                    minH: math.min(minH, maxH),
                    maxH: math.max(minH, maxH),
                    builder: (h) => _stage(
                      c,
                      Size(size.width, h),
                      EdgeInsets.zero,
                      watch: true,
                      videoBox: Size(size.width, math.max(minH, maxH)),
                    ),
                  ),
                ),
                SliverToBoxAdapter(child: _dockFadeUi(_watchMeta())),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
                    child: _dockFadeUi(_watchUpNextHeader()),
                  ),
                ),
                SliverPadding(
                  padding: EdgeInsets.only(bottom: 24 + pad.bottom),
                  sliver: SliverReorderableList(
                    itemBuilder: (_, i) => Padding(
                      key: ValueKey('yt-q-${list[i].path}'),
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: _dockFadeUi(_watchQueueTile(i, scheme)),
                    ),
                    itemCount: list.length,
                    onReorder: _reorderQueue,
                    proxyDecorator: reorderProxyDecoratorOnDark,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _youtubeMaxing(PlaybackEngine? c, Size size, EdgeInsets pad, double t) {
    final topGap = ui.lerpDouble(pad.top, 0, t)!;
    final paneH = _ytPaneMaxH(size, topGap, t);
    final stagePad = EdgeInsets.lerp(EdgeInsets.zero, pad, t)!;
    final rest = size.height - topGap - paneH;
    return _youtubeShell(
      t: t,
      body: Column(
        children: [
          if (topGap > 0.5) SizedBox(height: topGap),
          SizedBox(
            width: size.width,
            height: paneH.clamp(96.0, math.max(96.0, size.height - topGap)),
            child: _stage(c, Size(size.width, paneH), stagePad, watch: t < 0.85),
          ),
          if (rest > 1)
            Expanded(
              child: IgnorePointer(
                child: Opacity(
                  opacity: (1 - t).clamp(0.0, 1.0),
                  child: const ColoredBox(color: Colors.transparent),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _youtubeWide(PlaybackEngine? c, Size size, EdgeInsets pad) {
    final t = _ytMaxAnimT();
    final watchLike = t < 0.85;
    final listW = ui.lerpDouble(
      math.min(400.0, size.width * 0.36).clamp(math.min(240.0, size.width * 0.42), size.width * 0.42),
      0,
      t,
    )!;
    final leftW = math.max(200.0, size.width - listW);
    final detailsKeep = ui.lerpDouble(148, 0, t)!;
    final stagePad = EdgeInsets.lerp(EdgeInsets.zero, pad, t)!;
    final inset = ui.lerpDouble(12, 0, t)!;
    final scheme = Theme.of(context).colorScheme;
    return _youtubeShell(
      t: t,
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: leftW,
            height: size.height,
            child: Padding(
              padding: EdgeInsets.fromLTRB(pad.left + inset, pad.top + inset * 0.5, inset, pad.bottom),
              child: LayoutBuilder(builder: (ctx, box) {
                final w = box.maxWidth;
                final src = _sourceVideoSize();
                final ar = src.width / math.max(src.height, 1.0);
                final fromVideo = w / ar;
                final watchH = math.min(
                  aspect == AspectMode.original ? fromVideo : w * 9 / 16,
                  math.min(w * 16 / 9, math.max(120.0, box.maxHeight - detailsKeep)),
                );
                final videoH = ui.lerpDouble(watchH, box.maxHeight, t)!.clamp(96.0, box.maxHeight);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ColoredBox(
                      color: Colors.black,
                      child: SizedBox(
                        width: w,
                        height: videoH,
                        child: _stage(c, Size(w, videoH), stagePad, watch: watchLike),
                      ),
                    ),
                    if (t < 0.999 && box.maxHeight - videoH > 8)
                      Expanded(
                        child: IgnorePointer(
                          ignoring: t > 0.2,
                          child: Opacity(
                            opacity: (1 - t).clamp(0.0, 1.0),
                            child: SingleChildScrollView(child: _dockFadeUi(_watchMeta())),
                          ),
                        ),
                      ),
                  ],
                );
              }),
            ),
          ),
          if (listW > 1)
            SizedBox(
              width: listW,
              height: size.height,
              child: IgnorePointer(
                ignoring: t > 0.2,
                child: Opacity(
                  opacity: (1 - t).clamp(0.0, 1.0),
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(4, pad.top + inset * 0.5, pad.right + inset, pad.bottom),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _dockFadeUi(_watchUpNextHeader()),
                        const SizedBox(height: 4),
                        Expanded(
                          child: ReorderableListView.builder(
                            cacheExtent: 480,
                            padding: const EdgeInsets.only(right: 4),
                            itemCount: list.length,
                            itemBuilder: (_, i) => KeyedSubtree(
                              key: ValueKey('yt-q-wide-${list[i].path}'),
                              child: _dockFadeUi(_watchQueueTile(i, scheme)),
                            ),
                            onReorder: _reorderQueue,
                            proxyDecorator: reorderProxyDecoratorOnDark,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _stage(PlaybackEngine? c, Size size, EdgeInsets pad, {required bool watch, Size? videoBox}) {
    final g = !watch;
    final box = videoBox ?? size;
    Widget videoChild() {
      try {
        if (c != null && c.video != null) {
          final w = box.width <= 0 ? 1.0 : box.width;
          final h = box.height <= 0 ? 1.0 : box.height;
          return _video(c, Size(w, h));
        }
      } catch (_) {}
      return const VideoLoading();
    }

    final frame = videoBox != null
        ? ClipRect(
            child: OverflowBox(
              alignment: Alignment.center,
              minWidth: box.width,
              maxWidth: box.width,
              minHeight: box.height,
              maxHeight: box.height,
              child: SizedBox(width: box.width, height: box.height, child: videoChild()),
            ),
          )
        : videoChild();
    return Stack(
          fit: StackFit.expand,
          children: [
            Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: !g ? null : _trackPointerDown,
              onPointerMove: !g ? null : _trackPointerMove,
              onPointerUp: !g ? null : _trackPointerUp,
              onPointerCancel: !g ? null : (e) => _trackPointerUp(e),
              child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) {
                _tapPos = d.localPosition;
                _tapBurst = false;
                if (locked || _busyGesture) {
                  _ateTap = true;
                  return;
                }
                if (_wouldBurst(_tapPos ?? Offset.zero, size)) {
                  _tapBurst = true;
                  _ateTap = true;
                  _onVideoTap(_tapPos ?? Offset.zero, size);
                } else {
                  _armFirstTap(_tapPos ?? Offset.zero, size);
                }
              },
              onTap: () {
                if (locked || _busyGesture) return;
                if (_tapBurst || _ateTap) {
                  _tapBurst = false;
                  _ateTap = false;
                  return;
                }
                _uiBeforeTap = showUi;
                _setUi(!showUi);
              },
              onLongPressStart: !g
                  ? null
                  : (_) async {
                if (locked || !appSettings.longPress2x || c == null) return;
                if (_busyGesture && _gesture != '') return;
                if (_gesture == 'pinch' || _pinching) return;
                _gesture = 'hold';
                _ateTap = true;
                speeding = true;
                unawaited(_applySpeed());
                if (appSettings.longPressVibration) {
                  try {
                    if (await Vibration.hasVibrator()) Vibration.vibrate(duration: 20);
                  } catch (_) {}
                }
                if (!mounted) return;
                setState(() {});
              },
              onLongPressEnd: !g
                  ? null
                  : (_) async {
                if (!speeding) return;
                speeding = false;
                _gesture = '';
                unawaited(_applySpeed());
                setState(() {});
              },
              onScaleStart: !g ? null : (d) => _onScaleStart(d, size),
              onScaleUpdate: !g ? null : (d) => _onScaleUpdate(d, size, c),
              onScaleEnd: !g ? null : (d) => unawaited(_onScaleEnd(c)),
              child: ColoredBox(
                color: Colors.black,
                child: frame,
              ),
            ),
            ),
            // Above the video, below every control, HUD and chip.
            PlayerRippleLayer(
              size: size,
              ripples: _ripples,
              leftCount: _leftCount,
              rightCount: _rightCount,
              leftOn: _leftOn,
              rightOn: _rightOn,
              midBursts: _midBursts,
              reduceMotion: appSettings.reduceMotion,
              onRippleDone: (id) {
                if (!mounted) return;
                setState(() {
                  _ripples.removeWhere((e) => e.id == id);
                  _activeRipples = (_activeRipples - 1).clamp(0, 99);
                });
              },
              onMidDone: (id) {
                if (!mounted) return;
                setState(() => _midBursts.removeWhere((e) => e.id == id));
              },
            ),
            if (speeding)
              const IgnorePointer(
                child: Center(
                  child: _HudChip(child: Text('2.0×', style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: 0.4))),
                ),
              ),
            if (overlay.isNotEmpty && !speeding)
              IgnorePointer(
                child: Center(
                  child: _HudChip(child: Text(overlay, style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600))),
                ),
              ),
            if (appSettings.liveCaption)
              AnimatedPositioned(
                key: const ValueKey('live-caption-overlay'),
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOut,
                left: 24,
                right: 24,
                bottom: (showUi && !locked ? 124 : 36) + pad.bottom,
                child: IgnorePointer(
                  child: LiveCaptionOverlay(path: item.path, position: _posTick),
                ),
              ),
            if (_scrub != null && _previewBytes != null && appSettings.showSeekPreview && !(showUi && !locked))
              Positioned(
                left: 0,
                right: 0,
                bottom: 96 + pad.bottom,
                child: IgnorePointer(
                  child: Center(
                    child: _previewImage(),
                  ),
                ),
              ),
            if (_showZoomHud || _pinching)
              Positioned(
                top: pad.top + 56,
                left: 0,
                right: 0,
                child: IgnorePointer(
                  child: Center(
                    child: _HudChip(
                      child: Text(
                        '${(_zoomScale * 100).round()}%',
                        style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ),
              ),
            if (locked)
              Positioned(
                right: 16 + pad.right,
                bottom: 24 + pad.bottom,
                child: IconButton.filledTonal(
                  onPressed: () {
                    setState(() {
                      locked = false;
                      showUi = true;
                    });
                    _applySystemUi();
                    _armHide();
                  },
                  icon: const Icon(Icons.lock_open),
                ),
              ),
            if (showUi && !locked && !watch)
              Positioned.fill(
                child: _dockFadeUi(
                  HudLayer(
                    fabs: decodeHud(appSettings.hudFabsJson),
                    pad: pad,
                    onTap: (id) => unawaited(_runAction(id)),
                  ),
                ),
              ),
            if (showUi && !locked)
              Positioned.fill(
                child: _dockFadeUi(
                  Stack(fit: StackFit.expand, children: _chrome(c, size, watch: watch, pad: pad)),
                ),
              ),
            if (_scrub != null && !(showUi && !locked)) _seekHud(c, pad),
          ],
    );
  }

  Widget _playerChrome(Widget body) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemBars.overlay(icons: Brightness.light, contrast: false),
      child: Scaffold(
        backgroundColor: Colors.black,
        resizeToAvoidBottomInset: false,
        body: body,
      ),
    );
  }

  Widget _watchMeta() {
    final scheme = Theme.of(context).colorScheme;
    final created = item.created ?? item.modified;
    final bookmarked = item.bookmarked || appSettings.bookmarks.contains(item.path);
    final pinned = appSettings.pinned.contains(item.path);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(item.title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, height: 1.25)),
          const SizedBox(height: 6),
          Text(
            '${DateFormat.yMMMd().format(created)}  ·  ${formatBytes(item.size)}',
            style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 44,
            child: ListView(
              scrollDirection: Axis.horizontal,
              primary: false,
              children: [
                _watchChip('bookmark', bookmarked ? Icons.bookmark : Icons.bookmark_outline, 'Bookmark', on: bookmarked),
                const SizedBox(width: 8),
                _watchChip('pin', pinned ? Icons.push_pin : Icons.push_pin_outlined, 'Pin', on: pinned),
                const SizedBox(width: 8),
                _watchChip('share', Icons.share_outlined, 'Share'),
                const SizedBox(width: 8),
                _watchChip('properties', Icons.info_outline, 'Properties'),
                const SizedBox(width: 8),
                _watchChip('delete', Icons.delete_outline, 'Delete'),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Text('Path: ${item.path}', style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12)),
        ],
      ),
    );
  }


  void _commitQueue(List<VideoItem> next, {String? keepPath}) {
    final keep = keepPath ?? item.path;
    _queue = List<VideoItem>.from(next);
    if (_queue.isEmpty) return;
    final i = _queue.indexWhere((v) => v.path == keep);
    index = i >= 0 ? i : index.clamp(0, _queue.length - 1);
    PlaybackSession.playlist = List<VideoItem>.from(_queue);
    PlaybackSession.index = index;
    if (mounted) setState(() {});
  }

  void _removeFromQueueAt(int i, {BuildContext? snackContext, VoidCallback? refresh}) {
    if (i < 0 || i >= list.length || list.length <= 1) return;
    final removed = list[i];
    final wasCurrent = i == index || removed.path == item.path;
    final next = List<VideoItem>.from(list)..removeAt(i);
    var keep = item.path;
    if (wasCurrent) {
      keep = next[i.clamp(0, next.length - 1)].path;
    }
    _commitQueue(next, keepPath: keep);
    if (wasCurrent) unawaited(_openCurrent());
    final host = snackContext ?? context;
    if (!mounted || !host.mounted) return;
    SlideSnackBar.show(
      host,
      message: 'Removed from playlist',
      behavior: SnackBarBehavior.floating,
      actionLabel: 'Undo',
      duration: const Duration(seconds: 5),
      onActionPressed: () {
        if (!mounted) return;
        final restored = List<VideoItem>.from(list);
        if (restored.any((v) => v.path == removed.path)) return;
        restored.insert(i.clamp(0, restored.length), removed);
        _commitQueue(restored);
        refresh?.call();
      },
    );
  }

  void _reorderQueue(int oldIndex, int newIndex) {
    if (newIndex > oldIndex) newIndex -= 1;
    if (oldIndex < 0 || oldIndex >= list.length) return;
    if (newIndex < 0 || newIndex >= list.length) return;
    final keep = item.path;
    final next = List<VideoItem>.from(list);
    final moved = next.removeAt(oldIndex);
    next.insert(newIndex, moved);
    _commitQueue(next, keepPath: keep);
  }

  Future<void> _queueItemMenu(VideoItem v) async {
    if (!mounted) return;
    await showItemsMenu(
      context,
      items: [v],
      onChanged: () {
        if (mounted) setState(() {});
        widget.onChanged();
      },
      onPlay: (list) {
        final i = this.list.indexWhere((x) => x.path == list.first.path);
        if (i >= 0) {
          index = i;
          unawaited(_openCurrent());
        }
      },
    );
  }

  Widget _watchUpNextHeader() {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        const Expanded(child: Text('Up next', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
        PopupMenuButton<PlayMode>(
          tooltip: 'Order',
          onSelected: (m) {
            setState(() => appSettings.playMode = m);
            appSettings.save();
          },
          itemBuilder: (_) => [
            for (final m in PlayMode.values) PopupMenuItem(value: m, child: Text(_playModeLabel(m))),
          ],
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
            child: Row(
              children: [
                Text(_playModeLabel(appSettings.playMode), style: TextStyle(color: scheme.primary, fontSize: 13, fontWeight: FontWeight.w600)),
                Icon(Icons.expand_more, color: scheme.primary, size: 18),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _watchChip(String id, IconData icon, String label, {bool on = false}) {
    final scheme = Theme.of(context).colorScheme;
    return ActionChip(
      avatar: Icon(icon, size: 18, color: on ? scheme.primary : scheme.onSurfaceVariant),
      label: Text(label),
      onPressed: () => unawaited(_runAction(id)),
    );
  }

  Widget _watchQueueTile(int i, ColorScheme scheme) {
    final v = list[i];
    final current = i == index;
    final gone = PlaybackSession.isDeleted(v.path) && !current;
    final tile = Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          reorderDragHandle(i, color: scheme.onSurfaceVariant),
          Expanded(
            child: InkWell(
              onTap: gone
                  ? null
                  : () {
                      if (i == index) return;
                      index = i;
                      unawaited(_openCurrent());
                    },
              onLongPress: () => unawaited(_queueItemMenu(v)),
              child: Row(
                children: [
                  SizedBox(
                    width: 96,
                    height: 54,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        VideoThumb(item: v, radius: 8),
                        if (current)
                          const ColoredBox(
                            color: Color(0x66000000),
                            child: Center(child: Icon(Icons.equalizer, color: Colors.white)),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          v.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontWeight: current ? FontWeight.w700 : FontWeight.w600, height: 1.25),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          PlaybackSession.isDeleted(v.path)
                              ? 'Deleted  ·  still playing from memory'
                              : '${formatDuration(v.duration)}  ·  ${formatBytes(v.size)}',
                          style: TextStyle(
                            color: PlaybackSession.isDeleted(v.path) ? scheme.error : scheme.onSurfaceVariant,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
    return Dismissible(
      key: ValueKey('q-${v.path}'),
      direction: list.length > 1 ? DismissDirection.endToStart : DismissDirection.none,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        color: scheme.errorContainer,
        child: Icon(Icons.delete_outline, color: scheme.onErrorContainer),
      ),
      onDismissed: (_) => _removeFromQueueAt(i),
      child: tile,
    );
  }

  Widget _seekHud(PlaybackEngine? c, EdgeInsets pad) {
    final pos = c?.value.position ?? Duration.zero;
    final dur = c?.value.duration ?? Duration.zero;
    final frac = dur.inMilliseconds == 0 ? 0.0 : ((_scrub ?? (pos.inMilliseconds / dur.inMilliseconds)).clamp(0.0, 1.0).toDouble());
    final shown = Duration(milliseconds: (frac * dur.inMilliseconds).round());
    return Positioned(
      left: 12,
      right: 12,
      bottom: 28 + pad.bottom,
      child: IgnorePointer(
        child: Material(
          color: Colors.black.withValues(alpha: 0.62),
          borderRadius: BorderRadius.circular(14),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
            child: Row(
              children: [
                Text(_stamp(shown), style: const TextStyle(color: Colors.white, fontFeatures: [ui.FontFeature.tabularFigures()], fontSize: 12)),
                Expanded(
                  child: Slider(value: frac, onChanged: null),
                ),
                Text(_stamp(dur), style: const TextStyle(color: Colors.white, fontFeatures: [ui.FontFeature.tabularFigures()], fontSize: 12)),
              ],
            ),
          ),
        ),
      ),
    );
  }
  Widget _video(PlaybackEngine c, Size screen, {bool mini = false, AspectMode? fitAs}) {
    if (_handedOff) return const ColoredBox(color: Colors.black);
    try {
      if (!c.hasPlayer || c.video == null) {
        return const VideoLoading();
      }
    } catch (_) {
      return const SizedBox.expand();
    }
    Widget player = RepaintBoundary(
      child: AppVideo(key: _ytVideoKey, engine: c),
    );
    final src = _sourceVideoSize();
    var vw = src.width;
    var vh = src.height;
    if (vw <= 1 || vh <= 1) {
      vw = 16;
      vh = 9;
    }
    player = VlcFit(visW: vw, visH: vh, screen: screen, mode: fitAs ?? (mini ? AspectMode.zoom : aspect), child: player);
    final w = screen.width <= 0 ? 1.0 : screen.width;
    final h = screen.height <= 0 ? 1.0 : screen.height;
    player = SizedBox(width: w, height: h, child: player);
    if (!mini && (_zoomScale > 1.001 || _zoomScale < 0.999 || _zoomPan != Offset.zero)) {
      player = Transform(
        alignment: Alignment.center,
        transform: Matrix4.identity()
          ..translate(_zoomPan.dx, _zoomPan.dy)
          ..scale(_zoomScale),
        child: player,
      );
    }
    return ClipRect(
      child: Center(
        child: VideoPicture(
          looks: PictureLooks.current(invert: invert, mirror: mirror, night: night),
          child: player,
        ),
      ),
    );
  }

  Widget _titleBtn(String id) {
    switch (id) {
      case 'hdr':
        return ListenableBuilder(
          listenable: Listenable.merge([if (vc != null) vc!]),
          builder: (context, _) {
            final e = vc;
            final active = e != null && e.hasPlayer;
            final label = (e?.sdrMode ?? true) ? 'SDR' : 'HDR';
            return TextButton(
              onPressed: () => showRenderSheet(context, e),
              onLongPress: () {
                if (e != null && e.hasPlayer) e.setSdrMode(!e.sdrMode);
              },
              child: Text(
                label,
                style: TextStyle(color: active ? Colors.white : Colors.white54, fontWeight: FontWeight.w700),
              ),
            );
          },
        );
      case 'eq':
        return IconButton(
          tooltip: appSettings.eqEnabled ? 'Equalizer on' : 'Equalizer off',
          onPressed: () async {
            try {
              appSettings.eqEnabled = !appSettings.eqEnabled;
              await appSettings.save();
              await _applyEq();
              if (mounted) setState(() {});
              _flash(appSettings.eqEnabled ? 'Equalizer on' : 'Equalizer off');
            } catch (e, s) {
              CrashLog.record('EQ', '$e', s);
            }
          },
          onLongPress: _openEqualizer,
          icon: Icon(Icons.equalizer, color: appSettings.eqEnabled ? Colors.white : Colors.white54),
        );
      case 'playlist':
        return IconButton(onPressed: _playlist, icon: const Icon(Icons.queue_music, color: Colors.white));
      case 'more':
        return IconButton(onPressed: _more, icon: const Icon(Icons.more_vert, color: Colors.white));
      default:
        return IconButton(
          tooltip: AppSettings.allQuickActions[id] ?? id,
          onPressed: () => unawaited(_runAction(id)),
          icon: Icon(_actionIcon(id), color: Colors.white),
        );
    }
  }

  List<String> _titleActionIds() {
    final raw = appSettings.titleActions.isEmpty ? const <String>['more'] : appSettings.titleActions;
    if (appSettings.playlistStyle != PlaylistUiStyle.youtube) return List<String>.from(raw);
    return [for (final id in raw) if (id != 'playlist') id];
  }

  List<Widget> _chrome(PlaybackEngine? c, Size size, {required bool watch, required EdgeInsets pad}) {
    final iconSize = appSettings.largeControls ? 40.0 : 32.0;
    final playSize = appSettings.largeControls ? 68.0 : 56.0;
    final wide = size.width >= 600;
    final compact = watch && size.height < 168;
    return [
      Positioned(
        top: 0,
        left: pad.left,
        right: pad.right,
        child: Listener(
          onPointerDown: (_) => _holdChrome(true),
          onPointerUp: (_) => _holdChrome(false),
          onPointerCancel: (_) => _holdChrome(false),
          child: Container(
          padding: EdgeInsets.only(top: pad.top),
          decoration: const BoxDecoration(
            gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.black87, Colors.transparent]),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  IconButton(onPressed: _armMiniThenPop, icon: const Icon(Icons.keyboard_arrow_down, color: Colors.white)),
                  if (!watch)
                    Expanded(
                      child: Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                    ),
                  if (watch && compact)
                    IconButton(
                      tooltip: 'Maximize',
                      onPressed: () => _setYtMax(true),
                      icon: const Icon(Icons.fullscreen, color: Colors.white),
                    ),
                  if (watch)
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          reverse: true,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (final id in _titleActionIds()) _titleBtn(id),
                            ],
                          ),
                        ),
                      ),
                    )
                  else
                    for (final id in _titleActionIds()) _titleBtn(id),
                ],
              ),
              if (!watch) _quickActions(),
              if (!watch && (appSettings.showClock || appSettings.showBattery))
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    [
                      if (appSettings.showClock) TimeOfDay.fromDateTime(now).format(context),
                      if (appSettings.showBattery) '$battery%',
                    ].join('  ·  '),
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                ),
            ],
          ),
        ),
        ),
      ),
      if (!compact)
      Positioned(
        left: pad.left,
        right: pad.right,
        bottom: 0,
        child: Listener(
          onPointerDown: (_) => _holdChrome(true),
          onPointerUp: (_) => _holdChrome(false),
          onPointerCancel: (_) => _holdChrome(false),
          child: ValueListenableBuilder<int>(
            valueListenable: _posTick,
            builder: (_, ms, __) {
              final pos = Duration(milliseconds: ms);
              final dur = vc?.value.duration ?? Duration.zero;
              final playing = vc?.value.isPlaying ?? false;
              final remain = dur - pos;
              return Container(
          padding: EdgeInsets.fromLTRB(8, 12, 8, 12 + pad.bottom),
          decoration: const BoxDecoration(
            gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [Colors.black87, Colors.transparent]),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Text(_stamp(_scrub != null ? Duration(milliseconds: ((_scrub! * dur.inMilliseconds).round())) : pos), style: const TextStyle(color: Colors.white, fontFeatures: [ui.FontFeature.tabularFigures()], fontSize: 13)),
                  ),
                  Expanded(
                    child: LayoutBuilder(builder: (ctx, box) {
                      final frac = dur.inMilliseconds == 0
                          ? 0.0
                          : ((_scrub ?? (pos.inMilliseconds / dur.inMilliseconds)).clamp(0.0, 1.0).toDouble());
                      Widget mark(double? sec, Color color) {
                        if (sec == null || dur.inMilliseconds <= 0) return const SizedBox.shrink();
                        final x = (sec * 1000 / dur.inMilliseconds).clamp(0.0, 1.0) * box.maxWidth;
                        return Positioned(
                          left: x - 1,
                          top: 6,
                          child: Container(width: 2, height: 22, color: color),
                        );
                      }
                      const sliderInset = 20.0;
                      final pw = _previewBox().width;
                      final thumbX = sliderInset + frac * (box.maxWidth - sliderInset * 2);
                      final previewLeft = (thumbX - pw / 2).clamp(0.0, (box.maxWidth - pw).clamp(0.0, double.infinity)).toDouble();
                      return Stack(
                        clipBehavior: Clip.none,
                        alignment: Alignment.center,
                        children: [
                          Stack(
                            alignment: Alignment.center,
                            children: [
                              SliderTheme(
                                data: SliderTheme.of(context).copyWith(
                                  overlayColor: Colors.white24,
                                  trackHeight: 2,
                                  overlayShape: const RoundSliderOverlayShape(overlayRadius: sliderInset),
                                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                                  trackShape: const RoundedRectSliderTrackShape(),
                                ),
                                child: Slider(
                                  value: frac,
                                  onChangeStart: (_) => _holdChrome(true),
                                  onChanged: (v) {
                                    setState(() => _scrub = v);
                                    _queuePreview(v);
                                  },
                                  onChangeEnd: (v) async {
                                    _holdChrome(false);
                                    if (c == null) return;
                                    await _commitSeek(c, Duration(milliseconds: (v * dur.inMilliseconds).round()));
                                  },
                                ),
                              ),
                              mark(abA, const Color(0xFFFFC107)),
                              mark(abB, const Color(0xFFFF7043)),
                            ],
                          ),
                          if (_scrub != null && _previewBytes != null && appSettings.showSeekPreview)
                            Positioned(
                              left: previewLeft,
                              bottom: 34,
                              child: IgnorePointer(child: _previewImage()),
                            ),
                        ],
                      );
                    }),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Text(
                      appSettings.showRemaining ? '-${_stamp(remain)}' : _stamp(dur),
                      style: const TextStyle(color: Colors.white, fontFeatures: [ui.FontFeature.tabularFigures()], fontSize: 13),
                    ),
                  ),
                ],
              ),
              SizedBox(
                height: playSize + 12,
                child: Row(
                  children: [
                    if (!watch)
                      IconButton(
                        onPressed: () {
                          setState(() {
                            locked = true;
                            showUi = false;
                          });
                          _applySystemUi();
                        },
                        icon: const Icon(Icons.lock_outline, color: Colors.white),
                        tooltip: 'Lock',
                      )
                    else
                      const SizedBox(width: 48),
                    Expanded(
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (wide)
                            IconButton(
                              tooltip: 'Seek back',
                              onPressed: () => unawaited(_seekBy(-appSettings.seekStepSeconds)),
                              icon: Icon(Icons.replay_10, color: Colors.white, size: iconSize),
                            ),
                          IconButton(
                            tooltip: 'Previous',
                            onPressed: () => unawaited(_prev()),
                            icon: Icon(Icons.skip_previous, color: Colors.white, size: iconSize),
                          ),
                          IconButton(
                            onPressed: _togglePlay,
                            icon: Icon(playing ? Icons.pause_circle : Icons.play_circle, color: Colors.white, size: playSize),
                          ),
                          IconButton(
                            tooltip: 'Next',
                            onPressed: () => unawaited(_next()),
                            icon: Icon(Icons.skip_next, color: Colors.white, size: iconSize),
                          ),
                          if (wide)
                            IconButton(
                              tooltip: 'Seek forward',
                              onPressed: () => unawaited(_seekBy(appSettings.seekStepSeconds)),
                              icon: Icon(Icons.forward_10, color: Colors.white, size: iconSize),
                            ),
                        ],
                      ),
                    ),
                    if (!watch)
                      IconButton(
                        onPressed: _aspectSheet,
                        icon: const Icon(Icons.aspect_ratio, color: Colors.white),
                        tooltip: 'Screen mode',
                      ),
                    if (!watch && appSettings.playlistStyle == PlaylistUiStyle.youtube)
                      IconButton(
                        tooltip: 'Minimize',
                        onPressed: () => _setYtMax(false),
                        icon: const Icon(Icons.fullscreen_exit, color: Colors.white),
                      )
                    else if (watch)
                      IconButton(
                        tooltip: 'Maximize',
                        onPressed: () => _setYtMax(true),
                        icon: const Icon(Icons.fullscreen, color: Colors.white),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
            },
          ),
        ),
      ),
    ];
  }

  Widget _quickActions() {
    Widget chip(String id) {
      final on = switch (id) {
        'background' => appSettings.backgroundPlay,
        'bookmark' => item.bookmarked || appSettings.bookmarks.contains(item.path),
        'pin' => appSettings.pinned.contains(item.path),
        'night' => night,
        'ab' => abA != null,
        _ => false,
      };
      final icon = _actionIcon(id);
      final label = AppSettings.allQuickActions[id] ?? id;
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: TextButton.icon(
          onPressed: () => _runAction(id),
          icon: Icon(icon, color: on ? Colors.white : Colors.white70, size: 20),
          label: Text(label, style: TextStyle(color: on ? Colors.white : Colors.white70, fontSize: 12)),
        ),
      );
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(children: [for (final a in appSettings.quickActions) chip(a)]),
    );
  }

  Future<void> _runAction(String id) async {
    switch (id) {
      case 'lock':
        setState(() {
          locked = true;
          showUi = false;
        });
        _applySystemUi();
      case 'aspect':
        await _aspectSheet();
      case 'speed':
        await _speedSheet();
      case 'rotate':
        await _rotationSheet();
      case 'background':
        await _toggleBackground(!appSettings.backgroundPlay);
      case 'popup':
        await _togglePopup(!appSettings.autoMiniplayer);
      case 'cast':
        await _simple('Cast', 'Use Android wireless display / Cast from the system quick settings.');
      case 'delete':
        final ok = await confirm(context, 'Delete this video?', item.title);
        if (ok && mounted) {
          final done = await deleteWithProgress(context, videos: [item]);
          if (!done && mounted) {
            showAllFilesFailed(context, 'Delete');
          } else if (mounted) {
            PlaybackSession.markDeleted([item.path]);
            _syncPlaylistFromSession(keepPath: item.path);
            SlideSnackBar.show(
              context,
              message: 'Deleted',
              behavior: SnackBarBehavior.floating,
            );
          }
          widget.onChanged();
        }
      case 'bookmark':
        _toggleBookmark();
      case 'pin':
        _togglePin();
      case 'playopt':
        await _playOptions();
      case 'ab':
        _cycleAb();
      case 'eq':
        await _openEqualizer();
      case 'volume':
        await _volumeSheet();
      case 'caption':
        setState(() => appSettings.liveCaption = !appSettings.liveCaption);
        await appSettings.save();
        if (appSettings.liveCaption) {
          final st = await AndroidBridge.liveCaptionStatus();
          if (st['ready'] != true) {
            unawaited(AndroidBridge.toast('Live Caption is on. Download an AI model in Live Caption settings.'));
          }
        }
      case 'captionSettings':
        await AndroidBridge.openRoute('/live-caption');
      case 'night':
        setState(() {
          night = !night;
          appSettings.nightMode = night;
        });
        await appSettings.save();
      case 'mirror':
        setState(() {
          mirror = !mirror;
          appSettings.mirror = mirror;
        });
        await appSettings.save();
      case 'invert':
        setState(() {
          invert = !invert;
          appSettings.invertColors = invert;
        });
        await appSettings.save();
      case 'color':
        await _colorSheet();
      case 'brightness':
        await _brightnessSheet();
      case 'timer':
        await _timerSheet();
      case 'repeat':
        await _playlist();
      case 'decoder':
        appSettings.decoder = switch (appSettings.decoder) {
          DecoderMode.auto => DecoderMode.hw,
          DecoderMode.hw => DecoderMode.sw,
          DecoderMode.sw => DecoderMode.auto,
        };
        await appSettings.save();
        _flash('${appSettings.decoder.name.toUpperCase()} decoder');
        unawaited(_openCurrent());
      case 'screenshot':
        _screenshot();
      case 'zoom':
        await _zoomSheet();
      case 'skipBack':
        unawaited(_seekBy(-appSettings.seekStepSeconds));
      case 'skipForward':
        unawaited(_seekBy(appSettings.seekStepSeconds));
      case 'quickbar':
        if (mounted) {
          await _openOverPlayer(QuickActionsEditor(onChanged: () { if (mounted) setState(() {}); }));
        }
      case 'share':
        await AndroidBridge.sharePaths([item.path]);
      case 'properties':
        await showProperties(context, item);
      case 'navbar':
        appSettings.alwaysHideNavBar = !appSettings.alwaysHideNavBar;
        SystemBars.alwaysHide = appSettings.alwaysHideNavBar;
        await appSettings.save();
        if (SystemBars.popupCount <= 0 && mounted) {
          _applySystemUi();
        }
        _flash(appSettings.alwaysHideNavBar ? 'Navigation bar hidden' : 'Navigation bar follows controls');
      default:
        break;
    }
  }

  void _togglePin() {
    if (appSettings.pinned.contains(item.path)) {
      appSettings.pinned.remove(item.path);
    } else {
      appSettings.pinned.add(item.path);
    }
    appSettings.save();
    widget.onChanged();
    setState(() {});
  }

  void _toggleBookmark() {
    if (appSettings.bookmarks.contains(item.path)) {
      appSettings.bookmarks.remove(item.path);
      item.bookmarked = false;
    } else {
      appSettings.bookmarks.add(item.path);
      item.bookmarked = true;
    }
    appSettings.save();
    widget.onChanged();
    setState(() {});
  }

  void _cycleAb() {
    final pos = (vc?.value.position.inMilliseconds ?? 0) / 1000.0;
    if (abA == null) {
      abA = pos;
      _flash('A marker');
    } else if (abB == null) {
      abB = pos;
      _flash('AB loop');
    } else {
      abA = null;
      abB = null;
      _flash('AB cleared');
    }
    setState(() {});
  }

  Future<void> _toggleBackground(bool on) async {
    appSettings.backgroundPlay = on;
    await appSettings.save();
    try {
      await Permission.notification.request();
    } catch (_) {}
    await PlaybackSession.syncNotification(engine: vc, title: item.title, artist: item.folderName);
    if (!mounted) return;
    setState(() {});
    _flash(on ? 'Background play on' : 'Background play off');
  }

  Future<void> _togglePopup(bool on) async {
    appSettings.autoMiniplayer = on;
    await appSettings.save();
    final playing = vc?.value.isPlaying ?? false;
    if (on && playing) {
      await AndroidBridge.setPlaying(true);
      await AndroidBridge.enterPip();
    } else {
      await AndroidBridge.setPipEnabled(on && playing);
    }
    if (!mounted) return;
    _flash(on ? (playing ? 'PIP on' : 'PIP starts when a video is playing') : 'PIP off');
    setState(() {});
  }

  void _togglePlay() {
    final c = vc;
    if (c == null) return;
    if (c.value.isPlaying) {
      c.pause();
    } else {
      unawaited(AndroidBridge.requestAudioFocus());
      c.play();
    }
    PlaybackSession.notePlayback(c, title: item.title, artist: item.folderName, force: true);
    setState(() {});
    _armHide();
  }

  String _stamp(Duration d) {
    final n = d.isNegative ? Duration.zero : d;
    final h = n.inHours;
    final m = n.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = n.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  Future<void> _more() async {
    await showPlayerMoreSheet(
      context: context,
      item: item,
      speed: speed,
      zoomScale: _zoomScale,
      onAction: _runAction,
      onOrganize: () async {
        if (!mounted) return;
        await _openOverPlayer(QuickActionsEditor(onChanged: () {
            if (mounted) setState(() {});
          }));
      },
    );
    if (mounted) _applySystemUi();
  }
}

class _HudChip extends StatelessWidget {
  const _HudChip({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.72), borderRadius: BorderRadius.circular(12)),
      child: child,
    );
  }
}

class _YtVideoHeader extends SliverPersistentHeaderDelegate {
  _YtVideoHeader({
    required this.minH,
    required this.maxH,
    required this.builder,
  });

  final double minH;
  final double maxH;
  final Widget Function(double height) builder;

  @override
  double get minExtent => minH;

  @override
  double get maxExtent => math.max(minH, maxH);

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    final h = (maxExtent - shrinkOffset).clamp(minExtent, maxExtent).toDouble();
    return ColoredBox(
      color: Colors.black,
      child: builder(h),
    );
  }

  @override
  bool shouldRebuild(covariant _YtVideoHeader old) => true;
}
