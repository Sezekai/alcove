import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show log;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart' show InAppWebViewController;

import 'catalog.dart';
import 'db.dart';
import 'feed_parse.dart';
import 'htmlx.dart';
import 'jobs.dart';
import 'log.dart';
import 'model.dart';
import 'page_browser.dart';
import 'settings.dart';
import 'store.dart';
import 'story_pictures.dart';
import 'urls.dart';

class FoundFeed {
  FoundFeed(this.url, this.feed);
  final String url;
  final ParsedFeed feed;
}

/// The news: sources, their stories, and the front page made from them.
class Feeds extends ChangeNotifier {
  Feeds._();
  static final Feeds I = Feeds._();
  Db get _db => Store.I.db;
  void changed() => notifyListeners();

  static const jobName = 'Fetching the news';

  /* ---- shared choices (the same on the PC and the phone) ---- */

  T _pref<T>(String k, T d) {
    final v = _db.raw.select('SELECT value FROM prefs WHERE uid=?', [k]).firstOrNull?['value'] as String?;
    if (v == null || v.isEmpty) return d;
    try {
      return jsonDecode(v) as T;
    } catch (_) {
      return d;
    }
  }

  void _setPref(String k, Object? v) {
    _db.put('prefs', k, {'value': jsonEncode(v)});
    notifyListeners();
  }

  /// Sections in order: name and whether it's hidden.
  List<({String name, bool hidden})> get sections {
    final l = _pref<List>('sections', [for (final s in sectionNames) {'name': s}]);
    final out = [for (final x in l.cast<Map>()) (name: '${x['name']}', hidden: x['hidden'] == true)];
    for (final f in feeds()) {
      if (f.section.isNotEmpty && !out.any((s) => s.name == f.section)) out.add((name: f.section, hidden: false));
    }
    return out;
  }

  set sections(List<({String name, bool hidden})> l) => _setPref('sections', [for (final s in l) {'name': s.name, if (s.hidden) 'hidden': true}]);

  void renameSection(String from, String to) {
    _db.tx(() {
      for (final f in feeds().where((f) => f.section == from)) {
        _db.put('feeds', f.uid, {'section': to});
      }
      sections = [for (final s in sections) if (s.name == from) (name: to, hidden: s.hidden) else if (s.name != to) s];
    });
    notifyListeners();
  }

  List<String> get muteWords => _pref<List>('muteWords', const []).cast<String>();
  set muteWords(List<String> l) => _setPref('muteWords', l);

  /* ---- sources ---- */

  List<Feed> feeds() => [
    for (final r in _db.raw.select('''
SELECT feeds.*, feedstate.error, feedstate.checked,
 (SELECT COUNT(*) FROM stories s LEFT JOIN marks m ON m.uid=s.uid WHERE s.feed=feeds.uid AND COALESCE(m.read,0)=0) unread
FROM feeds LEFT JOIN feedstate ON feedstate.uid=feeds.uid WHERE deleted=0 ORDER BY ord, title COLLATE NOCASE'''))
      Feed.of(r),
  ];

  static String idFor(String url) => 'f${sha1.convert(utf8.encode(canon(url))).toString().substring(0, 18)}';
  bool has(String url) => url.isNotEmpty && _db.raw.select('SELECT 1 FROM feeds WHERE uid=? AND deleted=0', [idFor(url)]).isNotEmpty;

  Feed add(String url, {required String title, required String section, String site = '', String kind = 'feed'}) {
    final uid = idFor(url);
    addAll([(url: url, title: title, section: section, site: site, kind: kind)]);
    return feeds().firstWhere((f) => f.uid == uid);
  }

  /// Several at once are fetched as one job, so there's one honest progress bar.
  void addAll(List<({String url, String title, String section, String site, String kind})> l) {
    if (l.isEmpty) return;
    _db.tx(() {
      for (final f in l) {
        _db.put('feeds', idFor(f.url), {'url': f.url, 'title': f.title, 'section': f.section, 'site': f.site, 'kind': f.kind, 'deleted': 0, 'muted': 0, 'added': nowMs()});
      }
    });
    notifyListeners();
    refresh(only: {for (final f in l) idFor(f.url)});
  }

  void set(String uid, Map<String, Object?> f) {
    _db.put('feeds', uid, f);
    notifyListeners();
  }

  void remove(Feed f) {
    _db.tx(() {
      _db.put('feeds', f.uid, {'deleted': 1});
      _db.raw.execute('DELETE FROM stories WHERE feed=?', [f.uid]);
    });
    notifyListeners();
  }

  static HttpClient _client() => HttpClient()
    ..connectionTimeout = const Duration(seconds: 15)
    ..userAgent = alcoveAgent;

  static Future<({int status, String body, String etag, String modified, String address})> _fetch(String url, {String etag = '', String modified = ''}) async {
    final c = _client();
    try {
      final req = await c.getUrl(Uri.parse(url));
      req.headers.set(HttpHeaders.acceptHeader, 'application/rss+xml, application/atom+xml, application/feed+json, application/xml;q=0.9, text/html;q=0.8, */*;q=0.5');
      if (etag.isNotEmpty) req.headers.set(HttpHeaders.ifNoneMatchHeader, etag);
      if (modified.isNotEmpty) req.headers.set(HttpHeaders.ifModifiedSinceHeader, modified);
      final r = await req.close().timeout(const Duration(seconds: 25));
      final bytes = <int>[];
      await for (final x in r.timeout(const Duration(seconds: 25))) {
        bytes.addAll(x);
        if (bytes.length > 25 << 20) throw const HttpException('The feed is too large');
      }
      final latin = (r.headers.contentType?.charset ?? '').toLowerCase().startsWith('iso-8859') || RegExp('encoding=["\']iso-8859', caseSensitive: false).hasMatch(latin1.decode(bytes.take(200).toList()));
      return (
        status: r.statusCode, body: latin ? latin1.decode(bytes) : utf8.decode(bytes, allowMalformed: true), etag: r.headers.value('etag') ?? '', modified: r.headers.value('last-modified') ?? '',
        address: r.redirects.isEmpty ? url : Uri.parse(url).resolveUri(r.redirects.last.location).toString(),
      );
    } finally {
      c.close(force: true);
    }
  }

  /// Finds the feed of a site from any address: the feed itself, the site's
  /// own pointer to it, or the usual places.
  static Future<List<FoundFeed>> find(String typed) async {
    var url = typed.trim();
    if (url.isEmpty) return [];
    if (!url.contains('://')) url = 'https://$url';
    final r = await _fetch(url);
    if (r.status == 200) {
      final f = parseFeed(r.body, r.address);
      if (f != null) return [FoundFeed(url, f)];
    }
    final tries = <String>[for (final l in feedLinks(r.body, r.address)) l.url];
    final o = Uri.parse(r.address).origin;
    if (tries.isEmpty) tries.addAll(['$o/feed/', '$o/rss.xml', '$o/feed.xml', '$o/atom.xml', '$o/index.xml', '$o/rss']);
    final out = <FoundFeed>[];
    for (final t in tries.take(8)) {
      try {
        final x = await _fetch(t);
        final f = x.status == 200 ? parseFeed(x.body, x.address) : null;
        if (f != null && f.stories.isNotEmpty) out.add(FoundFeed(t, f));
      } catch (_) {}
      if (out.length >= 4) break;
    }
    if (out.isEmpty && r.status >= 400) throw HttpException('The site answered ${r.status}.');
    return out;
  }

  /// OPML in: every source the file names. Returns how many were new.
  int importOpml(String text) {
    var n = 0;
    _db.tx(() {
      for (final f in parseOpml(text)) {
        if (has(f.url)) continue;
        _db.put('feeds', idFor(f.url), {'url': f.url, 'title': f.title.isEmpty ? hostOf(f.url) : f.title, 'section': f.section.isEmpty ? 'Other' : f.section, 'site': f.site, 'kind': 'feed', 'deleted': 0, 'added': nowMs()});
        n++;
      }
    });
    notifyListeners();
    if (n > 0) refresh();
    return n;
  }

  String exportOpml() => makeOpml([for (final f in feeds()) (url: f.url, title: f.title, section: f.section, site: f.site)]);

  /* ---- fetching ---- */

  DateTime? get lastFetch => DateTime.tryParse(Settings.I.s('newsFetched'));

  /// Told about new stories (for the phone's notification, off unless chosen).
  void Function(int n)? onNew;

  void refresh({Set<String>? only, bool force = false}) {
    final name = only == null ? jobName : '$jobName (${only.length == 1 ? feeds().where((f) => f.uid == only.first).firstOrNull?.title ?? 'one source' : '${only.length} sources'})';
    if (only == null && Jobs.I.isQueued(name)) return;
    Jobs.I.add(Job(name, (job) => _refresh(job, only, force)));
  }

  Future<String?> _refresh(Job job, Set<String>? only, bool force) async {
    final list = feeds().where((f) => only == null || only.contains(f.uid)).toList();
    var next = 0, done = 0, fresh = 0, bad = 0;
    job.progress(0, total: list.length, detail: plural(list.length, 'source'));
    var shown = DateTime.now();
    Future<void> worker() async {
      while (true) {
        // The wait comes first: another worker may take the last source during it.
        if (!await job.checkpoint() || next >= list.length) return;
        final f = list[next++];
        final st = _db.raw.select('SELECT * FROM feedstate WHERE uid=?', [f.uid]).firstOrNull;
        final due = force || only != null || ((st?['nextAt'] as int?) ?? 0) <= nowMs();
        if (due) {
          var error = '', etag = st?['etag'] as String? ?? '', modified = st?['modified'] as String? ?? '';
          var wait = 20 * 60000;
          try {
            final r = await _fetch(f.url, etag: only != null ? '' : etag, modified: only != null ? '' : modified);
            if (r.status == 200) {
              final p = parseFeed(r.body, r.address);
              if (p == null) {
                error = 'What came back isn\'t a feed any more.';
              } else {
                fresh += _take(f, p);
                etag = r.etag;
                modified = r.modified;
              }
            } else if (r.status == 429) {
              error = 'The site asked for fewer visits. Trying again in 2 hours.';
              wait = 2 * 3600000;
            } else if (r.status != 304) {
              error = r.status == 404 || r.status == 410 ? 'The feed is gone (${r.status}).' : 'The site answered ${r.status}.';
            }
          } on TimeoutException {
            error = 'Took too long to answer.';
          } on SocketException {
            error = 'Couldn\'t be reached.';
          } catch (e) {
            error = '$e';
          }
          if (error.isNotEmpty) bad++;
          _db.raw.execute('INSERT OR REPLACE INTO feedstate(uid,etag,modified,checked,error,nextAt) VALUES(?,?,?,?,?,?)', [f.uid, etag, modified, nowMs(), error, nowMs() + wait]);
          if (error.isNotEmpty) AppLog.I.warn('${f.title}: $error');
        }
        job.progress(++done, detail: '${f.title} · ${plural(fresh, 'new story', 'new stories')}');
        // Stories show up while the rest are still being fetched.
        if (fresh > 0 && DateTime.now().difference(shown).inMilliseconds > 1500) {
          _group();
          notifyListeners();
          shown = DateTime.now();
        }
      }
    }

    await Future.wait([for (var i = 0; i < 6; i++) worker()]);
    _tidy();
    _group();
    if (!job.cancelled && (only == null || list.length == feeds().length)) Settings.I.set('newsFetched', DateTime.now().toIso8601String());
    notifyListeners();
    if (fresh > 0) onNew?.call(fresh);
    findPictures();
    return '${plural(fresh, 'new story', 'new stories')}${bad > 0 ? ', ${plural(bad, 'source')} didn\'t answer' : ''}';
  }

  static const pictureJob = 'Finding pictures';

  /// Between two pages of the same site.
  static Duration pictureGap = const Duration(milliseconds: 900);

  /// Many feeds send no picture, or one the size of a stamp. The story's own page names its picture, so that's
  /// looked up: only the top of the page is read, one page at a time from each site, once for each story.
  void findPictures({bool again = false}) {
    if (again ? Jobs.I.queue.any((j) => j.name == pictureJob) : Jobs.I.isQueued(pictureJob)) return;
    final want = <String, List<({String uid, String feed, String url, String have})>>{}, per = <String, int>{};
    final since = DateTime.now().subtract(const Duration(days: 4)).millisecondsSinceEpoch;
    for (final r in _db.raw.select('SELECT s.uid, s.feed, s.url, s.image FROM stories s JOIN feeds f ON f.uid=s.feed AND f.deleted=0 AND f.muted=0 WHERE s.looked=0 AND s.published>? ORDER BY s.published DESC', [since])) {
      final have = r['image'] as String, url = r['url'] as String;
      if (!url.startsWith('http') || !smallPicture(have)) continue;
      if (nowMs() - (int.tryParse(_db.kv('ask:${Uri.tryParse(url)?.host}') ?? '') ?? 0) < 30 * 86400000) continue;
      if ((per[r['feed'] as String] = (per[r['feed'] as String] ?? 0) + 1) > 30) continue;
      (want[Uri.tryParse(url)?.host ?? ''] ??= []).add((uid: r['uid'] as String, feed: r['feed'] as String, url: url, have: have));
    }
    if (want.isEmpty) return;
    Jobs.I.add(Job(pictureJob, (job) async {
      final total = want.values.fold<int>(0, (a, l) => a + l.length), hosts = Queue.of(want.values);
      var done = 0, found = 0;
      job.progress(0, total: total, detail: plural(total, 'story', 'stories'));
      var shown = DateTime.now();
      Future<void> worker() async {
        while (true) {
          if (!await job.checkpoint() || hosts.isEmpty) return;
          final l = hosts.removeFirst();
          for (final (k, x) in l.indexed) {
            // Anything else that's waiting goes first; the rest of the pictures come after it.
            if (!await job.checkpoint() || Jobs.I.queue.isNotEmpty) return;
            if (k > 0) await Future<void>.delayed(pictureGap);
            final r = await pictureOf(x.url, have: x.have);
            if (r.stop) {
              // It doesn't want these visits. A refusal is remembered; "slow down" means another time.
              if (r.refused) _db.setKv('ask:${Uri.parse(x.url).host}', '${nowMs()}');
              job.progress(done += l.length - k);
              break;
            }
            // A picture that's the same on every page is the site's sign, not the story's.
            final ok = r.url.isNotEmpty && _db.raw.select('SELECT 1 FROM stories WHERE feed=? AND image=? AND uid<>? LIMIT 1', [x.feed, r.url, x.uid]).isEmpty;
            ok ? _db.raw.execute('UPDATE stories SET image=?, looked=2 WHERE uid=?', [r.url, x.uid]) : _db.raw.execute('UPDATE stories SET looked=1 WHERE uid=?', [x.uid]);
            if (ok) found++;
            job.progress(++done, detail: '${hostOf(x.url)} · ${plural(found, 'picture')} found');
            if (found > 0 && DateTime.now().difference(shown).inSeconds >= 4) {
              shown = DateTime.now();
              notifyListeners();
            }
          }
        }
      }

      await Future.wait([for (var i = 0; i < 6; i++) worker()]);
      if (found > 0) notifyListeners();
      if (!job.cancelled && Jobs.I.queue.isNotEmpty) scheduleMicrotask(() => findPictures(again: true));
      return '${plural(found, 'picture')} found';
    }));
  }

  int _take(Feed f, ParsedFeed p) {
    var n = 0;
    final oldest = DateTime.now().subtract(Duration(days: Settings.I.keepDays));
    _db.tx(() {
      if (f.title.isEmpty && p.title.isNotEmpty) _db.put('feeds', f.uid, {'title': p.title});
      if (f.site.isEmpty && p.site.isNotEmpty) _db.put('feeds', f.uid, {'site': p.site});
      for (final s in p.stories.take(200)) {
        if (s.title.isEmpty && s.html.isEmpty) continue;
        // The same story gets the same name on the PC and the phone, so "read" matches up.
        final uid = 's${sha1.convert(utf8.encode('${f.uid} ${s.id}')).toString().substring(0, 22)}';
        final at = s.published ?? DateTime.now();
        if (at.isBefore(oldest)) continue;
        final had = _db.raw.select('SELECT title, full FROM stories WHERE uid=?', [uid]).firstOrNull;
        if (had == null) {
          _db.raw.execute('INSERT INTO stories(uid,feed,url,canon,title,author,summary,html,image,published,got,comments) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)', [
            uid, f.uid, s.url, canon(s.url), s.title.isEmpty ? s.summary : s.title, s.author, s.summary, s.html, s.image, (at.isAfter(DateTime.now()) ? DateTime.now() : at).millisecondsSinceEpoch, nowMs(), s.comments,
          ]);
          n++;
          continue;
        }
        if (s.comments > 0) _db.raw.execute('UPDATE stories SET comments=? WHERE uid=?', [s.comments, uid]);
        if (had['full'] != 1) {
          // (A better picture found on the story's own page stays.)
          _db.raw.execute('UPDATE stories SET title=?, summary=?, html=?, image=CASE WHEN ?<>\'\' AND looked<2 THEN ? ELSE image END WHERE uid=?', [s.title.isEmpty ? s.summary : s.title, s.summary, s.html, s.image, s.image, uid]);
        }
      }
    });
    return n;
  }

  void takeForTest(String feed, ParsedStory s) {
    _take(feeds().firstWhere((f) => f.uid == feed), ParsedFeed('', '', [s]));
    _group();
  }

  void _tidy() {
    final cut = DateTime.now().subtract(Duration(days: Settings.I.keepDays)).millisecondsSinceEpoch;
    _db.raw.execute('DELETE FROM stories WHERE published<?', [cut]);
    for (final r in _db.raw.select('SELECT uid FROM marks WHERE at<? AND uid NOT IN (SELECT uid FROM stories)', [cut - 20 * 86400000])) {
      _db.raw.execute('DELETE FROM marks WHERE uid=?', [r['uid']]);
      _db.raw.execute("DELETE FROM clock WHERE tbl='marks' AND uid=?", [r['uid']]);
    }
  }

  /* ---- the same story from several places ---- */

  static const _dull = {'the', 'a', 'an', 'of', 'to', 'in', 'on', 'for', 'and', 'is', 'are', 'with', 'at', 'by', 'from', 'as', 'its', 'it', 'be', 'will', 'has', 'have', 'after', 'new', 'now', 'this', 'that', 'you', 'your', 'how', 'why', 'what', 'more', 'over', 'out', 'up', 'but', 'not', 'get', 'gets', 'was', 'his', 'her', 'their', 'first', 'says', 'review', 'news', 'trailer', 'video', 'watch', 'best', 'all', 'here', 'can', 'just', 'game', 'games', 'anime', 'manga', 'movie', 'film', 'season', 'series', 'release', 'date', 'reveals', 'reveal', 'announced', 'announces', 'most', 'anticipated', 'top', 'official', 'officially', 'streams', 'year', 'years', 'winter', 'spring', 'summer', 'autumn', 'fall', 'favorite', 'favourite', 'guide', 'every', 'part', '2nd', '3rd', 'gaming', 'moment', 'time', 'day', 'days', 'week', 'one', 'two', 'three', 'been', 'would', 'could', 'who', 'than', 'about', 'into', 'our', 'like', 'still', 'christmas', 'january', 'december'};

  static Set<String> keyWords(String title) => {
    for (final m in RegExp(r"[\p{L}\p{N}]+", unicode: true).allMatches(title.toLowerCase().replaceAll(RegExp(r"['’]s\b"), '')))
      if (m[0]!.length > 1 && !_dull.contains(m[0]) && !RegExp(r'^(19|20)\d\d$').hasMatch(m[0]!)) m[0]!,
  };

  /// Two headlines about the same thing share most of their telling words.
  static bool same(Set<String> a, Set<String> b) {
    final n = a.intersection(b).length, small = a.length < b.length ? a.length : b.length, big = a.length < b.length ? b.length : a.length;
    // Short headlines have to share everything ("Firefly Wedding" and nothing much else).
    if (small == 2) return n == 2 && big <= 4;
    return n >= 3 && n / small >= 0.6;
  }

  void _group() {
    final since = DateTime.now().subtract(const Duration(days: 4)).millisecondsSinceEpoch;
    final rs = _db.raw.select('SELECT uid, feed, canon, title, published, comments, buzz FROM stories WHERE published>? ORDER BY published', [since]);
    final groups = <({String id, int first, Set<String> words, Set<String> links})>[];
    final byWord = <String, Set<int>>{}, byLink = <String, int>{};
    final out = <String, String>{};
    for (final r in rs) {
      final w = keyWords(r['title'] as String), at = r['published'] as int, link = r['canon'] as String;
      int? g = link.isEmpty ? null : byLink[link];
      if (g == null) {
        final near = <int, int>{};
        for (final x in w) {
          for (final k in byWord[x] ?? const <int>{}) {
            near[k] = (near[k] ?? 0) + 1;
          }
        }
        for (final e in near.entries) {
          if (e.value >= 2 && at - groups[e.key].first < 2 * 86400000 && same(w, groups[e.key].words)) {
            g = e.key;
            break;
          }
        }
      }
      if (g == null) {
        groups.add((id: r['uid'] as String, first: at, words: w, links: {link}));
        g = groups.length - 1;
        for (final x in w) {
          (byWord[x] ??= {}).add(g);
        }
      }
      if (link.isNotEmpty) byLink[link] = g;
      out[r['uid'] as String] = groups[g].id;
    }
    _measure(rs, out);
    _db.tx(() {
      final st = _db.raw.prepare('UPDATE stories SET grp=? WHERE uid=? AND grp<>?');
      for (final e in out.entries) {
        st.execute([e.value, e.key, e.value]);
      }
      st.close();
    });
  }

  /// How talked-about each story is: the sources that have it, those writing about its subject, and its
  /// comments next to what's usual for its own source (so a site with a busy forum doesn't win everything).
  void _measure(List<Map<String, Object?>> rs, Map<String, String> grp) {
    final pairs = <String, Set<String>>{}, said = <String, List<int>>{}, cover = <String, Set<String>>{};
    // Two telling words together make a subject ("pokemon winds"); one alone can be chance.
    List<String> two(Set<String> w) {
      final l = w.where((x) => x.length > 2).take(12).toList()..sort();
      return [for (var a = 0; a < l.length; a++) for (var b = a + 1; b < l.length; b++) '${l[a]} ${l[b]}'];
    }

    final subjects = [for (final r in rs) two(keyWords(r['title'] as String))];
    for (final (i, r) in rs.indexed) {
      final feed = r['feed'] as String;
      for (final p in subjects[i]) {
        (pairs[p] ??= {}).add(feed);
      }
      (cover[grp[r['uid']] ?? ''] ??= {}).add(feed);
      final c = r['comments'] as int? ?? 0;
      if (c > 0) (said[feed] ??= []).add(c);
    }
    for (final l in said.values) {
      l.sort();
    }
    _db.tx(() {
      final st = _db.raw.prepare('UPDATE stories SET buzz=? WHERE uid=?');
      for (final (i, r) in rs.indexed) {
        var most = 1;
        for (final p in subjects[i]) {
          final n = pairs[p]!.length;
          if (n > most) most = n;
        }
        // The very same story elsewhere counts most, in whatever section that is.
        final same = ((cover[grp[r['uid']] ?? '']?.length ?? 1) - 1) * 1.6, subject = (log(most) * 1.1).clamp(0.0, 2.0);
        final c = r['comments'] as int? ?? 0, l = said[r['feed']];
        final talk = c == 0 || l == null ? 0.0 : (log(1 + c / (l[l.length ~/ 2] + 2)) * 0.9).clamp(0.0, 1.6);
        final b = double.parse((same + subject + talk).toStringAsFixed(3));
        if (((r['buzz'] as num?) ?? 0) != b) st.execute([b, r['uid']]);
      }
      st.close();
    });
  }

  /* ---- each source's colour ---- */

  /// Which colour a source has. Within a section no two are alike (until the colours run out).
  int colorOf(String feed) {
    if (_colors.isEmpty) {
      final n = <String, int>{};
      for (final r in _db.raw.select('SELECT uid, section FROM feeds WHERE deleted=0 ORDER BY added, title COLLATE NOCASE, uid')) {
        final s = r['section'] as String;
        _colors[r['uid'] as String] = n[s] = (n[s] ?? -1) + 1;
      }
    }
    return _colors[feed] ?? 0;
  }

  final Map<String, int> _colors = {};
  @override
  void notifyListeners() {
    _colors.clear();
    super.notifyListeners();
  }

  /* ---- reading ---- */

  /// Stories, newest first; the same story from several places is one entry.
  List<Story> stories({String section = '', String feed = '', bool unread = false, String text = '', int limit = 400, bool grouped = true}) {
    final w = ['feeds.deleted=0'], a = <Object?>[];
    if (feed.isEmpty) w.add('feeds.muted=0');
    if (section.isNotEmpty) {
      w.add('feeds.section=?');
      a.add(section);
    }
    if (feed.isNotEmpty) {
      w.add('stories.feed=?');
      a.add(feed);
    }
    if (unread) w.add('COALESCE(marks.read,0)=0');
    if (text.trim().isNotEmpty) {
      w.add('(stories.title LIKE ? OR stories.summary LIKE ?)');
      a.addAll(['%${text.trim()}%', '%${text.trim()}%']);
    }
    final rs = _db.raw.select('''
SELECT stories.uid, stories.feed, stories.url, stories.canon, stories.title, stories.author, stories.summary, stories.image, stories.published, stories.full, stories.grp, stories.buzz,
 feeds.title feedTitle, feeds.section section, feeds.kind kind, COALESCE(marks.read,0) isRead
FROM stories JOIN feeds ON feeds.uid=stories.feed LEFT JOIN marks ON marks.uid=stories.uid
WHERE ${w.join(' AND ')} ORDER BY published DESC LIMIT ?''', [...a, limit * 2]);
    final mute = [for (final m in muteWords) if (m.trim().isNotEmpty) RegExp('(?<![\\p{L}\\p{N}])${RegExp.escape(m.trim())}(?![\\p{L}\\p{N}])', caseSensitive: false, unicode: true)];
    final out = <Story>[], by = <String, Story>{};
    for (final r in rs) {
      final s = Story.of(r);
      if (mute.any((m) => m.hasMatch(s.title) || m.hasMatch(s.summary))) continue;
      final lead = grouped && s.grp.isNotEmpty ? by[s.grp] : null;
      if (lead != null && lead.feed != s.feed && !lead.also.any((x) => x.feed == s.feed)) {
        lead.also.add(s);
        continue;
      }
      if (lead != null) {
        out.add(s);
        continue;
      }
      out.add(s);
      if (s.grp.isNotEmpty) by[s.grp] = s;
    }
    return out.length > limit ? out.sublist(0, limit) : out;
  }

  /// How popular a story is now. Nobody publishes how many people read a story, so it's judged by how many
  /// of your sources cover it, how much its subject is talked about across them, and its comments; then by age.
  static double weight(Story s) {
    final h = DateTime.now().difference(s.published).inMinutes / 60;
    return (1 + s.buzz + (s.image.isNotEmpty ? 0.4 : 0)) / (1 + h / 20);
  }

  /// The most popular first, with the sources mixed: one source doesn't follow itself while others have something to show.
  static List<Story> popular(List<Story> l) {
    final left = [for (final s in l) (s, weight(s))]..sort((a, b) => b.$2.compareTo(a.$2));
    final by = <String, Queue<(Story, double)>>{};
    for (final x in left) {
      (by[x.$1.feed] ??= Queue()).add(x);
    }
    final gap = (by.length - 1).clamp(0, 4), last = <String, int>{}, out = <Story>[];
    while (by.isNotEmpty) {
      String? pick;
      var best = -1.0;
      for (final e in by.entries) {
        final ago = out.length - (last[e.key] ?? -99);
        // Just shown: it has to be far better than anything else to be shown again so soon.
        final w = e.value.first.$2 * (ago > gap ? 1 : (ago == 1 ? 0.0001 : 0.05 * ago));
        if (w > best) {
          best = w;
          pick = e.key;
        }
      }
      final q = by[pick]!;
      out.add(q.removeFirst().$1);
      last[pick!] = out.length - 1;
      if (q.isEmpty) by.remove(pick);
    }
    return out;
  }

  Story? story(String uid) {
    final r = _db.raw.select('SELECT stories.*, feeds.title feedTitle, feeds.section section, feeds.kind kind, COALESCE(marks.read,0) isRead FROM stories JOIN feeds ON feeds.uid=stories.feed LEFT JOIN marks ON marks.uid=stories.uid WHERE stories.uid=?', [uid]).firstOrNull;
    return r == null ? null : Story.of(r);
  }

  String html(String uid) => _db.raw.select('SELECT html FROM stories WHERE uid=?', [uid]).firstOrNull?['html'] as String? ?? '';

  void mark(Iterable<Story> l, bool read) {
    _db.tx(() {
      for (final s in l) {
        for (final x in [s, ...s.also]) {
          _db.put('marks', x.uid, {'read': read ? 1 : 0, 'at': nowMs()});
        }
      }
    });
    notifyListeners();
  }

  int get unread => _db.raw.select('SELECT COUNT(*) c FROM stories s JOIN feeds f ON f.uid=s.feed AND f.deleted=0 AND f.muted=0 LEFT JOIN marks m ON m.uid=s.uid WHERE COALESCE(m.read,0)=0').first['c'] as int;

  int _words(String h) => h.isEmpty ? 0 : textOf(h).split(RegExp(r'\s+')).length;

  /// Does the feed give only a taste of the article?
  bool isShort(Story s) => !s.full && _words(html(s.uid)) < 180;

  /// Should the whole article be fetched when it's opened? Newsletters come whole, when they come with any text.
  bool wantsFull(Story s) => !s.full && s.url.startsWith('http') && (s.kind != 'letter' || isShort(s));

  int _open = 0;

  /// How the last article came (for the tests).
  String route = '';

  /// Asks for a page plainly, saying it's Alcove. A site that refuses, or whose pages are empty without a browser, isn't asked again for a month.
  Future<({String html, String url, String host})?> _ask(String url) async {
    final host = Uri.parse(url).host, no = int.tryParse(_db.kv('ask:$host') ?? '') ?? 0;
    if (nowMs() - no < 30 * 86400000) return null;
    try {
      final r = await _fetch(url);
      if (r.status == 403 || r.status == 401 || r.status == 429) _db.setKv('ask:$host', '${nowMs()}');
      return r.status == 200 && r.body.contains('<') ? (html: r.body, url: r.address, host: host) : null;
    } catch (_) {
      return null;
    }
  }

  String _kept(Story s, String h, String image) {
    if (RegExp(r'favicon|/logo', caseSensitive: false).hasMatch(image)) image = '';
    _db.raw.execute("UPDATE stories SET html=?, full=1, image=CASE WHEN image='' THEN ? ELSE image END WHERE uid=?", [h, image, s.uid]);
    return h;
  }

  /// Reads the whole article from its own page. [onStep] is told how far it is and what it's doing.
  Future<String> fetchFull(Story s, {void Function(double f, String what)? onStep}) async {
    // (Going through stories quickly shouldn't open a dozen pages at once.)
    while (_open >= 3) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    _open++;
    PageBrowser? b;
    try {
      onStep?.call(0.05, 'Opening the page');
      final asked = _ask(s.url);
      b = await PageBrowser.open();
      // The page as the site gives it to Alcove by name. When that has the article, the page itself needn't be opened.
      final got = await asked;
      if (got != null) {
        onStep?.call(0.5, 'Reading the article');
        final d = await b.articleIn(got.html, got.url).catchError((Object _) => null);
        final h = d == null ? '' : cleanHtml('${d['html'] ?? ''}', base: got.url), n = _words(h);
        if (n >= (d?['sure'] == true ? 15 : 120) && n >= _words(html(s.uid)) * 0.95) {
          route = 'asked';
          return _kept(s, h, '${d!['image'] ?? ''}');
        }
        if (n < 60) _db.setKv('ask:${got.host}', '${nowMs()}');
      }
      route = 'opened';
      b.trace = (w) {
        final n = w.startsWith('progress ') ? int.tryParse(w.substring(9)) : null;
        if (n != null) onStep?.call(0.1 + 0.65 * n / 100, 'Loading the page');
      };
      await b.go(s.url);
      onStep?.call(0.8, 'Reading the article');
      await b.call('ready', args: [12000]);
      return await _read(b, s, onStep: onStep);
    } finally {
      _open--;
      if (b != null) unawaited(b.close());
    }
  }

  Future<String> _read(PageBrowser b, Story s, {void Function(double f, String what)? onStep, int wait = 12}) async {
    final feed = _words(html(s.uid));
    // Some sites check the browser for a few seconds and then let it in by themselves. That's waited for, and nothing more.
    var p = '${await b.call('problem') ?? ''}';
    for (var k = 0; k < wait && p == 'human'; k++) {
      onStep?.call(0.82, 'The site is checking the browser');
      await Future<void>.delayed(const Duration(seconds: 1));
      p = '${await b.call('problem') ?? ''}';
    }
    if (p.isNotEmpty) throw SaveTrouble(switch (p) { 'gone' => Trouble.gone, 'signin' => Trouble.signIn, 'blocked' => Trouble.blocked, 'human' => Trouble.human, _ => Trouble.other });
    var h = '', image = '';
    // A page that puts its text in late is given time to do it.
    for (var k = 0; k < 10; k++) {
      final d = await b.call('article');
      h = d is Map ? cleanHtml('${d['html'] ?? ''}', base: await b.address) : '';
      image = d is Map ? '${d['image'] ?? ''}' : '';
      if (_words(h) >= 80 || (d is Map && d['sure'] == true) || (_words(h) > 25 && k > 3)) break;
      onStep?.call(0.85 + k * 0.012, 'Waiting for the page to fill in');
      await Future<void>.delayed(const Duration(milliseconds: 800));
    }
    final n = _words(h);
    if (n < feed * 0.95 && feed >= 120) {
      // The feed already had all of it, and more than the page gives.
      h = html(s.uid);
    } else if (n < 15 || (n < feed && feed < 120)) {
      throw SaveTrouble(Trouble.empty);
    }
    return _kept(s, h, image);
  }

  /// Reads the article from a page that's open on the screen, if it isn't here yet.
  Future<void> readFrom(InAppWebViewController c, Story s) async {
    if (story(s.uid)?.full ?? true) return;
    try {
      final at = Uri.tryParse('${await c.getUrl()}'), own = Uri.tryParse(s.url);
      // (Not from some other page you've gone on to.)
      if (at == null || own == null || hostOf('$at') != hostOf(s.url) || at.path.length < 2 && own.path.length > 2) return;
      await _read(await PageBrowser.onScreen(c), s, wait: 0);
      notifyListeners();
    } catch (_) {
      // Still being checked, or not an article. It's tried again when the page next loads.
    }
  }
}
