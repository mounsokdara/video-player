import 'package:flutter/foundation.dart' show LicenseEntryWithLineBreaks, LicenseRegistry;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;

import 'package:video_player_app/about/about_info.dart';
import 'package:video_player_app/about/about_widgets.dart';

class _Pkg {
  _Pkg(this.name);
  final String name;
  final Set<String> texts = <String>{};
}

Future<List<_Pkg>> _loadPackages() async {
  final map = <String, _Pkg>{};

  void add(String name, String text) {
    final t = text.trim();
    if (t.isEmpty) return;
    map.putIfAbsent(name, () => _Pkg(name)).texts.add(t);
  }

  try {
    await for (final entry in LicenseRegistry.licenses) {
      final text = entry.paragraphs
          .map((p) => '${p.indent > 0 ? '    ' * p.indent : ''}${p.text}')
          .join('\n\n')
          .trim();
      if (text.isEmpty) continue;
      for (final name in entry.packages) {
        add(name, text);
      }
    }
  } catch (_) {
  }

  if (!map.containsKey('FFmpeg (libavcodec, libavutil)')) {
    try {
      final text = await rootBundle.loadString('assets/licenses/LGPL-2.1.txt');
      add(
        'FFmpeg (libavcodec, libavutil)',
        'FFmpeg is used only as a decode-only software video decoder (HEVC and H.264), built from '
        'the unmodified upstream source (tag n7.1, https://github.com/FFmpeg/FFmpeg) with the build '
        'script scripts/build_ffmpeg.sh in this project. It is licensed under the GNU Lesser General '
        'Public License, version 2.1 or later, reproduced below. FFmpeg is a trademark of Fabrice Bellard.\n\n$text',
      );
    } catch (_) {}
  }

  if (!map.keys.any((k) => k.toLowerCase().contains('flutter'))) {
    add(
      'Flutter',
      'This app is built with Flutter (https://flutter.dev). Flutter and Dart are open-source '
      'projects of the Flutter Authors / Google. See https://github.com/flutter/flutter/blob/master/LICENSE '
      'for the Flutter license text shipped with the SDK used to compile this build.',
    );
  }

  final list = map.values.toList()..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  return list;
}

class LicensesPage extends StatefulWidget {
  const LicensesPage({super.key});

  @override
  State<LicensesPage> createState() => _LicensesPageState();
}

class _LicensesPageState extends State<LicensesPage> {
  late final Future<List<_Pkg>> _packages = _loadPackages();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bottom = MediaQuery.viewPaddingOf(context).bottom;
    return Scaffold(
      body: CustomScrollView(slivers: [
        SliverAppBar(pinned: true, leading: standaloneBack(context), title: const Text('Open source licenses')),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(color: cs.surfaceContainer, borderRadius: BorderRadius.circular(20)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${AboutInfo.name} ${AboutInfo.displayVersionWithCpu}',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text('${AboutInfo.channelName} build · Created by ${AboutInfo.author}.',
                    style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
              ]),
            ),
          ),
        ),
        FutureBuilder<List<_Pkg>>(
          future: _packages,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const SliverFillRemaining(hasScrollBody: false, child: Center(child: CircularProgressIndicator()));
            }
            final items = snap.data ?? const <_Pkg>[];
            if (items.isEmpty) {
              return const SliverFillRemaining(
                hasScrollBody: false,
                child: Center(child: Text('License text is not available in this build.')),
              );
            }
            return SliverPadding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, bottom + 24),
              sliver: SliverList.builder(
                itemCount: items.length,
                itemBuilder: (context, i) {
                  final p = items[i];
                  final first = i == 0, last = i == items.length - 1;
                  const big = Radius.circular(20), small = Radius.circular(4);
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Material(
                      color: cs.surfaceContainer,
                      borderRadius: BorderRadius.vertical(
                        top: first ? big : small,
                        bottom: last ? big : small,
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: ListTile(
                        title: Text(p.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: Text(p.texts.length == 1 ? '1 license' : '${p.texts.length} licenses'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => _LicenseDetailPage(pkg: p)),
                        ),
                      ),
                    ),
                  );
                },
              ),
            );
          },
        ),
      ]),
    );
  }
}

class _LicenseDetailPage extends StatelessWidget {
  const _LicenseDetailPage({required this.pkg});
  final _Pkg pkg;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bottom = MediaQuery.viewPaddingOf(context).bottom;
    final body = pkg.texts.join('\n\n${'-' * 24}\n\n');
    return Scaffold(
      appBar: AppBar(title: Text(pkg.name)),
      body: SelectionArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(16, 12, 16, bottom + 24),
          child: Text(body, style: TextStyle(fontSize: 13, height: 1.35, color: cs.onSurface)),
        ),
      ),
    );
  }
}
