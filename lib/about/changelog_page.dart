import 'package:flutter/material.dart';

import 'package:video_player_app/about/about_info.dart';
import 'package:video_player_app/about/about_widgets.dart';
import 'package:video_player_app/about/release_notes.dart';
import 'package:video_player_app/core/insets.dart';
import 'package:video_player_app/core/links.dart';
import 'package:video_player_app/core/markdown_view.dart';
import 'package:video_player_app/core/skeleton.dart';

class ChangelogPage extends StatefulWidget {
  const ChangelogPage({super.key});

  @override
  State<ChangelogPage> createState() => _ChangelogPageState();
}

class _ChangelogPageState extends State<ChangelogPage> {
  ReleaseFeed? _feed;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool refresh = false}) async {
    setState(() => _loading = true);
    final feed = await ReleaseNotes.load(refresh: refresh);
    if (!mounted) return;
    setState(() {
      _feed = feed;
      _loading = false;
    });
  }

  String _date(DateTime? d) {
    if (d == null) return '';
    final l = d.toLocal();
    const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${m[l.month - 1]} ${l.day}, ${l.year}';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bottom = SystemBars.bottomInset(context);
    final feed = _feed;
    final releases = feed?.releases ?? const <ReleaseNote>[];
    return Scaffold(
      body: RefreshIndicator(
        onRefresh: () => _load(refresh: true),
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverAppBar(
              pinned: true,
              leading: standaloneBack(context),
              title: const Text('Changelog'),
              actions: [
                IconButton(
                  tooltip: 'Refresh',
                  icon: const Icon(Icons.refresh),
                  onPressed: _loading ? null : () => _load(refresh: true),
                ),
              ],
            ),
            if (_loading)
              SliverList.builder(
                itemCount: 3,
                itemBuilder: (_, _) => Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 720),
                    child: const Padding(padding: EdgeInsets.fromLTRB(16, 4, 16, 8), child: CardSkeleton()),
                  ),
                ),
              )
            else ...[
              if (feed != null && (feed.error != null || feed.fromCache))
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    child: Text(
                      feed.error != null
                          ? '${feed.error}${releases.isEmpty ? '.' : ' - showing the saved copy.'}'
                          : 'Showing the saved copy.',
                      style: TextStyle(color: cs.onSurfaceVariant),
                    ),
                  ),
                ),
              if (releases.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Text(feed?.error == null ? 'No releases published yet.' : 'Release notes are not available right now.'),
                        const SizedBox(height: 12),
                        TextButton(onPressed: () => openExternal(AboutInfo.releasesUrl), child: const Text('Open on GitHub')),
                      ]),
                    ),
                  ),
                )
              else
                SliverList.builder(
                  itemCount: releases.length,
                  itemBuilder: (context, i) => Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 720),
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(16, 4, 16, i == releases.length - 1 ? bottom + 24 : 8),
                        child: _ReleaseCard(note: releases[i], date: _date(releases[i].publishedAt)),
                      ),
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ReleaseCard extends StatelessWidget {
  const _ReleaseCard({required this.note, required this.date});
  final ReleaseNote note;
  final String date;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Material(
      color: cs.surfaceContainer,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => openExternal(note.url),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(note.title, style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
              if (note.prerelease)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(color: cs.tertiaryContainer, borderRadius: BorderRadius.circular(8)),
                  child: Text('Pre-release', style: TextStyle(fontSize: 11, color: cs.onTertiaryContainer)),
                ),
            ]),
            if (date.isNotEmpty) Text(date, style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            const SizedBox(height: 10),
            if (note.body.isEmpty)
              Text('No release notes.', style: TextStyle(color: cs.onSurfaceVariant))
            else
              MarkdownView(note.body),
          ]),
        ),
      ),
    );
  }
}
