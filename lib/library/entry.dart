import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import 'package:video_player_app/core/models.dart';
import 'package:video_player_app/core/slide_snackbar.dart';
import 'package:video_player_app/library/library.dart';
import 'package:video_player_app/main.dart' show library;
import 'package:video_player_app/native/android_bridge.dart';

enum EntryKind { folder, video, other }

extension EntryKindInfo on EntryKind {
  String get label => switch (this) {
        EntryKind.folder => 'Folder',
        EntryKind.video => 'Video',
        EntryKind.other => 'File',
      };

  String get openLabel => switch (this) {
        EntryKind.folder => 'Open',
        EntryKind.video => 'Play',
        EntryKind.other => 'Open with another app',
      };
}

class Entry {
  Entry(this.fs, {required this.parent});

  final FileSystemEntity fs;
  final String parent;

  String get path => fs.path;
  String get name => p.basename(path);

  late final EntryKind kind = fs is Directory
      ? EntryKind.folder
      : looksLikeVideo(path)
          ? EntryKind.video
          : EntryKind.other;

  bool get isFolder => kind == EntryKind.folder;

  late final int size = fs is File && (fs as File).existsSync() ? (fs as File).lengthSync() : 0;

  late final VideoItem? item = isFolder ? null : _toItem();

  VideoItem _toItem() {
    for (final v in library.videos) {
      if (v.path == path) return v;
    }
    return VideoItem(
      id: path,
      path: path,
      title: name,
      folder: parent,
      size: size,
      modified: fs.statSync().modified,
    );
  }

  String get selectionId => item?.id ?? path;

  String get subtitle => switch (kind) {
        EntryKind.folder => 'Folder',
        EntryKind.video => formatBytes(size),
        EntryKind.other => '${formatBytes(size)} · Unsupported file',
      };
}

Future<void> openInOtherApp(BuildContext context, String path) async {
  final ok = await AndroidBridge.openWithOtherApp(path);
  if (!ok && context.mounted) {
    SlideSnackBar.show(
      context,
      message: 'No app found to open this file',
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 2),
    );
  }
}
