import 'package:material_ui/material_ui.dart';

import '../core/jobs.dart';
import '../core/model.dart';
import '../core/platform.dart';
import '../core/raindrop.dart';
import '../core/saver.dart';
import '../core/store.dart';
import 'actions.dart';
import 'nav.dart';
import 'pic.dart';
import 'widgets.dart';

/// Bookmarks waiting for a decision. Nothing is saved unless it's picked here.
class InboxPage extends StatefulWidget {
  const InboxPage({super.key});
  @override
  State<InboxPage> createState() => _InboxPageState();
}

class _InboxPageState extends State<InboxPage> {
  static String tab = '', group = 'none', text = '';
  static bool desc = true;
  final Set<String> ticked = {};
  int last = -1;
  final TextEditingController q = TextEditingController(text: text);

  void decide(List<Waiting> l, String how) {
    if (l.isEmpty) return;
    final made = Store.I.decide(l, how);
    if (how == 'saved') Saver.I.addAll([for (final i in made) if (!i.isSaved) i]);
    setState(ticked.clear);
    final id = Store.I.lastUndoable;
    toast(switch (how) { 'saved' => 'Saving ${plural(l.length, 'page')}', 'link' => 'Kept ${plural(l.length, 'link')}', _ => 'Skipped ${plural(l.length, 'bookmark')}' }, action: 'Undo', onAction: () {
      if (id == null) return;
      for (final i in made) {
        Saver.I.cancel(i.uid);
      }
      toast(Store.I.undo(id));
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([Store.I, Jobs.I]),
    builder: (_, _) {
      final n = Store.I.inboxCounts();
      if (tab.isEmpty) tab = n.fresh > 0 || n.older == 0 ? 'fresh' : 'older';
      if (!Raindrop.I.connected && n.fresh + n.older + n.skipped == 0) return const _Connect();
      final l = Store.I.inbox(tab: tab, group: group, text: text, desc: desc);
      final picked = [for (final w in l) if (ticked.contains(w.uid)) w];
      final job = Jobs.I.current?.name == Raindrop.name ? Jobs.I.current : null;
      return LayoutBuilder(
        builder: (_, b) {
          final side = b.maxWidth > 1260 ? (b.maxWidth - 1180) / 2 : (b.maxWidth < 700 ? 14.0 : 40.0), wide = b.maxWidth > 760;
          final rows = _rows(l);
          return Column(children: [
            Padding(
              padding: EdgeInsets.fromLTRB(side, isPhone ? 10 : 22, side, 0),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Wrap(spacing: 16, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, alignment: WrapAlignment.spaceBetween, children: [
                  Text('Inbox', style: hs(isPhone ? 30 : 38)),
                  Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    if (Raindrop.I.lastCheck != null && job == null) Text('Checked ${ago(Raindrop.I.lastCheck!)}', style: ts(c: tk.faint)),
                    if (Raindrop.I.connected) Btn(job == null ? 'Check now' : 'Checking…', icon: Icons.refresh, onTap: job == null ? () => Raindrop.I.check() : null) else Btn('Connect Raindrop', onTap: () => connectRaindrop(context)),
                  ]),
                ]),
                if (job != null) Padding(padding: const EdgeInsets.only(top: 10), child: ProgressBlock(fraction: job.fraction, detail: job.detail, elapsed: job.elapsed, left: job.timeLeft, paused: job.paused, stalledFor: job.stalled ? DateTime.now().difference(job.lastProgress).inSeconds : null, trailing: IconBtn(job.paused ? Icons.play_arrow : Icons.pause, tip: job.paused ? 'Resume' : 'Pause', onTap: Jobs.I.togglePause))),
                const SizedBox(height: 8),
                Tabs(value: tab, big: true, items: [('fresh', 'New', n.fresh), ('older', 'Older', n.older), ('skipped', 'Skipped', n.skipped)], onChange: (v) => setState(() { tab = v; ticked.clear(); })),
                const Rule(double_: true),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    SizedBox(width: wide ? 260 : b.maxWidth - side * 2, child: Field(controller: q, hint: 'Search these', icon: Icons.search, onChanged: (v) => setState(() => text = v), onClear: () => setState(() => text = ''))),
                    Pick(value: group, label: 'Group by', items: const {'none': 'Nothing', 'folder': 'Folder', 'site': 'Site', 'year': 'Year'}, onChange: (v) => setState(() => group = v)),
                    Btn(desc ? 'Newest first' : 'Oldest first', icon: desc ? Icons.arrow_downward : Icons.arrow_upward, onTap: () => setState(() => desc = !desc)),
                    if (l.isNotEmpty) Btn.ghost(picked.length == l.length ? 'Untick all' : 'Tick all ${count(l.length)}', onTap: () => setState(() => picked.length == l.length ? ticked.clear() : ticked.addAll(l.map((w) => w.uid)))),
                  ]),
                ),
                const Rule(),
              ]),
            ),
            Expanded(
              child: l.isEmpty
                  ? Empty(text.isNotEmpty ? 'Nothing matches that' : switch (tab) { 'fresh' => 'Nothing new', 'older' => 'Nothing older is waiting', _ => 'Nothing skipped' }, body: text.isNotEmpty ? '' : switch (tab) { 'fresh' => 'Bookmarks you add in Raindrop show up here. ${n.older > 0 ? '${count(n.older)} older ones are waiting too.' : ''}', 'older' => '', _ => 'Bookmarks you skip are listed here, and never suggested again.' }, actions: [if (tab == 'fresh' && n.older > 0 && text.isEmpty) Btn('Go through the older ones', onTap: () => setState(() => tab = 'older'))])
                  : Smooth(
                      builder: (c) => Scrollbar(
                        controller: c,
                        child: ListView.builder(
                          controller: c, padding: EdgeInsets.fromLTRB(side, 0, side, 30), itemCount: rows.length + (tab == 'skipped' ? 0 : 1),
                          itemBuilder: (_, k) {
                            if (k == rows.length) return Padding(padding: const EdgeInsets.symmetric(vertical: 26), child: Center(child: Btn('Skip ${l.length == 1 ? 'the last one' : 'the rest (${count(l.length)})'}', icon: Icons.clear_all, onTap: () async { if (await confirm(context, 'Skip ${plural(l.length, 'bookmark')}?', 'Everything in this list${text.isEmpty ? '' : ' that matches your search'} is skipped and won\'t be suggested again. They stay in Raindrop, and under Skipped here.', yes: 'Skip them')) decide(l, 'skipped'); })));
                            final r = rows[k];
                            return r.head != null ? _group(r.head!, r.of) : _row(r.w!, r.n, l, wide);
                          },
                        ),
                      ),
                    ),
            ),
            if (picked.isNotEmpty) _bar(picked, side),
          ]);
        },
      );
    },
  );

  List<({String? head, List<Waiting> of, Waiting? w, int n})> _rows(List<Waiting> l) {
    if (group == 'none') return [for (var k = 0; k < l.length; k++) (head: null, of: const [], w: l[k], n: k)];
    final by = <String, List<int>>{};
    for (var k = 0; k < l.length; k++) {
      final w = l[k];
      (by[switch (group) { 'folder' => w.folder.isEmpty ? 'No folder' : w.folder, 'site' => w.site, _ => '${w.created.year}' }] ??= []).add(k);
    }
    final names = by.keys.toList();
    if (group == 'site') names.sort((a, b) => by[b]!.length.compareTo(by[a]!.length));
    return [for (final g in names) ...[(head: g, of: [for (final k in by[g]!) l[k]], w: null, n: 0), for (final k in by[g]!) (head: null, of: const <Waiting>[], w: l[k], n: k)]];
  }

  Widget _group(String name, List<Waiting> of) {
    final on = of.where((w) => ticked.contains(w.uid)).length;
    return Container(
      padding: const EdgeInsets.only(top: 22, bottom: 4), decoration: BoxDecoration(border: Border(bottom: BorderSide(color: tk.line2))),
      child: Row(children: [
        Tick(on == 0 ? false : (on == of.length ? true : null), onTap: () => setState(() => on == of.length ? ticked.removeAll(of.map((w) => w.uid)) : ticked.addAll(of.map((w) => w.uid)))),
        const SizedBox(width: 6),
        Expanded(child: Text.rich(TextSpan(children: [TextSpan(text: name), TextSpan(text: '  ${count(of.length)}', style: ts(c: tk.faint, tab: true))]), style: hs(21), maxLines: 2, overflow: TextOverflow.ellipsis)),
        if (tab != 'skipped') Builder(builder: (c) => Btn.ghost('All of these', icon: Icons.expand_more, dense: true, onTap: () async {
          final r = await menuAt<String>(c, title: name, [MenuRow('saved', 'Save all ${count(of.length)}', icon: Icons.download_outlined), MenuRow('link', 'Keep them as links', icon: Icons.link), MenuRow('skipped', 'Skip them all', icon: Icons.clear_all)]);
          if (r != null) decide(of, r.v);
        })),
      ]),
    );
  }

  Widget _row(Waiting w, int n, List<Waiting> l, bool wide) {
    final on = ticked.contains(w.uid);
    void tick() => setState(() {
      final kb = shiftHeld;
      if (kb && last >= 0) {
        for (var k = last < n ? last : n; k <= (last < n ? n : last) && k < l.length; k++) {
          ticked.add(l[k].uid);
        }
      } else {
        on ? ticked.remove(w.uid) : ticked.add(w.uid);
      }
      last = n;
    });
    final buttons = tab == 'skipped'
        ? [Btn('Put back', dense: true, onTap: () { Store.I.db.put('inbox', w.uid, {'state': 'waiting', 'decided': null}); Store.I.changed(); }), Btn.ghost('Save', dense: true, onTap: () => decide([w], 'saved'))]
        : [Btn('Save', dense: true, icon: wide ? Icons.download_outlined : null, onTap: () => decide([w], 'saved')), Btn.ghost('Link only', dense: true, onTap: () => decide([w], 'link')), Btn.ghost('Skip', dense: true, onTap: () => decide([w], 'skipped'))];
    return Hover(
      onTap: () => ticked.isNotEmpty ? tick() : openOutside(w.url),
      onLong: tick,
      onRight: (o) => linkMenu(context, w.url, o),
      builder: (h) => Container(
        padding: const EdgeInsets.symmetric(vertical: 11), decoration: BoxDecoration(color: on ? lk.acc.withValues(alpha: 0.08) : (h ? tk.panel : null), border: Border(bottom: BorderSide(color: tk.line))),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Tick(on, onTap: tick),
          const SizedBox(width: 6),
          Pic(w.cover, width: wide ? 104 : 76, height: wide ? 66 : 56, fallback: NoPic(w.site, 'article')),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(w.heading, style: hs(18.5, h: 1.18), maxLines: 3, overflow: TextOverflow.ellipsis),
              const SizedBox(height: 4),
              Text([w.site, shortDate(w.created), if (w.folder.isNotEmpty && group != 'folder') w.folder, ...w.tags.map((t) => '#$t')].join('  ·  '), style: ts(size: lk.uiSize - 1, c: tk.faint), maxLines: 2, overflow: TextOverflow.ellipsis),
              if (w.note.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(w.note, style: ts(size: lk.uiSize - 1, c: tk.sec), maxLines: 2, overflow: TextOverflow.ellipsis)),
              if (!wide) Padding(padding: const EdgeInsets.only(top: 8), child: Wrap(spacing: 2, children: buttons)),
            ]),
          ),
          if (wide) Padding(padding: const EdgeInsets.only(left: 12), child: Row(mainAxisSize: MainAxisSize.min, children: [for (final x in buttons) Padding(padding: const EdgeInsets.only(left: 4), child: x)])),
        ]),
      ),
    );
  }

  Widget _bar(List<Waiting> l, double side) => Container(
    width: double.infinity, padding: EdgeInsets.symmetric(horizontal: side, vertical: 9), decoration: BoxDecoration(color: tk.panel, border: Border(top: BorderSide(color: lk.acc))),
    child: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
      Text('${count(l.length)} ticked', style: ts(w: FontWeight.w600, tab: true)),
      const SizedBox(width: 6),
      Btn.main('Save', icon: Icons.download_outlined, onTap: () => decide(l, 'saved')),
      Btn('Link only', onTap: () => decide(l, 'link')),
      if (tab != 'skipped') Btn('Skip', onTap: () => decide(l, 'skipped')),
      Btn.ghost('Untick', onTap: () => setState(ticked.clear)),
    ]),
  );
}

Future<void> connectRaindrop(BuildContext c) async {
  final t = await ask(c, 'Connect Raindrop', body: 'In Raindrop, open Settings → Integrations, press "Create new app" and give it any name (Alcove will do). Open it, press "Create test token", then copy the token and paste it here.\n\nAlcove only reads with it: it never adds, changes or deletes anything in Raindrop. The token stays on this ${isPhone ? 'phone' : 'PC'}.', hint: 'Test token', yes: 'Connect', secret: true);
  if (t == null || t.isEmpty) return;
  try {
    final who = await Raindrop.I.connect(t);
    toast('Connected to $who. Bringing in your bookmarks.');
    Raindrop.I.check();
    Store.I.changed();
  } catch (e) {
    toast('$e', bad: true);
  }
}

class _Connect extends StatelessWidget {
  const _Connect();
  @override
  Widget build(BuildContext context) => Empty(
    'Bring in your bookmarks',
    body: 'Connect Raindrop and every bookmark waits here until you choose: save it, keep just the link, or skip it. Skipped ones are never suggested again.${isPhone ? '' : '\n\nFirefox bookmarks can be brought in once: you tick the few you want and the rest are forgotten.'}',
    actions: [
      Btn.main('Connect Raindrop', onTap: () => connectRaindrop(context)),
      Btn('Where do I get the token?', icon: Icons.open_in_new, onTap: () => openOutside(Raindrop.settingsPage)),
      if (!isPhone) Btn('Bring in Firefox bookmarks', onTap: () => Nav.I.go(PageId.firefox)),
    ],
  );
}
