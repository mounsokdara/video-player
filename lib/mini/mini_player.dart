import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart';
import 'package:video_player_app/accessibility/live_caption/live_caption_overlay.dart';
import 'package:video_player_app/core/developer_log.dart';
import 'package:video_player_app/core/models.dart';
import 'package:video_player_app/core/skeleton.dart';
import 'package:video_player_app/playback/engine.dart';

import 'package:video_player_app/native/android_bridge.dart';
import 'package:video_player_app/mini/mini_chrome.dart';
import 'package:video_player_app/mini/mini_geom.dart';
import 'package:video_player_app/mini/mini_motion.dart';
import 'package:video_player_app/player/player.dart';
import 'package:video_player_app/player/player_dock.dart';
import 'package:video_player_app/playback/session.dart';
import 'package:video_player_app/settings/settings.dart';

class MiniPlayerOverlay extends StatefulWidget {
  const MiniPlayerOverlay({
    super.key,
    required this.pad,
    required this.bottomInset,
    this.leftInset = 0,
    this.rightInset = 0,
    this.navClipBottom = 0,
    this.navClipLeft = 0,
    this.navClipRight = 0,
    required this.request,
    required this.onChanged,
    required this.onGone,
  });

  final EdgeInsets pad;

  final double bottomInset;
  final double leftInset;
  final double rightInset;

  final double navClipBottom;
  final double navClipLeft;

  /// Width of the system navigation bar when it sits on the right (landscape).
  /// The parked arrow tab and anything else must stay out of it.
  final double navClipRight;

  final PlayerDockRequest request;

  final VoidCallback onChanged;

  final VoidCallback onGone;

  @override
  State<MiniPlayerOverlay> createState() => _MiniPlayerOverlayState();
}

class _MiniPlayerOverlayState extends State<MiniPlayerOverlay>
    with TickerProviderStateMixin {
  Object? _capFor;
  EnginePositionListenable? _capPos;

  final GlobalKey _cardKey = GlobalKey();

  late final Ticker _ticker;
  final MiniSpring _sx = MiniSpring(0);
  final MiniSpring _sy = MiniSpring(0);
  final MiniSpring _sw = MiniSpring(MiniGeom.defW);
  final MiniSpring _sl =
      MiniSpring(1.0, restDistance: 0.0006, restVelocity: 0.02);
  final MiniSpring _se =
      MiniSpring(0, restDistance: 0.0008, restVelocity: 0.02);
  final PlayerDockLink _link = PlayerDockLink();
  final GlobalKey _pageKey = GlobalKey();
  late final Widget _page;
  bool _wantFull = true;
  bool _closingOut = false;
  bool _goneFired = false;
  bool _firstOpen = true;
  final MiniSpring _ss =
      MiniSpring(1.0, restDistance: 0.0006, restVelocity: 0.01);
  VoidCallback? _hookExpand;
  VoidCallback? _hookClose;
  bool _flying = false;
  bool _tickPrimed = false;
  Duration _lastTick = Duration.zero;
  bool Function()? _exitWhen;
  VoidCallback? _onFlightDone;
  VelocityTracker _vel = VelocityTracker.withKind(PointerDeviceKind.touch);
  VelocityTracker _wVel = VelocityTracker.withKind(PointerDeviceKind.touch);
  Duration _lastMoveStamp = Duration.zero;

  double _w = MiniGeom.defW;
  Offset? _pos;
  // Shared with the engine, which skips play while the card is hidden on the side.
  bool get _parked => MiniMemory.parked;
  set _parked(bool v) => MiniMemory.parked = v;
  DateTime _arrowLastMove = DateTime.now();
  int _parkSide = 0;
  bool _dismissed = false;
  bool _wasPlayingBeforePark = false;
  bool _moved = false;
  bool _gestureActive = false;
  bool _multi = false;

  final Map<int, Offset> _fingers = <int, Offset>{};
  final ValueNotifier<bool> _capture = ValueNotifier<bool>(false);
  bool _controlTouched = false;

  // The finger landed while the card was opening or closing.
  bool _midGrab = false;
  Rect _lastRect = Rect.zero;

  bool _overlayOn = false;
  Timer? _overlayTimer;
  bool _downOnControl = false;
  bool _dragArmed = true;
  Offset _gStartFocal = Offset.zero;
  double _baseSpan = 0;
  double _slop = kTouchSlop;

  bool _arrowDragging = false;
  int _dragSide = 0;

  Size? _lastScreen;
  Offset _lastFocal = Offset.zero;
  int _dockMode = 0;
  final MiniSpring _sd = MiniSpring(0, restDistance: 0.004, restVelocity: 0.05);
  double _dockStartT = 0;
  double _dockAcc = 0;
  double _dockLastY = 0;

  bool get _isDocked => appSettings.miniStyle.isDockFamily;
  bool get _isPill => appSettings.miniStyle == MiniPlayerStyle.pillDock;
  MiniPlayerStyle get _style => appSettings.miniStyle;
  double get _footer => MiniGeom.footerFor(_style, _se.value);
  // Footer height of the card when it rests as a mini card.
  double get _footerRest => _style.hasFooter ? MiniGeom.barH : 0.0;

  double _startW = MiniGeom.defW;
  Offset _startPos = Offset.zero;
  Offset _parentOrigin = Offset.zero;
  Offset _anchorInWidget = Offset.zero;

  PlaybackEngine? _ctrl;

  @override
  void initState() {
    super.initState();
    _parked = false;
    _ticker = createTicker(_onFrame);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onGlobalPointer);
    _bind();
    _link
      ..full = true
      ..requestMinimize = _minimize
      ..requestClose = () => _beginClose(stop: true);
    _hookExpand = _expand;
    _hookClose = () {
      if (_closingOut) {
        if (!_link.closing) {
          _link.closing = true;
          _link.detach?.call();
          unawaited(PlaybackSession.stop());
        }
      } else {
        _beginClose(stop: true);
      }
    };
    PlaybackSession.dockFull = true;
    PlaybackSession.dockExpand = _hookExpand;
    PlaybackSession.dockCloser = _hookClose;
    _page = KeyedSubtree(
      key: _pageKey,
      child: PlayerPage(
        playlist: widget.request.playlist,
        index: widget.request.index,
        onChanged: () => widget.onChanged(),
        dock: _link,
      ),
    );
    _se.snap(1.0);
    _sl.snap(1.0);
    _link.open.value = 1.0;
    _firstOpen = false;
    _ss
      ..target = 0.0
      ..configure(stiffness: MiniGeom.openK, zeta: 1.0);
    if (appSettings.reduceMotion) _ss.snap(0.0);
    _startTicker();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _bind();
  }

  void _syncArea(Size area) {
    if (_lastScreen == null) {
      _lastScreen = area;
      _w = MiniPhysics.defaultW(area, footer: _footerRest);
      MiniMemory.w = _w;
    } else if (_lastScreen != area) {
      final old = _lastScreen!;
      _lastScreen = area;
      _repositionForScreenChange(old, area);
    }
  }

  @override
  void dispose() {
    _parked = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      PlaybackSession.dockProgress.value = 0;
    });
    if (identical(PlaybackSession.dockExpand, _hookExpand)) {
      PlaybackSession.dockExpand = null;
    }
    if (identical(PlaybackSession.dockCloser, _hookClose)) {
      PlaybackSession.dockCloser = null;
      PlaybackSession.dockFull = false;
    }
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onGlobalPointer);
    _capture.dispose();
    _overlayTimer?.cancel();
    _ticker.dispose();
    try {
      _ctrl?.removeListener(_onTick);
    } catch (_) {}
    super.dispose();
  }

  void _bind() {
    final next = PlaybackSession.controller;
    if (identical(next, _ctrl)) return;
    try {
      _ctrl?.removeListener(_onTick);
    } catch (_) {}
    _ctrl = next;
    _ctrl?.addListener(_onTick);
  }

  void _onTick() {
    if (!mounted) return;
    if (_gestureActive || _arrowDragging || _flying) return;
    if (_wantFull && !_closingOut && _se.value > 0.999) return;
    final hi = MiniPhysics.maxWFor(_screen, footer: _footerRest);
    if (_w > hi + 2) {
      setState(() {
        _w = hi;
        MiniMemory.w = _w;
      });
      return;
    }
    setState(() {});
  }

  Size get _screen => _lastScreen ?? MediaQuery.sizeOf(context);

  Rect get _safe => MiniPhysics.safeZone(
        _screen,
        topInset: widget.pad.top,
        bottomInset: widget.bottomInset,
        leftInset: widget.leftInset,
        rightInset: widget.rightInset,
      );

  double get _h => MiniPhysics.boxFor(_w, footer: _footer).height;

  Offset get _rawPos =>
      _pos ?? MiniPhysics.defaultPos(_screen, _w, _h, _safe);

  bool get _pinching => _multi && _gestureActive;

  double _overhang(Offset pos) {
    if (_parked || _pinching || _flying) return 0;
    final screenW = _screen.width;
    if (pos.dx < 0) return -pos.dx;
    if (pos.dx + _w > screenW) return pos.dx + _w - screenW;
    return 0;
  }

  int _sideFor(Offset pos) {
    if (_parked && _parkSide != 0) return _parkSide;
    if (_parked) {
      final screenW = _screen.width;
      if (pos.dx + _w / 2 < screenW / 2) return -1;
      return 1;
    }
    if (_pinching || _flying) return 0;
    final screenW = _screen.width;
    if (pos.dx < 0) return -1;
    if (pos.dx + _w > screenW) return 1;
    return 0;
  }

  double _arrowWidthFor(Offset pos) {
    if (_parked) return MiniGeom.arrowMaxW;
    if (_overhang(pos) <= 0) return 0;
    final o = _overhang(pos);
    final full = MiniGeom.parkT * _w;
    return (MiniGeom.arrowMaxW * (o / full))
        .clamp(0.0, MiniGeom.arrowMaxW)
        .toDouble();
  }

  void _repositionForScreenChange(Size oldSize, Size newSize) {
    if (_dismissed) return;

    _cancelFlight();

    final safe = MiniPhysics.safeZone(
      newSize,
      topInset: widget.pad.top,
      bottomInset: widget.bottomInset,
      leftInset: widget.leftInset,
      rightInset: widget.rightInset,
    );
    final scaleX = oldSize.width > 0 ? newSize.width / oldSize.width : 1.0;
    final scaleY = oldSize.height > 0 ? newSize.height / oldSize.height : 1.0;
    final newW = MiniPhysics.clampW(_w * scaleX, newSize, footer: _footerRest);
    final newH = MiniPhysics.boxFor(newW, footer: _footer).height;

    if (_pos == null) {
      _w = newW;
      _pos = MiniPhysics.defaultPos(newSize, newW, newH, safe);
      return;
    }

    final current = _pos!;
    final scaled = Offset(current.dx * scaleX, current.dy * scaleY);

    if (_parked) {
      final side = _parkSide != 0
          ? _parkSide
          : (scaled.dx + newW / 2 < newSize.width / 2 ? -1 : 1);
      final clipL = widget.navClipLeft;
      final targetX = side < 0 ? -newW + clipL : newSize.width - widget.navClipRight;
      final maxY = math.max(safe.top, safe.bottom - newH);
      var targetY = scaled.dy.clamp(safe.top, maxY).toDouble();
      final ah = MiniGeom.arrowH;
      final lo = safe.top + ah / 2 - newH / 2;
      final hi = safe.bottom - ah / 2 - newH / 2;
      if (hi >= lo) targetY = targetY.clamp(lo, hi).toDouble();
      _w = newW;
      _parked = true;
      _parkSide = side;
      _pos = Offset(targetX, targetY);
      return;
    }

    final maxX = math.max(safe.left, safe.right - newW);
    final maxY = math.max(safe.top, safe.bottom - newH);
    final x = scaled.dx.clamp(safe.left, maxX).toDouble();
    final y = scaled.dy.clamp(safe.top, maxY).toDouble();

    _w = newW;
    _pos = Offset(x, y);
  }

  void _pauseForPark() {
    final c = PlaybackSession.controller;
    if (c == null) return;
    try {
      // wantPlay also covers a video that is still loading.
      if (c.value.isPlaying || c.wantPlay) {
        _wasPlayingBeforePark = true;
        unawaited(c.pause());
      }
    } catch (_) {}
  }

  void _resumeIfNeeded() {
    if (!_wasPlayingBeforePark) return;
    _wasPlayingBeforePark = false;
    final c = PlaybackSession.controller;
    if (c == null) return;
    unawaited(() async {
      try {
        await AndroidBridge.requestAudioFocus();
        await c.play();
      } catch (_) {}
      if (mounted) setState(() {});
    }());
  }

  Future<void> _togglePlay() async {
    if (_dismissed) return;
    final c = PlaybackSession.controller;
    if (c == null) return;
    try {
      if (c.value.isPlaying) {
        _wasPlayingBeforePark = false;
        await c.pause();
      } else {
        await AndroidBridge.requestAudioFocus();
        await c.play();
      }
      if (appSettings.backgroundPlay) {
        await PlaybackSession.syncNotification();
      } else {
        await AndroidBridge.stopBackground();
      }
    } catch (_) {}
    if (mounted) setState(() {});
  }

  Future<void> _seekBy(Duration d) async {
    final c = PlaybackSession.controller;
    if (c == null) return;
    try {
      final next = c.value.position + d;
      final end = c.value.duration;
      final clamped = next < Duration.zero
          ? Duration.zero
          : (end > Duration.zero && next > end ? end : next);
      await c.seekTo(clamped);
    } catch (_) {}
    if (mounted) setState(() {});
  }

  void _markControlDown() => _controlTouched = true;

  void _toggleOverlay() {
    setState(() => _overlayOn = !_overlayOn);
    _armOverlayTimer();
  }

  void _armOverlayTimer() {
    _overlayTimer?.cancel();
    if (!_overlayOn) return;
    _overlayTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted || !_overlayOn) return;
      var playing = false;
      try {
        playing = PlaybackSession.controller?.value.isPlaying ?? false;
      } catch (_) {}
      if (playing) {
        setState(() => _overlayOn = false);
      } else {
        _armOverlayTimer();
      }
    });
  }

  Offset get _focal {
    var sum = Offset.zero;
    for (final p in _fingers.values) {
      sum += p;
    }
    return sum / _fingers.length.toDouble();
  }

  double get _span {
    if (_fingers.length < 2) return 0;
    final f = _focal;
    var total = 0.0;
    for (final p in _fingers.values) {
      total += (p - f).distance;
    }
    return total / _fingers.length;
  }

  void _rebase() {
    final box = _cardKey.currentContext?.findRenderObject() as RenderBox?;
    final cardGlobal = box?.localToGlobal(Offset.zero) ?? Offset.zero;
    _startW = _w;
    _startPos = _rawPos;
    _parentOrigin = cardGlobal - _startPos;
    _anchorInWidget = _focal - _parentOrigin - _startPos;
    _baseSpan = math.max(_span, _slop);
  }

  void _onFingerDown(PointerDownEvent e, {required bool onCard}) {
    final control = _controlTouched;
    _controlTouched = false;
    if (_dismissed) return;
    if (_isPill && _fingers.isEmpty && _closingOut) return;
    _fingers[e.pointer] = e.position;
    if (_fingers.length == 1) {
      _cancelFlight();
      _vel = VelocityTracker.withKind(PointerDeviceKind.touch);
      _vel.addPosition(e.timeStamp, e.position);
      _lastMoveStamp = e.timeStamp;
      _gestureActive = true;
      _moved = false;
      _gStartFocal = e.position;
      _lastFocal = e.position;
      _dockMode = 0;
      _dockStartT = _se.value;
      _dockAcc = 0;
      _dockLastY = e.position.dy;
      if (_isDocked) _se.snap(_se.value);
      _sd.snap(_sd.value);
      _multi = false;
      _midGrab = !_isDocked && (_wantFull || _se.value > 0.01);
      _downOnControl = onCard && control;
      _dragArmed = !_downOnControl;
      _capture.value = true;
      final wasParked = _parked;
      if (wasParked || _parkSide != 0) {
        setState(() {
          _parked = false;
          _parkSide = 0;
        });
        if (wasParked) _resumeIfNeeded();
      }
    } else {
      _moved = true;
      _multi = true;
      _dragArmed = true;
      _wVel = VelocityTracker.withKind(PointerDeviceKind.touch);
      _wVel.addPosition(e.timeStamp, Offset(_w, 0));
      DeveloperLog.append('mini: finger ${_fingers.length} down${onCard ? '' : ' outside the card'}');
    }
    _rebase();
  }

  void _onFingerMove(PointerMoveEvent e) {
    if (!_gestureActive || _dismissed || !_fingers.containsKey(e.pointer)) return;
    _fingers[e.pointer] = e.position;
    final focal = _focal;
    _lastMoveStamp = e.timeStamp;
    if (!_multi) _vel.addPosition(e.timeStamp, focal);
    _lastFocal = focal;
    if (_isDocked) {
      if ((focal - _gStartFocal).distance > _slop) _moved = true;
      if (_multi) return;
      if (_isPill) return;
      final m = _dm();
      final dy = focal.dy - _dockLastY;
      _dockLastY = focal.dy;
      if (_dockMode == 0) {
        _dockAcc += dy;
        if (_dockAcc.abs() < _slop) return;
        _dockMode = (_dockStartT > 0.01 || _dockAcc < 0) ? 1 : 2;
      }
      if (_dockMode == 1) {
        _sd.snap(0.0);
        _se.snap((_se.value - dy / m.total).clamp(0.0, 1.0).toDouble());
        _syncProgress();
      } else {
        _se.snap(0.0);
        _sd.snap((_sd.value + dy / MiniGeom.dockH).clamp(0.0, 1.0).toDouble());
      }
      setState(() {});
      return;
    }
    if (!_dragArmed) {
      if ((focal - _gStartFocal).distance <= _slop) return;
      _dragArmed = true;
      _rebase();
    }
    if ((focal - _gStartFocal).distance > _slop) {
      _moved = true;
    }
    if (_midGrab) {
      if (!_moved) return;
      _grabMidTransition(focal);
    }

    var targetW = _startW;
    if (_fingers.length >= 2) {
      _moved = true;
      targetW = math.max(_startW * (_span / _baseSpan), 48.0);
    }
    if (_multi) _wVel.addPosition(e.timeStamp, Offset(targetW, 0));
    final scale = _startW == 0 ? 1.0 : targetW / _startW;
    final newPos = focal - _parentOrigin - _anchorInWidget * scale;
    setState(() {
      _w = targetW;
      _pos = newPos;
    });
  }

  // Turns a card caught mid-animation into the mini card, held at the same spot of it.
  void _grabMidTransition(Offset focal) {
    _midGrab = false;
    final box = _cardKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || _lastRect.isEmpty || !appSettings.inAppMiniplayer) return;
    final cardGlobal = box.localToGlobal(Offset.zero);
    final fx = ((focal.dx - cardGlobal.dx) / _lastRect.width).clamp(0.0, 1.0);
    final fy = ((focal.dy - cardGlobal.dy) / _lastRect.height).clamp(0.0, 1.0);
    _parentOrigin = cardGlobal - _lastRect.topLeft;
    _minimize();
    _startW = _w;
    _anchorInWidget = Offset(fx * _w, fy * MiniPhysics.boxFor(_w, footer: _footerRest).height);
  }

  void _onFingerUp(PointerEvent e) {
    if (_fingers.remove(e.pointer) == null) return;
    if (e is PointerCancelEvent) _moved = true;
    if (_fingers.isNotEmpty) {
      _rebase();
      return;
    }
    _capture.value = false;
    var release = Offset.zero;
    var widthRelease = 0.0;
    if (e is PointerUpEvent) {
      final idleMs = (e.timeStamp - _lastMoveStamp).inMilliseconds;
      if (idleMs <= MiniGeom.flingIdleMs) {
        if (_multi) {
          widthRelease = _wVel
              .getVelocity()
              .pixelsPerSecond
              .dx
              .clamp(-MiniGeom.widthMaxV, MiniGeom.widthMaxV)
              .toDouble();
        } else {
          release = _vel.getVelocity().pixelsPerSecond;
        }
      }
    }
    _finalizeGesture(release, widthRelease);
  }

  void _onGlobalPointer(PointerEvent e) {
    if (!_fingers.containsKey(e.pointer)) return;
    if (e is PointerMoveEvent) {
      _onFingerMove(e);
    } else if (e is PointerUpEvent || e is PointerCancelEvent) {
      _onFingerUp(e);
    }
  }

  void _finalizeGesture([Offset release = Offset.zero, double widthRelease = 0]) {
    if (!_gestureActive) return;
    _gestureActive = false;
    if (!_moved) {
      if (_downOnControl) return;
      if (_isDocked) {
        _dockSettle(true);
        return;
      }
      if (_style == MiniPlayerStyle.tapOverlay && !_parked && !_wantFull && _se.value <= 0.01) {
        _toggleOverlay();
        return;
      }
      if (_parked) {
        _unpark();
      } else {
        _expand();
      }
      return;
    }
    if (_isDocked) {
      _dockedRelease(release);
      return;
    }
    _settle(release, widthRelease);
  }

  void _dockedRelease(Offset rel) {
    if (_isPill) {
      final d = _lastFocal - _gStartFocal;
      if (d.dy.abs() > d.dx.abs()) {
        if (d.dy < 0) {
          _dockSettle(true);
        } else {
          _beginClose(stop: true);
        }
      }
      return;
    }
    final v = rel.dy;
    final m = _dm();
    final mode = _dockMode;
    _dockMode = 0;
    if (mode == 2) {
      final away = v > 300 || (v.abs() <= 300 && _sd.value > 0.4);
      if (away) {
        _beginClose(stop: true);
      } else {
        _sd
          ..target = 0.0
          ..configure(stiffness: MiniGeom.posK, zeta: 0.8);
        _startTicker();
      }
      return;
    }
    final moved = (_se.value - _dockStartT) * m.total;
    final bool open;
    if (mode == 0) {
      open = _dockStartT > 0.5;
    } else if (v.abs() > 300) {
      open = v < 0;
    } else if (moved.abs() >= m.xSpan * 0.9) {
      open = moved > 0;
    } else {
      open = _dockStartT > 0.5;
    }
    _dockSettle(open);
  }

  DockMetrics _dm() => DockMetrics(
        _screen,
        leftInset: widget.leftInset,
        rightInset: widget.rightInset,
        navBottom: widget.bottomInset,
        pill: _isPill,
      );

  void _syncProgress() {
    final e = _se.value.clamp(0.0, 1.0).toDouble();
    final open = _isDocked ? _dm().yT(e) : e;
    _link.open.value = open;
    PlaybackSession.dockProgress.value = (open * (1 - _ss.value.clamp(0.0, 1.0))).toDouble();
  }

  void _dockSettle(bool open) {
    if (_closingOut) return;
    _sd
      ..target = 0.0
      ..configure(stiffness: MiniGeom.posK, zeta: 0.8);
    if (open) {
      if (!_wantFull) {
        _wantFull = true;
        PlaybackSession.dockFull = true;
        _link.full = true;
        _link.onFull?.call(true);
      }
      _se
        ..target = 1.0
        ..configure(stiffness: MiniGeom.openK, zeta: MiniGeom.openZ);
    } else {
      if (_wantFull) {
        _wantFull = false;
        _releaseFull();
        _link.full = false;
        _link.onFull?.call(false);
      }
      _se
        ..target = 0.0
        ..configure(stiffness: MiniGeom.closeK, zeta: MiniGeom.closeZ);
    }
    _startTicker();
    setState(() {});
  }

  void _onArrowPanStart(DragStartDetails _) {
    if (_dismissed) return;
    _arrowLastMove = DateTime.now();
    _cancelFlight();
    _multi = false;
    final wasParked = _parked;
    final oldSide = _parkSide;
    final effectiveSide = oldSide != 0 ? oldSide : _sideFor(_rawPos);
    setState(() {
      _parked = false;
      _parkSide = 0;
      _dismissed = false;
      _arrowDragging = true;
      _dragSide = effectiveSide == 0 ? 1 : effectiveSide;
    });
    if (wasParked && oldSide != 0) _resumeIfNeeded();
  }

  void _onArrowPanUpdate(DragUpdateDetails d) {
    if (!_arrowDragging) return;
    _arrowLastMove = DateTime.now();
    // Free drag, like the card: no clamping while the finger is down. The
    // spring in `_settle` brings it back inside the safe zone on release.
    setState(() => _pos = _rawPos + d.delta);
  }

  void _finishArrowDrag(Offset velocity) {
    _arrowDragging = false;
    _dragSide = 0;
    _settle(velocity);
  }

  void _onArrowPanEnd(DragEndDetails d) {
    if (!_arrowDragging) return;
    final idleMs = DateTime.now().difference(_arrowLastMove).inMilliseconds;
    // Same release rule as the card: a fling only counts if the finger was
    // still moving when it lifted.
    _finishArrowDrag(idleMs <= MiniGeom.flingIdleMs ? d.velocity.pixelsPerSecond : Offset.zero);
  }

  void _onArrowPanCancel() {
    if (!_arrowDragging) return;
    _finishArrowDrag(Offset.zero);
  }

  void _startTicker() {
    if (!_ticker.isActive) {
      _tickPrimed = false;
      _ticker.start();
    }
  }

  void _cancelFlight() {
    _flying = false;
    _exitWhen = null;
    _onFlightDone = null;
  }

  void _liftTo(double target, double stiffness, double zeta) {
    _sl.target = target;
    _sl.configure(stiffness: stiffness, zeta: zeta);
    _startTicker();
  }

  void _fly({
    required Offset to,
    required double w,
    required double stiffness,
    required double zeta,
    Offset velocity = Offset.zero,
    double widthVelocity = 0,
    bool Function()? exitWhen,
    VoidCallback? onDone,
  }) {
    final from = _rawPos;
    final speed = velocity.distance;
    final v = speed > MiniGeom.flingMaxV
        ? velocity * (MiniGeom.flingMaxV / speed)
        : velocity;
    _sx
      ..value = from.dx
      ..velocity = v.dx
      ..target = to.dx
      ..configure(stiffness: stiffness, zeta: zeta);
    _sy
      ..value = from.dy
      ..velocity = v.dy
      ..target = to.dy
      ..configure(stiffness: stiffness, zeta: zeta);
    _sw
      ..value = _w
      ..velocity = widthVelocity
      ..target = w
      ..configure(stiffness: MiniGeom.widthK, zeta: MiniGeom.widthZ);
    _exitWhen = exitWhen;
    _onFlightDone = onDone;
    _flying = true;
    _startTicker();
  }

  void _onFrame(Duration now) {
    if (!mounted) return;
    var remaining =
        _tickPrimed ? (now - _lastTick).inMicroseconds / 1e6 : 1 / 60;
    _tickPrimed = true;
    _lastTick = now;
    remaining = remaining.clamp(0.0, 0.05).toDouble();
    while (remaining > 1e-6) {
      final dt = math.min(remaining, MiniGeom.physicsStep);
      if (_flying) {
        _sx.step(dt);
        _sy.step(dt);
        _sw.step(dt);
      }
      _sl.step(dt);
      _se.step(dt);
      _ss.step(dt);
      _sd.step(dt);
      remaining -= dt;
    }
    _syncProgress();
    if (_firstOpen && _se.value >= 0.12) _firstOpen = false;

    VoidCallback? done;
    if (_flying) {
      _pos = Offset(_sx.value, _sy.value);
      _w = _sw.value;
      final exit = _exitWhen?.call() ?? false;
      final rest = _sx.atRest && _sy.atRest && _sw.atRest;
      if (exit || rest) {
        if (!exit) {
          _pos = Offset(_sx.target, _sy.target);
          _w = _sw.target;
        }
        done = _onFlightDone;
        _cancelFlight();
      }
    }
    if (!_flying && _sl.atRest && _se.atRest && _ss.atRest && _sd.atRest) {
      _sd.snap(_sd.target);
      _ss.snap(_ss.target);
      _sl.snap(_sl.target);
      _se.snap(_se.target);
      _syncProgress();
      _ticker.stop();
      _tickPrimed = false;
    }
    VoidCallback? gone;
    if (_closingOut && !_goneFired && !_flying && _se.atRest && _sl.atRest && _sd.atRest) {
      _goneFired = true;
      gone = widget.onGone;
    }
    setState(() {});
    done?.call();
    gone?.call();
  }

  void _releaseFull() {
    Future<void>.microtask(() {
      if (!_wantFull) PlaybackSession.dockFull = false;
    });
  }

  void _expand() {
    if (_wantFull || _closingOut || _dismissed) return;
    _unpark(now: true);
    _overlayOn = false;
    _wantFull = true;
    PlaybackSession.dockFull = true;
    _link.full = true;
    _link.onFull?.call(true);
    _cancelFlight();
    _sl
      ..target = 1.0
      ..configure(stiffness: 300, zeta: 0.9);
    _se
      ..target = 1.0
      ..configure(stiffness: MiniGeom.openK, zeta: MiniGeom.openZ);
    if (appSettings.reduceMotion) {
      _se.snap(1.0);
      _sl.snap(1.0);
      _link.open.value = 1.0;
    }
    _startTicker();
    setState(() {});
  }

  void _minimize() {
    if (!_wantFull || _closingOut) return;
    if (!appSettings.inAppMiniplayer) {
      _beginClose(stop: false);
      return;
    }
    _wantFull = false;
    _releaseFull();
    _link.full = false;
    _link.onFull?.call(false);
    _sl
      ..target = 1.0
      ..configure(stiffness: 300, zeta: 0.9);
    _se
      ..target = 0.0
      ..configure(stiffness: MiniGeom.closeK, zeta: MiniGeom.closeZ);
    if (appSettings.reduceMotion) {
      _se.snap(0.0);
      _sl.snap(1.0);
      _link.open.value = 0.0;
    }
    _startTicker();
    setState(() {});
  }

  void _beginClose({required bool stop}) {
    if (_closingOut) return;
    _closingOut = true;
    _cancelFlight();
    if (stop) {
      _link.closing = true;
      _link.detach?.call();
      unawaited(PlaybackSession.stop());
    }
    if (_wantFull) {
      _wantFull = false;
      _releaseFull();
      _link.full = false;
      _link.onFull?.call(false);
    }
    final slide = _isDocked;
    _sl
      ..target = slide ? 1.0 : MiniGeom.popScale
      ..configure(stiffness: 320, zeta: 0.95);
    _se
      ..target = 0.0
      ..configure(stiffness: MiniGeom.closeK, zeta: MiniGeom.closeZ);
    if (slide && _se.value < 0.5) {
      _sd
        ..target = 1.0
        ..configure(stiffness: 420, zeta: 1.0);
    }
    if (appSettings.reduceMotion) {
      _se.snap(0.0);
      _sl.snap(slide ? 1.0 : MiniGeom.popScale);
      if (slide) _sd.snap(1.0);
      _link.open.value = 0.0;
    }
    _startTicker();
    setState(() {});
  }

  Offset _project(Offset from, Offset velocity) {
    final fx = FrictionSimulation(MiniGeom.flingDrag, from.dx, velocity.dx);
    final fy = FrictionSimulation(MiniGeom.flingDrag, from.dy, velocity.dy);
    return Offset(fx.finalX, fy.finalX);
  }

  void _settle([Offset velocity = Offset.zero, double widthVelocity = 0]) {
    _liftTo(1.0, MiniGeom.dropK, MiniGeom.dropZ);
    final screen = _screen;
    final settledW = MiniPhysics.clampW(_w, screen, footer: _footerRest);
    final fromPos = _rawPos;
    final settledH = MiniPhysics.boxFor(settledW, footer: _footer).height;
    final safe = _safe;
    final dismissThresholdY = screen.height - (settledH * 0.4);
    final fling = !_multi && velocity.distance > MiniGeom.flingMinV;
    final probe = fling ? _project(fromPos, velocity) : fromPos;
    final flingDismiss = fling &&
        velocity.dy > MiniGeom.flingDismissV &&
        velocity.dy.abs() > velocity.dx.abs() &&
        probe.dy >= dismissThresholdY;

    if (!_multi && (fromPos.dy >= dismissThresholdY || flingDismiss)) {
      setState(() {
        _parked = false;
        _parkSide = 0;
        _dismissed = true;
      });
      _fly(
        to: Offset(fromPos.dx, screen.height + 20),
        w: _w,
        stiffness: MiniGeom.dismissK,
        zeta: MiniGeom.dismissZ,
        velocity: Offset(0, math.max(0.0, velocity.dy)),
        exitWhen: () => _sy.value >= screen.height,
        onDone: () => _beginClose(stop: true),
      );
      return;
    }

    final overhang = _overhang(probe);
    final full = MiniGeom.parkT * settledW;
    if (!_multi && overhang >= full) {
      final side = probe.dx < 0 ? -1 : 1;
      _pauseForPark();
      final clipL = widget.navClipLeft;
      final targetX = side < 0 ? -settledW + clipL : screen.width - widget.navClipRight;
      final maxY = math.max(safe.top, safe.bottom - settledH);
      var targetY = probe.dy.clamp(safe.top, maxY).toDouble();
      final ah = MiniGeom.arrowH;
      final lo = safe.top + ah / 2 - settledH / 2;
      final hi = safe.bottom - ah / 2 - settledH / 2;
      if (hi >= lo) targetY = targetY.clamp(lo, hi).toDouble();
      setState(() {
        _parked = true;
        _parkSide = side;
      });
      _fly(
        to: Offset(targetX, targetY),
        w: settledW,
        stiffness: MiniGeom.parkK,
        zeta: MiniGeom.parkZ,
        velocity: velocity,
      );
      return;
    }

    final fromH = MiniPhysics.boxFor(_w, footer: _footer).height;
    final from = _multi
        ? fromPos + Offset((_w - settledW) / 2, (fromH - settledH) / 2)
        : fromPos;
    final to = MiniPhysics.edgeTarget(fling ? probe : from, settledW, settledH, safe);
    setState(() {
      _parked = false;
      _parkSide = 0;
    });
    _fly(
      to: to,
      w: settledW,
      stiffness: MiniGeom.posK,
      zeta: MiniGeom.posZ,
      velocity: velocity,
      widthVelocity: widthVelocity,
    );
  }

  void _unpark({bool now = false}) {
    if (!_parked && _parkSide == 0) return;
    final side = _parkSide != 0 ? _parkSide : _sideFor(_rawPos);
    if (side == 0) return;
    final targetW = MiniPhysics.clampW(_w, _screen, footer: _footerRest);
    final targetH = MiniPhysics.boxFor(targetW, footer: _footer).height;
    final safe = _safe;
    final targetX =
        side < 0 ? safe.left : math.max(safe.left, safe.right - targetW);
    final maxY = math.max(safe.top, safe.bottom - targetH);
    final targetY = _rawPos.dy.clamp(safe.top, maxY).toDouble();
    setState(() {
      _parked = false;
      _parkSide = 0;
    });
    _resumeIfNeeded();
    if (now) {
      _cancelFlight();
      _w = targetW;
      _pos = Offset(targetX, targetY);
      _sx.snap(targetX);
      _sy.snap(targetY);
      _sw.snap(targetW);
      return;
    }
    _fly(
      to: Offset(targetX, targetY),
      w: targetW,
      stiffness: MiniGeom.unparkK,
      zeta: MiniGeom.unparkZ,
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final area = constraints.biggest;
        if (!area.isFinite || area.isEmpty) return const SizedBox.shrink();
        _syncArea(area);
        return _buildOverlay(context);
      },
    );
  }

  Widget _pillCircle(Widget icon) {
    return MiniPressScale(
      child: Container(
        width: 36,
        height: 36,
        decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0x40FFFFFF)),
        child: Center(child: icon),
      ),
    );
  }

  Widget _dockBtn({required double opacity, required VoidCallback onTap, required Widget child}) {
    return IgnorePointer(
      ignoring: opacity <= 0.5,
      child: Opacity(
        opacity: opacity,
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (_) => _markControlDown(),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: SizedBox(width: 40, height: 40, child: Center(child: child)),
          ),
        ),
      ),
    );
  }

  Widget _buildDocked(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final m = _dm();
    final e = _se.value.clamp(0.0, 1.0).toDouble();
    final xT = m.xT(e);
    final yT = m.yT(e);
    final dismissT = _sd.value.clamp(0.0, 1.0).toDouble();
    final c = PlaybackSession.controller;
    final item = PlaybackSession.item;
    var playing = false;
    var progress = 0.0;
    try {
      playing = c?.value.isPlaying ?? false;
      final dur = c?.value.duration.inMilliseconds ?? 0;
      if (dur > 0) progress = (c!.value.position.inMilliseconds / dur).clamp(0.0, 1.0).toDouble();
    } catch (_) {}

    final containerW = ui.lerpDouble(m.miniW, m.width, yT)!;
    final videoW = ui.lerpDouble(m.videoW0, containerW, xT)!;
    final videoHx = xT < 1 ? ui.lerpDouble(m.videoH0, m.shortH, xT)! : m.shortH;
    final compactH = videoHx + (_isPill ? 0.0 : 2.0 * (1 - xT));
    final dockTop = m.height - m.navBottom - m.gap - compactH + (compactH + m.gap) * dismissT;
    final top = yT > 0 ? ui.lerpDouble(m.height - m.navBottom - m.gap - m.shortH, 0, yT)! : dockTop;
    final cardR = _isPill ? MiniGeom.pillH / 2 * (1 - yT) : 0.0;
    final left = ui.lerpDouble(m.leftInset + (m.areaW - m.miniW) / 2, 0, yT)!;
    final pageW = ui.lerpDouble(videoW, containerW, yT)!;
    final pageH = ui.lerpDouble(videoHx, m.height, yT)!;
    final cardH = yT > 0 ? math.max(_isPill ? pageH : m.height - top, 1.0) : compactH;
    final settled = yT >= 0.999;

    final remaining = (containerW - videoW).clamp(0.0, containerW).toDouble();
    final titleOpacity = remaining > 88 ? ((remaining - 88) / 72).clamp(0.0, 1.0).toDouble() : 0.0;
    final playSlide = ((88 - remaining) / 44).clamp(0.0, 1.0).toDouble();
    final closeSlide = ((44 - remaining) / 40).clamp(0.0, 1.0).toDouble();
    final rowFade = (1 - yT * 3).clamp(0.0, 1.0).toDouble();
    final titleFullW = math.max(0.0, m.miniW - m.videoW0 - 80 - 18);
    final titleW = math.max(0.0, titleFullW - (videoW - m.videoW0));
    final dockY = (pageH - m.videoH0) / 2;

    final closeFade = (_closingOut && _sd.target < 0.5) ? (yT * 2).clamp(0.0, 1.0).toDouble() : 1.0;
    final cardOpacity = _dismissed ? 0.0 : (1 - dismissT * 0.85) * closeFade;
    final interactive = !_closingOut && e < 0.999 && !_dismissed;

    final mq = MediaQuery.of(context);
    final pageMq = mq.copyWith(
      size: Size(pageW, math.max(pageH, 1.0)),
      padding: settled ? mq.padding : EdgeInsets.zero,
      viewPadding: settled ? mq.viewPadding : EdgeInsets.zero,
      viewInsets: EdgeInsets.zero,
    );

    final clipBottom = widget.navClipBottom * (1 - PlaybackSession.dockProgress.value.clamp(0.0, 1.0));
    final clipLeft = widget.navClipLeft * (1 - e);
    final clipRight = widget.navClipRight * (1 - e);

    return ClipRect(
      clipper: _BehindNavClip(left: clipLeft, right: clipRight, bottom: clipBottom),
      child: Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          key: const ValueKey('mini-capture'),
          child: ValueListenableBuilder<bool>(
            valueListenable: _capture,
            builder: (context, on, _) => IgnorePointer(
              ignoring: !on,
              child: Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: (e) => _onFingerDown(e, onCard: false),
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ),
        Positioned.fill(
          key: const ValueKey('dock-dim'),
          child: IgnorePointer(
            ignoring: yT <= 0.3,
            child: GestureDetector(
              onTap: _minimize,
              child: ColoredBox(color: Color.fromRGBO(0, 0, 0, yT * 0.45)),
            ),
          ),
        ),
        Positioned(
          key: const ValueKey('mini-card'),
          left: left,
          top: top + _ss.value * m.height,
          width: containerW,
          height: cardH,
          child: Opacity(
            opacity: cardOpacity,
            child: IgnorePointer(
              ignoring: _dismissed || cardOpacity < 0.1,
              child: Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: interactive
                    ? (ev) {
                        if (ev.localPosition.dy <= pageH) _onFingerDown(ev, onCard: true);
                      }
                    : null,
                child: Material(
                  key: _cardKey,
                  type: MaterialType.transparency,
                  child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: _isPill ? Color.lerp(const Color(0xD9101014), scheme.surface, yT) : scheme.surface,
                    borderRadius: BorderRadius.circular(cardR),
                    boxShadow: [
                      BoxShadow(
                        color: Color.fromRGBO(0, 0, 0, (_isPill ? 0.35 : 0.18) * (1 - yT)),
                        blurRadius: (_isPill ? 14 : 8) * (1 - yT),
                        offset: Offset(0, _isPill ? 3 : -1),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                  borderRadius: BorderRadius.circular(cardR),
                  child: Stack(
                    children: [
                      Positioned(
                        key: const ValueKey('dock-page'),
                        left: 0,
                        top: 0,
                        width: pageW,
                        height: pageH,
                        child: MediaQuery(
                          data: pageMq,
                          child: ColoredBox(color: _isPill ? Color.fromRGBO(5, 6, 10, 0.7 + 0.3 * yT) : const Color(0xFF05060A), child: IgnorePointer(ignoring: e > 0.01 && e < 0.999, child: RepaintBoundary(child: _page))),
                        ),
                      ),
                      if (rowFade > 0.001 && _isPill) ...[
                        Positioned(
                          key: const ValueKey('pill-scrim'),
                          left: 0,
                          top: 0,
                          width: containerW,
                          height: pageH,
                          child: IgnorePointer(
                            child: Opacity(
                              opacity: rowFade,
                              child: const DecoratedBox(decoration: miniPillScrim),
                            ),
                          ),
                        ),
                        Positioned(
                          key: const ValueKey('pill-title'),
                          left: 20,
                          top: 0,
                          width: math.max(0.0, containerW - 20 - 100),
                          height: pageH,
                          child: IgnorePointer(
                            child: Opacity(
                              opacity: rowFade,
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (item == null)
                                    const LabelSkeleton(color: Color(0x40FFFFFF))
                                  else ...[
                                    Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: Colors.white, decoration: TextDecoration.none)),
                                    const SizedBox(height: 2),
                                    Text(item.folderName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Color(0xB3FFFFFF), decoration: TextDecoration.none)),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          key: const ValueKey('pill-play'),
                          left: containerW - 12 - 40 - 6 - 40,
                          top: (pageH - 40) / 2,
                          child: _dockBtn(
                            opacity: rowFade,
                            onTap: () => unawaited(_togglePlay()),
                            child: _pillCircle(Icon(playing ? Icons.pause : Icons.play_arrow, size: 22, color: Colors.white)),
                          ),
                        ),
                        Positioned(
                          key: const ValueKey('pill-close'),
                          left: containerW - 12 - 40,
                          top: (pageH - 40) / 2,
                          child: _dockBtn(
                            opacity: rowFade,
                            onTap: () => _beginClose(stop: true),
                            child: _pillCircle(const Icon(Icons.close, size: 20, color: Colors.white)),
                          ),
                        ),
                      ] else if (rowFade > 0.001 && remaining > 2) ...[
                        Positioned(
                          key: const ValueKey('docked-title'),
                          left: videoW + 10,
                          top: dockY,
                          width: titleW,
                          height: m.videoH0,
                          child: IgnorePointer(
                            child: Opacity(
                              opacity: titleOpacity * rowFade,
                              child: ClipRect(
                                child: OverflowBox(
                                  alignment: Alignment.centerLeft,
                                  minWidth: titleFullW,
                                  maxWidth: titleFullW,
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      if (item == null)
                                        const LabelSkeleton()
                                      else ...[
                                        Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: scheme.onSurface, decoration: TextDecoration.none)),
                                        const SizedBox(height: 2),
                                        Text(item.folderName, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: scheme.onSurface.withValues(alpha: 0.7), decoration: TextDecoration.none)),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          key: const ValueKey('docked-play'),
                          left: containerW - 4 - 80 + 40 * playSlide,
                          top: dockY + (m.videoH0 - 40) / 2,
                          child: _dockBtn(
                            opacity: (1 - playSlide) * rowFade,
                            onTap: () => unawaited(_togglePlay()),
                            child: Icon(playing ? Icons.pause : Icons.play_arrow, color: scheme.onSurface),
                          ),
                        ),
                        Positioned(
                          key: const ValueKey('docked-close'),
                          left: containerW - 4 - 40 + 40 * closeSlide,
                          top: dockY + (m.videoH0 - 40) / 2,
                          child: _dockBtn(
                            opacity: (1 - closeSlide) * rowFade,
                            onTap: () => _beginClose(stop: true),
                            child: Icon(Icons.close, size: 22, color: scheme.onSurface),
                          ),
                        ),
                      ],
                      if ((xT < 1 || _isPill) && rowFade > 0.001)
                        Positioned(
                          key: const ValueKey('docked-progress'),
                          left: 0,
                          top: cardH - 2,
                          width: containerW,
                          height: 2,
                          child: IgnorePointer(
                            child: Opacity(
                              opacity: (_isPill ? 1.0 : 1 - xT) * rowFade,
                              child: LinearProgressIndicator(
                                value: progress,
                                minHeight: 2,
                                backgroundColor: Colors.white24,
                                color: scheme.primary,
                              ),
                            ),
                          ),
                        ),
                      if (!_isPill)
                        Positioned(
                          key: const ValueKey('docked-hairline'),
                          left: 0,
                          right: 0,
                          top: 0,
                          height: 0.7,
                          child: IgnorePointer(
                            child: ColoredBox(color: Color.fromRGBO(127, 127, 127, (1 - yT) * 0.5)),
                          ),
                        ),
                    ],
                  ),
                  ),
                ),
                ),
              ),
            ),
          ),
        ),
      ],
    ),
    );
  }

  Widget _buildOverlay(BuildContext context) {
    _bind();
    _slop = MediaQuery.gestureSettingsOf(context).touchSlop ?? kTouchSlop;
    if (_isDocked) return _buildDocked(context);
    final pos = _rawPos;
    final side = _sideFor(pos);
    final arrowW = _arrowWidthFor(pos);
    final h = _h;
    final scheme = Theme.of(context).colorScheme;
    final stroke = scheme.outline.withValues(alpha: 0.55);
    final arrowStroke = scheme.outline.withValues(alpha: 0.85);

    final int renderSide = _arrowDragging && _dragSide != 0 ? _dragSide : side;
    final double visibleArrowW = arrowW;
    final double hitArrowW =
        _arrowDragging ? MiniGeom.arrowMaxW : visibleArrowW;

    final bool showArrow = !_dismissed &&
        (_arrowDragging || (renderSide != 0 && visibleArrowW > 0.5));

    final double arrowLeft;
    if (renderSide < 0) {
      arrowLeft = pos.dx + _w;
    } else if (renderSide > 0) {
      arrowLeft = pos.dx - hitArrowW;
    } else {
      arrowLeft = 0;
    }
    // The arrow follows the card, so it goes wherever you drag it. Only the
    // park spring on release puts it back inside the safe zone.
    final arrowTop = pos.dy + h / 2 - MiniGeom.arrowH / 2;

    var dismissProgress = 1.0;
    if (pos.dy > _screen.height - h) {
      final beyond = pos.dy - (_screen.height - h);
      dismissProgress = (1.0 - (beyond / (h * 0.6))).clamp(0.0, 1.0).toDouble();
    }

    final c = PlaybackSession.controller;
    final item = PlaybackSession.item;
    if (!identical(_capFor, c)) {
      _capFor = c;
      _capPos = c == null ? null : EnginePositionListenable(c, () => c.value.position.inMilliseconds);
    }
    var playing = false;
    var progress = 0.0;
    try {
      playing = c?.value.isPlaying ?? false;
      final dur = c?.value.duration.inMilliseconds ?? 0;
      if (dur > 0) {
        progress =
            (c!.value.position.inMilliseconds / dur).clamp(0.0, 1.0).toDouble();
      }
    } catch (_) {}

    final t = _se.value.clamp(0.0, 1.0).toDouble();
    final miniRect = Rect.fromLTWH(pos.dx, pos.dy, _w, h);
    final fullRect = Offset.zero & _screen;
    final rect = Rect.lerp(miniRect, fullRect, t)!;
    _lastRect = rect;
    final barH = MiniGeom.footerFor(_style, t);
    final radius = ui.lerpDouble(MiniGeom.cardRadius, 0, t)!;
    final pageW = rect.width;
    final pageH = math.max(rect.height - barH, 1.0);
    final settled = t >= 0.999;
    final mq = MediaQuery.of(context);
    final pageMq = mq.copyWith(
      size: Size(pageW, pageH),
      padding: settled ? mq.padding : EdgeInsets.zero,
      viewPadding: settled ? mq.viewPadding : EdgeInsets.zero,
      viewInsets: EdgeInsets.zero,
    );
    final miniLayer = (1 - t * 3).clamp(0.0, 1.0).toDouble();
    final barLayer = (1 - t * 1.6).clamp(0.0, 1.0).toDouble();
    final appear = _firstOpen ? (t / 0.12).clamp(0.0, 1.0).toDouble() : 1.0;
    final closeFade = _closingOut ? (t * 2).clamp(0.0, 1.0).toDouble() : 1.0;
    final dragFade = ui.lerpDouble(dismissProgress, 1.0, t)!;
    final cardOpacity = _dismissed ? 0.0 : dragFade * appear * closeFade;
    final interactive = !_wantFull && !_closingOut && t < 0.01;

    final clipBottom = widget.navClipBottom * (1 - PlaybackSession.dockProgress.value.clamp(0.0, 1.0));
    final clipLeft = widget.navClipLeft * (1 - t);
    final clipRight = widget.navClipRight * (1 - t);

    return ClipRect(
      clipper: _BehindNavClip(left: clipLeft, right: clipRight, bottom: clipBottom),
      child: Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          key: const ValueKey('mini-capture'),
          child: ValueListenableBuilder<bool>(
            valueListenable: _capture,
            builder: (context, on, _) => IgnorePointer(
              ignoring: !on,
              child: Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: (e) => _onFingerDown(e, onCard: false),
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ),
        Positioned(
          key: const ValueKey('mini-card'),
          left: rect.left,
          top: rect.top + _ss.value * _screen.height + 0.0,
          width: rect.width,
          height: rect.height,
          child: Transform.scale(
            scale: _sl.value,
            child: Opacity(
              opacity: cardOpacity,
              child: IgnorePointer(
                ignoring: _dismissed || cardOpacity < 0.1,
                child: Listener(
                  behavior: HitTestBehavior.opaque,
                  // Draggable until it rests full screen, also while it is still moving.
                  onPointerDown: interactive || (!_closingOut && !_dismissed && appSettings.inAppMiniplayer && t < 0.999)
                      ? (e) => _onFingerDown(e, onCard: true)
                      : null,
                  child: KeyedSubtree(
                    key: const ValueKey('mini-card-body'),
                    child: Stack(
                      children: [
                        Material(
                          key: _cardKey,
                          color: Color.lerp(scheme.surface, Colors.black, t),
                          elevation: 0,
                          shadowColor: Colors.transparent,
                          surfaceTintColor: Colors.transparent,
                          borderRadius: BorderRadius.circular(radius),
                          clipBehavior: settled ? Clip.none : Clip.antiAlias,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              Positioned(
                                key: const ValueKey('dock-page'),
                                left: 0,
                                width: pageW,
                                top: 0,
                                height: pageH,
                                child: MediaQuery(
                                  data: pageMq,
                                  child: ColoredBox(
                                    color: const Color(0xFF05060A),
                                    child: IgnorePointer(ignoring: t > 0.01 && t < 0.999, child: RepaintBoundary(child: _page)),
                                  ),
                                ),
                              ),
                              if (miniLayer > 0.001)
                                Positioned(
                                  key: const ValueKey('mini-layer'),
                                  left: 0,
                                  right: 0,
                                  top: 0,
                                  bottom: barH,
                                  child: Opacity(
                                    opacity: miniLayer,
                                    child: Stack(
                                      fit: StackFit.expand,
                                      children: [
                                        if (appSettings.liveCaption && item != null && _capPos != null)
                                          Positioned(
                                            key: const ValueKey('mini-live-caption'),
                                            left: 6,
                                            right: 6,
                                            bottom: 8,
                                            child: IgnorePointer(
                                              child: LiveCaptionOverlay(
                                                path: item.path,
                                                position: _capPos!,
                                                compact: true,
                                              ),
                                            ),
                                          ),
                                        Align(
                                          alignment: Alignment.bottomCenter,
                                          child: IgnorePointer(child: MiniProgressLine(value: progress)),
                                        ),
                                        if (_style == MiniPlayerStyle.tapOverlay)
                                          Positioned.fill(
                                            key: const ValueKey('tap-overlay'),
                                            child: IgnorePointer(
                                              ignoring: !_overlayOn || !interactive,
                                              child: AnimatedOpacity(
                                                opacity: _overlayOn ? 1.0 : 0.0,
                                                duration: const Duration(milliseconds: 160),
                                                child: ColoredBox(
                                                  color: const Color(0x99000000),
                                                  child: Stack(
                                                    children: [
                                                      Positioned(
                                                        left: 4,
                                                        top: 4,
                                                        child: MiniRoundButton(
                                                          icon: Icons.open_in_full_rounded,
                                                          onDown: _markControlDown,
                                                          onTap: () {
                                                            _overlayOn = false;
                                                            _expand();
                                                          },
                                                        ),
                                                      ),
                                                      Positioned(
                                                        right: 4,
                                                        top: 4,
                                                        child: MiniRoundButton(
                                                          icon: Icons.close_rounded,
                                                          onDown: _markControlDown,
                                                          onTap: () => _beginClose(stop: true),
                                                        ),
                                                      ),
                                                      Center(
                                                        child: Row(
                                                          mainAxisSize: MainAxisSize.min,
                                                          children: [
                                                            MiniRoundButton(
                                                              icon: Icons.replay_10_rounded,
                                                              onDown: _markControlDown,
                                                              onTap: () {
                                                                unawaited(_seekBy(const Duration(seconds: -10)));
                                                                _armOverlayTimer();
                                                              },
                                                            ),
                                                            const SizedBox(width: 10),
                                                            MiniRoundButton(
                                                              icon: playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                                                              size: 40,
                                                              iconSize: 26,
                                                              onDown: _markControlDown,
                                                              onTap: () {
                                                                unawaited(_togglePlay());
                                                                _armOverlayTimer();
                                                              },
                                                            ),
                                                            const SizedBox(width: 10),
                                                            MiniRoundButton(
                                                              icon: Icons.forward_10_rounded,
                                                              onDown: _markControlDown,
                                                              onTap: () {
                                                                unawaited(_seekBy(const Duration(seconds: 10)));
                                                                _armOverlayTimer();
                                                              },
                                                            ),
                                                          ],
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        if (_style == MiniPlayerStyle.cornerCard)
                                          Positioned(
                                            left: 4,
                                            top: 4,
                                            child: IgnorePointer(
                                              ignoring: !interactive,
                                              child: MiniRoundButton(
                                                icon: playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                                                onDown: _markControlDown,
                                                onTap: () => unawaited(_togglePlay()),
                                              ),
                                            ),
                                          ),
                                        if (_style == MiniPlayerStyle.cornerCard ||
                                            _style == MiniPlayerStyle.controlCard)
                                          Positioned(
                                            right: 4,
                                            top: 4,
                                            child: IgnorePointer(
                                              ignoring: !interactive,
                                              child: MiniRoundButton(
                                                icon: Icons.close_rounded,
                                                onDown: _markControlDown,
                                                onTap: () => _beginClose(stop: true),
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              if (barLayer > 0.001 && _style.hasFooter)
                                Positioned(
                                  key: const ValueKey('mini-bar'),
                                  left: 0,
                                  right: 0,
                                  bottom: -barH * t,
                                  height: MiniGeom.barH,
                                  child: IgnorePointer(
                                    ignoring: !interactive,
                                    child: Opacity(
                                      opacity: barLayer,
                                      child: _style == MiniPlayerStyle.controlCard
                                          ? MiniTransportBar(
                                              playing: playing,
                                              onBack: () => unawaited(_seekBy(const Duration(seconds: -10))),
                                              onPlay: () => unawaited(_togglePlay()),
                                              onForward: () => unawaited(_seekBy(const Duration(seconds: 10))),
                                              onControlDown: _markControlDown,
                                            )
                                          : _style == MiniPlayerStyle.classicCard
                                          ? MiniClassicBar(
                                              title: item?.title ?? '',
                                              playing: playing,
                                              onPrev: () => unawaited(_link.prev?.call() ?? Future<void>.value()),
                                              onPlay: () => unawaited(_togglePlay()),
                                              onNext: () => unawaited(_link.next?.call() ?? Future<void>.value()),
                                              onControlDown: _markControlDown,
                                            )
                                          : MiniTitleBar(
                                              title: item?.title ?? '',
                                              channel: item?.folderName ?? '',
                                              playing: playing,
                                              onPlay: () => unawaited(_togglePlay()),
                                              onClose: () => _beginClose(stop: true),
                                              onControlDown: _markControlDown,
                                            ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        if (!settled)
                          Positioned.fill(
                            child: IgnorePointer(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(radius),
                                  border: Border.all(
                                    color: stroke.withValues(alpha: stroke.a * (1 - t)),
                                    width: 1.2,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        if (showArrow && t < 0.01)
          Positioned(
            left: arrowLeft,
            top: arrowTop,
            width: hitArrowW,
            height: MiniGeom.arrowH,
            child: IgnorePointer(
              ignoring: !_arrowDragging && hitArrowW < 6,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _unpark,
                onPanStart: _onArrowPanStart,
                onPanUpdate: _onArrowPanUpdate,
                onPanEnd: _onArrowPanEnd,
                onPanCancel: _onArrowPanCancel,
                child: Align(
                  alignment: renderSide < 0
                      ? Alignment.centerLeft
                      : Alignment.centerRight,
                  child: SizedBox(
                    width: visibleArrowW.clamp(0.0, hitArrowW),
                    height: MiniGeom.arrowH,
                    child: Stack(
                      children: [
                        MiniStickyArrow(
                          side: renderSide == 0 ? 1 : renderSide,
                          width: visibleArrowW,
                        ),
                        Positioned.fill(
                          child: IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.only(
                                  topLeft: renderSide > 0
                                      ? const Radius.circular(4)
                                      : Radius.zero,
                                  bottomLeft: renderSide > 0
                                      ? const Radius.circular(4)
                                      : Radius.zero,
                                  topRight: renderSide < 0
                                      ? const Radius.circular(4)
                                      : Radius.zero,
                                  bottomRight: renderSide < 0
                                      ? const Radius.circular(4)
                                      : Radius.zero,
                                ),
                                border:
                                    Border.all(color: arrowStroke, width: 1.2),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
    );
  }
}

class _BehindNavClip extends CustomClipper<Rect> {
  const _BehindNavClip({required this.left, required this.right, required this.bottom});

  final double left;
  final double right;
  final double bottom;

  @override
  Rect getClip(Size size) => Rect.fromLTRB(
        left,
        0,
        math.max(left, size.width - right),
        math.max(0.0, size.height - bottom),
      );

  @override
  bool shouldReclip(_BehindNavClip old) => old.left != left || old.right != right || old.bottom != bottom;
}
