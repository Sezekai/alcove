import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'db.dart';
import 'item_files.dart';
import 'log.dart';
import 'model.dart';
import 'paths.dart';
import 'platform.dart';
import 'recycle.dart';
import 'thread_store.dart';
import 'urls.dart';

/// What the library is showing: filters that combine, each with its opposite.
class Query {
  String text = '';

  /// filter -> true (is) or false (is not). Missing: doesn't matter.
  final Map<String, bool> flags = {};
  final Map<String, bool> kinds = {};
  final Map<String, bool> tags = {};
  final Map<String, bool> sites = {};
  String folder = '';
  String sort = 'saved';
  bool desc = true;

  static const flagNames = {
    'fav': ('Favourites', 'Not favourites'),
    'read': ('Read', 'Unread'),
    'saved': ('Saved copies', 'Links only'),
    'follow': ('Followed threads', 'Not followed'),
    'new': ('With new replies', 'No new replies'),
    'dead': ('Gone from the web', 'Still on the web'),
    'note': ('With a note', 'No note'),
    'here': ('On this device', 'Not on this device'),
  };
  static const kindNames = {'article': 'Articles', 'thread': 'Threads', 'post': 'Posts', 'video': 'Videos', 'file': 'Files'};
  static const sorts = {'saved': 'Date saved', 'added': 'Date bookmarked', 'published': 'Date published', 'title': 'Title', 'site': 'Site', 'words': 'Length', 'size': 'Size', 'opened': 'Last opened'};

  bool get active => flags.isNotEmpty || kinds.isNotEmpty || tags.isNotEmpty || sites.isNotEmpty || folder.isNotEmpty;
  int get activeCount => flags.length + kinds.length + tags.length + sites.length + (folder.isEmpty ? 0 : 1);
  void clear() {
    flags.clear();
    kinds.clear();
    tags.clear();
    sites.clear();
    folder = '';
  }

  /// Off → is → is not → off.
  static void cycle(Map<String, bool> m, String k) => m[k] == null ? m[k] = true : (m[k]! ? m[k] = false : m.remove(k));
}

class Hit {
  Hit(this.item, this.post, this.snippet, this.author);
  final Item item;
  final String post, snippet, author;
}

/// The library: everything saved, and everything waiting to be decided.
class Store extends ChangeNotifier {
  Store(this.db) : threads = ThreadStore(db);
  static late Store I;
  final Db db;
  final ThreadStore threads;

  void changed() => notifyListeners();

  static const _cols = 'items.*, local.content l_content, local.dir l_dir, local.mode l_mode, local.bytes l_bytes, local.want l_want';
  static const _from = 'FROM items LEFT JOIN local ON local.uid=items.uid';

  Item? item(String uid) {
    final r = db.raw.select('SELECT $_cols $_from WHERE items.uid=? AND deleted=0', [uid]).firstOrNull;
    return r == null ? null : Item.of(r);
  }

  Item? byUrl(String url) {
    final r = db.raw.select('SELECT $_cols $_from WHERE canon=? AND deleted=0', [canon(url)]).firstOrNull;
    return r == null ? null : Item.of(r);
  }

  List<Item> list(Query q) {
    final w = <String>['deleted=0'], a = <Object?>[];
    void flag(String k, String yes) {
      final v = q.flags[k];
      if (v != null) w.add(v ? '($yes)' : 'NOT ($yes)');
    }

    flag('fav', 'fav=1');
    flag('read', 'read=1');
    flag('saved', "saved IS NOT NULL");
    flag('follow', "COALESCE(json_extract(meta,'\$.follow'),'off')<>'off'");
    flag('new', "COALESCE(json_extract(meta,'\$.new'),0)>0");
    flag('dead', 'dead=1');
    flag('note', "note<>''");
    flag('here', "COALESCE(local.content,'')<>''");
    void group(Map<String, bool> m, String col) {
      final yes = m.keys.where((k) => m[k]!).toList(), no = m.keys.where((k) => !m[k]!).toList();
      if (yes.isNotEmpty) w.add('$col IN (${List.filled(yes.length, '?').join(',')})');
      if (no.isNotEmpty) w.add('$col NOT IN (${List.filled(no.length, '?').join(',')})');
      a
        ..addAll(yes)
        ..addAll(no);
    }

    group(q.kinds, 'kind');
    group(q.sites, 'site');
    for (final e in q.tags.entries) {
      w.add('${e.value ? '' : 'NOT '}EXISTS(SELECT 1 FROM json_each(tags) WHERE value=?)');
      a.add(e.key);
    }
    if (q.folder.isNotEmpty) {
      w.add("EXISTS(SELECT 1 FROM json_each(folders) WHERE value=? OR value LIKE ? ESCAPE '\\')");
      a
        ..add(q.folder)
        ..add('${q.folder.replaceAll(RegExp(r'([%_\\])'), r'\$1')} / %');
    }
    if (q.text.trim().isNotEmpty) {
      final m = match(q.text);
      w.add('(items.uid IN (SELECT item FROM words WHERE words MATCH ?) OR title LIKE ? OR url LIKE ? OR note LIKE ?)');
      final like = '%${q.text.trim()}%';
      a.addAll([m, like, like, like]);
    }
    final col = switch (q.sort) {
      'title' => 'title COLLATE NOCASE',
      'site' => 'site COLLATE NOCASE',
      'opened' => "COALESCE(json_extract(place,'\$.when'),0)",
      'saved' => 'COALESCE(saved, added)',
      _ => q.sort,
    };
    return [for (final r in db.raw.select('SELECT $_cols $_from WHERE ${w.join(' AND ')} ORDER BY $col ${q.desc ? 'DESC' : 'ASC'}, items.uid', a)) Item.of(r)];
  }

  int get itemCount => db.raw.select('SELECT COUNT(*) c FROM items WHERE deleted=0').first['c'] as int;

  /// Words typed into the search box, made safe for the index: each word must
  /// be there, and the last may be unfinished. "Quoted words" stay together.
  static String match(String s) {
    final parts = <String>[];
    for (final m in RegExp(r'"([^"]+)"|(\S+)').allMatches(s)) {
      final t = (m[1] ?? m[2]!).replaceAll('"', '').trim();
      if (t.isNotEmpty) parts.add('"$t"${m[1] == null ? '*' : ''}');
    }
    return parts.isEmpty ? '""' : parts.join(' ');
  }

  /// Everywhere the words appear, best first, each with the bit of text around them.
  List<Hit> search(String s, {int limit = 80, String? inItem}) {
    if (s.trim().isEmpty) return [];
    try {
      final rs = db.raw.select(
        "SELECT item, post, title, snippet(words, 3, '\u0001', '\u0002', '…', 24) snip FROM words WHERE words MATCH ?${inItem == null ? '' : ' AND item=?'} ORDER BY bm25(words, 0, 0, 6, 1) LIMIT ?",
        [match(s), ?inItem, limit],
      );
      final cache = <String, Item?>{};
      return [
        for (final r in rs)
          if (cache.putIfAbsent(r['item'] as String, () => item(r['item'] as String)) case final Item i)
            Hit(i, r['post'] as String? ?? '', r['snip'] as String? ?? '', (r['post'] as String? ?? '').isEmpty ? '' : r['title'] as String? ?? ''),
      ];
    } catch (e) {
      AppLog.I.fileOnly('Search "$s": $e');
      return [];
    }
  }

  void index(String uid, String title, String body) {
    db.raw.execute("DELETE FROM words WHERE item=? AND post=''", [uid]);
    db.raw.execute("INSERT INTO words(item,post,title,body) VALUES(?,'',?,?)", [uid, title, body]);
  }

  List<(String, int)> tags() => [for (final r in db.raw.select('SELECT j.value v, COUNT(*) c FROM items, json_each(items.tags) j WHERE deleted=0 GROUP BY v ORDER BY v COLLATE NOCASE')) (r['v'] as String, r['c'] as int)];
  List<(String, int)> folders() => [for (final r in db.raw.select('SELECT j.value v, COUNT(*) c FROM items, json_each(items.folders) j WHERE deleted=0 GROUP BY v ORDER BY v COLLATE NOCASE')) (r['v'] as String, r['c'] as int)];
  List<(String, int)> sites() => [for (final r in db.raw.select("SELECT site v, COUNT(*) c FROM items WHERE deleted=0 AND site<>'' GROUP BY site ORDER BY c DESC, v")) (r['v'] as String, r['c'] as int)];

  /* ---- changing things ---- */

  void history(String what, String text, {String uid = '', Map<String, Object?>? undo}) {
    db.raw.execute('INSERT INTO history(at,what,uid,text,undo) VALUES(?,?,?,?,?)', [nowMs(), what, uid, text, undo == null ? '' : jsonEncode(undo)]);
    db.raw.execute('DELETE FROM history WHERE id < (SELECT MAX(id) FROM history) - 5000');
  }

  /// Adds a page to the library (or finds the one already there, joining folders, tags and notes).
  Item add(String url, {String title = '', String source = '', List<String> tags = const [], List<String> folders = const [], String note = '', DateTime? added, String thumb = '', bool linkOnly = false}) {
    final have = byUrl(url);
    if (have != null) {
      final f = <String, Object?>{};
      final t = {...have.tags, ...tags}.toList(), d = {...have.folders, ...folders}.toList();
      if (t.length != have.tags.length) f['tags'] = t;
      if (d.length != have.folders.length) f['folders'] = d;
      if (note.isNotEmpty && !have.note.contains(note)) f['note'] = [have.note, note].where((x) => x.isNotEmpty).join('\n\n');
      if (added != null && added.isBefore(have.added)) f['added'] = added.millisecondsSinceEpoch;
      if (have.linkOnly && !linkOnly) f['linkOnly'] = 0;
      if (f.isNotEmpty) db.put('items', have.uid, f);
      notifyListeners();
      return item(have.uid)!;
    }
    final uid = newUid();
    db.put('items', uid, {
      'kind': guessKind(url), 'url': url, 'canon': canon(url), 'title': title, 'site': hostOf(url), 'source': source, 'tags': tags, 'folders': folders, 'note': note,
      'added': (added ?? DateTime.now()).millisecondsSinceEpoch, 'thumb': thumb, 'linkOnly': linkOnly ? 1 : 0, 'deleted': 0,
    });
    index(uid, title, '$url $note');
    notifyListeners();
    return item(uid)!;
  }

  void set(String uid, Map<String, Object?> fields, {bool quiet = false}) {
    db.put('items', uid, fields);
    if (fields.containsKey('note') || fields.containsKey('title')) {
      final i = item(uid);
      if (i != null && i.kind != 'thread') {
        final b = db.raw.select("SELECT body FROM words WHERE item=? AND post=''", [uid]).firstOrNull?['body'] as String? ?? '';
        index(uid, i.title, b);
      }
    }
    if (!quiet) notifyListeners();
  }

  void setMeta(String uid, Map<String, Object?> change, {bool quiet = false}) {
    final i = item(uid);
    if (i == null) return;
    final m = {...i.meta, ...change}..removeWhere((k, v) => v == null);
    set(uid, {'meta': m}, quiet: quiet);
  }

  void toggleFav(Item i) => set(i.uid, {'fav': i.fav ? 0 : 1});
  void setRead(Item i, bool v) => set(i.uid, {'read': v ? 1 : 0});

  void setPlace(String uid, Map<String, Object?> place) => set(uid, {
    'place': {...place, 'when': nowMs()},
  }, quiet: true);

  void setLocal(String uid, {required String content, required String dir, String mode = 'full', int bytes = 0}) => db.raw.execute(
    'INSERT INTO local(uid,content,dir,mode,bytes) VALUES(?,?,?,?,?) ON CONFLICT(uid) DO UPDATE SET content=excluded.content, dir=excluded.dir, mode=excluded.mode, bytes=excluded.bytes',
    [uid, content, dir, mode, bytes],
  );

  String folderOf(Item i) => p.join(AppPaths.I.library, i.dir);
  ItemFiles files(Item i) => ItemFiles(folderOf(i));

  /// Removes items from the library. On the PC their folders go to the Recycle
  /// Bin first; if that fails, the item stays.
  Future<int> remove(List<Item> items) async {
    var n = 0;
    for (final i in items) {
      try {
        if (i.dir.isNotEmpty) await toRecycleBin(folderOf(i));
      } catch (e) {
        AppLog.I.error('${i.heading} wasn\'t removed', e);
        continue;
      }
      db.tx(() {
        db.put('items', i.uid, {'deleted': 1});
        db.raw.execute('DELETE FROM local WHERE uid=?', [i.uid]);
        db.raw.execute('DELETE FROM words WHERE item=?', [i.uid]);
        db.raw.execute('DELETE FROM posts WHERE item=?', [i.uid]);
        db.raw.execute('DELETE FROM queue WHERE uid=?', [i.uid]);
        history('removed', 'Removed ${i.heading}${isPhone || i.dir.isEmpty ? '' : ' (its folder is in the Recycle Bin)'}', uid: i.uid, undo: i.dir.isEmpty ? {'kind': 'unremove', 'uid': i.uid} : null);
      });
      n++;
    }
    notifyListeners();
    return n;
  }

  /// The other device removed these: this device's copies go too.
  Future<void> afterRemoteRemovals(Iterable<String> uids) async {
    for (final u in uids) {
      final r = db.raw.select('SELECT items.title, local.dir FROM items JOIN local ON local.uid=items.uid WHERE items.uid=? AND deleted=1', [u]).firstOrNull;
      if (r == null) continue;
      final d = r['dir'] as String? ?? '';
      try {
        if (d.isNotEmpty) await toRecycleBin(p.join(AppPaths.I.library, d));
        db.raw.execute('DELETE FROM local WHERE uid=?', [u]);
        db.raw.execute('DELETE FROM words WHERE item=?', [u]);
        db.raw.execute('DELETE FROM posts WHERE item=?', [u]);
      } catch (e) {
        AppLog.I.warn('${r['title']} was removed on the other device, but its folder here couldn\'t be: $e');
      }
    }
  }

  List<Map<String, Object?>> historyList({int limit = 400}) => [for (final r in db.raw.select('SELECT * FROM history ORDER BY id DESC LIMIT ?', [limit])) Map.of(r)];

  /// Undoes one step from History. Returns what happened, in words.
  String undo(int id) {
    final r = db.raw.select('SELECT * FROM history WHERE id=?', [id]).firstOrNull;
    if (r == null || r['undone'] == 1 || (r['undo'] as String).isEmpty) return 'That can\'t be undone.';
    final u = jsonDecode(r['undo'] as String) as Map;
    String said;
    switch (u['kind']) {
      case 'inbox':
        final l = (u['rows'] as List).cast<Map>();
        db.tx(() {
          for (final x in l) {
            db.put('inbox', x['uid'] as String, {'state': x['state'], 'decided': null});
          }
          for (final made in (u['made'] as List? ?? const []).cast<String>()) {
            // Only if nothing has been saved for it yet.
            final i = item(made);
            if (i != null && !i.isSaved) {
              db.put('items', made, {'deleted': 1});
              db.raw.execute('DELETE FROM queue WHERE uid=?', [made]);
              db.raw.execute('DELETE FROM words WHERE item=?', [made]);
            }
          }
        });
        said = '${plural(l.length, 'bookmark')} back in the inbox.';
      case 'unremove':
        db.put('items', u['uid'] as String, {'deleted': 0});
        said = 'Back in the library.';
      case 'fields':
        db.put('items', u['uid'] as String, (u['fields'] as Map).cast<String, Object?>());
        said = 'Changed back.';
      default:
        return 'That can\'t be undone.';
    }
    db.raw.execute('UPDATE history SET undone=1 WHERE id=?', [id]);
    notifyListeners();
    return said;
  }

  int? get lastUndoable => db.raw.select("SELECT id FROM history WHERE undo<>'' AND undone=0 ORDER BY id DESC LIMIT 1").firstOrNull?['id'] as int?;

  /* ---- the inbox ---- */

  /// Puts bookmarks in the inbox. One already decided (here or on the other
  /// device), or already in the library, never comes back.
  int offer(List<Map<String, Object?>> found, {required bool fresh}) {
    var n = 0;
    db.tx(() {
      final byExt = db.raw.prepare('SELECT 1 FROM inbox WHERE source=? AND ext=?');
      final byCanon = db.raw.prepare('SELECT 1 FROM inbox WHERE canon=? UNION SELECT 1 FROM items WHERE canon=? AND deleted=0');
      for (final f in found) {
        final url = f['url'] as String, c = canon(url);
        if (byExt.select([f['source'], '${f['ext']}']).isNotEmpty) continue;
        if (byCanon.select([c, c]).isNotEmpty) continue;
        // The same bookmark gets the same name on both devices, so they agree about it.
        db.put('inbox', '${f['source']}-${f['ext']}', {
          'source': f['source'], 'ext': '${f['ext']}', 'url': url, 'canon': c, 'title': f['title'] ?? '', 'site': hostOf(url), 'cover': f['cover'] ?? '', 'folder': f['folder'] ?? '',
          'tags': f['tags'] ?? const <String>[], 'note': f['note'] ?? '', 'created': f['created'], 'state': 'waiting', 'fresh': fresh ? 1 : 0,
        });
        n++;
      }
      byExt.close();
      byCanon.close();
    });
    if (n > 0) notifyListeners();
    return n;
  }

  ({int fresh, int older, int skipped}) inboxCounts() {
    int c(String w) => db.raw.select('SELECT COUNT(*) c FROM inbox WHERE $w').first['c'] as int;
    return (fresh: c("state='waiting' AND fresh=1"), older: c("state='waiting' AND fresh=0"), skipped: c("state='skipped'"));
  }

  List<Waiting> inbox({required String tab, String group = 'none', String text = '', bool desc = true}) {
    final w = switch (tab) {
      'fresh' => "state='waiting' AND fresh=1",
      'older' => "state='waiting' AND fresh=0",
      _ => "state='skipped'",
    };
    final g = switch (group) {
      'folder' => 'folder COLLATE NOCASE, ',
      'site' => 'site, ',
      'year' => "strftime('%Y', created/1000, 'unixepoch') DESC, ",
      _ => '',
    };
    final t = '%${text.trim()}%';
    return [
      for (final r in db.raw.select(
        'SELECT * FROM inbox WHERE $w${text.trim().isEmpty ? '' : ' AND (title LIKE ? OR url LIKE ? OR tags LIKE ? OR folder LIKE ?)'} ORDER BY $g${tab == 'skipped' ? 'decided' : 'created'} ${desc ? 'DESC' : 'ASC'}',
        text.trim().isEmpty ? const [] : [t, t, t, t],
      ))
        Waiting.of(r),
    ];
  }

  /// Save, link only, or skip. Returns the library items made.
  List<Item> decide(List<Waiting> ws, String choice) {
    final made = <Item>[];
    db.tx(() {
      final now = nowMs();
      for (final w in ws) {
        if (choice != 'skipped') {
          made.add(add(w.url, title: w.title, source: w.source, tags: w.tags, folders: [if (w.folder.isNotEmpty) w.folder], note: w.note, added: w.created, thumb: w.cover, linkOnly: choice == 'link'));
        }
        db.put('inbox', w.uid, {'state': choice, 'decided': now});
      }
      final word = switch (choice) { 'saved' => 'Chose to save', 'link' => 'Kept as links', _ => 'Skipped' };
      history('inbox', '$word ${ws.length == 1 ? ws.first.heading : '${count(ws.length)} bookmarks'}', undo: {
        'kind': 'inbox',
        'rows': [for (final w in ws) {'uid': w.uid, 'state': w.state}],
        'made': [for (final m in made) m.uid],
      });
    });
    notifyListeners();
    return made;
  }

  /// After the database is lost: rebuilds the library from the folders' own details.
  Future<int> rebuildFromFolders(void Function(int done, int total) onStep) async {
    final root = Directory(AppPaths.I.library);
    if (!root.existsSync()) return 0;
    final all = <File>[];
    for (final site in root.listSync().whereType<Directory>()) {
      if (p.basename(site.path).startsWith('.')) continue;
      for (final d in site.listSync().whereType<Directory>()) {
        final f = File(p.join(d.path, 'details.json'));
        if (f.existsSync()) all.add(f);
      }
    }
    var n = 0;
    for (var k = 0; k < all.length; k++) {
      onStep(k, all.length);
      await Future<void>.delayed(Duration.zero);
      try {
        final m = jsonDecode(all[k].readAsStringSync()) as Map;
        final uid = m['uid'] as String, dir = p.relative(all[k].parent.path, from: root.path);
        if (item(uid)?.onThisDevice ?? false) continue;
        int? ms(String key) => DateTime.tryParse('${m[key] ?? ''}')?.millisecondsSinceEpoch;
        final files = ItemFiles(all[k].parent.path);
        db.put('items', uid, {
          'kind': m['kind'], 'network': m['network'] ?? '', 'url': m['url'], 'canon': canon('${m['url']}'), 'title': m['title'], 'site': m['site'], 'byline': m['byline'] ?? '', 'excerpt': m['excerpt'] ?? '',
          'published': ms('published'), 'added': ms('added'), 'saved': ms('saved'), 'source': m['source'] ?? '', 'fav': m['favourite'] == true ? 1 : 0, 'read': m['read'] == true ? 1 : 0, 'note': m['note'] ?? '',
          'tags': m['tags'] ?? [], 'folders': m['folders'] ?? [], 'meta': m['meta'] ?? {}, 'words': m['words'] ?? 0, 'content': m['content'] ?? '', 'size': files.bytes(), 'textSize': files.bytes(textOnly: true), 'deleted': 0,
        });
        setLocal(uid, content: '${m['content'] ?? ''}', dir: dir, bytes: files.bytes());
        threads.importJson(uid, files.file('posts.json'), byNumber: (m['meta'] as Map?)?['software'] == 'Discourse');
        index(uid, '${m['title']}', files.readingBody().replaceAll(RegExp('<[^>]+>'), ' '));
        n++;
      } catch (e) {
        AppLog.I.warn('${all[k].parent.path} couldn\'t be read back: $e');
      }
    }
    notifyListeners();
    return n;
  }
}
