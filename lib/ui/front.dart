import 'package:material_ui/material_ui.dart';

import '../core/feeds.dart';
import '../core/jobs.dart';
import '../core/model.dart';
import '../core/platform.dart';
import '../core/store.dart';
import 'actions.dart';
import 'nav.dart';
import 'pic.dart';
import 'sources.dart';
import 'widgets.dart';

/// The front page: what's being covered most, then each section.
class FrontPage extends StatefulWidget {
  const FrontPage({super.key});
  @override
  State<FrontPage> createState() => _FrontPageState();
}

class _FrontPageState extends State<FrontPage> {
  static String section = '', text = '';
  static bool unread = false;
  final TextEditingController q = TextEditingController(text: text);
  late final SmoothScroll c = SmoothScroll();
  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([Feeds.I, Store.I]),
    builder: (_, _) {
      final secs = Feeds.I.sections.where((s) => !s.hidden).toList();
      if (Feeds.I.feeds().isEmpty) return const _Welcome();
      final all = Feeds.I.stories(section: section, unread: unread, text: text, limit: section.isEmpty ? 900 : 300);
      return LayoutBuilder(
        builder: (_, b) {
          final w = b.maxWidth, side = w > 1540 ? (w - 1460) / 2 : (w < 700 ? 16.0 : 40.0), inner = w - side * 2;
          return Scrollbar(
            controller: c,
            child: CustomScrollView(
              controller: c,
              slivers: [
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(side, isPhone ? 10 : 22, side, 0),
                  sliver: SliverToBoxAdapter(child: _head(secs, w)),
                ),
                if (all.isEmpty)
                  SliverFillRemaining(hasScrollBody: false, child: Empty(text.isNotEmpty ? 'Nothing matches that' : (unread ? 'You\'re all caught up' : 'No stories yet'), body: Jobs.I.current?.name.startsWith(Feeds.jobName) ?? false ? 'Fetching now. They appear here as they arrive.' : '', actions: [if (unread) Btn('Show read ones too', onTap: () => setState(() => unread = false))]))
                else if (section.isEmpty && text.isEmpty)
                  ..._front(all, secs.map((s) => s.name).toList(), side, inner)
                else
                  _list(all, side, inner),
                const SliverToBoxAdapter(child: SizedBox(height: 60)),
              ],
            ),
          );
        },
      );
    },
  );

  Widget _head(List<({String name, bool hidden})> secs, double w) {
    final d = DateTime.now(), last = Feeds.I.lastFetch;
    const days = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
    const long = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
    final date = Text('${days[d.weekday - 1]} ${d.day} ${long[d.month - 1]}', style: hs(w < 700 ? 27 : 34));
    final tools = Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
      if (last != null) Text('Fetched ${ago(last)}', style: ts(c: tk.faint, size: lk.uiSize - 1)),
      Chip1('Unread only', on: unread, onTap: () => setState(() => unread = !unread)),
      IconBtn(Icons.done_all, tip: 'Mark everything here read', onTap: () async {
        final l = Feeds.I.stories(section: section, unread: true, text: text, limit: 5000);
        if (l.isEmpty) return;
        if (!await confirm(context, 'Mark ${plural(l.length, 'story', 'stories')} read?', section.isEmpty ? 'Everything on the front page.' : 'Everything in $section.', yes: 'Mark read')) return;
        Feeds.I.mark(l, true);
        toast('Marked read', action: 'Undo', onAction: () => Feeds.I.mark(l, false));
      }),
      IconBtn(Icons.refresh, tip: 'Fetch now (R)', onTap: () => Feeds.I.refresh(force: true)),
      IconBtn(Icons.tune, tip: 'Sources and sections', onTap: () => Nav.I.go(PageId.sources)),
    ]);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (w < 820) ...[date, const SizedBox(height: 8), tools] else Row(crossAxisAlignment: CrossAxisAlignment.end, children: [Expanded(child: date), SizedBox(width: 220, child: Field(controller: q, hint: 'Search the news', icon: Icons.search, onChanged: (v) => setState(() => text = v), onClear: () => setState(() => text = ''))), const SizedBox(width: 12), tools]),
        const SizedBox(height: 10),
        const Rule(double_: true),
        Tabs(value: section, big: true, items: [('', 'All', null), for (final s in secs) (s.name, s.name, null)], onChange: (v) => setState(() { section = v; if (c.hasClients) c.jumpTo(0); })),
        const Rule(),
      ],
    );
  }

  /// The lead, its neighbours, then a block for each section.
  List<Widget> _front(List<Story> all, List<String> secs, double side, double w) {
    final by = [...all]..sort((a, b) => Feeds.weight(b).compareTo(Feeds.weight(a)));
    final lead = by.where((s) => s.image.isNotEmpty).firstOrNull ?? by.first;
    final used = {lead.uid};
    // No single source fills the top of the page.
    final top = <Story>[], from = <String, int>{lead.feed: 1};
    for (final s in by) {
      if (top.length >= (w > 1100 ? 7 : 5)) break;
      if (used.contains(s.uid) || (from[s.feed] ?? 0) >= 2) continue;
      from[s.feed] = (from[s.feed] ?? 0) + 1;
      used.add(s.uid);
      top.add(s);
    }
    final out = <Widget>[];
    final leadBox = LeadStory(lead, wide: w > 720);
    final threads = Store.I.list(Query()..flags['new'] = true).take(4).toList();
    if (threads.isNotEmpty) {
      out.add(SliverPadding(
        padding: EdgeInsets.fromLTRB(side, 14, side, 0),
        sliver: SliverToBoxAdapter(
          child: Wrap(spacing: 26, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text('In threads you follow', style: ts(c: tk.faint)),
            for (final i in threads)
              Hover(onTap: () => Nav.I.open(Reading.item(i.uid)), builder: (h) => Padding(padding: EdgeInsets.symmetric(vertical: isPhone ? 7 : 2), child: Text.rich(TextSpan(children: [TextSpan(text: i.heading), TextSpan(text: '  ${count(i.newPosts)} new', style: ts(c: lk.acc, w: FontWeight.w600, size: lk.uiSize - 1))]), style: hs(17, c: h ? tk.text : tk.sec), maxLines: 1, overflow: TextOverflow.ellipsis))),
          ]),
        ),
      ));
    }
    out.add(
      SliverPadding(
        padding: EdgeInsets.fromLTRB(side, 18, side, 0),
        sliver: SliverToBoxAdapter(
          child: w > 1100
              ? IntrinsicHeight(
                  child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Expanded(flex: 58, child: leadBox),
                    const _Col(),
                    Expanded(flex: 24, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [for (final s in top.take(3)) StoryRow(s, picture: true, tall: true)])),
                    const _Col(),
                    Expanded(flex: 22, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [for (final s in top.skip(3)) StoryRow(s)])),
                  ]),
                )
              : w > 720
              ? IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Expanded(flex: 60, child: leadBox), const _Col(), Expanded(flex: 40, child: Column(children: [for (final s in top) StoryRow(s)]))]))
              : Column(children: [leadBox, const SizedBox(height: 6), for (final s in top) StoryRow(s, picture: true)]),
        ),
      ),
    );
    for (final sec in secs) {
      final l = all.where((s) => s.section == sec && !used.contains(s.uid)).take(w > 1100 ? 8 : 6).toList();
      if (l.isEmpty) continue;
      final cols = w > 1100 ? 4 : (w > 720 ? 2 : 1);
      out.add(
        SliverPadding(
          padding: EdgeInsets.fromLTRB(side, 34, side, 0),
          sliver: SliverToBoxAdapter(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Rule(double_: true),
              Hover(onTap: () => setState(() { section = sec; c.jumpTo(0); }), builder: (h) => Padding(padding: const EdgeInsets.symmetric(vertical: 9), child: Row(children: [Text(sec, style: hs(25)), const SizedBox(width: 10), Text('All of $sec', style: ts(c: h ? tk.text : tk.faint)), Icon(Icons.chevron_right, size: 17, color: h ? tk.text : tk.faint)]))),
              _columns([for (var k = 0; k < l.length; k++) StoryRow(l[k], picture: true, tall: cols > 1 && k < cols)], cols),
            ]),
          ),
        ),
      );
    }
    return out;
  }

  Widget _columns(List<Widget> kids, int n) {
    if (n == 1) return Column(children: kids);
    return IntrinsicHeight(
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (var k = 0; k < n; k++) ...[if (k > 0) const _Col(), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [for (var j = k; j < kids.length; j += n) kids[j]]))],
      ]),
    );
  }

  Widget _list(List<Story> l, double side, double w) {
    final cols = w > 1150 ? 3 : (w > 720 ? 2 : 1);
    if (cols == 1) return SliverPadding(padding: EdgeInsets.symmetric(horizontal: side), sliver: SliverList.builder(itemCount: l.length, itemBuilder: (_, i) => StoryRow(l[i], picture: true)));
    return SliverPadding(padding: EdgeInsets.fromLTRB(side, 14, side, 0), sliver: SliverList.builder(itemCount: (l.length / cols / 3).ceil(), itemBuilder: (_, r) {
      final part = l.skip(r * cols * 3).take(cols * 3).toList();
      return Padding(padding: const EdgeInsets.only(bottom: 4), child: _columns([for (final s in part) StoryRow(s, picture: true)], cols));
    }));
  }
}

class _Col extends StatelessWidget {
  const _Col();
  @override
  Widget build(BuildContext context) => Container(width: 1, margin: const EdgeInsets.symmetric(horizontal: 20), color: tk.line);
}

void openStory(Story s) => Nav.I.open(Reading.story(s.uid));

Future<void> storyMenu(BuildContext c, Story s, Offset? at) async {
  final kept = Store.I.byUrl(s.url);
  final r = await menuAt<String>(c, at: at, title: s.title, [
    if (kept == null) MenuRow('keep', 'Keep in the library', icon: Icons.bookmark_add_outlined),
    MenuRow('read', s.read ? 'Mark unread' : 'Mark read', icon: Icons.check_circle_outline),
    for (final x in s.also) MenuRow('also:${x.uid}', x.feedTitle, note: x.title, icon: Icons.article_outlined),
    MenuRow('out', 'Open the live page', icon: Icons.open_in_new),
    MenuRow('mute', 'Mute a word from this headline…', icon: Icons.volume_off_outlined, line: true),
    MenuRow('source', 'Mute ${s.feedTitle}', icon: Icons.block),
  ]);
  final v = r?.v ?? '';
  if (v.startsWith('also:')) Nav.I.open(Reading.story(v.substring(5)));
  switch (v) {
    case 'keep':
      saveLink(s.url, title: s.title, source: 'news');
    case 'read':
      Feeds.I.mark([s], !s.read);
    case 'out':
      openOutside(s.url);
    case 'mute':
      if (!c.mounted) return;
      final w = await menuAt<String>(c, at: at, title: 'Stories with this word are hidden', [for (final w in RegExp(r"[\p{L}\p{N}'’-]{3,}", unicode: true).allMatches(s.title).map((m) => m[0]!).toSet()) MenuRow(w, w)]);
      if (w != null) {
        Feeds.I.muteWords = [...Feeds.I.muteWords, w.v];
        toast('Stories about "${w.v}" are hidden', action: 'Undo', onAction: () => Feeds.I.muteWords = Feeds.I.muteWords.where((x) => x != w.v).toList());
      }
    case 'source':
      Feeds.I.set(s.feed, {'muted': 1});
      toast('${s.feedTitle} is muted', action: 'Undo', onAction: () => Feeds.I.set(s.feed, {'muted': 0}));
  }
}

Widget _by(Story s, {double? size}) => Row(children: [
  if (!s.read) Container(width: 6, height: 6, margin: const EdgeInsets.only(right: 7), decoration: BoxDecoration(color: lk.acc, shape: BoxShape.circle)),
  Flexible(child: Text('${s.feedTitle}${s.also.isEmpty ? '' : ' and ${plural(s.also.length, 'other')}'}  ·  ${ago(s.published)}', style: ts(size: size ?? lk.uiSize - 1.5, c: tk.faint), maxLines: 1, overflow: TextOverflow.ellipsis)),
]);

class LeadStory extends StatelessWidget {
  const LeadStory(this.s, {super.key, this.wide = true});
  final Story s;
  final bool wide;
  @override
  Widget build(BuildContext context) => Hover(
    onTap: () => openStory(s), onRight: (o) => storyMenu(context, s, o), onLong: () => storyMenu(context, s, null),
    builder: (h) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (s.image.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 14), child: AspectRatio(aspectRatio: 16 / 9, child: Pic(s.image, fallback: NoPic(s.feedTitle, 'article')))),
      Text(s.title, style: hs(wide ? 40 : 30, h: 1.05, c: h ? tk.text : (s.read ? tk.sec : tk.text)).copyWith(decoration: h ? TextDecoration.underline : null, decorationThickness: 1)),
      const SizedBox(height: 9),
      if (s.summary.isNotEmpty) Text(s.summary, style: TextStyle(fontFamily: 'Source Serif', fontSize: wide ? 17 : 16, height: 1.5, color: tk.sec), maxLines: wide ? 5 : 3, overflow: TextOverflow.ellipsis),
      const SizedBox(height: 9),
      _by(s, size: lk.uiSize - 0.5),
      if (s.also.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [for (final x in s.also.take(3)) Hover(onTap: () => openStory(x), builder: (h) => Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Text.rich(TextSpan(children: [TextSpan(text: '${x.feedTitle}  ', style: ts(c: tk.faint, size: lk.uiSize - 1)), TextSpan(text: x.title, style: hs(17, w: FontWeight.w400, c: h ? tk.text : tk.sec))]), maxLines: 2, overflow: TextOverflow.ellipsis)))])),
      const SizedBox(height: 8),
    ]),
  );
}

class StoryRow extends StatelessWidget {
  const StoryRow(this.s, {super.key, this.picture = false, this.tall = false});
  final Story s;
  final bool picture, tall;
  @override
  Widget build(BuildContext context) => Hover(
    onTap: () => openStory(s), onRight: (o) => storyMenu(context, s, o), onLong: () => storyMenu(context, s, null),
    builder: (h) {
      final title = Text(s.title, style: hs(tall ? 21 : 18.5, h: 1.16, c: s.read && !h ? tk.sec : tk.text).copyWith(decoration: h ? TextDecoration.underline : null, decorationThickness: 1), maxLines: 5, overflow: TextOverflow.ellipsis);
      final pic = picture && s.image.isNotEmpty;
      return Container(
        width: double.infinity, padding: const EdgeInsets.symmetric(vertical: 13), decoration: BoxDecoration(border: Border(bottom: BorderSide(color: tk.line))),
        child: tall
            ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [if (pic) Padding(padding: const EdgeInsets.only(bottom: 10), child: AspectRatio(aspectRatio: 16 / 9, child: Pic(s.image, fallback: NoPic(s.feedTitle, 'article')))), title, const SizedBox(height: 6), _by(s)])
            : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [title, if (!pic && s.summary.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 5), child: Text(s.summary, style: ts(c: tk.sec, size: lk.uiSize - 0.5), maxLines: 2, overflow: TextOverflow.ellipsis)), const SizedBox(height: 6), _by(s)])),
                if (pic) Padding(padding: const EdgeInsets.only(left: 14), child: Pic(s.image, width: 104, height: 72)),
              ]),
      );
    },
  );
}

/// The first time: pick a few sources.
class _Welcome extends StatelessWidget {
  const _Welcome();
  @override
  Widget build(BuildContext context) => PageScroll(width: 980, children: [
    Text('Put together your front page', style: hs(isPhone ? 32 : 44)),
    const SizedBox(height: 10),
    Text('Tick what you\'d like to read. Stories arrive by themselves, and the biggest ones lead. You can add any other site later from its address.', style: ts(c: tk.sec, h: 1.5)),
    const SizedBox(height: 20),
    const DiscoverList(picking: true),
  ]);
}
