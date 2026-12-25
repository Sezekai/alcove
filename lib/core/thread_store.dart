import 'dart:convert';
import 'dart:io';

import 'htmlx.dart';
import 'item_files.dart';
import 'db.dart';
import 'model.dart';
import 'paths.dart';

/// A thread's posts. They're merged by post number, so fetching a page twice,
/// or on both the PC and the phone, never doubles anything. A post that was
/// edited keeps its old wording; one that was deleted stays, marked as gone.
class ThreadStore {
  ThreadStore(this.db);
  final Db db;

  static int? _ms(Object? iso) => DateTime.tryParse('${iso ?? ''}')?.millisecondsSinceEpoch;

  /// Takes in one page of posts. Returns how many were new.
  int merge(String item, List<Map<String, dynamic>> posts, {String starter = '', int page = 0, bool byNumber = false, bool whole = true}) {
    var fresh = 0;
    db.tx(() {
      final now = nowMs();
      final ids = <String>[];
      for (final p in posts) {
        final id = '${p['id']}';
        if (id.isEmpty) continue;
        ids.add(id);
        final n = (p['n'] as num?)?.toInt() ?? 0;
        final ord = byNumber ? n : (int.tryParse(id) ?? n);
        final html = cleanHtml('${p['html'] ?? ''}');
        final was = db.raw.select('SELECT html, old, gone FROM posts WHERE item=? AND id=?', [item, id]).firstOrNull;
        if (was == null) {
          fresh++;
          db.raw.execute('INSERT INTO posts(item,id,n,ord,page,author,date,edited,op,avatar,title,html,seen,extra) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?)', [
            item, id, n, ord, page, p['author'], _ms(p['date']) ?? p['dateMs'], _ms(p['edited']) ?? p['editedMs'],
            starter.isNotEmpty && p['author'] == starter ? 1 : 0, p['avatar'] ?? '', p['title'] ?? '', html, now, p['extra'] ?? '',
          ]);
          db.raw.execute('INSERT INTO words(item,post,title,body) VALUES(?,?,?,?)', [item, id, '${p['author'] ?? ''}', textOf(html)]);
        } else {
          final before = was['html'] as String? ?? '';
          var old = was['old'] as String? ?? '';
          if (textOf(before) != textOf(html)) {
            final l = old.isEmpty ? <dynamic>[] : jsonDecode(old) as List;
            l.add({'at': now, 'html': before});
            old = jsonEncode(l);
            db.raw.execute('DELETE FROM words WHERE item=? AND post=?', [item, id]);
            db.raw.execute('INSERT INTO words(item,post,title,body) VALUES(?,?,?,?)', [item, id, '${p['author'] ?? ''}', textOf(html)]);
          }
          db.raw.execute('UPDATE posts SET n=?, page=?, html=?, old=?, edited=COALESCE(?,edited), gone=0, avatar=CASE WHEN ?<>\'\' THEN ? ELSE avatar END WHERE item=? AND id=?', [
            n, page == 0 ? 1 : page, html, old, _ms(p['edited']) ?? p['editedMs'], p['avatar'] ?? '', p['avatar'] ?? '', item, id,
          ]);
        }
      }
      // Posts that should be between the first and last of this page but aren't there any more.
      if (whole && ids.length > 1) {
        final lo = db.raw.select('SELECT ord FROM posts WHERE item=? AND id=?', [item, ids.first]).first['ord'] as int;
        final hi = db.raw.select('SELECT ord FROM posts WHERE item=? AND id=?', [item, ids.last]).first['ord'] as int;
        final had = db.raw.select('SELECT id FROM posts WHERE item=? AND ord>? AND ord<? AND gone=0', [item, lo, hi]).map((r) => r['id'] as String);
        for (final g in had.where((x) => !ids.contains(x)).toList()) {
          db.raw.execute('UPDATE posts SET gone=1 WHERE item=? AND id=?', [item, g]);
        }
      }
    });
    return fresh;
  }

  int total(String item) => db.raw.select('SELECT COUNT(*) c FROM posts WHERE item=?', [item]).first['c'] as int;

  List<Map<String, dynamic>> read(String item, {int from = 0, int limit = 60, bool opOnly = false, String author = ''}) {
    final w = ['item=?', if (opOnly) 'op=1', if (author.isNotEmpty) 'author=?'].join(' AND ');
    return [
      for (final r in db.raw.select('SELECT * FROM posts WHERE $w ORDER BY ord LIMIT ? OFFSET ?', [item, if (author.isNotEmpty) author, limit, from])) Map<String, dynamic>.of(r),
    ];
  }

  /// Where a post sits in the thread, counting from 0.
  int indexOf(String item, String id, {bool opOnly = false}) {
    final r = db.raw.select('SELECT ord FROM posts WHERE item=? AND id=?', [item, id]).firstOrNull;
    if (r == null) return 0;
    return db.raw.select('SELECT COUNT(*) c FROM posts WHERE item=? AND ord<?${opOnly ? ' AND op=1' : ''}', [item, r['ord']]).first['c'] as int;
  }

  Set<String> images(String item, {int? page}) {
    final out = <String>{};
    for (final r in db.raw.select('SELECT html, avatar FROM posts WHERE item=?${page == null ? '' : ' AND page=?'}', [item, ?page])) {
      out.addAll(imagesIn(r['html'] as String? ?? ''));
      final a = r['avatar'] as String? ?? '';
      if (a.isNotEmpty) out.add(a);
    }
    return out;
  }

  static const perPage = 50;

  /// Writes the thread out as pages any browser can open, plus posts.json.
  Future<void> write(Item i, ItemFiles f) async {
    final n = total(i.uid), pages = (n / perPage).ceil().clamp(1, 100000);
    String two(int x) => x.toString().padLeft(2, '0');
    String when(int? ms) {
      if (ms == null) return '';
      final d = DateTime.fromMillisecondsSinceEpoch(ms);
      return '${shortDate(d)}, ${two(d.hour)}:${two(d.minute)}';
    }

    String name(int p) => 'page-${p.toString().padLeft(3, '0')}.html';
    final all = StringBuffer('[');
    var first = true;
    for (var p = 1; p <= pages; p++) {
      final posts = read(i.uid, from: (p - 1) * perPage, limit: perPage);
      final nav =
          '<nav>${p > 1 ? '<a href="${name(p - 1)}">Previous page</a>' : ''}<a href="index.html">All pages</a><span>Page $p of $pages</span>${p < pages ? '<a href="${name(p + 1)}">Next page</a>' : ''}</nav>';
      final b = StringBuffer('<h1>${esc(i.title)}</h1>$nav');
      for (final x in posts) {
        final av = f.local(x['avatar'] as String? ?? '');
        b.write(
          '<article class="post${x['gone'] == 1 ? ' gone' : ''}" id="post-${esc('${x['id']}')}"><div class="who">${av == null ? '' : '<img src="$av" alt="">'}<div>${esc('${x['author'] ?? ''}')}'
          '${x['op'] == 1 ? ' <span class="op">Original poster</span>' : ''}<br><span>${x['n'] == 0 ? '' : '#${x['n']} · '}${when(x['date'] as int?)}${x['gone'] == 1 ? ' · no longer on the site' : ''}</span></div></div>'
          '${withLocalImages(x['html'] as String? ?? '', f.local)}</article>\n',
        );
        final m = {
          'id': x['id'], 'n': x['n'], 'author': x['author'], 'dateMs': x['date'], 'editedMs': x['edited'], 'avatar': x['avatar'], 'title': x['title'], 'html': x['html'], 'page': x['page'],
          if (x['op'] == 1) 'op': 1, if (x['gone'] == 1) 'gone': 1, if ((x['old'] as String? ?? '').isNotEmpty) 'old': x['old'], if ((x['extra'] as String? ?? '').isNotEmpty) 'extra': x['extra'],
        };
        all.write('${first ? '' : ',\n'}${jsonEncode(m)}');
        first = false;
      }
      b.write(nav);
      writeStringSafelySync(f.file(name(p)).path, ItemFiles.shell('${i.title} – page $p', b.toString()));
      if (p % 10 == 0) await Future<void>.delayed(Duration.zero); // lets the window breathe
    }
    all.write(']');
    writeStringSafelySync(f.file('posts.json').path, all.toString());
    final idx = StringBuffer('<h1>${esc(i.title)}</h1><p class="by">${esc(i.site)} · started by ${esc(i.byline)} · ${count(n)} posts<br><a href="${esc(i.url)}">${esc(i.url)}</a></p><nav>');
    for (var p = 1; p <= pages; p++) {
      idx.write('<a href="${name(p)}">$p</a>');
    }
    idx.write('</nav>');
    writeStringSafelySync(f.file('index.html').path, ItemFiles.shell(i.title, idx.toString(), url: i.url));
  }

  /// Brings in posts.json from a copy made on the other device.
  void importJson(String item, File posts, {bool byNumber = false}) {
    if (!posts.existsSync()) return;
    final l = (jsonDecode(posts.readAsStringSync()) as List).cast<Map<String, dynamic>>();
    for (var i = 0; i < l.length; i += 200) {
      final part = l.sublist(i, (i + 200).clamp(0, l.length));
      for (final p in part) {
        // A post both devices have only changes when the other one saw a later edit.
        final mine = db.raw.select('SELECT edited, html FROM posts WHERE item=? AND id=?', [item, '${p['id']}']).firstOrNull;
        final later = ((p['editedMs'] as num?) ?? 0) > ((mine?['edited'] as int?) ?? 0);
        if (mine == null || later) {
          merge(item, [p], starter: p['op'] == 1 ? '${p['author']}' : '', page: (p['page'] as num?)?.toInt() ?? 0, byNumber: byNumber, whole: false);
        }
        if (p['gone'] == 1 || p['old'] != null) {
          db.raw.execute('UPDATE posts SET gone=MAX(gone,?), old=CASE WHEN old=\'\' THEN ? ELSE old END WHERE item=? AND id=?', [p['gone'] ?? 0, p['old'] ?? '', item, '${p['id']}']);
        }
      }
    }
  }
}
