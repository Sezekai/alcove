import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'htmlx.dart';
import 'model.dart';
import 'paths.dart';

/// A saved item's folder. Everything in it opens in any browser without Alcove:
///
///     details.json      address, tags, notes, dates
///     reading.html      the clean version (or index.html + page-001.html… for a thread)
///     full-page.html    the whole page as it looked
///     phone-page.html   the site's phone version, when asked for
///     images\           each picture once
///     images.json       which picture came from which address
///     posts.json        a thread's posts, as data
class ItemFiles {
  ItemFiles(this.dir);
  final String dir;

  static final Map<String, Map<String, String>> _maps = {};

  String get images => p.join(dir, 'images');
  File file(String n) => File(p.join(dir, n));
  bool has(String n) => file(n).existsSync();

  Map<String, String> get map => _maps[dir] ??= () {
    try {
      return (jsonDecode(file('images.json').readAsStringSync()) as Map).cast<String, String>();
    } catch (_) {
      return <String, String>{};
    }
  }();

  static void forget(String dir) => _maps.remove(dir);

  void saveMap() {
    if (map.isNotEmpty) writeStringSafelySync(file('images.json').path, jsonEncode(map));
  }

  String? local(String url) {
    final f = map[url];
    return f == null ? null : 'images/$f';
  }

  static String extFor(String type, String url, List<int> bytes) {
    if (bytes.length > 12) {
      if (bytes[0] == 0xff && bytes[1] == 0xd8) return 'jpg';
      if (bytes[0] == 0x89 && bytes[1] == 0x50) return 'png';
      if (bytes[0] == 0x47 && bytes[1] == 0x49) return 'gif';
      if (bytes[0] == 0x52 && bytes[8] == 0x57 && bytes[9] == 0x45) return 'webp';
      if (bytes[4] == 0x66 && bytes[5] == 0x74 && bytes[6] == 0x79 && bytes[7] == 0x70) return 'avif';
    }
    if (type == 'image/svg+xml') return 'svg';
    if (type.startsWith('image/')) return type.substring(6).replaceAll(RegExp(r'[^a-z0-9]'), '');
    return '';
  }

  /// Keeps a picture and remembers its address. Returns false when what came back isn't a picture.
  Future<bool> addImage(String url, String type, List<int> bytes) async {
    final ext = extFor(type, url, bytes);
    if (ext.isEmpty || bytes.length < 40) return false;
    final name = '${sha1.convert(bytes).toString().substring(0, 16)}.$ext';
    final f = File(p.join(images, name));
    if (!await f.exists()) await writeFileSafely(f.path, bytes);
    map[url] = name;
    return true;
  }

  int bytes({bool textOnly = false}) {
    var n = 0;
    final d = Directory(dir);
    if (!d.existsSync()) return 0;
    for (final f in d.listSync(recursive: true).whereType<File>()) {
      if (textOnly && !isText(p.relative(f.path, from: dir))) continue;
      n += f.lengthSync();
    }
    return n;
  }

  /// What a "text only" copy keeps.
  static bool isText(String rel) => !rel.startsWith('images') && rel != 'full-page.html' && rel != 'phone-page.html' && !rel.startsWith('file.');

  /// A new folder for an item: site, then date and title. Never one that's already used.
  static String placeFor(String site, String title, DateTime at) {
    String two(int n) => n.toString().padLeft(2, '0');
    var t = safeFileName(title).replaceAll(RegExp(r'[. ]+$'), '');
    if (t.length > 70) t = t.substring(0, 70).trim();
    final base = p.join(safeFileName(site.isEmpty ? 'other' : site), '${at.year}-${two(at.month)}-${two(at.day)} $t');
    var rel = base;
    for (var i = 2; Directory(p.join(AppPaths.I.library, rel)).existsSync(); i++) {
      rel = '$base ($i)';
    }
    return rel;
  }

  void writeDetails(Item i) => writeStringSafelySync(
    file('details.json').path,
    const JsonEncoder.withIndent('  ').convert({
      'alcove': 1, 'uid': i.uid, 'kind': i.kind, if (i.network.isNotEmpty) 'network': i.network, 'url': i.url, 'title': i.title, 'site': i.site, 'byline': i.byline,
      'published': i.published?.toIso8601String(), 'added': i.added.toIso8601String(), 'saved': i.saved?.toIso8601String(), 'tags': i.tags, 'folders': i.folders, 'note': i.note,
      'favourite': i.fav, 'read': i.read, 'excerpt': i.excerpt, 'words': i.words, 'source': i.source, 'meta': i.meta, 'content': i.content,
    }),
  );

  static const bodyStart = '<!--alcove:body-->', bodyEnd = '<!--/alcove:body-->';

  /// The clean version's text, as it was written into reading.html.
  String readingBody() {
    try {
      final s = file('reading.html').readAsStringSync();
      final a = s.indexOf(bodyStart), b = s.lastIndexOf(bodyEnd);
      return a < 0 || b < 0 ? '' : s.substring(a + bodyStart.length, b);
    } catch (_) {
      return '';
    }
  }

  static const _css = '''
:root{color-scheme:dark light}body{margin:0;background:#101317;color:#e4dfd4;font:18px/1.65 Georgia,"Source Serif 4",serif}main{max-width:44rem;margin:0 auto;padding:2.5rem 1.25rem 5rem}
h1{font-size:2.1rem;line-height:1.15;margin:0 0 .6rem}h2,h3,h4{line-height:1.25}a{color:#ff9a80}img{max-width:100%;height:auto}figure{margin:1.5rem 0}figcaption,.by,.meta{color:#a9adb3;font:14px/1.5 system-ui,sans-serif}
blockquote{margin:1rem 0;padding:.1rem 0 .1rem 1rem;border-left:1px solid #6b6f76;color:#c9c5bb}cite{display:block;font:600 13px system-ui,sans-serif;font-style:normal;color:#a9adb3}pre{overflow:auto;background:#181c21;padding:1rem}table{border-collapse:collapse;max-width:100%}td,th{border:1px solid #3a3f46;padding:.35rem .6rem}
hr,.rule{border:0;border-top:1px solid #3a3f46;margin:1.5rem 0}article.post{border-top:1px solid #3a3f46;padding:1.1rem 0}.who{display:flex;gap:.6rem;align-items:center;font:600 15px system-ui,sans-serif}.who img{width:36px;height:36px;border-radius:50%;object-fit:cover}.who span{color:#a9adb3;font-weight:400;font-size:13px}.who .op{color:#ff7a5c}
nav{font:15px system-ui,sans-serif;display:flex;flex-wrap:wrap;gap:.4rem .9rem;margin:1rem 0}.al-embed{display:inline-flex;align-items:center;gap:.7rem;border:1px solid #3a3f46;padding:.5rem .8rem;margin:.4rem 0;font:14px system-ui,sans-serif;text-decoration:none}.al-embed img{height:64px}img[data-smilie]{height:1.4em;vertical-align:middle}
.al-spoiler{background:#3a3f46;color:transparent}.al-spoiler:hover{color:inherit}.gone{opacity:.75}
@media (prefers-color-scheme:light){body{background:#f6f1e7;color:#22201c}a{color:#9c2f16}blockquote{color:#4b463e}pre{background:#ebe4d6}}
''';

  static String shell(String title, String body, {String url = '', String lang = ''}) =>
      '<!doctype html>\n<html${lang.isEmpty ? '' : ' lang="${esc(lang)}"'}>\n<head>\n<meta charset="utf-8">\n<meta name="viewport" content="width=device-width,initial-scale=1">\n'
      '<meta http-equiv="Content-Security-Policy" content="default-src \'self\' data: file:; script-src \'none\'; style-src \'unsafe-inline\'">\n'
      '<title>${esc(title)}</title>\n${url.isEmpty ? '' : '<link rel="canonical" href="${esc(url)}">\n'}<style>$_css</style>\n</head>\n<body>\n<main>\n$body\n</main>\n</body>\n</html>\n';

  void writeReading(Item i, String html, {String lang = ''}) {
    final by = [if (i.byline.isNotEmpty) i.byline, i.site, if (i.published != null) shortDate(i.published!)].map(esc).join(' · ');
    writeStringSafelySync(
      file('reading.html').path,
      shell(i.title, '<h1>${esc(i.title)}</h1>\n<p class="by">$by<br><a href="${esc(i.url)}">${esc(i.url)}</a></p>\n<div class="rule"></div>\n$bodyStart${withLocalImages(html, local)}$bodyEnd', url: i.url, lang: lang),
    );
  }
}
