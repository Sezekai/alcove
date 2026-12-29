import 'dart:collection';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:html/dom.dart' as d;
import 'package:html/parser.dart' as hp;
import 'package:material_ui/material_ui.dart';

import '../core/item_files.dart';
import '../core/platform.dart';
import 'pic.dart';
import 'widgets.dart';

/// Draws saved text: paragraphs, headings, quotes, lists, tables, pictures and
/// spoilers, straight from the clean HTML. Nothing in it can run, and nothing
/// is fetched for a saved page.
class HtmlView extends StatefulWidget {
  const HtmlView(this.html, {super.key, this.files, this.online = false, this.from = '', required this.style, this.onLink, this.onLinkMenu, this.onPost, this.mark = const [], this.dropCap = false});
  final String html;
  final ItemFiles? files;
  final bool online;

  /// The page this came from (sites like to be told where their pictures are shown).
  final String from;
  final TextStyle style;
  final void Function(String url)? onLink;
  final void Function(String url, Offset at)? onLinkMenu;

  /// A quote's "said by" was pressed: go to that post.
  final void Function(String id)? onPost;

  /// Words to highlight (from a search).
  final List<String> mark;
  final bool dropCap;
  @override
  State<HtmlView> createState() => _HtmlViewState();
}

// Parsed text is kept for a while, so scrolling back and forth is cheap.
final LinkedHashMap<String, d.DocumentFragment> _parsed = LinkedHashMap();
d.DocumentFragment _parse(String h) {
  final had = _parsed.remove(h);
  if (had != null) return _parsed[h] = had;
  if (_parsed.length > 300) _parsed.remove(_parsed.keys.first);
  return _parsed[h] = hp.parseFragment(h);
}

const _blocks = {'p', 'div', 'section', 'article', 'aside', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'ul', 'ol', 'li', 'dl', 'dt', 'dd', 'blockquote', 'pre', 'figure', 'figcaption', 'table', 'hr', 'details', 'center', 'summary', 'caption'};

class _HtmlViewState extends State<HtmlView> {
  final List<TapGestureRecognizer> _taps = [];
  final Set<int> _open = {};
  final List<(File, String)> _pics = [];
  int _n = 0;

  @override
  void dispose() {
    for (final t in _taps) {
      t.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    for (final t in _taps) {
      t.dispose();
    }
    _taps.clear();
    _pics.clear();
    _n = 0;
    final kids = _flow(_parse(widget.html).nodes, widget.style);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: kids);
  }

  double get gap => (widget.style.fontSize ?? 16) * 0.85;

  bool _isBlock(d.Node n) {
    if (n is! d.Element) return false;
    if (_blocks.contains(n.localName)) return true;
    if (n.localName == 'img') return !n.attributes.containsKey('data-smilie');
    if (n.classes.contains('al-embed')) return true;
    return n.localName != 'span' || !n.classes.contains('al-spoiler') ? n.nodes.any(_isBlock) : false;
  }

  /// Runs of text become paragraphs; everything else its own block.
  List<Widget> _flow(List<d.Node> nodes, TextStyle st) {
    final out = <Widget>[];
    var run = <d.Node>[];
    void flush() {
      if (run.isEmpty) return;
      _lineStart = run;
      final spans = _inline(run, st);
      run = [];
      final text = _trim(spans);
      if (text.isEmpty) return;
      out.add(Text.rich(TextSpan(children: text, style: st)));
    }

    for (final n in nodes) {
      if (_isBlock(n)) {
        flush();
        final w = _block(n as d.Element, st);
        if (w != null) out.add(w);
      } else {
        run.add(n);
      }
    }
    flush();
    return [
      for (var i = 0; i < out.length; i++) Padding(padding: EdgeInsets.only(bottom: i == out.length - 1 ? 0 : gap), child: out[i]),
    ];
  }

  List<InlineSpan> _trim(List<InlineSpan> s) {
    bool blank(InlineSpan x) => x is TextSpan && (x.text ?? '').trim().isEmpty && (x.children?.every(blank) ?? true);
    while (s.isNotEmpty && blank(s.first)) {
      s.removeAt(0);
    }
    while (s.isNotEmpty && blank(s.last)) {
      s.removeLast();
    }
    return s;
  }

  Widget? _box(List<d.Node> n, TextStyle st) {
    final k = _flow(n, st);
    return k.isEmpty ? null : Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: k);
  }

  Widget? _block(d.Element e, TextStyle st) {
    final size = st.fontSize ?? 16;
    if (e.classes.contains('al-embed')) return _embed(e);
    switch (e.localName) {
      case 'h1' || 'h2' || 'h3' || 'h4' || 'h5' || 'h6':
        final k = const {'h1': 1.5, 'h2': 1.36, 'h3': 1.2, 'h4': 1.08}[e.localName] ?? 1.0;
        final w = _box(e.nodes, hs(size * k).copyWith(color: st.color));
        return w == null ? null : Padding(padding: EdgeInsets.only(top: gap * 0.6), child: w);
      case 'hr':
        return Padding(padding: EdgeInsets.symmetric(vertical: gap * 0.4), child: const Rule());
      case 'blockquote':
        final cite = e.children.where((x) => x.localName == 'cite').firstOrNull;
        final id = cite?.attributes['data-post'];
        final body = _box(e.nodes.where((x) => x != cite).toList(), st.copyWith(color: tk.sec, fontSize: size * 0.94));
        if (body == null && cite == null) return null;
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(14, 8, 10, 9),
          decoration: BoxDecoration(color: tk.panel, border: Border(left: BorderSide(color: tk.line2))),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (cite != null)
                Hover(
                  onTap: id == null || widget.onPost == null ? null : () => widget.onPost!(id),
                  builder: (h) => Padding(padding: const EdgeInsets.only(bottom: 4), child: Text('${cite.text.trim()}${id != null && widget.onPost != null ? '  ↑' : ''}', style: ts(size: size * 0.74, w: FontWeight.w600, c: h && id != null ? tk.text : tk.faint))),
                ),
              ?body,
            ],
          ),
        );
      case 'ul' || 'ol':
        var n = int.tryParse(e.attributes['start'] ?? '') ?? 1;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final li in e.children)
              if (_box(li.localName == 'li' ? li.nodes : [li], st) case final Widget w)
                Padding(
                  padding: EdgeInsets.only(bottom: gap * 0.35),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [SizedBox(width: size * (e.localName == 'ol' ? 1.9 : 1.2), child: Text(e.localName == 'ol' ? '${n++}.' : '•', style: st.copyWith(color: tk.faint))), Expanded(child: w)],
                  ),
                ),
          ],
        );
      case 'pre':
        return Container(
          width: double.infinity, padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: tk.panel, border: Border.all(color: tk.line)),
          child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: Text(e.text.trimRight(), style: ts(mono: true, size: size * 0.78, h: 1.5))),
        );
      case 'table':
        return _table(e, st);
      case 'figure':
        final cap = e.querySelector('figcaption');
        final body = _box(e.nodes.where((x) => x != cap).toList(), st);
        final text = cap == null ? '' : cap.text.trim();
        if (body == null) return null;
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [body, if (text.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(text, style: ts(size: size * 0.74, c: tk.faint)))]);
      case 'figcaption' || 'caption':
        return e.text.trim().isEmpty ? null : Text(e.text.trim(), style: ts(size: size * 0.74, c: tk.faint));
      case 'details':
        final id = _n++, open = _open.contains(id);
        final sum = e.children.where((x) => x.localName == 'summary').firstOrNull;
        final body = open ? _box(e.nodes.where((x) => x != sum).toList(), st) : null;
        return Container(
          width: double.infinity,
          decoration: BoxDecoration(border: Border.all(color: tk.line2), borderRadius: radius),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Hover(
                onTap: () => setState(() => open ? _open.remove(id) : _open.add(id)),
                builder: (h) => Container(
                  width: double.infinity, color: h ? tk.raised : null, padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                  child: Row(children: [Icon(open ? Icons.expand_less : Icons.expand_more, size: 18, color: tk.sec), const SizedBox(width: 6), Expanded(child: Text(sum?.text.trim().isEmpty ?? true ? 'Spoiler' : sum!.text.trim(), style: ts(w: FontWeight.w600)))]),
                ),
              ),
              if (body != null) Padding(padding: const EdgeInsets.fromLTRB(12, 4, 12, 12), child: body),
            ],
          ),
        );
      case 'img':
        return _image(e);
      default:
        return _box(e.nodes, st);
    }
  }

  Widget _embed(d.Element e) {
    final url = e.attributes['href'] ?? '', thumb = e.querySelector('img')?.attributes['src'] ?? '', label = e.querySelector('span')?.text ?? e.text;
    final kind = e.attributes['data-kind'] ?? '';
    return Hover(
      onTap: url.isEmpty ? null : () => widget.onLink?.call(url),
      onRight: url.isEmpty ? null : (o) => widget.onLinkMenu?.call(url, o),
      onLong: url.isEmpty ? null : () => widget.onLinkMenu?.call(url, Offset.zero),
      builder: (h) => Container(
        constraints: const BoxConstraints(maxWidth: 460),
        decoration: BoxDecoration(color: h ? tk.raised : tk.panel, border: Border.all(color: tk.line2), borderRadius: radius),
        child: Row(
          children: [
            if (thumb.isNotEmpty) SizedBox(width: 128, height: 72, child: Pic(thumb, files: widget.files, from: widget.from, online: widget.online)),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [Icon(kind == 'youtube' || kind == 'video' || kind == 'tiktok' || kind == 'vimeo' ? Icons.play_circle_outline : Icons.open_in_new, size: 16, color: tk.sec), const SizedBox(width: 7), Flexible(child: Text(label, style: ts(w: FontWeight.w600)))]),
                    if (url.isNotEmpty) Text(url.replaceFirst(RegExp(r'^https?://(www\.)?'), ''), style: ts(size: lk.uiSize - 2, c: tk.faint), maxLines: 1, overflow: TextOverflow.ellipsis),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget? _image(d.Element e) {
    final src = e.attributes['src'] ?? '', alt = e.attributes['alt'] ?? '';
    if (src.isEmpty || src.startsWith('data:')) return null;
    // In reading.html pictures already point at the copies beside it.
    final local = src.startsWith('images/') ? src : widget.files?.local(src);
    final f = local == null ? null : widget.files!.file(local);
    final w = double.tryParse(e.attributes['width'] ?? ''), h = double.tryParse(e.attributes['height'] ?? '');
    if (f == null && !widget.online) return _lost(src);
    if (f == null) {
      return ConstrainedBox(constraints: const BoxConstraints(maxHeight: 640), child: ClipRRect(borderRadius: radius, child: Pic(src, from: widget.from, fit: BoxFit.contain, align: Alignment.centerLeft, fallback: const SizedBox.shrink())));
    }
    final at = _pics.length;
    _pics.add((f, alt));
    return LayoutBuilder(
      builder: (c, b) {
        final px = (b.maxWidth * MediaQuery.devicePixelRatioOf(c)).round().clamp(64, 4096);
        return ConstrainedBox(
          constraints: BoxConstraints(maxHeight: 780, maxWidth: w != null && w > 40 ? w : double.infinity),
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: () => showPictures(context, List.of(_pics), at),
              child: Image(
                image: ResizeImage(FileImage(f), width: px, policy: ResizeImagePolicy.fit), fit: BoxFit.contain, alignment: Alignment.centerLeft, filterQuality: FilterQuality.medium, gaplessPlayback: true,
                // Room is kept while it loads, so the text doesn't jump.
                frameBuilder: (_, child, frame, sync) => sync || frame != null ? child : SizedBox(width: b.maxWidth, height: w != null && h != null && w > 0 ? (b.maxWidth < w ? b.maxWidth : w) * h / w : 260, child: ColoredBox(color: tk.panel)),
                errorBuilder: (_, _, _) => _lost(src, label: 'Picture (can\'t be shown here)'),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _lost(String src, {String label = ''}) => Chip1(label.isNotEmpty ? label : (isPhone && (widget.files?.map.isEmpty ?? true) ? 'Picture (not on this phone)' : 'Picture (the site didn\'t give it)'), icon: Icons.image_outlined, onTap: () => widget.onLink?.call(src));

  Widget? _table(d.Element e, TextStyle st) {
    final rows = e.querySelectorAll('tr');
    final n = rows.fold<int>(0, (a, r) => r.children.length > a ? r.children.length : a);
    if (n == 0) return null;
    final s = st.copyWith(fontSize: (st.fontSize ?? 16) * 0.86);
    if (n == 1) return _box([for (final r in rows) ...r.children.expand((x) => x.nodes)], st);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Table(
        defaultColumnWidth: const IntrinsicColumnWidth(),
        border: TableBorder(top: BorderSide(color: tk.text.withValues(alpha: 0.6)), bottom: BorderSide(color: tk.line2), horizontalInside: BorderSide(color: tk.line)),
        children: [
          for (final r in rows)
            TableRow(children: [
              for (var i = 0; i < n; i++)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 340),
                    child: i < r.children.length ? Text.rich(TextSpan(children: _trim(_inline(r.children[i].nodes, s)), style: r.children[i].localName == 'th' ? s.copyWith(fontWeight: FontWeight.w700) : s)) : const SizedBox.shrink(),
                  ),
                ),
            ]),
        ],
      ),
    );
  }

  List<d.Node>? _lineStart;
  static final _ws = RegExp(r'[ \t\r\n]+');

  List<InlineSpan> _inline(List<d.Node> nodes, TextStyle st, {TapGestureRecognizer? tap}) {
    final out = <InlineSpan>[];
    for (final n in nodes) {
      if (n is d.Text) {
        var t = n.text.replaceAll(_ws, ' ');
        // No space at the start of a line.
        if ((out.isEmpty && nodes == _lineStart) || (out.isNotEmpty && out.last is TextSpan && (out.last as TextSpan).text == '\n')) t = t.trimLeft();
        if (t.isNotEmpty) out.addAll(_marked(t, tap));
        continue;
      }
      if (n is! d.Element) continue;
      TextStyle s = st;
      switch (n.localName) {
        case 'br':
          out.add(const TextSpan(text: '\n'));
          continue;
        case 'img':
          final local = widget.files?.local(n.attributes['src'] ?? '');
          final sz = (st.fontSize ?? 16) * 1.5;
          if (local != null) {
            out.add(WidgetSpan(alignment: PlaceholderAlignment.middle, child: Image.file(widget.files!.file(local), height: sz, errorBuilder: (_, _, _) => const SizedBox.shrink())));
          } else if ((n.attributes['alt'] ?? '').isNotEmpty) {
            out.add(TextSpan(text: n.attributes['alt']));
          }
          continue;
        case 'a':
          final url = n.attributes['href'] ?? '';
          if (url.isEmpty) {
            out.addAll(_inline(n.nodes, st, tap: tap));
            continue;
          }
          final r = TapGestureRecognizer()
            ..onTap = (() => widget.onLink?.call(url))
            ..onSecondaryTapUp = ((x) => widget.onLinkMenu?.call(url, x.globalPosition));
          _taps.add(r);
          s = st.copyWith(decoration: TextDecoration.underline, decorationColor: tk.faint, decorationThickness: 1);
          out.add(TextSpan(children: _inline(n.nodes, s, tap: r), style: s, recognizer: r, mouseCursor: SystemMouseCursors.click));
          continue;
        case 'b' || 'strong' || 'dt':
          s = st.copyWith(fontWeight: FontWeight.w700);
        case 'i' || 'em' || 'cite' || 'var' || 'dfn':
          s = st.copyWith(fontStyle: FontStyle.italic);
        case 'u' || 'ins':
          s = st.copyWith(decoration: TextDecoration.underline);
        case 's' || 'del' || 'strike':
          s = st.copyWith(decoration: TextDecoration.lineThrough);
        case 'code' || 'kbd' || 'samp' || 'tt':
          s = st.copyWith(fontFamily: 'JetBrains Mono', fontSize: (st.fontSize ?? 16) * 0.84, backgroundColor: tk.raised);
        case 'small':
          s = st.copyWith(fontSize: (st.fontSize ?? 16) * 0.84);
        case 'sup' || 'sub':
          s = st.copyWith(fontSize: (st.fontSize ?? 16) * 0.7, fontFeatures: [n.localName == 'sup' ? const FontFeature.superscripts() : const FontFeature.subscripts()]);
        case 'mark':
          s = st.copyWith(backgroundColor: lk.warn.withValues(alpha: 0.25));
        case 'rt':
          out.add(TextSpan(text: ' (${n.text.trim()}) ', style: st.copyWith(fontSize: (st.fontSize ?? 16) * 0.75, color: tk.sec)));
          continue;
        case 'rp':
          continue;
      }
      if (n.classes.contains('al-spoiler')) {
        final id = _n++;
        if (!_open.contains(id)) {
          final r = TapGestureRecognizer()..onTap = () => setState(() => _open.add(id));
          _taps.add(r);
          out.add(TextSpan(text: n.text, style: st.copyWith(color: Colors.transparent, backgroundColor: tk.line2), recognizer: r, mouseCursor: SystemMouseCursors.click));
          continue;
        }
        s = st.copyWith(backgroundColor: tk.raised);
      }
      out.add(TextSpan(children: _inline(n.nodes, s, tap: tap), style: s, recognizer: tap));
    }
    return out;
  }

  List<InlineSpan> _marked(String t, TapGestureRecognizer? tap) {
    if (widget.mark.isEmpty) return [TextSpan(text: t, recognizer: tap)];
    final re = RegExp(widget.mark.map(RegExp.escape).join('|'), caseSensitive: false), out = <InlineSpan>[];
    var at = 0;
    for (final m in re.allMatches(t)) {
      if (m.start > at) out.add(TextSpan(text: t.substring(at, m.start), recognizer: tap));
      out.add(TextSpan(text: m[0], recognizer: tap, style: TextStyle(backgroundColor: lk.acc.withValues(alpha: 0.35))));
      at = m.end;
    }
    if (at < t.length) out.add(TextSpan(text: t.substring(at), recognizer: tap));
    return out;
  }
}

TextStyle readStyle([double k = 1]) => TextStyle(fontFamily: lk.readFont, fontSize: lk.readSize * k, height: lk.readLine, color: tk.text);
