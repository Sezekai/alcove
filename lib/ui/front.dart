import 'package:material_ui/material_ui.dart';

import '../core/feeds.dart';
import '../core/jobs.dart';
import '../core/model.dart';
import '../core/platform.dart';
import '../core/settings.dart';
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
  static String section = '', text = '', only = '';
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
      final fs = Feeds.I.feeds();
      if (only.isNotEmpty && !fs.any((f) => f.uid == only && (section.isEmpty || f.section == section))) only = '';
      final newest = Settings.I.s('newsSort', 'popular') == 'newest';
      var all = Feeds.I.stories(section: section, feed: only, unread: unread, text: text, limit: section.isEmpty && only.isEmpty ? 900 : 300);
      if (!newest) all = Feeds.popular(all);
      return LayoutBuilder(
        builder: (_, b) {
          final w = b.maxWidth, side = w > 1980 ? (w - 1900) / 2 : (w < 700 ? 16.0 : 40.0), inner = w - side * 2;
          return Scrollbar(
            controller: c,
            child: CustomScrollView(
              controller: c,
              slivers: [
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(side, isPhone ? 10 : 22, side, 0),
                  sliver: SliverToBoxAdapter(child: _head(secs, w, fs)),
                ),
                if (all.isEmpty)
                  SliverFillRemaining(hasScrollBody: false, child: Empty(text.isNotEmpty ? 'Nothing matches that' : (unread ? 'You\'re all caught up' : 'No stories yet'), body: Jobs.I.current?.name.startsWith(Feeds.jobName) ?? false ? 'Fetching now. They appear here as they arrive.' : '', actions: [if (unread) Btn('Show read ones too', onTap: () => setState(() => unread = false))]))
                else if (section.isEmpty && text.isEmpty && only.isEmpty && !newest)
                  ..._front(all, secs.map((s) => s.name).toList(), side, inner)
                else
                  ..._section(all, side, inner),
                const SliverToBoxAdapter(child: SizedBox(height: 60)),
              ],
            ),
          );
        },
      );
    },
  );

  Widget _head(List<({String name, bool hidden})> secs, double w, List<Feed> fs) {
    final d = DateTime.now(), last = Feeds.I.lastFetch;
    const days = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
    const long = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
    final date = Text('${days[d.weekday - 1]} ${d.day} ${long[d.month - 1]}', style: hs(w < 700 ? 27 : 34));
    final tools = Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
      if (last != null) Text('Fetched ${ago(last)}', style: ts(c: tk.faint, size: lk.uiSize - 1)),
      if (w >= 640 && w < 1180) SizedBox(width: 220, child: Field(controller: q, hint: 'Search the news', icon: Icons.search, onChanged: (v) => setState(() => text = v), onClear: () => setState(() => text = ''))),
      Pick<String>(value: Settings.I.s('newsSort', 'popular'), items: const {'popular': 'Most popular', 'newest': 'Newest'}, onChange: (v) { Settings.I.set('newsSort', v); setState(() {}); }),
      if (section.isEmpty) Pick<String>(value: only, items: {'': 'All sources', for (final f in fs) if (!f.muted) f.uid: f.title}, onChange: (v) => _only(v)),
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
        if (w < 1180) ...[date, const SizedBox(height: 8), tools] else Row(crossAxisAlignment: CrossAxisAlignment.end, children: [Expanded(child: date), SizedBox(width: 220, child: Field(controller: q, hint: 'Search the news', icon: Icons.search, onChanged: (v) => setState(() => text = v), onClear: () => setState(() => text = ''))), const SizedBox(width: 12), tools]),
        const SizedBox(height: 10),
        const Rule(double_: true),
        Tabs(value: section, big: true, items: [('', 'All', null), for (final s in secs) (s.name, s.name, null)], onChange: (v) => setState(() { section = v; only = ''; if (c.hasClients) c.jumpTo(0); })),
        const Rule(),
        if (section.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: () {
              final chips = <Widget>[
                for (final f in fs) if (f.section == section && !f.muted) _SourceChip(f, on: only == f.uid, dim: only.isNotEmpty && only != f.uid, onTap: () => _only(only == f.uid ? '' : f.uid)),
                if (only.isNotEmpty) Btn.ghost('Show all', dense: true, onTap: () => _only('')),
              ];
              return w < 640 ? SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(spacing: 6, children: chips)) : Wrap(spacing: 6, runSpacing: 6, children: chips);
            }(),
          ),
      ],
    );
  }

  void _only(String v) => setState(() {
    only = v;
    if (c.hasClients) c.jumpTo(0);
  });

  /// The lead, its neighbours, then a block for each section.
  List<Widget> _front(List<Story> all, List<String> secs, double side, double w) {
    final used = <String>{};
    final top = _top(all, w, used);
    final out = <Widget>[];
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
    out.add(SliverPadding(padding: EdgeInsets.fromLTRB(side, 18, side, 0), sliver: SliverToBoxAdapter(child: top)));
    for (final sec in secs) {
      final n = _cols(w), l = all.where((s) => s.section == sec && !used.contains(s.uid)).toList();
      if (l.isEmpty) continue;
      final rows = _rows(l, n, w).take(n == 1 ? 5 : 2).toList();
      out.add(
        SliverPadding(
          padding: EdgeInsets.fromLTRB(side, 34, side, 0),
          sliver: SliverToBoxAdapter(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Rule(double_: true),
              Hover(onTap: () => setState(() { section = sec; c.jumpTo(0); }), builder: (h) => Padding(padding: const EdgeInsets.symmetric(vertical: 9), child: Row(children: [Text(sec, style: hs(25)), const SizedBox(width: 10), Text('All of $sec', style: ts(c: h ? tk.text : tk.faint)), Icon(Icons.chevron_right, size: 17, color: h ? tk.text : tk.faint)]))),
              ...rows,
            ]),
          ),
        ),
      );
    }
    return out;
  }

  static int _cols(double w) => w > 1320 ? 4 : (w > 1000 ? 3 : (w > 640 ? 2 : 1));

  /// The opening block: one big story, three with pictures, and a column of headlines. What it shows is added to [used].
  Widget _top(List<Story> l, double w, Set<String> used) {
    final lead = l.take(8).where((s) => s.image.isNotEmpty).firstOrNull ?? l.first;
    used.add(lead.uid);
    List<Story> next(int n, {bool pic = false}) {
      final x = l.where((s) => !used.contains(s.uid) && (!pic || s.image.isNotEmpty)).take(n).toList();
      used.addAll(x.map((s) => s.uid));
      return x;
    }

    final box = LeadStory(lead, wide: w > 720);
    if (w <= 640) return Column(children: [box, const SizedBox(height: 6), for (final s in next(4)) StoryRow(s, picture: true)]);
    Widget rows(List<Story> x) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [for (final (i, s) in x.indexed) StoryRow(s, first: i == 0)]);
    if (w <= 1000) return _Cells([box, rows(next(5))], flex: const [60, 40]);
    final mid = next(2, pic: true), side = next(w > 1320 ? 6 : 5);
    if (mid.isEmpty) return _Cells([box, rows(side)], flex: const [66, 34]);
    return _Cells([box, Column(crossAxisAlignment: CrossAxisAlignment.start, children: [for (final (i, s) in mid.indexed) StoryRow(s, tall: true, picture: true, first: i == 0)]), rows(side)], flex: const [52, 26, 22]);
  }

  /// A whole section (or one source, or a search): the opening block, then rows of big pictures.
  List<Widget> _section(List<Story> l, double side, double w) {
    final used = <String>{}, top = _top(l, w, used);
    final rows = _rows(l.where((s) => !used.contains(s.uid)).toList(), _cols(w), w);
    return [
      SliverPadding(padding: EdgeInsets.fromLTRB(side, 18, side, 0), sliver: SliverToBoxAdapter(child: top)),
      SliverPadding(padding: EdgeInsets.fromLTRB(side, 20, side, 0), sliver: SliverList.builder(itemCount: rows.length, itemBuilder: (_, i) => rows[i])),
    ];
  }

  /// Rows that line up: big pictures across, and stories without a picture gathered into rows of their own.
  /// The order stays as it was, give or take a row.
  List<Widget> _rows(List<Story> l, int n, double w) {
    if (n == 1) return [for (final (i, s) in l.indexed) StoryRow(s, picture: true, tall: i % 5 == 0 && s.image.isNotEmpty)];
    final out = <Widget>[], pics = <Story>[], words = <Story>[];
    void row(List<Story> x, {required bool tall}) {
      out.add(_Cells([for (final s in x) StoryRow(s, picture: tall, tall: tall, rule: false), for (var k = x.length; k < n; k++) null], rule: true));
      x.clear();
    }

    for (final s in l) {
      (s.image.isEmpty ? words : pics).add(s);
      if (pics.length == n) row(pics, tall: true);
      if (words.length == n) row(words, tall: false);
    }
    if (pics.isNotEmpty) row(pics, tall: true);
    if (words.isNotEmpty) row(words, tall: false);
    return out;
  }
}

/// Columns side by side with a line between them. Each is as tall as it needs to be: nothing is measured
/// beforehand, because pictures can't say their height until they're drawn (that's what made rows overlap).
class _Cells extends StatelessWidget {
  const _Cells(this.kids, {this.flex, this.rule = false});
  final List<Widget?> kids;
  final List<int>? flex;
  final bool rule;
  static const gap = 41.0;
  @override
  Widget build(BuildContext context) {
    List<Widget> across(Widget Function(int) cell, Widget Function(int) between) => [for (var k = 0; k < kids.length; k++) ...[if (k > 0) SizedBox(width: gap, child: between(k)), Expanded(flex: flex?[k] ?? 1, child: cell(k))]];
    final line = Container(width: 1, color: tk.line);
    return Container(
      decoration: rule ? BoxDecoration(border: Border(bottom: BorderSide(color: tk.line))) : null,
      child: Stack(children: [
        Positioned.fill(child: Padding(padding: EdgeInsets.symmetric(vertical: rule ? 14 : 0), child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: across((_) => const SizedBox.shrink(), (k) => kids[k] == null ? const SizedBox.shrink() : Center(child: line))))),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: across((k) => kids[k] ?? const SizedBox.shrink(), (_) => const SizedBox.shrink())),
      ]),
    );
  }
}

/// A source and its colour. Press it to see only that source.
class _SourceChip extends StatelessWidget {
  const _SourceChip(this.f, {required this.on, required this.dim, required this.onTap});
  final Feed f;
  final bool on, dim;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final col = sourceColor(f.uid);
    return Tooltip(
      message: on ? 'Show every source again' : 'Only ${f.title}',
      child: Hover(
        onTap: onTap,
        builder: (h) => Container(
          constraints: BoxConstraints(minHeight: isPhone ? 36 : 28), padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
          decoration: BoxDecoration(color: on ? col.withValues(alpha: 0.16) : (h ? tk.raised : null), borderRadius: radius, border: Border.all(color: on ? col : tk.line2)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Container(width: 8, height: 8, margin: const EdgeInsets.only(right: 7), decoration: BoxDecoration(color: dim && !h ? col.withValues(alpha: 0.5) : col, shape: BoxShape.circle)),
            Text(f.title, style: ts(c: on || h ? tk.text : (dim ? tk.faint : tk.sec))),
          ]),
        ),
      ),
    );
  }
}

/// Opens the front page at a section, and at one source in it.
void showSection(String section, {String only = ''}) {
  _FrontPageState.section = section;
  _FrontPageState.only = only;
  Feeds.I.changed();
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
    MenuRow('only', 'Only show ${s.feedTitle}', icon: Icons.filter_alt_outlined),
    MenuRow('source', 'Mute ${s.feedTitle}', icon: Icons.block),
  ]);
  final v = r?.v ?? '';
  if (v.startsWith('also:')) Nav.I.open(Reading.story(v.substring(5)));
  switch (v) {
    case 'keep':
      saveLink(s.url, title: s.title, source: 'news');
    case 'only':
      _FrontPageState.only = s.feed;
      Feeds.I.changed();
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

/// The source, in its own colour: a filled dot until you've read it, a ring after.
Widget _by(Story s, {double? size}) => Row(children: [
  SourceDot(s.feed, hollow: s.read),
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
      if (s.image.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 14), child: AspectRatio(aspectRatio: 16 / 9, child: Pic(s.image, from: s.url, fallback: NoPic(s.feedTitle, 'article')))),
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
  const StoryRow(this.s, {super.key, this.picture = false, this.tall = false, this.rule = true, this.first = false});
  final Story s;

  /// [first] in its column: it starts level with the ones beside it.
  final bool picture, tall, rule, first;
  @override
  Widget build(BuildContext context) => Hover(
    onTap: () => openStory(s), onRight: (o) => storyMenu(context, s, o), onLong: () => storyMenu(context, s, null),
    builder: (h) {
      final title = Text(s.title, style: hs(tall ? 21 : 18.5, h: 1.16, c: s.read && !h ? tk.sec : tk.text).copyWith(decoration: h ? TextDecoration.underline : null, decorationThickness: 1), maxLines: 5, overflow: TextOverflow.ellipsis);
      final pic = picture && s.image.isNotEmpty;
      return Container(
        width: double.infinity, padding: EdgeInsets.only(top: first ? 0 : 13, bottom: 13), decoration: rule ? BoxDecoration(border: Border(bottom: BorderSide(color: tk.line))) : null,
        child: tall
            ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [if (pic) Padding(padding: const EdgeInsets.only(bottom: 10), child: AspectRatio(aspectRatio: 16 / 9, child: Pic(s.image, from: s.url, fallback: NoPic(s.feedTitle, 'article')))), title, const SizedBox(height: 6), _by(s)])
            : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [title, if (!pic && s.summary.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 5), child: Text(s.summary, style: ts(c: tk.sec, size: lk.uiSize - 0.5), maxLines: 2, overflow: TextOverflow.ellipsis)), const SizedBox(height: 6), _by(s)])),
                if (pic) Padding(padding: const EdgeInsets.only(left: 14), child: Pic(s.image, from: s.url, width: 124, height: 82)),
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
