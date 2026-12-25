import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'log.dart';
import 'paths.dart';

/// Blocks ads and trackers while a page loads, using the public filter lists
/// ad blockers use. Only the two parts that matter for saving are read from
/// them: whole addresses to block, and page parts to hide.
///
/// The lists aren't part of Alcove (they have their own licences); they're
/// fetched into `Models\lists` and refreshed weekly.
class AdBlock {
  AdBlock._();
  static final AdBlock I = AdBlock._();

  static const sources = {
    'easylist.txt': 'https://easylist.to/easylist/easylist.txt',
    'easyprivacy.txt': 'https://easylist.to/easylist/easyprivacy.txt',
    'cookies.txt': 'https://secure.fanboy.co.nz/fanboy-cookiemonster.txt',
    'annoyances.txt': 'https://secure.fanboy.co.nz/fanboy-annoyance.txt',
  };

  final Set<String> _hosts = {};
  final List<_Part> _parts = [];
  final List<String> _hide = [];
  final Map<String, List<String>> _hideOn = {};
  final Map<String, Set<String>> _showOn = {};
  bool loaded = false;

  String get dir => p.join(AppPaths.I.models, 'lists');
  int get rules => _hosts.length + _parts.length;
  bool get present => sources.keys.any((n) => File(p.join(dir, n)).existsSync());

  DateTime? get updated {
    final f = File(p.join(dir, sources.keys.first));
    return f.existsSync() ? f.lastModifiedSync() : null;
  }

  /// Fetches the lists when they're missing or a week old. Never fails a save:
  /// without lists, a page is saved with only the built-in clean-up.
  Future<void> refresh({bool force = false, void Function(int done, int total)? onStep}) async {
    var i = 0;
    for (final e in sources.entries) {
      onStep?.call(i++, sources.length);
      final f = File(p.join(dir, e.key));
      if (!force && f.existsSync() && DateTime.now().difference(f.lastModifiedSync()).inDays < 7) continue;
      final c = HttpClient()..connectionTimeout = const Duration(seconds: 12);
      try {
        final res = await (await c.getUrl(Uri.parse(e.value))).close().timeout(const Duration(seconds: 40));
        if (res.statusCode != 200) throw HttpException('answered ${res.statusCode}');
        final bytes = await res.fold<List<int>>([], (a, b) => a..addAll(b)).timeout(const Duration(minutes: 2));
        if (bytes.length < 5000) throw const HttpException('was empty');
        await writeFileSafely(f.path, bytes);
      } catch (err) {
        AppLog.I.warn('The ad-blocking list ${e.key} couldn\'t be fetched ($err).${f.existsSync() ? ' The older copy is used.' : ''}');
      } finally {
        c.close(force: true);
      }
    }
    loaded = false;
    load();
  }

  void load() {
    if (loaded) return;
    _byHost = null;
    _hosts.clear();
    _parts.clear();
    _hide.clear();
    _hideOn.clear();
    _showOn.clear();
    for (final n in sources.keys) {
      final f = File(p.join(dir, n));
      if (!f.existsSync()) continue;
      try {
        for (final l in const LineSplitter().convert(utf8.decode(f.readAsBytesSync(), allowMalformed: true))) {
          addRule(l);
        }
      } catch (e) {
        AppLog.I.warn('The ad-blocking list $n couldn\'t be read: $e');
      }
    }
    loaded = true;
  }

  static final _hostRule = RegExp(r'^\|\|([a-z0-9.-]+\.[a-z]{2,})\^?$');
  static final _hostPath = RegExp(r'^\|\|([a-z0-9.-]+\.[a-z]{2,})(/[^*^|]+)$');

  void addRule(String raw) {
    final l = raw.trim();
    if (l.isEmpty || l.startsWith('!') || l.startsWith('[')) return;
    // Page parts to hide: "##.advert" everywhere, or "site.com##.advert" on one site.
    final hide = l.indexOf('##');
    if (hide >= 0) {
      final sel = l.substring(hide + 2);
      if (sel.startsWith('+js') || sel.contains(':has-text') || sel.contains(':upward') || sel.contains(':style') || sel.contains(':-abp')) return;
      if (hide == 0) {
        _hide.add(sel);
      } else {
        for (final d in l.substring(0, hide).split(',')) {
          if (!d.startsWith('~')) (_hideOn[d] ??= []).add(sel);
        }
      }
      return;
    }
    final show = l.indexOf('#@#');
    if (show > 0) {
      for (final d in l.substring(0, show).split(',')) {
        (_showOn[d] ??= {}).add(l.substring(show + 3));
      }
      return;
    }
    if (l.startsWith('@@') || l.contains('#?#') || l.contains(r'#$#')) return;
    final dollar = l.lastIndexOf(r'$');
    final rule = dollar > 0 ? l.substring(0, dollar) : l;
    final opts = dollar > 0 ? l.substring(dollar + 1).split(',') : const <String>[];
    // Only rules that hold on any page; the finer ones need a full ad blocker.
    if (opts.any((o) => o.startsWith('domain=') || o == 'popup' || o == 'document' || o.startsWith('csp') || o.startsWith('removeparam') || o.startsWith('redirect') || o.startsWith('replace'))) return;
    final third = opts.contains('third-party') || opts.contains('3p');
    var m = _hostRule.firstMatch(rule);
    if (m != null) {
      _hosts.add(m[1]!);
      return;
    }
    m = _hostPath.firstMatch(rule);
    if (m != null) _parts.add(_Part(m[1]!, m[2]!, third));
  }

  static List<String> _suffixes(String host) {
    final parts = host.split('.');
    return [for (var i = 0; i < parts.length - 1; i++) parts.sublist(i).join('.')];
  }

  Map<String, List<_Part>>? _byHost;

  /// Should [url], asked for by a page on [pageHost], be blocked?
  bool blocks(String url, String pageHost) {
    final u = Uri.tryParse(url);
    if (u == null || !u.scheme.startsWith('http')) return false;
    final page = _suffixes(pageHost.toLowerCase());
    final hosts = _suffixes(u.host.toLowerCase());
    // The page's own site is never blocked whole.
    final own = page.isNotEmpty && hosts.isNotEmpty && page.any((d) => d.split('.').length == 2 && hosts.contains(d));
    if (!own && hosts.any(_hosts.contains)) return true;
    final by = _byHost ??= () {
      final m = <String, List<_Part>>{};
      for (final x in _parts) {
        (m[x.host] ??= []).add(x);
      }
      return m;
    }();
    for (final h in hosts) {
      for (final x in by[h] ?? const <_Part>[]) {
        if ((!x.third || !own) && u.path.startsWith(x.path)) return true;
      }
    }
    return false;
  }

  /// The parts of a page on [host] to hide, as style rules (in groups, so one
  /// the browser can't read doesn't spoil the rest).
  String hideCss(String host) {
    final ds = _suffixes(host.toLowerCase());
    final show = {for (final d in ds) ...?_showOn[d]};
    final all = [..._hide, for (final d in ds) ...?_hideOn[d]].where((s) => !show.contains(s)).toList();
    final b = StringBuffer();
    for (var i = 0; i < all.length; i += 60) {
      // :is() forgives a selector it doesn't know.
      b.writeln(':is(${all.sublist(i, (i + 60).clamp(0, all.length)).join(',')}){display:none!important}');
    }
    return b.toString();
  }

  void clearForTest() {
    _hosts.clear();
    _parts.clear();
    _byHost = null;
    _hide.clear();
    _hideOn.clear();
    _showOn.clear();
    loaded = true;
  }
}

class _Part {
  _Part(this.host, this.path, this.third);
  final String host, path;
  final bool third;
}
