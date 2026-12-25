import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:html/dom.dart' as d;
import 'package:html/parser.dart' as hp;
import 'package:path/path.dart' as p;

import 'htmlx.dart';
import 'model.dart';
import 'paths.dart';
import 'store.dart';

/// An EPUB of a saved article or thread, for reading in Sable or any e-reader.
class Epub {
  static Future<String> make(Item i, String folder) async {
    final f = Store.I.files(i), out = Archive(), pics = <String>{};
    void text(String name, String s, {bool store = false}) {
      final b = utf8.encode(s);
      out.addFile(store ? ArchiveFile.noCompress(name, b.length, b) : ArchiveFile(name, b.length, b));
    }

    String local(String html) {
      final h = withLocalImages(html, f.local, prefix: '');
      for (final m in RegExp(r'src="images/([^"]+)"').allMatches(h)) {
        pics.add(m[1]!);
      }
      return h;
    }

    text('mimetype', 'application/epub+zip', store: true);
    text('META-INF/container.xml', '<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>');
    final chapters = <(String, String)>[];
    if (i.isThread) {
      final n = Store.I.threads.total(i.uid);
      const per = 50;
      for (var k = 0; k < n; k += per) {
        final b = StringBuffer();
        for (final x in Store.I.threads.read(i.uid, from: k, limit: per)) {
          final when = x['date'] == null ? '' : shortDate(DateTime.fromMillisecondsSinceEpoch(x['date'] as int));
          b.write('<div class="post"><p class="who"><b>${esc('${x['author']}')}</b> <span>${x['n'] == 0 ? '' : '#${x['n']} · '}$when</span></p>${local('${x['html']}')}</div>');
        }
        chapters.add(('Posts ${k + 1}–${(k + per).clamp(0, n)}', '$b'));
        await Future<void>.delayed(Duration.zero);
      }
    } else {
      final body = f.readingBody();
      for (final m in RegExp(r'src="images/([^"]+)"').allMatches(body)) {
        pics.add(m[1]!);
      }
      chapters.add((i.heading, body));
    }
    const css = 'body{line-height:1.5}img{max-width:100%;height:auto}blockquote{margin:1em 0 1em 1em;padding-left:.8em;border-left:2px solid #999}.who{margin-bottom:.2em}.who span{color:#777;font-size:.85em}.post{border-top:1px solid #bbb;padding:.8em 0}h1{line-height:1.2}';
    text('style.css', css);
    String page(String title, String body) => '<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE html>\n<html xmlns="http://www.w3.org/1999/xhtml"><head><title>${esc(title)}</title><link rel="stylesheet" type="text/css" href="style.css"/></head><body>${xhtml(body)}</body></html>';
    text('title.xhtml', page(i.heading, '<h1>${esc(i.heading)}</h1><p>${esc([if (i.byline.isNotEmpty) i.byline, i.site, if (i.published != null) shortDate(i.published!)].join(' · '))}</p><p><a href="${esc(i.url)}">${esc(i.url)}</a></p>'));
    for (var k = 0; k < chapters.length; k++) {
      text('c$k.xhtml', page(chapters[k].$1, i.isThread ? '<h2>${esc(chapters[k].$1)}</h2>${chapters[k].$2}' : chapters[k].$2));
    }
    text('nav.xhtml', '<?xml version="1.0" encoding="UTF-8"?>\n<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><head><title>Contents</title></head><body><nav epub:type="toc"><ol>${[for (var k = 0; k < chapters.length; k++) '<li><a href="c$k.xhtml">${esc(chapters[k].$1)}</a></li>'].join()}</ol></nav></body></html>');
    const types = {'jpg': 'image/jpeg', 'png': 'image/png', 'gif': 'image/gif', 'webp': 'image/webp', 'svg': 'image/svg+xml', 'avif': 'image/avif'};
    final have = [for (final x in pics) if (File(p.join(f.images, x)).existsSync()) x];
    for (final x in have) {
      final b = File(p.join(f.images, x)).readAsBytesSync();
      out.addFile(ArchiveFile.noCompress('images/$x', b.length, b));
    }
    final cover = f.local(i.thumb)?.split('/').last;
    text(
      'content.opf',
      '<?xml version="1.0" encoding="UTF-8"?>\n<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="id">alcove:${i.uid}</dc:identifier><dc:title>${esc(i.heading)}</dc:title><dc:language>en</dc:language>'
          '<dc:creator>${esc(i.byline.isEmpty ? i.site : i.byline)}</dc:creator><dc:source>${esc(i.url)}</dc:source><meta property="dcterms:modified">${DateTime.now().toUtc().toIso8601String().split('.').first}Z</meta></metadata><manifest>'
          '<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/><item id="css" href="style.css" media-type="text/css"/><item id="title" href="title.xhtml" media-type="application/xhtml+xml"/>'
          '${[for (var k = 0; k < chapters.length; k++) '<item id="c$k" href="c$k.xhtml" media-type="application/xhtml+xml"/>'].join()}'
          '${[for (var k = 0; k < have.length; k++) '<item id="p$k" href="images/${have[k]}" media-type="${types[have[k].split('.').last] ?? 'application/octet-stream'}"${have[k] == cover ? ' properties="cover-image"' : ''}/>'].join()}'
          '</manifest><spine><itemref idref="title"/>${[for (var k = 0; k < chapters.length; k++) '<itemref idref="c$k"/>'].join()}</spine></package>',
    );
    var name = safeFileName(i.heading);
    if (name.length > 100) name = name.substring(0, 100).trim();
    final path = uniquePath(p.join(folder, '$name.epub'));
    await writeFileSafely(path, ZipEncoder().encode(out));
    return path;
  }

  /// HTML as strict XML, which EPUB readers insist on.
  static String xhtml(String html) {
    final b = StringBuffer();
    const void_ = {'br', 'hr', 'img', 'wbr'};
    void go(d.Node n) {
      if (n is d.Text) {
        b.write(n.text.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;'));
      } else if (n is d.Element) {
        final t = n.localName == 'center' || n.localName == 'font' || n.localName == 'strike' || n.localName == 'tt' ? 'span' : n.localName!;
        b.write('<$t');
        n.attributes.forEach((k, v) {
          if (RegExp(r'^[a-z][a-z-]*$').hasMatch('$k') && k != 'loading') b.write(' $k="${esc(v)}"');
        });
        if (t == 'img' && !n.attributes.containsKey('alt')) b.write(' alt=""');
        if (void_.contains(t)) {
          b.write('/>');
          return;
        }
        b.write('>');
        n.nodes.forEach(go);
        b.write('</$t>');
      }
    }

    hp.parseFragment(html).nodes.forEach(go);
    return '$b';
  }
}

/// The Internet Archive's newest good copy of a page.
Future<({String url, DateTime at})?> archiveCopy(String url) async {
  final c = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final r = await (await c.getUrl(Uri.parse('https://archive.org/wayback/available?url=${Uri.encodeComponent(url)}'))).close().timeout(const Duration(seconds: 30));
    if (r.statusCode != 200) throw HttpException('it answered ${r.statusCode}');
    final j = jsonDecode(await utf8.decoder.bind(r).join()) as Map;
    final s = (j['archived_snapshots'] as Map?)?['closest'] as Map?;
    if (s == null || s['available'] != true) return null;
    final ts = '${s['timestamp']}';
    // "id_" asks for the page as it was, without the Archive's own bar on top.
    return (url: 'https://web.archive.org/web/${ts}id_/$url', at: DateTime.parse('${ts.substring(0, 8)}T${ts.substring(8)}'));
  } finally {
    c.close(force: true);
  }
}
