import 'package:material_ui/material_ui.dart';

import '../core/jobs.dart' show humanSize;
import '../core/model.dart';
import '../core/platform.dart';
import '../core/saver.dart';
import '../core/settings.dart';
import '../core/store.dart';
import '../core/sync.dart';
import 'actions.dart';
import 'nav.dart';
import 'pic.dart';
import 'widgets.dart';

/// Everything kept, as a list or a grid, with filters that combine.
class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key, this.narrow = false});

  /// Beside an open page on the unfolded phone.
  final bool narrow;
  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  final Set<String> ticked = {};
  int last = -1;
  late final SmoothScroll c = SmoothScroll();
  Query get q => Nav.I.query;
  bool get grid => Settings.I.b('grid', false) && !widget.narrow;

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  void redo(void Function() f) => setState(() {
    f();
    if (c.hasClients) c.jumpTo(0);
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([Store.I, Nav.I]),
    builder: (_, _) {
      final l = Store.I.list(q), any = Store.I.itemCount > 0;
      final hits = q.text.trim().length > 1 ? {for (final h in Store.I.search(q.text, limit: 400)) if (h.snippet.isNotEmpty) h.item.uid: h} : const <String, Hit>{};
      final picked = [for (final i in l) if (ticked.contains(i.uid)) i];
      return LayoutBuilder(
        builder: (_, b) {
          final w = b.maxWidth, side = w > 1540 ? (w - 1460) / 2 : (w < 700 ? 14.0 : 40.0), inner = w - side * 2, panel = w > 1080 && Settings.I.b('filters', true) && Nav.I.menu;
          final list = !any
              ? Empty('Nothing kept yet', body: 'Save a page from its address, or go through your bookmarks in the Inbox. ${isPhone ? 'You can also share a page to Alcove from any app.' : ''}', actions: [Btn.main('Save a page', icon: Icons.add, onTap: () => addLinkDialog(context)), Btn('Open the Inbox', onTap: () => Nav.I.go(PageId.inbox))])
              : l.isEmpty
              ? Empty('Nothing matches', actions: [if (q.active) Btn('Clear the filters', onTap: () => redo(q.clear))])
              : Scrollbar(controller: c, child: grid ? _grid(l, side, panel ? inner - 260 : inner) : _list(l, hits, side, w));
          return Column(children: [
            Padding(padding: EdgeInsets.fromLTRB(side, isPhone ? 10 : 22, side, 0), child: _head(l, w, any)),
            Expanded(child: panel && any ? Row(children: [SizedBox(width: 240 + side, child: _Panel(q, redo, side)), Container(width: 1, color: tk.line), Expanded(child: list)]) : list),
            if (picked.isNotEmpty) _bar(picked, side),
          ]);
        },
      );
    },
  );

  Widget _head(List<Item> l, double w, bool any) {
    final wide = w > 760;
    final sort = Row(mainAxisSize: MainAxisSize.min, children: [
      Pick(value: q.sort, items: Query.sorts, label: wide ? 'Sort' : '', onChange: (v) => redo(() { q.sort = v; q.desc = v != 'title' && v != 'site'; })),
      IconBtn(q.desc ? Icons.arrow_downward : Icons.arrow_upward, tip: 'Reverse the order', onTap: () => redo(() => q.desc = !q.desc)),
    ]);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(child: Text('Library', style: hs(isPhone ? 30 : 38))),
        Btn.main(wide ? 'Save a page' : 'Save', icon: Icons.add, tip: 'Save a page from its address (N)', onTap: () => addLinkDialog(context)),
      ]),
      const SizedBox(height: 12),
      const Rule(double_: true),
      if (any)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            SizedBox(width: wide ? 340 : w - 28, child: Field(controller: Nav.I.searchText, focus: Nav.I.search, hint: 'Search titles and everything inside', icon: Icons.search, onChanged: (v) => redo(() => q.text = v), onClear: () => redo(() => q.text = ''))),
            Btn(q.activeCount == 0 ? 'Filters' : 'Filters · ${q.activeCount}', icon: Icons.filter_list, onTap: () {
              if (w > 1080) {
                setState(() => Settings.I.set('filters', !Settings.I.b('filters', true)));
              } else {
                _sheet();
              }
            }),
            sort,
            if (!widget.narrow) IconBtn(grid ? Icons.view_list_outlined : Icons.grid_view_outlined, tip: grid ? 'As a list' : 'As a grid', onTap: () => setState(() => Settings.I.set('grid', !grid))),
            Text(plural(l.length, 'item'), style: ts(c: tk.faint, tab: true)),
          ]),
        ),
      if (q.active)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Wrap(spacing: 6, runSpacing: 6, children: [
            for (final e in q.flags.entries) Chip1(e.value ? Query.flagNames[e.key]!.$1 : Query.flagNames[e.key]!.$2, on: true, onTap: () => redo(() => q.flags[e.key] = !e.value), onClose: () => redo(() => q.flags.remove(e.key))),
            for (final e in q.kinds.entries) Chip1(Query.kindNames[e.key] ?? e.key, on: true, not: !e.value, onTap: () => redo(() => q.kinds[e.key] = !e.value), onClose: () => redo(() => q.kinds.remove(e.key))),
            for (final e in q.tags.entries) Chip1('#${e.key}', on: true, not: !e.value, onTap: () => redo(() => q.tags[e.key] = !e.value), onClose: () => redo(() => q.tags.remove(e.key))),
            for (final e in q.sites.entries) Chip1(e.key, on: true, not: !e.value, onTap: () => redo(() => q.sites[e.key] = !e.value), onClose: () => redo(() => q.sites.remove(e.key))),
            if (q.folder.isNotEmpty) Chip1(q.folder, on: true, icon: Icons.folder_outlined, onClose: () => redo(() => q.folder = '')),
            Btn.ghost('Clear', dense: true, onTap: () => redo(q.clear)),
          ]),
        ),
      if (any) const Rule(),
    ]);
  }

  void _sheet() => showModalBottomSheet<void>(
    context: context, backgroundColor: tk.panel, isScrollControlled: true, constraints: const BoxConstraints(maxWidth: 620),
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(10))),
    builder: (x) => StatefulBuilder(builder: (x, set) => SizedBox(height: MediaQuery.sizeOf(x).height * 0.78, child: _Panel(q, (f) { redo(f); set(() {}); }, 16))),
  );

  void tick(int n, List<Item> l) => setState(() {
    final u = l[n].uid;
    if (shiftHeld && last >= 0 && last < l.length) {
      for (var k = last < n ? last : n; k <= (last < n ? n : last); k++) {
        ticked.add(l[k].uid);
      }
    } else {
      ticked.contains(u) ? ticked.remove(u) : ticked.add(u);
    }
    last = n;
  });

  void open(int n, List<Item> l, Hit? h) {
    if (ticked.isNotEmpty || ctrlHeld || shiftHeld) return tick(n, l);
    final words = q.text.trim().isEmpty ? const <String>[] : [for (final m in RegExp(r'"([^"]+)"|(\S+)').allMatches(q.text)) m[1] ?? m[2]!];
    Nav.I.open(Reading.item(l[n].uid, post: h?.post ?? '', mark: words));
  }

  Widget _list(List<Item> l, Map<String, Hit> hits, double side, double w) => ListView.builder(
    controller: c, padding: EdgeInsets.fromLTRB(side, 0, side, 60), itemCount: l.length,
    itemBuilder: (_, k) {
      final i = l[k], h = hits[i.uid], on = ticked.contains(i.uid), wide = w > 760, open_ = Nav.I.reading?.uid == i.uid;
      return Hover(
        onTap: () => open(k, l, h), onLong: () => tick(k, l), onRight: (o) => itemMenu(context, i, at: o),
        builder: (hov) => Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(color: on || open_ ? lk.acc.withValues(alpha: 0.08) : (hov ? tk.panel : null), border: Border(bottom: BorderSide(color: tk.line))),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (wide || ticked.isNotEmpty) Opacity(opacity: on || hov || ticked.isNotEmpty ? 1 : 0, child: Tick(on, onTap: () => tick(k, l))),
            ItemPic(i, width: wide ? 118 : 84, height: wide ? 76 : 62),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(i.heading, style: hs(wide ? 20 : 18.5, h: 1.16, c: i.read ? tk.sec : tk.text), maxLines: 3, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 5),
                _line(i),
                if (h != null) Padding(padding: const EdgeInsets.only(top: 6), child: _Snippet(h)) else if (wide && i.excerpt.isNotEmpty && i.kind != 'post') Padding(padding: const EdgeInsets.only(top: 5), child: Text(i.excerpt, style: ts(c: tk.sec, size: lk.uiSize - 0.5), maxLines: 1, overflow: TextOverflow.ellipsis)),
                if (i.tags.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 5), child: Text(i.tags.map((t) => '#$t').join('  '), style: ts(size: lk.uiSize - 1, c: tk.sec), maxLines: 1, overflow: TextOverflow.ellipsis)),
                if (i.progress > 0.01 && i.progress < 0.97) Padding(padding: const EdgeInsets.only(top: 8), child: SizedBox(width: 150, child: Bar(i.progress, height: 3))),
              ]),
            ),
            if (wide) ...[
              if (hov || i.fav) IconBtn(i.fav ? Icons.star : Icons.star_outline, tip: 'Favourite', on: i.fav, onTap: () => Store.I.toggleFav(i)),
              Builder(builder: (x) => Opacity(opacity: hov ? 1 : 0, child: IconBtn(Icons.more_vert, tip: 'More', onTap: () => itemMenu(x, i)))),
            ] else if (i.fav) Icon(Icons.star, size: 17, color: lk.acc),
          ]),
        ),
      );
    },
  );

  Widget _line(Item i) {
    final facts = <String>[
      i.site,
      if (i.isThread) '${plural(i.posts, 'post')}${i.pages > 1 ? ', ${plural(i.pages, 'page')}' : ''}' else if (i.minutes > 0) '${i.minutes} min' else if (i.kind == 'video' && (i.meta['seconds'] as num? ?? 0) > 0) '${((i.meta['seconds'] as num) / 60).ceil()} min video',
      if (i.byline.isNotEmpty && !i.isThread) i.byline,
      shortDate(i.saved ?? i.added),
    ];
    return Wrap(spacing: 8, runSpacing: 3, crossAxisAlignment: WrapCrossAlignment.center, children: [
      Text(facts.join('  ·  '), style: ts(size: lk.uiSize - 1, c: tk.faint)),
      if (i.newPosts > 0) Text('${count(i.newPosts)} new', style: ts(size: lk.uiSize - 1, c: lk.acc, w: FontWeight.w700)),
      if (i.following) Tooltip(message: 'Followed', child: Icon(Icons.notifications_active_outlined, size: 14, color: tk.faint)),
      if (!i.isSaved) Text(_state(i), style: ts(size: lk.uiSize - 1, c: tk.sec, w: FontWeight.w600)),
      if (i.isSaved && !i.onThisDevice) Text(isPhone ? 'On the PC · ${humanSize(i.size)}' : 'On the phone, not here yet', style: ts(size: lk.uiSize - 1, c: tk.sec, w: FontWeight.w600)),
      if (i.mode == 'text' && i.onThisDevice) Text('Text only', style: ts(size: lk.uiSize - 1, c: tk.sec, w: FontWeight.w600)),
      if (i.dead) Text('Gone from the web', style: ts(size: lk.uiSize - 1, c: lk.warn, w: FontWeight.w600)),
      if (isPhone && SyncClient.I.paired && i.onThisDevice && Store.I.db.kv('sent:${i.uid}') != i.here) Text('Not on the PC yet', style: ts(size: lk.uiSize - 1, c: lk.warn, w: FontWeight.w600)),
    ]);
  }

  static String _state(Item i) {
    final q = Store.I.db.raw.select('SELECT state FROM queue WHERE uid=?', [i.uid]).firstOrNull?['state'];
    return switch (q) { 'working' => 'Saving now', 'waiting' => 'Waiting to be saved', 'failed' => 'Couldn\'t be saved', 'asking' => 'Needs an answer', _ => 'Link only' };
  }

  Widget _grid(List<Item> l, double side, double w) => GridView.builder(
    controller: c, padding: EdgeInsets.fromLTRB(side, 18, side, 60), itemCount: l.length,
    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: (w / 270).floor().clamp(isPhone && w < 600 ? 2 : 2, 7), mainAxisSpacing: 26, crossAxisSpacing: isPhone ? 14 : 22, mainAxisExtent: (w / (w / 270).floor().clamp(2, 7)) * 0.56 + 122),
    itemBuilder: (_, k) {
      final i = l[k], on = ticked.contains(i.uid);
      return Hover(
        onTap: () => open(k, l, null), onLong: () => tick(k, l), onRight: (o) => itemMenu(context, i, at: o),
        builder: (h) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Stack(fit: StackFit.expand, children: [
              Container(foregroundDecoration: BoxDecoration(border: Border.all(color: on ? lk.acc : Colors.transparent, width: 2)), child: ItemPic(i)),
              if (h || on || ticked.isNotEmpty) Positioned(left: 2, top: 2, child: Container(color: tk.ground.withValues(alpha: 0.7), child: Tick(on, onTap: () => tick(k, l)))),
              if (i.fav) Positioned(right: 6, top: 6, child: Icon(Icons.star, size: 18, color: lk.acc)),
              if (i.progress > 0.01 && i.progress < 0.97) Positioned(left: 0, right: 0, bottom: 0, child: Bar(i.progress, height: 3)),
            ]),
          ),
          SizedBox(
            height: 112,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const SizedBox(height: 8),
              Text(i.heading, style: hs(17.5, h: 1.15, c: i.read ? tk.sec : tk.text), maxLines: 3, overflow: TextOverflow.ellipsis),
              const SizedBox(height: 4),
              Flexible(child: ClipRect(child: _line(i))),
            ]),
          ),
        ]),
      );
    },
  );

  Widget _bar(List<Item> l, double side) => Container(
    width: double.infinity, padding: EdgeInsets.symmetric(horizontal: side, vertical: 9), decoration: BoxDecoration(color: tk.panel, border: Border(top: BorderSide(color: lk.acc))),
    child: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
      Text('${count(l.length)} ticked', style: ts(w: FontWeight.w600)),
      if (l.any((i) => !i.isSaved)) Btn.main('Save ${count(l.where((i) => !i.isSaved).length)}', icon: Icons.download_outlined, onTap: () { Saver.I.addAll(l.where((i) => !i.isSaved).toList()); toast('Added to the queue'); setState(ticked.clear); }),
      if (isPhone && l.any((i) => i.onThisDevice && i.mode != 'text')) Btn('Only text on this phone', onTap: () async {
        var n = 0, not = 0;
        for (final i in l.where((i) => i.onThisDevice && i.mode != 'text' && i.kind != 'file')) {
          await keepText(i) ? n++ : not++;
        }
        toast('${plural(n, 'item')} switched to text only${not > 0 ? '. $not aren\'t on the PC yet, so they stay as they are' : ''}');
        if (mounted) setState(ticked.clear);
      }),
      Btn('Tags…', onTap: () => editLabels(context, l, folders: false)),
      Btn('Folders…', onTap: () => editLabels(context, l, folders: true)),
      Btn(l.every((i) => i.fav) ? 'Not favourites' : 'Favourite', onTap: () => _all(l, {'fav': l.every((i) => i.fav) ? 0 : 1})),
      Btn(l.every((i) => i.read) ? 'Mark unread' : 'Mark read', onTap: () => _all(l, {'read': l.every((i) => i.read) ? 0 : 1})),
      Btn.danger('Remove…', onTap: () async { await removeItems(context, l); if (mounted) setState(ticked.clear); }),
      Btn.ghost('Untick', onTap: () => setState(ticked.clear)),
    ]),
  );

  void _all(List<Item> l, Map<String, Object?> f) {
    Store.I.db.tx(() {
      for (final i in l) {
        Store.I.set(i.uid, f, quiet: true);
      }
    });
    Store.I.changed();
  }
}

class _Snippet extends StatelessWidget {
  const _Snippet(this.h);
  final Hit h;
  @override
  Widget build(BuildContext context) {
    final parts = h.snippet.replaceAll('\n', ' ').split('\u0001');
    return Text.rich(
      TextSpan(children: [
        if (h.author.isNotEmpty) TextSpan(text: '${h.author}: ', style: ts(size: lk.uiSize - 0.5, c: tk.sec, w: FontWeight.w600)),
        TextSpan(text: parts.first),
        for (final p in parts.skip(1)) ...[TextSpan(text: p.split('\u0002').first, style: TextStyle(color: tk.text, backgroundColor: lk.acc.withValues(alpha: 0.28))), TextSpan(text: p.split('\u0002').skip(1).join())],
      ]),
      style: ts(c: tk.sec, size: lk.uiSize - 0.5), maxLines: 2, overflow: TextOverflow.ellipsis,
    );
  }
}

/// The filters: press once for "is", again for "is not", again for off.
class _Panel extends StatelessWidget {
  const _Panel(this.q, this.redo, this.side);
  final Query q;
  final void Function(void Function()) redo;
  final double side;
  @override
  Widget build(BuildContext context) {
    // A folder inside another shows under it, even when the outer one holds nothing itself.
    final had = Map.fromEntries(Store.I.folders().map((e) => MapEntry(e.$1, e.$2)));
    for (final f in had.keys.toList()) {
      final parts = f.split(' / ');
      for (var k = 1; k < parts.length; k++) {
        had.putIfAbsent(parts.take(k).join(' / '), () => 0);
      }
    }
    final folders = had.entries.map((e) => (e.key, e.value)).toList()..sort((a, b) => a.$1.toLowerCase().compareTo(b.$1.toLowerCase()));
    final tags = Store.I.tags(), sites = Store.I.sites();
    Widget head(String s) => Padding(padding: const EdgeInsets.only(top: 20, bottom: 6), child: Text(s, style: hs(19)));
    Widget row(String label, bool? v, VoidCallback tap, {String no = '', int? n, double indent = 0}) => Hover(
      onTap: tap,
      builder: (h) => Container(
        padding: EdgeInsets.fromLTRB(8 + indent, isPhone ? 9 : 4, 8, isPhone ? 9 : 4),
        decoration: BoxDecoration(color: h ? tk.raised : null, borderRadius: radius),
        child: Row(children: [
          Expanded(child: Text(v == false && no.isNotEmpty ? no : label, style: ts(c: v == null ? (h ? tk.text : tk.sec) : lk.acc, w: v == null ? null : FontWeight.w600).copyWith(decoration: v == false && no.isEmpty ? TextDecoration.lineThrough : null), maxLines: 1, overflow: TextOverflow.ellipsis)),
          if (n != null) Text(count(n), style: ts(size: lk.uiSize - 1.5, c: tk.faint, tab: true)),
        ]),
      ),
    );
    return Smooth(
      builder: (c) => ListView(
        controller: c, padding: EdgeInsets.fromLTRB(side - 8 < 8 ? 8 : side - 8, 0, 12, 40),
        children: [
          Padding(padding: const EdgeInsets.only(top: 14, left: 8), child: Text('Press once for "is", twice for "is not".', style: ts(size: lk.uiSize - 1.5, c: tk.faint))),
          head(' Show'),
          for (final e in Query.flagNames.entries) row(e.value.$1, q.flags[e.key], () => redo(() => Query.cycle(q.flags, e.key)), no: e.value.$2),
          head(' Kind'),
          for (final e in Query.kindNames.entries) row(e.value, q.kinds[e.key], () => redo(() => Query.cycle(q.kinds, e.key))),
          if (folders.isNotEmpty) ...[head(' Folders'), for (final (f, n) in folders) row(f.split(' / ').last, q.folder == f ? true : null, () => redo(() => q.folder = q.folder == f ? '' : f), n: n == 0 ? null : n, indent: (f.split(' / ').length - 1) * 14)],
          if (tags.isNotEmpty) ...[head(' Tags'), for (final (t, n) in tags) row(t, q.tags[t], () => redo(() => Query.cycle(q.tags, t)), n: n)],
          if (sites.isNotEmpty) ...[head(' Sites'), for (final (s, n) in sites.take(60)) row(s, q.sites[s], () => redo(() => Query.cycle(q.sites, s)), n: n)],
        ],
      ),
    );
  }
}
