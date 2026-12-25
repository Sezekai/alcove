import 'dart:io';

import 'jobs.dart';
import 'log.dart';
import 'model.dart';
import 'settings.dart';
import 'store.dart';
import 'urls.dart';

/// Asks each saved page's site, slowly, whether the page is still there.
class DeadLinks {
  static const name = 'Looking for dead links';
  static String get lastText {
    final t = DateTime.tryParse(Settings.I.s('deadChecked'));
    final n = Store.I.db.raw.select('SELECT COUNT(*) c FROM items WHERE deleted=0 AND dead=1').first['c'] as int;
    return '${t == null ? 'Not checked yet' : 'Last checked ${ago(t)}'}${n > 0 ? ' · ${plural(n, 'page')} gone' : ''}. It goes slowly, one page every few seconds.';
  }

  static void check() {
    if (Jobs.I.isQueued(name)) return;
    Jobs.I.add(Job(name, _run, canPause: true));
  }

  static Future<String?> _run(Job job) async {
    final l = [for (final r in Store.I.db.raw.select('SELECT uid, url, title FROM items WHERE deleted=0 AND dead=0')) (r['uid'] as String, r['url'] as String, r['title'] as String? ?? '')];
    final seen = <String, DateTime>{};
    var gone = 0;
    job.progress(0, total: l.length);
    for (var k = 0; k < l.length; k++) {
      if (!await job.checkpoint()) break;
      final (uid, url, title) = l[k];
      final h = hostOf(url);
      job.progress(k, detail: '${title.isEmpty ? url : title} · $gone gone');
      final last = seen[h];
      if (last != null) {
        final w = last.add(const Duration(seconds: 4)).difference(DateTime.now());
        if (!w.isNegative) await Future<void>.delayed(w);
      }
      seen[h] = DateTime.now();
      final c = HttpClient()
        ..connectionTimeout = const Duration(seconds: 12)
        ..userAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36';
      try {
        final r = await (await c.getUrl(Uri.parse(url))).close().timeout(const Duration(seconds: 20));
        // Only a clear "gone" counts: a refusal or an error may just be this visit.
        if (r.statusCode == 404 || r.statusCode == 410) {
          gone++;
          Store.I.set(uid, {'dead': 1}, quiet: true);
          AppLog.I.info('Gone from the web: ${title.isEmpty ? url : title}');
        }
      } catch (_) {
      } finally {
        c.close(force: true);
      }
    }
    if (!job.cancelled) Settings.I.set('deadChecked', DateTime.now().toIso8601String());
    Store.I.changed();
    return gone == 0 ? 'No dead links found' : '${plural(gone, 'page')} gone from the web';
  }
}
