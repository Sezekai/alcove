import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart' show Size;
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'adblock.dart';
import 'log.dart';
import 'paths.dart';
import 'single_file.dart';

/// Why a page couldn't be saved, in a form the failures list can group.
enum Trouble {
  offline('Couldn\'t be reached', 'Check the connection, then retry.'),
  gone('Page gone', 'It isn\'t on the site any more. The Internet Archive may have a copy.'),
  signIn('Needs you to sign in', 'Sign in to the site inside Alcove, then retry.'),
  blocked('Site blocks saving', 'The site refused. Alcove doesn\'t try to get around that.'),
  human('Asks if you\'re human', 'Open it in Alcove\'s browser and do the check yourself, then retry.'),
  byHand('Saved by hand', 'Reddit doesn\'t allow automatic saving. Open the thread in Alcove\'s browser, then press Save this page.'),
  slow('Took too long', 'The site was slow or stopped answering. Retry later.'),
  empty('Came out empty', 'There was nothing to read on the page.'),
  disk('Couldn\'t be written', 'Check that the drive is connected and has space.'),
  other('Something went wrong', 'The log has the details.');

  const Trouble(this.label, this.next);
  final String label, next;
  static Trouble byName(String? n) => values.firstWhere((t) => t.name == n, orElse: () => other);
}

class SaveTrouble implements Exception {
  SaveTrouble(this.kind, [this.detail = '']);
  final Trouble kind;
  final String detail;
  @override
  String toString() => detail.isEmpty ? kind.label : '${kind.label}: $detail';
}

/// How Alcove names itself when it asks a site for something directly.
const alcoveAgent = 'Mozilla/5.0 (compatible; Alcove/1.0; feed reader; +https://github.com/Sezekai/alcove)';

/// The browser Alcove saves with: the real thing (WebView2 on Windows, the
/// system WebView on Android) running out of sight, sharing its sign-ins with
/// the browser screen inside the app.
class PageBrowser {
  PageBrowser._();

  static WebViewEnvironment? env;
  static bool _tried = false;
  static bool get works => Platform.isWindows || Platform.isAndroid;

  static Future<void> prepare() async {
    if (!Platform.isWindows || _tried) return;
    _tried = true;
    try {
      env = await WebViewEnvironment.create(settings: WebViewEnvironmentSettings(userDataFolder: AppPaths.I.browser));
    } catch (e) {
      AppLog.I.error('The built-in browser couldn\'t start. Is Microsoft Edge WebView2 installed?', e);
    }
  }

  static Future<void> clearSignIns() async {
    await prepare();
    await CookieManager.instance(webViewEnvironment: env).deleteAllCookies();
    if (Platform.isAndroid) await WebStorageManager.instance().deleteAllData();
  }

  static final Map<String, String> _js = {};
  static Future<String> asset(String n) async => _js[n] ??= await rootBundle.loadString('assets/js/$n');

  static InAppWebViewSettings settings({bool saving = true, bool mobile = false}) => InAppWebViewSettings(
    javaScriptEnabled: true,
    mediaPlaybackRequiresUserGesture: true,
    useShouldInterceptRequest: saving,
    javaScriptCanOpenWindowsAutomatically: false,
    supportMultipleWindows: false,
    thirdPartyCookiesEnabled: true,
    isInspectable: false,
    transparentBackground: false,
    // A page saved on the phone is loaded as the desktop site, so both devices keep the same thing.
    preferredContentMode: Platform.isAndroid && !mobile ? UserPreferredContentMode.DESKTOP : UserPreferredContentMode.RECOMMENDED,
    useWideViewPort: true,
    loadWithOverviewMode: true,
    userAgent: mobile && !Platform.isAndroid
        ? 'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36'
        : null,
  );

  HeadlessInAppWebView? _web;
  InAppWebViewController? _c;
  int blocked = 0;
  int requests = 0;
  String _host = '', _url = '';
  void Function(String what)? trace;
  Completer<void>? _loaded;
  int? httpStatus;
  String? loadError;
  bool closed = false;

  /// Reading HTML that was handed over: nothing at all is fetched.
  bool _alone = false;

  /// The page that's open in the browser screen, for "Save this page" there.
  static Future<PageBrowser> onScreen(InAppWebViewController c) async {
    final b = PageBrowser._().._c = c;
    AdBlock.I.load();
    b._url = (await c.getUrl())?.toString() ?? '';
    b._host = Uri.tryParse(b._url)?.host ?? '';
    c.removeJavaScriptHandler(handlerName: 'alcoveFetch');
    c.addJavaScriptHandler(handlerName: 'alcoveFetch', callback: b._fetchFor);
    await b._addTools();
    return b;
  }

  static Future<PageBrowser> open({bool mobile = false}) async {
    await prepare();
    final b = PageBrowser._();
    AdBlock.I.load();
    final ready = Completer<void>();
    final startJs = await asset('start.js');
    b._web = HeadlessInAppWebView(
      webViewEnvironment: env,
      initialSize: mobile ? const Size(412, 900) : const Size(1360, 900),
      initialSettings: settings(mobile: mobile),
      initialUserScripts: UnmodifiableListView([
        UserScript(source: startJs, injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START),
        if (SingleFile.I.installed) UserScript(source: SingleFile.I.hook, injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START),
      ]),
      onWebViewCreated: (c) {
        b._c = c;
        c.addJavaScriptHandler(handlerName: 'alcoveFetch', callback: b._fetchFor);
        if (!ready.isCompleted) ready.complete();
      },
      shouldInterceptRequest: (c, r) async {
        b.requests++;
        final u = r.url.toString();
        if (b._alone && u.startsWith('http')) return WebResourceResponse(contentType: 'text/plain', data: Uint8List(0), statusCode: 403, reasonPhrase: 'Offline');
        // (Windows calls every request a main-frame one, so the page's own address is compared instead.)
        if (u != b._url && b._host.isNotEmpty && AdBlock.I.blocks(u, b._host)) {
          b.blocked++;
          return WebResourceResponse(contentType: 'text/plain', data: Uint8List(0), statusCode: 200, reasonPhrase: 'OK');
        }
        return null;
      },
      onLoadStart: (c, u) => b.trace?.call('start $u'),
      onProgressChanged: (c, n) => b.trace?.call('progress $n'),
      onLoadStop: (c, u) {
        b.trace?.call('stop $u');
        if (!(b._loaded?.isCompleted ?? true)) b._loaded!.complete();
      },
      onReceivedHttpError: (c, r, e) {
        b.trace?.call('http ${e.statusCode} ${r.url} main=${r.isForMainFrame}');
        if (r.url.toString() == b._url || (r.isForMainFrame ?? false) && !Platform.isWindows) {
          b.httpStatus = e.statusCode;
          // Windows doesn't say "loaded" for a page the site answered with an error.
          if (!(b._loaded?.isCompleted ?? true)) b._loaded!.complete();
        }
      },
      onReceivedError: (c, r, e) {
        b.trace?.call('error ${e.description} ${r.url} main=${r.isForMainFrame}');
        if (r.isForMainFrame ?? false) {
          b.loadError = e.description;
          if (!(b._loaded?.isCompleted ?? true)) b._loaded!.complete();
        }
      },
      onRenderProcessGone: (c, d) => b.closed = true,
    );
    await b._web!.run();
    await ready.future.timeout(const Duration(seconds: 20), onTimeout: () => throw SaveTrouble(Trouble.other, 'The built-in browser didn\'t start.'));
    return b;
  }

  Future<void> close() async {
    closed = true;
    try {
      await _web?.dispose();
    } catch (_) {}
    _web = null;
    _c = null;
  }

  /// Opens [url] and waits until there's something to read.
  Future<void> go(String url, {Duration timeout = const Duration(seconds: 50)}) async {
    final u = Uri.parse(url);
    _alone = false;
    _host = u.host;
    _url = url;
    httpStatus = null;
    loadError = null;
    _loaded = Completer<void>();
    await _c!.loadUrl(urlRequest: URLRequest(url: WebUri(url)));
    // A page counts as loaded when the browser says so, or after a while if the text is already there
    // (some pages never finish because of a slow tracker).
    final end = DateTime.now().add(timeout);
    final early = DateTime.now().add(const Duration(seconds: 14));
    while (!_loaded!.isCompleted) {
      await Future.any([_loaded!.future, Future<void>.delayed(const Duration(milliseconds: 400))]);
      if (_loaded!.isCompleted) break;
      if (DateTime.now().isAfter(early)) {
        final n = await js('document.body ? document.body.innerText.length : 0');
        if (n is num && n > 1500) break;
      }
      if (DateTime.now().isAfter(end)) throw SaveTrouble(Trouble.slow);
    }
    final got = (await _c!.getUrl())?.toString() ?? url;
    _host = Uri.tryParse(got)?.host ?? _host;
    if (loadError != null && !await _hasText()) {
      final e = loadError!;
      final t = e.toLowerCase();
      if (t.contains('name_not_resolved') || t.contains('host name') || t.contains('hostname')) throw SaveTrouble(Trouble.offline, 'The address ${u.host} wasn\'t found.');
      throw SaveTrouble(Trouble.offline, e);
    }
    await _addTools();
  }

  /// Picks the article out of a page's HTML, without opening the page. Its scripts are taken out first.
  Future<Map<Object?, Object?>?> articleIn(String html, String url) async {
    final h = html.replaceAll(RegExp(r'<script\b[\s\S]*?</script\s*>|<link\b[^>]*>|<meta[^>]+http-equiv[^>]*>', caseSensitive: false), '');
    if (h.length > 1800000) return null;
    _alone = true;
    _url = _host = '';
    _loaded = Completer<void>();
    await _c!.loadData(data: h);
    await _loaded!.future.timeout(const Duration(seconds: 8), onTimeout: () {});
    await _addTools();
    return await call('article', args: [url], timeout: const Duration(seconds: 15)) as Map?;
  }

  Future<bool> _hasText() async {
    final n = await js('document.body ? document.body.innerText.length : 0');
    return n is num && n > 400;
  }

  Future<void> _addTools() async {
    await _c!.evaluateJavascript(source: await asset('readability.js'));
    if (_host.endsWith('x.com') || _host.endsWith('twitter.com')) await _c!.evaluateJavascript(source: await asset('xparse.js'));
    await _c!.evaluateJavascript(source: await asset('alcove.js'));
    if (await js('typeof window.Alcove') != 'object') throw SaveTrouble(Trouble.other, 'The page wouldn\'t let Alcove read it.');
  }

  Future<String> get address async => (await _c!.getUrl())?.toString() ?? '';

  Future<dynamic> js(String source) async {
    if (closed || _c == null) throw SaveTrouble(Trouble.other, 'The built-in browser closed.');
    return _c!.evaluateJavascript(source: source).timeout(const Duration(seconds: 30), onTimeout: () => null);
  }

  /// Runs one of the page reader's functions, however long it takes, and
  /// brings its answer back in pieces (some are tens of megabytes).
  Future<dynamic> call(String fn, {List<Object?> args = const [], Duration timeout = const Duration(seconds: 60), void Function(String note)? onNote, bool Function()? stop}) async {
    // A page that sends you on to another one (the BBC's .co.uk to .com) takes Alcove's tools with it: they're put back.
    Future<String> begin() async {
      if (await js('typeof window.Alcove') != 'object') await _addTools();
      return '${await js('Alcove.start(${jsonEncode(fn)}, ${jsonEncode(args)})')}'.replaceAll('"', '');
    }

    var id = await begin(), lost = 0;
    final end = DateTime.now().add(timeout);
    var pause = 60;
    while (true) {
      final raw = await js('window.Alcove ? Alcove.poll(${jsonEncode(id)}) : null');
      final m = raw is String ? jsonDecode(raw) as Map : const {};
      if (raw is! String && await js('typeof window.Alcove') != 'object') {
        if (++lost > 4) throw SaveTrouble(Trouble.other, 'The page kept changing.');
        await Future<void>.delayed(const Duration(milliseconds: 500));
        id = await begin();
        continue;
      }
      if (m['done'] == true) {
        if ((m['error'] as String? ?? '').isNotEmpty) throw SaveTrouble(Trouble.other, m['error'] as String);
        final n = m['length'] as int? ?? 0;
        final b = StringBuffer();
        const size = 1 << 20;
        for (var i = 0; i < n; i += size) {
          final part = await js('Alcove.piece(${jsonEncode(id)}, $i, ${i + size})');
          if (part is! String) throw SaveTrouble(Trouble.other, 'The page stopped answering.');
          b.write(part);
        }
        await js('Alcove.drop(${jsonEncode(id)})');
        return n == 0 ? null : jsonDecode(b.toString());
      }
      if (stop?.call() ?? false) throw SaveTrouble(Trouble.other, 'Stopped');
      if (DateTime.now().isAfter(end)) throw SaveTrouble(Trouble.slow);
      final note = m['note'] as String? ?? '';
      if (note.isNotEmpty) onNote?.call(note);
      await Future<void>.delayed(Duration(milliseconds: pause));
      if (pause < 500) pause += 60;
    }
  }

  /// Pictures the page itself isn't allowed to read (they're on another
  /// site) are fetched here instead, with the page named as where they're from.
  Future<Map<String, Object?>> _fetchFor(List<dynamic> args) async {
    final url = args.isNotEmpty ? '${args.first}' : '';
    try {
      final r = await download(url, referer: await address, max: 40 << 20);
      return {'status': r.status, 'type': r.type, 'data': base64Encode(r.bytes)};
    } catch (e) {
      return {'status': 0, 'error': '$e', 'type': '', 'data': ''};
    }
  }

  Future<String> _cookies(String url) async {
    try {
      final list = await CookieManager.instance(webViewEnvironment: env).getCookies(url: WebUri(url), webViewController: _c);
      return list.map((c) => '${c.name}=${c.value}').join('; ');
    } catch (_) {
      return '';
    }
  }

  static String? _agent;

  Future<({int status, String type, List<int> bytes})> download(String url, {String referer = '', int max = 60 << 20}) async {
    final r = await _download(url, referer: referer, max: max);
    // Some sites turn down a program that calls itself a browser, and are happy with one that says what it is.
    return r.status == 403 ? _download(url, referer: referer, max: max, agent: alcoveAgent) : r;
  }

  Future<({int status, String type, List<int> bytes})> _download(String url, {String referer = '', int max = 60 << 20, String agent = ''}) async {
    final u = Uri.parse(url);
    if (!u.scheme.startsWith('http')) throw const FormatException('Not a web address');
    if (_host.isNotEmpty && AdBlock.I.blocks(url, _host)) return (status: 204, type: '', bytes: <int>[]);
    _agent ??= '${await js('navigator.userAgent')}'.replaceAll('"', '');
    final c = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12)
      ..userAgent = agent.isEmpty ? _agent : agent;
    try {
      final req = await c.getUrl(u);
      if (referer.isNotEmpty) req.headers.set(HttpHeaders.refererHeader, '${Uri.parse(referer).origin}/');
      req.headers.set(HttpHeaders.acceptHeader, 'image/webp,image/*,text/css,*/*;q=0.8');
      // Sign-in cookies only ever go back to the site they came from.
      if (u.host == _host) {
        final ck = await _cookies(url);
        if (ck.isNotEmpty) req.headers.set(HttpHeaders.cookieHeader, ck);
      }
      final res = await req.close().timeout(const Duration(seconds: 25));
      final bytes = <int>[];
      await for (final chunk in res.timeout(const Duration(seconds: 25))) {
        bytes.addAll(chunk);
        if (bytes.length > max) throw const HttpException('Too large');
      }
      return (status: res.statusCode, type: res.headers.contentType?.mimeType ?? '', bytes: bytes);
    } finally {
      c.close(force: true);
    }
  }

  /// Puts SingleFile in the page and keeps the whole page as one file.
  Future<String> fullPage({void Function(String note)? onNote, bool Function()? stop}) async {
    final css = AdBlock.I.hideCss(_host);
    if (css.isNotEmpty) {
      await js('(function(){var s=document.createElement("style");s.setAttribute("data-alcove","");s.textContent=${jsonEncode(css)};document.documentElement.appendChild(s);'
          // What the lists hide is taken out altogether, and the long style sheet with it.
          'document.querySelectorAll("body *").forEach(function(e){if(getComputedStyle(e).display==="none"&&e.offsetParent===null&&!/^(SCRIPT|STYLE|TEMPLATE|NOSCRIPT)\$/.test(e.tagName)){e.setAttribute("data-al-h","1")}});s.remove();'
          'document.querySelectorAll("[data-al-h]").forEach(function(e){if(getComputedStyle(e).display!=="none")e.remove();else e.removeAttribute("data-al-h")});return 1})()');
    }
    await call('unclutter');
    await _c!.evaluateJavascript(source: SingleFile.I.script);
    await js(_glue);
    final r = await call(
      'singleFile',
      args: [
        {
          'blockScripts': true, 'blockVideos': true, 'blockAudios': true, 'removeFrames': false, 'compressHTML': true,
          // Everything that lets a page rearrange itself for a narrow screen is kept.
          'removeHiddenElements': false, 'removeAlternativeMedias': false, 'removeUnusedStyles': true, 'removeUnusedFonts': true,
          'removeAlternativeFonts': true, 'removeAlternativeImages': true, 'groupDuplicateImages': true,
          'loadDeferredContent': true, 'loadDeferredContentMaxIdleTime': 1500, 'networkTimeout': 20000,
          'maxResourceSizeEnabled': true, 'maxResourceSize': 25, 'insertSingleFileComment': true, 'resolveLinks': true, 'saveFavicon': true,
        },
      ],
      timeout: const Duration(minutes: 4),
      onNote: onNote,
      stop: stop,
    );
    final text = (r as Map?)?['content'] as String? ?? '';
    if (text.length < 300) throw SaveTrouble(Trouble.empty);
    return text;
  }

  // Lets SingleFile fetch what the page's own rules don't allow it to read.
  static const _glue = r'''
(function () {
  if (window.__alcoveGlue) return 1;
  window.__alcoveGlue = 1;
  var native = window.fetch.bind(window);
  async function get(url, options) {
    try {
      var r = await native(url, options);
      if (r.ok || r.status) return r;
    } catch (_) {}
    var a = await window.flutter_inappwebview.callHandler('alcoveFetch', String(url));
    if (!a || !a.status) throw new Error((a && a.error) || 'Not fetched');
    var bin = atob(a.data), bytes = new Uint8Array(bin.length);
    for (var i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
    return { status: a.status, ok: a.status < 400, url: String(url), headers: new Headers(a.type ? { 'content-type': a.type } : {}), arrayBuffer: function () { return Promise.resolve(bytes.buffer); } };
  }
  window.singlefile.init({ fetch: get, frameFetch: get });
  return 1;
})()
''';
}
