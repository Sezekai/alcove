import 'dart:convert';

import 'package:html/parser.dart' as hp;
import 'package:xml/xml.dart';

import 'htmlx.dart';
import 'story_pictures.dart' show largerPicture;

class ParsedStory {
  ParsedStory({required this.id, required this.url, required this.title, this.author = '', this.html = '', this.summary = '', this.image = '', this.published, this.comments = 0});
  final String id, url, title, author, html, summary, image;
  final DateTime? published;

  /// Comments (and points), when the feed counts them.
  final int comments;
}

class ParsedFeed {
  ParsedFeed(this.title, this.site, this.stories);
  final String title, site;
  final List<ParsedStory> stories;
}

const _mon = {'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6, 'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12};
const _zones = {'gmt': 0, 'utc': 0, 'ut': 0, 'z': 0, 'est': -300, 'edt': -240, 'cst': -360, 'cdt': -300, 'mst': -420, 'mdt': -360, 'pst': -480, 'pdt': -420, 'bst': 60, 'jst': 540, 'cet': 60, 'cest': 120};

/// Feed dates: ISO, or "Tue, 25 Dec 2026 10:00:00 +0000" and its many misspellings.
DateTime? feedDate(String? s) {
  if (s == null || s.trim().isEmpty) return null;
  final t = s.trim();
  final iso = DateTime.tryParse(t);
  if (iso != null) return iso.toLocal();
  final m = RegExp(r'(\d{1,2})\s+([A-Za-z]{3})[a-z]*\.?\s+(\d{2,4})(?:\s+(\d{1,2}):(\d{2})(?::(\d{2}))?)?\s*([+-]\d{2}:?\d{2}|[A-Za-z]{1,4})?').firstMatch(t);
  if (m == null) return null;
  final mon = _mon[m[2]!.toLowerCase()];
  if (mon == null) return null;
  var y = int.parse(m[3]!);
  if (y < 100) y += 2000;
  var off = 0;
  final z = (m[7] ?? '').toLowerCase();
  if (z.startsWith('+') || z.startsWith('-')) {
    final d = z.replaceAll(':', '');
    off = (int.parse(d.substring(1, 3)) * 60 + int.parse(d.substring(3, 5))) * (z.startsWith('-') ? -1 : 1);
  } else {
    off = _zones[z] ?? 0;
  }
  return DateTime.utc(y, mon, int.parse(m[1]!), int.parse(m[4] ?? '0'), int.parse(m[5] ?? '0'), int.parse(m[6] ?? '0')).subtract(Duration(minutes: off)).toLocal();
}

String _abs(String u, String base) {
  final x = Uri.tryParse(u.trim());
  if (x == null || u.trim().isEmpty) return '';
  return x.hasScheme ? x.toString() : (Uri.tryParse(base)?.resolveUri(x).toString() ?? '');
}

/// RSS, RDF, Atom or JSON feed. Null when it's none of them.
ParsedFeed? parseFeed(String body, String address) {
  final t = body.trimLeft().replaceFirst('\uFEFF', '');
  if (t.startsWith('{')) return _json(t, address);
  if (!t.startsWith('<') || RegExp(r'^\s*(<!doctype html|<html)', caseSensitive: false).hasMatch(t)) return null;
  XmlDocument d;
  try {
    d = XmlDocument.parse(_fix(t));
  } catch (_) {
    try {
      // Some feeds hold characters XML doesn't allow.
      d = XmlDocument.parse(_fix(t.replaceAll(RegExp('[\u0000-\u0008\u000b\u000c\u000e-\u001f]'), '')));
    } catch (_) {
      return null;
    }
  }
  final root = d.rootElement, name = root.name.local.toLowerCase();
  if (name == 'feed') return _atom(root, address);
  if (name == 'rss' || name == 'rdf') return _rss(root, address);
  return null;
}

// A bare "&" (and HTML's named characters) in a feed that should have been written properly.
String _fix(String s) => s.replaceAllMapped(RegExp(r'&(?!(?:#\d+|#x[0-9a-fA-F]+|amp|lt|gt|quot|apos);)(\w+;)?'), (m) {
  final n = m[1];
  if (n == null) return '&amp;';
  final c = hp.parseFragment('&$n').text ?? '';
  return c.startsWith('&') ? '&amp;$n' : c;
});

String _t(XmlElement? e) => e == null ? '' : e.innerText.trim();
Iterable<XmlElement> _kids(XmlElement e, String local) => e.childElements.where((x) => x.name.local.toLowerCase() == local);
XmlElement? _plainKid(XmlElement e, String local) => _kids(e, local).where((x) => (x.name.prefix ?? '').isEmpty).firstOrNull;

String _media(XmlElement e, String base) {
  String best = '';
  var w = -1;
  for (final x in e.descendantElements) {
    final p = x.name.prefix ?? '', l = x.name.local;
    if (p == 'media' && (l == 'content' || l == 'thumbnail')) {
      final u = x.getAttribute('url') ?? '', type = x.getAttribute('type') ?? '', medium = x.getAttribute('medium') ?? '';
      if (l == 'content' && medium != 'image' && !type.startsWith('image') && !RegExp(r'\.(jpe?g|png|webp|gif)', caseSensitive: false).hasMatch(u)) continue;
      final n = int.tryParse(x.getAttribute('width') ?? '') ?? 0;
      if (u.isNotEmpty && n > w) {
        best = u;
        w = n;
      }
    } else if (l == 'enclosure' && (x.getAttribute('type') ?? '').startsWith('image') && best.isEmpty) {
      best = x.getAttribute('url') ?? '';
    }
  }
  return best.isEmpty ? '' : largerPicture(_abs(best, base));
}

String _firstImage(String html) => imagesIn(html).where((u) => !RegExp(r'feedburner|/pixel|gravatar|emoji|/smil', caseSensitive: false).hasMatch(u)).firstOrNull ?? '';
String _sum(String html) {
  // Hacker News only sends addresses and numbers.
  if (RegExp(r'^\s*(<p>)?\s*Article URL:').hasMatch(html)) return '';
  final s = plain(html).replaceFirst(RegExp(r'\s*(The post .* appeared first on .*|\[(…|&#8230;|\.\.\.)\]|Read more.?|Continue reading.*|Comments)\s*$'), '').trim();
  return s.length > 420 ? '${s.substring(0, 418)}…' : s;
}

/// `<slash:comments>`, or Hacker News' "Points: 120 # Comments: 45".
int _talk(XmlElement i, String desc) {
  final c = i.childElements.where((x) => x.name.prefix == 'slash' && x.name.local == 'comments').map((x) => int.tryParse(_t(x)) ?? 0).firstOrNull ?? 0;
  var n = c;
  for (final m in RegExp(r'(?:Points|# Comments):\s*(\d+)').allMatches(desc)) {
    n += int.parse(m[1]!);
  }
  return n;
}

ParsedFeed _rss(XmlElement root, String address) {
  final ch = root.name.local.toLowerCase() == 'rss' ? _kids(root, 'channel').firstOrNull ?? root : root;
  final head = _kids(root, 'channel').firstOrNull ?? ch;
  final site = _abs(_t(_plainKid(head, 'link')), address);
  final items = [..._kids(ch, 'item'), if (ch != root) ..._kids(root, 'item')];
  return ParsedFeed(plain(_t(_plainKid(head, 'title'))), site, [
    for (final i in items)
      () {
        final guid = _t(_kids(i, 'guid').firstOrNull);
        var link = _t(_plainKid(i, 'link'));
        if (link.isEmpty) link = _t(_kids(i, 'origlink').firstOrNull);
        if (link.isEmpty && guid.startsWith('http')) link = guid;
        link = _abs(link, site.isEmpty ? address : site);
        final desc = _t(_plainKid(i, 'description')), full = _t(_kids(i, 'encoded').firstOrNull);
        final html = cleanHtml(full.length > desc.length ? full : desc, base: link.isEmpty ? address : link);
        final img = _media(i, address);
        return ParsedStory(
          id: guid.isEmpty ? link : guid, url: link, title: plain(_t(_plainKid(i, 'title'))), author: plain(_t(_kids(i, 'creator').firstOrNull ?? _plainKid(i, 'author'))),
          html: html, summary: _sum(desc.isEmpty ? full : desc), image: img.isNotEmpty ? img : _firstImage(html), published: feedDate(_t(_plainKid(i, 'pubdate'))) ?? feedDate(_t(_kids(i, 'date').firstOrNull)), comments: _talk(i, desc),
        );
      }(),
  ]);
}

ParsedFeed _atom(XmlElement root, String address) {
  String link(XmlElement e) {
    final ls = _kids(e, 'link').toList();
    final l = ls.where((x) => (x.getAttribute('rel') ?? 'alternate') == 'alternate').firstOrNull ?? ls.where((x) => x.getAttribute('rel') != 'self').firstOrNull;
    return l == null ? '' : _abs(l.getAttribute('href') ?? '', address);
  }

  String text(XmlElement? e) => e == null ? '' : (e.getAttribute('type') == 'xhtml' ? e.innerXml : e.innerText.trim());
  return ParsedFeed(plain(text(_plainKid(root, 'title'))), link(root), [
    for (final i in _kids(root, 'entry'))
      () {
        final u = link(i), c = text(_plainKid(i, 'content')), s = text(_plainKid(i, 'summary')), g = _t(_kids(i, 'description').firstOrNull);
        final desc = i.descendantElements.where((x) => x.name.local == 'description').map(_t).firstOrNull ?? g;
        final raw = c.isNotEmpty ? c : (s.isNotEmpty ? s : esc(desc).replaceAll('\n', '<br>'));
        final html = cleanHtml(raw, base: u.isEmpty ? address : u), img = _media(i, address);
        return ParsedStory(
          id: _t(_plainKid(i, 'id')).isEmpty ? u : _t(_plainKid(i, 'id')), url: u, title: plain(text(_plainKid(i, 'title'))), author: _kids(i, 'author').map((a) => _t(_plainKid(a, 'name'))).where((x) => x.isNotEmpty).join(', '),
          html: html, summary: _sum(s.isNotEmpty ? s : raw), image: img.isNotEmpty ? img : _firstImage(html), published: feedDate(_t(_plainKid(i, 'published'))) ?? feedDate(_t(_plainKid(i, 'updated'))),
        );
      }(),
  ]);
}

ParsedFeed? _json(String t, String address) {
  try {
    final j = jsonDecode(t) as Map;
    if (j['items'] is! List || !'${j['version']}'.contains('jsonfeed')) return null;
    return ParsedFeed('${j['title'] ?? ''}', '${j['home_page_url'] ?? ''}', [
      for (final i in (j['items'] as List).cast<Map>())
        () {
          final u = '${i['url'] ?? i['external_url'] ?? ''}', html = cleanHtml('${i['content_html'] ?? esc('${i['content_text'] ?? ''}')}', base: u);
          return ParsedStory(id: '${i['id'] ?? u}', url: u, title: '${i['title'] ?? ''}', author: '${(i['author'] as Map?)?['name'] ?? ''}', html: html, summary: _sum('${i['summary'] ?? html}'), image: '${i['image'] ?? i['banner_image'] ?? _firstImage(html)}', published: feedDate('${i['date_published'] ?? ''}'));
        }(),
    ]);
  } catch (_) {
    return null;
  }
}

/// Feeds a web page says it has.
List<({String url, String title})> feedLinks(String html, String address) {
  final d = hp.parse(html);
  final out = <({String url, String title})>[];
  for (final l in d.querySelectorAll('link[rel~="alternate"]')) {
    final type = (l.attributes['type'] ?? '').toLowerCase(), href = l.attributes['href'] ?? '';
    if (href.isEmpty || !(type.contains('rss') || type.contains('atom') || type.contains('feed+json'))) continue;
    if (RegExp(r'comments', caseSensitive: false).hasMatch('${l.attributes['title']} $href')) continue;
    final u = _abs(href, address);
    if (u.isNotEmpty && !out.any((x) => x.url == u)) out.add((url: u, title: l.attributes['title'] ?? ''));
  }
  return out;
}

/// OPML: the file feed readers use to hand feeds to each other.
List<({String url, String title, String section, String site})> parseOpml(String s) {
  final out = <({String url, String title, String section, String site})>[];
  void walk(XmlElement e, String section) {
    for (final o in e.childElements.where((x) => x.name.local == 'outline')) {
      final u = o.getAttribute('xmlUrl') ?? o.getAttribute('xmlurl'), t = o.getAttribute('title') ?? o.getAttribute('text') ?? '';
      if (u != null && u.startsWith('http')) {
        out.add((url: u, title: t, section: section, site: o.getAttribute('htmlUrl') ?? ''));
      } else {
        walk(o, t.isEmpty ? section : t);
      }
    }
  }

  final body = XmlDocument.parse(_fix(s)).rootElement.childElements.where((x) => x.name.local == 'body').firstOrNull;
  if (body != null) walk(body, '');
  return out;
}

String makeOpml(List<({String url, String title, String section, String site})> feeds) {
  final by = <String, List<({String url, String title, String section, String site})>>{};
  for (final f in feeds) {
    (by[f.section] ??= []).add(f);
  }
  final b = StringBuffer('<?xml version="1.0" encoding="UTF-8"?>\n<opml version="2.0">\n<head><title>Alcove</title></head>\n<body>\n');
  for (final e in by.entries) {
    b.write('<outline text="${esc(e.key)}" title="${esc(e.key)}">\n');
    for (final f in e.value) {
      b.write('  <outline type="rss" text="${esc(f.title)}" title="${esc(f.title)}" xmlUrl="${esc(f.url)}" htmlUrl="${esc(f.site)}"/>\n');
    }
    b.write('</outline>\n');
  }
  return '$b</body>\n</opml>\n';
}
