import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

/// The one place for links: detecting, styling and opening them.

/// A bare web address, without the punctuation that ends a sentence.
const urlPattern = r'(?:https?://|\bwww\.)(?:\([^\s()]*\)|[^\s<>()\[\]`"])+(?<![.,;:!?*_\x27])';

final _url = RegExp(urlPattern, caseSensitive: false);
final _openable = RegExp(r'^(https?://|mailto:|www\.)', caseSensitive: false);

Future<void> openExternal(String url) async {
  try {
    await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  } catch (_) {}
}

/// Builds tappable spans and owns their recognizers.
mixin LinkSpans<T extends StatefulWidget> on State<T> {
  final _taps = <TapGestureRecognizer>[];

  /// Call at the start of build, before making new spans.
  void clearLinks() {
    for (final t in _taps) {
      t.dispose();
    }
    _taps.clear();
  }

  @override
  void dispose() {
    clearLinks();
    super.dispose();
  }

  /// [label] opening [url], or plain text when [url] is not a web or mail address.
  TextSpan linkSpan(String label, String url) {
    var target = url.trim();
    if (!_openable.hasMatch(target)) return TextSpan(text: label);
    if (target.toLowerCase().startsWith('www.')) target = 'https://$target';
    final tap = TapGestureRecognizer()..onTap = () => openExternal(target);
    _taps.add(tap);
    final color = Theme.of(context).colorScheme.primary;
    return TextSpan(
      text: label,
      style: TextStyle(color: color, decoration: TextDecoration.underline, decorationColor: color),
      recognizer: tap,
    );
  }

  /// [text] with every address in it made tappable.
  List<InlineSpan> linkSpans(String text) {
    final out = <InlineSpan>[];
    var at = 0;
    for (final m in _url.allMatches(text)) {
      if (m.start > at) out.add(TextSpan(text: text.substring(at, m.start)));
      out.add(linkSpan(m[0]!, m[0]!));
      at = m.end;
    }
    if (at < text.length) out.add(TextSpan(text: text.substring(at)));
    return out;
  }
}

/// Use in place of [Text] wherever the content may hold a link.
class LinkText extends StatefulWidget {
  const LinkText(this.data, {super.key, this.style});

  final String data;
  final TextStyle? style;

  @override
  State<LinkText> createState() => _LinkTextState();
}

class _LinkTextState extends State<LinkText> with LinkSpans {
  @override
  Widget build(BuildContext context) {
    clearLinks();
    return Text.rich(TextSpan(children: linkSpans(widget.data)), style: widget.style);
  }
}
