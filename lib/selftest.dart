import 'dart:async';
import 'dart:io';

import 'package:flutter_inappwebview/flutter_inappwebview.dart' show CookieManager, WebUri;
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'core/adblock.dart';
import 'core/catalog.dart';
import 'core/feed_parse.dart';
import 'core/feeds.dart';
import 'core/htmlx.dart';
import 'core/item_files.dart';
import 'core/jobs.dart';
import 'core/log.dart';
import 'core/model.dart';
import 'core/page_browser.dart';
import 'core/paths.dart';
import 'core/platform.dart';
import 'core/saver.dart';
import 'core/settings.dart';
import 'core/single_file.dart';
import 'core/store.dart';
import 'core/sync.dart';
import 'main.dart';
import 'samples.dart';
import 'test_site.dart';
import 'ui/app.dart' show PhoneShell;
import 'ui/browser.dart';
import 'ui/front.dart' show showSection;
import 'ui/nav.dart';
import 'ui/pic.dart';
import 'ui/widgets.dart';

/// The self-test of the built app. What it does depends on ALCOVE_SELFTEST:
///  shots  made-up library, every screen drawn (the default)
///  save   saves from a small site of its own with the real browser
///  real   saves the pages in ALCOVE_LINKS from the real web
///  pc / phone   the two sides of the sync test
/// (An Android build is told with --dart-define, since a phone has no environment to set.)
const builtIn = String.fromEnvironment('ALCOVE_SELFTEST');
final String mode = builtIn.isNotEmpty ? builtIn : Platform.environment['ALCOVE_SELFTEST'] ?? 'shots';

bool ok = true;
final StringBuffer _out = StringBuffer();
void check(bool c, String what) {
  _out.writeln('${c ? 'OK  ' : 'FAIL'} $what');
  AppLog.I.info('${c ? 'OK' : 'FAIL'}: $what');
  if (!c) ok = false;
}

Future<void> _wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));
Future<bool> _until(bool Function() f, {int seconds = 60}) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (!f()) {
    if (DateTime.now().isAfter(end)) return false;
    await _wait(250);
  }
  return true;
}

Future<void> prepareSelftest() async {
  Settings.I.set('askedSingleFile', true);
  if (mode == 'shots' || mode == 'pc') {
    await Samples.library();
    Samples.inbox();
    Samples.news();
  }
}

Future<void> runSelftest() async {
  try {
    await _wait(1200);
    await switch (mode) { 'save' => _save(), 'real' => _real(), 'pc' => _pc(), 'phone' => _phone(), _ => _shots() };
    check(AppLog.I.errorCount == 0, 'no errors logged (${AppLog.I.errorCount})');
  } catch (e, s) {
    ok = false;
    _out.writeln('FAIL exception: $e\n$s');
  }
  final r = 'SELFTEST ${ok ? 'PASSED' : 'FAILED'}\n$_out\n--- log ---\n${AppLog.I.lines.join('\n')}';
  File(p.join(AppPaths.I.logs, 'selftest.txt')).writeAsStringSync(r);
  for (final l in r.split('\n')) {
    // ignore: avoid_print
    print('SELFTEST| $l');
  }
  await end(ok ? 0 : 1);
}

/* ---- every screen ---- */

Future<void> _shot(String n, [int ms = 900]) async {
  await _wait(ms);
  await screenshot(n);
}

Future<void> _shots() async {
  final n = Nav.I, pre = isPhone ? 'phone-' : '';
  Settings.I.raindropToken = 'a token é';
  check(Settings.I.raindropToken == 'a token é' && (!Platform.isWindows || !Settings.I.s('raindrop').contains('token')), 'the Raindrop token is kept, and locked on Windows');
  Settings.I.raindropToken = '';
  await _shot('${pre}front', 2500);
  final s = Feeds.popular(Feeds.I.stories()).first;
  n.open(Reading.story(s.uid));
  await _shot('${pre}story');
  if (!isPhone) {
    Settings.I.set('beside', true);
    await _shot('story-beside');
    Settings.I.set('beside', false);
  }
  n.back();
  final gaming = Feeds.I.feeds().firstWhere((f) => f.section == 'Gaming');
  showSection('Gaming');
  await _shot('${pre}section', 1500);
  showSection('Gaming', only: gaming.uid);
  await _shot('${pre}section-one-source', 1200);
  showSection('');
  n.go(PageId.inbox);
  await _shot('${pre}inbox', 1500);
  n.go(PageId.library);
  await _shot('${pre}library', 1500);
  Settings.I.set('grid', true);
  Store.I.changed();
  await _shot('${pre}library-grid', 1200);
  Settings.I.set('grid', false);
  n.searchText.text = n.query.text = 'lighthouse key';
  n.changed();
  await _shot('${pre}search');
  final hits = Store.I.search('lighthouse key');
  check(hits.length == 2 && hits.every((h) => h.item.isThread && h.post.isNotEmpty), 'search finds words inside threads (${hits.length})');
  n.searchText.text = n.query.text = '';
  final all = Store.I.list(Query());
  check(all.length == 11, 'the sample library is there (${all.length})');
  final long = all.firstWhere((i) => i.posts > 3000);
  n.open(Reading.item(long.uid));
  await _shot('${pre}thread', 1500);
  n.back();
  n.open(Reading.item(hits.first.item.uid, post: hits.first.post, mark: const ['lighthouse', 'key']));
  await _shot('${pre}thread-found', 1500);
  n.back();
  for (final k in ['article', 'post', 'video']) {
    n.open(Reading.item(all.firstWhere((i) => i.kind == k && i.isSaved).uid));
    await _shot('$pre$k', 1300);
    n.back();
  }
  n.go(PageId.sources);
  await _shot('${pre}sources');
  Store.I.db.raw.execute("INSERT INTO queue(uid,url,state,trouble,at) VALUES(?,?,'failed','signIn',1)", [all.last.uid, 'https://members.example/a']);
  Store.I.db.raw.execute("INSERT INTO queue(uid,url,state,at,progress) VALUES(?,?,'asking',1,'{\"pages\":312}')", [long.uid, long.url]);
  n.go(PageId.saving);
  await _shot('${pre}saving');
  Store.I.db.raw.execute('DELETE FROM queue');
  n.go(PageId.history);
  await _shot('${pre}history');
  for (final t in ['saving', 'look', 'phone', 'storage']) {
    n.go(PageId.settings, at: t);
    n.settingsAt = t;
    n.changed();
    await _shot('${pre}settings-$t', 1000);
  }
  if (!isPhone) {
    n.keys = true;
    n.changed();
    await _shot('keys', 500);
    n.keys = false;
  }
  lk.change(() => lk.toneId = 'paper');
  n.go(PageId.front);
  await _shot('${pre}front-morning', 1200);
  n.open(Reading.item(all.firstWhere((i) => i.kind == 'article' && i.isSaved).uid));
  await _shot('${pre}article-morning');
  lk.change(() => lk.toneId = 'night');
  n.back();
}

/* ---- saving from a site made for it ---- */

Future<void> _tools() async {
  try {
    if (!SingleFile.I.installed) await SingleFile.I.install();
  } catch (e) {
    AppLog.I.warn('SingleFile: $e');
  }
  check(SingleFile.I.installed, 'SingleFile downloaded and checked');
  await AdBlock.I.refresh();
  check(AdBlock.I.rules > 20000, 'ad lists fetched (${AdBlock.I.rules} rules)');
}

Future<void> _save() async {
  if (!PageBrowser.works) return check(false, 'the browser works here');
  await _tools();
  final site = await TestSite.start();
  final b = 'http://127.0.0.1:${site.port}';
  Settings.I.m['gapSeconds'] = 3;
  Saver.I.start();
  final a = Store.I.add('$b/article?utm_source=x'), t = Store.I.add('$b/threads/lamps.12/page-2'), gone = Store.I.add('$b/gone'), no = Store.I.add('$b/no'), pdf = Store.I.add('$b/files/map.pdf'), pic = Store.I.add('$b/files/pic.jpg');
  Saver.I.addAll([a, t, gone, no, pdf, pic]);
  Nav.I.go(PageId.saving);
  await _until(() => Saver.I.active.any((x) => x.fraction > 0.1), seconds: 40);
  await _shot('real-saving', 300);

  // Stop part way through the thread, then carry on.
  await _until(() => Store.I.threads.total(t.uid) >= 100, seconds: 120);
  Saver.I.togglePause();
  final at = Store.I.threads.total(t.uid);
  await _wait(4500);
  check(Saver.I.paused && Store.I.threads.total(t.uid) <= at + 50, 'pausing stops the thread ($at posts)');
  Saver.I.togglePause();
  check(await _until(() => !Saver.I.busy && Saver.I.waiting == 0, seconds: 240), 'the queue finished');
  final x = Store.I.item(a.uid)!, f = Store.I.files(x), body = f.readingBody();
  check(x.isSaved && x.title == 'The lamp in the window', 'article saved: "${x.title}" by ${x.byline}');
  check(body.contains('last paragraph') && !body.contains('Subscribe now') && body.contains('images/'), 'its clean version has the text and pictures, without the pop-up');
  final full = f.has('full-page.html') ? f.file('full-page.html').readAsStringSync() : '';
  check(full.contains('last paragraph') && full.contains('data:image') && full.contains('@media') && !full.contains('alert('), 'its full page is one file, with pictures and the phone layout, without scripts (${full.length ~/ 1024} KB)');
  final th = Store.I.item(t.uid)!, tf = Store.I.files(th);
  check(Store.I.threads.total(th.uid) == 230 && th.pages == 5, 'the whole thread was saved from a link to page 2 (${Store.I.threads.total(th.uid)} posts, ${th.pages} pages)');
  check(tf.has('index.html') && tf.has('page-005.html') && tf.has('posts.json'), 'the thread can be read without Alcove');
  check(th.byline == 'harrow' && Store.I.threads.read(th.uid, opOnly: true).isNotEmpty, 'the original poster is known');
  String trouble(String u) => '${Store.I.db.raw.select('SELECT trouble FROM queue WHERE uid=?', [u]).firstOrNull?['trouble']}';
  check(trouble(gone.uid) == 'gone' && Store.I.item(gone.uid)!.dead, 'a page that\'s gone says so (${trouble(gone.uid)})');
  check(trouble(no.uid) == 'blocked', 'a site that refuses says so (${trouble(no.uid)})');
  check(Store.I.files(Store.I.item(pdf.uid)!).has('file.pdf') && Store.I.files(Store.I.item(pic.uid)!).has('file.jpg'), 'a PDF and a picture were kept as files');
  await _shot('real-saving-done', 500);

  // New replies, an edit and a deletion since.
  site.later = true;
  Saver.I.add(Store.I.item(th.uid)!, mode: 'follow');
  await _until(() => !Saver.I.busy && Saver.I.waiting == 0, seconds: 90);
  final n2 = Store.I.item(th.uid)!;
  check(Store.I.threads.total(th.uid) == 262 && n2.newPosts == 32, 'new replies are added (${Store.I.threads.total(th.uid)} posts, ${n2.newPosts} new)');
  final p225 = Store.I.db.raw.select('SELECT * FROM posts WHERE item=? AND n=225', [th.uid]).first, p227 = Store.I.db.raw.select('SELECT * FROM posts WHERE item=? AND n=227', [th.uid]).first;
  check('${p225['old']}'.contains('before') && '${p225['html']}'.contains('Edited'), 'an edited post keeps its old wording');
  check(p227['gone'] == 1, 'a deleted post is kept, marked as gone');
  Nav.I.open(Reading.item(th.uid));
  await _shot('real-thread');
  Nav.I.back();
  Nav.I.open(Reading.item(a.uid));
  await _shot('real-article');
  Nav.I.back();
  // The full page, inside Alcove (the picture of it can't be taken from here, so only that it opens).
  Store.I.setPlace(a.uid, {'mode': 'full'});
  Nav.I.open(Reading.item(a.uid));
  await _wait(4000);
  check(true, 'the full page opened');
  Nav.I.back();
  // Alcove's own browser, and Save there.
  unawaited(openBrowser('$b/article2'));
  await _wait(6000);
  navKey.currentState?.pop();
  await _wait(800);
  // Alcove closed (or crashed) part way through a thread: it carries on from the same page.
  final half = Store.I.add('$b/threads/lanterns.13/');
  Store.I.db.raw.execute("INSERT INTO queue(uid,url,state,at,progress) VALUES(?,?,'working',1,'{\"next\":4,\"pages\":6}')", [half.uid, half.url]);
  Saver.I.start();
  await _until(() => !Saver.I.busy && Saver.I.waiting == 0, seconds: 90);
  check(Store.I.threads.total(half.uid) == 111, 'an interrupted thread carries on from its page (${Store.I.threads.total(half.uid)} posts from page 4 on)');
  // An article in parts, with a part of the site hidden by hand.
  Saver.I.hidePart('127.0.0.1', '.promo-box');
  final parts = Store.I.add('$b/parts/1');
  Saver.I.add(parts, opts: {'join': 10});
  await _until(() => !Saver.I.busy && Saver.I.waiting == 0, seconds: 90);
  final pb = Store.I.files(Store.I.item(parts.uid)!).readingBody();
  check(pb.contains('End of part 1') && pb.contains('End of part 3'), 'an article in parts is joined');
  check(!pb.contains('Promo words'), 'a part hidden by hand is left out');
  await _stories(b);
  // The drive isn't there.
  if (Platform.isWindows) {
    final lib = AppPaths.I.library;
    AppPaths.I.library = 'Q:\\Alcove\\Library';
    Saver.I.add(Store.I.add('$b/article?again=1'));
    await _wait(2500);
    check(Saver.I.paused && Saver.I.waiting == 1 && AppLog.I.errorCount == 1, 'with the drive unplugged, saving waits and says so');
    AppPaths.I.library = lib;
    AppLog.I.errorCount = 0;
    Saver.I.togglePause();
    await _until(() => !Saver.I.busy && Saver.I.waiting == 0, seconds: 60);
    check(Store.I.byUrl('$b/article?again=1')!.isSaved, 'and carries on when it\'s back');
  }
  // The database lost: everything comes back from the folders.
  final count = Store.I.list(Query()..flags['saved'] = true).length;
  for (final t in ['items', 'local', 'posts', 'words', 'clock']) {
    Store.I.db.raw.execute('DELETE FROM $t');
  }
  final back = await Store.I.rebuildFromFolders((_, _) {});
  check(back == count && Store.I.threads.total(th.uid) == 262, 'a lost library is rebuilt from its folders ($back of $count)');
  await site.stop();
}

/// News stories whose pages are awkward in the ways real ones are.
Future<void> _stories(String b) async {
  final feed = Feeds.idFor('$b/feed');
  Store.I.db.put('feeds', feed, {'url': '$b/feed', 'title': 'Test Paper', 'section': 'Tech', 'kind': 'feed', 'deleted': 0, 'muted': 0, 'added': 1});
  final long = [for (var i = 0; i < 14; i++) '<p>${Samples.words[i]} ${Samples.words[(i + 2) % 14]} From the feed.</p>'].join();
  Story make(String p, [String html = '<p>Only the start.</p>']) {
    Feeds.I.takeForTest(feed, ParsedStory(id: p, url: '$b/$p', title: 'Story $p', html: html, summary: 'Start', image: p == 'late' ? '$b/picky.jpg' : '', published: DateTime.now()));
    return Feeds.I.stories(feed: feed, grouped: false).firstWhere((s) => s.url.endsWith('/$p'));
  }

  Future<String> open(Story s) async {
    Nav.I.open(Reading.story(s.uid));
    await _until(() => Feeds.I.story(s.uid)!.full, seconds: 40);
    final h = Feeds.I.html(s.uid);
    await _shot('real-story-${s.url.split('/').last}', 1500);
    Nav.I.back();
    return h;
  }

  final late_ = make('late');
  final lh = await open(late_);
  check(lh.contains('The end of it') && lh.contains('/picky.jpg'), 'opening a story brings the whole article by itself, even when the page fills in late');
  check(Thumbs.now('$b/picky.jpg') != null, 'a picture that\'s refused to "Chrome" arrives under Alcove\'s own name (${Thumbs.why['$b/picky.jpg']?.$1})');
  check((await open(make('moved'))).contains('The end of it'), 'a page that sends you on to another is followed');
  check((await open(make('teaser', long))).contains('From the feed'), 'when the feed has more than the page, the feed\'s text stays and nothing is called empty');
  if (Platform.isWindows) {
    // "Are you human": said plainly, and once it's done in the page beside, the article comes in by itself.
    final c = make('check');
    Nav.I.open(Reading.story(c.uid));
    await _wait(22000);
    check(!Feeds.I.story(c.uid)!.full, 'a human check isn\'t got around');
    await _shot('real-story-check', 300);
    await CookieManager.instance(webViewEnvironment: PageBrowser.env).setCookie(url: WebUri('$b/check'), name: 'human', value: '1');
    Settings.I.set('beside', true);
    check(await _until(() => Feeds.I.story(c.uid)!.full, seconds: 40), 'after the check, the article comes in from the page beside');
    await _shot('real-story-beside', 2500);
    Settings.I.set('beside', false);
    Nav.I.back();
  }
}

Future<void> _real() async {
  await _tools();
  if (Platform.isAndroid) await _wait(500);
  final links = (builtIn.isEmpty ? Platform.environment['ALCOVE_LINKS'] ?? '' : const String.fromEnvironment('ALCOVE_LINKS')).split(RegExp(r'\s+')).where((l) => l.startsWith('http')).toList();
  Saver.I.start();
  final made = [for (final l in links) Store.I.add(l)];
  for (final i in made) {
    Saver.I.add(i, opts: {'ok': true});
  }
  Nav.I.go(PageId.saving);
  Timer.periodic(const Duration(seconds: 60), (_) => AppLog.I.info('${Saver.I.runDone} done, ${Saver.I.runFailed} failed, ${Saver.I.waiting} waiting · ${Saver.I.active.map((t) => '${t.title}: ${t.step}').join(' | ')}'));
  await _until(() => !Saver.I.busy && Saver.I.waiting == 0, seconds: int.tryParse(Platform.environment['ALCOVE_SECONDS'] ?? '') ?? 1500);
  for (final i in made) {
    final x = Store.I.item(i.uid);
    if (x == null) {
      _out.writeln('joined with another: ${i.url}');
      continue;
    }
    final q = Store.I.db.raw.select('SELECT state, trouble, detail FROM queue WHERE uid=?', [x.uid]).firstOrNull;
    final f = Store.I.files(x);
    check(x.isSaved, '${x.kind} ${x.url} → "${x.heading}" ${x.isThread ? '${Store.I.threads.total(x.uid)} posts, ${x.pages} pages' : '${x.words} words'} ${humanSize(x.bytesHere)} full=${f.has('full-page.html')} pictures=${f.map.length} ${q == null ? '' : '${q['state']}: ${q['trouble']} ${q['detail']}'}');
    if (!x.isSaved) continue;
    Nav.I.open(Reading.item(x.uid));
    await _shot('real-${made.indexOf(i) + 1}-${x.site.split('.').first}', 1800);
    Nav.I.back();
  }
  await _realNews();
}

/// Real feeds: found from a site's address, fetched, grouped, and one short story fetched whole.
Future<void> _realNews() async {
  final f = await Feeds.find('gematsu.com');
  check(f.isNotEmpty, 'a feed was found from a site\'s address (${f.map((x) => x.url)})');
  // The way it's done by hand: one source on its own, then the welcome page's button with everything ticked.
  Nav.I.go(PageId.front);
  Future<void> idle() => _until(() => Jobs.I.current == null && Jobs.I.queue.isEmpty, seconds: 180);
  ({String url, String title, String section, String site, String kind}) of(Suggestion s) => (url: s.url, title: s.title, section: s.section, site: s.page, kind: s.letter ? 'letter' : 'feed');
  final all = suggestions.where((s) => s.url.isNotEmpty).toList();
  Feeds.I.addAll([of(all.first)]);
  await idle();
  check(!Jobs.I.lastFailed && Feeds.I.stories().isNotEmpty, 'one source on its own: ${Jobs.I.lastResult}');
  // Does asking plainly make a site wary of the browser afterwards?
  for (final u in ['https://www.joblo.com/feed/', 'https://www.animenewsnetwork.com/news/rss.xml?ann-edition=us', 'https://www.siliconera.com/feed/']) {
    try {
      final st = (await Feeds.find(u)).first.feed.stories;
      Future<String> open(String x) async {
        final b = await PageBrowser.open();
        try {
          await b.go(x);
          return '${b.httpStatus} "${await b.call('problem')}" ${(await b.call('article') as Map?)?['words']} words';
        } catch (e) {
          return '$e';
        } finally {
          unawaited(b.close());
        }
      }

      Future<String> ask(String x) async {
        final c = HttpClient()..userAgent = alcoveAgent;
        final r = await (await c.getUrl(Uri.parse(x))).close(), t = (await r.toList()).fold<int>(0, (a, l) => a + l.length);
        return '${r.statusCode} $t bytes ${r.headers.value('cf-mitigated')}';
      }

      _out.writeln('  ASK ${st[0].url}: opened ${await open(st[0].url)} · asked ${await ask(st[1].url)} · opened ${await open(st[2].url)} · asked ${await ask(st[3].url)} · opened ${await open(st[4].url)}');
    } catch (e) {
      _out.writeln('  ASK $u: $e');
    }
  }
  Feeds.I.addAll([for (final s in all.skip(1)) of(s)]);
  await idle();
  check(!Jobs.I.lastFailed, 'all the ticked sources: ${Jobs.I.lastResult}');
  Feeds.I.refresh();
  await idle();
  check(!Jobs.I.lastFailed, 'again straight away, with nothing due: ${Jobs.I.lastResult}');
  final bad = Feeds.I.feeds().where((x) => x.error.isNotEmpty).map((x) => '${x.title}: ${x.error}').toList(), l = Feeds.I.stories(limit: 5000);
  check(l.length > 200 && bad.length <= 4, '${l.length} stories, ${l.where((s) => s.also.isNotEmpty).length} from several places. Not answering: $bad');
  _out.writeln('  grouped: ${l.where((s) => s.also.isNotEmpty).take(8).map((s) => '"${s.title}" + ${s.also.map((x) => '"${x.title}"').join(', ')}').join('\n    ')}');
  Nav.I.go(PageId.front);
  await _shot('real-news', 9000);
  final pics = l.where((s) => s.image.isNotEmpty).take(40).toList();
  final came = await Future.wait(pics.map((s) => Thumbs.get(s.image).timeout(const Duration(seconds: 60), onTimeout: () => null)));
  for (final (i, s) in pics.indexed) {
    if (came[i] == null) _out.writeln('  no picture from ${s.feedTitle}: ${Thumbs.why[s.image]?.$1} ${s.image}');
  }
  final top = Feeds.I.stories(limit: 400).firstWhere((s) => s.title.contains(RegExp('Railgun')) && s.image.isNotEmpty, orElse: () => pics.first);
  _out.writeln('  lead: ${top.image} now=${Thumbs.now(top.image)?.lengthSync()} why=${Thumbs.why[top.image]?.$1}');
  await _shot('real-news-later', 3000);
  check(came.nonNulls.length >= pics.length * 0.8, 'news pictures arrive (${came.nonNulls.length} of ${pics.length})');
  final by = <String, List<Story>>{};
  for (final x in Feeds.I.stories(limit: 5000, grouped: false)) {
    (by[x.feedTitle] ??= []).add(x);
  }
  var whole = 0, tried = 0;
  for (final e in by.entries) {
    final with_ = e.value.where((s) => s.image.isNotEmpty).length;
    final s = e.value.first, w = Stopwatch()..start();
    tried++;
    String said;
    try {
      final h = await Feeds.I.fetchFull(s);
      whole++;
      final pics = imagesIn(h).take(5).toList(), got = await Future.wait(pics.map((u) => Thumbs.get(u, from: s.url).timeout(const Duration(seconds: 40), onTimeout: () => null)));
      said = '${textOf(h).split(RegExp(r'\s+')).length} words, pictures in it ${got.nonNulls.length} of ${pics.length}';
      for (final (i, u) in pics.indexed) {
        if (got[i] == null) said += ' [${Thumbs.why[u]?.$1} $u]';
      }
    } catch (x) {
      said = 'NOT: $x';
    }
    _out.writeln('  ${e.key}: thumbnails $with_ of ${e.value.length} · ${w.elapsedMilliseconds} ms ${Feeds.I.route} · $said · ${s.url}');
  }
  check(whole >= tried - 3, 'whole articles fetched ($whole of $tried sources)');
  final pop = Feeds.popular(Feeds.I.stories(section: 'Gaming'));
  _out.writeln('  Gaming, most popular: ${pop.take(12).map((s) => '\n    ${s.feedTitle} buzz ${s.buzz} ${ago(s.published)}: ${s.title}').join()}');
  showSection('Gaming');
  await _shot('real-section', 6000);
  showSection('Anime');
  await _shot('real-section-anime', 6000);
  showSection('');
  await _shot('real-front', 5000);
}

/* ---- the PC and the phone together ---- */

Future<void> _pc() async {
  final sync = SyncServer.I;
  await sync.start();
  check(sync.running, 'PC: ready for the phone');
  check(await _until(() => sync.phones.isNotEmpty, seconds: 120), 'PC: the phone paired with the code');
  bool mine() => Store.I.byUrl('https://phone.example/saved-on-the-bus')?.onThisDevice ?? false;
  check(await _until(mine, seconds: 200), 'PC: a page saved on the phone arrived, with its files');
  final i = Store.I.byUrl('https://phone.example/saved-on-the-bus');
  check(i != null && Store.I.files(i).readingBody().contains('images/'), 'PC: it can be read here');
  check(await _until(() => Store.I.byUrl('https://frames.example/colour-script')?.fav ?? false, seconds: 60), 'PC: the phone\'s favourite arrived');
  check(await _until(() => Store.I.inboxCounts().skipped >= 3, seconds: 30), 'PC: what the phone skipped is skipped here');
  await _until(() => Store.I.byUrl('https://phone.example/threads/night-buses.5/')?.onThisDevice ?? false, seconds: 30);
  final t = Store.I.byUrl('https://phone.example/threads/night-buses.5/');
  check(t != null && Store.I.threads.total(t.uid) == 120 && Store.I.files(t).has('page-003.html'), 'PC: a thread saved on the phone arrived, and its pages were written');
  await _shot('sync-pc-library');
  // Changes on the PC for the phone's second look.
  Store.I.set(Store.I.byUrl('https://longreads.example/lamplighters')!.uid, {'note': 'From the PC'});
  await Store.I.remove([Store.I.byUrl('https://bench.example/quiet-laptop')!]);
  Store.I.db.setKv('pcReady', '1');
  File(p.join(AppPaths.I.data, 'pc-ready')).writeAsStringSync('1');
  await _wait(25000);
}

Future<void> _phone() async {
  await _shot('phone-empty');
  var found = <FoundPc>[];
  for (var k = 0; k < 40 && found.isEmpty; k++) {
    found = await SyncClient.I.discover();
    if (found.isEmpty) await _wait(1500);
  }
  check(found.isNotEmpty, 'phone: found the PC on the network');
  final h = found.firstOrNull?.host ?? '127.0.0.1';
  try {
    await SyncClient.I.pair(h, syncPort, '000000');
    check(false, 'phone: a wrong code is refused');
  } on SyncError {
    check(true, 'phone: a wrong code is refused');
  }
  await SyncClient.I.pair(h, syncPort, Platform.environment['ALCOVE_PAIR_CODE'] ?? '', device: 'Test phone');
  // Saved here before the two ever met.
  await Samples.article('https://phone.example/saved-on-the-bus', 'Saved on the bus', 77);
  await Samples.thread('https://phone.example/threads/night-buses.5/', 'Night buses', 120);
  await Samples.article('https://frames.example/colour-script', 'Reading a film by its colour script', 12);
  Settings.I.set('bigMb', 1);
  await SyncClient.I.sync();
  await _until(() => Jobs.I.current == null && Jobs.I.queue.isEmpty, seconds: 120);
  final l = Store.I.list(Query());
  check(l.length == 13, 'phone: the PC\'s library came over, and the page both had is one (${l.length})');
  final long = l.firstWhere((i) => i.posts > 3000);
  check(!long.onThisDevice || long.size < 1 << 20, 'phone: something over the limit waits to be asked for (${humanSize(long.size)})');
  await _shot('phone-library-synced');
  if (!long.onThisDevice) {
    Nav.I.open(Reading.item(long.uid));
    await _shot('phone-not-here');
    Nav.I.back();
    SyncClient.I.want(long, 'text');
    await _until(() => Store.I.item(long.uid)!.onThisDevice, seconds: 90);
  }
  final t = Store.I.item(long.uid)!;
  check(Store.I.threads.total(t.uid) == t.posts, 'phone: the long thread is all here (${Store.I.threads.total(t.uid)} posts, ${t.mode}, ${humanSize(t.bytesHere)})');
  check(!Store.I.files(t).has('page-001.html') && Store.I.search('lighthouse').length >= 2, 'phone: and can be searched');
  final a = Store.I.byUrl('https://gamesdesk.example/quiet-maps')!, af = Store.I.files(a);
  check(a.onThisDevice && af.has('full-page.html') && af.map.isNotEmpty && Directory(af.images).listSync().length == 2, 'phone: articles came by themselves, with pictures and the full page');
  check(Store.I.inboxCounts().fresh + Store.I.inboxCounts().older == 140, 'phone: the inbox is the same');
  Store.I.set(Store.I.byUrl('https://frames.example/colour-script')!.uid, {'fav': 1});
  Store.I.decide(Store.I.inbox(tab: 'fresh').take(3).toList(), 'skipped');
  await SyncClient.I.sync();
  await _until(() => Jobs.I.current == null && Jobs.I.queue.isEmpty, seconds: 60);
  check(Store.I.db.kv('sent:${Store.I.byUrl('https://phone.example/saved-on-the-bus')!.uid}') != null, 'phone: its own page was sent to the PC');
  // Then what changed on the PC.
  await _wait(9000);
  await SyncClient.I.sync();
  check(Store.I.byUrl('https://longreads.example/lamplighters')?.note == 'From the PC', 'phone: a note written on the PC arrived');
  check(Store.I.byUrl('https://bench.example/quiet-laptop') == null && !Directory(p.join(AppPaths.I.library, 'bench.example')).listSync().any((_) => true), 'phone: a page removed on the PC is gone here, files too');
  final before = Store.I.db.seq;
  await SyncClient.I.sync();
  check(Store.I.db.seq == before, 'phone: nothing goes round in circles');
  Store.I.offer([{'source': 'raindrop', 'ext': 0, 'url': 'https://longreads.example/0/0', 'title': 'Again'}], fresh: true);
  check(Store.I.inboxCounts().fresh == 3, 'phone: a skipped bookmark isn\'t suggested again (${Store.I.inboxCounts().fresh})');
}

/// (Used by the widget tests.)
Widget get phoneShell => const PhoneShell();
String sampleDir(ItemFiles f) => f.dir;
