import 'package:flutter/material.dart';

import 'package:video_player_app/core/models.dart';
import 'package:video_player_app/mini/mini_chrome.dart';
import 'package:video_player_app/mini/mini_geom.dart';

class MiniStylePreview extends StatelessWidget {
  const MiniStylePreview({super.key, required this.style});

  final MiniPlayerStyle style;

  static const _cardW = 194.0;
  static const _screenW = 360.0;
  static const _title = 'Holiday clip.mp4';
  static const _channel = 'Movies';

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final (size, mini) = _mini(cs);
    return IgnorePointer(
      child: Container(
        width: 132,
        height: 86,
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(10),
        ),
        child: FittedBox(
          fit: BoxFit.contain,
          child: SizedBox(width: size.width, height: size.height, child: mini),
        ),
      ),
    );
  }

  Widget _card(ColorScheme cs, Widget body) {
    return Material(
      color: cs.surface,
      elevation: 4,
      borderRadius: BorderRadius.circular(MiniGeom.cardRadius),
      clipBehavior: Clip.antiAlias,
      child: body,
    );
  }

  Widget _frame({List<Widget> over = const []}) {
    return AspectRatio(
      aspectRatio: MiniGeom.sampleAr,
      child: Stack(
        fit: StackFit.expand,
        children: [
          const _FakeVideo(),
          ...over,
          const Align(alignment: Alignment.bottomCenter, child: MiniProgressLine(value: 0.35)),
        ],
      ),
    );
  }

  Widget _cover() {
    return const ClipRect(
      child: FittedBox(
        fit: BoxFit.cover,
        child: SizedBox(width: 320, height: 180, child: _FakeVideo()),
      ),
    );
  }

  (Size, Widget) _mini(ColorScheme cs) {
    void noop() {}
    const videoH = _cardW / MiniGeom.sampleAr;
    switch (style) {
      case MiniPlayerStyle.floating:
        return (
          const Size(_cardW, videoH + MiniGeom.barH),
          _card(
            cs,
            Column(
              children: [
                _frame(),
                MiniTitleBar(title: _title, channel: _channel, playing: true, onPlay: noop, onClose: noop),
              ],
            ),
          ),
        );
      case MiniPlayerStyle.classicCard:
        return (
          const Size(_cardW, videoH + MiniGeom.barH),
          _card(
            cs,
            Column(
              children: [
                _frame(),
                MiniClassicBar(title: _title, playing: true, onPrev: noop, onPlay: noop, onNext: noop),
              ],
            ),
          ),
        );
      case MiniPlayerStyle.controlCard:
        return (
          const Size(_cardW, videoH + MiniGeom.barH),
          _card(
            cs,
            Column(
              children: [
                _frame(
                  over: [
                    Positioned(right: 4, top: 4, child: MiniRoundButton(icon: Icons.close_rounded, onTap: noop)),
                  ],
                ),
                MiniTransportBar(playing: true, onBack: noop, onPlay: noop, onForward: noop),
              ],
            ),
          ),
        );
      case MiniPlayerStyle.tapOverlay:
        return (
          const Size(_cardW, videoH),
          _card(
            cs,
            _frame(
              over: [
                const ColoredBox(color: Color(0x99000000)),
                Positioned(left: 4, top: 4, child: MiniRoundButton(icon: Icons.open_in_full_rounded, onTap: noop)),
                Positioned(right: 4, top: 4, child: MiniRoundButton(icon: Icons.close_rounded, onTap: noop)),
                Center(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      MiniRoundButton(icon: Icons.replay_10_rounded, onTap: noop),
                      const SizedBox(width: 10),
                      MiniRoundButton(icon: Icons.pause_rounded, size: 40, iconSize: 26, onTap: noop),
                      const SizedBox(width: 10),
                      MiniRoundButton(icon: Icons.forward_10_rounded, onTap: noop),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      case MiniPlayerStyle.cornerCard:
        return (
          const Size(_cardW, videoH),
          _card(
            cs,
            _frame(
              over: [
                Positioned(left: 4, top: 4, child: MiniRoundButton(icon: Icons.pause_rounded, onTap: noop)),
                Positioned(right: 4, top: 4, child: MiniRoundButton(icon: Icons.close_rounded, onTap: noop)),
              ],
            ),
          ),
        );
      case MiniPlayerStyle.docked:
        return (
          const Size(_screenW, MiniGeom.dockH),
          ColoredBox(
            color: cs.surface,
            child: Stack(
              children: [
                Row(
                  children: [
                    SizedBox(
                      width: (MiniGeom.dockH - 2) * MiniGeom.dockThumbAr,
                      height: MiniGeom.dockH - 2,
                      child: _cover(),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(_title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: cs.onSurface)),
                          Text(_channel, maxLines: 1, style: TextStyle(fontSize: 11, color: cs.onSurface.withValues(alpha: 0.7))),
                        ],
                      ),
                    ),
                    Icon(Icons.play_arrow, color: cs.onSurface),
                    const SizedBox(width: 12),
                    Icon(Icons.close, size: 22, color: cs.onSurface),
                    const SizedBox(width: 12),
                  ],
                ),
                const Align(alignment: Alignment.bottomCenter, child: MiniProgressLine(value: 0.35)),
              ],
            ),
          ),
        );
      case MiniPlayerStyle.pillDock:
        return (
          const Size(_screenW - 2 * MiniGeom.pillSide, MiniGeom.pillH),
          ClipRRect(
            borderRadius: BorderRadius.circular(MiniGeom.pillH / 2),
            child: Stack(
              fit: StackFit.expand,
              children: [
                _cover(),
                const DecoratedBox(decoration: miniPillScrim),
                Padding(
                  padding: const EdgeInsets.only(left: 20, right: 12),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(_title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: Colors.white)),
                            Text(_channel, maxLines: 1, style: TextStyle(fontSize: 12, color: Color(0xB3FFFFFF))),
                          ],
                        ),
                      ),
                      MiniRoundButton(icon: Icons.pause, size: 36, iconSize: 22, color: const Color(0x40FFFFFF), onTap: noop),
                      const SizedBox(width: 6),
                      MiniRoundButton(icon: Icons.close, size: 36, iconSize: 20, color: const Color(0x40FFFFFF), onTap: noop),
                    ],
                  ),
                ),
                const Align(alignment: Alignment.bottomCenter, child: MiniProgressLine(value: 0.35)),
              ],
            ),
          ),
        );
    }
  }
}

class _FakeVideo extends StatelessWidget {
  const _FakeVideo();

  @override
  Widget build(BuildContext context) => const CustomPaint(painter: _FakeVideoPainter());
}

class _FakeVideoPainter extends CustomPainter {
  const _FakeVideoPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF3B5B9A), Color(0xFFF2A65A)],
        ).createShader(Offset.zero & size),
    );
    canvas.drawCircle(Offset(w * 0.72, h * 0.34), h * 0.13, Paint()..color = const Color(0xFFFFE9A8));
    canvas.drawOval(Rect.fromLTWH(-w * 0.2, h * 0.62, w * 0.85, h * 0.6), Paint()..color = const Color(0xFF2F4A3A));
    canvas.drawOval(Rect.fromLTWH(w * 0.3, h * 0.72, w * 0.9, h * 0.6), Paint()..color = const Color(0xFF1F3329));
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
