import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/db.dart' show nowMs;
import '../core/feeds.dart';
import '../core/htmlx.dart' show textOf;
import '../core/item_files.dart';
import '../core/jobs.dart' show humanSize;
import '../core/model.dart';
import '../core/page_browser.dart';
import '../core/platform.dart';
import '../core/saver.dart';
import '../core/settings.dart';
import '../core/store.dart';
import '../core/sync.dart';
import 'actions.dart';
import 'beside.dart';
import 'browser.dart';
import 'html_view.dart';
import 'nav.dart';
import 'pic.dart';
import 'widgets.dart';

/// Whatever is open to read.
class ReaderView extends StatelessWidget {
  const ReaderView(this.r, {super.key, this.beside = false});
  final Reading r;

  /// Shown next to the list (the open foldable), so there's no need for Back.
  final bool beside;
  @override
  Widget build(BuildContext context) {
    final s = r.story ? Feeds.I.story(r.uid) : null;
    return WithPage(url: r.story ? s?.url ?? '' : Store.I.item(r.uid)?.url ?? '', story: s, child: _reading());
  }

  Widget _reading() => r.story
      ? StoryView(r.uid, key: ValueKey(r.uid), beside: beside)
      : ListenableBuilder(
          listenable: Store.I,
          builder: (_, _) {
            final i = Store.I.item(r.uid);
            if (i == null) return const Empty('This isn\'t in the library any more');
            return ItemView(i, r, key: ValueKey('${i.uid}${i.here}${r.post}'), beside: beside);
          },
        );
}

class ReadBar extends StatelessWidget {
  const ReadBar({super.key, required this.left, required this.actions, this.beside = false, this.under});
  final Widget left;
  final List<Widget> actions;
  final bool beside;
  final Widget? under;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Nav.I,
    builder: (_, _) => !Nav.I.bars
        ? SizedBox(height: isPhone ? MediaQuery.paddingOf(context).top : 0)
        : Column(
            children: [
              if (isPhone) SizedBox(height: MediaQuery.paddingOf(context).top),
              Container(
                constraints: BoxConstraints(minHeight: ctl + 12),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                child: Row(children: [
                  if (!beside) IconBtn(Icons.arrow_back, tip: 'Back (Esc)', onTap: () => Nav.I.back()),
                  if (beside) IconBtn(Icons.close, tip: 'Close', onTap: () => Nav.I.close()),
                  const SizedBox(width: 6),
                  Expanded(child: left),
                  ...actions,
                ]),
              ),
              ?under,
              const Rule(),
            ],
          ),
  );
}

class ItemView extends StatefulWidget {
  const ItemView(this.i, this.r, {super.key, this.beside = false});
  final Item i;
  final Reading r;
  final bool beside;
  @override
  State<ItemView> createState() => _ItemViewState();
}

class _ItemViewState extends State<ItemView> {
  String mode = '';
  Item get i => widget.i;
  @override
  void initState() {
    super.initState();
    mode = i.place['mode'] as String? ?? '';
  }

  @override
  Widget build(BuildContext context) {
    final f = Store.I.files(i);
    final clean = i.onThisDevice && (i.kind != 'article' || i.meta['clean'] != false), full = i.onThisDevice && f.has('full-page.html'), phone = i.onThisDevice && f.has('phone-page.html');
    var m = mode;
    if (m == 'phone' && !phone || m == 'full' && !full || m.isEmpty) m = clean ? 'clean' : (full ? 'full' : 'clean');
    final views = <(String, String, int?)>[('clean', 'Reading', null), if (full) ('full', 'Full page', null), if (phone) ('phone', 'Phone version', null)];
    Widget body;
    if (!i.onThisDevice) {
      body = _absent();
    } else if (m == 'full' || m == 'phone') {
      body = SavedPageView(f.file(m == 'full' ? 'full-page.html' : 'phone-page.html'));
    } else {
      body = switch (i.kind) { 'thread' => ThreadView(i, post: widget.r.post, mark: widget.r.mark), 'post' => PostView(i), 'video' => VideoView(i), 'file' => FileView(i), _ => ArticleView(i, mark: widget.r.mark) };
    }
    if (i.kind == 'thread' && m == 'clean' && i.onThisDevice) return ThreadView(i, post: widget.r.post, mark: widget.r.mark, beside: widget.beside);
    return Column(children: [
      ReadBar(
        beside: widget.beside,
        left: views.length < 2 ? Text(i.site, style: ts(c: tk.faint), maxLines: 1, overflow: TextOverflow.ellipsis) : Tabs(value: m, items: views, onChange: (v) {
          setState(() => mode = v);
          Store.I.setPlace(i.uid, {...i.place, 'mode': v});
        }),
        actions: itemActions(context, i),
      ),
      if (i.dead) _DeadBar(i),
      Expanded(child: body),
    ]);
  }

  Widget _absent() {
    if (i.isSaved && isPhone) {
      final big = SyncClient.isBig(i);
      return ListenableBuilder(
        listenable: SyncClient.I,
        builder: (_, _) => Empty(i.heading, body: 'Saved on the PC${big ? ', and too big to download by itself' : ''}. ${SyncClient.I.online ? '' : 'It downloads when the PC can be reached.'}', actions: [
          Btn.main('Download ${humanSize(i.size)}', icon: Icons.download_outlined, onTap: () { SyncClient.I.want(i, 'full'); toast('Added to the downloads'); }),
          Btn('Text only, ${humanSize(i.textSize)}', onTap: () { SyncClient.I.want(i, 'text'); toast('Added to the downloads'); }),
          Btn.ghost('Open the live page', icon: Icons.open_in_new, onTap: () => openOutside(i.url)),
        ]),
      );
    }
    if (i.isSaved) {
      return Empty(i.heading, body: 'Saved on the phone, and not here yet. It arrives when the phone is on the same Wi-Fi with Alcove open.', actions: [Btn('Open the live page', icon: Icons.open_in_new, onTap: () => openOutside(i.url)), Btn.ghost('Save it here instead', onTap: () => Saver.I.add(i, first: true))]);
    }
    return ListenableBuilder(
      listenable: Saver.I,
      builder: (_, _) {
        final t = Saver.I.active.where((t) => t.uid == i.uid).firstOrNull;
        if (t != null) return Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 460), child: Padding(padding: const EdgeInsets.all(24), child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [Text('Saving this now', style: hs(24)), const SizedBox(height: 14), ProgressBlock(fraction: t.fraction, detail: t.step, elapsed: t.clock.elapsed, left: t.left, paused: t.paused, stalledFor: t.stalled ? DateTime.now().difference(t.lastProgress).inSeconds : null)]))));
        final q = Store.I.db.raw.select('SELECT state, trouble, detail FROM queue WHERE uid=?', [i.uid]).firstOrNull;
        final failed = q?['state'] == 'failed', tr = Trouble.byName(q?['trouble'] as String?);
        return Empty(i.heading, body: failed ? '${tr.label}. ${q!['detail']} ${tr.next}' : (q != null ? 'It\'s in the queue to be saved.' : 'Only the link is kept, with no copy of the page.'), actions: [
          if (q == null) Btn.main('Save a copy', icon: Icons.download_outlined, onTap: () => Saver.I.add(i, first: true)),
          if (failed) Btn.main('Retry', icon: Icons.refresh, onTap: () => Saver.I.retry(uid: i.uid)),
          if (failed && (tr == Trouble.signIn || tr == Trouble.human || tr == Trouble.byHand)) Btn('Open in Alcove\'s browser', icon: Icons.public, onTap: () => openBrowser(i.url, why: tr.next)),
          Btn('Open the live page', icon: Icons.open_in_new, onTap: () => openOutside(i.url)),
        ]);
      },
    );
  }
}

List<Widget> itemActions(BuildContext context, Item i, {bool few = false}) => [
  if (i.behind && i.onThisDevice || (isPhone && i.onThisDevice && SyncClient.I.paired && Store.I.db.kv('sent:${i.uid}') != i.here)) Tooltip(message: isPhone ? 'Not on the PC yet' : 'A newer copy is on the phone', child: Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: Icon(Icons.sync_problem, size: 17, color: lk.warn))),
  if (!few) IconBtn(i.fav ? Icons.star : Icons.star_outline, tip: i.fav ? 'Not a favourite (V)' : 'Favourite (V)', on: i.fav, onTap: () => Store.I.toggleFav(i)),
  if (!isPhone) IconBtn(i.read ? Icons.check_circle : Icons.check_circle_outline, tip: i.read ? 'Mark unread' : 'Mark read', on: i.read, onTap: () => Store.I.setRead(i, !i.read)),
  if (!few) IconBtn(Icons.text_fields, tip: 'Text size and font (A)', onTap: () => textPanel(context)),
  if (!few) PageButton(i.url),
  if (!isPhone) IconBtn(Icons.open_in_new, tip: 'Open in your own browser (O)', onTap: () => openOutside(i.url)),
  Builder(builder: (c) => IconBtn(Icons.more_vert, tip: 'More', onTap: () => itemMenu(c, i))),
];

class _DeadBar extends StatelessWidget {
  const _DeadBar(this.i);
  final Item i;
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity, color: tk.panel, padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
    child: Text(i.meta['archive'] != null ? 'Gone from the site. This is the Internet Archive\'s copy.' : 'This page isn\'t on the site any more. ${i.isSaved ? 'Your copy is all that\'s needed.' : ''}', style: ts(c: tk.sec)),
  );
}

/// Text size, font and width, changed while reading.
Future<void> textPanel(BuildContext c) => showDialog<void>(
  context: c,
  barrierColor: Colors.black26,
  builder: (x) => ListenableBuilder(
    listenable: Look.I,
    builder: (_, _) => AppDialog(title: 'Reading', width: 480, body: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: readingSettings())), actions: [Btn.main('Done', onTap: () => Navigator.pop(x))]),
  ),
);

List<Widget> readingSettings() => [
  SetRow('Text size', child: Stepper1(value: lk.readSize, min: 13, max: 32, step: 1, onChange: (v) => lk.change(() => lk.readSize = v))),
  SetRow('Font', child: Pick(value: lk.readFont, items: {for (final f in readingFonts) f: f}, onChange: (v) => lk.change(() => lk.readFont = v))),
  SetRow('Line spacing', child: Stepper1(value: lk.readLine, min: 1.2, max: 2.2, step: 0.1, onChange: (v) => lk.change(() => lk.readLine = double.parse(v.toStringAsFixed(1))))),
  if (!isPhone) SetRow('Column width', child: Stepper1(value: lk.readWidth, min: 520, max: 1600, step: 40, onChange: (v) => lk.change(() => lk.readWidth = v))),
];

double sidePad(double w) => w > lk.readWidth + 64 ? (w - lk.readWidth) / 2 : (w < 640 ? 18 : 32);

/// Remembers how far down you got.
class _Placed extends StatefulWidget {
  const _Placed({required this.i, required this.builder});
  final Item i;
  final Widget Function(ScrollController c) builder;
  @override
  State<_Placed> createState() => _PlacedState();
}

class _PlacedState extends State<_Placed> {
  final SmoothScroll c = SmoothScroll();
  Timer? t;
  @override
  void initState() {
    super.initState();
    c.addListener(_moved);
    final at = widget.i.progress;
    if (at > 0.01 && at < 0.98) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        await Future<void>.delayed(const Duration(milliseconds: 60));
        if (mounted && c.hasClients) c.jumpTo(c.position.maxScrollExtent * at);
      });
    }
  }

  void _moved() {
    t?.cancel();
    t = Timer(const Duration(milliseconds: 500), _keep);
  }

  void _keep() {
    if (!c.hasClients || c.position.maxScrollExtent < 40) return;
    final at = (c.offset / c.position.maxScrollExtent).clamp(0.0, 1.0);
    final now = Store.I.item(widget.i.uid);
    if (now == null) return;
    Store.I.setPlace(now.uid, {...now.place, 'at': double.parse(at.toStringAsFixed(4))});
    if (at > 0.96 && !now.read) Store.I.set(now.uid, {'read': 1}, quiet: true);
  }

  @override
  void dispose() {
    t?.cancel();
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _ReadKeys(c: c, child: Scrollbar(controller: c, child: widget.builder(c)));
}

/// Page Up and Down, Space, arrows, Home and End.
class _ReadKeys extends StatelessWidget {
  const _ReadKeys({required this.c, required this.child});
  final ScrollController c;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    void by(double k) {
      if (!c.hasClients) return;
      final p = c.position;
      c.animateTo((p.pixels + p.viewportDimension * k).clamp(p.minScrollExtent, p.maxScrollExtent), duration: const Duration(milliseconds: 160), curve: Curves.easeOut);
    }

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.pageDown): () => by(0.9),
        const SingleActivator(LogicalKeyboardKey.pageUp): () => by(-0.9),
        const SingleActivator(LogicalKeyboardKey.space): () => by(0.9),
        const SingleActivator(LogicalKeyboardKey.space, shift: true): () => by(-0.9),
        const SingleActivator(LogicalKeyboardKey.arrowDown): () => by(0.12),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () => by(-0.12),
        const SingleActivator(LogicalKeyboardKey.home): () => c.jumpTo(c.position.minScrollExtent),
        const SingleActivator(LogicalKeyboardKey.end): () => c.jumpTo(c.position.maxScrollExtent),
      },
      child: Focus(autofocus: true, child: child),
    );
  }
}

Widget _meta(Item i) {
  final by = [if (i.byline.isNotEmpty) i.byline, i.meta['siteName'] as String? ?? i.site, if (i.published != null) shortDate(i.published!), if (i.minutes > 0) '${i.minutes} min'];
  return Text(by.join('  ·  '), style: ts(c: tk.sec));
}

class _NoteBox extends StatelessWidget {
  const _NoteBox(this.i);
  final Item i;
  @override
  Widget build(BuildContext context) => i.note.isEmpty && i.tags.isEmpty
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(top: 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (i.tags.isNotEmpty) Wrap(spacing: 6, runSpacing: 6, children: [for (final t in i.tags) Chip1(t, onTap: () { Nav.I.query..clear()..tags[t] = true; Nav.I.go(PageId.library); })]),
            if (i.note.isNotEmpty) Container(width: double.infinity, margin: const EdgeInsets.only(top: 10), padding: const EdgeInsets.all(12), decoration: BoxDecoration(border: Border.all(color: tk.line2)), child: Text(i.note, style: hs(17, italic: true, w: FontWeight.w400, h: 1.4))),
          ]),
        );
}

bool opensWithPicture(String html) {
  final at = html.indexOf('<img');
  return at >= 0 && textOf(html.substring(0, at)).length < 400;
}

class ArticleView extends StatelessWidget {
  const ArticleView(this.i, {super.key, this.mark = const []});
  final Item i;
  final List<String> mark;
  @override
  Widget build(BuildContext context) {
    final f = Store.I.files(i), body = f.readingBody();
    final cover = f.local(i.thumb), note = i.meta['note'] as String?;
    // The page's main picture leads, unless the text already opens with one.
    final lead = cover != null && !body.contains(cover) && !opensWithPicture(body);
    return ListenableBuilder(
      listenable: Look.I,
      builder: (_, _) => LayoutBuilder(
        builder: (_, b) => _Placed(
          i: i,
          builder: (c) => SelectionArea(
            child: SingleChildScrollView(
              controller: c,
              padding: EdgeInsets.fromLTRB(sidePad(b.maxWidth), isPhone ? 20 : 40, sidePad(b.maxWidth), 90),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(i.heading, style: hs(b.maxWidth < 600 ? 31 : 42, h: 1.08)),
                const SizedBox(height: 12),
                _meta(i),
                if (note != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(note, style: ts(c: lk.warn))),
                _NoteBox(i),
                const Padding(padding: EdgeInsets.symmetric(vertical: 18), child: Rule(double_: true)),
                if (lead) Padding(padding: const EdgeInsets.only(bottom: 20), child: ConstrainedBox(constraints: const BoxConstraints(maxHeight: 460), child: Image.file(f.file(cover), fit: BoxFit.contain, alignment: Alignment.centerLeft, errorBuilder: (_, _, _) => const SizedBox.shrink()))),
                body.trim().isEmpty ? Text('There was no article text to pick out. The full page has everything.', style: ts(c: tk.sec)) : HtmlView(body, files: f, style: readStyle(), mark: mark, onLink: followLink, onLinkMenu: (u, o) => linkMenu(context, u, o)),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class FileView extends StatelessWidget {
  const FileView(this.i, {super.key});
  final Item i;
  @override
  Widget build(BuildContext context) {
    final f = Store.I.files(i).file('${i.meta['file']}'), pic = '${i.meta['type']}'.startsWith('image/');
    if (pic) return InteractiveViewer(maxScale: 8, child: Center(child: Image.file(f, fit: BoxFit.contain, errorBuilder: (_, _, _) => const Empty('This picture can\'t be shown here'))));
    return Empty(i.heading, body: '${humanSize(i.bytesHere)} · ${i.meta['type']}', actions: [Btn.main('Open it', icon: Icons.open_in_new, onTap: () => openOutside(f.uri.toString())), if (!isPhone) Btn('Show its folder', onTap: () => showInFolder(f.path))]);
  }
}

class VideoView extends StatelessWidget {
  const VideoView(this.i, {super.key});
  final Item i;
  @override
  Widget build(BuildContext context) {
    final f = Store.I.files(i);
    Map v = const {};
    try {
      v = jsonDecode(f.file('video.json').readAsStringSync()) as Map;
    } catch (_) {}
    final s = (v['seconds'] as num?)?.toInt() ?? 0, st = v['stats'] as Map? ?? const {};
    final len = s == 0 ? '' : '${s >= 3600 ? '${s ~/ 3600}:' : ''}${s >= 3600 ? (s % 3600 ~/ 60).toString().padLeft(2, '0') : s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
    final tall = ((v['h'] as num?) ?? 0) > ((v['w'] as num?) ?? 1);
    return ListenableBuilder(
      listenable: Look.I,
      builder: (_, _) => LayoutBuilder(
        builder: (_, b) => _Placed(
          i: i,
          builder: (c) => SelectionArea(
            child: SingleChildScrollView(
              controller: c,
              padding: EdgeInsets.fromLTRB(sidePad(b.maxWidth), isPhone ? 16 : 36, sidePad(b.maxWidth), 90),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Hover(
                  onTap: () => openOutside(i.url),
                  builder: (h) => ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: tall ? 340 : double.infinity),
                    child: AspectRatio(
                      aspectRatio: tall ? 9 / 14 : 16 / 9,
                      child: Stack(fit: StackFit.expand, children: [
                        Pic(i.thumb, files: f, align: Alignment.center),
                        Center(child: Container(width: 62, height: 62, decoration: BoxDecoration(color: h ? lk.acc : Colors.black.withValues(alpha: 0.7), shape: BoxShape.circle), child: Icon(Icons.play_arrow, size: 36, color: h ? lk.onAcc : Colors.white))),
                        if (len.isNotEmpty) Positioned(right: 8, bottom: 8, child: Container(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2), color: Colors.black.withValues(alpha: 0.78), child: Text(len, style: ts(c: Colors.white, w: FontWeight.w600, tab: true)))),
                      ]),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Text(i.heading, style: hs(b.maxWidth < 600 ? 26 : 34)),
                const SizedBox(height: 10),
                Text([if (i.byline.isNotEmpty) i.byline, if (i.published != null) shortDate(i.published!), if (st['views'] is num && st['views'] != 0) '${big(st['views'] as num)} views', if (st['likes'] is num && st['likes'] != 0) '${big(st['likes'] as num)} likes'].join('  ·  '), style: ts(c: tk.sec)),
                _NoteBox(i),
                const Padding(padding: EdgeInsets.symmetric(vertical: 16), child: Rule(double_: true)),
                if ('${v['text'] ?? ''}'.trim().isNotEmpty) LinkText('${v['text']}', style: readStyle(0.92)),
                if (v['short'] == true) Text('YouTube only gave the title, channel and picture this time.', style: ts(c: tk.faint)),
                for (final u in v['images'] as List? ?? const []) if (f.local('$u') != null) Padding(padding: const EdgeInsets.only(top: 14), child: Image.file(f.file(f.local('$u')!))),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// Plain text with its addresses, @names and #tags made pressable.
class LinkText extends StatefulWidget {
  const LinkText(this.text, {super.key, required this.style, this.network = ''});
  final String text, network;
  final TextStyle style;
  @override
  State<LinkText> createState() => _LinkTextState();
}

class _LinkTextState extends State<LinkText> {
  @override
  Widget build(BuildContext context) {
    String e(String s) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');
    final html = e(widget.text).replaceAllMapped(RegExp(r'https?://[^\s<]+|(?<![\w@/])@(\w[\w.]{1,30})|(?<![\w&])#(\p{L}[\p{L}\p{N}_]{1,60})', unicode: true), (m) {
      final t = m[0]!;
      if (t.startsWith('http')) {
        final u = t.replaceFirst(RegExp(r'[).,]+$'), '');
        return '<a href="$u">${u.replaceFirst(RegExp(r'^https?://(www\.)?'), '')}</a>${t.substring(u.length)}';
      }
      final base = switch (widget.network) { 'x' => ('https://x.com/', 'https://x.com/hashtag/'), 'instagram' => ('https://www.instagram.com/', 'https://www.instagram.com/explore/tags/'), _ => null };
      if (base == null) return t;
      return '<a href="${m[1] != null ? base.$1 + m[1]! : base.$2 + m[2]!}">$t</a>';
    }).replaceAll('\n', '<br>');
    return HtmlView('<p>$html</p>', style: widget.style, onLink: followLink, onLinkMenu: (u, o) => linkMenu(context, u, o));
  }
}

/* ---- a post on X or Instagram, drawn like one ---- */

class PostView extends StatefulWidget {
  const PostView(this.i, {super.key});
  final Item i;
  @override
  State<PostView> createState() => _PostViewState();
}

class _PostViewState extends State<PostView> {
  Map<String, dynamic>? d;
  String busy = '';
  final Stopwatch clock = Stopwatch();
  Timer? tick;
  late final ItemFiles f = Store.I.files(widget.i);
  @override
  void initState() {
    super.initState();
    d = Saver.readPost(f);
  }

  @override
  void dispose() {
    tick?.cancel();
    super.dispose();
  }

  Future<void> more() async {
    clock
      ..reset()
      ..start();
    tick = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
    setState(() => busy = 'Opening the post');
    try {
      final n = await Saver.I.moreReplies(widget.i, (s) => mounted ? setState(() => busy = s) : null);
      toast(n == 0 ? 'There are no more replies to load${widget.i.network == 'x' ? '. X shows more to people who are signed in' : ''}.' : '${plural(n, 'reply', 'replies')} added');
    } on SaveTrouble catch (e) {
      toast('$e. ${e.kind.next}', bad: true, action: e.kind == Trouble.signIn || e.kind == Trouble.human ? 'Open' : '', onAction: () => openBrowser(widget.i.url, why: e.kind.next));
    } catch (e) {
      toast('More replies couldn\'t be loaded: $e', bad: true);
    } finally {
      tick?.cancel();
      if (mounted) setState(() { busy = ''; d = Saver.readPost(f); });
    }
  }

  @override
  Widget build(BuildContext context) {
    final x = d;
    if (x == null) return const Empty('The post couldn\'t be read', body: 'Its files may have been moved. Save it again from the menu.');
    final replies = (x['replies'] as List? ?? const []).cast<Map>(), before = (x['before'] as List? ?? const []).cast<Map>();
    final net = '${x['network']}';
    return ListenableBuilder(
      listenable: Look.I,
      builder: (_, _) => LayoutBuilder(
        builder: (_, b) {
          final side = b.maxWidth > 660 ? (b.maxWidth - 620) / 2 : 14.0;
          return _Placed(
            i: widget.i,
            builder: (c) => SelectionArea(
              child: ListView(
                controller: c,
                padding: EdgeInsets.fromLTRB(side, 10, side, 90),
                children: [
                  for (final p in before) PostCard(p, f, net, thread: true),
                  PostCard((x['post'] as Map), f, net, main: true),
                  _NoteBox(widget.i),
                  Padding(
                    padding: const EdgeInsets.only(top: 18, bottom: 4),
                    child: Row(children: [Expanded(child: Text(replies.isEmpty ? 'No ${net == 'instagram' ? 'comments' : 'replies'} saved' : plural(replies.length, net == 'instagram' ? 'comment' : 'reply', net == 'instagram' ? 'comments' : 'replies'), style: hs(20)))]),
                  ),
                  const Rule(double_: true),
                  for (final p in replies) PostCard(p, f, net),
                  const SizedBox(height: 16),
                  if (busy.isNotEmpty) ProgressBlock(fraction: null, detail: busy, elapsed: clock.elapsed) else if (PageBrowser.works && Settings.I.replies) Center(child: Btn('Load more ${net == 'instagram' ? 'comments' : 'replies'}', icon: Icons.expand_more, onTap: more)),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class PostCard extends StatelessWidget {
  const PostCard(this.p, this.f, this.net, {super.key, this.main = false, this.thread = false, this.quoted = false});
  final Map p;
  final ItemFiles f;
  final String net;
  final bool main, thread, quoted;

  String get _when {
    final t = DateTime.tryParse('${p['date'] ?? ''}')?.toLocal();
    if (t == null) return '';
    return main ? '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')} · ${t.day} ${months[t.month - 1]} ${t.year}' : shortDate(t);
  }

  @override
  Widget build(BuildContext context) {
    final name = '${p['name'] ?? ''}', handle = '${p['handle'] ?? ''}', text = '${p['text'] ?? ''}', st = p['stats'] as Map? ?? const {};
    final size = main ? 1.12 : 0.88;
    final avatar = ClipOval(child: SizedBox(width: main ? 48 : (quoted ? 22 : 40), height: main ? 48 : (quoted ? 22 : 40), child: Pic('${p['avatar'] ?? ''}', files: f, online: false, fallback: ColoredBox(color: tk.raised2, child: Center(child: Text(name.isEmpty ? '?' : name.characters.first.toUpperCase(), style: ts(w: FontWeight.w700, size: quoted ? 11 : null)))))));
    final who = Text.rich(TextSpan(children: [
      TextSpan(text: name, style: ts(w: FontWeight.w700, size: main ? lk.uiSize + 2 : null)),
      TextSpan(text: main ? '\n@$handle' : '  @$handle${_when.isEmpty ? '' : ' · $_when'}', style: ts(c: tk.faint)),
    ]), maxLines: 2, overflow: TextOverflow.ellipsis);
    final body = <Widget>[
      if (text.isNotEmpty) Padding(padding: EdgeInsets.only(top: main ? 12 : 3), child: LinkText(text, network: net, style: TextStyle(fontFamily: 'Inter', fontSize: lk.readSize * size * 0.94, height: 1.45, color: tk.text))),
      if ((p['media'] as List? ?? const []).isNotEmpty) Padding(padding: const EdgeInsets.only(top: 10), child: _Media((p['media'] as List).cast<Map>(), f, '${p['url'] ?? ''}')),
      if (p['quote'] is Map) Hover(onTap: () => followLink('${(p['quote'] as Map)['url']}'), builder: (h) => Container(margin: const EdgeInsets.only(top: 10), padding: const EdgeInsets.fromLTRB(12, 10, 12, 12), decoration: BoxDecoration(border: Border.all(color: h ? tk.sec : tk.line2), borderRadius: BorderRadius.circular(10)), child: PostCard(p['quote'] as Map, f, net, quoted: true))),
      if (main)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Text([_when, for (final (k, l) in const [('replies', 'replies'), ('reposts', 'reposts'), ('likes', 'likes'), ('views', 'views')]) if (st[k] != null && '${st[k]}' != '0' && '${st[k]}'.isNotEmpty) '${st[k] is num ? big(st[k] as num) : st[k]} $l'].where((s) => s.isNotEmpty).join('  ·  '), style: ts(c: tk.faint, tab: true)),
        )
      else if (!quoted && st['likes'] is num && st['likes'] != 0)
        Padding(padding: const EdgeInsets.only(top: 6), child: Row(children: [Icon(Icons.favorite_border, size: 14, color: tk.faint), const SizedBox(width: 5), Text(big(st['likes'] as num), style: ts(size: lk.uiSize - 1.5, c: tk.faint, tab: true)), if (st['replies'] is num && st['replies'] != 0) ...[const SizedBox(width: 16), Icon(Icons.chat_bubble_outline, size: 13, color: tk.faint), const SizedBox(width: 5), Text(big(st['replies'] as num), style: ts(size: lk.uiSize - 1.5, c: tk.faint, tab: true))]])),
    ];
    if (quoted) return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Row(children: [avatar, const SizedBox(width: 8), Expanded(child: who)]), ...body]);
    if (main) return Padding(padding: const EdgeInsets.only(top: 14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Row(children: [avatar, const SizedBox(width: 12), Expanded(child: who)]), ...body]));
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 13),
      decoration: BoxDecoration(border: thread ? null : Border(bottom: BorderSide(color: tk.line))),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [avatar, const SizedBox(width: 11), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [who, ...body]))]),
    );
  }
}

class _Media extends StatelessWidget {
  const _Media(this.media, this.f, this.url);
  final List<Map> media;
  final ItemFiles f;
  final String url;
  @override
  Widget build(BuildContext context) {
    final files = <(File, bool)>[for (final m in media) if (f.local(Saver.mediaUrl(m)) case final String l) (f.file(l), m['type'] != 'photo')];
    if (files.isEmpty) return Chip1('${plural(media.length, 'picture')} not on this device', icon: Icons.image_outlined, onTap: () => openOutside(url));
    final pics = [for (final (x, v) in files) if (!v) (x, '')];
    Widget one(int k, {BoxFit fit = BoxFit.cover}) {
      final (x, v) = files[k];
      return Hover(
        onTap: () => v ? openOutside(url) : showPictures(context, pics, files.take(k).where((e) => !e.$2).length),
        builder: (_) => Stack(fit: fit == BoxFit.cover ? StackFit.expand : StackFit.loose, alignment: Alignment.center, children: [
          Image.file(x, fit: fit, alignment: const Alignment(0, -0.3), cacheWidth: 1300, errorBuilder: (_, _, _) => const NoPic('', 'file')),
          if (v) Center(child: Container(width: 54, height: 54, decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.7), shape: BoxShape.circle), child: const Icon(Icons.play_arrow, color: Colors.white, size: 32))),
        ]),
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: files.length == 1
          ? ConstrainedBox(constraints: const BoxConstraints(maxHeight: 620), child: one(0, fit: BoxFit.contain))
          : files.length == 2 || files.length == 4
          ? GridView.count(shrinkWrap: true, physics: const NeverScrollableScrollPhysics(), crossAxisCount: 2, mainAxisSpacing: 3, crossAxisSpacing: 3, childAspectRatio: files.length == 2 ? 0.8 : 1, children: [for (var k = 0; k < files.length; k++) one(k)])
          : GridView.count(shrinkWrap: true, physics: const NeverScrollableScrollPhysics(), crossAxisCount: 3, mainAxisSpacing: 3, crossAxisSpacing: 3, childAspectRatio: 0.8, children: [for (var k = 0; k < files.length; k++) one(k)]),
    );
  }
}

/* ---- threads ---- */

class ThreadView extends StatefulWidget {
  const ThreadView(this.i, {super.key, this.post = '', this.mark = const [], this.beside = false});
  final Item i;
  final String post;
  final List<String> mark;
  final bool beside;
  @override
  State<ThreadView> createState() => _ThreadViewState();
}

class _ThreadViewState extends State<ThreadView> {
  static const chunk = 60;
  late final ItemFiles f = Store.I.files(widget.i);
  bool op = false;
  int total = 0, anchor = 0, top = 0;
  double lead = 0;
  final Map<int, List<Map<String, dynamic>>> chunks = {};
  final Map<int, GlobalKey> keys = {};
  SmoothScroll c = SmoothScroll();
  Key view = UniqueKey();
  final GlobalKey centre = GlobalKey();
  Timer? keep;
  List<String> mark = [];
  List<Hit>? hits;
  int hitAt = 0;
  bool finding = false;
  final TextEditingController find = TextEditingController();
  final FocusNode findFocus = FocusNode();
  double? dragging;
  String lit = '';

  Item get i => widget.i;

  @override
  void initState() {
    super.initState();
    mark = widget.mark;
    _count();
    final want = widget.post.isNotEmpty ? widget.post : i.place['post'] as String? ?? '';
    if (want.isNotEmpty) {
      anchor = top = Store.I.threads.indexOf(i.uid, want).clamp(0, total == 0 ? 0 : total - 1);
      lit = widget.post;
    }
    c.addListener(_moved);
    if (i.newPosts > 0) WidgetsBinding.instance.addPostFrameCallback((_) => Store.I.setMeta(i.uid, {'new': 0}, quiet: true));
  }

  @override
  void dispose() {
    keep?.cancel();
    c.dispose();
    super.dispose();
  }

  void _count() => total = op ? Store.I.db.raw.select('SELECT COUNT(*) c FROM posts WHERE item=? AND op=1', [i.uid]).first['c'] as int : Store.I.threads.total(i.uid);

  Map<String, dynamic>? at(int n) {
    final k = n ~/ chunk;
    if (chunks.length > 40) chunks.removeWhere((x, _) => (x - k).abs() > 12);
    final l = chunks[k] ??= Store.I.threads.read(i.uid, from: k * chunk, limit: chunk, opOnly: op);
    final j = n % chunk;
    return j < l.length ? l[j] : null;
  }

  /// Which post is at the top of the screen.
  void _moved() {
    final v = context.findRenderObject() as RenderBox?;
    if (v == null) return;
    int? best;
    var bestY = double.negativeInfinity;
    int? firstBelow;
    var belowY = double.infinity;
    keys.removeWhere((_, k) => k.currentContext == null);
    for (final e in keys.entries) {
      final b = e.value.currentContext?.findRenderObject() as RenderBox?;
      if (b == null || !b.attached) continue;
      final y = b.localToGlobal(Offset.zero, ancestor: v).dy - 70;
      if (y <= 0 && y > bestY) {
        bestY = y;
        best = e.key;
      } else if (y > 0 && y < belowY) {
        belowY = y;
        firstBelow = e.key;
      }
    }
    final n = best ?? firstBelow;
    if (n != null && n != top) setState(() => top = n);
    keep?.cancel();
    keep = Timer(const Duration(milliseconds: 500), _keep);
  }

  void _keep() {
    final p = at(top);
    if (p == null || total == 0) return;
    final end = c.hasClients && c.position.pixels >= c.position.maxScrollExtent - 60;
    final now = Store.I.item(i.uid);
    if (now == null) return;
    Store.I.setPlace(i.uid, {...now.place, 'post': '${p['id']}', 'n': p['n'], 'at': end ? 1.0 : double.parse(((top + 1) / total).toStringAsFixed(4))});
    if (end && !now.read) Store.I.set(i.uid, {'read': 1}, quiet: true);
  }

  void jump(int n, {String light = ''}) {
    if (total == 0) return;
    final old = c;
    setState(() {
      anchor = top = n.clamp(0, total - 1);
      lit = light;
      keys.clear();
      view = UniqueKey();
      c = SmoothScroll()..addListener(_moved);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    keep?.cancel();
    keep = Timer(const Duration(milliseconds: 500), _keep);
  }

  void toPost(String id) {
    if (op && Store.I.db.raw.select('SELECT op FROM posts WHERE item=? AND id=?', [i.uid, id]).firstOrNull?['op'] != 1) _setOp(false);
    if (Store.I.db.raw.select('SELECT 1 FROM posts WHERE item=? AND id=?', [i.uid, id]).isEmpty) return toast('That post isn\'t in the saved part of the thread.');
    jump(Store.I.threads.indexOf(i.uid, id, opOnly: op), light: id);
  }

  void _setOp(bool v) {
    final p = at(top);
    op = v;
    chunks.clear();
    _count();
    jump(p == null ? 0 : Store.I.threads.indexOf(i.uid, '${p['id']}', opOnly: v));
  }

  void _find(String s) {
    setState(() {
      mark = [for (final m in RegExp(r'"([^"]+)"|(\S+)').allMatches(s)) m[1] ?? m[2]!];
      hits = Store.I.search(s, limit: 2000, inItem: i.uid)..sort((a, b) => int.parse(a.post.isEmpty ? '0' : a.post).compareTo(int.parse(b.post.isEmpty ? '0' : b.post)));
      hitAt = 0;
    });
    if (hits!.isNotEmpty) toPost(hits!.first.post);
  }

  void _hit(int d) {
    final h = hits;
    if (h == null || h.isEmpty) return;
    hitAt = (hitAt + d) % h.length;
    toPost(h[hitAt].post);
  }

  Future<void> _goTo() async {
    final pages = i.pages;
    final t = await ask(context, 'Go to', body: 'A post number such as 1200, or a page such as p48${pages > 0 ? ' (there are ${count(pages)} pages)' : ''}.', hint: '1200 or p48', yes: 'Go');
    if (t == null) return;
    final n = int.tryParse(t.replaceAll(RegExp(r'\D'), ''));
    if (n == null) return;
    final page = t.toLowerCase().startsWith('p');
    final r = Store.I.db.raw.select('SELECT id FROM posts WHERE item=? AND ${page ? 'page>=?' : 'n>=?'} ORDER BY ord LIMIT 1', [i.uid, n]).firstOrNull;
    r == null ? jump(total - 1) : toPost('${r['id']}');
  }

  @override
  Widget build(BuildContext context) {
    final p = total == 0 ? null : at(top);
    final num = (p?['n'] as int?) ?? 0;
    final where = p == null ? '' : '${num > 0 ? 'Post ${count(num)}' : 'Post ${count(top + 1)}'} of ${count(i.posts > total ? i.posts : (op ? total : (i.posts == 0 ? total : i.posts)))}${(p['page'] as int? ?? 0) > 0 ? ' · page ${count(p['page'] as int)}' : ''}';
    return ListenableBuilder(
      listenable: Look.I,
      builder: (_, _) => CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyG): _goTo,
          const SingleActivator(LogicalKeyboardKey.keyF, control: true): () => setState(() { finding = true; WidgetsBinding.instance.addPostFrameCallback((_) => findFocus.requestFocus()); }),
          const SingleActivator(LogicalKeyboardKey.home): () => jump(0),
          const SingleActivator(LogicalKeyboardKey.end): () => jump(total - 1),
        },
        child: Column(
          children: [
            ReadBar(
              beside: widget.beside,
              left: Hover(onTap: _goTo, builder: (h) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(i.heading, style: ts(w: FontWeight.w600), maxLines: 1, overflow: TextOverflow.ellipsis), Text(where, style: ts(size: lk.uiSize - 1.5, c: h ? tk.text : tk.faint, tab: true), maxLines: 1, overflow: TextOverflow.ellipsis)])),
              actions: [
                IconBtn(Icons.search, tip: 'Search in this thread (Ctrl+F)', on: finding, onTap: () => setState(() { finding = !finding; if (!finding) { hits = null; mark = []; } else { WidgetsBinding.instance.addPostFrameCallback((_) => findFocus.requestFocus()); } })),
                IconBtn(op ? Icons.person : Icons.person_outline, tip: op ? 'Everyone\'s posts' : 'Only ${i.byline.isEmpty ? 'the original poster' : i.byline}\'s posts', on: op, onTap: () => _setOp(!op)),
                ...itemActions(context, i, few: isPhone && MediaQuery.sizeOf(context).width < 640),
              ],
              under: !finding
                  ? null
                  : Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                      child: Row(children: [
                        Expanded(child: Field(controller: find, focus: findFocus, hint: 'Search in this thread', icon: Icons.search, onSubmit: _find)),
                        const SizedBox(width: 10),
                        if (hits != null) Text(hits!.isEmpty ? 'Nothing found' : '${count(hitAt + 1)} of ${count(hits!.length)}', style: ts(c: tk.sec, tab: true)),
                        IconBtn(Icons.keyboard_arrow_up, tip: 'Previous', onTap: () => _hit(-1)),
                        IconBtn(Icons.keyboard_arrow_down, tip: 'Next', onTap: () => _hit(1)),
                      ]),
                    ),
            ),
            if (i.meta['partial'] == true) Container(width: double.infinity, color: tk.panel, padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7), child: Text('Not all of this thread is saved yet. What\'s here is ready to read.', style: ts(c: tk.sec))),
            Expanded(
              child: LayoutBuilder(
                builder: (_, b) {
                  final side = b.maxWidth > lk.readWidth + 120 ? (b.maxWidth - lk.readWidth - 40) / 2 : (b.maxWidth < 640 ? 14.0 : 34.0);
                  if (total == 0) return const Empty('No posts here yet');
                  return Stack(children: [
                    _ReadKeys(
                      c: c,
                      child: SelectionArea(
                        child: CustomScrollView(
                          key: view, controller: c, center: centre, scrollCacheExtent: const ScrollCacheExtent.pixels(900),
                          slivers: [
                            SliverPadding(padding: EdgeInsets.fromLTRB(side, 0, side + (b.maxWidth < 640 ? 6 : 20), 0), sliver: SliverList.builder(itemCount: anchor, itemBuilder: (_, k) => _post(anchor - 1 - k))),
                            SliverPadding(key: centre, padding: EdgeInsets.fromLTRB(side, 0, side + (b.maxWidth < 640 ? 6 : 20), 0), sliver: SliverList.builder(itemCount: total - anchor, itemBuilder: (_, k) => _post(anchor + k))),
                            SliverToBoxAdapter(child: _end()),
                          ],
                        ),
                      ),
                    ),
                    Positioned(right: 0, top: 0, bottom: 0, width: 26, child: _rail(b.maxHeight)),
                    if (dragging != null) Positioned(right: 34, top: (dragging! * (b.maxHeight - 60)).clamp(6, b.maxHeight - 60), child: _bubble()),
                  ]);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _bubble() {
    final n = (dragging! * (total - 1)).round(), p = at(n);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7), decoration: BoxDecoration(color: tk.raised2, borderRadius: radius, border: Border.all(color: tk.line2)),
      child: Text('Post ${count((p?['n'] as int?) == 0 ? n + 1 : p?['n'] as int? ?? n + 1)}${p?['date'] == null ? '' : '\n${shortDate(DateTime.fromMillisecondsSinceEpoch(p!['date'] as int))}'}', style: ts(w: FontWeight.w600, tab: true)),
    );
  }

  /// The strip down the side: drag it to anywhere in the thread, however long.
  Widget _rail(double h) {
    double y(Offset o) => ((o.dy - 14) / (h - 28)).clamp(0, 1);
    final at = dragging ?? (total < 2 ? 0.0 : top / (total - 1));
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragStart: (d) => setState(() => dragging = y(d.localPosition)),
      onVerticalDragUpdate: (d) => setState(() => dragging = y(d.localPosition)),
      onVerticalDragEnd: (_) {
        final n = (dragging! * (total - 1)).round();
        dragging = null;
        jump(n);
      },
      onTapUp: (d) => jump((y(d.localPosition) * (total - 1)).round()),
      child: Stack(children: [
        Positioned(right: 11, top: 12, bottom: 12, child: Container(width: 1, color: tk.line2)),
        Positioned(right: 6, top: 8 + at * (h - 48), child: Container(width: 11, height: 32, decoration: BoxDecoration(color: dragging != null ? lk.acc : tk.sec, borderRadius: BorderRadius.circular(5)))),
      ]),
    );
  }

  Widget _end() => Padding(
    padding: const EdgeInsets.symmetric(vertical: 34, horizontal: 20),
    child: Column(children: [
      Text(i.meta['locked'] == true ? 'The end. This thread is locked.' : 'That\'s everything saved${i.meta['checked'] == null ? '' : ', as of ${ago(DateTime.fromMillisecondsSinceEpoch(i.meta['checked'] as int? ?? nowMs()))}'}', style: hs(19, italic: true, c: tk.sec, w: FontWeight.w400), textAlign: TextAlign.center),
      const SizedBox(height: 14),
      if (PageBrowser.works && i.meta['locked'] != true) Btn('Get new replies', icon: Icons.refresh, onTap: () => getNew(i)),
    ]),
  );

  Widget _post(int n) {
    final p = at(n);
    if (p == null) return const SizedBox(height: 60);
    final id = '${p['id']}';
    final post = _ThreadPost(p, i, f, key: keys[n] ??= GlobalKey(), mark: mark, lit: lit == id, onPost: toPost);
    if (id != '${i.meta['firstNew']}' || n == 0) return post;
    return Column(children: [Padding(padding: const EdgeInsets.symmetric(vertical: 12), child: Row(children: [Expanded(child: Container(height: 1, color: lk.acc)), Padding(padding: const EdgeInsets.symmetric(horizontal: 14), child: Text('New since last time', style: ts(c: lk.acc, w: FontWeight.w600))), Expanded(child: Container(height: 1, color: lk.acc))])), post]);
  }
}

class _ThreadPost extends StatefulWidget {
  const _ThreadPost(this.p, this.i, this.f, {super.key, required this.mark, required this.lit, required this.onPost});
  final Map<String, dynamic> p;
  final Item i;
  final ItemFiles f;
  final List<String> mark;
  final bool lit;
  final void Function(String) onPost;
  @override
  State<_ThreadPost> createState() => _ThreadPostState();
}

class _ThreadPostState extends State<_ThreadPost> {
  bool old = false;
  @override
  Widget build(BuildContext context) {
    final p = widget.p, author = '${p['author'] ?? ''}', d = p['date'] == null ? null : DateTime.fromMillisecondsSinceEpoch(p['date'] as int);
    final was = '${p['old'] ?? ''}'.isEmpty ? const [] : jsonDecode(p['old'] as String) as List;
    String two(int n) => n.toString().padLeft(2, '0');
    final small = isPhone && MediaQuery.sizeOf(context).width < 640;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 18),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: tk.line), left: widget.lit ? BorderSide(color: lk.acc, width: 2) : BorderSide.none),
      ),
      child: Padding(
        padding: EdgeInsets.only(left: widget.lit ? 12 : 0),
        child: Opacity(
          opacity: p['gone'] == 1 ? 0.72 : 1,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              ClipRRect(borderRadius: radius, child: SizedBox(width: 34, height: 34, child: Pic('${p['avatar'] ?? ''}', files: widget.f, online: false, fallback: ColoredBox(color: tk.raised2, child: Center(child: Text(author.isEmpty ? '?' : author.characters.first.toUpperCase(), style: hs(17))))))),
              const SizedBox(width: 11),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text.rich(TextSpan(children: [TextSpan(text: author, style: ts(w: FontWeight.w700)), if (p['op'] == 1) TextSpan(text: '   Original poster', style: ts(size: lk.uiSize - 2, c: lk.acc, w: FontWeight.w600))]), maxLines: 1, overflow: TextOverflow.ellipsis),
                  if (d != null) Text('${shortDate(d)}${d.year == DateTime.now().year ? ' ${d.year}' : ''}, ${two(d.hour)}:${two(d.minute)}${p['edited'] != null ? ' · edited' : ''}', style: ts(size: lk.uiSize - 1.5, c: tk.faint, tab: true)),
                ]),
              ),
              if (p['gone'] == 1) Tooltip(message: 'It was deleted on the site after it was saved', child: Chip1(small ? 'Deleted' : 'Deleted on the site', color: tk.sec)),
              if (was.isNotEmpty) Padding(padding: const EdgeInsets.only(left: 6), child: Chip1(old ? 'Now' : 'Before the edit', onTap: () => setState(() => old = !old))),
              const SizedBox(width: 8),
              Hover(
                onTap: () => menu(context, null),
                builder: (h) => Text((p['n'] as int? ?? 0) == 0 ? '…' : '#${count(p['n'] as int)}', style: ts(c: h ? tk.text : tk.faint, tab: true)),
              ),
            ]),
            const SizedBox(height: 11),
            HtmlView(old ? '${(was.last as Map)['html']}' : '${p['html'] ?? ''}', files: widget.f, style: readStyle(0.9), mark: widget.mark, onLink: followLink, onLinkMenu: (u, o) => linkMenu(context, u, o), onPost: widget.onPost),
          ]),
        ),
      ),
    );
  }

  Future<void> menu(BuildContext c, Offset? at) async {
    final p = widget.p, first = '${widget.i.meta['first'] ?? widget.i.url}';
    final url = widget.i.meta['software'] == 'XenForo' ? '${first}post-${p['id']}' : first;
    final r = await menuAt<String>(c, at: at, [
      MenuRow('out', 'Open this post on the site', icon: Icons.open_in_new),
      MenuRow('copy', 'Copy its text', icon: Icons.copy),
      MenuRow('link', 'Copy its address', icon: Icons.link),
    ]);
    switch (r?.v) {
      case 'out':
        openOutside(url);
      case 'copy':
        Clipboard.setData(ClipboardData(text: '${p['author']}: ${textOf('${p['html']}')}'));
        toast('Copied');
      case 'link':
        Clipboard.setData(ClipboardData(text: url));
        toast('Address copied');
    }
  }
}

/* ---- a news story ---- */

class StoryView extends StatefulWidget {
  const StoryView(this.uid, {super.key, this.beside = false});
  final String uid;
  final bool beside;
  @override
  State<StoryView> createState() => _StoryViewState();
}

class _StoryViewState extends State<StoryView> {
  Story? s;
  String html = '', trouble = '', step = '';
  bool busy = false, human = false;
  double at = 0;
  final Stopwatch clock = Stopwatch();
  Timer? tick;
  final SmoothScroll c = SmoothScroll();

  @override
  void initState() {
    super.initState();
    s = Feeds.I.story(widget.uid);
    html = Feeds.I.html(widget.uid);
    if (s == null) return;
    Feeds.I.addListener(_news);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!s!.read) Feeds.I.mark([s!], true);
      if (PageBrowser.works && Feeds.I.wantsFull(s!)) full();
    });
  }

  /// The article came in another way (from the page beside).
  void _news() {
    final n = Feeds.I.story(widget.uid);
    if (!mounted || n == null || !n.full || s!.full) return;
    setState(() {
      s = n;
      html = Feeds.I.html(widget.uid);
      trouble = '';
    });
  }

  @override
  void dispose() {
    Feeds.I.removeListener(_news);
    tick?.cancel();
    c.dispose();
    super.dispose();
  }

  Future<void> full() async {
    if (busy) return;
    clock
      ..reset()
      ..start();
    tick = Timer.periodic(const Duration(seconds: 1), (_) => mounted ? setState(() {}) : null);
    setState(() { busy = true; trouble = ''; human = false; at = 0; step = 'Opening the page'; });
    try {
      final h = await Feeds.I.fetchFull(s!, onStep: (f, what) {
        if (mounted && (f > at || what != step)) setState(() { at = f > at ? f : at; step = what; });
      });
      if (!mounted) return;
      html = h;
      s = Feeds.I.story(widget.uid) ?? s;
      final was = Settings.I.i('articleMs', 3500);
      Settings.I.set('articleMs', ((was * 4 + clock.elapsedMilliseconds) / 5).round());
    } on SaveTrouble catch (e) {
      final site = siteOf(s!.url);
      human = e.kind == Trouble.human;
      trouble = switch (e.kind) {
        Trouble.human => '$site asks if you\'re human before it shows the article. Do its check once in the page beside, and the article comes in here by itself.',
        Trouble.signIn => '$site only shows this to people who are signed in. Sign in on the page beside, and the article comes in here.',
        Trouble.blocked => '$site doesn\'t let Alcove read this page. It may still open beside.',
        Trouble.gone => 'This article isn\'t on $site any more. This is what the feed kept.',
        Trouble.empty => 'There\'s no article text to pick out on this page (it may be a video or a gallery).',
        _ => 'The rest of the article didn\'t arrive: ${e.kind.label.toLowerCase()}.',
      };
    } catch (e) {
      trouble = 'The rest of the article didn\'t arrive: $e';
    } finally {
      tick?.cancel();
      busy = false;
    }
    // (It may have come from the page beside meanwhile.)
    if (Feeds.I.story(widget.uid)?.full ?? false) trouble = '';
    if (mounted) setState(() {});
  }

  bool _hasLead(String image) {
    String k(String u) => u.split('?').first.replaceFirst(RegExp(r'-\d+x\d+(?=\.\w+$)'), '');
    return html.contains(image) || html.replaceAll('&amp;', '&').contains(k(image).replaceFirst(RegExp(r'\.\w+$'), ''));
  }

  @override
  Widget build(BuildContext context) {
    final x = s;
    if (x == null) return const Empty('This story has been cleared', body: 'Stories you don\'t keep are cleared after a while.');
    final kept = Store.I.byUrl(x.url);
    return Column(children: [
      ReadBar(
        beside: widget.beside,
        left: Text(x.feedTitle, style: ts(c: tk.faint), maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconBtn(Icons.text_fields, tip: 'Text size and font (A)', onTap: () => textPanel(context)),
          PageButton(x.url, story: x),
          IconBtn(Icons.open_in_new, tip: 'Open in your own browser (O)', onTap: () => openOutside(x.url)),
          IconBtn(Icons.mark_email_unread_outlined, tip: 'Mark unread', onTap: () { Feeds.I.mark([x], false); toast('Marked unread'); }),
          const SizedBox(width: 4),
          kept != null ? Btn('In the library', icon: Icons.check, onTap: () => Nav.I.open(Reading.item(kept.uid))) : Btn.main('Keep', icon: Icons.bookmark_add_outlined, tip: 'Save it to the library', onTap: () { saveLink(x.url, title: x.title, source: 'news'); setState(() {}); }),
        ],
      ),
      Expanded(
        child: ListenableBuilder(
          listenable: Look.I,
          builder: (_, _) => LayoutBuilder(
            builder: (_, b) {
              final side = sidePad(b.maxWidth);
              return _ReadKeys(
                c: c,
                child: Scrollbar(
                  controller: c,
                  child: SelectionArea(
                    child: SingleChildScrollView(
                      controller: c,
                      padding: EdgeInsets.fromLTRB(side, isPhone ? 20 : 40, side, 90),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Text(x.title, style: hs(b.maxWidth < 600 ? 30 : 40, h: 1.08)),
                        const SizedBox(height: 12),
                        Row(children: [SourceDot(x.feed), Expanded(child: Text([x.feedTitle, if (x.author.isNotEmpty) x.author, ago(x.published)].join('  ·  '), style: ts(c: tk.sec)))]),
                        const Padding(padding: EdgeInsets.symmetric(vertical: 18), child: Rule(double_: true)),
                        if (busy) Padding(
                          padding: const EdgeInsets.only(bottom: 18),
                          child: ProgressBlock(fraction: at, detail: 'Getting the whole article from ${siteOf(x.url)} · $step', elapsed: clock.elapsed, left: Duration(milliseconds: (Settings.I.i('articleMs', 3500) - clock.elapsedMilliseconds).clamp(500, 60000))),
                        ),
                        if (trouble.isNotEmpty)
                          Container(
                            width: double.infinity, margin: const EdgeInsets.only(bottom: 20), padding: const EdgeInsets.fromLTRB(14, 11, 12, 12), decoration: BoxDecoration(color: tk.panel, border: Border.all(color: tk.line2), borderRadius: radius),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(trouble, style: ts(c: tk.sec, h: 1.5)),
                              const SizedBox(height: 9),
                              Wrap(spacing: 8, runSpacing: 6, children: [
                                if (!besideOn || !besideFits(MediaQuery.sizeOf(context).width)) Btn.main(isPhone ? 'Open the page' : 'Open the page beside', dense: true, icon: Icons.vertical_split_outlined, onTap: () => toggleBeside(context, x.url, story: x)),
                                Btn('Try again', dense: true, icon: Icons.refresh, onTap: full),
                              ]),
                            ]),
                          ),
                        if (x.image.isNotEmpty && !_hasLead(x.image) && !opensWithPicture(html)) Padding(padding: const EdgeInsets.only(bottom: 20), child: ConstrainedBox(constraints: const BoxConstraints(maxHeight: 480), child: Pic(x.image, from: x.url, fit: BoxFit.contain, align: Alignment.centerLeft, fallback: const SizedBox.shrink()))),
                        HtmlView(html.isEmpty ? '<p>${x.summary}</p>' : html, online: true, from: x.url, style: readStyle(), onLink: followLink, onLinkMenu: (u, o) => linkMenu(context, u, o)),
                      ]),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    ]);
  }
}
