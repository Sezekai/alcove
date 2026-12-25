import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../core/adblock.dart';
import '../core/dead_links.dart';
import '../core/firefox.dart';
import '../core/jobs.dart';
import '../core/log.dart';
import '../core/model.dart';
import '../core/page_browser.dart';
import '../core/paths.dart';
import '../core/platform.dart';
import '../core/raindrop.dart';
import '../core/saver.dart';
import '../core/settings.dart';
import '../core/single_file.dart';
import '../core/storage.dart';
import '../core/store.dart';
import '../core/sync.dart';
import 'actions.dart';
import 'browser.dart';
import 'html_view.dart';
import 'inbox.dart';
import 'nav.dart';
import 'pic.dart';
import 'reader.dart';
import 'update_ui.dart';
import 'widgets.dart';

Settings get st => Settings.I;

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  static String at = 'saving';
  @override
  Widget build(BuildContext context) {
    final tabs = [('saving', 'Saving', null), ('bookmarks', 'Bookmarks', null), ('phone', isPhone ? 'Connection' : 'Phone', null), ('news', 'News', null), ('look', 'Look', null), ('storage', 'Storage', null), ('about', 'About', null)];
    return ListenableBuilder(
      listenable: Listenable.merge([st, Look.I, Nav.I, Store.I, SyncServer.I, SyncClient.I]),
      builder: (_, _) {
        if (Nav.I.settingsAt.isNotEmpty) {
          at = Nav.I.settingsAt;
          Nav.I.settingsAt = '';
        }
        return PageScroll(width: 820, children: [
        Text('Settings', style: hs(isPhone ? 30 : 38)),
        const SizedBox(height: 10),
        Tabs(value: at, big: true, items: [for (final (a, b, c) in tabs) (a, b, c)], onChange: (v) => setState(() => at = v)),
        const Rule(double_: true),
        const SizedBox(height: 10),
        ...switch (at) { 'bookmarks' => _bookmarks(), 'phone' => isPhone ? _connection() : _phone(), 'news' => _news(), 'look' => _look(), 'storage' => [const StorageList()], 'about' => _about(), _ => _saving() },
        ]);
      },
    );
  }

  Widget head(String s) => Padding(padding: const EdgeInsets.only(top: 22, bottom: 4), child: Text(s, style: hs(22)));
  Widget note(String s) => Padding(padding: const EdgeInsets.only(bottom: 6), child: Text(s, style: ts(c: tk.sec, h: 1.5)));

  List<Widget> _saving() => [
    head('What\'s kept'),
    Toggle(label: 'Keep the full page as well', note: 'Each article is saved twice: a clean reading version, and the whole page as it looked. Threads and posts only have the clean one.', on: st.fullPages, onChange: (v) => st.set('fullPages', v)),
    const SingleFileBox(),
    if (st.fullPages) Toggle(label: 'Also keep the phone version of every page', note: 'Most full pages already rearrange themselves for the phone. Turn this on only for sites that don\'t, or do it per page from its menu.', on: st.phoneVersion, onChange: (v) => st.set('phoneVersion', v)),
    if (st.fullPages && !st.phoneVersion) SetRow('Sites that always get a phone version', note: st.phoneSites.isEmpty ? 'None' : st.phoneSites.join(', '), child: Btn('Change…', onTap: () async {
      final t = await ask(context, 'Sites that always get a phone version', body: 'One site on each line, such as pcgamer.com.', initial: st.phoneSites.join('\n'), lines: 8, yes: 'Keep');
      if (t != null) st.set('phoneSites', [for (final l in t.split(RegExp(r'[\s,]+'))) if (l.contains('.')) l.replaceFirst(RegExp(r'^(https?://)?(www\.)?'), '').split('/').first.toLowerCase()]);
    })),
    Toggle(label: 'Keep replies with posts', note: 'Replies on X and comments on Instagram, as many as load at first, and more when you ask. X\'s rules don\'t allow programs to use its site, so an account used here could be suspended. Turning this off, or signing in with a second account, avoids that.', on: st.replies, onChange: (v) => st.set('replies', v)),
    head('Speed'),
    SetRow('Sites saved from at once', note: 'Only ever one page at a time from each site.', child: Stepper1(value: st.atOnce.toDouble(), min: 1, max: 3, step: 1, onChange: (v) => st.set('atOnce', v.toInt()))),
    SetRow('Pause between pages of one site', child: Stepper1(value: st.gapSeconds.toDouble(), min: 3, max: 30, step: 1, unit: ' s', onChange: (v) => st.set('gapSeconds', v.toInt()))),
    head('Sites'),
    SetRow('Signed-in sites', note: 'Sign in here to X, Instagram or a private forum, and saving uses it. Sign-ins stay on this ${isPhone ? 'phone' : 'PC'}.', child: Btn('Open a site to sign in', icon: Icons.public, onTap: canBrowse ? () async {
      final u = await ask(context, 'Sign in to a site', initial: 'https://x.com/login', yes: 'Open');
      if (u != null && u.isNotEmpty) await openBrowser(u.contains('://') ? u : 'https://$u', why: 'Sign in, then close this. Saving uses the same sign-in.');
    } : null)),
    SetRow('Ads and cookie notices', note: AdBlock.I.rules == 0 ? 'The lists are fetched the first time something is saved.' : '${count(AdBlock.I.rules)} rules, from the EasyList lists', child: Btn('Update the lists', onTap: () => Jobs.I.add(Job('Updating the ad lists', (j) async { await AdBlock.I.refresh(force: true); if (mounted) setState(() {}); return 'Ad lists updated'; })))),
    if (Store.I.db.raw.select("SELECT uid FROM prefs WHERE uid LIKE 'hide:%' AND value NOT IN ('','[]')") case final hidden when hidden.isNotEmpty) ...[
      SetRow('Parts hidden by hand', note: 'Left out of everything saved from these sites. Press × to show them again.', child: Wrap(spacing: 6, runSpacing: 6, children: [for (final r in hidden) Chip1('${r['uid']}'.substring(5), onClose: () { Saver.I.showParts('${r['uid']}'.substring(5)); setState(() {}); })])),
    ],
    if (isPhone) ...[head('Saving in the background'), note('Honor phones stop apps that work in the background. To let long saves finish: open the phone\'s Settings → Battery → App launch, find Alcove, turn off "Manage automatically", and allow all three switches. A save that\'s stopped always carries on from the same page.')],
    head('Pages that have gone'),
    SetRow('Look for dead links', note: DeadLinks.lastText, child: Btn('Check now', onTap: DeadLinks.check)),
    if (!isPhone) ...[
      head('EPUBs'),
      SetRow('Folder for EPUBs', note: st.s('epubFolder').isEmpty ? 'Not chosen yet. Pick one that\'s in Sable, and they show up there.' : st.s('epubFolder'), child: Btn('Choose…', onTap: () async { final d = await pickFolder('Where should EPUBs go?'); if (d != null) st.set('epubFolder', d); })),
    ],
  ];

  List<Widget> _bookmarks() => [
    head('Raindrop'),
    if (!Raindrop.I.connected) ...[
      note('Alcove reads your bookmarks and never changes anything in Raindrop.'),
      Wrap(spacing: 8, runSpacing: 8, children: [Btn.main('Connect Raindrop', onTap: () => connectRaindrop(context)), Btn('Raindrop\'s settings page', icon: Icons.open_in_new, onTap: () => openOutside(Raindrop.settingsPage))]),
    ] else ...[
      SetRow('Connected', note: Raindrop.I.lastCheck == null ? 'Not checked yet' : 'Checked ${ago(Raindrop.I.lastCheck!)}: ${Raindrop.I.lastResult}. Checked every 30 minutes while Alcove is open.', child: Wrap(spacing: 8, runSpacing: 8, children: [Btn('Check now', icon: Icons.refresh, onTap: () => Raindrop.I.check()), Btn.ghost('Disconnect', onTap: () async { if (await confirm(context, 'Disconnect Raindrop?', 'The token is forgotten on this device. What\'s in the inbox and library stays.', yes: 'Disconnect')) { Raindrop.I.disconnect(); setState(() {}); } })])),
      SetRow('Look at every bookmark again', note: 'Skipped ones stay skipped.', child: Btn('Look again', onTap: () => Raindrop.I.check(all: true))),
    ],
    if (!isPhone) ...[
      head('Firefox'),
      SetRow(Firefox.done ? 'The import is finished' : 'Bring in the few you want', note: Firefox.done ? 'Alcove doesn\'t look at Firefox any more.' : 'A one-time import: tick what to keep, and the rest are forgotten.', child: Btn(Firefox.open ? 'Carry on picking' : (Firefox.done ? 'Do it again' : 'Start'), onTap: () => Nav.I.go(PageId.firefox))),
    ],
    head('Start over'),
    SetRow('Forget what I skipped', note: 'Skipped bookmarks go back under Older, to decide again.', child: Btn.danger('Forget…', onTap: () async {
      final n = Store.I.inboxCounts().skipped;
      if (n == 0) return toast('Nothing is skipped.');
      if (!await confirm(context, 'Forget ${plural(n, 'skipped bookmark')}?', 'They go back to the inbox under Older. Nothing changes in Raindrop.', yes: 'Forget')) return;
      final db = Store.I.db;
      db.tx(() { for (final r in db.raw.select("SELECT uid FROM inbox WHERE state='skipped'")) { db.put('inbox', r['uid'] as String, {'state': 'waiting', 'fresh': 0, 'decided': null}); } });
      Store.I.changed();
      toast('${plural(n, 'bookmark')} back in the inbox');
    })),
  ];

  List<Widget> _phone() {
    final s = SyncServer.I..ensureLoaded();
    return [
      head('Pair the phone'),
      note('Open Alcove on the phone, on the same Wi-Fi, and go to Settings → Connection. Type this code there. Everything goes straight between the two; nothing passes through the internet.'),
      Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: Wrap(spacing: 18, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [SelectableText('${s.code.substring(0, 3)} ${s.code.substring(3)}', style: ts(size: 40, w: FontWeight.w600, tab: true).copyWith(letterSpacing: 3)), Btn('New code', icon: Icons.refresh, onTap: s.newCode)])),
      if (s.problem != null) Text(s.problem!, style: ts(c: lk.warn)),
      FutureBuilder(future: s.addresses(), builder: (_, a) => note(a.data == null || a.data!.isEmpty ? '' : 'If the phone can\'t find this PC, type its address: ${a.data!.join(' or ')}')),
      head('Paired phones'),
      if (s.phones.isEmpty) note('None yet.'),
      for (final ph in s.phones) SetRow(ph.name, note: 'Last seen ${ago(DateTime.fromMillisecondsSinceEpoch(ph.lastSeen))}', child: Btn.ghost('Unpair', onTap: () => s.removePhone(ph))),
      Toggle(label: 'Let the phone connect', on: s.enabled, onChange: s.setEnabled),
    ];
  }

  List<Widget> _connection() {
    final c = SyncClient.I;
    if (!c.paired) return [const PairBox()];
    final big = SyncClient.I.missing.where((i) => !SyncClient.wanted(i)).toList();
    return [
      head(c.pcName),
      Text('${c.syncing ? 'Syncing…' : c.online ? 'Connected' : 'Not reachable right now'}  ·  ${c.lastResult}${c.lastSyncAt > 0 ? ', ${ago(DateTime.fromMillisecondsSinceEpoch(c.lastSyncAt))}' : ''}', style: ts(c: c.lastFailed ? lk.warn : tk.sec)),
      const SizedBox(height: 10),
      Wrap(spacing: 8, runSpacing: 8, children: [Btn.main('Sync now', icon: Icons.sync, onTap: c.syncing ? null : () => c.sync().catchError((Object e) => toast('$e', bad: true))), Btn.ghost('Unpair', onTap: () async { if (await confirm(context, 'Unpair from ${c.pcName}?', 'Everything on this phone stays. Pair again to carry on syncing.', yes: 'Unpair')) c.unpair(); })]),
      const SizedBox(height: 10),
      note('Tags, places, skips and new pages are swapped whenever both are open on the same Wi-Fi. Changes made away from home wait here until then.'),
      head('Saved pages on this phone'),
      Toggle(label: 'Download everything by itself', note: 'With pictures and full pages. Turned off, you choose page by page.', on: st.autoDownload, onChange: (v) { st.set('autoDownload', v); if (v) c.copy(); }),
      if (st.autoDownload) SetRow('What counts as big', child: Stepper1(value: st.bigMb.toDouble(), min: 10, max: 500, step: 10, unit: ' MB', onChange: (v) => st.set('bigMb', v.toInt()))),
      if (st.autoDownload) SetRow('Big ones', child: Pick(value: st.bigHow, items: const {'ask': 'Ask me first', 'text': 'Download only the text', 'all': 'Download them too'}, onChange: (v) { st.set('bigHow', v); c.copy(); })),
      if (big.isNotEmpty) ...[
        head('Waiting for you to choose'),
        for (final i in big.take(40)) Hover(onTap: () => Nav.I.open(Reading.item(i.uid)), builder: (h) => Padding(padding: const EdgeInsets.symmetric(vertical: 7), child: Row(children: [Expanded(child: Text(i.heading, style: ts(w: FontWeight.w600), maxLines: 2)), const SizedBox(width: 8), Btn(humanSize(i.size), icon: Icons.download_outlined, dense: true, onTap: () => c.want(i, 'full')), const SizedBox(width: 6), Btn.ghost('Text ${humanSize(i.textSize)}', dense: true, onTap: () => c.want(i, 'text'))]))),
      ],
    ];
  }

  List<Widget> _news() => [
    head('Stories'),
    SetRow('Clear stories after', note: 'Anything you press Keep on goes to the library and stays.', child: Stepper1(value: st.keepDays.toDouble(), min: 7, max: 120, step: 1, unit: ' days', onChange: (v) => st.set('keepDays', v.toInt()))),
    SetRow('Fetch every', note: 'While Alcove is open.', child: Pick(value: st.i('newsEvery', 30), items: const {15: '15 minutes', 30: '30 minutes', 60: 'Hour', 180: '3 hours'}, onChange: (v) => st.set('newsEvery', v))),
    if (isPhone) Toggle(label: 'Tell me about new stories', note: 'One quiet notification when new ones arrive while Alcove is open in the background.', on: st.newsNotify, onChange: (v) => st.set('newsNotify', v)),
    const SizedBox(height: 14),
    Align(alignment: Alignment.centerLeft, child: Btn('Sources, sections and muted words', icon: Icons.tune, onTap: () => Nav.I.go(PageId.sources))),
  ];

  List<Widget> _look() => [
    head('Edition'),
    Wrap(spacing: 12, runSpacing: 12, children: [
      for (final t in tones)
        Hover(
          onTap: () => lk.change(() => lk.toneId = t.id),
          builder: (h) => Container(
            width: 176, padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: t.ground, borderRadius: radius, border: Border.all(color: lk.toneId == t.id ? lk.acc : (h ? tk.sec : tk.line2), width: lk.toneId == t.id ? 2 : 1)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(t.name, style: hs(19, c: t.text)), const SizedBox(height: 7), Container(height: 2, color: t.text), const SizedBox(height: 7), Text('A line or two of text, to see how it reads.', style: ts(size: 11.5, c: t.sec)), const SizedBox(height: 8), Container(width: 40, height: 4, color: t.dark ? accents[lk.accent]!.$1 : accents[lk.accent]!.$2)]),
          ),
        ),
    ]),
    head('Accent'),
    note('Only used for what\'s new, selected or in progress.'),
    Wrap(spacing: 8, runSpacing: 8, children: [for (final e in accents.entries) Hover(onTap: () => lk.change(() => lk.accent = e.key), builder: (h) => Container(padding: const EdgeInsets.fromLTRB(8, 6, 12, 6), decoration: BoxDecoration(borderRadius: radius, border: Border.all(color: lk.accent == e.key ? lk.acc : tk.line2)), child: Row(mainAxisSize: MainAxisSize.min, children: [Container(width: 16, height: 16, color: tk.dark ? e.value.$1 : e.value.$2), const SizedBox(width: 8), Text(e.key, style: ts())])))]),
    head('Size'),
    SetRow('Buttons, lists and settings', child: Stepper1(value: lk.uiSize, min: 11.5, max: 18, step: 0.5, onChange: (v) => lk.change(() => lk.uiSize = v))),
    head('Reading'),
    ...readingSettings(),
    Padding(padding: const EdgeInsets.only(top: 8), child: Container(padding: const EdgeInsets.all(18), decoration: BoxDecoration(border: Border.all(color: tk.line)), child: Text('The lamp in the alcove was already lit when she came down, and the paper lay folded at the page she had been reading the night before.', style: readStyle()))),
    const SizedBox(height: 14),
    Align(alignment: Alignment.centerLeft, child: Btn.danger('Reset the look', onTap: lk.reset)),
  ];

  List<Widget> _about() => [
    const SizedBox(height: 10),
    const UpdateBox(),
    head('Log'),
    SetRow('What Alcove has been doing', note: AppLog.I.logDir ?? '', child: Wrap(spacing: 8, children: [Btn('Open the log', onTap: () { Nav.I.log = true; Nav.I.changed(); }), if (!isPhone) Btn.ghost('Open the folder', onTap: () => showInFolder(AppPaths.I.logs))])),
    head('Made with'),
    note('SingleFile by Gildas Lormeau (AGPL-3.0, fetched separately and not part of Alcove). Readability by Mozilla (Apache-2.0). The EasyList, EasyPrivacy and Fanboy lists. The Newsreader, Source Serif 4, Literata, Atkinson Hyperlegible, Inter and JetBrains Mono fonts (SIL Open Font License). Flutter and SQLite.'),
    Align(alignment: Alignment.centerLeft, child: Btn.ghost('All licences', onTap: () => showLicensePage(context: context, applicationName: 'Alcove'))),
  ];
}

/// SingleFile isn't shipped with Alcove, so it's fetched here, after asking.
class SingleFileBox extends StatefulWidget {
  const SingleFileBox({super.key});
  @override
  State<SingleFileBox> createState() => _SingleFileBoxState();
}

void getSingleFile() {
  const name = 'Downloading SingleFile';
  if (Jobs.I.isQueued(name)) return;
  Jobs.I.add(Job(name, (j) async {
    await SingleFile.I.install(onProgress: (a, b) { final s = j.elapsed.inMilliseconds < 300 ? 0 : a / j.elapsed.inMilliseconds * 1000; j.progress(a, total: b > 0 ? b : null, detail: '${humanSize(a)}${b > 0 ? ' of ${humanSize(b)}' : ''}${s > 0 ? ' · ${humanSize(s)}/s' : ''}'); }, stop: () => j.cancelled);
    Settings.I.set('askedSingleFile', true);
    return SingleFile.I.installed ? 'Full pages can be kept now' : null;
  }));
}

class _SingleFileBoxState extends State<SingleFileBox> {
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Jobs.I,
    builder: (_, _) {
      if (SingleFile.I.installed || !Settings.I.fullPages) return const SizedBox.shrink();
      final j = Jobs.I.current?.name == 'Downloading SingleFile' ? Jobs.I.current : null;
      return Container(
        margin: const EdgeInsets.symmetric(vertical: 8), padding: const EdgeInsets.all(14), decoration: BoxDecoration(border: Border.all(color: lk.acc.withValues(alpha: 0.6)), borderRadius: radius),
        child: j != null
            ? ProgressBlock(fraction: j.fraction, detail: 'SingleFile: ${j.detail}', elapsed: j.elapsed, left: j.timeLeft)
            : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('Full pages need SingleFile', style: hs(19)), const SizedBox(height: 4), Text('It\'s a small free tool (about 1 MB) that keeps a whole page as one file. Its licence means it can\'t be included, so it\'s downloaded once from npm to ${isPhone ? 'Alcove\'s folder on this phone' : p.join(AppPaths.I.models, 'SingleFile')}. Until then only the clean version is kept.', style: ts(c: tk.sec, h: 1.5)), const SizedBox(height: 10), Btn.main('Download it', icon: Icons.download_outlined, onTap: getSingleFile)]),
      );
    },
  );
}

class PairBox extends StatefulWidget {
  const PairBox({super.key});
  @override
  State<PairBox> createState() => _PairBoxState();
}

class _PairBoxState extends State<PairBox> {
  List<FoundPc>? found;
  bool busy = false;
  final TextEditingController host = TextEditingController(), code = TextEditingController();
  @override
  void initState() {
    super.initState();
    look();
  }

  Future<void> look() async {
    setState(() { busy = true; found = null; });
    final l = await SyncClient.I.discover();
    if (!mounted) return;
    setState(() { found = l; busy = false; if (l.length == 1) host.text = l.first.host; });
  }

  Future<void> pair() async {
    setState(() => busy = true);
    try {
      final h = host.text.trim(), pc = found?.where((x) => x.host == h).firstOrNull;
      await SyncClient.I.pair(h, pc?.port ?? syncPort, code.text.replaceAll(RegExp(r'\D'), ''), device: 'Phone');
      toast('Paired with ${SyncClient.I.pcName}');
      SyncClient.I.sync().catchError((Object e) => toast('$e', bad: true));
    } catch (e) {
      toast(e is SyncError ? e.message : 'The PC couldn\'t be reached at that address. Is Alcove open on it?', bad: true);
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    const SizedBox(height: 12),
    Text('Connect to your PC', style: hs(24)),
    const SizedBox(height: 6),
    Text('Open Alcove on the PC, on the same Wi-Fi, and go to Settings → Phone. The code is there.', style: ts(c: tk.sec, h: 1.5)),
    const SizedBox(height: 14),
    if (busy) const Bar(null) else if (found != null && found!.isEmpty) Text('No PC with Alcove open was found. Type its address below, or look again.', style: ts(c: lk.warn)),
    for (final x in found ?? const <FoundPc>[]) Padding(padding: const EdgeInsets.only(bottom: 8), child: Btn(x.name, icon: Icons.computer, kind: host.text == x.host ? BtnKind.main : BtnKind.normal, onTap: () => setState(() => host.text = x.host))),
    const SizedBox(height: 10),
    Field(controller: host, hint: 'Address, such as 192.168.0.12'),
    const SizedBox(height: 10),
    Field(controller: code, hint: '6-digit code from the PC', onSubmit: (_) => pair()),
    const SizedBox(height: 14),
    Wrap(spacing: 8, runSpacing: 8, children: [Btn.main('Pair', onTap: busy ? null : pair), Btn('Look again', onTap: busy ? null : look)]),
  ]);
}

class StorageList extends StatefulWidget {
  const StorageList({super.key});
  @override
  State<StorageList> createState() => _StorageListState();
}

class _StorageListState extends State<StorageList> {
  final Map<String, ({int bytes, int files})> size = {};
  @override
  void initState() {
    super.initState();
    work();
  }

  Future<void> work() async {
    for (final d in [AppPaths.I.library, AppPaths.I.models, AppPaths.I.cache, AppPaths.I.browser, AppPaths.I.data]) {
      final s = await folderSize(d);
      if (!mounted) return;
      setState(() => size[d] = s);
    }
  }

  Widget row(String what, String note, String dir, List<Widget> actions) {
    final s = size[dir];
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 13), decoration: BoxDecoration(border: Border(bottom: BorderSide(color: tk.line))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [Expanded(child: Text(what, style: hs(20))), Text(s == null ? 'Working out…' : humanSize(s.bytes), style: ts(w: FontWeight.w600, tab: true))]),
        Text(note, style: ts(c: tk.sec)),
        if (!isPhone) Padding(padding: const EdgeInsets.only(top: 3), child: SelectableText(dir, style: ts(mono: true, size: 11.5, c: tk.faint))),
        if (actions.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 9), child: Wrap(spacing: 8, runSpacing: 8, children: actions)),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Jobs.I,
    builder: (_, _) {
      Widget open(String d) => Btn('Open folder', icon: Icons.folder_open, dense: true, onTap: () => showInFolder(d));
      final moving = Jobs.I.current?.name == 'Moving the saved pages' ? Jobs.I.current : null;
      final big = isPhone ? (Store.I.list(Query()..flags['here'] = true)..sort((a, b) => b.bytesHere.compareTo(a.bytesHere))) : const <Item>[];
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (moving != null) Padding(padding: const EdgeInsets.symmetric(vertical: 14), child: ProgressBlock(fraction: moving.fraction, detail: 'Moving the saved pages · ${moving.detail}', elapsed: moving.elapsed, left: moving.timeLeft, paused: moving.paused)),
        row('Saved pages', 'Each page in its own folder, readable in any browser without Alcove.', AppPaths.I.library, isPhone ? [] : [
          open(AppPaths.I.library),
          Btn('Move…', dense: true, onTap: () async {
            if (Saver.I.busy || Jobs.I.current != null) return toast('Wait until nothing is being saved, then move them.', bad: true);
            final d = await pickFolder('Where should the saved pages go?');
            if (d == null || !context.mounted) return;
            if (await confirm(context, 'Move the saved pages?', 'Everything is copied to $d and checked, and only then is the old folder removed.', yes: 'Move them')) moveLibrary(d, (s, ok) { toast(s, bad: !ok); work(); });
          }),
          Btn.ghost('Rebuild the library from these', dense: true, tip: 'If the library list is ever lost', onTap: () => Jobs.I.add(Job('Reading the saved pages', (j) async => '${plural(await Store.I.rebuildFromFolders((a, b) => j.progress(a, total: b)), 'page')} brought back'))),
        ]),
        row('Tools', 'SingleFile and the ad lists. They\'re fetched again if removed.', AppPaths.I.models, isPhone ? [] : [open(AppPaths.I.models)]),
        row('Small pictures', 'Covers and news pictures. Safe to clear.', AppPaths.I.cache, [if (!isPhone) open(AppPaths.I.cache), Btn('Clear', dense: true, onTap: () async {
          if (!await confirm(context, 'Clear the small pictures?', 'This frees ${humanSize(size[AppPaths.I.cache]?.bytes ?? 0)}. They\'re fetched again when they\'re next shown.', yes: 'Clear')) return;
          try { await Directory(AppPaths.I.thumbs).delete(recursive: true); } catch (_) {}
          AppPaths.I.ensureCache();
          work();
        })]),
        row('Browser sign-ins', 'Cookies and sign-ins for the sites you save from.', AppPaths.I.browser, [if (canBrowse) Btn.danger('Sign out of everything…', dense: true, onTap: () async {
          if (!await confirm(context, 'Sign out of every site?', 'Cookies and sign-ins in Alcove\'s browser are cleared. Your own browser isn\'t touched.', yes: 'Sign out', danger: true)) return;
          await PageBrowser.clearSignIns();
          toast('Signed out of every site in Alcove');
        })]),
        row('Library list, settings and logs', 'With a copy of the library list for each of the last 7 days.', AppPaths.I.data, isPhone ? [] : [open(AppPaths.I.data)]),
        if (big.isNotEmpty) ...[
          Padding(padding: const EdgeInsets.only(top: 22, bottom: 4), child: Text('Biggest on this phone', style: hs(22))),
          for (final i in big.take(60))
            Hover(onTap: () => itemMenu(context, i), builder: (h) => Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Row(children: [Expanded(child: Text(i.heading, style: ts(), maxLines: 2, overflow: TextOverflow.ellipsis)), const SizedBox(width: 10), Text('${i.mode == 'text' ? 'text · ' : ''}${humanSize(i.bytesHere)}', style: ts(tab: true, c: tk.sec)), Icon(Icons.more_vert, size: 18, color: tk.faint)]))),
        ],
      ]);
    },
  );
}
