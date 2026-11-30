import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

/// Renders the HTML Moodle sends for descriptions and feedback: paragraphs,
/// headings, bold/italic/underline, lists, tables, links and quotes.
///
/// Colours, fonts and sizes from the HTML are ignored on purpose so the
/// text stays readable in both themes. Images show as a tappable chip
/// (they need the Moodle token to load). Text without any tags (stored
/// before descriptions kept their HTML) is shown as it is.
class MoodleHtml extends StatefulWidget {
  const MoodleHtml(this.html, {super.key, this.onLink, this.style});

  final String html;

  /// Called with the absolute URL of a tapped link or image.
  final void Function(String url, String label)? onLink;

  /// Body style; defaults to bodyLarge.
  final TextStyle? style;

  static bool looksLikeHtml(String s) => RegExp(r'<[a-zA-Z/][^>]*>').hasMatch(s);

  @override
  State<MoodleHtml> createState() => _MoodleHtmlState();
}

class _MoodleHtmlState extends State<MoodleHtml> {
  final _recognizers = <TapGestureRecognizer>[];

  void _clearRecognizers() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  @override
  void dispose() {
    _clearRecognizers();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _clearRecognizers();
    final theme = Theme.of(context);
    final base = widget.style ?? theme.textTheme.bodyLarge?.copyWith(height: 1.5) ?? const TextStyle();
    if (!MoodleHtml.looksLikeHtml(widget.html)) {
      return Text(widget.html.trim(), style: base);
    }
    final fragment = html_parser.parseFragment(widget.html);
    final builder = _Builder(
      theme: theme,
      base: base,
      onLink: widget.onLink,
      onTap: widget.onLink == null
          ? null
          : (url, label) {
              final r = TapGestureRecognizer()..onTap = () => widget.onLink!(url, label);
              _recognizers.add(r);
              return r;
            },
    );
    final blocks = builder.blocks(fragment.nodes);
    if (blocks.isEmpty) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _spaced(blocks, 12));
  }
}

List<Widget> _spaced(List<Widget> items, double gap) => [
      for (var i = 0; i < items.length; i++) ...[
        if (i > 0) SizedBox(height: gap),
        items[i],
      ],
    ];

typedef _TapFactory = TapGestureRecognizer Function(String url, String label);

class _Builder {
  _Builder({required this.theme, required this.base, required this.onTap, required this.onLink});

  final ThemeData theme;
  final TextStyle base;
  final _TapFactory? onTap;
  final void Function(String url, String label)? onLink;

  ColorScheme get scheme => theme.colorScheme;

  static const _blockTags = {
    'p', 'div', 'section', 'article', 'header', 'footer', 'main', 'center',
    'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'ul', 'ol', 'table', 'blockquote',
    'pre', 'hr', 'figure', 'dl', 'img',
  };
  static const _skipTags = {'script', 'style', 'head', 'title', 'meta', 'link', 'iframe', 'video', 'audio'};

  /// Block widgets for a run of sibling nodes; loose inline content between
  /// blocks becomes its own paragraph.
  List<Widget> blocks(List<dom.Node> nodes, {TextStyle? style}) {
    final out = <Widget>[];
    var inline = <dom.Node>[];
    void flush() {
      final p = paragraph(inline, style: style);
      if (p != null) out.add(p);
      inline = [];
    }

    for (final node in nodes) {
      if (node is dom.Element && _skipTags.contains(node.localName)) continue;
      if (node is dom.Element && _multilangLoser(node)) continue;
      if (node is dom.Element && _isBlock(node)) {
        flush();
        out.addAll(block(node, style: style));
      } else {
        inline.add(node);
      }
    }
    flush();
    return out;
  }

  bool _isBlock(dom.Element e) {
    if (_blockTags.contains(e.localName)) return true;
    // A span or link that wraps block content (Moodle editors do this).
    return e.children.any(_isBlock);
  }

  /// Moodle's multi-language filter: keep only the first language variant.
  bool _multilangLoser(dom.Element e) {
    if (!e.classes.contains('multilang')) return false;
    final dom.Node? prev = e.previousElementSibling;
    return prev is dom.Element && prev.classes.contains('multilang');
  }

  List<Widget> block(dom.Element e, {TextStyle? style}) {
    final s = style ?? base;
    switch (e.localName) {
      case 'h1' || 'h2' || 'h3' || 'h4' || 'h5' || 'h6':
        final level = int.parse(e.localName!.substring(1));
        final hs = (level <= 2 ? theme.textTheme.titleLarge : theme.textTheme.titleMedium)
            ?.copyWith(height: 1.3);
        final p = paragraph(e.nodes, style: hs, align: _align(e));
        return p == null ? const [] : [Padding(padding: const EdgeInsets.only(top: 4), child: p)];
      case 'ul' || 'ol':
        return [list(e, ordered: e.localName == 'ol', style: s)];
      case 'table':
        return [table(e, style: s)];
      case 'blockquote':
        final inner = blocks(e.nodes, style: s.copyWith(color: scheme.onSurfaceVariant));
        if (inner.isEmpty) return const [];
        return [
          Container(
            padding: const EdgeInsets.only(left: 12),
            decoration: BoxDecoration(border: Border(left: BorderSide(color: scheme.outline, width: 3))),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _spaced(inner, 8)),
          ),
        ];
      case 'pre':
        return [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(10),
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Text(e.text, style: s.copyWith(fontFamily: 'monospace', fontSize: (s.fontSize ?? 16) - 2)),
            ),
          ),
        ];
      case 'hr':
        return const [Divider(height: 8)];
      case 'img':
        return [image(e)];
      default:
        // p, div and friends: may hold inline content, blocks, or both.
        final align = _align(e);
        final inner = blocks(e.nodes, style: _styled(e, s));
        if (align == null || inner.isEmpty) return inner;
        return [
          for (final w in inner)
            Align(
              alignment: align == TextAlign.center
                  ? Alignment.center
                  : align == TextAlign.right
                      ? Alignment.centerRight
                      : Alignment.centerLeft,
              child: w,
            ),
        ];
    }
  }

  TextAlign? _align(dom.Element e) {
    final css = _css(e);
    final a = (css['text-align'] ?? e.attributes['align'] ?? '').toLowerCase();
    return switch (a) {
      'center' => TextAlign.center,
      'right' => TextAlign.right,
      'justify' => TextAlign.justify,
      _ => e.localName == 'center' ? TextAlign.center : null,
    };
  }

  Map<String, String> _css(dom.Element e) {
    final raw = e.attributes['style'];
    if (raw == null) return const {};
    return {
      for (final decl in raw.split(';'))
        if (decl.contains(':'))
          decl.substring(0, decl.indexOf(':')).trim().toLowerCase():
              decl.substring(decl.indexOf(':') + 1).trim().toLowerCase(),
    };
  }

  /// Applies bold/italic/underline from tag name and inline CSS.
  TextStyle _styled(dom.Element e, TextStyle s) {
    var out = s;
    final css = _css(e);
    final weight = css['font-weight'] ?? '';
    switch (e.localName) {
      case 'b' || 'strong' || 'th':
        out = out.copyWith(fontWeight: FontWeight.w700);
      case 'i' || 'em' || 'cite' || 'var':
        out = out.copyWith(fontStyle: FontStyle.italic);
      case 'u' || 'ins':
        out = out.copyWith(decoration: TextDecoration.underline);
      case 's' || 'strike' || 'del':
        out = out.copyWith(decoration: TextDecoration.lineThrough);
      case 'code' || 'kbd' || 'tt':
        out = out.copyWith(fontFamily: 'monospace', backgroundColor: scheme.surfaceContainerHigh);
      case 'small':
        out = out.copyWith(fontSize: (out.fontSize ?? 16) * 0.88);
      case 'mark':
        out = out.copyWith(backgroundColor: scheme.tertiaryContainer, color: scheme.onTertiaryContainer);
    }
    if (weight == 'bold' || weight == 'bolder' || (int.tryParse(weight) ?? 0) >= 600) {
      out = out.copyWith(fontWeight: FontWeight.w700);
    }
    if (css['font-style'] == 'italic') out = out.copyWith(fontStyle: FontStyle.italic);
    final deco = css['text-decoration'] ?? css['text-decoration-line'] ?? '';
    if (deco.contains('underline')) out = out.copyWith(decoration: TextDecoration.underline);
    if (deco.contains('line-through')) out = out.copyWith(decoration: TextDecoration.lineThrough);
    return out;
  }

  /// One paragraph of inline content, or null when it is only whitespace.
  Widget? paragraph(List<dom.Node> nodes, {TextStyle? style, TextAlign? align}) {
    final s = style ?? base;
    final spans = <InlineSpan>[];
    for (final n in nodes) {
      _inline(n, s, spans);
    }
    _trim(spans);
    if (spans.isEmpty) return null;
    return Text.rich(TextSpan(children: spans), style: s, textAlign: align ?? TextAlign.start);
  }

  /// [tap] is set inside links: Flutter only hit-tests the innermost span,
  /// so every piece of link text carries the recognizer itself.
  void _inline(dom.Node node, TextStyle style, List<InlineSpan> out, {TapGestureRecognizer? tap}) {
    if (node is dom.Text) {
      final text = node.text.replaceAll(RegExp(r'[ \t\r\n\f]+'), ' ');
      if (text.isEmpty) return;
      // Collapse whitespace across span boundaries, as browsers do.
      if (text == ' ' && (out.isEmpty || _endsWithSpace(out))) return;
      out.add(TextSpan(text: _endsWithSpace(out) ? text.trimLeft() : text, style: style, recognizer: tap));
      return;
    }
    if (node is! dom.Element) return;
    if (_skipTags.contains(node.localName) || _multilangLoser(node)) return;
    switch (node.localName) {
      case 'br':
        out.add(const TextSpan(text: '\n'));
        return;
      case 'img':
        final alt = node.attributes['alt']?.trim() ?? '';
        out.add(TextSpan(text: '[${alt.isEmpty ? 'gambar' : alt}]', style: style.copyWith(color: scheme.primary)));
        return;
      case 'a':
        final href = node.attributes['href'];
        final label = node.text.trim();
        final linkStyle = style.copyWith(
          color: scheme.primary,
          decoration: TextDecoration.underline,
          decorationColor: scheme.primary,
        );
        final r = href == null || onTap == null ? null : onTap!(href, label.isEmpty ? href : label);
        final before = out.length;
        for (final c in node.nodes) {
          _inline(c, linkStyle, out, tap: r);
        }
        if (out.length == before && href != null) out.add(TextSpan(text: href, style: linkStyle, recognizer: r));
        return;
      case 'sup' || 'sub':
        out.add(TextSpan(text: node.text, style: style.copyWith(fontSize: (style.fontSize ?? 16) * 0.75), recognizer: tap));
        return;
    }
    final s = _styled(node, style);
    for (final c in node.nodes) {
      _inline(c, s, out, tap: tap);
    }
  }

  bool _endsWithSpace(List<InlineSpan> spans) {
    for (var i = spans.length - 1; i >= 0; i--) {
      final t = _plain(spans[i]);
      if (t.isEmpty) continue;
      return t.endsWith(' ') || t.endsWith('\n');
    }
    return true;
  }

  String _plain(InlineSpan span) => span.toPlainText(includeSemanticsLabels: false);

  /// Drops leading/trailing whitespace and line breaks of a paragraph.
  void _trim(List<InlineSpan> spans) {
    while (spans.isNotEmpty && _plain(spans.first).trim().isEmpty) {
      spans.removeAt(0);
    }
    while (spans.isNotEmpty && _plain(spans.last).trim().isEmpty) {
      spans.removeLast();
    }
    if (spans.isEmpty) return;
    final first = spans.first;
    if (first is TextSpan && first.text != null && first.children == null) {
      spans[0] = TextSpan(text: first.text!.trimLeft(), style: first.style, recognizer: first.recognizer);
    }
    final last = spans.last;
    if (last is TextSpan && last.text != null && last.children == null) {
      spans[spans.length - 1] = TextSpan(text: last.text!.trimRight(), style: last.style, recognizer: last.recognizer);
    }
  }

  Widget list(dom.Element e, {required bool ordered, required TextStyle style}) {
    final items = e.children.where((c) => c.localName == 'li').toList();
    final start = int.tryParse(e.attributes['start'] ?? '') ?? 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: _spaced([
        for (var i = 0; i < items.length; i++)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: ordered ? 28 : 20,
                child: Text(ordered ? '${start + i}.' : '•', style: style),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: _spaced(blocks(items[i].nodes, style: style), 6),
                ),
              ),
            ],
          ),
      ], 6),
    );
  }

  Widget table(dom.Element e, {required TextStyle style}) {
    // Rows in document order, skipping nested tables' rows.
    final rows = <dom.Element>[];
    void collect(dom.Element parent) {
      for (final c in parent.children) {
        if (c.localName == 'tr') {
          rows.add(c);
        } else if (const {'thead', 'tbody', 'tfoot'}.contains(c.localName)) {
          collect(c);
        }
      }
    }

    collect(e);
    if (rows.isEmpty) return const SizedBox.shrink();

    final cellRows = <List<(dom.Element?, bool)>>[];
    for (final r in rows) {
      final cells = <(dom.Element?, bool)>[];
      for (final c in r.children.where((c) => c.localName == 'td' || c.localName == 'th')) {
        cells.add((c, c.localName == 'th'));
        final span = int.tryParse(c.attributes['colspan'] ?? '') ?? 1;
        for (var k = 1; k < span; k++) {
          cells.add((null, false));
        }
      }
      cellRows.add(cells);
    }
    final columns = cellRows.fold<int>(0, (m, r) => r.length > m ? r.length : m);
    if (columns == 0) return const SizedBox.shrink();
    final cellStyle = style.copyWith(fontSize: (style.fontSize ?? 16) - 1, height: 1.35);
    // A first row of <th>, or a first row that is all bold, is a header.
    final headerFirst = cellRows.first.every((c) => c.$2 || c.$1 == null) ||
        cellRows.first.every((c) => c.$1 == null || _allBold(c.$1!));

    final t = Table(
      border: TableBorder.all(color: scheme.outlineVariant, borderRadius: BorderRadius.circular(8)),
      defaultColumnWidth: const IntrinsicColumnWidth(flex: 1),
      defaultVerticalAlignment: TableCellVerticalAlignment.top,
      children: [
        for (var i = 0; i < cellRows.length; i++)
          TableRow(
            decoration: i == 0 && headerFirst ? BoxDecoration(color: scheme.surfaceContainerHigh) : null,
            children: [
              for (var j = 0; j < columns; j++)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  child: j < cellRows[i].length && cellRows[i][j].$1 != null
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: _spaced(
                            blocks(
                              cellRows[i][j].$1!.nodes,
                              style: i == 0 && headerFirst || cellRows[i][j].$2
                                  ? cellStyle.copyWith(fontWeight: FontWeight.w700)
                                  : cellStyle,
                            ),
                            6,
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
            ],
          ),
      ],
    );
    // Narrow tables fit the screen and wrap; wide ones scroll sideways.
    if (columns <= 3) return t;
    return SingleChildScrollView(scrollDirection: Axis.horizontal, child: t);
  }

  bool _allBold(dom.Element cell) {
    final text = cell.text.trim();
    if (text.isEmpty) return false;
    final bold = cell.querySelectorAll('b, strong').map((b) => b.text.trim()).join();
    return bold.replaceAll(RegExp(r'\s'), '') == text.replaceAll(RegExp(r'\s'), '');
  }

  Widget image(dom.Element e) {
    final src = e.attributes['src'] ?? '';
    final alt = e.attributes['alt']?.trim() ?? '';
    final label = alt.isEmpty ? 'Gambar' : alt;
    return Align(
      alignment: Alignment.centerLeft,
      child: ActionChip(
        avatar: Icon(Icons.image_outlined, color: scheme.primary),
        label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        onPressed: src.isEmpty || onLink == null ? null : () => onLink!(src, label),
      ),
    );
  }
}
