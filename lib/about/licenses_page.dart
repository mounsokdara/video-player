import 'package:flutter/foundation.dart' show LicenseRegistry;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show AssetManifest, rootBundle;

import 'package:video_player_app/about/about_info.dart';
import 'package:video_player_app/about/about_widgets.dart';
import 'package:video_player_app/core/skeleton.dart';
import 'package:video_player_app/core/links.dart';
import 'package:video_player_app/core/markdown_view.dart';

class _Pkg {
  _Pkg(this.name, {this.note, this.section = 'Flutter and Dart packages', this.markdown = false});
  final String name;
  final String? note;
  final String section;
  final bool markdown;
  final Set<String> texts = <String>{};
}

// The app's own license, then one entry per .md file in assets/licenses/.
Future<List<_Pkg>> _loadOwnAndCredits() async {
  final own = _Pkg('Video Player', note: 'GNU AGPL-3.0', section: 'This app', markdown: true)
    ..texts.add(await rootBundle.loadString('LICENSE.md'));
  final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
  final files = manifest.listAssets().where((a) => a.startsWith('assets/licenses/') && a.endsWith('.md')).toList()..sort();
  final credits = <_Pkg>[];
  for (final file in files) {
    final text = await rootBundle.loadString(file);
    final lines = text.split('\n');
    final used = lines.firstWhere((l) => l.startsWith('Used for: '), orElse: () => '');
    credits.add(_Pkg(lines.first.replaceFirst('# ', '').trim(),
        note: used.replaceFirst('Used for: ', '').trim(), section: 'What this app uses from others', markdown: true)
      ..texts.add(text));
  }
  return [own, ...credits];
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

  final list = map.values.toList()..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  return [...await _loadOwnAndCredits(), ...list];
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
              return SliverList.builder(itemCount: 8, itemBuilder: (_, _) => const ListTile(title: LabelSkeleton()));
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
                  final first = i == 0 || items[i - 1].section != p.section;
                  final last = i == items.length - 1 || items[i + 1].section != p.section;
                  const big = Radius.circular(20), small = Radius.circular(4);
                  final tile = Padding(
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
                        subtitle: Text(p.note ?? (p.texts.length == 1 ? '1 license' : '${p.texts.length} licenses')),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => _LicenseDetailPage(pkg: p)),
                        ),
                      ),
                    ),
                  );
                  if (!first) return tile;
                  return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
                      child: Text(p.section, style: TextStyle(fontWeight: FontWeight.w700, color: cs.primary)),
                    ),
                    tile,
                  ]);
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
    final style = TextStyle(fontSize: 13, height: 1.35, color: cs.onSurface);
    return Scaffold(
      appBar: AppBar(title: Text(pkg.name)),
      body: SelectionArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(16, 12, 16, bottom + 24),
          child: pkg.markdown
              ? MarkdownView(body, style: style, joinWrappedLines: true)
              : LinkText(body, style: style),
        ),
      ),
    );
  }
}
