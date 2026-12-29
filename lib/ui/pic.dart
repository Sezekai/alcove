import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

import '../core/feeds.dart';
import '../core/item_files.dart';
import '../core/model.dart';
import '../core/page_browser.dart' show alcoveAgent;
import '../core/paths.dart';
import '../core/store.dart';
import '../core/urls.dart';
import 'widgets.dart';

/// Small pictures for lists and the news, kept in the cache folder.
class Thumbs {
  static final List<(String, String, Completer<File?>)> _q = [], _asked = [];
  static final Map<String, Future<File?>> _busy = {};
  static final Map<String, File?> _have = {};
  static int _running = 0;

  /// Why a picture didn't come, and when. It's asked for again after five minutes.
  static final Map<String, (String, DateTime)> why = {};

  static String pathOf(String url) => p.join(AppPaths.I.thumbs, sha1.convert(url.codeUnits).toString().substring(0, 24));

  static File? now(String url) {
    if (_have.containsKey(url)) return _have[url];
    final f = File(pathOf(url));
    return f.existsSync() ? _have[url] = f : null;
  }

  static bool failed(String url) {
    if (!_have.containsKey(url) || _have[url] != null) return false;
    final w = why[url];
    if (w != null && DateTime.now().difference(w.$2).inMinutes < 5) return true;
    _have.remove(url);
    return false;
  }

  static Future<File?> get(String url, {String from = ''}) => _busy[url] ??= () {
    final c = Completer<File?>();
    // What was asked for last goes first (it's what's on the screen now),
    // but within one screenful it's from the top down.
    if (_asked.isEmpty) {
      scheduleMicrotask(() {
        _q.insertAll(0, _asked);
        _asked.clear();
        _next();
      });
    }
    _asked.add((url, from, c));
    return c.future.whenComplete(() {
      _busy.remove(url); // In braces: returning it would make this wait for itself.
    });
  }();

  static void _next() {
    while (_running < 10 && _q.isNotEmpty) {
      final (url, from, c) = _q.removeAt(0);
      _running++;
      unawaited(_fetch(url, from).then((f) {
        _have[url] = f;
        c.complete(f);
      }).whenComplete(() {
        _running--;
        _next();
      }));
    }
  }

  static Future<File?> _fetch(String url, String from) async {
    File? no(String reason) {
      why[url] = (reason, DateTime.now());
      return null;
    }

    if (!url.startsWith('http')) return no('not a web address');
    if (!AppPaths.I.ensureCache()) return no('the cache folder can\'t be used');
    final c = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10)
      // Its own name: Siliconera, for one, refuses programs that say they're Chrome.
      ..userAgent = alcoveAgent;
    try {
      final req = await c.getUrl(Uri.parse(url));
      req.headers.set(HttpHeaders.acceptHeader, 'image/webp,image/*;q=0.8');
      if (from.startsWith('http')) req.headers.set(HttpHeaders.refererHeader, '${Uri.parse(from).origin}/');
      final r = await req.close().timeout(const Duration(seconds: 20));
      if (r.statusCode != 200) return no('the site answered ${r.statusCode}');
      final b = <int>[];
      await for (final x in r.timeout(const Duration(seconds: 20))) {
        b.addAll(x);
        if (b.length > 20 << 20) return no('over 20 MB');
      }
      if (ItemFiles.extFor('', url, b).isEmpty) return no('not a picture: ${r.headers.contentType}, ${b.length} bytes');
      final f = File(pathOf(url));
      await writeFileSafely(f.path, b);
      return f;
    } catch (e) {
      return no('$e');
    } finally {
      c.close(force: true);
    }
  }
}

/// A picture by its web address: the copy saved with [files] if there is one,
/// else from the thumbnail cache.
class Pic extends StatefulWidget {
  const Pic(this.url, {super.key, this.files, this.from = '', this.fit = BoxFit.cover, this.width, this.height, this.fallback, this.online = true, this.align = const Alignment(0, -0.4)});
  final String url;

  /// The page the picture is on.
  final String from;
  final ItemFiles? files;
  final BoxFit fit;
  final double? width, height;
  final Widget? fallback;
  final bool online;
  final Alignment align;
  @override
  State<Pic> createState() => _PicState();
}

class _PicState extends State<Pic> {
  File? f;
  bool gone = false;
  @override
  void initState() {
    super.initState();
    _find();
  }

  @override
  void didUpdateWidget(Pic old) {
    super.didUpdateWidget(old);
    if (old.url != widget.url || old.files?.dir != widget.files?.dir) {
      f = null;
      gone = false;
      _find();
    }
  }

  void _find() {
    if (widget.url.isEmpty) return setGone();
    final l = widget.files?.local(widget.url);
    if (l != null) {
      f = widget.files!.file(l);
      return;
    }
    if (!widget.online) return setGone();
    f = Thumbs.now(widget.url);
    if (f == null) {
      if (Thumbs.failed(widget.url)) return setGone();
      final u = widget.url;
      Thumbs.get(u, from: widget.from).then((x) {
        if (mounted && u == widget.url) setState(() => x == null ? gone = true : f = x);
      });
    }
  }

  void setGone() => gone = true;

  @override
  Widget build(BuildContext context) {
    final fb = widget.fallback ?? ColoredBox(color: tk.raised, child: const SizedBox.expand());
    if (f == null) return SizedBox(width: widget.width, height: widget.height, child: gone ? fb : ColoredBox(color: tk.raised));
    Widget draw(double w) {
        final px = (w * MediaQuery.devicePixelRatioOf(context)).round().clamp(32, 4096);
        return Image(
          image: ResizeImage(FileImage(f!), width: px, policy: ResizeImagePolicy.fit), width: widget.width, height: widget.height, fit: widget.fit, alignment: widget.align, gaplessPlayback: true, filterQuality: FilterQuality.medium,
          errorBuilder: (_, _, _) => SizedBox(width: widget.width, height: widget.height, child: fb),
        );
    }

    final w = widget.width;
    // (With a width of its own it can also be measured in advance.)
    return w != null ? draw(w) : LayoutBuilder(builder: (_, b) => draw(b.maxWidth.isFinite ? b.maxWidth : 800));
  }
}

/// A source's colour.
Color sourceColor(String feed) {
  final c = sourceColors[Feeds.I.colorOf(feed) % sourceColors.length];
  return tk.dark ? c.$1 : c.$2;
}

class SourceDot extends StatelessWidget {
  const SourceDot(this.feed, {super.key, this.hollow = false});
  final String feed;
  final bool hollow;
  @override
  Widget build(BuildContext context) {
    final c = sourceColor(feed);
    return Container(width: 8, height: 8, margin: const EdgeInsets.only(right: 7), decoration: BoxDecoration(color: hollow ? null : c, border: hollow ? Border.all(color: c.withValues(alpha: 0.75), width: 1.4) : null, shape: BoxShape.circle));
  }
}

const kindIcons = {'article': Icons.article_outlined, 'thread': Icons.forum_outlined, 'post': Icons.chat_bubble_outline, 'video': Icons.play_circle_outline, 'file': Icons.description_outlined};

/// The picture of a library item, or its kind and site when it has none.
class ItemPic extends StatelessWidget {
  const ItemPic(this.i, {super.key, this.width, this.height});
  final Item i;
  final double? width, height;
  @override
  Widget build(BuildContext context) => Pic(i.thumb, files: i.onThisDevice ? Store.I.files(i) : null, width: width, height: height, fallback: NoPic(i.site, i.kind));
}

class NoPic extends StatelessWidget {
  const NoPic(this.site, this.kind, {super.key});
  final String site, kind;
  @override
  Widget build(BuildContext context) => Container(
    color: tk.raised, alignment: Alignment.center, padding: const EdgeInsets.all(6),
    child: LayoutBuilder(
      builder: (_, c) => c.maxWidth < 110
          ? Icon(kindIcons[kind] ?? Icons.link, size: 20, color: tk.faint)
          : Text(site, style: hs(17, c: tk.faint, italic: true, w: FontWeight.w400), textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis),
    ),
  );
}

/// Opens a picture on its own. ← → go through the others on the page.
void showPictures(BuildContext c, List<(File, String)> all, int at) => Navigator.of(c, rootNavigator: true).push(PageRouteBuilder<void>(opaque: false, barrierColor: Colors.black, pageBuilder: (_, _, _) => _Viewer(all, at), transitionsBuilder: (_, a, _, w) => FadeTransition(opacity: a, child: w), transitionDuration: const Duration(milliseconds: 150)));

class _Viewer extends StatefulWidget {
  const _Viewer(this.all, this.at);
  final List<(File, String)> all;
  final int at;
  @override
  State<_Viewer> createState() => _ViewerState();
}

class _ViewerState extends State<_Viewer> {
  late int at = widget.at;
  late final PageController pages = PageController(initialPage: at);
  void go(int d) {
    final n = at + d;
    if (n >= 0 && n < widget.all.length) pages.jumpToPage(n);
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.arrowLeft): () => go(-1),
      const SingleActivator(LogicalKeyboardKey.arrowRight): () => go(1),
      const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.pop(context),
    },
    child: Focus(
      autofocus: true,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          children: [
            PageView.builder(
              controller: pages, itemCount: widget.all.length, onPageChanged: (i) => setState(() => at = i),
              itemBuilder: (c, i) => InteractiveViewer(maxScale: 8, child: GestureDetector(onTap: () => Navigator.pop(c), child: Center(child: Image.file(widget.all[i].$1, fit: BoxFit.contain, errorBuilder: (_, _, _) => Text('This picture can\'t be shown here', style: ts(c: Colors.white70)))))),
            ),
            Positioned(
              top: MediaQuery.paddingOf(context).top + 10, right: 12,
              child: Row(children: [
                if (widget.all.length > 1) Padding(padding: const EdgeInsets.only(right: 12), child: Text('${at + 1} of ${widget.all.length}', style: ts(c: Colors.white70, tab: true))),
                IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close, color: Colors.white), tooltip: 'Close'),
              ]),
            ),
            if (widget.all.length > 1) ...[
              if (at > 0) Align(alignment: Alignment.centerLeft, child: IconButton(onPressed: () => go(-1), icon: const Icon(Icons.chevron_left, color: Colors.white70, size: 38), tooltip: 'Previous')),
              if (at < widget.all.length - 1) Align(alignment: Alignment.centerRight, child: IconButton(onPressed: () => go(1), icon: const Icon(Icons.chevron_right, color: Colors.white70, size: 38), tooltip: 'Next')),
            ],
          ],
        ),
      ),
    ),
  );
}

Future<void> openOutside(String url) async {
  try {
    if (!await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication)) toast('Nothing on this device opens that link.', bad: true);
  } catch (e) {
    toast('That link couldn\'t be opened: $e', bad: true);
  }
}

String siteOf(String url) => hostOf(url);
