import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import 'package:video_player_app/core/models.dart';
import 'package:video_player_app/core/slide_snackbar.dart';
import 'package:video_player_app/library/library.dart';
import 'package:video_player_app/native/android_bridge.dart';
import 'package:video_player_app/playback/session.dart';
import 'package:video_player_app/player/player.dart';
import 'package:video_player_app/player/player_route.dart';

class ViewerShell extends StatefulWidget {
  const ViewerShell({super.key});

  @override
  State<ViewerShell> createState() => _ViewerShellState();
}

class _ViewerShellState extends State<ViewerShell> {
  StreamSubscription<Map<String, dynamic>>? _events;
  bool _opened = false;
  bool _playerShown = false;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _events = AndroidBridge.events().listen(_onEvent);
    WidgetsBinding.instance.addPostFrameCallback((_) => _consumePending());
  }

  @override
  void dispose() {
    _events?.cancel();
    super.dispose();
  }

  Future<void> _consumePending() async {
    final pending = await AndroidBridge.pendingOpen();
    if (pending != null && mounted) {
      await _openPath(pending['path']!, displayName: pending['name']);
    }
  }

  void _onEvent(Map<String, dynamic> e) {
    if (e['type'] == 'open') {
      final path = e['path'] as String?;
      final name = e['name'] as String?;
      if (path != null) unawaited(_openPath(path, displayName: name));
    }
  }

  String _contentFallbackName(String path) {
    try {
      final uri = Uri.parse(path);
      final seg = uri.pathSegments.isNotEmpty ? uri.pathSegments.last : uri.path;
      final decoded = Uri.decodeComponent(seg);
      if (decoded.isNotEmpty && decoded.contains('.')) return decoded;
    } catch (_) {}
    return 'Video';
  }

  Future<void> _openPath(String path, {String? displayName}) async {
    if (!looksLikeVideo(path)) {
      if (mounted) {
        SlideSnackBar.show(context, message: 'Unable to play video cuz your file is an unsupported format bro', behavior: SnackBarBehavior.floating);
      }
      await _exit();
      return;
    }
    final content = path.startsWith('content:');
    var title = displayName?.trim();
    if (title == null || title.isEmpty) {
      if (content) {
        title = (await AndroidBridge.displayName(path))?.trim();
      }
      title = (title == null || title.isEmpty)
          ? (content ? _contentFallbackName(path) : p.basename(path))
          : title;
    }

    var fileBytes = content ? 0 : (File(path).existsSync() ? File(path).lengthSync() : 0);
    if (fileBytes <= 0) fileBytes = await AndroidBridge.fileSize(path);
    final item = VideoItem(
      id: path,
      path: path,
      title: title,
      folder: content ? 'Imported' : p.dirname(path),
      size: fileBytes,
      modified: DateTime.now(),
    );
    if (!mounted) return;
    _opened = true;
    final route = PlayerSlideRoute(
      page: PlayerPage(
        playlist: [item],
        index: 0,
        onChanged: () {},
        externalViewer: true,
        onExternalExit: _exit,
      ),
    );
    // The shell stays under the player so it keeps listening: a second video from another app replaces the first.
    if (_playerShown) {
      await Navigator.of(context).pushReplacement(route);
    } else {
      _playerShown = true;
      await Navigator.of(context).push(route);
    }
  }

  Future<void> _exit() async {
    if (_closing) return;
    _closing = true;
    try {
      await PlaybackSession.stop();
    } catch (_) {}
    await AndroidBridge.finishViewer();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: scheme.surface,
      body: Center(
        child: _opened
            ? const SizedBox.shrink()
            : CircularProgressIndicator(color: scheme.primary),
      ),
    );
  }
}
