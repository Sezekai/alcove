import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import 'db.dart';
import 'jobs.dart';
import 'model.dart';
import 'paths.dart';
import 'store.dart';
import 'urls.dart';

class FirefoxProfile {
  FirefoxProfile(this.name, this.file, this.changed);
  final String name, file;
  final DateTime changed;
}

class FoxMark {
  FoxMark(this.id, this.url, this.title, this.site, this.folder, this.tags, this.created, this.ticked, this.have);
  final int id;
  final String url, title, site, folder;
  final List<String> tags;
  final DateTime created;
  bool ticked;
  final bool have;
}

/// The one-time import from Firefox. Its bookmarks file is copied and only
/// the copy is read; Firefox's own files are never opened for writing.
class Firefox {
  static List<FirefoxProfile> profiles() {
    final e = Platform.environment, bases = <String>[];
    if (e['ALCOVE_FIREFOX'] != null) {
      bases.add(e['ALCOVE_FIREFOX']!);
    } else {
      if (e['APPDATA'] != null) bases.add(p.join(e['APPDATA']!, 'Mozilla', 'Firefox'));
      // Firefox from the Microsoft Store keeps its profiles somewhere else.
      final packages = Directory(p.join(e['LOCALAPPDATA'] ?? '', 'Packages'));
      if (e['LOCALAPPDATA'] != null && packages.existsSync()) {
        for (final d in packages.listSync().whereType<Directory>().where((d) => p.basename(d.path).startsWith('Mozilla.Firefox'))) {
          bases.add(p.join(d.path, 'LocalCache', 'Roaming', 'Mozilla', 'Firefox'));
        }
      }
    }
    final dirs = <String>{};
    for (final base in bases) {
      final all = Directory(p.join(base, 'Profiles')), ini = File(p.join(base, 'profiles.ini'));
      if (all.existsSync()) dirs.addAll(all.listSync().whereType<Directory>().map((d) => p.normalize(d.path)));
      // Profiles kept in a folder of the owner's choosing.
      if (ini.existsSync()) {
        for (final m in RegExp(r'^Path=(.+)$', multiLine: true).allMatches(ini.readAsStringSync())) {
          final x = m[1]!.trim();
          dirs.add(p.normalize(p.isAbsolute(x) ? x : p.join(base, x)));
        }
      }
    }
    return [
      for (final d in dirs)
        if (File(p.join(d, 'places.sqlite')).existsSync()) FirefoxProfile(p.basename(d).replaceFirst(RegExp(r'^[a-z0-9]{8}\.'), ''), p.join(d, 'places.sqlite'), File(p.join(d, 'places.sqlite')).statSync().modified),
    ]..sort((a, b) => b.changed.compareTo(a.changed));
  }

  static bool get open => Store.I.db.raw.select('SELECT 1 FROM firefox LIMIT 1').isNotEmpty;
  static bool get done => Store.I.db.kv('firefoxDone') != null;

  static void read(FirefoxProfile f, {void Function()? then}) => Jobs.I.add(
    Job('Reading Firefox\'s bookmarks', (job) async {
      final tmp = Directory(p.join(AppPaths.I.data, 'firefox-copy'));
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      tmp.createSync(recursive: true);
      try {
        job.progress(0, total: 100, detail: 'making a copy');
        final copy = p.join(tmp.path, 'places.sqlite');
        // The newest bookmarks may still be in the file beside it.
        for (final ext in ['', '-wal']) {
          final s = File('${f.file}$ext');
          if (s.existsSync()) await s.copy('$copy$ext');
        }
        job.progress(20, detail: 'reading the copy');
        final n = _load(copy, (a, b) => job.progress(20 + (b == 0 ? 0 : a * 79 ~/ b), detail: '${count(a)} of ${count(b)}'));
        then?.call();
        return '${plural(n, 'bookmark')} read from Firefox';
      } finally {
        tmp.deleteSync(recursive: true);
      }
    }),
  );

  static int _load(String path, void Function(int, int) tell) {
    final ff = sqlite3.open(path);
    final db = Store.I.db;
    try {
      final names = <int, (int, String, String)>{};
      for (final r in ff.select('SELECT id, parent, title, guid FROM moz_bookmarks WHERE type=2')) {
        names[r['id'] as int] = (r['parent'] as int? ?? 0, r['title'] as String? ?? '', r['guid'] as String? ?? '');
      }
      final tagRoot = names.entries.where((e) => e.value.$3 == 'tags________').firstOrNull?.key ?? -1;
      const roots = {'menu________': 'Bookmarks menu', 'toolbar_____': 'Bookmarks toolbar', 'unfiled_____': 'Other bookmarks', 'mobile______': 'Mobile bookmarks'};
      String folder(int id) {
        final out = <String>[];
        int? c = id;
        while (c != null && names[c] != null && names[c]!.$3 != 'root________' && out.length < 20) {
          out.insert(0, roots[names[c]!.$3] ?? names[c]!.$2);
          c = names[c]!.$1;
        }
        return out.join(' / ');
      }

      final tags = <int, List<String>>{};
      for (final r in ff.select('SELECT b.fk fk, t.title t FROM moz_bookmarks b JOIN moz_bookmarks t ON t.id=b.parent WHERE t.parent=? AND b.fk IS NOT NULL', [tagRoot])) {
        (tags[r['fk'] as int] ??= []).add('${r['t']}');
      }
      final rs = ff.select("SELECT b.id id, b.fk fk, b.parent parent, b.title title, b.dateAdded added, pl.url url, pl.title ptitle FROM moz_bookmarks b JOIN moz_places pl ON pl.id=b.fk WHERE b.type=1 AND pl.url LIKE 'http%' ORDER BY b.dateAdded DESC");
      final have = {
        for (final r in db.raw.select('SELECT canon FROM inbox UNION SELECT canon FROM items WHERE deleted=0')) r['canon'] as String,
      };
      final folders = <int, String>{}, seen = <String>{};
      var n = 0, k = 0;
      db.tx(() {
        db.raw.execute('DELETE FROM firefox');
        for (final r in rs) {
          if (k++ % 500 == 0) tell(k, rs.length);
          final parent = r['parent'] as int;
          if (names[parent]?.$1 == tagRoot) continue; // a tag, not a place
          final url = r['url'] as String, c = canon(url);
          if (!seen.add(c)) continue;
          db.raw.execute('INSERT INTO firefox(id,url,canon,title,site,folder,tags,created,have) VALUES(?,?,?,?,?,?,?,?,?)', [
            r['id'], url, c, '${r['title'] ?? r['ptitle'] ?? ''}', hostOf(url), folders[parent] ??= folder(parent), jsonEncode(tags[r['fk']] ?? const []), ((r['added'] as int?) ?? 0) ~/ 1000, have.contains(c) ? 1 : 0,
          ]);
          n++;
        }
      });
      return n;
    } finally {
      ff.close();
    }
  }

  static List<FoxMark> list({String text = '', String folder = '', String site = '', String year = '', bool hideHave = true, bool ticked = false, String sort = 'created', bool desc = true}) {
    final w = ['1'], a = <Object?>[];
    for (final word in text.trim().split(RegExp(r'\s+')).where((x) => x.isNotEmpty)) {
      w.add('(title LIKE ? OR url LIKE ? OR tags LIKE ?)');
      a.addAll(['%$word%', '%$word%', '%$word%']);
    }
    if (folder.isNotEmpty) {
      w.add('(folder=? OR folder LIKE ?)');
      a.addAll([folder, '$folder / %']);
    }
    if (site.isNotEmpty) {
      w.add('site=?');
      a.add(site);
    }
    if (year.isNotEmpty) {
      w.add("strftime('%Y', created/1000, 'unixepoch')=?");
      a.add(year);
    }
    if (hideHave) w.add('have=0');
    if (ticked) w.add('ticked=1');
    final col = const {'created': 'created', 'title': 'title COLLATE NOCASE', 'site': 'site'}[sort] ?? 'created';
    return [
      for (final r in Store.I.db.raw.select('SELECT * FROM firefox WHERE ${w.join(' AND ')} ORDER BY $col ${desc ? 'DESC' : 'ASC'}, id', a))
        FoxMark(r['id'] as int, r['url'] as String, r['title'] as String, r['site'] as String, r['folder'] as String, (jsonDecode(r['tags'] as String) as List).cast<String>(), DateTime.fromMillisecondsSinceEpoch(r['created'] as int), r['ticked'] == 1, r['have'] == 1),
    ];
  }

  static List<(String, int)> groups(String what) {
    final col = switch (what) { 'year' => "strftime('%Y', created/1000, 'unixepoch')", 'site' => 'site', _ => 'folder' };
    return [for (final r in Store.I.db.raw.select('SELECT $col v, COUNT(*) c FROM firefox GROUP BY v ORDER BY ${what == 'site' ? 'c DESC' : what == 'year' ? 'v DESC' : 'v COLLATE NOCASE'}')) ('${r['v']}', r['c'] as int)];
  }

  static int get tickedCount => Store.I.db.raw.select('SELECT COUNT(*) c FROM firefox WHERE ticked=1').first['c'] as int;
  static void tick(Iterable<int> ids, bool on) => Store.I.db.tx(() {
    for (final i in ids) {
      Store.I.db.raw.execute('UPDATE firefox SET ticked=? WHERE id=?', [on ? 1 : 0, i]);
    }
  });

  /// Keeps the ticked ones, forgets all the rest, and doesn't look at Firefox again.
  static List<Item> finish({required bool save}) {
    final l = save ? list(ticked: true, hideHave: false) : <FoxMark>[];
    final made = <Item>[];
    final db = Store.I.db;
    db.tx(() {
      for (final m in l) {
        made.add(Store.I.add(m.url, title: m.title, source: 'firefox', tags: m.tags, folders: [if (m.folder.isNotEmpty) m.folder], added: m.created));
        // One that was also waiting in the inbox has now been decided.
        for (final r in db.raw.select("SELECT uid FROM inbox WHERE canon=? AND state='waiting'", [canon(m.url)])) {
          db.put('inbox', r['uid'] as String, {'state': 'saved', 'decided': nowMs()});
        }
      }
      db.raw.execute('DELETE FROM firefox');
      db.setKv('firefoxDone', '${nowMs()}');
      Store.I.history('firefox', 'Firefox: kept ${plural(made.length, 'bookmark')}, the rest were forgotten');
    });
    Store.I.changed();
    return made;
  }
}
