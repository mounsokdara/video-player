import 'package:flutter/foundation.dart';

import 'package:video_player_app/core/models.dart';

class PlayerDockRequest {
  const PlayerDockRequest({
    required this.playlist,
    required this.index,
    required this.serial,
  });

  final List<VideoItem> playlist;
  final int index;
  final int serial;
}

class PlayerDockLink {
  final ValueNotifier<double> open = ValueNotifier<double>(0);

  bool full = false;

  bool closing = false;

  VoidCallback? requestMinimize;
  VoidCallback? requestClose;

  Future<void> Function()? next;
  Future<void> Function()? prev;
  VoidCallback? detach;
  void Function(bool isFull)? onFull;
}
