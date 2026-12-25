import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'db.dart';
import 'jobs.dart';
import 'log.dart';
import 'settings.dart';
import 'store.dart';

/// Raindrop.io, read only: every request here is a GET, so nothing in the
/// account can be changed or deleted.
class Raindrop {
  Raindrop._();
  static final Raindrop I = Raindrop._();

  static const name = 'Checking Raindrop';
  static const settingsPage = 'https://app.raindrop.io/settings/integrations';
  String api = 'https://api.raindrop.io/rest/v1';

  bool get connected => Settings.I.raindropToken.isNotEmpty;
  DateTime? get lastCheck => DateTime.tryParse(Settings.I.s('raindropChecked'));
  String get lastResult => Settings.I.s('raindropResult');

  Future<Map<String, dynamic>> _get(String path, {String? token}) async {
    for (var tries = 0; ; tries++) {
      final c = HttpClient()..connectionTimeout = const Duration(seconds: 15);
      try {
        final req = await c.getUrl(Uri.parse('$api$path'));
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${token ?? Settings.I.raindropToken}');
        final res = await req.close().timeout(const Duration(seconds: 40));
        final body = await utf8.decoder.bind(res).join();
        if (res.statusCode == 401) throw const RaindropError('Raindrop didn\'t accept the token. Copy the test token again and paste it in Settings.');
        if ((res.statusCode == 429 || res.statusCode >= 500) && tries < 4) {
          final s = int.tryParse(res.headers.value('retry-after') ?? '') ?? 20;
          await Future<void>.delayed(Duration(seconds: s.clamp(5, 90)));
          continue;
        }
        if (res.statusCode != 200) throw RaindropError('Raindrop answered ${res.statusCode}. Try again in a while.');
        return (jsonDecode(body) as Map).cast<String, dynamic>();
      } on SocketException {
        throw const RaindropError('Raindrop couldn\'t be reached. Check the connection.');
      } finally {
        c.close(force: true);
      }
    }
  }

  /// Tries a token before it's kept. Returns the account's name.
  Future<String> connect(String token) async {
    final t = token.trim();
    final u = await _get('/user', token: t);
    Settings.I.raindropToken = t;
    return '${(u['user'] as Map?)?['fullName'] ?? 'your account'}';
  }

  void disconnect() => Settings.I.raindropToken = '';

  /// Looks for bookmarks not seen before. The first time that's all of them.
  void check({bool all = false}) {
    if (!connected || Jobs.I.isQueued(name)) return;
    Jobs.I.add(Job(name, (job) => _check(job, all), canPause: true));
  }

  bool get _firstDone => Store.I.db.raw.select("SELECT 1 FROM inbox WHERE source='raindrop' LIMIT 1").isNotEmpty && Store.I.db.kv('raindropAt') == null;

  Future<String?> _check(Job job, bool all) async {
    final first = !_firstDone;
    // A full look once a week catches bookmarks added with an old date.
    final lastFull = int.tryParse(Store.I.db.kv('raindropFull') ?? '') ?? 0;
    final full = all || first || nowMs() - lastFull > 7 * 86400000;
    job.progress(0, detail: 'folders');
    final names = <int, String>{-1: 'Unsorted'}, parent = <int, int>{};
    for (final path in ['/collections', '/collections/childrens']) {
      final r = await _get(path);
      for (final c in (r['items'] as List).cast<Map>()) {
        final id = c['_id'] as int;
        names[id] = '${c['title']}';
        final p = (c['parent'] as Map?)?[r'$id'];
        if (p is int) parent[id] = p;
      }
    }
    String folder(int? id) {
      final out = <String>[];
      var c = id;
      while (c != null && names[c] != null && out.length < 12) {
        out.insert(0, names[c]!);
        c = parent[c];
      }
      return out.join(' / ');
    }

    // A first look that was stopped carries on from the page it had reached.
    var page = first ? int.tryParse(Store.I.db.kv('raindropAt') ?? '') ?? 0 : 0, found = 0, seen = page * 50;
    final has = Store.I.db.raw.prepare("SELECT 1 FROM inbox WHERE source='raindrop' AND ext=?");
    try {
      while (await job.checkpoint()) {
        // Oldest first on the first look, so new ones arriving meanwhile don't shift the pages.
        final r = await _get('/raindrops/0?perpage=50&page=$page&sort=${first ? '' : '-'}created');
        final items = (r['items'] as List).cast<Map>(), total = (r['count'] as num?)?.toInt() ?? 0;
        if (items.isEmpty) break;
        final known = items.every((x) => has.select(['${x['_id']}']).isNotEmpty);
        found += Store.I.offer([
          for (final x in items)
            if ('${x['link'] ?? ''}'.startsWith('http'))
              {
                'source': 'raindrop', 'ext': x['_id'], 'url': '${x['link']}', 'title': '${x['title'] ?? ''}', 'cover': '${x['cover'] ?? ''}', 'folder': folder((x['collection'] as Map?)?[r'$id'] as int? ?? x['collectionId'] as int?),
                'tags': (x['tags'] as List? ?? const []).map((t) => '$t').toList(),
                'note': [
                  if ('${x['note'] ?? ''}'.isNotEmpty) '${x['note']}',
                  for (final h in (x['highlights'] as List? ?? const []).cast<Map>()) '“${h['text']}”${'${h['note'] ?? ''}'.isEmpty ? '' : ' – ${h['note']}'}',
                ].join('\n'),
                'created': DateTime.tryParse('${x['created']}')?.millisecondsSinceEpoch,
              },
        ], fresh: !first);
        seen += items.length;
        page++;
        if (first) Store.I.db.setKv('raindropAt', '$page');
        job.progress(seen, total: total > 0 ? total : null, detail: '$seen of $total bookmarks looked at · $found new');
        if (known && !full) break;
        if (items.length < 50) break;
        await Future<void>.delayed(const Duration(milliseconds: 600));
      }
    } finally {
      has.close();
    }
    if (job.cancelled) return null;
    if (first) Store.I.db.setKv('raindropAt', null);
    if (full) Store.I.db.setKv('raindropFull', '${nowMs()}');
    Settings.I.set('raindropChecked', DateTime.now().toIso8601String());
    final said = found == 0 ? 'No new bookmarks' : '$found new bookmark${found == 1 ? '' : 's'}';
    Settings.I.set('raindropResult', said);
    AppLog.I.info('Raindrop: $said');
    return 'Raindrop: $said';
  }
}

class RaindropError implements Exception {
  const RaindropError(this.message);
  final String message;
  @override
  String toString() => message;
}
