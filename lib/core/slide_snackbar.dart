import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:video_player_app/core/insets.dart';
import 'package:video_player_app/playback/session.dart';

class SnackColors {
  const SnackColors(this.container, this.content, this.action);

  final Color container, content, action;

  static const light = SnackColors(Color(0xFF322F35), Color(0xFFF5EFF7), Color(0xFFD0BCFF));
  static const dark = SnackColors(Color(0xFFE6E0E9), Color(0xFF322F35), Color(0xFF6750A4));

  static SnackColors forBrightness(Brightness b) => b == Brightness.dark ? dark : light;
  static SnackColors of(BuildContext context) => forBrightness(Theme.of(context).brightness);
}

class SlideSnackBar {
  SlideSnackBar._();

  static OverlayEntry? _entry;
  static _SlideSnackBarHostState? _host;

  static void hide() {
    _entry?.remove();
    _entry = null;
    _host?._clear();
  }

  static void show(
    BuildContext context, {
    required String message,
    SnackBarBehavior behavior = SnackBarBehavior.fixed,
    bool showCloseIcon = false,
    String? actionLabel,
    VoidCallback? onActionPressed,
    Duration duration = const Duration(seconds: 4),
    double actionOverflowThreshold = 0.25,
  }) {
    hide();

    _SlideSnackBar build(Key key, EdgeInsets insets, VoidCallback onDismissed) => _SlideSnackBar(
          key: key,
          insets: insets,
          message: message,
          behavior: behavior,
          showCloseIcon: showCloseIcon,
          actionLabel: actionLabel,
          onActionPressed: onActionPressed,
          duration: duration,
          actionOverflowThreshold: actionOverflowThreshold,
          onDismissed: onDismissed,
        );

    final host = _host;
    EdgeInsets insets = EdgeInsets.zero;
    if (host != null && host.mounted) {
      final ModalRoute<dynamic>? route = ModalRoute.of(context);
      final ModalRoute<dynamic>? hostRoute = ModalRoute.of(host.context);
      if (route is PopupRoute) {
        insets = _hostInsets(context);
      } else if (hostRoute == null || hostRoute.isCurrent) {
        host._present((Key key, VoidCallback onDismissed) => build(key, EdgeInsets.zero, onDismissed));
        return;
      }
    }
    final OverlayState overlay = Overlay.of(context, rootOverlay: true);
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (BuildContext context) => build(const ValueKey('snack'), insets, () {
        if (_entry == entry) {
          _entry = null;
        }
        entry.remove();
      }),
    );
    _entry = entry;
    overlay.insert(entry);
  }
}

EdgeInsets _hostInsets(BuildContext context, {bool topToo = false}) {
  final _SlideSnackBarHostState? host = SlideSnackBar._host;
  if (host == null || !host.mounted) return EdgeInsets.zero;
  final RenderObject? box = host.context.findRenderObject();
  if (box is! RenderBox || !box.attached || !box.hasSize) return EdgeInsets.zero;
  final Size screen = MediaQuery.sizeOf(context);
  final Offset topLeft = box.localToGlobal(Offset.zero);
  final Offset bottomRight = box.localToGlobal(box.size.bottomRight(Offset.zero));
  final double covered = 1 - PlaybackSession.dockProgress.value.clamp(0.0, 1.0).toDouble();
  return EdgeInsets.fromLTRB(
    math.max(0, topLeft.dx) * covered,
    topToo ? math.max(0, topLeft.dy) : 0,
    math.max(0, screen.width - bottomRight.dx),
    math.max(0, screen.height - bottomRight.dy) * covered,
  );
}

class SlideSnackBarHost extends StatefulWidget {
  const SlideSnackBarHost({super.key, required this.child});

  final Widget child;

  @override
  State<SlideSnackBarHost> createState() => _SlideSnackBarHostState();
}

class _SlideSnackBarHostState extends State<SlideSnackBarHost> {
  Widget? _current;
  Object? _token;
  final OverlayPortalController _portal = OverlayPortalController();

  @override
  void initState() {
    super.initState();
    SlideSnackBar._host = this;
  }

  @override
  void dispose() {
    if (SlideSnackBar._host == this) SlideSnackBar._host = null;
    super.dispose();
  }

  void _present(_SlideSnackBar Function(Key key, VoidCallback onDismissed) build) {
    final Object token = Object();
    setState(() {
      _token = token;
      _current = build(ObjectKey(token), () => _clear(token));
    });
    _portal.show();
  }

  void _clear([Object? token]) {
    if (!mounted || _current == null) return;
    if (token != null && token != _token) return;
    setState(() {
      _token = null;
      _current = null;
    });
    _portal.hide();
  }

  @override
  Widget build(BuildContext context) {
    return OverlayPortal(
      controller: _portal,
      overlayChildBuilder: (BuildContext ctx) {
        final Widget? current = _current;
        if (current == null) return const SizedBox.shrink();
        return Positioned.fill(
          child: ValueListenableBuilder<double>(
            valueListenable: PlaybackSession.dockProgress,
            builder: (BuildContext context, double _, Widget? child) => Padding(
              padding: _hostInsets(context, topToo: true),
              child: child,
            ),
            child: Stack(clipBehavior: Clip.none, children: <Widget>[current]),
          ),
        );
      },
      child: widget.child,
    );
  }
}

class _SlideSnackBar extends StatefulWidget {
  const _SlideSnackBar({
    super.key,
    required this.insets,
    required this.message,
    required this.behavior,
    required this.showCloseIcon,
    required this.actionLabel,
    required this.onActionPressed,
    required this.duration,
    required this.actionOverflowThreshold,
    required this.onDismissed,
  });

  final EdgeInsets insets;
  final String message;
  final SnackBarBehavior behavior;
  final bool showCloseIcon;
  final String? actionLabel;
  final VoidCallback? onActionPressed;
  final Duration duration;
  final double actionOverflowThreshold;
  final VoidCallback onDismissed;

  @override
  State<_SlideSnackBar> createState() => _SlideSnackBarState();
}

class _SlideSnackBarState extends State<_SlideSnackBar>
    with TickerProviderStateMixin {
  static const Duration _enterDuration = Duration(milliseconds: 250);
  static const Duration _exitDuration = Duration(milliseconds: 200);

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: _enterDuration,
    reverseDuration: _exitDuration,
  );

  late final AnimationController _dragController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
  );

  late final Animation<Offset> _slide =
      Tween<Offset>(begin: const Offset(0, 1), end: Offset.zero).animate(
    CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    ),
  );

  late final Animation<double> _fade = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOut,
  );

  final GlobalKey _barKey = GlobalKey();

  Timer? _timer;
  bool _dismissing = false;
  bool _dragging = false;

  @override
  void initState() {
    super.initState();
    _controller.forward();
    _restartTimer();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    _dragController.dispose();
    super.dispose();
  }

  void _restartTimer() {
    _timer?.cancel();
    _timer = Timer(widget.duration, _dismiss);
  }

  Future<void> _dismiss() async {
    if (_dismissing) return;
    _dismissing = true;
    _dragging = false;
    _timer?.cancel();
    _dragController.stop();
    await _controller.reverse();
    if (mounted) widget.onDismissed();
  }

  double get _barHeight {
    final RenderObject? renderObject =
        _barKey.currentContext?.findRenderObject();
    if (renderObject is RenderBox && renderObject.hasSize) {
      final double height = renderObject.size.height;
      if (height > 0) return height;
    }
    return 1;
  }

  void _onDragStart(DragStartDetails details) {
    if (_dismissing) return;
    _dragging = true;
    _timer?.cancel();
    _dragController.stop();
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (!_dragging || _dismissing) return;
    final double delta = details.delta.dy / _barHeight;
    final double next =
        (_dragController.value + delta).clamp(0.0, 1.0).toDouble();
    _dragController.value = next;
  }

  void _onDragEnd(DragEndDetails details) {
    if (!_dragging) return;
    _dragging = false;

    final double velocity = details.primaryVelocity ?? 0;

    if (_dragController.value >= 0.35 || velocity > 700) {
      _dismiss();
      return;
    }

    _dragController
        .animateTo(
      0,
      duration: const Duration(milliseconds: 150),
      curve: Curves.easeOut,
    )
        .whenComplete(() {
      if (mounted && !_dismissing) _restartTimer();
    });
  }

  void _onDragCancel() {
    if (!_dragging) return;
    _dragging = false;
    _dragController.animateTo(
      0,
      duration: const Duration(milliseconds: 150),
      curve: Curves.easeOut,
    );
    if (!_dismissing) _restartTimer();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final bool floating = widget.behavior == SnackBarBehavior.floating;

    final SnackColors colors = SnackColors.of(context);
    final Color backgroundColor = colors.container;
    final Color foregroundColor = colors.content;
    final TextStyle textStyle =
        theme.textTheme.bodyMedium!.copyWith(color: colors.content);

    // The bar has no padding of its own on the action side: the button carries
    // it, so the tap area reaches the bar's edges while the bar keeps its size.
    Widget actionButton(EdgeInsets padding) => TextButton(
          onPressed: () {
            widget.onActionPressed?.call();
            _dismiss();
          },
          style: TextButton.styleFrom(
            foregroundColor: colors.action,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            minimumSize: Size.zero,
            padding: padding,
            shape: const RoundedRectangleBorder(),
          ),
          child: Text(widget.actionLabel!),
        );
    final bool hasAction = widget.actionLabel != null;

    final Widget bar = Material(
      color: backgroundColor,
      surfaceTintColor: Colors.transparent,
      elevation: 6,
      borderRadius: floating ? BorderRadius.circular(4) : BorderRadius.zero,
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: EdgeInsets.only(
          left: 16,
          right: (hasAction && !widget.showCloseIcon) ? 0 : 16,
        ),
        child: Row(
          children: <Widget>[
            Expanded(
              child: _buildContentArea(
                textStyle: textStyle,
                actionButton: hasAction ? actionButton : null,
              ),
            ),
            if (widget.showCloseIcon)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: IconButton(
                  onPressed: _dismiss,
                  color: foregroundColor,
                  icon: const Icon(Icons.close),
                  tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                ),
              ),
          ],
        ),
      ),
    );

    final bool inHost = context.findAncestorStateOfType<_SlideSnackBarHostState>() != null;

    final Widget tappable = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragStart: _onDragStart,
      onVerticalDragUpdate: _onDragUpdate,
      onVerticalDragEnd: _onDragEnd,
      onVerticalDragCancel: _onDragCancel,
      child: KeyedSubtree(key: _barKey, child: bar),
    );

    return Positioned(
      left: widget.insets.left,
      right: widget.insets.right,
      top: 0,
      bottom: widget.insets.bottom,
      child: ClipRect(
        child: Align(
          alignment: Alignment.bottomCenter,
          child: SlideTransition(
            position: _slide,
            child: AnimatedBuilder(
              animation: Listenable.merge(<Listenable>[_fade, _dragController]),
              builder: (BuildContext context, Widget? child) {
                final double dragProgress = _dragController.value;
                final double opacity =
                    (_fade.value * (1.0 - dragProgress)).clamp(0.0, 1.0);
                return Opacity(
                  opacity: opacity,
                  child: FractionalTranslation(
                    translation: Offset(0, dragProgress),
                    child: child,
                  ),
                );
              },
              child: ValueListenableBuilder<double>(
                valueListenable: PlaybackSession.dockProgress,
                builder: (BuildContext context, double _, Widget? child) {
                  final EdgeInsets covered = inHost ? _hostInsets(context) : widget.insets;
                  final EdgeInsets system = SystemBars.rawOf(context);
                  final double safeBottom = (SystemBars.bottomInset(context) - covered.bottom)
                      .clamp(0.0, double.infinity)
                      .toDouble();
                  // Keep the bar out of the side system bars too (the landscape
                  // navigation buttons sit at the right or left edge).
                  final double safeLeft = (system.left - covered.left).clamp(0.0, double.infinity).toDouble();
                  final double safeRight = (system.right - covered.right).clamp(0.0, double.infinity).toDouble();
                  return Padding(
                    padding: EdgeInsets.only(
                      left: (floating ? 16 : 0) + safeLeft,
                      right: (floating ? 16 : 0) + safeRight,
                      bottom: (floating ? 16 : 0) + safeBottom,
                    ),
                    child: child,
                  );
                },
                child: floating
                    ? Align(
                        alignment: Alignment.bottomCenter,
                        heightFactor: 1,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 400),
                          child: tappable,
                        ),
                      )
                    : tappable,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildContentArea({
    required TextStyle textStyle,
    required Widget Function(EdgeInsets padding)? actionButton,
  }) {
    if (actionButton == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Text(widget.message, style: textStyle),
      );
    }

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final TextPainter painter = TextPainter(
          text: TextSpan(text: widget.message, style: textStyle),
          maxLines: 1,
          textDirection: Directionality.of(context),
        )..layout();

        final double available = constraints.maxWidth;
        final bool putActionOnNewLine =
            painter.width > available * (1 - widget.actionOverflowThreshold);

        if (putActionOnNewLine) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.only(top: 16, right: 16),
                child: Text(widget.message, style: textStyle),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: actionButton(const EdgeInsets.fromLTRB(16, 4, 24, 16)),
              ),
            ],
          );
        }

        return Row(
          children: <Widget>[
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Text(widget.message, style: textStyle),
              ),
            ),
            actionButton(const EdgeInsets.fromLTRB(16, 16, 24, 16)),
          ],
        );
      },
    );
  }
}
