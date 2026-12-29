import 'dart:async';
import 'dart:collection';

import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:material_ui/material_ui.dart';

import '../core/feeds.dart';
import '../core/model.dart';
import '../core/page_browser.dart';
import '../core/platform.dart';
import '../core/settings.dart';
import 'browser.dart';
import 'pic.dart';
import 'widgets.dart';

/// Is the live page shown to the right of what's being read?
bool get besideOn => Settings.I.b('beside', false);

/// There has to be room for both.
bool besideFits(double w) => !isPhone && w >= 760;

/// Shows or hides the live page. On the phone (no room for two) it opens on top instead.
void toggleBeside(BuildContext c, String url, {Story? story}) {
  if (url.isEmpty) return;
  if (!besideFits(MediaQuery.sizeOf(c).width)) {
    openBrowser(url, story: story);
    return;
  }
  Settings.I.set('beside', !besideOn);
}

/// What's being read, with its live page to the right when that's switched on.
class WithPage extends StatefulWidget {
  const WithPage({super.key, required this.url, this.story, required this.child});
  final String url;
  final Story? story;
  final Widget child;
  @override
  State<WithPage> createState() => _WithPageState();
}

class _WithPageState extends State<WithPage> {
  double? share;
  final GlobalKey _kept = GlobalKey();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Settings.I,
    builder: (_, _) => LayoutBuilder(
      builder: (_, b) {
        // The same widget either way, so opening the page doesn't lose your place in the article.
        final main = KeyedSubtree(key: _kept, child: widget.child);
        if (!besideOn || widget.url.isEmpty || !besideFits(b.maxWidth)) return main;
        final s = (share ?? Settings.I.d('besideShare', 0.5)).clamp(0.25, 0.75), left = ((b.maxWidth - 9) * s).roundToDouble();
        return Row(children: [
          SizedBox(width: left, child: main),
          _Divide(
            onMove: (dx) => setState(() => share = (((share ?? s) * (b.maxWidth - 9) + dx) / (b.maxWidth - 9)).clamp(0.25, 0.75)),
            onEnd: () => Settings.I.set('besideShare', share ?? s),
            onReset: () {
              setState(() => share = 0.5);
              Settings.I.set('besideShare', 0.5);
            },
          ),
          Expanded(child: SidePage(widget.url, key: ValueKey(widget.url), story: widget.story)),
        ]);
      },
    ),
  );
}

class _Divide extends StatelessWidget {
  const _Divide({required this.onMove, required this.onEnd, required this.onReset});
  final void Function(double dx) onMove;
  final VoidCallback onEnd, onReset;
  @override
  Widget build(BuildContext context) => Tooltip(
    message: 'Drag to change the widths. Double-click for half and half.',
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragUpdate: (d) => onMove(d.delta.dx), onHorizontalDragEnd: (_) => onEnd(), onDoubleTap: onReset,
      child: Hover(cursor: SystemMouseCursors.resizeColumn, builder: (h) => Container(width: 9, alignment: Alignment.center, color: h ? tk.raised : null, child: Container(width: 1, color: h ? lk.acc : tk.line2))),
    ),
  );
}

/// The live page, in Alcove's own browser.
class SidePage extends StatefulWidget {
  const SidePage(this.url, {super.key, this.story});
  final String url;
  final Story? story;
  @override
  State<SidePage> createState() => _SidePageState();
}

class _SidePageState extends State<SidePage> {
  InAppWebViewController? web;
  int progress = 0;
  String js = '', at = '';
  bool ready = false;
  Timer? _read;

  @override
  void initState() {
    super.initState();
    at = widget.url;
    if (!canBrowse) return;
    // (The short wait: going quickly from story to story shouldn't start a browser for each.)
    Future.wait([Future<void>.delayed(const Duration(milliseconds: 250)), PageBrowser.prepare(), PageBrowser.asset('start.js').then((s) => js = s)]).then((_) => mounted ? setState(() => ready = true) : null);
  }

  @override
  void dispose() {
    _read?.cancel();
    super.dispose();
  }

  void _loaded(InAppWebViewController c, WebUri? u) {
    if (!mounted) return;
    setState(() {
      at = '$u';
      progress = 100;
    });
    // The page is open anyway, so the article is read from it if it isn't here yet
    // (after you've done a site's "are you human" check, for one).
    final s = widget.story;
    if (s == null) return;
    _read?.cancel();
    _read = Timer(const Duration(milliseconds: 900), () => unawaited(Feeds.I.readFrom(c, s)));
  }

  @override
  Widget build(BuildContext context) => Column(children: [
    Container(
      constraints: BoxConstraints(minHeight: ctl + 12), padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
      child: Row(children: [
        IconBtn(Icons.arrow_back, tip: 'Back a page', onTap: () => web?.goBack()),
        IconBtn(Icons.refresh, tip: 'Reload the page', onTap: () => web?.reload()),
        const SizedBox(width: 6),
        Expanded(child: Tooltip(message: at, child: Text(at.replaceFirst(RegExp(r'^https?://(www\.)?'), ''), style: ts(c: tk.faint), maxLines: 1, overflow: TextOverflow.ellipsis))),
        IconBtn(Icons.copy, tip: 'Copy its address', onTap: () { Clipboard.setData(ClipboardData(text: at)); toast('Address copied'); }),
        IconBtn(Icons.open_in_new, tip: 'Open in your own browser', onTap: () => openOutside(at)),
        IconBtn(Icons.close, tip: 'Close the page (P)', onTap: () => Settings.I.set('beside', false)),
      ]),
    ),
    const Rule(),
    SizedBox(height: 2, child: progress < 100 && canBrowse ? Bar(progress / 100, height: 2) : null),
    Expanded(
      child: !canBrowse
          ? Empty('The page itself', body: 'It opens here on Windows and Android.', actions: [Btn('Open in your browser', onTap: () => openOutside(widget.url))])
          : !ready
          ? const SizedBox()
          : ColoredBox(
            // Pages that set no background of their own expect white.
            color: Colors.white,
            child: InAppWebView(
              webViewEnvironment: PageBrowser.env,
              initialUrlRequest: URLRequest(url: WebUri(widget.url)),
              initialSettings: PageBrowser.settings(saving: false),
              initialUserScripts: UnmodifiableListView([UserScript(source: js, injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START)]),
              onWebViewCreated: (c) => web = c,
              onPermissionRequest: (_, r) async => PermissionResponse(resources: r.resources, action: PermissionResponseAction.DENY),
              onProgressChanged: (_, p) => mounted ? setState(() => progress = p) : null,
              onUpdateVisitedHistory: (_, u, _) => mounted ? setState(() => at = '$u') : null,
              onLoadStop: _loaded,
            ),
          ),
    ),
  ]);
}

/// The button for it, on everything that's read.
class PageButton extends StatelessWidget {
  const PageButton(this.url, {super.key, this.story});
  final String url;
  final Story? story;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Settings.I,
    builder: (c, _) => IconBtn(Icons.vertical_split_outlined, tip: isPhone ? 'Open the page in Alcove' : (besideOn ? 'Close the page beside (P)' : 'Show the page beside (P)'), on: besideOn && !isPhone, onTap: () => toggleBeside(c, url, story: story)),
  );
}
