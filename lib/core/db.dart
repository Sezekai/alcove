import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:uuid/uuid.dart';

import 'log.dart';

int nowMs() => DateTime.now().millisecondsSinceEpoch;
String newUid() => const Uuid().v4().replaceAll('-', '').substring(0, 20);

/// The library's database.
///
/// Everything the two devices share is kept as rows whose fields each
/// remember when they were last changed (the `clock` table). When the PC and
/// the phone meet, they swap the fields changed since last time: different
/// fields changed on each are both kept, and for the same field the newest wins.
class Db {
  Db._(this.raw);
  final Database raw;
  static late Db I;

  /// This device's name in the change records.
  String device = '';

  static const version = 1;

  /// Tables that sync, and the fields that do.
  static const shared = <String, List<String>>{
    'items': ['kind', 'network', 'url', 'canon', 'title', 'site', 'byline', 'excerpt', 'published', 'added', 'saved', 'source', 'fav', 'read', 'place', 'words', 'note', 'tags', 'folders', 'meta', 'dead', 'content', 'size', 'textSize', 'deleted', 'thumb', 'linkOnly'],
    'inbox': ['source', 'ext', 'url', 'canon', 'title', 'site', 'cover', 'folder', 'tags', 'note', 'created', 'state', 'fresh', 'dead', 'decided'],
    'feeds': ['url', 'title', 'site', 'section', 'kind', 'keepFull', 'muted', 'added', 'deleted', 'ord'],
    'marks': ['read', 'at'],
    'prefs': ['value'],
  };

  static Db open(String path) {
    if (path != ':memory:') Directory(p.dirname(path)).createSync(recursive: true);
    final raw = path == ':memory:' ? sqlite3.openInMemory() : sqlite3.open(path);
    raw.execute('PRAGMA journal_mode=WAL');
    raw.execute('PRAGMA synchronous=NORMAL');
    raw.execute('PRAGMA busy_timeout=4000');
    final db = Db._(raw).._schema();
    final d = raw.select("SELECT v FROM kv WHERE k='device'");
    if (d.isEmpty) {
      db.device = newUid().substring(0, 8);
      db.setKv('device', db.device);
    } else {
      db.device = d.first['v'] as String;
    }
    return db;
  }

  void _schema() {
    raw.execute('''
CREATE TABLE IF NOT EXISTS kv(k TEXT PRIMARY KEY, v TEXT);
CREATE TABLE IF NOT EXISTS items(
  uid TEXT PRIMARY KEY, kind TEXT NOT NULL DEFAULT 'article', network TEXT DEFAULT '', url TEXT NOT NULL DEFAULT '', canon TEXT NOT NULL DEFAULT '',
  title TEXT DEFAULT '', site TEXT DEFAULT '', byline TEXT DEFAULT '', excerpt TEXT DEFAULT '', published INTEGER, added INTEGER, saved INTEGER,
  source TEXT DEFAULT '', fav INTEGER DEFAULT 0, read INTEGER DEFAULT 0, place TEXT DEFAULT '', words INTEGER DEFAULT 0, note TEXT DEFAULT '',
  tags TEXT DEFAULT '[]', folders TEXT DEFAULT '[]', meta TEXT DEFAULT '{}', dead INTEGER DEFAULT 0, content TEXT DEFAULT '', size INTEGER DEFAULT 0,
  textSize INTEGER DEFAULT 0, deleted INTEGER DEFAULT 0, thumb TEXT DEFAULT '', linkOnly INTEGER DEFAULT 0);
CREATE INDEX IF NOT EXISTS items_canon ON items(canon);
CREATE TABLE IF NOT EXISTS local(uid TEXT PRIMARY KEY, content TEXT DEFAULT '', dir TEXT DEFAULT '', mode TEXT DEFAULT 'full', bytes INTEGER DEFAULT 0, want TEXT DEFAULT '');
CREATE TABLE IF NOT EXISTS posts(item TEXT NOT NULL, id TEXT NOT NULL, n INTEGER NOT NULL, ord INTEGER NOT NULL DEFAULT 0, page INTEGER DEFAULT 0, author TEXT, date INTEGER, edited INTEGER, op INTEGER DEFAULT 0, avatar TEXT DEFAULT '',
  title TEXT DEFAULT '', html TEXT, old TEXT DEFAULT '', gone INTEGER DEFAULT 0, seen INTEGER, extra TEXT DEFAULT '', PRIMARY KEY(item, id));
CREATE INDEX IF NOT EXISTS posts_n ON posts(item, ord);
CREATE VIRTUAL TABLE IF NOT EXISTS words USING fts5(item UNINDEXED, post UNINDEXED, title, body, tokenize='unicode61 remove_diacritics 2');
CREATE TABLE IF NOT EXISTS inbox(
  uid TEXT PRIMARY KEY, source TEXT DEFAULT '', ext TEXT DEFAULT '', url TEXT DEFAULT '', canon TEXT DEFAULT '', title TEXT DEFAULT '', site TEXT DEFAULT '', cover TEXT DEFAULT '',
  folder TEXT DEFAULT '', tags TEXT DEFAULT '[]', note TEXT DEFAULT '', created INTEGER, state TEXT DEFAULT 'waiting', fresh INTEGER DEFAULT 0, dead INTEGER DEFAULT 0, decided INTEGER);
CREATE INDEX IF NOT EXISTS inbox_canon ON inbox(canon);
CREATE INDEX IF NOT EXISTS inbox_state ON inbox(state, fresh);
CREATE TABLE IF NOT EXISTS feeds(uid TEXT PRIMARY KEY, url TEXT DEFAULT '', title TEXT DEFAULT '', site TEXT DEFAULT '', section TEXT DEFAULT '', kind TEXT DEFAULT 'feed', keepFull INTEGER DEFAULT 0,
  muted INTEGER DEFAULT 0, added INTEGER, deleted INTEGER DEFAULT 0, ord INTEGER DEFAULT 0);
CREATE TABLE IF NOT EXISTS feedstate(uid TEXT PRIMARY KEY, etag TEXT DEFAULT '', modified TEXT DEFAULT '', checked INTEGER DEFAULT 0, error TEXT DEFAULT '', nextAt INTEGER DEFAULT 0);
CREATE TABLE IF NOT EXISTS stories(uid TEXT PRIMARY KEY, feed TEXT NOT NULL, url TEXT DEFAULT '', canon TEXT DEFAULT '', title TEXT DEFAULT '', author TEXT DEFAULT '', summary TEXT DEFAULT '', html TEXT DEFAULT '',
  image TEXT DEFAULT '', published INTEGER, got INTEGER, full INTEGER DEFAULT 0, grp TEXT DEFAULT '');
CREATE INDEX IF NOT EXISTS stories_pub ON stories(published);
CREATE INDEX IF NOT EXISTS stories_feed ON stories(feed);
CREATE TABLE IF NOT EXISTS marks(uid TEXT PRIMARY KEY, read INTEGER DEFAULT 0, at INTEGER);
CREATE TABLE IF NOT EXISTS prefs(uid TEXT PRIMARY KEY, value TEXT DEFAULT '');
CREATE TABLE IF NOT EXISTS history(id INTEGER PRIMARY KEY AUTOINCREMENT, at INTEGER, what TEXT, uid TEXT DEFAULT '', text TEXT, undo TEXT DEFAULT '', undone INTEGER DEFAULT 0);
CREATE TABLE IF NOT EXISTS queue(uid TEXT PRIMARY KEY, url TEXT, mode TEXT DEFAULT 'save', state TEXT DEFAULT 'waiting', trouble TEXT DEFAULT '', detail TEXT DEFAULT '', at INTEGER, tries INTEGER DEFAULT 0, progress TEXT DEFAULT '{}', opts TEXT DEFAULT '{}');
CREATE TABLE IF NOT EXISTS clock(tbl TEXT NOT NULL, uid TEXT NOT NULL, field TEXT NOT NULL, at INTEGER NOT NULL, dev TEXT NOT NULL, seq INTEGER NOT NULL, PRIMARY KEY(tbl, uid, field));
CREATE INDEX IF NOT EXISTS clock_seq ON clock(seq);
CREATE TABLE IF NOT EXISTS firefox(id INTEGER PRIMARY KEY, url TEXT, canon TEXT, title TEXT, site TEXT, folder TEXT, tags TEXT, created INTEGER, ticked INTEGER DEFAULT 0, have INTEGER DEFAULT 0);
''');
    // Added in 1.1: comments and points (from the feed), how talked-about a story is, and whether a better picture was looked for.
    final have = {for (final r in raw.select('PRAGMA table_info(stories)')) r['name'] as String};
    for (final (n, t) in [('comments', 'INTEGER DEFAULT 0'), ('buzz', 'REAL DEFAULT 0'), ('looked', 'INTEGER DEFAULT 0')]) {
      if (!have.contains(n)) raw.execute('ALTER TABLE stories ADD COLUMN $n $t');
    }
    raw.execute('PRAGMA user_version=$version');
  }

  String? kv(String k) => raw.select('SELECT v FROM kv WHERE k=?', [k]).firstOrNull?['v'] as String?;
  void setKv(String k, String? v) => v == null
      ? raw.execute('DELETE FROM kv WHERE k=?', [k])
      : raw.execute('INSERT INTO kv(k,v) VALUES(?,?) ON CONFLICT(k) DO UPDATE SET v=excluded.v', [k, v]);

  int _depth = 0;
  T tx<T>(T Function() f) {
    if (_depth > 0) return f();
    _depth++;
    raw.execute('BEGIN');
    try {
      final r = f();
      raw.execute('COMMIT');
      return r;
    } catch (_) {
      raw.execute('ROLLBACK');
      rethrow;
    } finally {
      _depth--;
    }
  }

  int get seq => (raw.select('SELECT MAX(seq) m FROM clock').first['m'] as int?) ?? 0;

  static Object? _sql(Object? v) => v is bool ? (v ? 1 : 0) : (v is List || v is Map ? jsonEncode(v) : v);

  /// Changes fields of a shared row (making the row if it's new) and records when.
  void put(String tbl, String uid, Map<String, Object?> fields, {int? at}) {
    if (fields.isEmpty) return;
    final allowed = shared[tbl]!;
    tx(() {
      final keys = fields.keys.toList();
      assert(keys.every(allowed.contains), 'Not a shared field: $keys');
      raw.execute('INSERT OR IGNORE INTO $tbl(uid) VALUES(?)', [uid]);
      raw.execute('UPDATE $tbl SET ${keys.map((k) => '$k=?').join(',')} WHERE uid=?', [for (final k in keys) _sql(fields[k]), uid]);
      final t = at ?? nowMs();
      var s = seq;
      for (final k in keys) {
        raw.execute('INSERT INTO clock(tbl,uid,field,at,dev,seq) VALUES(?,?,?,?,?,?) ON CONFLICT(tbl,uid,field) DO UPDATE SET at=excluded.at, dev=excluded.dev, seq=excluded.seq', [tbl, uid, k, t, device, ++s]);
      }
    });
  }

  /// Fields changed since [since], oldest first, at most [limit].
  ({List<List<Object?>> rows, int upTo, bool more}) changesSince(int since, {int limit = 6000}) {
    final out = <List<Object?>>[];
    var upTo = since;
    final cs = raw.select('SELECT tbl,uid,field,at,dev,seq FROM clock WHERE seq>? ORDER BY seq LIMIT ?', [since, limit]);
    final stmts = <String, PreparedStatement>{};
    try {
      for (final c in cs) {
        final tbl = c['tbl'] as String, f = c['field'] as String;
        final st = stmts['$tbl.$f'] ??= raw.prepare('SELECT $f v FROM $tbl WHERE uid=?');
        final r = st.select([c['uid']]);
        upTo = c['seq'] as int;
        if (r.isNotEmpty) out.add([tbl, c['uid'], f, r.first['v'], c['at'], c['dev']]);
      }
    } finally {
      for (final s in stmts.values) {
        s.close();
      }
    }
    return (rows: out, upTo: upTo, more: cs.length == limit);
  }

  /// Takes in the other device's changes. Returns the uids touched, by table.
  Map<String, Set<String>> applyChanges(List<dynamic> rows) {
    final touched = <String, Set<String>>{};
    tx(() {
      var s = seq;
      for (final r in rows) {
        final l = r as List;
        final tbl = l[0] as String, uid = l[1] as String, f = l[2] as String, at = l[4] as int, dev = l[5] as String;
        if (!(shared[tbl]?.contains(f) ?? false)) continue; // from a newer version
        final mine = raw.select('SELECT at,dev FROM clock WHERE tbl=? AND uid=? AND field=?', [tbl, uid, f]).firstOrNull;
        if (mine != null) {
          final a = mine['at'] as int;
          if (a > at || (a == at && (mine['dev'] as String).compareTo(dev) >= 0)) continue;
        }
        raw.execute('INSERT OR IGNORE INTO $tbl(uid) VALUES(?)', [uid]);
        raw.execute('UPDATE $tbl SET $f=? WHERE uid=?', [l[3], uid]);
        raw.execute('INSERT INTO clock(tbl,uid,field,at,dev,seq) VALUES(?,?,?,?,?,?) ON CONFLICT(tbl,uid,field) DO UPDATE SET at=excluded.at, dev=excluded.dev, seq=excluded.seq', [tbl, uid, f, at, dev, ++s]);
        (touched[tbl] ??= {}).add(uid);
      }
      _joinTwins(touched);
    });
    return touched;
  }

  /// The same page saved on both devices before they met becomes one item:
  /// the one with the lower uid stays, keeping both sides' folders, tags and notes.
  void _joinTwins(Map<String, Set<String>> touched) {
    for (final tbl in ['items', 'inbox']) {
      if (touched[tbl] == null) continue;
      final gone = tbl == 'items' ? ' AND deleted=0' : '';
      final dup = raw.select("SELECT canon FROM $tbl WHERE canon<>''$gone GROUP BY canon HAVING COUNT(*)>1");
      for (final d in dup) {
        final rows = raw.select('SELECT * FROM $tbl WHERE canon=?$gone ORDER BY uid', [d['canon']]);
        final keep = rows.first;
        for (final other in rows.skip(1)) {
          if (tbl == 'inbox') {
            // A decision beats "waiting", whichever copy it was made on.
            if (keep['state'] == 'waiting' && other['state'] != 'waiting') put('inbox', keep['uid'] as String, {'state': other['state'], 'decided': other['decided']});
            raw.execute('DELETE FROM inbox WHERE uid=?', [other['uid']]);
            raw.execute("DELETE FROM clock WHERE tbl='inbox' AND uid=?", [other['uid']]);
            continue;
          }
          final a = keep['uid'] as String, b = other['uid'] as String;
          List<dynamic> both(String f) => {...jsonDecode(keep[f] as String) as List, ...jsonDecode(other[f] as String) as List}.toList();
          final newer = _ver(other['content']) > _ver(keep['content']);
          final notes = {keep['note'] as String, other['note'] as String}..remove('');
          put('items', a, {
            'tags': both('tags'),
            'folders': both('folders'),
            'note': notes.join('\n\n'),
            'fav': (keep['fav'] as int) | (other['fav'] as int),
            'added': [keep['added'] as int? ?? nowMs(), other['added'] as int? ?? nowMs()].reduce((x, y) => x < y ? x : y),
            if (newer) ...{'content': other['content'], 'saved': other['saved'], 'size': other['size'], 'textSize': other['textSize'], 'meta': other['meta']},
          });
          final la = raw.select('SELECT * FROM local WHERE uid=?', [a]).firstOrNull, lb = raw.select('SELECT * FROM local WHERE uid=?', [b]).firstOrNull;
          if (lb != null && (la == null || newer || (la['dir'] as String).isEmpty)) {
            raw.execute('INSERT OR REPLACE INTO local(uid,content,dir,mode,bytes,want) VALUES(?,?,?,?,?,?)', [a, lb['content'], lb['dir'], lb['mode'], lb['bytes'], lb['want']]);
          }
          raw.execute('DELETE FROM local WHERE uid=?', [b]);
          raw.execute('UPDATE OR IGNORE posts SET item=? WHERE item=?', [a, b]);
          raw.execute('DELETE FROM posts WHERE item=?', [b]);
          raw.execute('UPDATE words SET item=? WHERE item=?', [a, b]);
          put('items', b, {'deleted': 1});
          touched['items']!.add(a);
          AppLog.I.fileOnly('Two copies of ${keep['title']} became one');
        }
      }
    }
  }

  static int _ver(Object? c) => int.tryParse('${c ?? ''}'.split('.').first) ?? 0;

  /// One copy a day, keeping the last seven.
  void backup(String dir) {
    try {
      Directory(dir).createSync(recursive: true);
      final day = DateTime.now().toIso8601String().split('T').first;
      final f = File(p.join(dir, 'library-$day.db'));
      if (f.existsSync()) return;
      raw.execute('VACUUM INTO ?', [f.path]);
      final old = Directory(dir).listSync().whereType<File>().where((x) => p.basename(x.path).startsWith('library-')).toList()..sort((a, b) => b.path.compareTo(a.path));
      for (final x in old.skip(7)) {
        x.deleteSync();
      }
    } catch (e) {
      AppLog.I.warn('The daily backup of the library couldn\'t be made: $e');
    }
  }

  void close() => raw.close();
}
