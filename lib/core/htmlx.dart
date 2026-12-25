import 'package:html/dom.dart';
import 'package:html/parser.dart' as hp;

/// Keeping HTML from the web safe and plain: only parts that show words and
/// pictures get through. (The page reader already tidies pages; this is the
/// second lock, and the only one for feeds and newsletters.)

const _keep = {
  'a', 'abbr', 'article', 'aside', 'b', 'blockquote', 'br', 'caption', 'cite', 'code', 'dd', 'del', 'details', 'dfn', 'div', 'dl', 'dt', 'em', 'figcaption', 'figure',
  'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'hr', 'i', 'img', 'ins', 'kbd', 'li', 'mark', 'ol', 'p', 'picture', 'pre', 'q', 'rp', 'rt', 'ruby', 's', 'samp', 'section', 'small', 'span',
  'strike', 'strong', 'sub', 'summary', 'sup', 'table', 'tbody', 'td', 'tfoot', 'th', 'thead', 'time', 'tr', 'tt', 'u', 'ul', 'var', 'wbr', 'center', 'font',
};
const _drop = {'script', 'style', 'iframe', 'object', 'embed', 'form', 'input', 'button', 'select', 'textarea', 'link', 'meta', 'base', 'svg', 'math', 'template', 'noscript', 'canvas', 'audio', 'video', 'source', 'head', 'title'};
const _attrs = {'href', 'src', 'alt', 'title', 'colspan', 'rowspan', 'width', 'height', 'datetime', 'start', 'lang', 'dir', 'class', 'data-kind', 'data-post', 'data-smilie', 'data-author'};

String cleanHtml(String html, {String base = ''}) {
  final f = hp.parseFragment(html);
  _clean(f, base.isEmpty ? null : Uri.tryParse(base));
  return f.outerHtml.trim();
}

void _clean(Node node, Uri? base) {
  for (final n in node.nodes.toList()) {
    if (n is Comment || n is DocumentType) {
      n.remove();
      continue;
    }
    if (n is! Element) continue;
    final t = n.localName ?? '';
    if (_drop.contains(t)) {
      n.remove();
      continue;
    }
    _clean(n, base);
    if (!_keep.contains(t)) {
      // An unknown wrapper goes; what it holds stays.
      final at = node.nodes.indexOf(n), kids = n.nodes.toList();
      n.remove();
      node.nodes.insertAll(at, kids);
      continue;
    }
    n.attributes.removeWhere((k, v) => !_attrs.contains('$k'.toLowerCase()));
    if (n.attributes['class'] != null) {
      final c = n.attributes['class']!.split(RegExp(r'\s+')).where((x) => x.startsWith('al-')).join(' ');
      c.isEmpty ? n.attributes.remove('class') : n.attributes['class'] = c;
    }
    for (final a in ['href', 'src']) {
      final v = n.attributes[a];
      if (v == null) continue;
      Uri? u = Uri.tryParse(v.trim());
      if (u != null && base != null && !u.hasScheme) u = base.resolveUri(u);
      final ok = u != null && (u.scheme == 'http' || u.scheme == 'https' || (a == 'href' && u.scheme == 'mailto') || (a == 'src' && v.startsWith('data:image/') && !v.startsWith('data:image/svg')));
      if (ok) {
        n.attributes[a] = v.startsWith('data:') ? v : u.toString();
      } else {
        n.attributes.remove(a);
      }
    }
    if (t == 'img') {
      final w = int.tryParse(n.attributes['width'] ?? ''), h = int.tryParse(n.attributes['height'] ?? '');
      // No address, or a one-dot tracking picture.
      if (n.attributes['src'] == null || (w != null && w <= 2) || (h != null && h <= 2)) n.remove();
    }
  }
}

final _space = RegExp(r'[ \t\u00a0]+'), _lines = RegExp(r'\s*\n\s*');

/// The words alone, for search and summaries.
String textOf(String html) {
  if (html.isEmpty) return '';
  final f = hp.parseFragment(html.replaceAll(RegExp(r'<br\s*/?>|</(p|div|li|h\d|blockquote|tr)>', caseSensitive: false), '\n'));
  return (f.text ?? '').replaceAll(_space, ' ').replaceAll(_lines, '\n').trim();
}

String plain(String s) => textOf(s).replaceAll('\n', ' ');

/// Every picture address in some HTML, in order.
List<String> imagesIn(String html) => [
  for (final m in RegExp(r'<img\b[^>]*?\ssrc="([^"]+)"', caseSensitive: false).allMatches(html))
    if (!m[1]!.startsWith('data:')) unesc(m[1]!),
];

/// Points pictures at the copies kept beside the page. A picture that wasn't
/// kept becomes a link to where it was.
String withLocalImages(String html, String? Function(String url) local, {String prefix = ''}) => html.replaceAllMapped(RegExp(r'<img\b([^>]*?)\ssrc="([^"]+)"([^>]*)>', caseSensitive: false), (m) {
  final url = unesc(m[2]!);
  if (url.startsWith('data:')) return m[0]!;
  final f = local(url);
  if (f != null) return '<img${m[1]} src="$prefix${esc(f)}"${m[3]} loading="lazy">';
  return m[0]!.contains('data-smilie') ? '' : '<a class="al-missing" href="${esc(url)}">Picture (not kept)</a>';
});

String esc(String s) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');
String unesc(String s) => s.replaceAll('&quot;', '"').replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&#39;', "'").replaceAll('&amp;', '&');
