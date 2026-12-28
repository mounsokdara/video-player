import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:video_player_app/accessibility/live_caption/live_caption_controller.dart';
import 'package:video_player_app/accessibility/live_caption/system_caption_style.dart';

class EnginePositionListenable implements ValueListenable<int> {
  EnginePositionListenable(this._source, this._read);
  final Listenable _source;
  final int Function() _read;

  @override
  int get value => _read();

  @override
  void addListener(VoidCallback listener) => _source.addListener(listener);

  @override
  void removeListener(VoidCallback listener) => _source.removeListener(listener);
}

class LiveCaptionOverlay extends StatefulWidget {
  const LiveCaptionOverlay({super.key, required this.path, required this.position, this.compact = false, this.textOnly = false});

  final String path;

  final ValueListenable<int> position;

  final bool compact;

  final bool textOnly;

  @override
  State<LiveCaptionOverlay> createState() => _LiveCaptionOverlayState();
}

class _LiveCaptionOverlayState extends State<LiveCaptionOverlay> with WidgetsBindingObserver {
  final LiveCaptionController _ctl = LiveCaptionController.instance;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    SystemCaptionStyle.refresh();
    _ctl.attach(this, widget.path, widget.position);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) SystemCaptionStyle.refresh();
  }

  @override
  void didUpdateWidget(LiveCaptionOverlay old) {
    super.didUpdateWidget(old);
    if (old.path != widget.path || old.position != widget.position) {
      _ctl.attach(this, widget.path, widget.position);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ctl.detach(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final compact = widget.compact;
    return LayoutBuilder(builder: (context, constraints) {
      final height = constraints.hasBoundedHeight ? constraints.maxHeight : MediaQuery.sizeOf(context).height;
      return AnimatedBuilder(
        animation: Listenable.merge([_ctl, widget.position]),
        builder: (context, _) {
          final text = _ctl.textAt(widget.position.value);
          final chip = widget.textOnly ? null : _ctl.chipText;
          final p = _ctl.chipProgress;
          if (text.isEmpty && chip == null) return const SizedBox.shrink();
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (chip != null)
                Container(
                  margin: EdgeInsets.only(bottom: text.isEmpty ? 0 : 4),
                  padding: EdgeInsets.symmetric(horizontal: compact ? 6 : 10, vertical: compact ? 2 : 4),
                  decoration: BoxDecoration(
                    color: const Color(0x99000000),
                    borderRadius: BorderRadius.circular(compact ? 6 : 10),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        chip,
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.white70, fontSize: compact ? 9 : 12),
                      ),
                      if (p != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: SizedBox(
                            width: compact ? 70 : 140,
                            height: 3,
                            child: LinearProgressIndicator(
                              value: p,
                              minHeight: 3,
                              backgroundColor: Colors.white24,
                              color: const Color(0xFF9E8CFF),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              if (text.isNotEmpty)
                ValueListenableBuilder<SystemCaptionStyle>(
                  valueListenable: SystemCaptionStyle.current,
                  builder: (context, style, _) => _captionBox(text, style, height, compact),
                ),
            ],
          );
        },
      );
    });
  }

  static const _textSizeFraction = 0.0533;
  static const _innerPaddingRatio = 0.125;

  Widget _captionBox(String text, SystemCaptionStyle style, double height, bool compact) {
    final size = (height * _textSizeFraction * style.fontScale).clamp(compact ? 10.0 : 12.0, 56.0).toDouble();
    return Container(
      color: style.window ?? Colors.transparent,
      padding: EdgeInsets.symmetric(horizontal: size * _innerPaddingRatio),
      child: _captionText(text, style, size),
    );
  }

  Widget _captionText(String text, SystemCaptionStyle style, double size) {
    final color = style.foreground ?? Colors.white;
    final edge = style.edgeColor ?? Colors.black;
    final lineBackground = Paint()..color = style.background ?? Colors.black;
    final base = TextStyle(
      fontFamily: style.family,
      fontSize: size,
      height: 1.2,
      fontWeight: style.bold ? FontWeight.w700 : FontWeight.w400,
      fontStyle: style.italic ? FontStyle.italic : FontStyle.normal,
    );
    Widget line(TextStyle textStyle) => Text(text, textAlign: TextAlign.center, style: textStyle);
    Widget fill(List<Shadow>? shadows) => Stack(
          children: [
            line(base.copyWith(color: Colors.transparent, background: lineBackground)),
            line(base.copyWith(color: color, shadows: shadows)),
          ],
        );
    switch (style.edgeType) {
      case SystemCaptionStyle.edgeOutline:
        return Stack(
          children: [
            line(base.copyWith(color: Colors.transparent, background: lineBackground)),
            line(
              base.copyWith(
                foreground: Paint()
                  ..style = PaintingStyle.stroke
                  ..strokeJoin = StrokeJoin.round
                  ..strokeWidth = 2
                  ..color = edge,
              ),
            ),
            line(base.copyWith(color: color)),
          ],
        );
      case SystemCaptionStyle.edgeDropShadow:
        return fill([Shadow(color: edge, blurRadius: 2, offset: const Offset(2, 2))]);
      case SystemCaptionStyle.edgeRaised:
        return fill([
          const Shadow(color: Colors.white, blurRadius: 2, offset: Offset(-1, -1)),
          Shadow(color: edge, blurRadius: 2, offset: const Offset(1, 1)),
        ]);
      case SystemCaptionStyle.edgeDepressed:
        return fill([
          Shadow(color: edge, blurRadius: 2, offset: const Offset(-1, -1)),
          const Shadow(color: Colors.white, blurRadius: 2, offset: Offset(1, 1)),
        ]);
      default:
        return fill(null);
    }
  }
}
