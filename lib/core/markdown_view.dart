import 'package:flutter/material.dart';

import 'package:video_player_app/core/links.dart';

/// Small reusable Markdown renderer: headings, bullet and numbered lists, rules,
/// code blocks, bold, italic, inline code and clickable links.
///
/// Set [joinWrappedLines] for hard-wrapped documents such as license files.
/// Leave it off for release notes, where every line break is meant.
class MarkdownView extends StatefulWidget {
  const MarkdownView(this.data, {super.key, this.style, this.joinWrappedLines = false});

  final String data;
  final TextStyle? style;
  final bool joinWrappedLines;

  @override
  State<MarkdownView> createState() => _MarkdownViewState();
}

class _MarkdownViewState extends State<MarkdownView> with LinkSpans {
  static final _fence = RegExp(r'^\s*```');
  static final _heading = RegExp(r'^\s{0,3}(#{1,6})\s+(.*)$');
  static final _rule = RegExp(r'^\s*([-*_])(\s*\1){2,}\s*$');
  static final _bullet = RegExp(r'^(\s*)[-*+]\s+(.*)$');
  static final _numbered = RegExp(r'^(\s*)(\d{1,3}[.)])\s+(.*)$');
  static final _inline = RegExp(
    r'`([^`]+)`'
    r'|\*\*(.+?)\*\*'
    r'|(?<!\w)__(.+?)__(?!\w)'
    r'|\*(?![\s*])([^*]+?)(?<!\s)\*'
    r'|(?<!\w)_(?![\s_])(.+?)(?<![\s_])_(?!\w)'
    r'|\[([^\]]+)\]\(([^)]*)\)'
    r'|<((?:https?://|mailto:)[^>\s]+)>'
    r'|('
    '$urlPattern'
    r')',
    caseSensitive: false,
  );

  // Lines at least this long are treated as hard-wrapped, so the next one continues them.
  static const _wrapWidth = 55;

  @override
  Widget build(BuildContext context) {
    clearLinks();
    final blocks = _parse(widget.data.replaceAll('\r', '').split('\n'));
    return DefaultTextStyle.merge(
      style: widget.style,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [for (final b in blocks) _block(context, b)],
      ),
    );
  }

  List<_Block> _parse(List<String> lines) {
    final out = <_Block>[];
    var open = false; // the last block can still take a wrapped line
    var inCode = false;
    var lastLength = 0;

    void add(_Block b, {bool canContinue = false}) {
      out.add(b);
      open = canContinue;
    }

    for (final raw in lines) {
      final line = raw.trimRight();
      if (_fence.hasMatch(line)) {
        inCode = !inCode;
        open = false;
        continue;
      }
      if (inCode) {
        add(_Block(_Kind.code, line));
        continue;
      }
      final wraps = widget.joinWrappedLines && open && lastLength >= _wrapWidth;
      lastLength = line.length;
      if (line.trim().isEmpty) {
        add(_Block(_Kind.gap, ''));
        continue;
      }
      final heading = _heading.firstMatch(line);
      if (heading != null) {
        add(_Block(_Kind.heading, heading.group(2)!, level: heading.group(1)!.length));
        continue;
      }
      if (_rule.hasMatch(line)) {
        add(_Block(_Kind.rule, ''));
        continue;
      }
      final bullet = _bullet.firstMatch(line);
      final numbered = _numbered.firstMatch(line);
      // A wrapped sentence may start with "1991. " or "- ", which is not a list.
      if (!wraps && bullet != null) {
        add(_Block(_Kind.item, bullet.group(2)!, marker: '\u2022', level: bullet.group(1)!.length >= 2 ? 1 : 0),
            canContinue: true);
        continue;
      }
      if (!wraps && numbered != null) {
        add(_Block(_Kind.item, numbered.group(3)!, marker: numbered.group(2)!), canContinue: true);
        continue;
      }
      if (wraps) {
        out.last.text = '${out.last.text} ${line.trimLeft()}';
        continue;
      }
      add(_Block(_Kind.text, line.trimLeft()), canContinue: true);
    }
    return out;
  }

  Widget _block(BuildContext context, _Block b) {
    final cs = Theme.of(context).colorScheme;
    switch (b.kind) {
      case _Kind.gap:
        return const SizedBox(height: 6);
      case _Kind.rule:
        return const Divider(height: 24);
      case _Kind.code:
        return Text(b.text, style: const TextStyle(fontFamily: 'monospace'));
      case _Kind.text:
        return Text.rich(TextSpan(children: _spans(b.text)));
      case _Kind.heading:
        final base = DefaultTextStyle.of(context).style.fontSize ?? 14;
        final extra = b.level == 1 ? 5.0 : (b.level == 2 ? 3.0 : 0.0);
        return Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 2),
          child: Text.rich(
            TextSpan(children: _spans(b.text)),
            style: TextStyle(fontSize: base + extra, fontWeight: FontWeight.w700, color: cs.primary),
          ),
        );
      case _Kind.item:
        return Padding(
          padding: EdgeInsets.only(left: b.level * 16.0, top: 1, bottom: 1),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${b.marker}  '),
            Expanded(child: Text.rich(TextSpan(children: _spans(b.text)))),
          ]),
        );
    }
  }

  static String _unescape(String s) => s
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&copy;', '\u00a9')
      .replaceAll('&amp;', '&');

  List<InlineSpan> _spans(String source) {
    final out = <InlineSpan>[];
    var at = 0;

    void plain(String s) {
      if (s.isEmpty) return;
      out.add(TextSpan(text: _unescape(s)));
    }

    for (final m in _inline.allMatches(source)) {
      plain(source.substring(at, m.start));
      at = m.end;
      final bold = m.group(2) ?? m.group(3);
      final italic = m.group(4) ?? m.group(5);
      if (m.group(1) != null) {
        out.add(TextSpan(text: m.group(1), style: const TextStyle(fontFamily: 'monospace')));
      } else if (bold != null) {
        out.add(TextSpan(style: const TextStyle(fontWeight: FontWeight.w700), children: _spans(bold)));
      } else if (italic != null) {
        out.add(TextSpan(style: const TextStyle(fontStyle: FontStyle.italic), children: _spans(italic)));
      } else if (m.group(6) != null) {
        // Documents keep the address visible; release notes show only the link text.
        if (widget.joinWrappedLines) {
          plain('${m.group(6)} (');
          out.add(linkSpan(_unescape(m.group(7)!), _unescape(m.group(7)!)));
          plain(')');
        } else {
          out.add(linkSpan(_unescape(m.group(6)!), _unescape(m.group(7)!)));
        }
      } else {
        final url = (m.group(8) ?? m.group(9))!;
        out.add(linkSpan(_unescape(url), _unescape(url)));
      }
    }
    plain(source.substring(at));
    return out;
  }
}

enum _Kind { text, heading, item, rule, code, gap }

class _Block {
  _Block(this.kind, this.text, {this.level = 0, this.marker = ''});

  final _Kind kind;
  String text;
  final int level;
  final String marker;
}
