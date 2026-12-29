import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../core/catalog.dart';
import '../core/feeds.dart';
import '../core/model.dart';
import '../core/paths.dart';
import '../core/platform.dart';
import '../core/urls.dart';
import 'browser.dart';
import 'nav.dart';
import 'pic.dart';
import 'widgets.dart';

const kill = 'https://kill-the-newsletter.com/';

class SourcesPage extends StatefulWidget {
  const SourcesPage({super.key});
  @override
  State<SourcesPage> createState() => _SourcesPageState();
}

class _SourcesPageState extends State<SourcesPage> {
  static String tab = 'mine';
  final TextEditingController url = TextEditingController();
  bool busy = false;

  Future<void> find() async {
    final t = url.text.trim();
    if (t.isEmpty || busy) return;
    setState(() => busy = true);
    try {
      final l = await Feeds.find(t);
      if (!mounted) return;
      if (l.isEmpty) return toast('No feed was found there. For a newsletter without one, see "Newsletters by email" under Discover.', bad: true);
      var pick = l.first;
      if (l.length > 1) {
        final r = await menuAt<FoundFeed>(context, title: 'This site has several', [for (final x in l) MenuRow(x, x.feed.title.isEmpty ? x.url : x.feed.title, note: '${x.url} · ${plural(x.feed.stories.length, 'story', 'stories')}')]);
        if (r == null) return;
        pick = r.v;
      }
      if (!mounted) return;
      if (Feeds.I.has(pick.url)) return toast('That\'s already one of your sources.');
      final sec = await askSection(context, pick.feed.title);
      if (sec == null) return;
      Feeds.I.add(pick.url, title: pick.feed.title.isEmpty ? hostOf(pick.url) : pick.feed.title, section: sec, site: pick.feed.site);
      url.clear();
      toast('Added ${pick.feed.title} to $sec');
    } catch (e) {
      toast('That address couldn\'t be read. $e', bad: true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Feeds.I,
    builder: (_, _) {
      final fs = Feeds.I.feeds();
      return PageScroll(width: 980, children: [
        Text('Sources', style: hs(isPhone ? 30 : 38)),
        const SizedBox(height: 14),
        Row(children: [Expanded(child: Field(controller: url, hint: 'Add a site, blog or newsletter by its address', icon: Icons.add_link, onSubmit: (_) => find())), const SizedBox(width: 8), Btn.main(busy ? 'Looking…' : 'Find its feed', onTap: busy ? null : find)]),
        if (busy) const Padding(padding: EdgeInsets.only(top: 8), child: Bar(null, height: 3)),
        const SizedBox(height: 14),
        Tabs(value: tab, big: true, items: [('mine', 'Yours', fs.length), ('discover', 'Discover', null), ('sections', 'Sections', null), ('mute', 'Muted words', null)], onChange: (v) => setState(() => tab = v)),
        const Rule(double_: true),
        const SizedBox(height: 8),
        ...switch (tab) { 'discover' => [const DiscoverList()], 'sections' => _sections(), 'mute' => _mute(), _ => _mine(fs) },
      ]);
    },
  );

  List<Widget> _mine(List<Feed> fs) => [
    if (fs.isEmpty) Padding(padding: const EdgeInsets.symmetric(vertical: 30), child: Empty('No sources yet', actions: [Btn.main('See suggestions', onTap: () => setState(() => tab = 'discover'))])),
    for (final s in Feeds.I.sections)
      if (fs.any((f) => f.section == s.name)) ...[
        Padding(padding: const EdgeInsets.only(top: 18, bottom: 4), child: Text(s.name, style: hs(22))),
        for (final f in fs.where((f) => f.section == s.name)) _FeedRow(f),
      ],
    const SizedBox(height: 26),
    Wrap(spacing: 8, runSpacing: 8, children: [
      Btn('Bring in an OPML file', icon: Icons.file_open_outlined, tip: 'The list of feeds another reader exports', onTap: () async {
        final r = await FilePicker.pickFiles(dialogTitle: 'Choose an OPML file', type: FileType.any);
        if (r.isEmpty) return;
        try {
          final n = Feeds.I.importOpml(utf8.decode(await r.first.readAsBytes(), allowMalformed: true));
          toast(n == 0 ? 'There was nothing new in that file.' : 'Added ${plural(n, 'source')}');
        } catch (e) {
          toast('That file couldn\'t be read as OPML.', bad: true);
        }
      }),
      if (fs.isNotEmpty && !isPhone) Btn('Export as OPML', icon: Icons.ios_share, onTap: () async {
        final d = await pickFolder('Where should the file go?');
        if (d == null) return;
        final path = uniquePath(p.join(d, 'Alcove sources.opml'));
        await File(path).writeAsString(Feeds.I.exportOpml());
        toast('Saved ${p.basename(path)}');
      }),
    ]),
  ];

  List<Widget> _sections() {
    final l = Feeds.I.sections;
    void set(List<({String name, bool hidden})> n) => Feeds.I.sections = n;
    void move(int a, int b) {
      final n = [...l], x = n.removeAt(a);
      set(n..insert(b, x));
    }

    return [
      const SizedBox(height: 6),
      for (var k = 0; k < l.length; k++)
        Container(
          padding: const EdgeInsets.symmetric(vertical: 6), decoration: BoxDecoration(border: Border(bottom: BorderSide(color: tk.line))),
          child: Row(children: [
            Expanded(child: Text(l[k].name, style: hs(20, c: l[k].hidden ? tk.faint : tk.text))),
            IconBtn(Icons.arrow_upward, tip: 'Earlier', onTap: k == 0 ? null : () => move(k, k - 1)),
            IconBtn(Icons.arrow_downward, tip: 'Later', onTap: k == l.length - 1 ? null : () => move(k, k + 1)),
            IconBtn(l[k].hidden ? Icons.visibility_off_outlined : Icons.visibility_outlined, tip: l[k].hidden ? 'Show on the front page' : 'Hide from the front page', onTap: () => set([for (var j = 0; j < l.length; j++) j == k ? (name: l[j].name, hidden: !l[j].hidden) : l[j]])),
            IconBtn(Icons.edit_outlined, tip: 'Rename', onTap: () async {
              final n = await ask(context, 'Rename ${l[k].name}', initial: l[k].name);
              if (n != null && n.isNotEmpty && n != l[k].name) Feeds.I.renameSection(l[k].name, n);
            }),
            IconBtn(Icons.close, tip: 'Remove (only when it\'s empty)', onTap: Feeds.I.feeds().any((f) => f.section == l[k].name) ? null : () => set([...l]..removeAt(k))),
          ]),
        ),
      const SizedBox(height: 14),
      Align(alignment: Alignment.centerLeft, child: Btn('Add a section', icon: Icons.add, onTap: () async {
        final n = await ask(context, 'New section', hint: 'Books');
        if (n != null && n.isNotEmpty && !l.any((s) => s.name == n)) set([...l, (name: n, hidden: false)]);
      })),
    ];
  }

  List<Widget> _mute() => [
    Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text('Stories with these words in the headline or summary don\'t show anywhere. Right-click (or hold) a headline to mute a word from it.', style: ts(c: tk.sec, h: 1.5))),
    Wrap(spacing: 6, runSpacing: 6, children: [for (final w in Feeds.I.muteWords) Chip1(w, onClose: () => Feeds.I.muteWords = Feeds.I.muteWords.where((x) => x != w).toList())]),
    const SizedBox(height: 14),
    Align(alignment: Alignment.centerLeft, child: Btn('Mute a word or phrase', icon: Icons.add, onTap: () async {
      final n = await ask(context, 'Mute', hint: 'A word, name or phrase', yes: 'Mute');
      if (n != null && n.isNotEmpty && !Feeds.I.muteWords.contains(n)) Feeds.I.muteWords = [...Feeds.I.muteWords, n];
    })),
  ];
}

Future<String?> askSection(BuildContext c, String title, {String now = ''}) async {
  final r = await menuAt<String>(c, title: 'Which section is ${title.isEmpty ? 'it' : title} for?', [for (final s in Feeds.I.sections) MenuRow(s.name, s.name, on: s.name == now), MenuRow('+', 'A new section…', icon: Icons.add, line: true)]);
  if (r == null) return null;
  if (r.v != '+') return r.v;
  if (!c.mounted) return null;
  final n = await ask(c, 'New section', hint: 'Books');
  return n == null || n.isEmpty ? null : n;
}

class _FeedRow extends StatelessWidget {
  const _FeedRow(this.f);
  final Feed f;
  @override
  Widget build(BuildContext context) {
    Future<void> menu([Offset? at]) async {
      final r = await menuAt<String>(context, at: at, title: f.title, [
        MenuRow('section', 'Move to another section', icon: Icons.drive_file_move_outline, note: f.section),
        MenuRow('name', 'Rename', icon: Icons.edit_outlined),
        MenuRow('mute', f.muted ? 'Show its stories again' : 'Mute it', icon: Icons.volume_off_outlined, note: f.muted ? '' : 'Its stories stay off the front page'),
        MenuRow('site', 'Open its site', icon: Icons.open_in_new),
        MenuRow('now', 'Fetch it now', icon: Icons.refresh),
        MenuRow('del', 'Unsubscribe', icon: Icons.delete_outline, danger: true, line: true),
      ]);
      switch (r?.v) {
        case 'section':
          if (!context.mounted) return;
          final s = await askSection(context, f.title, now: f.section);
          if (s != null) Feeds.I.set(f.uid, {'section': s});
        case 'name':
          if (!context.mounted) return;
          final n = await ask(context, 'Rename', initial: f.title);
          if (n != null && n.isNotEmpty) Feeds.I.set(f.uid, {'title': n});
        case 'mute':
          Feeds.I.set(f.uid, {'muted': f.muted ? 0 : 1});
        case 'site':
          openOutside(f.site.isEmpty ? Uri.parse(f.url).origin : f.site);
        case 'now':
          Feeds.I.refresh(only: {f.uid});
        case 'del':
          Feeds.I.remove(f);
          toast('Unsubscribed from ${f.title}', action: 'Undo', onAction: () => Feeds.I.add(f.url, title: f.title, section: f.section, site: f.site, kind: f.kind));
      }
    }

    return Hover(
      onTap: () => navKey.currentState?.push(MaterialPageRoute<void>(builder: (_) => _FeedPage(f))),
      onRight: menu,
      builder: (h) => Container(
        color: h ? tk.panel : null, padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
        child: Row(children: [
          SourceDot(f.uid),
          const SizedBox(width: 4),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(f.title, style: ts(w: FontWeight.w600, c: f.muted ? tk.faint : tk.text)),
            Text(f.error.isNotEmpty ? f.error : [hostOf(f.site.isEmpty ? f.url : f.site), if (f.kind == 'letter') 'newsletter', if (f.muted) 'muted', if (f.checked != null) 'fetched ${ago(f.checked!)}'].join('  ·  '), style: ts(size: lk.uiSize - 1.5, c: f.error.isNotEmpty ? lk.warn : tk.faint)),
          ])),
          if (f.unread > 0) Text(count(f.unread), style: ts(c: lk.acc, tab: true, w: FontWeight.w600)),
          Builder(builder: (_) => IconBtn(Icons.more_vert, tip: 'More', onTap: menu)),
        ]),
      ),
    );
  }
}

class _FeedPage extends StatelessWidget {
  const _FeedPage(this.f);
  final Feed f;
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: tk.ground,
    body: SafeArea(
      child: ListenableBuilder(
        listenable: Feeds.I,
        builder: (_, _) {
          final l = Feeds.I.stories(feed: f.uid, grouped: false, limit: 300);
          return Column(children: [
            Padding(padding: const EdgeInsets.all(8), child: Row(children: [IconBtn(Icons.arrow_back, tip: 'Back', onTap: () => Navigator.pop(context)), const SizedBox(width: 8), Expanded(child: Text(f.title, style: hs(22), maxLines: 1, overflow: TextOverflow.ellipsis)), Btn.ghost('Mark all read', onTap: () => Feeds.I.mark(l, true))])),
            const Rule(),
            Expanded(
              child: l.isEmpty
                  ? Empty('Nothing from ${f.title} yet', body: f.error)
                  : LayoutBuilder(builder: (_, b) {
                      final side = b.maxWidth > 860 ? (b.maxWidth - 800) / 2 : 16.0;
                      return Smooth(builder: (c) => ListView.builder(controller: c, padding: EdgeInsets.symmetric(horizontal: side), itemCount: l.length, itemBuilder: (_, i) => _Line(l[i])));
                    }),
            ),
          ]);
        },
      ),
    ),
  );
}

class _Line extends StatelessWidget {
  const _Line(this.s);
  final Story s;
  @override
  Widget build(BuildContext context) => Hover(
    onTap: () {
      Navigator.pop(context);
      Nav.I.open(Reading.story(s.uid));
    },
    builder: (h) => Container(
      width: double.infinity, padding: const EdgeInsets.symmetric(vertical: 12), decoration: BoxDecoration(border: Border(bottom: BorderSide(color: tk.line))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(s.title, style: hs(19, c: s.read && !h ? tk.sec : tk.text)), const SizedBox(height: 4), Text('${s.read ? '' : '● '}${ago(s.published)}', style: ts(size: lk.uiSize - 1.5, c: s.read ? tk.faint : lk.acc))]),
    ),
  );
}

class DiscoverList extends StatefulWidget {
  const DiscoverList({super.key, this.picking = false});
  final bool picking;
  @override
  State<DiscoverList> createState() => _DiscoverListState();
}

class _DiscoverListState extends State<DiscoverList> {
  final Set<String> ticked = {};
  void add(Iterable<Suggestion> l) {
    Feeds.I.addAll([for (final s in l) (url: s.url, title: s.title, section: s.section, site: s.page, kind: s.letter ? 'letter' : 'feed')]);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (widget.picking && ticked.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 10), child: Btn.main('Start with these ${ticked.length}', icon: Icons.check, onTap: () => add(suggestions.where((s) => ticked.contains(s.url))))),
      for (final sec in sectionNames) ...[
        Padding(padding: const EdgeInsets.only(top: 18, bottom: 2), child: Text(sec, style: hs(24))),
        for (final s in suggestions.where((s) => s.section == sec && (!widget.picking || s.url.isNotEmpty)))
          _row(s),
      ],
      if (!widget.picking) ...[
        const SizedBox(height: 30),
        const Rule(double_: true),
        Padding(padding: const EdgeInsets.only(top: 12, bottom: 8), child: Text('Newsletters by email', style: hs(24))),
        Text('Some newsletters only come by email. Kill the Newsletter (free, and nothing to do with Alcove) turns one into a feed:\n\n1.  Open it below, type the newsletter\'s name, and press its Create button.\n2.  It gives you an email address and a feed address.\n3.  Sign up to the newsletter with that email address, not your own.\n4.  Paste the feed address into "Add a site" at the top of this page.\n\nAnyone who knows the feed address can read what arrives there, so only use it for ordinary newsletters.', style: ts(c: tk.sec, h: 1.55)),
        const SizedBox(height: 12),
        Btn('Open Kill the Newsletter', icon: Icons.mail_outline, onTap: () => openBrowser(kill)),
      ] else ...[
        const SizedBox(height: 18),
        Btn.main(ticked.isEmpty ? 'Tick a few to start' : 'Start with these ${ticked.length}', onTap: ticked.isEmpty ? null : () => add(suggestions.where((s) => ticked.contains(s.url)))),
      ],
    ],
  );

  Widget _row(Suggestion s) {
    final have = Feeds.I.has(s.url), on = ticked.contains(s.url);
    void tap() => setState(() => on ? ticked.remove(s.url) : ticked.add(s.url));
    return Hover(
      onTap: widget.picking ? tap : null,
      builder: (h) => Container(
        padding: const EdgeInsets.symmetric(vertical: 8), decoration: BoxDecoration(color: h && widget.picking ? tk.panel : null, border: Border(bottom: BorderSide(color: tk.line))),
        child: Row(children: [
          if (widget.picking) Padding(padding: const EdgeInsets.only(right: 8), child: Tick(on, onTap: tap)),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(s.title, style: ts(w: FontWeight.w600)), Text('${s.about}${s.letter ? ' · newsletter' : ''}', style: ts(c: tk.sec, size: lk.uiSize - 1))])),
          const SizedBox(width: 10),
          if (!widget.picking)
            s.url.isEmpty
                ? Btn('Email only', dense: true, tip: 'It has no feed. See "Newsletters by email" below.', icon: Icons.open_in_new, onTap: () => openBrowser(s.page, why: 'This newsletter only comes by email. Sign up with an address from Kill the Newsletter to read it in Alcove.'))
                : have
                ? Text('Added', style: ts(c: tk.faint))
                : Btn('Add', dense: true, icon: Icons.add, onTap: () { add([s]); toast('Added ${s.title}'); }),
        ]),
      ),
    );
  }
}
