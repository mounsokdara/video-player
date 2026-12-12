import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:video_player_app/mini/mini_geom.dart';

class MiniStickyArrow extends StatelessWidget {
  const MiniStickyArrow({
    super.key,
    required this.side,
    required this.width,
  });

  final int side;
  final double width;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [
          CustomPaint(
            painter: _ArrowPainter(side: side, color: scheme.surface),
          ),
          Opacity(
            opacity: ((width - 8) / 16).clamp(0.0, 1.0).toDouble(),
            child: CustomPaint(
              painter: _ChevronPainter(
                color: scheme.onSurface.withValues(alpha: 0.7),
                pointRight: side < 0,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class MiniPressScale extends StatefulWidget {
  const MiniPressScale({super.key, required this.child});

  final Widget child;

  @override
  State<MiniPressScale> createState() => _MiniPressScaleState();
}

class _MiniPressScaleState extends State<MiniPressScale> {
  bool _down = false;

  void _set(bool v) {
    if (!mounted || _down == v) return;
    setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) => _set(true),
      onPointerUp: (_) => _set(false),
      onPointerCancel: (_) => _set(false),
      child: AnimatedScale(
        scale: _down ? 0.82 : 1.0,
        duration: const Duration(milliseconds: 90),
        curve: Curves.easeOut,
        child: widget.child,
      ),
    );
  }
}

class MiniRoundButton extends StatelessWidget {
  const MiniRoundButton({
    super.key,
    required this.icon,
    required this.onTap,
    this.onDown,
    this.size = 32,
    this.iconSize = 18,
    this.color = const Color(0x8A000000),
  });

  final IconData icon;
  final VoidCallback onTap;
  final VoidCallback? onDown;
  final double size;
  final double iconSize;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) => onDown?.call(),
      child: MiniPressScale(
        child: Material(
          color: color,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(
              width: size,
              height: size,
              child: Icon(icon, color: Colors.white, size: iconSize),
            ),
          ),
        ),
      ),
    );
  }
}

class MiniProgressLine extends StatelessWidget {
  const MiniProgressLine({super.key, required this.value});

  final double value;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 2,
      child: LinearProgressIndicator(
        value: value,
        minHeight: 2,
        backgroundColor: Colors.white24,
        color: Theme.of(context).colorScheme.primary,
      ),
    );
  }
}

const miniPillScrim = BoxDecoration(
  gradient: LinearGradient(
    begin: Alignment.centerLeft,
    end: Alignment.centerRight,
    colors: [Color(0xCC000000), Color(0x59000000), Color(0xA6000000)],
    stops: [0.0, 0.5, 1.0],
  ),
);

class MiniTransportBar extends StatelessWidget {
  const MiniTransportBar({
    super.key,
    required this.playing,
    required this.onBack,
    required this.onPlay,
    required this.onForward,
    this.onControlDown,
  });

  final VoidCallback? onControlDown;
  final bool playing;
  final VoidCallback onBack;
  final VoidCallback onPlay;
  final VoidCallback onForward;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ColoredBox(
      color: scheme.surface,
      child: SizedBox(
        height: MiniGeom.barH,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            _BarButton(icon: Icons.replay_10_rounded, onTap: onBack, onDown: onControlDown),
            _BarButton(
              icon: playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
              onTap: onPlay,
              onDown: onControlDown,
            ),
            _BarButton(icon: Icons.forward_10_rounded, onTap: onForward, onDown: onControlDown),
          ],
        ),
      ),
    );
  }
}

class MiniClassicBar extends StatelessWidget {
  const MiniClassicBar({
    super.key,
    required this.title,
    required this.playing,
    required this.onPrev,
    required this.onPlay,
    required this.onNext,
    this.onControlDown,
  });

  final VoidCallback? onControlDown;
  final String title;
  final bool playing;
  final VoidCallback onPrev;
  final VoidCallback onPlay;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final prev = _BarButton(icon: Icons.skip_previous_rounded, onTap: onPrev, onDown: onControlDown);
    final play = _BarButton(
      icon: playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
      onTap: onPlay,
      onDown: onControlDown,
    );
    final next = _BarButton(icon: Icons.skip_next_rounded, onTap: onNext, onDown: onControlDown);
    return ColoredBox(
      color: scheme.surface,
      child: SizedBox(
        height: MiniGeom.barH,
        child: LayoutBuilder(
          builder: (context, c) {
            if (c.maxWidth < MiniGeom.compactW) {
              return Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [prev, play, next]);
            }
            return Padding(
              padding: const EdgeInsets.only(left: 12, right: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: scheme.onSurface),
                    ),
                  ),
                  prev,
                  play,
                  next,
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class MiniTitleBar extends StatelessWidget {
  const MiniTitleBar({
    super.key,
    required this.title,
    required this.channel,
    required this.playing,
    required this.onPlay,
    required this.onClose,
    this.onControlDown,
  });

  final VoidCallback? onControlDown;
  final String title;
  final String channel;
  final bool playing;
  final VoidCallback onPlay;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final play = _BarButton(
      icon: playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
      onTap: onPlay,
      onDown: onControlDown,
    );
    final close = _BarButton(icon: Icons.close_rounded, onTap: onClose, onDown: onControlDown);
    return ColoredBox(
      color: scheme.surface,
      child: SizedBox(
        height: MiniGeom.barH,
        child: LayoutBuilder(
          builder: (context, c) {
            if (c.maxWidth < MiniGeom.compactW) {
              return Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [play, close]);
            }
            return Padding(
              padding: const EdgeInsets.only(left: 12, right: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: scheme.onSurface),
                        ),
                        Text(
                          channel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11, color: scheme.onSurface.withValues(alpha: 0.7)),
                        ),
                      ],
                    ),
                  ),
                  play,
                  close,
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _BarButton extends StatelessWidget {
  const _BarButton({required this.icon, required this.onTap, this.onDown});
  final VoidCallback? onDown;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) => onDown?.call(),
      child: InkResponse(
        onTap: onTap,
        radius: 22,
        child: SizedBox(
          width: 36,
          height: MiniGeom.barH,
          child: MiniPressScale(
            child: Icon(icon, size: 22, color: Theme.of(context).colorScheme.onSurface),
          ),
        ),
      ),
    );
  }
}

class _ArrowPainter extends CustomPainter {
  _ArrowPainter({required this.side, required this.color});
  final int side;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final paint = Paint()..color = color;
    const r = 12.0;
    final w = size.width;
    final h = size.height;
    final rr = math.min(r, math.min(w, h) / 2);
    final path = Path();
    if (side < 0) {
      path.moveTo(0, 0);
      path.lineTo(w - rr, 0);
      path.quadraticBezierTo(w, 0, w, rr);
      path.lineTo(w, h - rr);
      path.quadraticBezierTo(w, h, w - rr, h);
      path.lineTo(0, h);
      path.close();
    } else {
      path.moveTo(w, 0);
      path.lineTo(rr, 0);
      path.quadraticBezierTo(0, 0, 0, rr);
      path.lineTo(0, h - rr);
      path.quadraticBezierTo(0, h, rr, h);
      path.lineTo(w, h);
      path.close();
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_ArrowPainter old) => old.side != side || old.color != color;
}

class _ChevronPainter extends CustomPainter {
  const _ChevronPainter({required this.color, required this.pointRight});
  final Color color;
  final bool pointRight;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final cx = size.width / 2;
    final cy = size.height / 2;
    const hw = 4.0;
    const hh = 7.0;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final path = Path();
    if (pointRight) {
      path.moveTo(cx - hw, cy - hh);
      path.lineTo(cx + hw, cy);
      path.lineTo(cx - hw, cy + hh);
    } else {
      path.moveTo(cx + hw, cy - hh);
      path.lineTo(cx - hw, cy);
      path.lineTo(cx + hw, cy + hh);
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_ChevronPainter old) =>
      old.color != color || old.pointRight != pointRight;
}
