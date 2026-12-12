import 'package:flutter/material.dart';

Widget reorderDragHandle(int index, {Color? color}) {
  return ReorderableDragStartListener(
    index: index,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
      child: Icon(Icons.drag_handle, color: color),
    ),
  );
}

/// Flutter's own built-in drag proxy: a bare `Material(elevation: ...)` with
/// no explicit color, so it falls back to the ambient theme's surface. On a
/// light page (Quick actions, settings) that's visibly lighter than the
/// shadow, so the lifted tile reads fine with no help. On a near-black page
/// (the watch screen's queue) that fallback color is itself close to black,
/// so the "shadow" and "background" are technically there but blend into
/// the backdrop - the dragged tile ends up with nothing opaque behind it,
/// so list rows it passes over show through instead of being covered.
/// This is only for contexts like that: it gives the lifted tile an actual
/// visible surface (from the current ColorScheme, so it still fits light or
/// dark) plus elevation, the same way Quick actions already looks without
/// needing this - just made to work on a dark backdrop too.
Widget reorderProxyDecoratorOnDark(Widget child, int index, Animation<double> animation) {
  return AnimatedBuilder(
    animation: animation,
    builder: (context, child) {
      final t = Curves.easeInOut.transform(animation.value);
      final scheme = Theme.of(context).colorScheme;
      return Material(
        elevation: Tween<double>(begin: 0, end: 6).transform(t),
        color: scheme.surfaceContainerHigh,
        child: child,
      );
    },
    child: child,
  );
}

