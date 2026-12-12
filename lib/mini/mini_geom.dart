import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:video_player_app/core/models.dart';
import 'package:video_player_app/playback/session.dart';

class MiniGeom {
  MiniGeom._();
  static const defW = 200.0;
  static const minW = 120.0;
  // Largest the card may get, as a share of the screen. YouTube's mini player
  // is about 40% of the width and half of the height in landscape.
  static const maxWideFrac = 0.45;
  static const maxHeightFrac = 0.5;
  static const minAr = 9 / 19;
  static const maxAr = 18 / 9;
  static const sampleAr = 1.8;
  static const dockThumbAr = 16 / 9;
  static const barH = 46.0;
  static const safeInsetMobile = 14.0;
  static const safeInsetWide = 18.0;
  static const topGap = 8.0;
  static const bottomGap = 14.0;
  static const compactW = 200.0;
  static const arrowMaxW = 28.0;
  static const arrowH = 96.0;
  static const parkT = 0.6;
  static const wideBreakpoint = 1024.0;

  static const flingMinV = 350.0;
  static const flingDismissV = 1100.0;
  static const flingMaxV = 1800.0;
  static const flingIdleMs = 90;
  static const flingDrag = 0.02;
  static const widthMaxV = 900.0;

  static const physicsStep = 1 / 240;
  static const posK = 150.0;
  static const posZ = 0.62;
  static const widthK = 180.0;
  static const widthZ = 0.5;
  static const parkK = 200.0;
  static const parkZ = 0.9;
  static const unparkK = 170.0;
  static const unparkZ = 0.7;
  static const dismissK = 300.0;
  static const dismissZ = 1.0;

  static const openK = 260.0;
  static const openZ = 0.86;
  static const closeK = 300.0;
  static const closeZ = 0.92;
  static const popScale = 0.84;
  static const cardRadius = 14.0;
  static const dockH = 64.0;
  static const pillH = 64.0;
  static const pillSide = 16.0;
  static const pillGap = 10.0;

  static const liftAmount = 0.05;
  static const liftK = 520.0;
  static const liftZ = 0.8;
  static const dropK = 260.0;
  static const dropZ = 0.4;

  static double edgePad(Size screen) =>
      screen.width >= wideBreakpoint ? safeInsetWide : safeInsetMobile;

  static double footerFor(MiniPlayerStyle style, double openT) {
    if (!style.hasFooter) return 0;
    return barH * (1 - openT.clamp(0.0, 1.0));
  }
}

class MiniPhysics {
  MiniPhysics._();

  static Size videoSize() {
    try {
      final s = PlaybackSession.controller?.value.size;
      if (s != null && s.width > 1 && s.height > 1) return s;
    } catch (_) {}
    final item = PlaybackSession.item;
    if (item != null && item.width > 1 && item.height > 1) {
      return Size(item.width.toDouble(), item.height.toDouble());
    }
    return const Size(216, 122);
  }

  static double aspect(Size video) {
    if (video.width <= 0 || video.height <= 0) return MiniGeom.sampleAr;
    return (video.width / video.height).clamp(MiniGeom.minAr, MiniGeom.maxAr).toDouble();
  }

  static Size boxFor(double w, {double footer = 0}) {
    final videoH = w / aspect(videoSize());
    return Size(w, videoH + footer);
  }

  /// Widest the card may be. Limited by the screen width and also by the screen
  /// height, so the whole card (video plus its footer) never takes more than
  /// half of the screen height. Without the height limit a landscape phone got
  /// a card as wide as the screen and taller than it.
  static double maxWFor(Size area, {double footer = 0}) {
    final edge = MiniGeom.edgePad(area);
    final byWidth = area.width >= MiniGeom.wideBreakpoint
        ? area.width * MiniGeom.maxWideFrac
        : area.width - edge * 2;
    final videoH = area.height * MiniGeom.maxHeightFrac - footer;
    final byHeight = videoH * aspect(videoSize());
    return math.max(MiniGeom.minW, math.min(byWidth, byHeight));
  }

  static double defaultW(Size screen, {double footer = 0}) {
    final wide = screen.width >= MiniGeom.wideBreakpoint;
    final raw = wide
        ? math.min(screen.width * 0.30, 340.0)
        : (screen.width * 0.54).clamp(188.0, 248.0);
    return clampW(raw.toDouble(), screen, footer: footer);
  }

  static double clampW(double w, Size screen, {double footer = 0}) {
    final hi = maxWFor(screen, footer: footer);
    final lo = math.min(MiniGeom.minW, hi);
    return w.clamp(lo, hi).toDouble();
  }

  static Rect safeZone(
    Size area, {
    required double topInset,
    required double bottomInset,
    double leftInset = 0,
    double rightInset = 0,
  }) {
    final m = MiniGeom.edgePad(area);
    final l = m + leftInset;
    final t = topInset + MiniGeom.topGap;
    final r = math.max(l, area.width - m - rightInset);
    final b = math.max(t, area.height - MiniGeom.bottomGap - bottomInset);
    return Rect.fromLTRB(l, t, r, b);
  }

  static Offset edgeTarget(Offset p, double w, double h, Rect safe) {
    final leftX = safe.left;
    final rightX = math.max(safe.left, safe.right - w);
    final goLeft = (p.dx + w / 2) < (safe.left + safe.right) / 2;
    final maxY = math.max(safe.top, safe.bottom - h);
    return Offset(goLeft ? leftX : rightX, p.dy.clamp(safe.top, maxY).toDouble());
  }

  static Offset defaultPos(Size screen, double w, double h, Rect safe) {
    return Offset(
      math.max(safe.left, safe.right - w),
      math.max(safe.top, safe.bottom - h),
    );
  }
}

class DockMetrics {
  DockMetrics(
    Size screen, {
    required this.leftInset,
    required this.rightInset,
    required this.navBottom,
    this.pill = false,
  })  : width = screen.width,
        height = screen.height;

  final bool pill;

  final double width;
  final double height;
  final double leftInset;
  final double rightInset;
  final double navBottom;

  double get areaW => math.max(1.0, width - leftInset - rightInset);
  double get gap => pill ? MiniGeom.pillGap : 0.0;
  double get videoH0 => pill ? MiniGeom.pillH : MiniGeom.dockH - 2;
  double get videoW0 => pill ? miniW : videoH0 * MiniGeom.dockThumbAr;
  double get miniW => math.min(pill ? areaW - 2 * MiniGeom.pillSide : areaW, 460.0);
  double get shortH => pill ? videoH0 : math.min(120.0, videoH0 * 1.3);

  double get xSpan => math.max(1.0, (miniW - videoW0) / 3);
  double get riseSpan => math.max(1.0, height - navBottom - shortH);
  double get total => xSpan + riseSpan;

  double xT(double open) => pill ? 1.0 : (open * total / xSpan).clamp(0.0, 1.0).toDouble();
  double yT(double open) =>
      pill ? open.clamp(0.0, 1.0).toDouble() : ((open * total - xSpan) / riseSpan).clamp(0.0, 1.0).toDouble();
}
