import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'db.dart';
import 'htmlx.dart';
import 'item_files.dart';
import 'jobs.dart' show formatDuration;
import 'log.dart';
import 'model.dart';
import 'page_browser.dart';
import 'paths.dart';
import 'platform.dart';
import 'recycle.dart';
import 'settings.dart';
import 'single_file.dart';
import 'store.dart';
import 'urls.dart';

/// One page being saved right now.
class SaveTask {
  SaveTask(this.uid, this.url, this.title, this.opts);
  final String uid, url;
  String title;
  final Map<String, dynamic> opts;
  final Stopwatch clock = Stopwatch()..start();
  String step = 'Starting';
  int done = 0, total = 0, bytes = 0;
  bool paused = false, stopped = false;
  DateTime lastProgress = DateTime.now();
  PageBrowser? browser;

  /// 0–1 for this page. A thread counts its pages; anything else its steps.
  double get fraction => total <= 0 ? 0 : (done / total).clamp(0.0, 0.99);
  Duration? get left => done <= 0 || total <= 0 ? null : Duration(milliseconds: (clock.elapsedMilliseconds / done * (total - done)).round());
  bool get stalled => !paused && DateTime.now().difference(lastProgress).inSeconds >= 25;

  void at(int d, int t, String s) {
    if (d != done || s != step) lastProgress = DateTime.now();
    done = d;
    total = t;
    step = s;
    Saver.I.poke();
  }

  void note(String s) {
    if (s != step) lastProgress = DateTime.now();
    step = s;
    Saver.I.poke();
  }
}

class _Stopped implements Exception {}

class _Asking implements Exception {
  _Asking(this.pages);
  final int pages;
}

/// The queue of pages to save, and the saving itself.
///
/// The queue is in the database, so closing Alcove (or a crash) loses nothing:
/// threads carry on from the page they'd reached. Up to three sites are saved
/// from at once, one page at a time from each, with a pause between pages.
class Saver extends ChangeNotifier {
  Saver._();
  static final Saver I = Saver._();

  Db get _db => Store.I.db;
  final List<SaveTask> active = [];
  final Map<String, DateTime> _lastVisit = {};
  bool paused = false;
  bool _pumping = false, started = false;

  /// This run of the queue: when it began and what it has got through.
  DateTime? runStart;
  int runDone = 0, runFailed = 0, runBytes = 0;
  Duration _pausedFor = Duration.zero;
  DateTime? _pausedAt;
  Timer? _tick, _poke;

  /// Told when something finishes (the phone's notification, sync).
  void Function()? onChange;

  void poke() {
    _poke ??= Timer(const Duration(milliseconds: 120), () {
      _poke = null;
      notifyListeners();
      onChange?.call();
    });
  }

  void start() {
    started = true;
    paused = Settings.I.b('savingPaused', false);
    _db.raw.execute("UPDATE queue SET state='waiting' WHERE state='working'");
    _pump();
  }

  int _count(String w) => _db.raw.select('SELECT COUNT(*) c FROM queue WHERE $w').first['c'] as int;
  int get waiting => _count("state='waiting'");
  int get failed => _count("state='failed'");
  int get asking => _count("state='asking'");
  bool get busy => active.isNotEmpty;
  int get runTotal => runDone + runFailed + active.length + waiting;
  double get fraction {
    final t = runTotal;
    if (t == 0) return 0;
    return ((runDone + runFailed + active.fold<double>(0, (a, x) => a + x.fraction)) / t).clamp(0.0, 0.99);
  }

  Duration get elapsed {
    if (runStart == null) return Duration.zero;
    var d = DateTime.now().difference(runStart!) - _pausedFor;
    if (_pausedAt != null) d -= DateTime.now().difference(_pausedAt!);
    return d;
  }

  Duration? get left {
    final f = fraction;
    if (f < 0.004 || elapsed.inSeconds < 5) return null;
    return Duration(seconds: (elapsed.inSeconds / f * (1 - f)).round());
  }

  List<Map<String, Object?>> rows(String state, {int limit = 500}) => [
    for (final r in _db.raw.select('SELECT queue.*, items.title, items.site, items.kind, items.thumb FROM queue LEFT JOIN items ON items.uid=queue.uid WHERE queue.state=? ORDER BY queue.at LIMIT ?', [state, limit]))
      Map.of(r),
  ];

  /// Adds something to save. [opts]: phone (also the phone version), from/to
  /// (thread pages), op (only the starter's posts), archive (an Internet
  /// Archive address to read instead), ok (length already agreed), textOnly.
  void add(Item i, {Map<String, Object?> opts = const {}, String mode = 'save', bool first = false}) {
    if (active.any((t) => t.uid == i.uid)) return;
    final was = _db.raw.select('SELECT opts FROM queue WHERE uid=?', [i.uid]).firstOrNull;
    final o = {if (was != null) ...jsonDecode(was['opts'] as String) as Map, ...opts};
    if (i.linkOnly) Store.I.set(i.uid, {'linkOnly': 0}, quiet: true);
    _db.raw.execute("INSERT INTO queue(uid,url,mode,state,at,opts) VALUES(?,?,?,'waiting',?,?) ON CONFLICT(uid) DO UPDATE SET state='waiting', mode=excluded.mode, opts=excluded.opts, at=excluded.at, trouble='', detail=''", [
      i.uid, i.url, mode, first ? 0 : nowMs(), jsonEncode(o),
    ]);
    _pump();
    poke();
  }

  Item addUrl(String url, {String source = 'browser'}) {
    final i = Store.I.add(url, source: source);
    add(i, first: true);
    return i;
  }

  void addAll(List<Item> l, {Map<String, Object?> opts = const {}}) {
    _db.tx(() {
      for (final i in l) {
        add(i, opts: opts);
      }
    });
    _pump();
  }

  void togglePause() {
    paused = !paused;
    Settings.I.set('savingPaused', paused);
    if (paused) {
      _pausedAt = DateTime.now();
    } else {
      if (_pausedAt != null) _pausedFor += DateTime.now().difference(_pausedAt!);
      _pausedAt = null;
    }
    for (final t in active) {
      t.paused = paused;
      t.lastProgress = DateTime.now();
    }
    _pump();
    poke();
  }

  void pauseOne(SaveTask t) {
    t.paused = !t.paused;
    t.lastProgress = DateTime.now();
    poke();
  }

  /// Stops saving something. What's already kept stays kept.
  void cancel(String uid) {
    for (final t in active.where((t) => t.uid == uid)) {
      t.stopped = true;
      t.paused = false;
    }
    _db.raw.execute('DELETE FROM queue WHERE uid=?', [uid]);
    poke();
  }

  void stopAll() {
    _db.raw.execute("DELETE FROM queue WHERE state='waiting'");
    for (final t in active) {
      t.stopped = true;
      t.paused = false;
      _db.raw.execute('DELETE FROM queue WHERE uid=?', [t.uid]);
    }
    poke();
  }

  void retry({String? uid, String? trouble, String? host}) {
    _db.raw.execute("UPDATE queue SET state='waiting', trouble='', detail='', at=${nowMs()} WHERE state='failed'${uid == null ? '' : ' AND uid=?'}${trouble == null ? '' : ' AND trouble=?'}${host == null ? '' : ' AND url LIKE ?'}", [
      ?uid, ?trouble, if (host != null) '%$host%',
    ]);
    _pump();
    poke();
  }

  void answer(String uid, Map<String, Object?> opts) {
    final r = _db.raw.select('SELECT opts FROM queue WHERE uid=?', [uid]).firstOrNull;
    if (r == null) return;
    final o = {...jsonDecode(r['opts'] as String) as Map, ...opts, 'ok': true};
    _db.raw.execute("UPDATE queue SET state='waiting', opts=? WHERE uid=?", [jsonEncode(o), uid]);
    _pump();
    poke();
  }

  Future<void> _pump() async {
    if (_pumping || !started || paused || !PageBrowser.works) return;
    _pumping = true;
    try {
      while (!paused && active.length < Settings.I.atOnce) {
        final busyHosts = active.map((t) => hostOf(t.url)).toSet();
        final rs = _db.raw.select("SELECT * FROM queue WHERE state='waiting' ORDER BY at LIMIT 400");
        final r = rs.where((r) => !busyHosts.contains(hostOf(r['url'] as String))).firstOrNull;
        if (r == null) break;
        if (!AppPaths.I.ensureLibrary()) {
          AppLog.I.error('Saved pages can\'t be written: ${AppPaths.I.library} isn\'t there. Is its drive connected? Saving is paused.');
          paused = true;
          break;
        }
        final uid = r['uid'] as String, i = Store.I.item(uid);
        if (i == null) {
          _db.raw.execute('DELETE FROM queue WHERE uid=?', [uid]);
          continue;
        }
        if (runStart == null) {
          runStart = DateTime.now();
          runDone = runFailed = runBytes = 0;
          _pausedFor = Duration.zero;
        }
        _db.raw.execute("UPDATE queue SET state='working', tries=tries+1 WHERE uid=?", [uid]);
        final t = SaveTask(uid, r['url'] as String, i.heading, (jsonDecode(r['opts'] as String) as Map).cast<String, dynamic>());
        active.add(t);
        unawaited(_run(t, r['mode'] as String, i));
      }
    } finally {
      _pumping = false;
    }
    _tick ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (active.isEmpty) {
        _tick?.cancel();
        _tick = null;
      }
      notifyListeners();
    });
    poke();
  }

  Future<void> _run(SaveTask t, String mode, Item i) async {
    try {
      final what = await _save(t, mode, i);
      _db.raw.execute('DELETE FROM queue WHERE uid=?', [t.uid]);
      runDone++;
      runBytes += t.bytes;
      if (what.isNotEmpty) {
        Store.I.history('saved', what, uid: t.uid);
        AppLog.I.info('$what · ${formatDuration(t.clock.elapsed)}');
      }
    } on _Stopped {
      AppLog.I.info('Stopped saving ${t.title}');
    } on _Asking catch (a) {
      _db.raw.execute("UPDATE queue SET state='asking', progress=? WHERE uid=?", [jsonEncode({'pages': a.pages}), t.uid]);
    } catch (e, st) {
      final s = e is SaveTrouble
          ? e
          : e is FileSystemException
          ? SaveTrouble(Trouble.disk, e.message)
          : (e is SocketException || e is HttpException ? SaveTrouble(Trouble.offline, '$e') : SaveTrouble(Trouble.other, '$e'));
      if (!t.stopped) {
        runFailed++;
        _db.raw.execute("UPDATE queue SET state='failed', trouble=?, detail=? WHERE uid=?", [s.kind.name, s.detail, t.uid]);
        if (s.kind == Trouble.gone) Store.I.set(t.uid, {'dead': 1}, quiet: true);
        AppLog.I.warn('${t.title} (${hostOf(t.url)}) wasn\'t saved. $s');
        if (s.kind == Trouble.other) AppLog.I.fileOnly('$st');
      }
    } finally {
      _lastVisit[hostOf(t.url)] = DateTime.now();
      active.remove(t);
      unawaited(t.browser?.close());
      Store.I.changed();
      if (active.isEmpty && waiting == 0) {
        if (runStart != null && runDone + runFailed > 0) lastRun = 'Finished: $runDone saved${runFailed > 0 ? ', $runFailed not saved' : ''} · took ${formatDuration(elapsed)}';
        runStart = null;
      }
      poke();
      unawaited(_pump());
    }
  }

  String lastRun = '';

  /// Waits its turn: while paused, and until the site has had its breather.
  Future<void> _turn(SaveTask t, String host) async {
    while (true) {
      if (t.stopped) throw _Stopped();
      final last = _lastVisit[host];
      final wait = last == null ? Duration.zero : last.add(Duration(seconds: Settings.I.gapSeconds)).difference(DateTime.now());
      if (!t.paused && wait <= Duration.zero) break;
      await Future<void>.delayed(t.paused ? const Duration(milliseconds: 300) : (wait > const Duration(milliseconds: 500) ? const Duration(milliseconds: 500) : wait));
    }
    _lastVisit[host] = DateTime.now();
  }

  Future<String> _save(SaveTask t, String mode, Item i) async {
    var url = innerLink(t.url) ?? t.url;
    final archive = t.opts['archive'] as String?;
    if (archive != null) url = archive;
    final follow = mode == 'follow';
    // A PDF or picture is kept as the file it is.
    if (guessKind(url) == 'file') return _file(t, i, url);
    if (RegExp(r'(^|\.)(reddit\.com|redd\.it)$').hasMatch(hostOf(url))) throw SaveTrouble(Trouble.byHand);

    if (follow && i.isThread) url = i.meta['lastUrl'] as String? ?? _threadPageUrl(i, _lastPage(i));
    t.at(0, 6, 'Opening the page');
    await _turn(t, hostOf(url));
    final b = t.browser = await PageBrowser.open();
    await b.go(url);
    if (t.stopped) throw _Stopped();
    t.at(1, 6, 'Waiting for it to finish loading');
    await b.call('ready', args: [15000]);
    final address = await b.address;
    // A share link has led to the real page: that's the address to keep.
    if (archive == null && (isShareLink(t.url) || innerLink(t.url) != null) && hostOf(address) != hostOf(t.url)) {
      final twin = Store.I.byUrl(address);
      if (twin != null && twin.uid != i.uid) {
        _db.put('items', i.uid, {'deleted': 1});
        if (!twin.isSaved) add(twin);
        return '';
      }
      Store.I.set(i.uid, {'url': address, 'canon': canon(address), 'site': hostOf(address), 'kind': guessKind(address)}, quiet: true);
    }
    final kind = '${await b.call('kind')}';
    var problem = '${await b.call('problem') ?? ''}';
    if (problem.isEmpty && (b.httpStatus ?? 200) >= 400) {
      problem = switch (b.httpStatus) {
        404 || 410 => 'gone',
        401 => 'signin',
        403 || 451 => 'blocked',
        429 || 503 => 'busy',
        _ => '',
      };
    }
    if (problem == 'busy') throw SaveTrouble(Trouble.slow, 'The site asked to slow down (${b.httpStatus}).');
    if (kind == 'youtube') return _video(t, i, b, problem.isNotEmpty);
    if (problem.isNotEmpty) throw SaveTrouble(_trouble(problem), b.httpStatus == null ? '' : 'The site answered ${b.httpStatus}.');

    final d = kind == 'discourse' ? await b.call('discourse') : await b.call('read');
    // When a site has changed so much that its posts can't be told apart, the page is kept as it looks.
    final whole = d is Map ? d : (const {'x', 'instagram', 'tiktok', 'video'}.contains(kind) ? await b.call('article') : null);
    if (whole is! Map) throw SaveTrouble(Trouble.empty);
    if (d is! Map) AppLog.I.warn('$address couldn\'t be read as a post, so the page is kept as it looks.');
    final data = whole.cast<String, dynamic>();
    switch (data['type']) {
      case 'thread' when (data['posts'] as List).isNotEmpty:
        return _thread(t, i, b, data, follow: follow);
      case 'discourse':
        return _discourse(t, i, b, data, follow: follow);
      case 'post':
        return _post(t, i, b, data);
      case 'video':
        return _video(t, i, b, false, data);
      default:
        return _article(t, i, b, data, address);
    }
  }

  static Trouble _trouble(String s) => switch (s) {
    'gone' => Trouble.gone,
    'signin' => Trouble.signIn,
    'blocked' => Trouble.blocked,
    'human' => Trouble.human,
    _ => Trouble.other,
  };

  /// This item's folder: the one it has, or a new one.
  (String, ItemFiles) _place(Item i, String title, String site) {
    final now = Store.I.item(i.uid) ?? i;
    final dir = now.dir.isNotEmpty ? now.dir : ItemFiles.placeFor(site, title.isEmpty ? now.heading : title, DateTime.now());
    final f = ItemFiles(p.join(AppPaths.I.library, dir));
    Directory(f.dir).createSync(recursive: true);
    if (now.dir.isEmpty) Store.I.setLocal(i.uid, content: '', dir: dir);
    return (dir, f);
  }

  Future<void> _pictures(SaveTask t, PageBrowser b, ItemFiles f, Iterable<String> urls, {void Function(int, int)? tell}) async {
    // (Forums' attached files stay as links: their rules for programs leave them out.)
    final want = [for (final u in urls.toSet()) if (u.startsWith('http') && f.local(u) == null && !(Uri.tryParse(u)?.path.startsWith('/attachments/') ?? true)) u];
    if (want.isEmpty) return;
    final from = await b.address;
    var next = 0, done = 0, lost = 0;
    Future<void> one() async {
      while (next < want.length) {
        if (t.stopped) return;
        final u = want[next++];
        try {
          var r = await b.download(u, referer: from);
          if (r.status != 200 || r.type.contains('html')) {
            // Shown through a stand-in address that has stopped working: the picture's own address is tried once.
            final q = Uri.parse(u).queryParameters, own = q['u'] ?? q['image'] ?? '';
            if (own.startsWith('http')) r = await b.download(own, referer: from);
          }
          if (r.status == 200 && await f.addImage(u, r.type, r.bytes)) {
            t.bytes += r.bytes.length;
          } else {
            lost++;
          }
        } catch (e) {
          if (e is FileSystemException) rethrow;
          lost++;
        }
        tell?.call(++done, want.length);
        t.lastProgress = DateTime.now();
      }
    }

    await Future.wait([for (var k = 0; k < 4; k++) one()]);
    if (t.stopped) throw _Stopped();
    if (lost > 0) AppLog.I.fileOnly('${t.title}: $lost of ${want.length} pictures couldn\'t be fetched');
    f.saveMap();
  }

  /// Everything's on disk: the library is told.
  void _finish(SaveTask t, Item i, String dir, ItemFiles f, Map<String, Object?> fields, {Map<String, Object?> meta = const {}}) {
    final now = Store.I.item(i.uid) ?? i;
    final ver = '${(int.tryParse(now.content.split('.').first) ?? 0) + 1}.${_db.device}';
    final size = f.bytes(), text = f.bytes(textOnly: true);
    if (t.bytes == 0) t.bytes = size;
    _db.tx(() {
      Store.I.set(i.uid, {
        ...fields,
        'saved': nowMs(), 'content': ver, 'size': size, 'textSize': text, 'dead': t.opts['archive'] != null ? 1 : 0,
        'meta': {...now.meta, ...meta}..removeWhere((k, v) => v == null),
      }, quiet: true);
      Store.I.setLocal(i.uid, content: ver, dir: dir, bytes: size);
    });
    f.writeDetails(Store.I.item(i.uid)!);
  }

  static int? _ms(Object? iso) => DateTime.tryParse('${iso ?? ''}')?.millisecondsSinceEpoch;

  Future<String> _article(SaveTask t, Item i, PageBrowser b, Map<String, dynamic> d, String address) async {
    final wantFull = Settings.I.fullPages && SingleFile.I.installed && t.opts['full'] != false;
    final host = hostOf(address), wantPhone = wantFull && (t.opts['phone'] == true || Settings.I.phoneVersion || Settings.I.phoneSites.contains(host));
    final steps = 4 + (wantFull ? 2 : 0) + (wantPhone ? 2 : 0);
    t.title = '${d['title'] ?? ''}'.isEmpty ? t.title : '${d['title']}';
    t.at(2, steps, 'Loading the pictures further down');
    final hide = hiddenParts(host);
    if (hide.isNotEmpty) await b.call('unclutter', args: [hide]);
    await b.call('wake', args: [9000]);
    // Read again: pages often add to themselves while they load.
    final d2 = await b.call('read');
    if (d2 is Map && (hide.isNotEmpty || ((d2['words'] as num?) ?? 0) >= ((d['words'] as num?) ?? 0))) d = d2.cast<String, dynamic>();
    var html = cleanHtml('${d['html'] ?? ''}', base: address);
    var words = (d['words'] as num?)?.toInt() ?? 0;
    final join = (t.opts['join'] as num?)?.toInt() ?? 0;
    if (join > 1) (html, words) = await _joined(t, b, html, words, join);
    if (words < 5 && !wantFull) throw SaveTrouble(Trouble.empty);
    final title = '${d['title'] ?? ''}'.trim();
    final (dir, f) = _place(i, title, host);
    final cover = '${d['image'] ?? ''}';
    t.at(3, steps, 'Keeping the pictures');
    await _pictures(t, b, f, [...imagesIn(html), if (cover.isNotEmpty) cover], tell: (a, n) => t.note('Keeping the pictures ($a of $n)'));
    var full = false, note = '';
    if (wantFull) {
      t.at(4, steps, 'Keeping the whole page as it looks');
      try {
        final page = await b.fullPage(onNote: t.note, stop: () => t.stopped);
        await writeFileSafely(f.file('full-page.html').path, utf8.encode(page));
        full = true;
      } on SaveTrouble catch (e) {
        if (t.stopped) throw _Stopped();
        note = 'The whole page couldn\'t be kept, so only the clean version was. ($e)';
        AppLog.I.warn('$title: $note');
      }
      if (words < 5 && !full) throw SaveTrouble(Trouble.empty);
    }
    var phone = false;
    if (wantPhone && full) {
      t.at(6, steps, 'Keeping the phone version');
      await b.close();
      await _turn(t, host);
      final m = t.browser = await PageBrowser.open(mobile: true);
      try {
        await m.go(address);
        await m.call('ready', args: [12000]);
        await m.call('wake', args: [8000]);
        await writeFileSafely(f.file('phone-page.html').path, utf8.encode(await m.fullPage(onNote: t.note, stop: () => t.stopped)));
        phone = true;
      } on SaveTrouble catch (e) {
        if (t.stopped) throw _Stopped();
        AppLog.I.warn('$title: the phone version couldn\'t be kept. $e');
      }
    }
    t.at(steps - 1, steps, 'Writing it down');
    _db.tx(() => Store.I.index(i.uid, title, textOf(html)));
    final fields = {
      'kind': 'article', 'title': title.isEmpty ? i.heading : title, 'byline': d['byline'] ?? '', 'excerpt': d['excerpt'] ?? '', 'published': _ms(d['published']), 'words': words,
      'thumb': cover.isNotEmpty ? cover : (imagesIn(html).firstOrNull ?? i.thumb),
    };
    Store.I.set(i.uid, fields, quiet: true);
    f.writeReading(Store.I.item(i.uid)!, html, lang: '${d['lang'] ?? ''}');
    _finish(t, i, dir, f, fields, meta: {'full': full, 'phone': phone ? true : null, 'siteName': d['site'], 'note': note.isEmpty ? null : note, 'clean': words >= 40, 'archive': t.opts['archive']});
    return 'Saved ${fields['title']}';
  }

  /// The parts hidden by hand on a site ("Hide a part" in Alcove's browser).
  List<String> hiddenParts(String host) {
    final v = _db.raw.select('SELECT value FROM prefs WHERE uid=?', ['hide:$host']).firstOrNull?['value'] as String? ?? '';
    return v.isEmpty ? [] : (jsonDecode(v) as List).cast<String>();
  }

  void hidePart(String host, String selector) => _db.put('prefs', 'hide:$host', {'value': jsonEncode({...hiddenParts(host), selector}.toList())});
  void showParts(String host) => _db.put('prefs', 'hide:$host', {'value': '[]'});

  /// A page in several parts, or a forum Alcove doesn't know: follows "next page" and joins them.
  Future<(String, int)> _joined(SaveTask t, PageBrowser first, String html, int words, int most) async {
    final out = StringBuffer(html), been = {canon(await first.address)};
    var next = '${await first.call('nextLink') ?? ''}', n = 1;
    final b = await PageBrowser.open();
    try {
      while (next.isNotEmpty && n < most && been.add(canon(next))) {
        n++;
        t.note('Joining page $n');
        await _turn(t, hostOf(next));
        await b.go(next);
        await b.call('ready', args: [12000]);
        if ('${await b.call('problem') ?? ''}'.isNotEmpty) break;
        final hide = hiddenParts(hostOf(next));
        if (hide.isNotEmpty) await b.call('unclutter', args: [hide]);
        final d = await b.call('article');
        final h = d is Map ? cleanHtml('${d['html'] ?? ''}', base: next) : '';
        if (h.isEmpty) break;
        out.write('<h2>Page $n</h2>$h');
        words += ((d as Map)['words'] as num?)?.toInt() ?? 0;
        next = '${await b.call('nextLink') ?? ''}';
      }
    } finally {
      unawaited(b.close());
    }
    return ('$out', words);
  }

  Future<String> _file(SaveTask t, Item i, String url) async {
    t.at(0, 3, 'Downloading the file');
    await _turn(t, hostOf(url));
    final u = Uri.parse(url), c = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final res = await (await c.getUrl(u)).close();
      if (res.statusCode == 404 || res.statusCode == 410) throw SaveTrouble(Trouble.gone);
      if (res.statusCode == 401 || res.statusCode == 403) throw SaveTrouble(Trouble.blocked, 'The site answered ${res.statusCode}.');
      if (res.statusCode != 200) throw SaveTrouble(Trouble.other, 'The site answered ${res.statusCode}.');
      final type = res.headers.contentType?.mimeType ?? '';
      if (type.contains('html')) throw SaveTrouble(Trouble.other, 'The address gave a web page instead of a file.');
      final name = Uri.decodeComponent(u.pathSegments.lastWhere((s) => s.isNotEmpty, orElse: () => 'file')), ext = p.extension(name).toLowerCase();
      final title = i.title.isEmpty ? p.basenameWithoutExtension(name) : i.title;
      final (dir, f) = _place(i, title, hostOf(url));
      final part = f.file('file$ext.part'), sink = part.openWrite();
      try {
        await for (final chunk in res.timeout(const Duration(seconds: 40))) {
          if (t.stopped) throw _Stopped();
          sink.add(chunk);
          t.bytes += chunk.length;
          if (res.contentLength > 0) {
            t.at(t.bytes, res.contentLength, 'Downloading the file');
          } else {
            t.note('Downloading the file (${(t.bytes / 1048576).toStringAsFixed(1)} MB)');
          }
        }
      } finally {
        await sink.close();
      }
      if (f.has('file$ext')) f.file('file$ext').deleteSync();
      part.renameSync(f.file('file$ext').path);
      final pic = type.startsWith('image/');
      if (pic) {
        await f.addImage(url, type, f.file('file$ext').readAsBytesSync());
        f.saveMap();
      }
      _finish(t, i, dir, f, {'kind': 'file', 'title': title, if (pic) 'thumb': url}, meta: {'file': 'file$ext', 'type': type});
      return 'Saved $title';
    } finally {
      c.close(force: true);
    }
  }

  Future<String> _post(SaveTask t, Item i, PageBrowser b, Map<String, dynamic> d) async {
    final post = (d['post'] as Map).cast<String, dynamic>();
    final title = '${post['text'] ?? ''}'.replaceAll(RegExp(r'\s+'), ' ').trim();
    final head = title.isEmpty ? 'Post by ${post['name'] ?? post['handle']}' : (title.length > 120 ? '${title.substring(0, 118)}…' : title);
    t.title = head;
    final (dir, f) = _place(i, '${post['handle'] ?? ''} $head'.trim(), hostOf(await b.address));
    // Replies loaded earlier are kept, and new ones join them.
    final had = readPost(f);
    if (!Settings.I.replies) d['replies'] = const [];
    if (had != null) mergeReplies(d, had);
    t.at(3, 5, 'Keeping the pictures');
    await _pictures(t, b, f, postImages(d), tell: (a, n) => t.note('Keeping the pictures ($a of $n)'));
    t.at(4, 5, 'Writing it down');
    writePost(f, i, d);
    final replies = (d['replies'] as List? ?? const []);
    Store.I.index(i.uid, '${post['name']} @${post['handle']}', [post['text'], (post['quote'] as Map?)?['text'], for (final r in [...d['before'] as List? ?? const [], ...replies]) '${(r as Map)['name']}: ${r['text']}'].join('\n'));
    _finish(t, i, dir, f, {
      'kind': 'post', 'network': d['network'], 'title': head, 'byline': '${post['name'] ?? ''}', 'published': _ms(post['date']), 'excerpt': title,
      'thumb': post['media'] is List && (post['media'] as List).isNotEmpty ? mediaUrl((post['media'] as List).first as Map) : '',
    }, meta: {'handle': post['handle'], 'avatar': post['avatar'], 'replies': replies.length, 'moreReplies': d['more'] == true, 'photos': (post['media'] as List?)?.length});
    return 'Saved $head';
  }

  static Map<String, dynamic>? readPost(ItemFiles f) {
    try {
      return (jsonDecode(f.file('post.json').readAsStringSync()) as Map).cast<String, dynamic>();
    } catch (_) {
      return null;
    }
  }

  static void mergeReplies(Map<String, dynamic> into, Map<String, dynamic> had) {
    final l = into['replies'] = [...into['replies'] as List? ?? const []];
    final ids = {for (final r in l) '${(r as Map)['id']}'};
    for (final r in had['replies'] as List? ?? const []) {
      if (ids.add('${(r as Map)['id']}')) l.add(r);
    }
  }

  /// The picture to keep for a photo (the original) or a video (its still).
  static String mediaUrl(Map m) => m['type'] == 'photo' && '${m['src'] ?? ''}'.isNotEmpty ? '${m['src']}' : '${m['thumb'] ?? ''}';

  static List<String> postImages(Map<String, dynamic> d) {
    final out = <String>[];
    void one(Map? x) {
      if (x == null) return;
      if (x['avatar'] is String) out.add(x['avatar'] as String);
      for (final m in x['media'] as List? ?? const []) {
        final u = mediaUrl(m as Map);
        if (u.isNotEmpty) out.add(u);
      }
      one(x['quote'] as Map?);
    }

    one(d['post'] as Map?);
    for (final r in [...d['before'] as List? ?? const [], ...d['replies'] as List? ?? const []]) {
      one(r as Map);
    }
    return out;
  }

  /// post.json for Alcove, and reading.html for any browser.
  static void writePost(ItemFiles f, Item i, Map<String, dynamic> d) {
    writeStringSafelySync(f.file('post.json').path, jsonEncode(d));
    String one(Map x, {bool quote = false}) {
      final av = f.local('${x['avatar'] ?? ''}'), b = StringBuffer('<article class="post"><div class="who">${av == null ? '' : '<img src="$av" alt="">'}<div>${esc('${x['name'] ?? ''}')} <span>@${esc('${x['handle'] ?? ''}')} · ${esc('${x['date'] ?? ''}'.split('T').first)}</span></div></div>');
      b.write('<p>${esc('${x['text'] ?? ''}').replaceAll('\n', '<br>')}</p>');
      for (final m in x['media'] as List? ?? const []) {
        final u = f.local(mediaUrl(m as Map));
        if (u != null) b.write('<p><img src="$u" alt="${esc('${m['alt'] ?? ''}')}"></p>');
      }
      if (x['quote'] is Map) b.write('<blockquote>${one(x['quote'] as Map, quote: true)}</blockquote>');
      return '$b</article>\n';
    }

    final body = StringBuffer('<p class="by"><a href="${esc(i.url)}">${esc(i.url)}</a></p>');
    for (final r in d['before'] as List? ?? const []) {
      body.write(one(r as Map));
    }
    body.write(one(d['post'] as Map));
    final rs = d['replies'] as List? ?? const [];
    if (rs.isNotEmpty) body.write('<h2>Replies</h2>');
    for (final r in rs) {
      body.write(one(r as Map));
    }
    writeStringSafelySync(f.file('reading.html').path, ItemFiles.shell('${(d['post'] as Map)['name']}', '$body', url: i.url));
  }

  /// "Load more replies": opens the post again, presses on as many times as
  /// before, and keeps what's new.
  Future<int> moreReplies(Item i, void Function(String) note) async {
    final f = Store.I.files(i), had = readPost(f);
    if (had == null) return 0;
    final before = (had['replies'] as List? ?? const []).length;
    final b = await PageBrowser.open();
    try {
      note('Opening the post');
      await b.go(i.url);
      await b.call('ready', args: [15000]);
      final p = '${await b.call('problem') ?? ''}';
      if (p.isNotEmpty) throw SaveTrouble(_trouble(p));
      Map<String, dynamic>? d;
      var last = -1;
      for (var k = 0; k < 12; k++) {
        final r = await b.call('read');
        if (r is! Map) break;
        d = r.cast<String, dynamic>();
        mergeReplies(d, had);
        final n = (d['replies'] as List).length;
        note('${plural(n - before, 'new reply', 'new replies')} so far');
        if (n >= before + 15 || n == last && k > 2) break;
        last = n;
        await Future<void>.delayed(const Duration(milliseconds: 1500));
        final m = await b.call(d['network'] == 'instagram' ? 'instagramMore' : 'xMore', timeout: const Duration(seconds: 40));
        if (m == false || m == null) break;
      }
      if (d == null) return 0;
      final t = SaveTask(i.uid, i.url, i.heading, {})..browser = b;
      note('Keeping the pictures');
      await _pictures(t, b, f, postImages(d));
      writePost(f, i, d);
      _finish(t, i, i.dir, f, {}, meta: {'replies': (d['replies'] as List).length, 'moreReplies': d['more'] == true});
      Store.I.changed();
      return (d['replies'] as List).length - before;
    } finally {
      unawaited(b.close());
    }
  }

  Future<String> _video(SaveTask t, Item i, PageBrowser b, bool refused, [Map<String, dynamic>? got]) async {
    var d = got;
    if (d == null && !refused) {
      final r = await b.call('read');
      if (r is Map && '${r['title'] ?? ''}'.isNotEmpty) d = r.cast<String, dynamic>();
    }
    if (d == null) {
      // YouTube's own card for other sites: title, channel and picture.
      final m = RegExp(r'watch\?v=([\w-]+)').firstMatch(canon(i.url));
      if (m == null) throw SaveTrouble(Trouble.empty);
      final watch = 'https://www.youtube.com/watch?v=${m[1]}';
      final r = await b.download('https://www.youtube.com/oembed?format=json&url=${Uri.encodeComponent(watch)}');
      if (r.status == 404 || r.status == 400) throw SaveTrouble(Trouble.gone);
      if (r.status == 401 || r.status == 403) throw SaveTrouble(Trouble.gone, 'The video is private.');
      if (r.status != 200) throw SaveTrouble(Trouble.other, 'YouTube answered ${r.status}.');
      final o = jsonDecode(utf8.decode(r.bytes)) as Map;
      d = {'network': 'youtube', 'title': o['title'], 'channel': o['author_name'], 'channelUrl': o['author_url'], 'thumb': o['thumbnail_url'], 'url': watch, 'text': '', 'short': true};
    }
    var title = '${d['title'] ?? ''}'.trim().isEmpty ? i.heading : '${d['title']}'.replaceAll(RegExp(r'\s+'), ' ').trim();
    // On TikTok the title is the whole caption. (It's kept in full underneath.)
    if (title.length > 130) title = '${title.substring(0, title.lastIndexOf(' ', 120).clamp(60, 120))}…';
    final v = d;
    t.title = title;
    final (dir, f) = _place(i, title, hostOf(i.url));
    t.at(3, 5, 'Keeping the picture');
    var thumb = '${v['thumb'] ?? ''}';
    await _pictures(t, b, f, [if (thumb.isNotEmpty) thumb, if (v['avatar'] is String) v['avatar'] as String, for (final u in v['images'] as List? ?? const []) '$u']);
    if (f.local(thumb) == null && v['thumb2'] is String) {
      thumb = v['thumb2'] as String;
      await _pictures(t, b, f, [thumb]);
    }
    t.at(4, 5, 'Writing it down');
    writeStringSafelySync(f.file('video.json').path, jsonEncode(v));
    final text = '${v['text'] ?? ''}';
    final th = f.local(thumb);
    writeStringSafelySync(
      f.file('reading.html').path,
      ItemFiles.shell(title, '${th == null ? '' : '<p><a href="${esc(i.url)}"><img src="$th" alt=""></a></p>'}<h1>${esc(title)}</h1><p class="by">${esc('${v['channel'] ?? ''}')} · ${esc('${v['date'] ?? ''}'.split('T').first)}<br><a href="${esc(i.url)}">${esc(i.url)}</a></p><p>${esc(text).replaceAll('\n', '<br>')}</p>', url: i.url),
    );
    Store.I.index(i.uid, title, '${v['channel'] ?? ''}\n$text');
    final ex = text.replaceAll(RegExp(r'\s+'), ' ');
    _finish(t, i, dir, f, {'kind': 'video', 'network': v['network'] ?? '', 'title': title, 'byline': v['channel'] ?? '', 'published': _ms(v['date']), 'thumb': thumb, 'excerpt': ex.length > 300 ? ex.substring(0, 300) : ex}, meta: {'seconds': v['seconds'], 'partial': v['short']});
    return 'Saved the details of $title';
  }

  /* ---- threads ---- */

  int _lastPage(Item i) => i.pages < 1 ? 1 : i.pages;
  static String _threadPageUrl(Item i, int n) {
    final first = i.meta['first'] as String? ?? i.url;
    final pattern = i.meta['pattern'] as String? ?? '';
    return n <= 1 || pattern.isEmpty ? first : '$first${first.endsWith('/') ? '' : '/'}${pattern.replaceAll('{n}', '$n')}';
  }

  /// The first page's address, for forums that put the page in the query.
  static String _firstPage(String url) {
    final u = Uri.parse(url), q = Map.of(u.queryParameters)..removeWhere((k, _) => const {'start', 'page', 'p', 'sid', 'pp'}.contains(k));
    return u.replace(queryParameters: q.isEmpty ? null : q, fragment: '').toString().replaceAll(RegExp(r'[?#]+$'), '');
  }

  Future<String> _thread(SaveTask t, Item i, PageBrowser b, Map<String, dynamic> d, {required bool follow}) async {
    final title = '${d['title']}', pattern = '${d['pattern'] ?? ''}', first = pattern.isEmpty ? _firstPage('${d['first']}') : '${d['first']}', key = '${d['key']}', starter = '${d['starter'] ?? ''}';
    var pages = (d['pages'] as num).toInt();
    t.title = title;
    final known = Store.I.item(i.uid)!, meta = known.meta;
    final host = hostOf(first);
    var from = (t.opts['from'] as num?)?.toInt() ?? 1, to = (t.opts['to'] as num?)?.toInt() ?? 0;
    final tail = (t.opts['tail'] as num?)?.toInt() ?? 0;
    final op = t.opts['op'] == true || meta['op'] == true;
    if (tail > 0) from = (pages - tail + 1).clamp(1, pages);
    final again = follow || (known.isSaved && meta['partial'] != true && t.opts['from'] == null);
    if (again) from = _lastPage(known).clamp(1, pages);
    // Carry on from where a stopped or interrupted save had got to.
    final prog = jsonDecode(_db.raw.select('SELECT progress FROM queue WHERE uid=?', [i.uid]).firstOrNull?['progress'] as String? ?? '{}') as Map;
    final at = (prog['next'] as num?)?.toInt() ?? 0;
    if (at > from) from = at;
    // A very long thread asks first.
    final limit = isPhone ? 50 : 100;
    final count0 = (to == 0 ? pages : to) - from + 1;
    if (count0 > limit && t.opts['ok'] != true && !again && at == 0) throw _Asking(pages);

    final (dir, f) = _place(i, title, host);
    Store.I.set(i.uid, {
      'kind': 'thread', 'title': title, 'site': host, 'byline': starter, 'url': first, 'canon': canon(first), if (known.words == 0) 'published': _ms(((d['posts'] as List).first as Map)['date']),
      'meta': {...known.meta, 'pages': known.pages == 0 ? pages : known.pages, 'first': first, 'pattern': pattern, 'software': d['software'], 'section': d['section'], 'locked': d['locked'], 'op': op ? true : null},
    }, quiet: true);
    final start = from;
    int last() => to == 0 ? pages : to.clamp(from, pages);
    final had = Store.I.threads.total(i.uid);
    var fresh = 0;
    // Forums without page numbers in their addresses are followed by their "next" link.
    if (pattern.isEmpty && follow) from = (d['page'] as num).toInt();
    Map<String, dynamic>? page = (d['page'] as num).toInt() == from ? d : null;
    var n = from;
    var next = page == null ? '' : '${d['next'] ?? ''}', here = page == null ? '' : await b.address;
    var waits = 0;
    while (true) {
      final span = last() - start + 1;
      t.at(n - start, span, 'Page ${count(n)} of ${count(last())} · ${plural(Store.I.threads.total(i.uid), 'post')}');
      if (page == null) {
        await _turn(t, host);
        final url = pattern.isNotEmpty ? (n == 1 ? first : '$first${first.endsWith('/') ? '' : '/'}${pattern.replaceAll('{n}', '$n')}') : (next.isEmpty && n == 1 ? first : next);
        if (url.isEmpty) break;
        here = url;
        final r = await b.call('threadPage', args: [key, url], timeout: const Duration(seconds: 60), stop: () => t.stopped);
        if (r is! Map) throw SaveTrouble(Trouble.slow);
        if (r['wait'] != null) {
          if (++waits > 6) throw SaveTrouble(Trouble.slow, 'The site keeps asking to slow down. What was saved so far is kept; retry later.');
          final s = (r['wait'] as num).toInt().clamp(10, 600);
          for (var k = s; k > 0 && !t.stopped; k--) {
            t.note('The site asked for a pause: $k s');
            await Future<void>.delayed(const Duration(seconds: 1));
          }
          continue;
        }
        if (r['problem'] != null) {
          _partial(t, i, dir, f, meta: {'pages': n - 1, 'partial': true});
          throw SaveTrouble(_trouble('${r['problem']}'), 'It stopped at page $n. The pages before it are kept.');
        }
        page = r.cast<String, dynamic>();
      }
      waits = 0;
      pages = (page['pages'] as num?)?.toInt() ?? pages;
      if (pages < n) pages = n;
      var posts = (page['posts'] as List).cast<Map<String, dynamic>>();
      if (op) posts = posts.where((x) => x['author'] == starter).toList();
      fresh += Store.I.threads.merge(i.uid, posts, starter: starter, page: n, whole: !op);
      await _pictures(t, b, f, Store.I.threads.images(i.uid, page: n), tell: (a, m) => t.note('Page ${count(n)} of ${count(last())} · pictures $a of $m'));
      _db.raw.execute('UPDATE queue SET progress=? WHERE uid=?', [jsonEncode({'next': n + 1, 'pages': pages}), i.uid]);
      next = '${page['next'] ?? ''}';
      page = null;
      if (n >= last() && (pattern.isNotEmpty || next.isEmpty)) break;
      if (to > 0 && n >= to) break;
      n++;
      if (pattern.isEmpty && n > pages) pages = n;
      if (n - start > 0 && (n - start) % 60 == 0) _partial(t, i, dir, f, meta: {'pages': n - 1, 'partial': true});
      if (t.stopped) {
        _partial(t, i, dir, f, meta: {'pages': n - 1, 'partial': true});
        throw _Stopped();
      }
    }
    return _threadDone(t, i, dir, f, title, pages: n, fresh: fresh, had: had, follow: follow, locked: d['locked'] == true, from: start, lastUrl: pattern.isEmpty ? here : null);
  }

  /// A thread that isn't finished yet can already be read.
  void _partial(SaveTask t, Item i, String dir, ItemFiles f, {required Map<String, Object?> meta}) {
    final n = Store.I.threads.total(i.uid);
    if (n == 0) return;
    _finish(t, i, dir, f, {}, meta: {...meta, 'posts': n});
  }

  Future<String> _threadDone(SaveTask t, Item i, String dir, ItemFiles f, String title, {required int pages, required int fresh, required int had, required bool follow, required bool locked, required int from, String? lastUrl}) async {
    t.note('Writing the thread down');
    final now = Store.I.item(i.uid)!, n = Store.I.threads.total(i.uid);
    final first = had == 0;
    if (fresh == 0 && !first && now.isSaved && now.meta['partial'] != true) {
      Store.I.setMeta(i.uid, {'checked': nowMs(), 'locked': locked, if (locked && now.following) 'follow': 'off'}, quiet: true);
      return follow ? '' : '$title: no new replies';
    }
    await Store.I.threads.write(now, f);
    final ps = Store.I.threads.read(i.uid, limit: 1);
    final thumbs = Store.I.threads.read(i.uid, limit: 5).expand((x) => imagesIn('${x['html']}')).where((u) => f.local(u) != null).toList();
    _finish(t, i, dir, f, {
      'kind': 'thread', 'title': title, if (ps.isNotEmpty) 'excerpt': _short(textOf('${ps.first['html']}')), 'published': ps.firstOrNull?['date'], if (now.thumb.isEmpty) 'thumb': thumbs.firstOrNull ?? '',
      if (follow && fresh > 0) 'read': 0,
    }, meta: {
      'pages': pages, 'posts': n, 'partial': null, 'checked': nowMs(), 'locked': locked, 'lastUrl': lastUrl, 'startPage': now.meta['startPage'] ?? (from > 1 && first ? from : null),
      'new': first ? 0 : (now.newPosts + fresh), if (!first && fresh > 0) 'firstNew': now.newPosts > 0 && now.meta['firstNew'] != null ? now.meta['firstNew'] : Store.I.threads.read(i.uid, from: n - fresh, limit: 1).firstOrNull?['id'], if (locked && now.following) 'follow': 'off',
    });
    if (first) return 'Saved $title (${plural(n, 'post')}, ${plural(pages - from + 1, 'page')})';
    return '$title: ${plural(fresh, 'new reply', 'new replies')}${locked ? '. The thread is locked, so it isn\'t followed any more' : ''}';
  }

  static String _short(String s) {
    final x = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    return x.length > 300 ? '${x.substring(0, 298)}…' : x;
  }

  Future<String> _discourse(SaveTask t, Item i, PageBrowser b, Map<String, dynamic> d, {required bool follow}) async {
    final title = '${d['title']}', root = '${d['root']}', host = hostOf(root), starter = '${d['starter']}';
    final stream = (d['stream'] as List).map((x) => '$x').toList();
    t.title = title;
    const per = 20;
    if (stream.length > (isPhone ? 1000 : 2500) && t.opts['ok'] != true && !Store.I.item(i.uid)!.isSaved) throw _Asking((stream.length / per).ceil());
    final (dir, f) = _place(i, title, host);
    Store.I.set(i.uid, {'kind': 'thread', 'title': title, 'site': host, 'byline': starter, 'meta': {...i.meta, 'first': root, 'pattern': '', 'software': 'Discourse', 'locked': d['locked']}}, quiet: true);
    final had = Store.I.threads.total(i.uid);
    var fresh = Store.I.threads.merge(i.uid, (d['first'] as List).cast<Map<String, dynamic>>(), starter: starter, page: 1, byNumber: true, whole: false);
    final have = {for (final r in _db.raw.select('SELECT id FROM posts WHERE item=?', [i.uid])) '${r['id']}'};
    final want = stream.where((x) => !have.contains(x)).toList();
    for (var k = 0; k < want.length; k += per) {
      if (t.stopped) throw _Stopped();
      t.at(k, want.length, '${count(k)} of ${plural(want.length, 'post')}');
      await _turn(t, host);
      final r = await b.call('discourseMore', args: [root, want.skip(k).take(per).map(int.parse).toList()], timeout: const Duration(seconds: 50));
      if (r is! Map || r['posts'] == null) {
        if (r is Map && r['wait'] == 60) {
          t.note('The site asked for a pause of a minute');
          await Future<void>.delayed(const Duration(seconds: 60));
          k -= per;
          continue;
        }
        throw SaveTrouble(Trouble.slow, 'It stopped part way. What was saved is kept.');
      }
      fresh += Store.I.threads.merge(i.uid, (r['posts'] as List).cast<Map<String, dynamic>>(), starter: starter, page: k ~/ per + 2, byNumber: true, whole: false);
    }
    await _pictures(t, b, f, Store.I.threads.images(i.uid), tell: (a, n) => t.note('Keeping the pictures ($a of $n)'));
    return _threadDone(t, i, dir, f, title, pages: (stream.length / per).ceil(), fresh: fresh, had: had, follow: follow, locked: d['locked'] == true, from: 1);
  }

  /// "Save this page" in the browser screen, for a Reddit thread or a page
  /// that only opens properly by hand: keeps exactly what's on the screen.
  Future<Item> saveOpenPage(PageBrowser b, {void Function(String)? note}) async {
    final address = await b.address;
    final i = Store.I.add(address, source: 'browser');
    final t = SaveTask(i.uid, address, i.heading, {});
    active.add(t);
    runStart ??= DateTime.now();
    poke();
    try {
      final d = await b.call('read');
      if (d is! Map) throw SaveTrouble(Trouble.empty);
      final data = d.cast<String, dynamic>();
      final said = switch (data['type']) {
        'post' => await _post(t, i, b, data),
        'video' => await _video(t, i, b, false, data),
        _ => await _article(t..opts['phone'] = false, i, b, data, address),
      };
      Store.I.history('saved', said, uid: i.uid);
      runDone++;
      _db.raw.execute('DELETE FROM queue WHERE uid=?', [i.uid]);
      return Store.I.item(i.uid)!;
    } finally {
      active.remove(t);
      if (active.isEmpty && waiting == 0) runStart = null;
      Store.I.changed();
      poke();
    }
  }

  /// Followed threads that are due a look.
  void checkFollowed({bool all = false}) {
    if (!PageBrowser.works) return;
    final now = nowMs();
    for (final r in _db.raw.select("SELECT uid FROM items WHERE deleted=0 AND kind='thread' AND saved IS NOT NULL AND COALESCE(json_extract(meta,'\$.follow'),'off')<>'off'")) {
      final i = Store.I.item(r['uid'] as String)!;
      final every = switch (i.meta['follow']) { 'hourly' => 3600000, 'weekly' => 7 * 86400000, 'manual' => 1 << 52, _ => 86400000 };
      final last = (i.meta['checked'] as num?)?.toInt() ?? 0;
      // The phone leaves it to the PC, unless the PC hasn't been on for a while.
      if (!all && now - last < (isPhone ? every * 2 : every)) continue;
      if (!i.onThisDevice) continue;
      final q = _db.raw.select('SELECT state FROM queue WHERE uid=?', [i.uid]).firstOrNull;
      if (q != null && q['state'] != 'failed') continue;
      add(i, mode: 'follow');
    }
  }

  /// Takes the pictures and whole page away on this device, keeping the text.
  Future<void> makeTextOnly(Item i) async {
    final d = Directory(Store.I.folderOf(i));
    if (!d.existsSync()) return;
    for (final f in d.listSync(recursive: true).whereType<File>().toList()) {
      if (!ItemFiles.isText(p.relative(f.path, from: d.path))) await toRecycleBin(f.path);
    }
    Store.I.setLocal(i.uid, content: i.here, dir: i.dir, mode: 'text', bytes: Store.I.files(i).bytes());
    Store.I.changed();
  }
}
