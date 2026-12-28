import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as pth;

import 'package:video_player_app/library/file_transfer.dart';
import 'package:video_player_app/library/paste_dialog.dart';
import 'package:video_player_app/core/slide_snackbar.dart';
import 'package:video_player_app/about/about_info.dart';
import 'package:video_player_app/native/android_bridge.dart';
import 'package:video_player_app/core/insets.dart';
import 'package:video_player_app/library/delete_progress.dart';
import 'package:video_player_app/library/library.dart';
import 'package:video_player_app/main.dart';
import 'package:video_player_app/core/models.dart';
import 'package:video_player_app/playback/session.dart';

class VideoThumb extends StatefulWidget {
  const VideoThumb({super.key, required this.item, this.radius = 12});
  final VideoItem item;
  final double radius;

  @override
  State<VideoThumb> createState() => _VideoThumbState();
}

class _VideoThumbState extends State<VideoThumb> {
  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant VideoThumb oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.id != widget.item.id) _load();
  }

  Future<void> _load() async {
    final id = widget.item.id;
    final data = await library.thumbnailFor(widget.item);
    if (!mounted || widget.item.id != id) return;
    if (identical(data, _bytes)) return;
    setState(() => _bytes = data);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.radius),
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(
            color: scheme.surfaceContainerHighest,
            child: _bytes != null
                ? Image.memory(_bytes!, fit: BoxFit.cover, gaplessPlayback: true, cacheWidth: 360, filterQuality: FilterQuality.low)
                : Icon(Icons.movie_outlined, color: scheme.onSurfaceVariant),
          ),
          Positioned(
            right: 6,
            bottom: 6,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.72),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                formatDuration(widget.item.duration),
                style: const TextStyle(color: Colors.white, fontSize: 11, fontFeatures: [FontFeature.tabularFigures()]),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

void showAllFilesFailed(BuildContext context, String action) {
  if (!context.mounted) return;
  SlideSnackBar.show(context, message: 'Failed to $action. Make sure you have all file access Enabled', behavior: SnackBarBehavior.floating);
}

Future<void> showAccessFailed(BuildContext context, String action, String path) async {
  final granted = await AndroidBridge.hasAllFilesAccess();
  if (!context.mounted) return;
  if (!granted) {
    showAllFilesFailed(context, action);
    return;
  }
  SlideSnackBar.show(
    context,
    message: 'There are no permissions to access the $path. If you think this file is not a system directory click here to allow access',
    behavior: SnackBarBehavior.floating,
    actionLabel: 'Allow',
    onActionPressed: () async {
      final opened = await AndroidBridge.openFolderAccess(path);
      if (!opened && context.mounted) {
        SlideSnackBar.show(context, message: 'Could not open the folder access screen', behavior: SnackBarBehavior.floating);
      }
    },
    duration: const Duration(seconds: 8),
  );
}

class LibraryRefresh extends StatefulWidget {
  const LibraryRefresh({
    super.key,
    required this.onRefresh,
    required this.child,
    this.edgeOffset = 0,
    this.displacement = 40,
  });

  final Future<void> Function() onRefresh;
  final Widget child;
  final double edgeOffset;
  final double displacement;

  static final List<_LibraryRefreshState> _live = [];

  static Future<void> pullDown() async {
    if (_live.isEmpty) return;
    await _live.last._indicator.currentState?.show();
  }

  @override
  State<LibraryRefresh> createState() => _LibraryRefreshState();
}

class _LibraryRefreshState extends State<LibraryRefresh> {
  final GlobalKey<RefreshIndicatorState> _indicator = GlobalKey<RefreshIndicatorState>();

  @override
  void initState() {
    super.initState();
    LibraryRefresh._live.add(this);
  }

  @override
  void dispose() {
    LibraryRefresh._live.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return RefreshIndicator(
      key: _indicator,
      color: scheme.primary,
      backgroundColor: scheme.surfaceContainerHigh,
      displacement: widget.displacement,
      edgeOffset: widget.edgeOffset,
      strokeWidth: 2.4,
      notificationPredicate: (n) => n.depth <= 1,
      onRefresh: widget.onRefresh,
      child: widget.child,
    );
  }
}

class ResumeBar extends StatelessWidget {
  const ResumeBar({super.key, required this.progress});
  final double progress;

  @override
  Widget build(BuildContext context) {
    if (progress <= 0.01) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(2),
      child: LinearProgressIndicator(
        value: progress.clamp(0, 1).toDouble(),
        minHeight: 3,
        color: scheme.primary,
        backgroundColor: scheme.surfaceContainerHighest,
      ),
    );
  }
}

class VideoListTile extends StatelessWidget {
  const VideoListTile({
    super.key,
    required this.item,
    required this.selected,
    required this.selecting,
    required this.onTap,
    this.onLongPress,
  });

  final VideoItem item;
  final bool selected;
  final bool selecting;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: selected ? scheme.secondaryContainer.withValues(alpha: 0.45) : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              SizedBox(
                width: 128,
                height: 72,
                child: VideoThumb(item: item, radius: 10),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(item.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, height: 1.25)),
                    const SizedBox(height: 4),
                    Text(
                      '${formatBytes(item.size)}  ·  ${DateFormat.yMMMd().format(item.modified)}',
                      style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                    ),
                    if (appSettings.pinned.contains(item.path) || item.bookmarked)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Row(
                          children: [
                            if (appSettings.pinned.contains(item.path))
                              Icon(Icons.push_pin, size: 14, color: scheme.primary),
                            if (item.bookmarked || appSettings.bookmarks.contains(item.path))
                              Padding(
                                padding: const EdgeInsets.only(left: 4),
                                child: Icon(Icons.bookmark, size: 14, color: scheme.primary),
                              ),
                          ],
                        ),
                      ),
                    const SizedBox(height: 6),
                    ResumeBar(progress: item.progress),
                  ],
                ),
              ),
              if (selecting)
                Checkbox(
                  value: selected,
                  onChanged: (_) => onTap(),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class VideoGridCard extends StatelessWidget {
  const VideoGridCard({
    super.key,
    required this.item,
    required this.selected,
    required this.selecting,
    required this.onTap,
    this.onLongPress,
  });

  final VideoItem item;
  final bool selected;
  final bool selecting;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: selected ? scheme.secondaryContainer.withValues(alpha: 0.7) : scheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: VideoThumb(item: item, radius: 0)),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(item.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, height: 1.25)),
                        const SizedBox(height: 4),
                        Text(
                          formatBytes(item.size),
                          style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
                        ),
                        const SizedBox(height: 4),
                        ResumeBar(progress: item.progress),
                      ],
                    ),
                  ),
                  if (selecting)
                    Checkbox(
                      value: selected,
                      onChanged: (_) => onTap(),
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<T?> showAppSheet<T>({
  required BuildContext context,
  required List<Widget> Function(BuildContext ctx) children,
}) {
  return SystemBars.modal(
    () => showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children(ctx),
          ),
        ),
      ),
    ),
  );
}

Future<void> showItemsMenu(
  BuildContext context, {
  required List<VideoItem> items,
  required VoidCallback onChanged,
  required void Function(List<VideoItem> items) onPlay,
  bool folderActions = false,
  bool allowRename = true,
  bool fromSelection = false,
  List<String> folders = const [],
  List<String> files = const [],
  Future<void> Function()? onDeleteAll,
  VoidCallback? onDone,
}) async {
  if (items.isEmpty && folders.isEmpty && files.isEmpty) return;
  final scheme = Theme.of(context).colorScheme;
  bool inFolder(String path) => folders.any((f) => path.startsWith('$f/'));
  final direct = items.where((e) => !inFolder(e.path)).toList();
  final seen = <String>{};
  final all = <VideoItem>[
    ...items,
    ...library.videos.where((v) => inFolder(v.path)),
  ].where((v) => seen.add(v.path)).toList();
  final total = direct.length + folders.length + files.length;
  final single = total == 1;
  final many = !single;
  final hasVideos = all.isNotEmpty;
  void noVideos() => SlideSnackBar.show(context, message: 'No videos in the selection', behavior: SnackBarBehavior.floating);
  final size = all.fold<int>(0, (n, v) => n + v.size);
  final entryPaths = [...folders, ...files, ...direct.map((e) => e.path)];
  final firstPath = folders.isNotEmpty ? folders.first : (files.isNotEmpty ? files.first : direct.first.path);
  final title = single ? (direct.isNotEmpty ? direct.first.title : pth.basename(firstPath)) : '$total selected';
  final subtitle = single && direct.length == 1
      ? formatBytes(size)
      : [
          if (folders.isNotEmpty) '${folders.length} folder${folders.length == 1 ? '' : 's'}',
          if (files.isNotEmpty) '${files.length} file${files.length == 1 ? '' : 's'}',
          if (hasVideos) '${all.length} video${all.length == 1 ? '' : 's'}',
          if (hasVideos) formatBytes(size),
        ].join(' · ');
  final playLabel = many ? 'Play queue selected' : (folders.isNotEmpty ? 'Play queue' : 'Play');
  final allBookmarked = hasVideos && all.every((e) => e.bookmarked || appSettings.bookmarks.contains(e.path));
  final allPinned = hasVideos && all.every((e) => appSettings.pinned.contains(e.path));
  await showAppSheet<void>(
    context: context,
    children: (ctx) => [
      ListTile(
        leading: single && direct.length == 1
            ? SizedBox(width: 64, height: 40, child: VideoThumb(item: direct.first, radius: 8))
            : CircleAvatar(
                child: single
                    ? Icon(folders.isNotEmpty ? Icons.folder : Icons.insert_drive_file_outlined)
                    : Text('$total'),
              ),
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(subtitle),
      ),
      const Divider(height: 1),
      ListTile(
        leading: const Icon(Icons.play_arrow),
        title: Text(playLabel),
        onTap: () {
          Navigator.pop(ctx);
          if (!hasVideos) return noVideos();
          onPlay(all);
          onDone?.call();
        },
      ),
      if (hasVideos && (PlaybackSession.item != null || PlaybackSession.playlist.isNotEmpty)) ...[
        if (all.every((v) => PlaybackSession.isInPlaylist(v.path)))
          ListTile(
            leading: const Icon(Icons.playlist_remove),
            title: Text(all.length == 1 ? 'Remove from playlist' : 'Remove from playlist'),
            onTap: () {
              Navigator.pop(ctx);
              final paths = [for (final v in all) v.path];
              final snapshot = List<VideoItem>.from(PlaybackSession.playlist);
              PlaybackSession.removeFromPlaylist(paths);
              final removed = PlaybackSession.removedSince(snapshot);
              final n = removed.length;
              if (context.mounted) {
                SlideSnackBar.show(
                  context,
                  message: n > 0 ? 'Removed $n from playlist' : 'Nothing to remove',
                  behavior: SnackBarBehavior.floating,
                  actionLabel: n > 0 ? 'Undo' : null,
                  duration: const Duration(seconds: 5),
                  onActionPressed: n > 0
                      ? () {
                          PlaybackSession.restoreToPlaylist(removed);
                          onChanged();
                        }
                      : null,
                );
              }
              onChanged();
            },
          )
        else
          ListTile(
            leading: const Icon(Icons.playlist_add),
            title: const Text('Add to current playlist'),
            onTap: () {
              Navigator.pop(ctx);
              if (!hasVideos) return noVideos();
              final before = PlaybackSession.playlist.length;
              PlaybackSession.appendToPlaylist(all);
              final n = PlaybackSession.playlist.length - before;
              if (context.mounted) {
                SlideSnackBar.show(
                  context,
                  message: n > 0 ? 'Added $n to playlist' : 'Already in playlist',
                  behavior: SnackBarBehavior.floating,
                );
              }
              onChanged();
            },
          ),
      ],
      ListTile(
        leading: const Icon(Icons.drive_file_rename_outline),
        title: const Text('Rename'),
        onTap: () async {
          Navigator.pop(ctx);
          if (!(allowRename && single)) {
            SlideSnackBar.show(context, message: 'Select one item to rename', behavior: SnackBarBehavior.floating);
            return;
          }
          await Future<void>.delayed(const Duration(milliseconds: 160));
          if (!context.mounted) return;
          if (direct.isNotEmpty) {
            final name = await promptRename(context, direct.first.path);
            if (name != null) {
              final next = await library.rename(direct.first, name);
              if (next == null && context.mounted) showAllFilesFailed(context, 'Rename');
              onChanged();
            }
          } else {
            final name = await promptRename(context, firstPath, isDir: folders.isNotEmpty);
            if (name != null) {
              final dest = await library.renameEntry(firstPath, name);
              if (dest == null && context.mounted) showAllFilesFailed(context, 'Rename');
              onChanged();
            }
          }
        },
      ),
      ListTile(
        leading: const Icon(Icons.copy),
        title: const Text('Copy'),
        onTap: () {
          Navigator.pop(ctx);
          library.copyEntries(entryPaths);
          onChanged();
          onDone?.call();
        },
      ),
      ListTile(
        leading: const Icon(Icons.content_cut),
        title: const Text('Cut'),
        onTap: () {
          Navigator.pop(ctx);
          library.cutEntries(entryPaths);
          onChanged();
          onDone?.call();
        },
      ),
      ListTile(
        leading: const Icon(Icons.share_outlined),
        title: const Text('Share'),
        onTap: () async {
          Navigator.pop(ctx);
          if (!hasVideos) return noVideos();
          await AndroidBridge.sharePaths(all.map((e) => e.path).toList());
          onDone?.call();
        },
      ),
      ListTile(
        leading: Icon(allBookmarked ? Icons.bookmark : Icons.bookmark_outline),
        title: Text(allBookmarked ? 'Remove bookmark' : 'Bookmark'),
        onTap: () {
          Navigator.pop(ctx);
          if (!hasVideos) return noVideos();
          for (final item in all) {
            if (allBookmarked) {
              appSettings.bookmarks.remove(item.path);
              item.bookmarked = false;
            } else {
              appSettings.bookmarks.add(item.path);
              item.bookmarked = true;
            }
          }
          appSettings.save();
          onChanged();
          onDone?.call();
        },
      ),
      ListTile(
        leading: Icon(allPinned ? Icons.push_pin : Icons.push_pin_outlined),
        title: Text(allPinned ? 'Unpin' : 'Pin'),
        onTap: () {
          Navigator.pop(ctx);
          if (!hasVideos) return noVideos();
          for (final item in all) {
            if (allPinned) {
              appSettings.pinned.remove(item.path);
            } else {
              appSettings.pinned.add(item.path);
            }
          }
          appSettings.save();
          onChanged();
          onDone?.call();
        },
      ),
      ListTile(
        leading: Icon(Icons.delete_outline, color: scheme.error),
        title: Text('Delete', style: TextStyle(color: scheme.error)),
        onTap: () async {
          Navigator.pop(ctx);
          if (onDeleteAll != null) {
            await onDeleteAll();
            onChanged();
            return;
          }
          final fileCount = direct.length + files.length;
          final what = [
            if (folders.isNotEmpty) '${folders.length} folder${folders.length == 1 ? '' : 's'}',
            if (fileCount > 0) '$fileCount ${files.isEmpty ? 'video' : 'file'}${fileCount == 1 ? '' : 's'}',
          ].join(' and ');
          final detail = folders.isNotEmpty
              ? 'Folders are deleted with everything inside them. This cannot be undone.'
              : (single ? title : 'This cannot be undone.');
          final ok = !appSettings.confirmDelete ||
              await confirm(context, single && folders.isEmpty && files.isEmpty ? 'Delete this video?' : 'Delete $what?', detail);
          if (ok != true || !context.mounted) return;
          final guard = await guardRootDelete(context, paths: [...folders, ...files], videos: direct);
          if (guard == null || !context.mounted) return;
          final done = await deleteWithProgress(context, paths: guard.paths, videos: guard.videos);
          if (!context.mounted) return;
          if (!done) {
            showAllFilesFailed(context, 'Delete');
          } else {
            SlideSnackBar.show(
              context,
              message: 'Deleted $what',
              behavior: SnackBarBehavior.floating,
            );
          }
          onChanged();
        },
      ),
      ListTile(
        leading: const Icon(Icons.info_outline),
        title: const Text('Properties'),
        onTap: () async {
          Navigator.pop(ctx);
          await Future<void>.delayed(const Duration(milliseconds: 160));
          if (!context.mounted) return;
          if (single && direct.length == 1) {
            showProperties(context, direct.first);
            return;
          }
          showAppSheet<void>(
            context: context,
            children: (c) => [
              const ListTile(title: Text('Properties')),
              if (single) ListTile(title: const Text('Path'), subtitle: Text(firstPath)),
              if (folders.isNotEmpty) ListTile(title: const Text('Folders'), subtitle: Text('${folders.length}')),
              if (files.isNotEmpty) ListTile(title: const Text('Other files'), subtitle: Text('${files.length}')),
              ListTile(title: const Text('Videos'), subtitle: Text('${all.length}')),
              ListTile(title: const Text('Total size'), subtitle: Text(formatBytes(size))),
            ],
          );
        },
      ),
    ],
  );
}
Future<void> showProperties(BuildContext context, VideoItem item) async {
  final isContent = item.path.startsWith('content:');
  final file = File(item.path);
  final exists = isContent || file.existsSync();
  final stat = (!isContent && file.existsSync()) ? await file.stat() : null;
  var size = item.size;
  if (!isContent && file.existsSync()) {
    try {
      final n = file.lengthSync();
      if (n > 0) size = n;
    } catch (_) {}
  }
  if (size <= 0) size = await AndroidBridge.fileSize(item.path);
  final info = await AndroidBridge.mediaInfo(item.path);
  if (!context.mounted) return;
  final infoSize = (info?['size'] as num?)?.toInt();
  if (infoSize != null && infoSize > 0) size = infoSize;
  final fps = (info?['fps'] as num?)?.toDouble() ?? item.fps;
  final bitrate = (info?['bitrate'] as num?)?.toInt() ?? item.bitrate;
  final frames = (info?['frameCount'] as num?)?.toInt() ?? item.frameCount;
  final width = (info?['width'] as num?)?.toInt() ?? item.width;
  final height = (info?['height'] as num?)?.toInt() ?? item.height;
  final durationMs = (info?['durationMs'] as num?)?.toInt();
  final displayName = (info?['displayName'] as String?)?.trim();
  final title = (displayName != null && displayName.isNotEmpty) ? displayName : item.title;
  String fpsLabel;
  if (fps == null || fps <= 0) {
    fpsLabel = '-';
  } else if ((fps - fps.round()).abs() < 0.05) {
    fpsLabel = '${fps.round()} fps';
  } else {
    fpsLabel = '${fps.toStringAsFixed(2)} fps';
  }
  final mime = item.mime ?? (info?['mime'] as String?) ?? (isContent ? 'video/*' : 'video/${item.extension}');
  final container = item.extension.isNotEmpty
      ? item.extension.toUpperCase()
      : (mime.contains('/') ? mime.split('/').last.toUpperCase() : '-');
  final rows = <(String, String)>[
    ('Name', title),
    ('Path', item.path),
    ('Folder', isContent ? 'Opened from another app' : item.folder),
    ('Size', size > 0 ? '${formatBytes(size)}  ($size bytes)' : '-'),
    ('Duration', durationMs != null && durationMs > 0 ? formatDuration(Duration(milliseconds: durationMs)) : formatDuration(item.duration)),
    ('Resolution', width > 0 && height > 0 ? '$width×$height' : item.resolutionLabel),
    ('Width', width > 0 ? '$width px' : '-'),
    ('Height', height > 0 ? '$height px' : '-'),
    ('Frame rate', fpsLabel),
    ('Frame count', frames != null && frames > 0 ? '$frames' : '-'),
    ('Bitrate', bitrate != null && bitrate > 0 ? '${(bitrate / 1000).toStringAsFixed(0)} kbps' : '-'),
    ('Aspect', width > 0 && height > 0 ? (width / height).toStringAsFixed(4) : '-'),
    ('Container', container),
    ('MIME', mime),
    ('Created', item.created != null ? DateFormat.yMMMMd().add_Hms().format(item.created!) : '-'),
    ('Modified', DateFormat.yMMMMd().add_Hms().format(stat?.modified ?? item.modified)),
    ('Accessed', stat != null ? DateFormat.yMMMMd().add_Hms().format(stat.accessed) : '-'),
    ('Changed', stat != null ? DateFormat.yMMMMd().add_Hms().format(stat.changed) : '-'),
    ('Exists', exists ? 'Yes' : 'Missing'),
    ('Readable', exists ? 'Yes' : 'No'),
    ('Bookmarked', item.bookmarked ? 'Yes' : 'No'),
    ('App', '${AboutInfo.name} v${AboutInfo.displayVersionWithCode}'),
    ('Build', AboutInfo.channelName),
    ('Resume', '${(item.progress * 100).toStringAsFixed(1)}%'),
    ('Storage', isContent
        ? 'Content provider (shared)'
        : item.path.contains('usb')
            ? 'USB / OTG'
            : item.path.contains('sdcard') || item.path.contains('/storage/') && !item.path.contains('emulated')
                ? 'SD card / volume'
                : 'Internal'),
  ];
  await showAppSheet<void>(
    context: context,
    children: (ctx) => [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 8, 8),
        child: Row(
          children: [
            const Expanded(child: Text('Properties', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600))),
            IconButton(onPressed: () => Navigator.pop(ctx), icon: const Icon(Icons.close)),
          ],
        ),
      ),
      for (var i = 0; i < rows.length; i++) ...[
        if (i > 0) const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: 110, child: Text(rows[i].$1, style: TextStyle(color: Theme.of(ctx).colorScheme.onSurfaceVariant))),
              Expanded(child: SelectableText(rows[i].$2, style: const TextStyle(fontWeight: FontWeight.w500))),
            ],
          ),
        ),
      ],
    ],
  );
}

Future<bool> confirm(BuildContext context, String title, String body) async {
  final scheme = Theme.of(context).colorScheme;
  final v = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: scheme.error, foregroundColor: scheme.onError),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Delete'),
        ),
      ],
    ),
  );
  return v ?? false;
}

/// The one place that tells the user a file name is too long.
/// With a [fieldError] (a text field on screen) the message is shown under that field;
/// without one it is shown in a snackbar.
void notifyNameTooLong(BuildContext context, {ValueNotifier<String?>? fieldError}) {
  if (fieldError != null) {
    fieldError.value = nameTooLongMessage;
    return;
  }
  SlideSnackBar.show(context, message: nameTooLongMessage);
}

/// Rejects any edit that would push the text over [maxBytes] UTF-8 bytes and calls [onTooLong].
class _MaxBytesFormatter extends TextInputFormatter {
  _MaxBytesFormatter(this.maxBytes, this.onTooLong);
  final int maxBytes;
  final VoidCallback onTooLong;

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    if (utf8Bytes(newValue.text) <= maxBytes) return newValue;
    onTooLong();
    return oldValue;
  }
}

Future<String?> promptText(BuildContext context, String title, String initial, {String? error, int? maxBytes}) async {
  final c = TextEditingController(text: initial);
  // Message shown under the field (the byte limit notice). Cleared by the next accepted edit.
  final fieldError = ValueNotifier<String?>(null);
  var lastText = c.text;
  c.addListener(() {
    if (c.text == lastText) return;
    lastText = c.text;
    if (fieldError.value != null) fieldError.value = null;
  });
  try {
    return await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (ctx) {
        final insets = MediaQuery.viewInsetsOf(ctx);
        final pad = SystemBars.rawOf(context);
        void submit() {
          if (maxBytes != null && utf8Bytes(c.text) > maxBytes) {
            notifyNameTooLong(ctx, fieldError: fieldError);
            return;
          }
          Navigator.pop(ctx, c.text);
        }

        return Padding(
          padding: EdgeInsets.fromLTRB(20, 4, 20, 16 + insets.bottom + pad.bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
              const SizedBox(height: 12),
              ListenableBuilder(
                listenable: Listenable.merge([c, fieldError]),
                builder: (_, _) => TextField(
                  controller: c,
                  autofocus: true,
                  textInputAction: TextInputAction.done,
                  decoration: InputDecoration(
                    border: const OutlineInputBorder(),
                    errorText: fieldError.value ?? error,
                    errorMaxLines: 3,
                    counterText: maxBytes == null ? null : '${utf8Bytes(c.text)}/$maxBytes bytes',
                  ),
                  inputFormatters: [
                    if (maxBytes != null)
                      _MaxBytesFormatter(maxBytes, () => notifyNameTooLong(ctx, fieldError: fieldError)),
                  ],
                  onSubmitted: (_) => submit(),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
                  const SizedBox(width: 8),
                  FilledButton(onPressed: submit, child: const Text('Save')),
                ],
              ),
            ],
          ),
        );
      },
    );
  } finally {
    c.dispose();
  }
}

Future<String?> promptRename(BuildContext context, String path, {bool isDir = false}) async {
  final current = pth.basename(path);
  final dir = pth.dirname(path);
  var initial = current;
  String? error;
  while (true) {
    final input = await promptText(context, 'Rename', initial, error: error, maxBytes: maxNameBytes);
    if (input == null) return null;
    final name = input.trim();
    if (name == current) return null;
    error = renameError(name, current, isDir: isDir);
    if (error == null) {
      final target = pth.join(dir, name);
      if (File(target).existsSync() || Directory(target).existsSync()) {
        final keepName = keepBothName(dir, name, isDir: isDir);
        final choice = await askConflictDialog(context, name, canKeepBoth: keepName != null);
        if (!context.mounted) return null;
        switch (choice.action) {
          case ConflictAction.cancel:
          case ConflictAction.skip:
            return null;
          case ConflictAction.replace:
            try {
              if (FileSystemEntity.isDirectorySync(target)) {
                Directory(target).deleteSync(recursive: true);
              } else {
                File(target).deleteSync();
              }
            } catch (_) {
              return null;
            }
            return name;
          case ConflictAction.keepBoth:
            return keepName;
        }
      }
    }
    if (error == null) return name;
    initial = name;
    if (!context.mounted) return null;
  }
}

class ChipScroller extends StatelessWidget {
  const ChipScroller({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 48,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: children.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (_, i) => children[i],
      ),
    );
  }
}

Future<void> openPage(BuildContext context, String route, Widget Function() fallback) async {
  if (await AndroidBridge.openRoute(route)) return;
  if (!context.mounted) return;
  await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => fallback()));
}


class SplitSwitchTile extends StatelessWidget {
  const SplitSwitchTile({
    super.key,
    required this.icon,
    required this.title,
    required this.description,
    required this.value,
    required this.onOpen,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String description;
  final bool value;
  final VoidCallback onOpen;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: InkWell(
              onTap: onOpen,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(icon, color: scheme.onSurface),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title, style: theme.textTheme.bodyLarge?.copyWith(color: scheme.onSurface)),
                          const SizedBox(height: 4),
                          Text(description, style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          VerticalDivider(width: 1, thickness: 1, indent: 14, endIndent: 14, color: scheme.outlineVariant),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Center(child: Switch(value: value, onChanged: onChanged)),
          ),
        ],
      ),
    );
  }
}
