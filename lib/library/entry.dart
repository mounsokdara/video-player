import 'dart:io';

import 'package:path/path.dart' as p;

import 'package:video_player_app/core/models.dart';
import 'package:video_player_app/library/library.dart';
import 'package:video_player_app/main.dart' show library;

enum EntryKind { folder, video, other }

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
