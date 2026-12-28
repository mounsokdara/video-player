import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import 'package:video_player_app/core/skeleton.dart';
import 'package:video_player_app/core/slide_snackbar.dart';
import 'package:video_player_app/native/android_bridge.dart';
import 'package:video_player_app/core/crash.dart';
import 'package:video_player_app/core/insets.dart';
import 'package:video_player_app/library/delete_progress.dart';
import 'package:video_player_app/library/entry.dart';
import 'package:video_player_app/library/library.dart';
import 'package:video_player_app/library/paste_dialog.dart';
import 'package:video_player_app/main.dart';
import 'package:video_player_app/mini/mini_player.dart';
import 'package:video_player_app/core/models.dart';
import 'package:video_player_app/player/player_dock.dart';
import 'package:video_player_app/playback/session.dart';
import 'package:video_player_app/settings/settings_ui.dart';
import 'package:video_player_app/core/widgets.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.onSettingsChanged});
  final VoidCallback onSettingsChanged;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  final _snackHost = GlobalKey();
  final _rebuild = ValueNotifier<int>(0);

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    _rebuild.value++;
  }

  int tab = 0;

  int _tabDir = 1;
  bool loading = true;
  String? error;
  bool selecting = false;
  final selected = <String>{};
  LayoutMode layout = LayoutMode.list;
  SortBy sort = SortBy.date;
  bool sortDesc = true;
  String query = '';
  bool searching = false;
  final searchCtrl = TextEditingController();
  String filter = 'all';
  Timer? refreshTimer;
  Timer? libraryDebounce;
  StreamSubscription<Map<String, dynamic>>? events;

  String? folderPath;
  final folderTrail = <String>[];
  bool _miniPlaying = false;
  int _openGen = 0;
  int _dockSerial = 0;
  PlayerDockRequest? _dock;
  final GlobalKey _navKey = GlobalKey();
  final GlobalKey _railKey = GlobalKey();
  double _navH = 0;
  Size? _lastMetricsSize;
  double _railW = 0;
  String? _lastOpenPath;
  DateTime _lastOpenAt = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _boot();
    events = AndroidBridge.events().listen(_onEvent);
    refreshTimer = Timer.periodic(const Duration(seconds: 90), (_) {
      if (!mounted || !appSettings.autoRefresh) return;
      _refresh();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _consumePending());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    refreshTimer?.cancel();
    libraryDebounce?.cancel();
    events?.cancel();
    PlaybackSession.onMutated = null;
    try {
      PlaybackSession.controller?.removeListener(_onSessionTick);
    } catch (_) {}
    searchCtrl.dispose();
    _rebuild.dispose();
    super.dispose();
  }

  Future<void> _consumePending() async {
    final pending = await AndroidBridge.pendingOpen();
    if (pending != null && mounted) {
      await _openPath(pending['path']!, displayName: pending['name']);
    }
  }

  void _onEvent(Map<String, dynamic> e) {
    final type = e['type'] as String? ?? '';
    if (type == 'transfer') {
      final action = e['action'] as String? ?? '';
      if (action == 'reveal') {
        revealTransferUi();
      } else if (action == 'cancel') {
        cancelActiveTransfer();
      }
      return;
    }
    if (type == 'open') {
      final path = e['path'] as String?;
      final name = e['name'] as String?;
      if (path != null) _openPath(path, displayName: name);
    } else if (type == 'media') {
      final action = e['action'] as String? ?? '';
      if (action == 'refresh') {
        _onLibraryChanged();
        return;
      }
      if (!PlaybackSession.active) return;
      final c = PlaybackSession.controller;
      switch (action) {
        case 'play':
          if (PlaybackSession.away && !appSettings.backgroundPlay) break;
          unawaited(AndroidBridge.requestAudioFocus());
          c?.setVolume(1);
          unawaited(AndroidBridge.setStereoVolume(appSettings.audioBalanceLeft, appSettings.audioBalanceRight));
          unawaited(c?.play() ?? Future<void>.value());
        case 'pause':
          c?.pause();
        case 'duck':
          c?.setVolume(0.2);
        case 'unduck':
          c?.setVolume(1);
          unawaited(AndroidBridge.setStereoVolume(appSettings.audioBalanceLeft, appSettings.audioBalanceRight));
        case 'next':
          unawaited(PlaybackSession.skip(1));
        case 'prev':
          unawaited(PlaybackSession.skip(-1));
        case 'seek':
          final ms = e['positionMs'];
          if (ms is num) unawaited(c?.seekTo(Duration(milliseconds: ms.round())) ?? Future<void>.value());
      }
      if (mounted) setState(() {});
    }
  }

  void _onLibraryChanged() {
    if (!mounted || !appSettings.autoRefresh) return;
    libraryDebounce?.cancel();
    libraryDebounce = Timer(const Duration(milliseconds: 700), () {
      if (!mounted || !appSettings.autoRefresh) return;
      unawaited(_refresh());
    });
  }

  bool _busy = false;

  Future<void> _boot({bool spinner = true}) async {
    if (_busy) return;
    _busy = true;
    if (spinner && library.videos.isEmpty && mounted) {
      setState(() {
        loading = true;
        error = null;
      });
    }
    try {
      await library.requestPermissions();
      if (appSettings.scanOnStart || appSettings.autoRefresh || !spinner) {
        await library.scan();
      }
    } catch (e, s) {
      error = '$e';
      CrashLog.record('LIBRARY', '$e', s);
      if (mounted) showAllFilesFailed(context, 'Read');
    }
    _busy = false;
    if (mounted) setState(() => loading = false);
  }

  void _notifyNoVideos() {
    if (!mounted || library.videos.isNotEmpty) return;
    if (!(library.allFiles || library.permissionReady)) return;
    SlideSnackBar.show(context, message: 'No video found during scan', behavior: SnackBarBehavior.floating);
  }

  Future<void> _refresh({bool notify = false}) async {
    if (_busy) return;
    _busy = true;
    libraryScanning.value = true;
    try {
      await library.scan();
    } catch (e, s) {
      CrashLog.record('LIBRARY', '$e', s);
    }
    libraryScanning.value = false;
    _busy = false;
    if (mounted) setState(() {});
    if (notify) _notifyNoVideos();
  }

  Future<void> _refreshPull() => _refresh(notify: true);

  List<VideoItem> get visible => library.sorted(sort, desc: sortDesc, query: query, filter: filter);

  List<String> get tabs => appSettings.visibleTabs;

  int get safeTab {
    if (tabs.isEmpty) return 0;
    return tab.clamp(0, tabs.length - 1);
  }

  Future<void> _open(VideoItem item, {List<VideoItem>? playlist}) async {
    final now = DateTime.now();
    if (_lastOpenPath == item.path && now.difference(_lastOpenAt) < const Duration(milliseconds: 900)) {
      return;
    }
    _lastOpenPath = item.path;
    _lastOpenAt = now;
    final isRemoteOrContent = item.path.startsWith('content:') ||
        item.path.startsWith('http:') ||
        item.path.startsWith('https:') ||
        item.path.startsWith('android.resource:');
    if (!isRemoteOrContent && !File(item.path).existsSync()) {
      library.forgetMissing(item.path);
      if (mounted) {
        setState(() {});
        SlideSnackBar.show(context, message: 'File not found. It was moved, renamed or deleted', behavior: SnackBarBehavior.floating);
      }
      return;
    }
    final docked = _dock != null &&
        PlaybackSession.controller != null &&
        PlaybackSession.controller!.hasPlayer &&
        PlaybackSession.item?.path == item.path;
    if (docked && PlaybackSession.dockExpand != null) {
      PlaybackSession.dockExpand!();
      return;
    }
    final gen = ++_openGen;
    await CrashLog.breadcrumb('Play ${item.path}');
    if (!mounted) return;
    final nav = Navigator.of(context);
    final reuse = PlaybackSession.controller != null &&
        PlaybackSession.controller!.hasPlayer &&
        PlaybackSession.item?.path == item.path;

    PlaybackSession.replacing = true;
    try {
      if (nav.canPop()) nav.popUntil((r) => r.isFirst);
      if (_dock != null) setState(() => _dock = null);
      await WidgetsBinding.instance.endOfFrame;
    } finally {
      PlaybackSession.replacing = false;
    }
    if (!mounted || gen != _openGen) return;
    if (!reuse) await PlaybackSession.stop();
    if (!mounted || gen != _openGen) return;

    var list = playlist ?? visible;
    var i = list.indexWhere((v) => v.id == item.id);
    if (i < 0) {
      list = [item, ...list];
      i = 0;
    }
    setState(() {
      _dock = PlayerDockRequest(playlist: list, index: i, serial: ++_dockSerial);
    });
    _bindSession();
  }

  void _bindSession() {
    try {
      PlaybackSession.controller?.removeListener(_onSessionTick);
    } catch (_) {}
    PlaybackSession.controller?.addListener(_onSessionTick);
    PlaybackSession.onMutated = () {
      if (!mounted) return;
      try {
        PlaybackSession.controller?.removeListener(_onSessionTick);
      } catch (_) {}
      PlaybackSession.controller?.addListener(_onSessionTick);
      _miniPlaying = PlaybackSession.controller?.value.isPlaying ?? false;
      setState(() {});
    };
    _miniPlaying = PlaybackSession.controller?.value.isPlaying ?? false;
  }

  @override
  void didChangeMetrics() {
    // A rotation (including flipping to the reversed landscape, where the
    // system bar's own inset can differ from plain landscape) can land a new
    // orientation on a screen height/width that _navH/_railW were never
    // measured against. Drop the stale measurements so the reserved space
    // falls back to the theoretical size for one frame instead of carrying
    // over a gap sized for the orientation we just left.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final size = MediaQuery.sizeOf(context);
      if (_lastMetricsSize != null && _lastMetricsSize != size && (_navH > 0 || _railW > 0)) {
        setState(() {
          _navH = 0;
          _railW = 0;
        });
      }
      _lastMetricsSize = size;
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      unawaited(PlaybackSession.onAway());
    } else if (state == AppLifecycleState.resumed) {
      unawaited(PlaybackSession.onBack());
      unawaited(appSettings.load().then((_) {
        if (mounted) setState(() {});
      }));
      unawaited(() async {
        final had = library.allFiles;
        library.allFiles = await AndroidBridge.hasAllFilesAccess();
        if (library.allFiles && !had && mounted) await _boot(spinner: false);
      }());
    }
  }

  void _onSessionTick() {
    final p = PlaybackSession.controller?.value.isPlaying ?? false;
    if (p != _miniPlaying && mounted) {
      _miniPlaying = p;
      setState(() {});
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
      return;
    }
    VideoItem? item;
    for (final v in library.videos) {
      if (v.path == path) item = v;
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
    if (item == null && fileBytes <= 0) fileBytes = await AndroidBridge.fileSize(path);
    item ??= VideoItem(
      id: path,
      path: path,
      title: title,
      folder: content ? 'Imported' : p.dirname(path),
      size: fileBytes,
      modified: DateTime.now(),
    );
    if (library.videos.every((v) => v.path != path)) {
      library.videos.add(item);
    }
    await _open(item, playlist: [item, ...visible.where((v) => v.path != path)]);
  }

  void _toggleSelect(VideoItem item) {
    setState(() {
      selecting = true;
      if (selected.contains(item.id)) {
        selected.remove(item.id);
      } else {
        selected.add(item.id);
      }
    });
  }

  void _toggleMasterVisible() {
    _toggleMaster(visible.map((v) => v.id));
  }

  void _toggleFolder(String folderPath) {
    final ids = library.videos
        .where((v) => v.folder == folderPath || v.path.startsWith('$folderPath/'))
        .map((v) => v.id)
        .toList();
    setState(() {
      selecting = true;
      if (selected.contains(folderPath)) {
        selected.remove(folderPath);
        selected.removeAll(ids);
      } else {
        selected.add(folderPath);
        selected.addAll(ids);
      }
    });
  }

  void _toggleMasterFolder() {
    final path = folderPath;
    if (path == null) {
      _toggleMaster(library.videos.map((v) => v.id));
      return;
    }
    final listed = library.listDir(path);
    final ids = <String>[
      ...listed.whereType<Directory>().map((e) => e.path),
      ...listed.whereType<File>().where((e) => looksLikeVideo(e.path)).map((e) {
        for (final v in library.videos) {
          if (v.path == e.path) return v.id;
        }
        return e.path;
      }),
    ];
    _toggleMaster(ids);
  }

  void _toggleMaster(Iterable<String> ids) {
    final list = ids.toList();
    setState(() {
      selecting = true;
      final allOn = list.isNotEmpty && list.every(selected.contains);
      selected.clear();
      if (!allOn) selected.addAll(list);
    });
  }

  Future<void> _deleteSelected() async {
    final folders = selected.where(FileSystemEntity.isDirectorySync).toList();
    final items = library.videos
        .where((v) => selected.contains(v.id) && !folders.any((f) => v.path.startsWith('$f/')))
        .toList();
    final loose = selected
        .where((id) => FileSystemEntity.isFileSync(id) && library.videos.every((v) => v.id != id) && !folders.any((f) => id.startsWith('$f/')))
        .toList();
    if (items.isEmpty && folders.isEmpty && loose.isEmpty) return;
    final fileCount = items.length + loose.length;
    final what = [
      if (folders.isNotEmpty) '${folders.length} folder${folders.length == 1 ? '' : 's'}',
      if (fileCount > 0) '$fileCount ${loose.isEmpty ? 'video' : 'file'}${fileCount == 1 ? '' : 's'}',
    ].join(' and ');
    final ok = !appSettings.confirmDelete ||
        await confirm(
          context,
          'Delete $what?',
          folders.isEmpty ? 'This cannot be undone.' : 'Folders are deleted with everything inside them. This cannot be undone.',
        );
    if (ok != true || !mounted) return;
    final guard = await guardRootDelete(context, paths: [...folders, ...loose], videos: items);
    if (guard == null || !mounted) return;
    final done = await deleteWithProgress(context, paths: guard.paths, videos: guard.videos);
    if (!done && mounted) {
      showAllFilesFailed(context, 'Delete');
    } else if (mounted) {
      SlideSnackBar.show(
        context,
        message: 'Deleted $what',
        behavior: SnackBarBehavior.floating,
      );
    }
    setState(() {
      selected.clear();
      selecting = false;
    });
  }

  Future<void> _shareSelected() async {
    final items = library.videos.where((v) => selected.contains(v.id)).toList();
    if (items.isEmpty) return;
    final ok = await AndroidBridge.sharePaths(items.map((e) => e.path).toList());
    if (!ok && mounted) {
      SlideSnackBar.show(context, message: 'Could not share', behavior: SnackBarBehavior.floating);
    }
  }

  List<VideoItem> _selectedVideos() {
    final out = <VideoItem>[];
    for (final id in selected) {
      if (FileSystemEntity.isDirectorySync(id)) continue;
      VideoItem? found;
      for (final v in library.videos) {
        if (v.id == id || v.path == id) found = v;
      }
      found ??= VideoItem(
        id: id,
        path: id,
        title: p.basename(id),
        folder: p.dirname(id),
        size: File(id).existsSync() ? File(id).lengthSync() : 0,
        modified: DateTime.now(),
      );
      out.add(found);
    }
    return out;
  }

  Future<void> _holdVideo(VideoItem item, {required bool folderActions}) async {
    if (selecting) {
      if (!selected.contains(item.id)) _toggleSelect(item);
      await _openSelectionMenu(folderActions: folderActions);
      return;
    }
    await showItemsMenu(
      context,
      items: [item],
      folderActions: folderActions,
      allowRename: true,
      onChanged: () { if (mounted) setState(() {}); },
      onPlay: (items) => _open(items.first, playlist: items),
    );
  }

  Future<void> _openSelectionMenu({required bool folderActions}) async {
    final folders = selected.where(FileSystemEntity.isDirectorySync).toList();
    final items = _selectedVideos();
    if (items.isEmpty && folders.isEmpty) return;
    await showItemsMenu(
      context,
      items: items,
      folders: folders,
      onDeleteAll: folders.isEmpty ? null : _deleteSelected,
      folderActions: folderActions,
      allowRename: true,
      fromSelection: true,
      onDone: () {
        if (!mounted) return;
        setState(() {
          selecting = false;
          selected.clear();
        });
      },
      onChanged: () {
        if (!mounted) return;
        setState(() {
          selected.removeWhere((id) => !FileSystemEntity.isDirectorySync(id) && library.videos.every((v) => v.id != id && v.path != id));
          if (selected.isEmpty) selecting = false;
        });
      },
      onPlay: (items) {
        setState(() {
          selecting = false;
          selected.clear();
        });
        unawaited(_open(items.first, playlist: items));
      },
    );
  }

  void _openHiddenTab(String id) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ValueListenableBuilder<int>(
        valueListenable: _rebuild,
        builder: (_, __, ___) => Scaffold(
          body: _pageFor(id, pushed: true),
          floatingActionButton: id == 'folders' ? _pasteFab(forceFolders: true) : null,
        ),
      ),
    ));
  }

  Future<void> _paste(String dir) async {
    if (!await library.requireAllFilesForOperation()) {
      if (mounted) showAllFilesFailed(context, 'Paste');
      return;
    }
    if (!mounted) return;
    final res = await pasteWithProgress(context, dir);
    library.clearClipboard();
    if (!mounted) return;
    setState(() {});
    if (res.cancelled) {
      SlideSnackBar.show(context, message: 'Cancelled. Partly copied files were removed.', behavior: SnackBarBehavior.floating, duration: const Duration(seconds: 3));
    } else if (res.blocked > 0) {
      SlideSnackBar.show(
        context,
        message: 'Not pasted: a folder cannot go into itself',
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 4),
      );
    } else if (res.clashed > 0) {
      SlideSnackBar.show(
        context,
        message: 'Some items were not pasted: a file and a folder have the same name',
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 4),
      );
    } else if (res.failed > 0) {
      await showAccessFailed(context, 'Paste', res.failedPath ?? dir);
    }
  }

  Widget? _pasteFab({bool forceFolders = false}) {
    final onFolders = forceFolders || (tabs.isNotEmpty && tabs[safeTab] == 'folders');
    if (!onFolders || !library.hasClipboard) return null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        FloatingActionButton.small(
          heroTag: null,
          tooltip: 'Clear clipboard',
          onPressed: () {
            library.clearClipboard();
            setState(() {});
          },
          child: const Icon(Icons.close),
        ),
        if (folderPath != null) ...[
          const SizedBox(height: 12),
          FloatingActionButton(
            heroTag: null,
            onPressed: () {
              final dir = folderPath;
              if (dir != null) _paste(dir);
            },
            tooltip: library.clipCut ? 'Move here' : 'Paste',
            child: Icon(library.clipCut ? Icons.drive_file_move_outline : Icons.content_paste),
          ),
        ],
      ],
    );
  }

  List<PopupMenuEntry<String>> _overflowItems({bool includeSelect = false, String? current}) {
    final hidden = appSettings.hiddenTabs;
    return [
      const PopupMenuItem(value: 'eq', child: Text('Equalizer')),
      const PopupMenuItem(value: 'refresh', child: Text('Refresh')),
      if (includeSelect) const PopupMenuItem(value: 'select', child: Text('Select')),
      const PopupMenuItem(value: 'crash', child: Text('Crash report')),
      for (final id in hidden)
        if (id != current) PopupMenuItem(value: 'tab:$id', child: Text(AppSettings.tabLabels[id] ?? id)),
    ];
  }

  Future<void> _onOverflow(String v) async {
    if (v == 'eq') {
      try {
        await CrashLog.breadcrumb('Open equalizer');
        if (!context.mounted) return;
        await openPage(context, '/equalizer', () => const EqualizerPage());
      } catch (e, s) {
        CrashLog.record('EQ', '$e', s);
      }
    } else if (v == 'refresh') {
      await LibraryRefresh.pullDown();
    } else if (v == 'select') {
      setState(() => selecting = true);
    } else if (v == 'crash') {
      await CrashLog.show();
    } else if (v.startsWith('tab:')) {
      _openHiddenTab(v.substring(4));
    }
  }

  Widget _pageFor(String id, {bool pushed = false}) {
      switch (id) {
        case 'folders':
          return PopScope(
            canPop: folderPath == null,
            onPopInvokedWithResult: (didPop, _) {
              if (didPop) return;
              if (PlaybackSession.dockFull) return;
              if (folderTrail.length <= 1) {
                setState(() {
                  folderPath = null;
                  folderTrail.clear();
                });
              } else {
                final next = List<String>.from(folderTrail)..removeLast();
                setState(() {
                  folderPath = next.last;
                  folderTrail
                    ..clear()
                    ..addAll(next);
                });
              }
            },
            child: FoldersHub(
              loading: loading,
              folderPath: folderPath,
              folderTrail: folderTrail,
              onPath: (path, trail) => setState(() {
                folderPath = path;
                folderTrail
                  ..clear()
                  ..addAll(trail);
              }),
              onOpen: _open,
              onToggleSelect: _toggleSelect,
              onHoldVideo: (item) => _holdVideo(item, folderActions: true),
          onSelectionHold: () => _openSelectionMenu(folderActions: true),
              selecting: selecting,
              selected: selected,
              onSelectMode: () => setState(() => selecting = true),
              onToggleMaster: _toggleMasterFolder,
              onToggleFolder: _toggleFolder,
              onPasteTo: _paste,
              onClearSelect: () => setState(() {
                selecting = false;
                selected.clear();
              }),
              onShareSelected: _shareSelected,
              onDeleteSelected: _deleteSelected,
              overflow: _overflowItems(includeSelect: false, current: pushed ? 'folders' : null),
              onOverflow: _onOverflow,
              onRefresh: _refreshPull,
              onAutoRefresh: () => _refresh(),
            ),
          );
        case 'settings':
          return MoreHub(onChanged: widget.onSettingsChanged);
        default:
          return VideosHub(
            loading: loading,
            layout: layout,
            sort: sort,
            sortDesc: sortDesc,
            query: query,
            searching: searching,
            searchCtrl: searchCtrl,
            selecting: selecting,
            selected: selected,
            items: visible,
            onSearch: (_) {
              Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => SearchPage(onOpen: _open),
              ));
            },
            onQuery: (v) => setState(() => query = v),
            onLayout: (v) => setState(() => layout = v),
            onSort: _sortSheet,
            onOpen: _open,
            onToggleSelect: _toggleSelect,
            onHold: (item) => _holdVideo(item, folderActions: false),
            onSelectionHold: () => _openSelectionMenu(folderActions: false),
            onShareSelected: _shareSelected,
            onDeleteSelected: _deleteSelected,
            onClearSelect: () => setState(() {
              selecting = false;
              selected.clear();
            }),
            onSelectMode: () => setState(() => selecting = true),
            onToggleMaster: _toggleMasterVisible,
            onRefresh: _refreshPull,
            overflow: _overflowItems(includeSelect: true, current: pushed ? 'videos' : null),
            onOverflow: _onOverflow,
            filter: filter,
            onFilter: (v) => setState(() => filter = v),
          );
      }
    }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final size = MediaQuery.sizeOf(context);
    final wide = size.width >= 840;
    final current = tabs.isEmpty ? 'videos' : tabs[safeTab];

    Widget pageFor(String id) => _pageFor(id);

    NavigationDestination dest(String id) {
      return switch (id) {
        'folders' => const NavigationDestination(icon: Icon(Icons.folder_outlined), selectedIcon: Icon(Icons.folder), label: 'Folders'),
        'settings' => const NavigationDestination(icon: Icon(Icons.more_horiz), selectedIcon: Icon(Icons.more_horiz), label: 'More'),
        _ => const NavigationDestination(icon: Icon(Icons.play_circle_outline), selectedIcon: Icon(Icons.play_circle), label: 'Videos'),
      };
    }

    NavigationRailDestination rail(String id) {
      return switch (id) {
        'folders' => const NavigationRailDestination(icon: Icon(Icons.folder_outlined), selectedIcon: Icon(Icons.folder), label: Text('Folders')),
        'settings' => const NavigationRailDestination(icon: Icon(Icons.more_horiz), selectedIcon: Icon(Icons.more_horiz), label: Text('More')),
        _ => const NavigationRailDestination(icon: Icon(Icons.play_circle_outline), selectedIcon: Icon(Icons.play_circle), label: Text('Videos')),
      };
    }

    final body = AnimatedSwitcher(
      duration: const Duration(milliseconds: 280),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      layoutBuilder: (cur, prev) => Stack(fit: StackFit.expand, children: [...prev, if (cur != null) cur]),
      transitionBuilder: (child, anim) {
        final incoming = child.key == ValueKey('tab-$current');
        final from = Offset((incoming ? _tabDir : -_tabDir) * 0.3, 0);
        return FadeTransition(
          opacity: anim,
          child: SlideTransition(
            position: Tween<Offset>(begin: from, end: Offset.zero).animate(anim),
            child: child,
          ),
        );
      },
      child: KeyedSubtree(key: ValueKey('tab-$current'), child: pageFor(current)),
    );
    final pad = SystemBars.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final onTop = ModalRoute.of(context)?.isCurrent ?? true;
    SystemBars.homeStrip = (!wide && tabs.length > 1) ? Theme.of(context).colorScheme.surfaceContainer : null;
    if (onTop && !PlaybackSession.dockFull) {
      SystemBars.setStrip(SystemBars.homeStrip);
      SystemBars.alwaysHide = false;
      SystemBars.apply(icons: dark ? Brightness.light : Brightness.dark, contrast: true, hide: false);
    }

    Widget shell(Widget child) => child;

    final navBarH = _navH > 0 ? _navH - pad.bottom : (NavigationBarTheme.of(context).height ?? 80.0);
    final navBottom = !wide && tabs.length > 1 ? navBarH + pad.bottom : pad.bottom;
    final railW = _railW > 0 ? _railW : 0.0;
    final leftForMini = wide ? railW : pad.left;
    Widget withDock(Widget page) {
      if (_dock == null) return page;
      return Stack(
        clipBehavior: Clip.hardEdge,
        children: [
          Positioned.fill(child: page),
          Positioned.fill(
            child: Offstage(
              offstage: !onTop && !PlaybackSession.dockFull,
              child: IgnorePointer(
                ignoring: !onTop && !PlaybackSession.dockFull,
                child: MiniPlayerOverlay(
                  key: ValueKey('dock-${_dock!.serial}'),
                  pad: pad,
                  bottomInset: navBottom,
                  leftInset: leftForMini,
                  rightInset: pad.right,
                  navClipBottom: !wide && tabs.length > 1 ? navBottom : 0.0,
                  navClipLeft: leftForMini,
                  navClipRight: pad.right,
                  request: _dock!,
                  onChanged: () {
                    if (mounted) setState(() {});
                  },
                  onGone: () {
                    if (mounted) setState(() => _dock = null);
                  },
                ),
              ),
            ),
          ),
        ],
      );
    }

    if (wide) {
      _measureRail();
      return withDock(Scaffold(
        body: SlideSnackBarHost(
          key: _snackHost,
          child: Padding(
            padding: EdgeInsets.only(right: pad.right),
            child: Row(
              children: [
                NavigationRail(
                  key: _railKey,
                  selectedIndex: safeTab,
                  onDestinationSelected: (i) => setState(() {
                    _tabDir = i >= safeTab ? 1 : -1;
                    tab = i;
                    selecting = false;
                    selected.clear();
                    searching = false;
                  }),
                  labelType: NavigationRailLabelType.all,
                  destinations: [for (final id in tabs) rail(id)],
                ),
                const VerticalDivider(width: 1),
                Expanded(child: shell(body)),
              ],
            ),
          ),
        ),
        floatingActionButton: _pasteFab(),
      ));
    }

    return withDock(Scaffold(
      body: SlideSnackBarHost(
        key: _snackHost,
        child: Padding(
          padding: EdgeInsets.only(left: pad.left, right: pad.right),
          child: shell(body),
        ),
      ),
      floatingActionButton: _pasteFab(),
      bottomNavigationBar: tabs.length <= 1
          ? null
          : _slideAway(NavigationBar(
              key: _navKey,
              selectedIndex: safeTab,
              onDestinationSelected: (i) => setState(() {
                _tabDir = i >= safeTab ? 1 : -1;
                tab = i;
                selecting = false;
                selected.clear();
                searching = false;
              }),
              destinations: [for (final id in tabs) dest(id)],
            )),
      backgroundColor: scheme.surface,
    ));
  }

  Widget _slideAway(Widget bar) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final h = _navKey.currentContext?.size?.height ?? 0;
      if (mounted && h > 0 && (h - _navH).abs() > 0.5) setState(() => _navH = h);
      final w = _railKey.currentContext?.size?.width ?? 0;
      if (mounted && w > 0 && (w - _railW).abs() > 0.5) setState(() => _railW = w);
    });
    return ValueListenableBuilder<double>(
      valueListenable: PlaybackSession.dockProgress,
      child: bar,
      builder: (context, v, child) {
        final h = _navH > 0 ? _navH : 80.0;
        return Transform.translate(offset: Offset(0, h * v), child: child);
      },
    );
  }

  void _measureRail() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final w = _railKey.currentContext?.size?.width ?? 0;
      if (mounted && w > 0 && (w - _railW).abs() > 0.5) setState(() => _railW = w);
    });
  }

  Future<void> _sortSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ListTile(title: Text('Sort by', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600))),
              for (final s in SortBy.values)
                RadioListTile<SortBy>(
                  value: s,
                  groupValue: sort,
                  title: Text(switch (s) {
                    SortBy.name => 'Name',
                    SortBy.date => 'Date',
                    SortBy.size => 'Size',
                    SortBy.duration => 'Duration',
                    SortBy.folder => 'Folder',
                  }),
                  onChanged: (v) {
                    setState(() => sort = v!);
                    Navigator.pop(ctx);
                  },
                ),
              SwitchListTile(
                title: const Text('Descending'),
                value: sortDesc,
                onChanged: (v) {
                  setState(() => sortDesc = v);
                  Navigator.pop(ctx);
                },
              ),
            ],
          ),
        );
      },
    );
  }
}

class VideosHub extends StatelessWidget {
  const VideosHub({
    super.key,
    required this.loading,
    required this.layout,
    required this.sort,
    required this.sortDesc,
    required this.query,
    required this.searching,
    required this.searchCtrl,
    required this.selecting,
    required this.selected,
    required this.items,
    required this.onSearch,
    required this.onQuery,
    required this.onLayout,
    required this.onSort,
    required this.onOpen,
    required this.onToggleSelect,
    required this.onHold,
    required this.onSelectionHold,
    required this.onShareSelected,
    required this.onDeleteSelected,
    required this.onClearSelect,
    required this.onSelectMode,
    required this.onToggleMaster,
    required this.onRefresh,
    required this.overflow,
    this.onOverflow,
    this.filter = 'all',
    this.onFilter,
  });

  final bool loading;
  final LayoutMode layout;
  final SortBy sort;
  final bool sortDesc;
  final String query;
  final bool searching;
  final TextEditingController searchCtrl;
  final bool selecting;
  final Set<String> selected;
  final List<VideoItem> items;
  final void Function(bool) onSearch;
  final void Function(String) onQuery;
  final void Function(LayoutMode) onLayout;
  final Future<void> Function() onSort;
  final Future<void> Function(VideoItem item, {List<VideoItem>? playlist}) onOpen;
  final void Function(VideoItem) onToggleSelect;
  final Future<void> Function(VideoItem) onHold;
  final Future<void> Function() onSelectionHold;
  final Future<void> Function() onShareSelected;
  final Future<void> Function() onDeleteSelected;
  final VoidCallback onClearSelect;
  final VoidCallback onSelectMode;
  final VoidCallback onToggleMaster;
  final Future<void> Function() onRefresh;
  final List<PopupMenuEntry<String>> overflow;
  final Future<void> Function(String)? onOverflow;
  final String filter;
  final void Function(String)? onFilter;

  SliverGridDelegate _gridDelegate(double width) {
    const gap = 12.0;
    if (width < 600) {
      return const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisSpacing: gap,
        crossAxisSpacing: gap,
        childAspectRatio: 0.82,
      );
    }
    final avail = width - 24;
    final cols = ((avail + gap) / (200 + gap)).floor().clamp(3, 8).toInt();
    final cardW = (avail - gap * (cols - 1)) / cols;
    return SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: cols,
      mainAxisSpacing: gap,
      crossAxisSpacing: gap,
      mainAxisExtent: cardW * 0.625 + 80,
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final pad = MediaQuery.viewPaddingOf(context);
    return LibraryRefresh(
      displacement: 40,
      edgeOffset: pad.top + kToolbarHeight,
      onRefresh: onRefresh,
      child: LayoutBuilder(
        builder: (context, box) => CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(parent: ClampingScrollPhysics()),
      slivers: [
          SliverAppBar(
            pinned: true,
            title: selecting
                ? GestureDetector(
                    onLongPress: onSelectionHold,
                    child: Text('${selected.length} selected'),
                  )
                : const Text('Videos'),
            actions: [
              if (selecting)
                IconButton(onPressed: onClearSelect, icon: const Icon(Icons.close), tooltip: 'Cancel')
              else ...[
                IconButton(onPressed: () => onSearch(true), icon: const Icon(Icons.search), tooltip: 'Search'),
                if (overflow.isNotEmpty)
                  PopupMenuButton<String>(
                    onSelected: (v) => onOverflow?.call(v),
                    itemBuilder: (_) => overflow,
                  ),
              ],
            ],
          ),
          if (library.videos.isNotEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 8, 8),
              child: LayoutBuilder(
                builder: (context, box) {
                  final inline = box.maxWidth >= 600;
                  final count = Text(
                    '${items.length} videos  ·  ${formatBytes(library.totalBytes)}',
                    style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
                  );
                  final actions = <Widget>[
                    if (selecting)
                      Checkbox(
                        value: items.isNotEmpty && items.every((v) => selected.contains(v.id)),
                        onChanged: items.isEmpty ? null : (_) => onToggleMaster(),
                      )
                    else ...[
                      IconButton(
                        tooltip: layout == LayoutMode.list ? 'Grid' : 'List',
                        onPressed: () => onLayout(layout == LayoutMode.list ? LayoutMode.grid : LayoutMode.list),
                        icon: Icon(layout == LayoutMode.list ? Icons.grid_view : Icons.view_list),
                      ),
                      IconButton(
                        tooltip: 'Sort',
                        onPressed: onSort,
                        icon: const Icon(Icons.sort),
                      ),
                    ],
                  ];
                  final chips = ChipScroller(
                    children: [
                      ChoiceChip(
                        label: const Text('All'),
                        selected: filter == 'all',
                        onSelected: (_) => onFilter?.call('all'),
                      ),
                      ChoiceChip(
                        label: const Text('Bookmarked'),
                        selected: filter == 'bookmarked',
                        onSelected: (_) => onFilter?.call('bookmarked'),
                      ),
                      ChoiceChip(
                        label: const Text('Pinned'),
                        selected: filter == 'pinned',
                        onSelected: (_) => onFilter?.call('pinned'),
                      ),
                    ],
                  );
                  if (inline) {
                    return Row(
                      children: [
                        count,
                        const SizedBox(width: 20),
                        Expanded(child: chips),
                        ...actions,
                      ],
                    );
                  }
                  return Column(
                    children: [
                      Row(children: [Expanded(child: count), ...actions]),
                      chips,
                    ],
                  );
                },
              ),
            ),
          ),
          ..._bodySlivers(context, box.maxWidth),
        ],
        ),
      ),
    );
  }

  List<Widget> _bodySlivers(BuildContext context, double width) {
    final scheme = Theme.of(context).colorScheme;
    final pad = MediaQuery.viewPaddingOf(context);
    if (loading) {
      return [
        if (layout == LayoutMode.list)
          SliverList.builder(
            key: const ValueKey('videos-loading'),
            itemCount: 8,
            itemBuilder: (_, _) => const VideoRowSkeleton(),
          )
        else
          SliverPadding(
            key: const ValueKey('videos-loading'),
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
            sliver: SliverGrid.builder(
              gridDelegate: _gridDelegate(width),
              itemCount: 8,
              itemBuilder: (_, _) => const VideoCardSkeleton(),
            ),
          ),
      ];
    }
    if (library.videos.isEmpty) {
      return [
        SliverFillRemaining(
          key: const ValueKey('empty-library-scroll'),
          hasScrollBody: false,
          child: _EmptyLibrary(key: const ValueKey('empty-library'), onRefresh: onRefresh),
        ),
      ];
    }
    if (items.isEmpty) {
      return [
        SliverFillRemaining(
          key: const ValueKey('no-matches-scroll'),
          hasScrollBody: false,
          child: Center(
            child: Text('No video found', style: TextStyle(color: scheme.onSurfaceVariant)),
          ),
        ),
      ];
    }
    if (layout == LayoutMode.list) {
      return [
        SliverPadding(
          key: const ValueKey('video-list'),
          padding: EdgeInsets.only(bottom: 24 + pad.bottom),
          sliver: SliverList.builder(
            itemCount: items.length,
            itemBuilder: (_, i) {
              final item = items[i];
              return VideoListTile(
                item: item,
                selected: selected.contains(item.id),
                selecting: selecting,
                onTap: () => selecting ? onToggleSelect(item) : onOpen(item),
                onLongPress: () => onHold(item),
              );
            },
          ),
        ),
      ];
    }
    return [
      SliverPadding(
        key: const ValueKey('video-grid'),
        padding: EdgeInsets.fromLTRB(12, 0, 12, 24 + pad.bottom),
        sliver: SliverGrid.builder(
          gridDelegate: _gridDelegate(width),
          itemCount: items.length,
          itemBuilder: (_, i) {
            final item = items[i];
            return VideoGridCard(
              item: item,
              selected: selected.contains(item.id),
              selecting: selecting,
              onTap: () => selecting ? onToggleSelect(item) : onOpen(item),
              onLongPress: () => onHold(item),
            );
          },
        ),
      ),
    ];
  }
}

final ValueNotifier<bool> libraryScanning = ValueNotifier<bool>(false);

class _EmptyLibrary extends StatelessWidget {
  const _EmptyLibrary({super.key, required this.onRefresh});
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    final granted = library.allFiles || library.permissionReady;
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.movie_filter_outlined, size: 56, color: scheme.outline),
              const SizedBox(height: 12),
              Text(
                granted ? 'No video found on your device' : 'Need storage access',
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(
                granted
                    ? 'Nothing playable turned up in internal storage, SD cards, or USB drives. Copy videos onto the device, then scan again.'
                    : 'Allow video access so the player can read internal storage, SD cards, and USB drives.',
                textAlign: TextAlign.center,
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 20),
              if (!granted)
                FilledButton(
                  onPressed: () async {
                    await library.ensureAllFiles();
                    await onRefresh();
                  },
                  child: const Text('Grant access'),
                )
              else
                ValueListenableBuilder<bool>(
                  valueListenable: libraryScanning,
                  builder: (context, scanning, _) => FilledButton(
                    onPressed: scanning ? null : onRefresh,
                    child: scanning
                        ? const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.4)),
                              SizedBox(width: 10),
                              Text('Scanning...'),
                            ],
                          )
                        : const Text('Scan again'),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class FoldersHub extends StatelessWidget {
  const FoldersHub({
    super.key,
    required this.loading,
    required this.folderPath,
    required this.folderTrail,
    required this.onPath,
    required this.onOpen,
    required this.onToggleSelect,
    required this.onHoldVideo,
    this.onSelectionHold,
    required this.selecting,
    this.selected = const {},
    this.onSelectMode,
    this.onToggleMaster,
    this.onToggleFolder,
    this.onPasteTo,
    this.onClearSelect,
    this.onShareSelected,
    this.onDeleteSelected,
    this.overflow = const [],
    this.onOverflow,
    required this.onRefresh,
    this.onAutoRefresh,
  });

  final bool loading;
  final String? folderPath;
  final List<String> folderTrail;
  final void Function(String? path, List<String> trail) onPath;
  final Future<void> Function(VideoItem item, {List<VideoItem>? playlist}) onOpen;
  final void Function(VideoItem) onToggleSelect;
  final Future<void> Function(VideoItem) onHoldVideo;
  final Future<void> Function()? onSelectionHold;
  final bool selecting;
  final Set<String> selected;
  final VoidCallback? onSelectMode;
  final VoidCallback? onToggleMaster;
  final void Function(String folderPath)? onToggleFolder;
  final Future<void> Function(String dir)? onPasteTo;
  final VoidCallback? onClearSelect;
  final Future<void> Function()? onShareSelected;
  final Future<void> Function()? onDeleteSelected;
  final List<PopupMenuEntry<String>> overflow;
  final Future<void> Function(String)? onOverflow;
  final Future<void> Function() onRefresh;

  final Future<void> Function()? onAutoRefresh;

  String _titleFor(String path) {
    if (path == appDataPath) return 'App data';
    for (final v in library.volumes) {
      if (v.path == path) return v.description;
    }
    final base = p.basename(path);
    return base.isEmpty ? path : base;
  }

  bool _folderOn(String folderPath) {
    return selected.contains(folderPath);
  }

  Widget? _pasteHere(String dir) {
    final paste = onPasteTo;
    if (paste == null || !library.hasClipboard) return null;
    return IconButton(
      tooltip: library.clipCut ? 'Move here' : 'Paste here',
      icon: Icon(library.clipCut ? Icons.drive_file_move_outline : Icons.content_paste),
      onPressed: () => paste(dir),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final pad = MediaQuery.viewPaddingOf(context);
    final roots = library.volumes;
    final path = folderPath;
    if (path == null) {
      return LibraryRefresh(
        displacement: 52,
        onRefresh: onRefresh,
        child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(parent: ClampingScrollPhysics()),
        slivers: [
          SliverAppBar(
            pinned: true,
            title: selecting
                ? GestureDetector(
                    onLongPress: onSelectionHold,
                    child: Text('${selected.length} selected'),
                  )
                : const Text('Folders'),
            actions: [
              if (selecting)
                IconButton(onPressed: onClearSelect, icon: const Icon(Icons.close), tooltip: 'Cancel')
              else ...[
                IconButton(
                  tooltip: 'Select',
                  onPressed: onSelectMode,
                  icon: const Icon(Icons.checklist),
                ),
                if (overflow.isNotEmpty)
                  PopupMenuButton<String>(
                    onSelected: (v) => onOverflow?.call(v),
                    itemBuilder: (_) => overflow,
                  ),
              ],
            ],
          ),
          if (loading)
            SliverList.builder(itemCount: 8, itemBuilder: (_, _) => const FolderRowSkeleton())
          else
            SliverPadding(
              padding: EdgeInsets.fromLTRB(16, 8, 16, 24 + pad.bottom + (library.hasClipboard ? 80 : 0)),
              sliver: SliverList.list(children: [
                if (roots.isEmpty)
                  ListTile(
                    leading: const Icon(Icons.sd_storage_outlined),
                    title: const Text('Internal storage'),
                    subtitle: const Text('Tap to browse'),
                    trailing: _pasteHere('/storage/emulated/0'),
                    onTap: () => onPath('/storage/emulated/0', ['/storage/emulated/0']),
                  ),
                for (final v in roots)
                  Card(
                    child: ListTile(
                      leading: Icon(v.isUsb ? Icons.usb : v.isSd ? Icons.sd_card : Icons.smartphone_outlined),
                      title: Text(v.description),
                      subtitle: Text(
                        [
                          v.path,
                          if (v.isUsb) 'USB',
                          if (v.isSd) 'SD card',
                          v.state,
                        ].join(' · '),
                      ),
                      trailing: _pasteHere(v.path),
                      onTap: () => onPath(v.path, [v.path]),
                    ),
                  ),
                if (appSettings.showAppData)
                  FutureBuilder<String?>(
                  future: appDataRoot,
                  builder: (context, snap) {
                    if (snap.connectionState == ConnectionState.waiting) return const FolderRowSkeleton();
                    final root = snap.data;
                    if (root == null) return const SizedBox.shrink();
                    return Card(
                      child: ListTile(
                        leading: const Icon(Icons.folder_special_outlined),
                        title: const Text('App data'),
                        subtitle: Text(root),
                        trailing: _pasteHere(root),
                        onTap: () => onPath(root, [root]),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 12),
                Text('Libraries', style: TextStyle(color: scheme.onSurfaceVariant, fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                for (final f in library.folders)
                  ListTile(
                    leading: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        onSelectMode?.call();
                        onToggleFolder?.call(f.path);
                      },
                      child: const SizedBox(width: 40, height: 40, child: Icon(Icons.folder_outlined)),
                    ),
                    title: Text(f.name),
                    subtitle: Text('${f.videoCount} videos · ${formatBytes(f.size)}'),
                    selected: selecting && _folderOn(f.path),
                    trailing: selecting
                        ? Checkbox(
                            value: _folderOn(f.path),
                            onChanged: (_) => onToggleFolder?.call(f.path),
                          )
                        : _pasteHere(f.path),
                    onLongPress: () async {
                      if (selecting) {
                        if (!_folderOn(f.path)) onToggleFolder?.call(f.path);
                        await onSelectionHold?.call();
                      } else {
                        await showItemsMenu(
                          context,
                          items: const [],
                          folders: [f.path],
                          onChanged: () => (onAutoRefresh ?? onRefresh)(),
                          onPlay: (list) => onOpen(list.first, playlist: list),
                        );
                      }
                    },
                    onTap: () => selecting ? onToggleFolder?.call(f.path) : onPath(f.path, [f.path]),
                  ),
              ]),
            ),
        ],
      ),
      );
    }

    final ents = library.listDir(path);
    final files = ents.whereType<File>().where((e) => looksLikeVideo(e.path)).toList();
    final fileIds = files.map((e) {
      for (final v in library.videos) {
        if (v.path == e.path) return v.id;
      }
      return e.path;
    }).toList();
    final dirIds = ents.whereType<Directory>().map((e) => e.path).toList();
    final masterIds = [...dirIds, ...fileIds];
    final allOn = masterIds.isNotEmpty && masterIds.every(selected.contains);
    return Column(
      children: [
        AppBar(
          automaticallyImplyLeading: false,
          title: selecting
              ? GestureDetector(
                  onLongPress: onSelectionHold,
                  child: Text('${selected.length} selected'),
                )
              : Text(_titleFor(path)),
          actions: [
            if (selecting)
              IconButton(onPressed: onClearSelect, icon: const Icon(Icons.close), tooltip: 'Cancel')
            else ...[
              IconButton(
                tooltip: 'Select',
                onPressed: onSelectMode,
                icon: const Icon(Icons.checklist),
              ),
              if (overflow.isNotEmpty)
                PopupMenuButton<String>(
                  onSelected: (v) => onOverflow?.call(v),
                  itemBuilder: (_) => overflow,
                ),
            ],
          ],
        ),
        if (selecting)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 4, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '${dirIds.length} folders · ${files.length} videos',
                    style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
                  ),
                ),
                Checkbox(
                  value: allOn,
                  onChanged: (_) => onToggleMaster?.call(),
                ),
              ],
            ),
          ),
        Expanded(
          child: LibraryRefresh(
            displacement: 40,
            edgeOffset: 8,
            onRefresh: onRefresh,
            child: ListView.builder(
            physics: const AlwaysScrollableScrollPhysics(parent: ClampingScrollPhysics()),
            padding: EdgeInsets.only(bottom: pad.bottom + 16 + (library.hasClipboard ? 80 : 0)),
            itemCount: ents.length + 1,
            itemBuilder: (_, i) {
              if (i == 0) {
                return ListTile(
                  leading: const Icon(Icons.drive_folder_upload),
                  title: const Text('Up'),
                  subtitle: Text(folderTrail.length <= 1 ? 'Storage' : p.basename(folderTrail[folderTrail.length - 2])),
                  onTap: () {
                    if (folderTrail.length <= 1) {
                      onPath(null, []);
                    } else {
                      final next = List<String>.from(folderTrail)..removeLast();
                      onPath(next.last, next);
                    }
                  },
                );
              }
              final entry = Entry(ents[i - 1], parent: path);
              bool isOn() => entry.isFolder ? _folderOn(entry.path) : selected.contains(entry.selectionId);
              void toggle() {
                if (entry.isFolder) {
                  onToggleFolder?.call(entry.path);
                } else {
                  onToggleSelect(entry.item!);
                }
              }

              Future<void> open() async {
                switch (entry.kind) {
                  case EntryKind.folder:
                    onPath(entry.path, [...folderTrail, entry.path]);
                  case EntryKind.video:
                    final playlist = ents.whereType<File>().where((f) => looksLikeVideo(f.path)).map((f) => Entry(f, parent: path).item!).toList();
                    await onOpen(entry.item!, playlist: playlist);
                  case EntryKind.other:
                    if (context.mounted) {
                      SlideSnackBar.show(
                        context,
                        message: 'Unable to play video cuz your file is an unsupported format bro',
                        behavior: SnackBarBehavior.floating,
                      );
                    }
                }
              }

              final tile = ListTile(
                leading: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    onSelectMode?.call();
                    toggle();
                  },
                  child: switch (entry.kind) {
                    EntryKind.folder => const SizedBox(width: 40, height: 40, child: Icon(Icons.folder)),
                    EntryKind.video => SizedBox(width: 56, height: 36, child: VideoThumb(item: entry.item!, radius: 6)),
                    EntryKind.other => const SizedBox(width: 40, height: 40, child: Icon(Icons.insert_drive_file_outlined)),
                  },
                ),
                title: Text(entry.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(entry.subtitle),
                selected: selecting && isOn(),
                trailing: selecting ? Checkbox(value: isOn(), onChanged: (_) => toggle()) : null,
                onLongPress: () async {
                  if (selecting && entry.kind != EntryKind.video) {
                    if (!isOn()) toggle();
                    await onSelectionHold?.call();
                  } else if (entry.kind == EntryKind.video) {
                    onHoldVideo(entry.item!);
                  } else {
                    showItemsMenu(
                      context,
                      items: const [],
                      folders: entry.kind == EntryKind.folder ? [entry.path] : const [],
                      files: entry.kind == EntryKind.other ? [entry.path] : const [],
                      onChanged: () => (onAutoRefresh ?? onRefresh)(),
                      onPlay: (list) => onOpen(list.first, playlist: list),
                    );
                  }
                },
                onTap: () {
                  if (selecting) {
                    toggle();
                  } else {
                    open();
                  }
                },
              );
              return entry.kind == EntryKind.other ? Opacity(opacity: 0.55, child: tile) : tile;
            },
          ),
          ),
        ),
      ],
    );
  }
}

class SearchPage extends StatefulWidget {
  const SearchPage({super.key, required this.onOpen});
  final Future<void> Function(VideoItem item, {List<VideoItem>? playlist}) onOpen;

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final ctrl = TextEditingController();
  final picked = <String>{};
  String query = '';

  bool get selecting => picked.isNotEmpty;

  @override
  void dispose() {
    ctrl.dispose();
    super.dispose();
  }

  void _toggle(VideoItem item) {
    setState(() {
      if (!picked.remove(item.id)) picked.add(item.id);
    });
  }

  void _toggleAll(List<VideoItem> items) {
    setState(() {
      final allOn = items.isNotEmpty && items.every((v) => picked.contains(v.id));
      if (allOn) {
        picked.removeAll(items.map((v) => v.id));
      } else {
        picked.addAll(items.map((v) => v.id));
      }
    });
  }

  Future<void> _menu() {
    final chosen = library.videos.where((v) => picked.contains(v.id)).toList();
    return showItemsMenu(
      context,
      items: chosen,
      allowRename: chosen.length == 1,
      fromSelection: true,
      onDone: () {
        if (mounted) setState(picked.clear);
      },
      onChanged: () {
        if (!mounted) return;
        setState(() => picked.removeWhere((id) => library.videos.every((v) => v.id != id)));
      },
      onPlay: (list) => widget.onOpen(list.first, playlist: list),
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = library.sorted(SortBy.name, desc: false, query: query);
    final allOn = items.isNotEmpty && items.every((v) => picked.contains(v.id));
    return PopScope(
      canPop: !selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && selecting) setState(picked.clear);
      },
      child: Scaffold(
        resizeToAvoidBottomInset: true,
        appBar: AppBar(
          leading: selecting
              ? IconButton(icon: const Icon(Icons.close), tooltip: 'Cancel', onPressed: () => setState(picked.clear))
              : null,
          title: selecting
              ? GestureDetector(
                  onLongPress: () => _menu(),
                  child: Text('${picked.length} selected'),
                )
              : TextField(
                  controller: ctrl,
                  autofocus: true,
                  decoration: const InputDecoration(hintText: 'Search videos', border: InputBorder.none),
                  onChanged: (v) => setState(() => query = v),
                ),
          actions: [
            if (selecting) ...[
              IconButton(
                icon: Icon(allOn ? Icons.deselect : Icons.select_all),
                tooltip: allOn ? 'Deselect all' : 'Select all results',
                onPressed: () => _toggleAll(items),
              ),
              IconButton(
                icon: const Icon(Icons.more_vert),
                tooltip: 'Actions',
                onPressed: () => _menu(),
              ),
            ],
          ],
        ),
        body: items.isEmpty
            ? const Center(child: Text('No matches'))
            : ListView.builder(
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                padding: EdgeInsets.only(bottom: MediaQuery.viewPaddingOf(context).bottom + 24),
                itemCount: items.length,
                itemBuilder: (_, i) {
                  final item = items[i];
                  return VideoListTile(
                    item: item,
                    selected: picked.contains(item.id),
                    selecting: selecting,
                    onTap: () => selecting ? _toggle(item) : widget.onOpen(item, playlist: items),
                    onLongPress: () {
                      FocusScope.of(context).unfocus();
                      if (selecting) {
                        if (!picked.contains(item.id)) _toggle(item);
                        _menu();
                      } else {
                        _toggle(item);
                      }
                    },
                  );
                },
              ),
      ),
    );
  }
}
