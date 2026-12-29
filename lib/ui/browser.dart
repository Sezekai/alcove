import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:material_ui/material_ui.dart';

import '../core/feeds.dart';
import '../core/model.dart';
import '../core/page_browser.dart';
import '../core/platform.dart';
import '../core/saver.dart';
import '../core/single_file.dart';
import '../core/urls.dart';
import 'nav.dart';
import 'pic.dart';
import 'widgets.dart';

bool get canBrowse => PageBrowser.works;

// ignore: deprecated_member_use
Future<String?> pickFolder(String title) => FilePicker.getDirectoryPath(dialogTitle: title);

/// Alcove's own browser: for signing in to a site, doing a "prove you're
/// human" check yourself, and saving a page that only opens by hand.
Future<void> openBrowser(String url, {String why = '', Story? story}) async {
  if (!canBrowse) return openOutside(url);
  await PageBrowser.prepare();
  if (navKey.currentState == null) return;
  await navKey.currentState!.push(MaterialPageRoute<void>(builder: (_) => BrowserPage(url, why: why, story: story)));
}

class BrowserPage extends StatefulWidget {
  const BrowserPage(this.url, {super.key, this.why = '', this.story});
  final String url, why;

  /// The news story this page belongs to: its text is read from here when it couldn't be before.
  final Story? story;
  @override
  State<BrowserPage> createState() => _BrowserPageState();
}

class _BrowserPageState extends State<BrowserPage> {
  InAppWebViewController? web;
  late final TextEditingController address = TextEditingController(text: widget.url);
  final Stopwatch clock = Stopwatch();
  Timer? tick;
  int progress = 0;
  String saving = '', js = '';
  bool ready = false;

  @override
  void initState() {
    super.initState();
    PageBrowser.asset('start.js').then((s) => mounted ? setState(() { js = s; ready = true; }) : null);
  }

  @override
  void dispose() {
    tick?.cancel();
    super.dispose();
  }

  void open(String t) {
    var u = t.trim();
    if (u.isEmpty) return;
    if (!u.contains('://')) u = RegExp(r'^[\w-]+(\.[\w-]+)+').hasMatch(u) ? 'https://$u' : 'https://www.google.com/search?q=${Uri.encodeQueryComponent(u)}';
    web?.loadUrl(urlRequest: URLRequest(url: WebUri(u)));
  }

  Future<void> save() async {
    if (web == null || saving.isNotEmpty) return;
    clock
      ..reset()
      ..start();
    tick = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
    setState(() => saving = 'Reading the page');
    try {
      final b = await PageBrowser.onScreen(web!);
      final kind = await b.call('kind');
      final at = await b.address;
      if (kind == 'thread' || kind == 'discourse') {
        saveLink2(at);
        return;
      }
      final i = await Saver.I.saveOpenPage(b, note: (s) => mounted ? setState(() => saving = s) : null);
      toast('Saved ${i.heading}', action: 'Open', onAction: () {
        navKey.currentState?.popUntil((r) => r.isFirst);
        Nav.I.open(Reading.item(i.uid));
      });
    } catch (e) {
      toast('This page couldn\'t be saved. $e', bad: true);
    } finally {
      tick?.cancel();
      if (mounted) setState(() => saving = '');
    }
  }

  void saveLink2(String url) {
    // A thread is several pages, so it goes in the queue.
    final i = Saver.I.addUrl(url);
    toast('${i.heading} is a thread: all its pages are being saved', action: 'See progress', onAction: () {
      navKey.currentState?.popUntil((r) => r.isFirst);
      Nav.I.go(PageId.saving);
    });
  }

  /// Press a part of the page, and it's left out of everything saved from this site.
  Future<void> hide() async {
    final host = hostOf('${await web?.getUrl()}');
    web?.removeJavaScriptHandler(handlerName: 'alcoveHide');
    web?.addJavaScriptHandler(handlerName: 'alcoveHide', callback: (a) {
      final sel = '${a.firstOrNull ?? ''}';
      if (sel.isEmpty) return;
      Saver.I.hidePart(host, sel);
      toast('That part is left out of pages saved from $host', action: 'Undo', onAction: () { Saver.I.showParts(host); web?.reload(); });
    });
    await web?.evaluateJavascript(source: _hideJs);
    toast('Press the part to hide');
  }

  static const _hideJs = r'''
(function () {
  if (window.__alHide) window.__alHide();
  var box = document.createElement('div');
  box.style.cssText = 'position:fixed;z-index:2147483647;pointer-events:none;border:2px solid #ff7a5c;background:rgba(255,122,92,.18)';
  document.documentElement.appendChild(box);
  function at(e) { var t = e.touches ? e.touches[0] : e; return document.elementFromPoint(t.clientX, t.clientY); }
  function show(e) { var el = at(e); if (!el) return; var r = el.getBoundingClientRect(); box.style.left = r.left + 'px'; box.style.top = r.top + 'px'; box.style.width = r.width + 'px'; box.style.height = r.height + 'px'; }
  function name(el) {
    if (el.id && !/\d{3,}/.test(el.id)) return '#' + CSS.escape(el.id);
    var c = Array.prototype.filter.call(el.classList, function (x) { return !/\d{4,}|^(is|has|js)-/.test(x); }).slice(0, 3).map(function (x) { return '.' + CSS.escape(x); }).join('');
    var s = el.tagName.toLowerCase() + c;
    if (document.querySelectorAll(s).length <= 6 && c) return s;
    return el.parentElement && el.parentElement !== document.body ? name(el.parentElement) + ' > ' + s : s;
  }
  function pick(e) { e.preventDefault(); e.stopPropagation(); var el = document.elementFromPoint(e.clientX, e.clientY); stop(); if (!el || el === document.body || el === document.documentElement) return; var s = name(el); document.querySelectorAll(s).forEach(function (x) { x.remove(); }); window.flutter_inappwebview.callHandler('alcoveHide', s); }
  function stop() { box.remove(); document.removeEventListener('mousemove', show, true); document.removeEventListener('touchstart', show, true); document.removeEventListener('click', pick, true); window.__alHide = null; }
  document.addEventListener('mousemove', show, true); document.addEventListener('touchstart', show, true); document.addEventListener('click', pick, true);
  window.__alHide = stop;
})()
''';

  Future<void> addFeed() async {
    final u = '${await web?.getUrl()}';
    try {
      final l = await Feeds.find(u);
      if (l.isEmpty) return toast('This site doesn\'t offer a feed.', bad: true);
      Feeds.I.add(l.first.url, title: l.first.feed.title.isEmpty ? hostOf(u) : l.first.feed.title, section: 'Other', site: l.first.feed.site);
      toast('Added ${l.first.feed.title} to Sources, under Other');
    } catch (e) {
      toast('$e', bad: true);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: tk.ground,
    body: SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
            child: Row(
              children: [
                IconBtn(Icons.close, tip: 'Close', onTap: () => Navigator.pop(context)),
                IconBtn(Icons.arrow_back, tip: 'Back', onTap: () => web?.goBack()),
                if (!isPhone) IconBtn(Icons.arrow_forward, tip: 'Forward', onTap: () => web?.goForward()),
                IconBtn(Icons.refresh, tip: 'Reload', onTap: () => web?.reload()),
                const SizedBox(width: 6),
                Expanded(child: Field(controller: address, onSubmit: open)),
                const SizedBox(width: 8),
                IconBtn(Icons.visibility_off_outlined, tip: 'Hide a part of this site in saved pages', onTap: hide),
                IconBtn(Icons.rss_feed, tip: 'Add this site\'s feed to Sources', onTap: addFeed),
                Btn.main(isPhone ? 'Save' : 'Save this page', onTap: saving.isEmpty ? save : null),
              ],
            ),
          ),
          if (widget.why.isNotEmpty)
            Container(width: double.infinity, color: tk.panel, padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8), child: Text(widget.why, style: ts(c: tk.sec))),
          if (saving.isNotEmpty) Padding(padding: const EdgeInsets.fromLTRB(14, 6, 14, 8), child: ProgressBlock(fraction: null, detail: saving, elapsed: clock.elapsed)) else SizedBox(height: 2, child: progress < 100 ? Bar(progress / 100, height: 2) : null),
          Expanded(
            child: !ready
                ? const SizedBox()
                : ColoredBox(color: Colors.white, child: InAppWebView(
                    webViewEnvironment: PageBrowser.env,
                    initialUrlRequest: URLRequest(url: WebUri(widget.url)),
                    initialSettings: PageBrowser.settings(saving: false, mobile: Platform.isAndroid),
                    initialUserScripts: UnmodifiableListView([
                      UserScript(source: js, injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START),
                      if (SingleFile.I.installed) UserScript(source: SingleFile.I.hook, injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START),
                    ]),
                    onWebViewCreated: (c) => web = c,
              onPermissionRequest: (_, r) async => PermissionResponse(resources: r.resources, action: PermissionResponseAction.DENY),
                    onProgressChanged: (_, p) => mounted ? setState(() => progress = p) : null,
                    onUpdateVisitedHistory: (_, u, _) => address.text = '$u',
                    onLoadStop: (c, u) {
                      if (!mounted) return;
                      address.text = '$u';
                      final s = widget.story;
                      if (s != null) Timer(const Duration(milliseconds: 900), () => mounted ? unawaited(Feeds.I.readFrom(c, s)) : null);
                    },
                  )),
          ),
        ],
      ),
    ),
  );
}

/// A saved full page, exactly as kept. Scripts and the network are off, so it
/// can't do anything or tell anyone it was opened.
class SavedPageView extends StatelessWidget {
  const SavedPageView(this.file, {super.key, this.onKey});
  final File file;
  final void Function(String key)? onKey;
  @override
  Widget build(BuildContext context) {
    if (!canBrowse) return Empty('The full page', body: 'It opens inside Alcove on Windows and Android.', actions: [Btn('Open in your browser', onTap: () => openOutside(file.uri.toString()))]);
    return FutureBuilder(
      future: PageBrowser.prepare(),
      builder: (_, s) => s.connectionState != ConnectionState.done
          ? const SizedBox()
          : ColoredBox(
              color: Colors.white,
              child: InAppWebView(
                key: ValueKey(file.path),
                webViewEnvironment: PageBrowser.env,
                initialUrlRequest: URLRequest(url: WebUri.uri(file.uri)),
                initialSettings: InAppWebViewSettings(
                  javaScriptEnabled: false, blockNetworkLoads: true, useShouldInterceptRequest: true, useShouldOverrideUrlLoading: true, allowFileAccess: true, supportZoom: true, builtInZoomControls: true, displayZoomControls: false,
                  // The page's own narrow layout is what makes it fit the phone.
                  useWideViewPort: true, loadWithOverviewMode: true,
                ),
                shouldInterceptRequest: (_, r) async => r.url.scheme.startsWith('http') ? WebResourceResponse(contentType: 'text/plain', data: Uint8List(0), statusCode: 403, reasonPhrase: 'Offline') : null,
                shouldOverrideUrlLoading: (_, a) async {
                  final u = a.request.url;
                  if (u == null || u.scheme == 'file' || u.scheme == 'about' || u.scheme == 'data') return NavigationActionPolicy.ALLOW;
                  unawaited(openOutside('$u'));
                  return NavigationActionPolicy.CANCEL;
                },
              ),
            ),
    );
  }
}
