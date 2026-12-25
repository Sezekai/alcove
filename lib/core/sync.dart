import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'db.dart';
import 'feeds.dart';
import 'htmlx.dart';
import 'item_files.dart';
import 'jobs.dart';
import 'log.dart';
import 'model.dart';
import 'paths.dart';
import 'platform.dart';
import 'recycle.dart';
import 'saver.dart';
import 'settings.dart';
import 'store.dart';

/// Alcove's own ports, so the phone can find the PC (Sable, Orbit, Tether and
/// the others have theirs).
final int syncPort = int.tryParse(Platform.environment['ALCOVE_PORT'] ?? '') ?? 47680;
int get discoveryPort => syncPort + 1;
const discoveryAsk = 'ALCOVE-WHERE-ARE-YOU';
const syncVersion = 1;

/* ---- files, several in one go ---- */

/// name length (2), name, size (4), bytes – again and again.
Uint8List packFiles(Iterable<(String, List<int>)> files) {
  final b = BytesBuilder(copy: false);
  for (final (name, bytes) in files) {
    final n = utf8.encode(name);
    b
      ..add((ByteData(2)..setUint16(0, n.length)).buffer.asUint8List())
      ..add(n)
      ..add((ByteData(4)..setUint32(0, bytes.length)).buffer.asUint8List())
      ..add(bytes);
  }
  return b.takeBytes();
}

Iterable<(String, Uint8List)> unpackFiles(Uint8List b) sync* {
  final d = ByteData.sublistView(b);
  var o = 0;
  while (o + 6 <= b.length) {
    final n = d.getUint16(o);
    o += 2;
    final name = utf8.decode(Uint8List.sublistView(b, o, o + n));
    o += n;
    final len = d.getUint32(o);
    o += 4;
    yield (name, Uint8List.sublistView(b, o, o + len));
    o += len;
  }
}

/// Never outside the item's own folder, whatever the other side sends.
bool safeName(String n) => n.isNotEmpty && !n.contains('\\') && !n.contains(':') && !p.posix.isAbsolute(n) && !p.posix.split(n).contains('..');

/// The files of an item: name, size, and a fingerprint for those that can change.
/// Pictures are named after what's in them, so their name is enough. A thread's
/// page files aren't sent (they're made from posts.json).
List<List<Object>> manifest(ItemFiles f, {bool textOnly = false}) {
  final out = <List<Object>>[];
  final d = Directory(f.dir);
  if (!d.existsSync()) return out;
  for (final x in d.listSync(recursive: true).whereType<File>()) {
    final rel = p.split(p.relative(x.path, from: f.dir)).join('/');
    if (RegExp(r'^page-\d+\.html$').hasMatch(rel) || rel.endsWith('.tmp') || rel.endsWith('.part')) continue;
    if (textOnly && !ItemFiles.isText(rel)) continue;
    out.add([rel, x.lengthSync(), rel.startsWith('images/') ? '' : md5.convert(x.readAsBytesSync()).toString()]);
  }
  return out;
}

/// Which of [theirs] aren't here yet, or are different here.
List<String> missingFrom(ItemFiles f, List<dynamic> theirs) {
  final out = <String>[];
  for (final t in theirs.cast<List>()) {
    final rel = '${t[0]}';
    if (!safeName(rel)) continue;
    final x = f.file(rel);
    if (!x.existsSync() || x.lengthSync() != t[1] || ('${t[2]}'.isNotEmpty && md5.convert(x.readAsBytesSync()).toString() != t[2])) out.add(rel);
  }
  return out;
}

/// The files have arrived: the item's text, posts and search are brought up to date.
Future<void> takeIn(Item i, String dir, String content, {required String mode}) async {
  final f = ItemFiles(p.join(AppPaths.I.library, dir));
  ItemFiles.forget(f.dir);
  if (i.isThread) {
    Store.I.threads.importJson(i.uid, f.file('posts.json'), byNumber: i.meta['software'] == 'Discourse');
    if (!isPhone) await Store.I.threads.write(i, f);
  } else {
    Store.I.index(i.uid, i.title, '${textOf(f.readingBody())}\n${i.excerpt}');
  }
  Store.I.setLocal(i.uid, content: content, dir: dir, mode: mode, bytes: f.bytes());
}

String dirFor(Item i) => i.dir.isNotEmpty ? i.dir : ItemFiles.placeFor(i.site, i.heading, i.saved ?? DateTime.now());

/* ---- the PC ---- */

class PairedPhone {
  PairedPhone(this.name, this.token, this.added, this.lastSeen);
  String name;
  final String token;
  final int added;
  int lastSeen;
  Map<String, dynamic> toJson() => {'name': name, 'token': token, 'added': added, 'lastSeen': lastSeen};
  static PairedPhone of(Map m) => PairedPhone(m['name'] as String? ?? 'Phone', m['token'] as String, m['added'] as int? ?? 0, m['lastSeen'] as int? ?? 0);
}

/// The PC's side: a small server on the home network that only answers
/// phones paired with a code shown on this PC.
class SyncServer extends ChangeNotifier {
  SyncServer._();
  static final SyncServer I = SyncServer._();
  HttpServer? _http;
  RawDatagramSocket? _udp;
  bool enabled = true;
  String pcId = '', code = '';
  List<PairedPhone> phones = [];
  String? problem;
  int lastSyncAt = 0;
  String lastText = '';
  bool get running => _http != null;
  String get _file => p.join(AppPaths.I.data, 'sync.json');

  void ensureLoaded() {
    if (pcId.isNotEmpty) return;
    try {
      final m = jsonDecode(File(_file).readAsStringSync()) as Map;
      enabled = m['enabled'] as bool? ?? true;
      pcId = m['pcId'] as String? ?? '';
      code = m['code'] as String? ?? '';
      phones = ((m['phones'] as List?) ?? []).whereType<Map>().map(PairedPhone.of).toList();
    } catch (_) {}
    if (pcId.isEmpty) pcId = newUid();
    if (code.isEmpty) code = _newCode();
    code = Platform.environment['ALCOVE_PAIR_CODE'] ?? code;
    _save();
  }

  void _save() {
    try {
      writeStringSafelySync(_file, jsonEncode({'enabled': enabled, 'pcId': pcId, 'code': code, 'phones': [for (final x in phones) x.toJson()]}));
    } catch (_) {}
  }

  static String _newCode() => Platform.environment['ALCOVE_PAIR_CODE'] ?? List.generate(6, (_) => Random.secure().nextInt(10)).join();
  void newCode() {
    code = _newCode();
    _save();
    notifyListeners();
  }

  void removePhone(PairedPhone ph) {
    phones.remove(ph);
    _save();
    notifyListeners();
  }

  Future<void> setEnabled(bool on) async {
    enabled = on;
    _save();
    on ? await start() : await stop();
    notifyListeners();
  }

  Future<List<String>> addresses() async {
    try {
      return [
        for (final ni in await NetworkInterface.list(type: InternetAddressType.IPv4))
          for (final a in ni.addresses)
            if (!a.isLoopback && !a.address.startsWith('169.254.')) a.address,
      ];
    } catch (_) {
      return [];
    }
  }

  Future<void> start() async {
    ensureLoaded();
    if (!enabled || _http != null) return;
    try {
      _http = await HttpServer.bind(InternetAddress.anyIPv4, syncPort);
      _http!.listen(_handle, onError: (e) => AppLog.I.warn('Phone sync: $e'));
      problem = null;
      AppLog.I.info('Ready for the phone on port $syncPort');
    } catch (e) {
      problem = 'Port $syncPort is in use by another program, so the phone can\'t connect.';
      AppLog.I.warn('$problem ($e)');
    }
    try {
      _udp = await RawDatagramSocket.bind(InternetAddress.anyIPv4, discoveryPort);
      _udp!.listen((ev) {
        if (ev != RawSocketEvent.read) return;
        final dg = _udp?.receive();
        if (dg == null || utf8.decode(dg.data, allowMalformed: true).trim() != discoveryAsk) return;
        _udp?.send(utf8.encode(jsonEncode({'alcove': true, 'name': Platform.localHostname, 'port': syncPort, 'id': pcId})), dg.address, dg.port);
      });
    } catch (e) {
      AppLog.I.warn('The phone can\'t find this PC by itself (port $discoveryPort is busy). It can still connect by typing the address.');
    }
    notifyListeners();
  }

  Future<void> stop() async {
    await _http?.close(force: true);
    _http = null;
    _udp?.close();
    _udp = null;
  }

  static Future<Map<String, dynamic>> _json(HttpRequest r) async {
    final s = await utf8.decoder.bind(r).join();
    return s.isEmpty ? {} : (jsonDecode(s) as Map).cast<String, dynamic>();
  }

  static void _send(HttpResponse res, Object body) {
    res.headers.contentType = ContentType.json;
    res.write(jsonEncode(body));
  }

  int _wrong = 0;
  DateTime _locked = DateTime(0);
  final Map<String, (String dir, String content)> _incoming = {};

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    try {
      final path = req.uri.path;
      if (path == '/pair' && req.method == 'POST') {
        await _pair(req, res);
      } else {
        final t = req.headers.value('x-alcove-token');
        final ph = t == null ? null : phones.where((x) => x.token == t).firstOrNull;
        if (ph == null) {
          res.statusCode = 401;
          _send(res, {'error': 'This phone isn\'t paired with this PC any more. Pair it again.'});
        } else {
          ph.lastSeen = nowMs();
          await _answer(req, res, path, ph);
        }
      }
    } catch (e, st) {
      AppLog.I.error('Phone sync, ${req.uri.path}', e, st);
      try {
        res.statusCode = 500;
        _send(res, {'error': '$e'});
      } catch (_) {}
    }
    try {
      await res.close();
    } catch (_) {}
  }

  Future<void> _pair(HttpRequest req, HttpResponse res) async {
    if (DateTime.now().isBefore(_locked)) {
      res.statusCode = 429;
      return _send(res, {'error': 'Too many wrong codes. Wait a minute and try again.'});
    }
    final m = await _json(req);
    if ('${m['code']}'.trim() != code) {
      if (++_wrong >= 5) {
        _wrong = 0;
        _locked = DateTime.now().add(const Duration(minutes: 1));
      }
      res.statusCode = 403;
      return _send(res, {'error': 'That code isn\'t right. It\'s shown in Alcove on the PC, in Settings → Phone.'});
    }
    _wrong = 0;
    final token = List.generate(32, (_) => Random.secure().nextInt(16).toRadixString(16)).join();
    final name = '${m['device'] ?? ''}'.trim();
    phones.add(PairedPhone(name.isEmpty ? 'Phone' : name, token, nowMs(), nowMs()));
    code = _newCode();
    _save();
    notifyListeners();
    AppLog.I.info('Paired with ${phones.last.name}');
    _send(res, {'token': token, 'pc': Platform.localHostname, 'pcId': pcId, 'version': syncVersion});
  }

  Future<void> _answer(HttpRequest req, HttpResponse res, String path, PairedPhone ph) async {
    final db = Store.I.db;
    switch (path) {
      case '/api/hello':
        _send(res, {'pc': Platform.localHostname, 'pcId': pcId, 'version': syncVersion, 'seq': db.seq});
      case '/api/changes':
        // The phone's changes in, then this PC's changes since last time out.
        final m = await _json(req);
        final rows = m['rows'] as List? ?? const [];
        if (rows.isNotEmpty) {
          final t = db.applyChanges(rows);
          await _touched(t);
        }
        final out = db.changesSince((m['since'] as num?)?.toInt() ?? 0);
        lastSyncAt = nowMs();
        if (rows.isNotEmpty) lastText = '${ph.name} sent ${plural(rows.length, 'change')}';
        _save();
        notifyListeners();
        res.headers.contentType = ContentType.binary;
        res.add(gzip.encode(utf8.encode(jsonEncode({'rows': out.rows, 'upTo': out.upTo, 'more': out.more}))));
      case '/api/wants':
        // Which of the phone's copies this PC doesn't have.
        final m = await _json(req);
        _send(res, {
          'want': [
            for (final x in (m['have'] as List).cast<List>())
              if (Store.I.item('${x[0]}') case final Item i when i.here != x[1] && i.content == x[1]) i.uid,
          ],
        });
      case '/api/manifest':
        final m = await _json(req);
        final i = Store.I.item('${m['uid']}');
        if (i == null || !i.onThisDevice || !Directory(Store.I.folderOf(i)).existsSync()) {
          res.statusCode = 404;
          return _send(res, {'error': 'The PC doesn\'t have a copy. Is its drive connected?'});
        }
        _send(res, {'content': i.here, 'files': manifest(Store.I.files(i), textOnly: m['text'] == true)});
      case '/api/files':
        final m = await _json(req);
        final i = Store.I.item('${m['uid']}')!;
        final f = Store.I.files(i);
        res.headers.contentType = ContentType.binary;
        for (final n in (m['names'] as List).cast<String>()) {
          if (!safeName(n) || !f.has(n)) continue;
          res.add(packFiles([(n, f.file(n).readAsBytesSync())]));
          await res.flush();
        }
      case '/api/offer':
        // The phone has something for this PC: which files are needed?
        final m = await _json(req);
        final i = Store.I.item('${m['uid']}');
        if (i == null || !AppPaths.I.ensureLibrary()) {
          res.statusCode = 409;
          return _send(res, {'error': i == null ? 'Not in the library' : 'The PC\'s drive for saved pages isn\'t connected.'});
        }
        final dir = dirFor(i);
        _incoming[i.uid] = (dir, '${m['content']}');
        _send(res, {'need': missingFrom(ItemFiles(p.join(AppPaths.I.library, dir)), m['files'] as List)});
      case '/api/put':
        final uid = req.uri.queryParameters['uid'] ?? '';
        final to = _incoming[uid];
        if (to == null) {
          res.statusCode = 409;
          return;
        }
        final b = await req.fold(BytesBuilder(copy: false), (b, x) => b..add(x));
        final f = ItemFiles(p.join(AppPaths.I.library, to.$1));
        for (final (n, bytes) in unpackFiles(b.takeBytes())) {
          if (safeName(n)) await writeFileSafely(f.file(n).path, bytes);
        }
        _send(res, {'ok': true});
      case '/api/done':
        final m = await _json(req);
        final to = _incoming.remove('${m['uid']}'), i = Store.I.item('${m['uid']}');
        if (to != null && i != null) {
          await takeIn(i, to.$1, to.$2, mode: '${m['mode'] ?? 'full'}');
          Store.I.changed();
          AppLog.I.info('From ${ph.name}: ${i.heading}');
        }
        _send(res, {'ok': true});
      default:
        res.statusCode = 404;
    }
  }
}

/// After changes arrive: screens refresh, and what was removed elsewhere goes here too.
Future<void> _touched(Map<String, Set<String>> t) async {
  if (t['items'] != null) await Store.I.afterRemoteRemovals(t['items']!);
  if (!isPhone && t['items'] != null) {
    // Long threads the phone left for the PC.
    for (final u in t['items']!) {
      final i = Store.I.item(u);
      if (i == null || i.meta['forPc'] != true) continue;
      Store.I.setMeta(u, {'forPc': null}, quiet: true);
      if (!i.isSaved) Saver.I.add(i, opts: {'ok': true});
    }
  }
  if (t['items'] != null || t['inbox'] != null) Store.I.changed();
  if (t['feeds'] != null || t['marks'] != null || t['prefs'] != null) Feeds.I.changed();
}

/* ---- the phone ---- */

class FoundPc {
  FoundPc(this.name, this.host, this.port, this.id);
  final String name, host, id;
  final int port;
}

class SyncError implements Exception {
  SyncError(this.message, {this.unpaired = false});
  final String message;
  final bool unpaired;
  @override
  String toString() => message;
}

class SyncClient extends ChangeNotifier {
  SyncClient._();
  static final SyncClient I = SyncClient._();
  String host = '', pcName = '', pcId = '', token = '', deviceName = 'Phone', lastResult = '';
  int port = syncPort, lastSyncAt = 0, _since = 0, _sent = 0;
  bool lastFailed = false, online = false, syncing = false;
  Timer? _timer;
  bool get paired => token.isNotEmpty && host.isNotEmpty;
  String get _file => p.join(AppPaths.I.data, 'sync.json');
  static const name = 'Syncing with the PC', copyName = 'Copying saved pages';

  void load() {
    try {
      final m = jsonDecode(File(_file).readAsStringSync()) as Map;
      host = m['host'] as String? ?? '';
      port = m['port'] as int? ?? syncPort;
      pcName = m['pcName'] as String? ?? '';
      pcId = m['pcId'] as String? ?? '';
      token = m['token'] as String? ?? '';
      deviceName = m['deviceName'] as String? ?? deviceName;
      lastSyncAt = m['lastSyncAt'] as int? ?? 0;
      lastResult = m['lastResult'] as String? ?? '';
      _since = m['since'] as int? ?? 0;
      _sent = m['sent'] as int? ?? 0;
    } catch (_) {}
  }

  void _save() {
    try {
      writeStringSafelySync(_file, jsonEncode({'host': host, 'port': port, 'pcName': pcName, 'pcId': pcId, 'token': token, 'deviceName': deviceName, 'lastSyncAt': lastSyncAt, 'lastResult': lastResult, 'since': _since, 'sent': _sent}));
    } catch (_) {}
    notifyListeners();
  }

  void startAuto() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(minutes: 3), (_) => sync(quiet: true));
  }

  Future<(int, Uint8List)> _req(String method, String path, {Object? body, List<int>? raw, Duration timeout = const Duration(seconds: 6), Duration idle = const Duration(seconds: 45), String? toHost, int? toPort, void Function(int)? onBytes}) async {
    final c = HttpClient()..connectionTimeout = timeout;
    try {
      final req = await c.openUrl(method, Uri.parse('http://${toHost ?? host}:${toPort ?? port}$path'));
      req.headers.set('x-alcove-token', token);
      if (raw != null) {
        req.headers.contentType = ContentType.binary;
        req.contentLength = raw.length;
        for (var i = 0; i < raw.length; i += 1 << 18) {
          final part = raw.sublist(i, (i + (1 << 18)).clamp(0, raw.length));
          req.add(part);
          await req.flush();
          onBytes?.call(part.length);
        }
      } else if (body != null) {
        req.headers.contentType = ContentType.json;
        req.add(utf8.encode(jsonEncode(body)));
      }
      final res = await req.close().timeout(idle);
      final b = BytesBuilder(copy: false);
      await for (final x in res.timeout(idle)) {
        b.add(x);
        if (raw == null) onBytes?.call(x.length);
      }
      return (res.statusCode, b.takeBytes());
    } finally {
      c.close(force: true);
    }
  }

  Map<String, dynamic> _dec(List<int> b) => (jsonDecode(utf8.decode(b)) as Map).cast<String, dynamic>();
  Never _fail(int st, List<int> b) {
    String? m;
    try {
      m = _dec(b)['error'] as String?;
    } catch (_) {}
    throw SyncError(m ?? 'The PC answered $st', unpaired: st == 401);
  }

  Future<List<FoundPc>> discover({Duration wait = const Duration(seconds: 2)}) async {
    final found = <String, FoundPc>{};
    RawDatagramSocket? s;
    try {
      s = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      s.broadcastEnabled = true;
      s.listen((ev) {
        final dg = ev == RawSocketEvent.read ? s?.receive() : null;
        if (dg == null) return;
        try {
          final m = jsonDecode(utf8.decode(dg.data)) as Map;
          if (m['alcove'] == true) found['${m['id']}'] = FoundPc('${m['name']}', dg.address.address, m['port'] as int, '${m['id']}');
        } catch (_) {}
      });
      final ask = utf8.encode(discoveryAsk);
      for (var i = 0; i < 3; i++) {
        try {
          s.send(ask, InternetAddress('255.255.255.255'), discoveryPort);
        } catch (_) {}
        s.send(ask, InternetAddress.loopbackIPv4, discoveryPort);
        await Future<void>.delayed(wait ~/ 3);
      }
    } catch (e) {
      AppLog.I.warn('Looking for the PC: $e');
    } finally {
      s?.close();
    }
    return found.values.toList();
  }

  Future<void> pair(String h, int pt, String code, {String? device}) async {
    final (st, b) = await _req('POST', '/pair', body: {'code': code.trim(), 'device': device ?? deviceName}, toHost: h.trim(), toPort: pt);
    if (st != 200) _fail(st, b);
    final m = _dec(b);
    host = h.trim();
    port = pt;
    token = m['token'] as String;
    if (pcId != m['pcId']) _since = _sent = 0; // a different PC: everything is swapped again
    pcId = m['pcId'] as String? ?? '';
    pcName = m['pc'] as String? ?? 'PC';
    if (device != null) deviceName = device;
    lastResult = 'Paired with $pcName';
    lastFailed = false;
    _save();
    AppLog.I.info(lastResult);
  }

  void unpair() {
    token = '';
    online = false;
    lastResult = 'Not paired';
    _save();
  }

  Future<bool> _hello() async {
    try {
      final (st, b) = await _req('GET', '/api/hello', timeout: const Duration(seconds: 4), idle: const Duration(seconds: 6));
      if (st == 401) _fail(st, b);
      if (st == 200) {
        // The PC's library was made anew (or put back from a backup): swap everything again.
        final seq = _dec(b)['seq'] as int? ?? 0;
        if (seq < _since) _since = _sent = 0;
      }
      return st == 200;
    } on SyncError {
      rethrow;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _relocate() async {
    if (pcId.isEmpty) return false;
    for (final pc in await discover()) {
      if (pc.id == pcId) {
        host = pc.host;
        port = pc.port;
        _save();
        return true;
      }
    }
    return false;
  }

  Future<void> sync({bool quiet = false}) async {
    if (!paired || syncing || Jobs.I.isQueued(name)) return;
    // Away from home that's nothing to report, so it doesn't show as work.
    if (quiet) {
      try {
        online = await _hello() || (await _relocate() && await _hello());
      } on SyncError catch (e) {
        lastFailed = true;
        lastResult = e.message;
        if (e.unpaired) unpair();
        _save();
        return;
      }
      notifyListeners();
      if (!online) return;
    }
    final c = Completer<void>();
    Jobs.I.add(
      Job(name, (job) async {
        try {
          return await _sync(job);
        } finally {
          c.complete();
        }
      }),
    );
    await c.future;
  }

  Future<String?> _sync(Job job) async {
    syncing = true;
    notifyListeners();
    try {
      job.progress(0, total: 3, detail: 'finding $pcName');
      online = await _hello() || (await _relocate() && await _hello());
      if (!online) throw SyncError('$pcName can\'t be reached. Is it on, with Alcove open, on the same Wi-Fi?');
      job.progress(1, detail: 'swapping changes');
      final db = Store.I.db;
      var sent = 0, got = 0;
      final touched = <String, Set<String>>{};
      while (true) {
        final mine = db.changesSince(_sent, limit: 8000);
        final (st, b) = await _req('POST', '/api/changes', body: {'since': _since, 'rows': mine.rows}, idle: const Duration(seconds: 90));
        if (st != 200) _fail(st, b);
        final m = _dec(gzip.decode(b));
        final rows = m['rows'] as List;
        final quiet = db.seq == mine.upTo || mine.rows.isEmpty && db.seq == _sent;
        db.applyChanges(rows).forEach((k, v) => (touched[k] ??= {}).addAll(v));
        sent += mine.rows.length;
        got += rows.length;
        _since = m['upTo'] as int;
        // What just came from the PC needn't go back to it (unless something changed here meanwhile).
        _sent = quiet ? db.seq : mine.upTo;
        _save();
        job.setDetail('swapping changes: $sent sent, $got received');
        if (!mine.more && m['more'] != true) break;
      }
      await _touched(touched);
      job.progress(2, detail: 'looking at saved pages');
      lastSyncAt = nowMs();
      lastFailed = false;
      lastResult = 'Synced with $pcName';
      _save();
      copy();
      return lastResult;
    } catch (e) {
      lastFailed = true;
      online = e is SyncError && !e.unpaired ? online : false;
      lastResult = e is SyncError ? e.message : 'Sync stopped part way. It carries on next time. ($e)';
      if (e is SyncError && e.unpaired) unpair();
      _save();
      rethrow;
    } finally {
      syncing = false;
      notifyListeners();
    }
  }

  /* ---- saved pages, both ways ---- */

  /// What isn't on the phone yet: newest first. Anything over the size limit waits to be asked for.
  List<Item> get missing => [
    for (final r in Store.I.db.raw.select("SELECT items.uid FROM items LEFT JOIN local ON local.uid=items.uid WHERE deleted=0 AND items.content<>'' AND COALESCE(local.content,'')<>items.content ORDER BY saved DESC")) ?Store.I.item(r['uid'] as String),
  ];

  static bool isBig(Item i) => i.size > Settings.I.bigMb << 20;
  static bool wanted(Item i) {
    // want: '' = by the settings, 'full', 'text' or 'none' = asked for.
    if (i.want == 'none') return false;
    if (i.want.isNotEmpty || i.onThisDevice) return true;
    return Settings.I.autoDownload && (!isBig(i) || Settings.I.bigHow != 'ask');
  }

  /// Only its text, because that was asked for or because it's big.
  static bool textOnly(Item i) => i.want == 'text' || (i.want.isEmpty && (i.onThisDevice ? i.mode == 'text' : isBig(i) && Settings.I.bigHow == 'text'));

  void want(Item i, String how) {
    Store.I.db.raw.execute('INSERT INTO local(uid,want) VALUES(?,?) ON CONFLICT(uid) DO UPDATE SET want=excluded.want', [i.uid, how]);
    Store.I.changed();
    copy();
  }

  void copy() {
    if (!online || Jobs.I.isQueued(copyName)) return;
    final down = missing.where(wanted).toList();
    final up = [
      for (final r in Store.I.db.raw.select("SELECT items.uid, local.content c FROM items JOIN local ON local.uid=items.uid WHERE deleted=0 AND local.content<>'' AND local.content=items.content AND local.mode='full' AND local.content NOT IN (SELECT v FROM kv WHERE k='sent:'||items.uid)"))
        [r['uid'], r['c']],
    ];
    if (down.isEmpty && up.isEmpty) return;
    Jobs.I.add(Job(copyName, (job) => _copy(job, down, up), canPause: true));
  }

  Future<String?> _copy(Job job, List<Item> down, List<List<Object?>> up) async {
    final db = Store.I.db;
    var send = <Item>[];
    if (up.isNotEmpty) {
      final (st, b) = await _req('POST', '/api/wants', body: {'have': up});
      if (st != 200) _fail(st, b);
      final w = (_dec(b)['want'] as List).cast<String>().toSet();
      for (final x in up) {
        if (!w.contains(x[0])) db.setKv('sent:${x[0]}', '${x[1]}');
      }
      send = [for (final u in w) ?Store.I.item(u)];
    }
    int cost(Item i, bool d) => d && textOnly(i) ? max(i.textSize, 1) : max(d ? i.size : i.bytesHere, 1);
    final total = down.fold<int>(0, (a, i) => a + cost(i, true)) + send.fold<int>(0, (a, i) => a + cost(i, false));
    var before = 0, now = 0, ok = 0, bad = 0;
    final n = down.length + send.length;
    String text(String t) {
      final s = job.elapsed.inMilliseconds < 800 ? 0 : (before + now) / job.elapsed.inMilliseconds * 1000;
      return '$t · ${ok + bad + 1} of $n · ${humanSize(before + now)} of ${humanSize(total)}${s > 0 ? ' · ${humanSize(s)}/s' : ''}';
    }

    job.progress(0, total: total, detail: plural(n, 'saved page'));
    for (final (i, isDown) in [for (final i in send) (i, false), for (final i in down) (i, true)]) {
      if (!await job.checkpoint()) break;
      now = 0;
      void tell(int k) {
        now += k;
        job.progress(min(before + now, total), detail: text(i.heading));
      }

      job.setDetail(text(i.heading));
      try {
        isDown ? await _down(i, tell) : await _up(i, tell);
        ok++;
      } on SocketException {
        online = false;
        notifyListeners();
        throw SyncError('The PC went out of reach. ${plural(n - ok - bad, 'page')} left; copying carries on when it\'s back.');
      } catch (e) {
        bad++;
        AppLog.I.warn('${i.heading} couldn\'t be copied ${isDown ? 'from' : 'to'} the PC: $e');
      }
      before += cost(i, isDown);
      job.progress(before, detail: text(i.heading));
      Store.I.changed();
    }
    return '${plural(ok, 'saved page')} copied${bad > 0 ? ', $bad not' : ''}';
  }

  Future<void> _down(Item i, void Function(int) tell) async {
    final text = textOnly(i);
    final (st, b) = await _req('POST', '/api/manifest', body: {'uid': i.uid, 'text': text});
    if (st != 200) _fail(st, b);
    final m = _dec(b), files = (m['files'] as List).cast<List>();
    final dir = dirFor(i), f = ItemFiles(p.join(AppPaths.I.library, dir));
    Directory(f.dir).createSync(recursive: true);
    final size = {for (final x in files) '${x[0]}': (x[1] as num).toInt()};
    final need = missingFrom(f, files);
    tell(files.fold<int>(0, (a, x) => a + (x[1] as num).toInt()) - need.fold<int>(0, (a, x) => a + (size[x] ?? 0)));
    var k = 0;
    while (k < need.length) {
      final batch = <String>[];
      var n = 0;
      while (k < need.length && batch.length < 60 && (batch.isEmpty || n + size[need[k]]! < 6 << 20)) {
        n += size[need[k]]!;
        batch.add(need[k++]);
      }
      final (st, b) = await _req('POST', '/api/files', body: {'uid': i.uid, 'names': batch}, onBytes: tell);
      if (st != 200) _fail(st, b);
      for (final (name, bytes) in unpackFiles(b)) {
        if (safeName(name)) await writeFileSafely(f.file(name).path, bytes);
      }
    }
    if (missingFrom(f, files).isNotEmpty) throw SyncError('Some of its files didn\'t arrive');
    // What the new version no longer has.
    if (!text) {
      for (final x in Directory(f.dir).listSync(recursive: true).whereType<File>()) {
        final rel = p.split(p.relative(x.path, from: f.dir)).join('/');
        if (!size.containsKey(rel) && !rel.startsWith('page-')) await toRecycleBin(x.path);
      }
    }
    await takeIn(i, dir, '${m['content']}', mode: text ? 'text' : 'full');
    Store.I.db.setKv('sent:${i.uid}', '${m['content']}');
  }

  Future<void> _up(Item i, void Function(int) tell) async {
    final f = Store.I.files(i), files = manifest(f);
    final (st, b) = await _req('POST', '/api/offer', body: {'uid': i.uid, 'content': i.here, 'files': files});
    if (st != 200) _fail(st, b);
    final need = (_dec(b)['need'] as List).cast<String>();
    var k = 0;
    while (k < need.length) {
      final batch = <(String, List<int>)>[];
      var n = 0;
      while (k < need.length && batch.length < 60 && (batch.isEmpty || n + f.file(need[k]).lengthSync() < 6 << 20)) {
        final bytes = f.file(need[k]).readAsBytesSync();
        n += bytes.length;
        batch.add((need[k++], bytes));
      }
      final (st, r) = await _req('POST', '/api/put?uid=${i.uid}', raw: packFiles(batch), onBytes: tell);
      if (st != 200) _fail(st, r);
    }
    final (s2, b2) = await _req('POST', '/api/done', body: {'uid': i.uid, 'mode': i.mode});
    if (s2 != 200) _fail(s2, b2);
    Store.I.db.setKv('sent:${i.uid}', i.here);
  }

  /// Takes this phone's copy away. The PC's stays, and it can come back with one press.
  Future<void> removeCopy(Item i) async {
    if (i.behind || Store.I.db.kv('sent:${i.uid}') != i.here) throw SyncError('The PC doesn\'t have this yet, so the only copy is here. Sync first.');
    await toRecycleBin(Store.I.folderOf(i));
    Store.I.db.raw.execute("UPDATE local SET content='', dir='', bytes=0, mode='full', want='none' WHERE uid=?", [i.uid]);
    Store.I.changed();
  }
}
