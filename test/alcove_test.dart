import 'dart:convert';
import 'dart:io';

import 'package:alcove/core/db.dart';
import 'package:alcove/core/epub.dart';
import 'package:alcove/core/feed_parse.dart';
import 'package:alcove/core/feeds.dart';
import 'package:alcove/core/firefox.dart';
import 'package:alcove/core/htmlx.dart';
import 'package:alcove/core/item_files.dart';
import 'package:alcove/core/jobs.dart';
import 'package:alcove/core/log.dart';
import 'package:alcove/core/page_browser.dart';
import 'package:alcove/core/paths.dart';
import 'package:alcove/core/raindrop.dart';
import 'package:alcove/core/saver.dart';
import 'package:alcove/core/settings.dart';
import 'package:alcove/core/store.dart';
import 'package:alcove/core/sync.dart';
import 'package:alcove/core/urls.dart';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:xml/xml.dart';

late Directory tmp;
void fresh() {
  tmp = Directory.systemTemp.createTempSync('alcove');
  AppPaths.I = AppPaths.phone(p.join(tmp.path, 'data'), p.join(tmp.path, 'root'));
  AppLog.I.init(AppPaths.I.logs);
  Settings.I.m = {};
  Db.I = Db.open(':memory:');
  Store.I = Store(Db.I);
}

Future<void> settle() async {
  while (Jobs.I.current != null || Jobs.I.queue.isNotEmpty) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

Map<String, dynamic> post(int n, String html, {String by = 'a'}) => {'id': '${100 + n}', 'n': n, 'author': by, 'date': '2026-01-01T00:00:00Z', 'html': html};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  setUp(fresh);

  test('the same page is recognised however it is written', () {
    expect(canon('http://www.example.com/a/?utm_source=x&b=2&a=1#top'), canon('https://example.com/a?a=1&b=2'));
    expect(canon('https://twitter.com/old_name/status/21?s=20'), canon('https://x.com/new_name/status/21'));
    expect(canon('https://www.resetera.com/threads/some-title-ot.399/page-48#post-7'), canon('https://www.resetera.com/threads/399/'));
    expect(canon('https://youtu.be/TWPD7DJ_I_o?si=abc'), canon('https://www.youtube.com/watch?v=TWPD7DJ_I_o&feature=share'));
    expect(canon('https://www.tiktok.com/@old/video/744'), canon('https://www.tiktok.com/@new/video/744?_r=1'));
    expect(canon('https://example.com/?p=1'), isNot(canon('https://example.com/?p=2')));
    expect(innerLink('https://www.google.com/url?sa=t&url=https%3A%2F%2Fa.com%2Fb'), 'https://a.com/b');
    expect(linkIn('Look at this (https://a.com/b).'), 'https://a.com/b');
    expect(guessKind('https://www.resetera.com/threads/x.399/'), 'thread');
  });

  test('saved HTML can\'t run anything or call out', () {
    final h = cleanHtml('<p onclick="x()">Hi <script>alert(1)</script><img src="/a.jpg" onerror="x()"><img src="https://t.co/p.gif" width="1" height="1"><a href="javascript:x()">l</a><iframe src="https://a"></iframe><custom-tag>kept</custom-tag></p>', base: 'https://s.com/d/');
    expect(h, isNot(contains('script')));
    expect(h.contains('onclick') || h.contains('onerror'), false);
    expect(h, contains('src="https://s.com/a.jpg"'));
    expect(h, isNot(contains('p.gif')));
    expect(h, contains('kept'));
    expect(textOf('<p>One</p><p>Two &amp; three</p>'), 'One\nTwo & three');
  });

  test('threads: nothing doubles, edits keep the old wording, deleted posts stay', () {
    final i = Store.I.add('https://f.com/threads/t.1/'), t = Store.I.threads;
    expect(t.merge(i.uid, [post(1, '<p>one</p>'), post(2, '<p>two</p>'), post(3, '<p>three</p>')], starter: 'a', page: 1), 3);
    expect(t.merge(i.uid, [post(1, '<p>one</p>'), post(3, '<p>three, changed</p>'), post(4, '<p>four</p>')], starter: 'a', page: 1), 1);
    final l = t.read(i.uid);
    expect(l.length, 4);
    expect(l[1]['gone'], 1);
    expect(l[2]['old'], contains('three</p>'));
    expect(Store.I.search('changed').single.post, '103');
    expect(Store.I.search('two').single.author, 'a');
  });

  test('a skipped bookmark never comes back', () {
    Map<String, Object?> b(int n) => {'source': 'raindrop', 'ext': n, 'url': 'https://a.com/$n', 'title': 'T$n', 'created': 1000 + n};
    expect(Store.I.offer([b(1), b(2), b(3)], fresh: false), 3);
    final w = Store.I.inbox(tab: 'older');
    Store.I.decide([w.firstWhere((x) => x.uid == 'raindrop-1')], 'skipped');
    final made = Store.I.decide([w.firstWhere((x) => x.uid == 'raindrop-2')], 'saved');
    expect(made.single.url, 'https://a.com/2');
    expect(Store.I.offer([b(1), b(2), b(3), {...b(9), 'url': 'https://www.a.com/1?utm_source=z'}], fresh: true), 0);
    expect(Store.I.inboxCounts(), (fresh: 0, older: 1, skipped: 1));
    // Undo puts it back as it was.
    Store.I.undo(Store.I.lastUndoable!);
    expect(Store.I.byUrl('https://a.com/2'), null);
    expect(Store.I.inboxCounts().older, 2);
  });

  test('two devices end up the same, whichever changed what', () {
    final a = Db.open(':memory:'), b = Db.open(':memory:');
    a.put('items', 'x', {'url': 'https://a.com', 'canon': 'a.com', 'title': 'A', 'fav': 0}, at: 10);
    b.applyChanges(jsonDecode(jsonEncode(a.changesSince(0).rows)) as List);
    a.put('items', 'x', {'title': 'From a'}, at: 20);
    b.put('items', 'x', {'fav': 1}, at: 15);
    b.put('items', 'x', {'title': 'Older from b'}, at: 18);
    final ra = a.changesSince(0).rows, rb = b.changesSince(0).rows;
    a.applyChanges(rb);
    b.applyChanges(ra);
    for (final d in [a, b]) {
      final r = d.raw.select('SELECT * FROM items').single;
      expect((r['title'], r['fav']), ('From a', 1));
    }
    // The same page saved on both becomes one, keeping both sides' tags.
    a.put('items', 'p1', {'url': 'https://b.com', 'canon': 'b.com', 'tags': ['one'], 'added': 5});
    b.put('items', 'p2', {'url': 'https://b.com/', 'canon': 'b.com', 'tags': ['two'], 'added': 3, 'note': 'n'});
    for (var k = 0; k < 2; k++) {
      final x = a.changesSince(0).rows, y = b.changesSince(0).rows;
      a.applyChanges(y);
      b.applyChanges(x);
    }
    for (final d in [a, b]) {
      final l = d.raw.select("SELECT * FROM items WHERE canon='b.com' AND deleted=0");
      expect(l.length, 1);
      expect((jsonDecode(l.single['tags'] as String) as List).toSet(), {'one', 'two'});
      expect((l.single['note'], l.single['added']), ('n', 3));
    }
  });

  test('files swapped with the other device stay inside their folder', () {
    expect(safeName('images/a.jpg'), true);
    for (final n in ['../a', '/etc/x', 'C:\\x', 'a/../../b', '', 'c:x']) {
      expect(safeName(n), false, reason: n);
    }
    final l = unpackFiles(packFiles([('images/é.jpg', [1, 2, 3]), ('b', [])])).toList();
    expect([for (final (n, b) in l) (n, b.length)], [('images/é.jpg', 3), ('b', 0)]);
  });

  test('feeds: RSS, Atom, JSON, odd dates and OPML', () {
    final r = parseFeed('<?xml version="1.0"?><rss version="2.0" xmlns:media="http://search.yahoo.com/mrss/" xmlns:content="http://purl.org/rss/1.0/modules/content/"><channel><title>News &amp; more</title><link>https://n.com</link><item><title><![CDATA[A &amp; B]]></title><link>/one</link><guid>1</guid><pubDate>Tue, 1 Dec 2026 10:00:00 EST</pubDate><description>Short &nbsp; bit</description><content:encoded><![CDATA[<p>Long <img src="/i.jpg"> text</p>]]></content:encoded><media:content url="https://n.com/big.jpg" medium="image" width="900"/></item></channel></rss>', 'https://n.com/feed')!;
    final s = r.stories.single;
    expect((r.title, s.title, s.url, s.image), ('News & more', 'A & B', 'https://n.com/one', 'https://n.com/big.jpg'));
    expect(s.published!.toUtc(), DateTime.utc(2026, 12, 1, 15));
    final a = parseFeed('<feed xmlns="http://www.w3.org/2005/Atom"><title>At</title><link href="https://a.com"/><entry><id>x</id><title>E</title><link href="https://a.com/e"/><updated>2026-12-01T10:00:00Z</updated><content type="html">&lt;p&gt;Hi&lt;/p&gt;</content></entry></feed>', 'https://a.com/atom')!;
    expect((a.stories.single.url, a.stories.single.html), ('https://a.com/e', '<p>Hi</p>'));
    expect(parseFeed('{"version":"https://jsonfeed.org/version/1.1","title":"J","items":[{"id":"1","url":"https://j.com/1","title":"T","content_html":"<b>x</b>"}]}', 'https://j.com')!.stories.length, 1);
    expect(parseFeed('<!DOCTYPE html><html></html>', 'https://a.com'), null);
    expect(feedLinks('<link rel="alternate" type="application/rss+xml" href="/feed"><link rel="alternate" type="application/rss+xml" title="Comments" href="/comments/feed">', 'https://a.com/x').single.url, 'https://a.com/feed');
    final o = parseOpml(makeOpml([(url: 'https://a.com/f?x=1&y=2', title: 'A & B', section: 'Tech', site: 'https://a.com')]));
    expect((o.single.url, o.single.title, o.single.section), ('https://a.com/f?x=1&y=2', 'A & B', 'Tech'));
  });

  test('the same story from two places is told apart from a different one', () {
    bool s(String a, String b) => Feeds.same(Feeds.keyWords(a), Feeds.keyWords(b));
    expect(s('Silver Harbor remake launches on PC in March', 'Silver Harbor remake coming to PC this March'), true);
    expect(s('Silver Harbor remake launches on PC in March', 'Studio Marigold opens new office in Kyoto'), false);
    expect(s("James' most anticipated PC games for 2027", 'The Most Anticipated Anime of Winter 2027'), false);
    expect(s('Firefly Wedding Season 2 Anime Announced for 2027', 'Firefly Wedding Anime Gets 2nd Season in 2027'), true);
    expect(s('Attack on Titan returns to cinemas', 'Attack on city hall under investigation'), false);
  });

  test('stories: read marks, muted words, clearing', () {
    Store.I.db.put('feeds', 'f1', {'url': 'https://a.com/f', 'title': 'A', 'section': 'Tech'});
    Feeds.I.takeForTest('f1', ParsedStory(id: '1', url: 'https://a.com/1', title: 'Quantum toaster recalled', published: DateTime.now()));
    Feeds.I.takeForTest('f1', ParsedStory(id: '2', url: 'https://a.com/2', title: 'Old', published: DateTime.now().subtract(const Duration(days: 90))));
    expect(Feeds.I.stories().length, 1);
    expect(Feeds.I.unread, 1);
    Feeds.I.mark(Feeds.I.stories(), true);
    expect(Feeds.I.unread, 0);
    Feeds.I.muteWords = ['toaster'];
    expect(Feeds.I.stories(), isEmpty);
  });

  test('a story without a picture gets the one its own page names', () async {
    Feeds.pictureGap = Duration.zero;
    final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0), b = 'http://127.0.0.1:${s.port}';
    final asked = <String>[];
    s.listen((q) async {
      final p = q.uri.path;
      asked.add(p);
      q.response.headers.contentType = ContentType.html;
      if (p == '/feed') {
        q.response.write('<rss version="2.0" xmlns:slash="http://purl.org/rss/1.0/modules/slash/"><channel><title>S</title>${[for (final k in ['a', 'b', 'c', 'logo']) '<item><guid>$k</guid><title>Story $k</title><link>$b/$k</link><description>&lt;p&gt;x&lt;/p&gt;${k == 'c' ? '&lt;img src="$b/c-150x150.jpg"&gt;' : ''}</description><slash:comments>${k == 'a' ? 90 : 2}</slash:comments></item>'].join()}</channel></rss>');
      } else if (p == '/logo') {
        q.response.write('<head><meta property="og:image" content="/img/site-logo.png"></head>');
      } else if (p == '/c-150x150.jpg' || p == '/c.jpg') {
        q.response.headers.contentType = ContentType('image', 'jpeg');
        q.response.write('x');
      } else if (p == '/c') {
        q.response.write('<head><title>c</title></head>');
      } else {
        q.response.write('<head><meta property="og:image" content="/img$p.jpg?w=1200&amp;h=630"></head><body>');
      }
      await q.response.close();
    });
    Feeds.I.add('$b/feed', title: 'S', section: 'Tech');
    await settle();
    final l = {for (final x in Feeds.I.stories()) x.title: x};
    expect(l['Story a']!.image, '$b/img/a.jpg?w=1200&h=630');
    expect(l['Story c']!.image, '$b/c.jpg');
    expect(l['Story logo']!.image, '');
    expect(l['Story a']!.buzz, greaterThan(l['Story b']!.buzz));
    asked.clear();
    Feeds.I.refresh(force: true);
    await settle();
    expect(asked, ['/feed'], reason: 'each story is looked up once');
    expect(Feeds.I.stories().firstWhere((x) => x.title == 'Story c').image, '$b/c.jpg');
    Feeds.I.remove(Feeds.I.feeds().first);
    await s.close(force: true);
  });

  test('news arrives whatever the number of sources, and again when nothing is due', () async {
    final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    s.listen((q) async {
      final n = q.uri.pathSegments.last;
      // Some answer at once and some later, as real sites do.
      await Future<void>.delayed(Duration(milliseconds: (int.parse(n) * 7) % 40));
      q.response.write('<rss version="2.0"><channel><title>S$n</title><item><guid>$n</guid><title>Headline number $n</title><link>http://x.com/$n</link></item></channel></rss>');
      await q.response.close();
    });
    for (final count in [1, 2, 5, 6, 7, 31]) {
      for (final f in Feeds.I.feeds()) {
        Feeds.I.remove(f);
      }
      Feeds.I.addAll([for (var k = 0; k < count; k++) (url: 'http://127.0.0.1:${s.port}/$count/$k', title: 'S$k', section: 'Tech', site: '', kind: 'feed')]);
      for (final again in [false, true]) {
        if (again) Feeds.I.refresh();
        while (Jobs.I.current != null) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        expect(Jobs.I.lastFailed, false, reason: '$count sources: ${Jobs.I.lastResult}');
        expect(Feeds.I.stories(grouped: false).length, count);
        expect(Feeds.I.lastFetch, isNotNull);
      }
    }
    for (final f in Feeds.I.feeds()) {
      Feeds.I.remove(f);
    }
    await s.close(force: true);
  });

  test('Raindrop is only ever read, and a stopped first look carries on', () async {
    final methods = <String>{};
    final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    s.listen((q) async {
      methods.add(q.method);
      final page = int.tryParse(q.uri.queryParameters['page'] ?? '') ?? 0;
      Object body;
      if (q.headers.value('authorization') != 'Bearer good') {
        q.response.statusCode = 401;
        body = {};
      } else if (q.uri.path == '/user') {
        body = {'user': {'fullName': 'Sam'}};
      } else if (q.uri.path == '/collections') {
        body = {'items': [{'_id': 5, 'title': 'Games'}]};
      } else if (q.uri.path == '/collections/childrens') {
        body = {'items': [{'_id': 6, 'title': 'Maps', 'parent': {r'$id': 5}}]};
      } else {
        body = {'count': 120, 'items': [for (var k = page * 50; k < 120 && k < page * 50 + 50; k++) {'_id': k, 'link': 'https://r.com/$k', 'title': 'R$k', 'created': '2026-01-01T00:00:00Z', 'tags': ['t'], 'collection': {r'$id': k.isEven ? 6 : -1}, 'highlights': [if (k == 0) {'text': 'words'}]}]};
      }
      q.response.headers.contentType = ContentType.json;
      q.response.write(jsonEncode(body));
      await q.response.close();
    });
    Raindrop.I.api = 'http://127.0.0.1:${s.port}';
    await expectLater(Raindrop.I.connect('bad'), throwsA(isA<RaindropError>()));
    expect(await Raindrop.I.connect('good'), 'Sam');
    Raindrop.I.check();
    await settle();
    expect(Store.I.inboxCounts(), (fresh: 0, older: 120, skipped: 0));
    final w = Store.I.inbox(tab: 'older').firstWhere((x) => x.uid == 'raindrop-0');
    expect((w.folder, w.note, w.tags.join()), ('Games / Maps', '“words”', 't'));
    Store.I.decide(Store.I.inbox(tab: 'older').take(10).toList(), 'skipped');
    Raindrop.I.check(all: true);
    await settle();
    expect(Store.I.inboxCounts(), (fresh: 0, older: 110, skipped: 10));
    expect(methods, {'GET'});
    await s.close(force: true);
  });

  test('Firefox: thousands read from a copy, a few kept, the rest forgotten', () async {
    final prof = Directory(p.join(tmp.path, 'Profiles', 'ab12cd34.default-release'))..createSync(recursive: true), path = p.join(prof.path, 'places.sqlite');
    final ff = sqlite3.open(path);
    ff.execute('CREATE TABLE moz_places(id INTEGER PRIMARY KEY, url TEXT, title TEXT); CREATE TABLE moz_bookmarks(id INTEGER PRIMARY KEY, type INTEGER, fk INTEGER, parent INTEGER, title TEXT, dateAdded INTEGER, guid TEXT);');
    ff.execute("INSERT INTO moz_bookmarks VALUES(1,2,NULL,0,'','0','root________'),(2,2,NULL,1,'menu','0','menu________'),(4,2,NULL,1,'tags','0','tags________'),(10,2,NULL,2,'Art','0','g1'),(11,2,NULL,4,'nice','0','g2')");
    ff.execute('BEGIN');
    for (var k = 0; k < 4000; k++) {
      ff.execute('INSERT INTO moz_places VALUES(?,?,?)', [k + 1, 'https://s${k % 7}.com/$k', 'Page $k']);
      ff.execute('INSERT INTO moz_bookmarks VALUES(?,1,?,?,?,?,?)', [100 + k, k + 1, k.isEven ? 10 : 2, 'Mark $k', 1700000000000000 + k * 1000000, 'm$k']);
    }
    ff.execute("INSERT INTO moz_bookmarks VALUES(9000,1,3,11,NULL,0,'t1')");
    ff.execute('COMMIT');
    ff.close();
    final before = File(path).readAsBytesSync();
    Store.I.add('https://s1.com/1');
    Firefox.read(FirefoxProfile('x', path, DateTime.now()));
    await settle();
    expect(Firefox.list(hideHave: false).length, 4000);
    expect(Firefox.list().length, 3999);
    expect(Firefox.list(text: 'Mark 1234').single.folder, 'Bookmarks menu / Art');
    expect(Firefox.list(folder: 'Bookmarks menu / Art').length, 2000);
    expect(Firefox.list(text: 'nice').single.title, 'Mark 2');
    Firefox.tick([Firefox.list(text: 'Mark 1234').single.id, Firefox.list(text: 'Mark 2000').single.id], true);
    final made = Firefox.finish(save: true);
    expect(made.map((i) => i.title).toSet(), {'Mark 1234', 'Mark 2000'});
    expect((Firefox.open, Firefox.done), (false, true));
    expect(File(path).readAsBytesSync(), before);
    expect(Directory(p.join(AppPaths.I.data, 'firefox-copy')).existsSync(), false);
  });

  test('a saved thread opens without Alcove, makes an EPUB, and comes back from its folder', () async {
    final i = Store.I.add('https://f.com/threads/t.1/', title: 'Bits & bobs'), dir = ItemFiles.placeFor('f.com', i.title, DateTime(2026, 1, 2)), f = ItemFiles(p.join(AppPaths.I.library, dir));
    expect(dir, p.join('f.com', '2026-01-02 Bits & bobs'));
    Store.I.setLocal(i.uid, content: '1.a', dir: dir);
    await f.addImage('https://f.com/p.png', 'image/png', [0x89, 0x50, 0x4e, 0x47, ...List.filled(60, 1)]);
    f.saveMap();
    Store.I.threads.merge(i.uid, [for (var k = 1; k <= 120; k++) post(k, '<p>Post $k<br>& more</p>${k == 3 ? '<img src="https://f.com/p.png">' : ''}')], starter: 'a', page: 1);
    Store.I.set(i.uid, {'kind': 'thread', 'saved': nowMs(), 'content': '1.a', 'site': 'f.com'});
    final now = Store.I.item(i.uid)!;
    await Store.I.threads.write(now, f);
    f.writeDetails(now);
    expect(f.has('page-003.html') && !f.has('page-004.html'), true);
    expect(f.file('page-001.html').readAsStringSync(), allOf(contains('src="images/'), contains("script-src 'none'")));
    final e = await Epub.make(now, tmp.path), z = ZipDecoder().decodeBytes(File(e).readAsBytesSync());
    expect(z.files.first.name, 'mimetype');
    for (final x in z.files.where((x) => RegExp(r'\.(xhtml|opf|xml)$').hasMatch(x.name))) {
      XmlDocument.parse(utf8.decode(x.content as List<int>));
    }
    expect(z.files.any((x) => x.name.startsWith('images/')), true);
    for (final t in ['items', 'local', 'posts', 'words', 'clock']) {
      Db.I.raw.execute('DELETE FROM $t');
    }
    expect(await Store.I.rebuildFromFolders((_, _) {}), 1);
    expect(Store.I.threads.total(i.uid), 120);
    expect(Store.I.item(i.uid)!.title, 'Bits & bobs');
  });

  test('filters combine, each with its opposite', () {
    final a = Store.I.add('https://a.com/1', title: 'One', tags: ['x', 'y']), b = Store.I.add('https://b.com/2', title: 'Two', tags: ['x']);
    Store.I.set(a.uid, {'fav': 1});
    List<String> run(void Function(Query q) f) => [for (final i in Store.I.list(Query()..sort = 'title'..desc = false..also(f))) i.title];
    expect(run((q) => q.tags['x'] = true), ['One', 'Two']);
    expect(run((q) => q..tags['x'] = true..tags['y'] = false), ['Two']);
    expect(run((q) => q.flags['fav'] = false), ['Two']);
    expect(run((q) => q.sites['b.com'] = false), ['One']);
    expect(run((q) => q.text = 'tw'), ['Two']);
    expect(b.kind, 'article');
  });

  test('the saving queue remembers failures and can retry them', () {
    final i = Store.I.add('https://a.com/1');
    Saver.I.add(i);
    expect(Saver.I.waiting, 1);
    Db.I.raw.execute("UPDATE queue SET state='failed', trouble='signIn'");
    expect(Trouble.byName(Saver.I.rows('failed').single['trouble'] as String).label, 'Needs you to sign in');
    Saver.I.retry(trouble: 'signIn');
    expect((Saver.I.waiting, Saver.I.failed), (1, 0));
  });
}

extension on Query {
  void also(void Function(Query q) f) => f(this);
}
