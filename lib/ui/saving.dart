import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../core/jobs.dart';
import '../core/model.dart';
import '../core/page_browser.dart';
import '../core/platform.dart';
import '../core/saver.dart';
import '../core/settings.dart';
import '../core/store.dart';
import '../core/urls.dart';
import 'actions.dart';
import 'browser.dart';
import 'nav.dart';
import 'pic.dart';
import 'widgets.dart';

/// What's being saved, what's waiting, and what couldn't be, with why.
class SavingPage extends StatefulWidget {
  const SavingPage({super.key});
  @override
  State<SavingPage> createState() => _SavingPageState();
}

class _SavingPageState extends State<SavingPage> {
  String tab = 'now';
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([Saver.I, Jobs.I]),
    builder: (_, _) {
      final s = Saver.I, asking = s.rows('asking'), failed = s.rows('failed', limit: 2000), waiting = s.rows('waiting', limit: 300), job = Jobs.I.current;
      final f = s.runTotal == 0 ? null : s.fraction;
      return PageScroll(width: 940, children: [
        Text('Saving', style: hs(isPhone ? 30 : 38)),
        const SizedBox(height: 12),
        const Rule(double_: true),
        if (!PageBrowser.works) Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: Text('Saving needs the Windows or Android app.', style: ts(c: lk.warn))),
        if (s.busy || s.waiting > 0)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: ProgressBlock(
              fraction: f, elapsed: s.elapsed, left: s.left, paused: s.paused,
              detail: '${count(s.runDone + s.runFailed)} of ${count(s.runTotal)} done${s.runFailed > 0 ? ' · ${count(s.runFailed)} not saved' : ''} · ${humanSize(s.runBytes + s.active.fold<int>(0, (a, t) => a + t.bytes))}',
              trailing: Padding(padding: const EdgeInsets.only(left: 10), child: Row(children: [Btn(s.paused ? 'Resume' : 'Pause', icon: s.paused ? Icons.play_arrow : Icons.pause, onTap: s.togglePause), const SizedBox(width: 6), Btn.ghost('Stop', onTap: () async { if (s.waiting < 2 || await confirm(context, 'Stop saving?', '${plural(s.waiting + s.active.length, 'page')} ${s.waiting + s.active.length == 1 ? 'is' : 'are'} taken off the queue. They stay in the library as links, and what\'s already saved is kept.', yes: 'Stop')) s.stopAll(); })])),
            ),
          )
        else
          Padding(padding: const EdgeInsets.symmetric(vertical: 16), child: Text(s.lastRun.isEmpty ? 'Nothing is being saved.' : s.lastRun, style: ts(c: tk.sec))),
        if (job != null) ...[_JobBox(job), const SizedBox(height: 14)],
        for (final t in s.active) _Task(t),
        for (final r in asking) _Asking(r),
        const SizedBox(height: 14),
        Tabs(value: tab, items: [('now', 'Waiting', s.waiting), ('failed', 'Not saved', failed.length)], onChange: (v) => setState(() => tab = v)),
        const Rule(),
        if (tab == 'now') ...[
          if (waiting.isEmpty) Padding(padding: const EdgeInsets.symmetric(vertical: 18), child: Text('Nothing waiting.', style: ts(c: tk.faint))),
          for (final r in waiting) _row(r, trailing: IconBtn(Icons.close, tip: 'Take it off the queue', onTap: () => s.cancel('${r['uid']}'))),
          if (s.waiting > waiting.length) Padding(padding: const EdgeInsets.all(12), child: Text('and ${count(s.waiting - waiting.length)} more', style: ts(c: tk.faint))),
        ] else ..._failed(failed),
      ]);
    },
  );

  Widget _row(Map<String, Object?> r, {String note = '', required Widget trailing}) => Hover(
    onTap: () => Nav.I.open(Reading.item('${r['uid']}')),
    builder: (h) => Container(
      padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4), decoration: BoxDecoration(color: h ? tk.panel : null, border: Border(bottom: BorderSide(color: tk.line))),
      child: Row(children: [
        Icon(kindIcons[r['kind']] ?? Icons.link, size: 18, color: tk.faint),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('${r['title'] ?? ''}'.isEmpty ? '${r['url']}' : '${r['title']}', style: ts(w: FontWeight.w600), maxLines: 1, overflow: TextOverflow.ellipsis), Text(note.isEmpty ? hostOf('${r['url']}') : note, style: ts(size: lk.uiSize - 1.5, c: tk.faint), maxLines: 3, overflow: TextOverflow.ellipsis)])),
        const SizedBox(width: 8),
        trailing,
      ]),
    ),
  );

  List<Widget> _failed(List<Map<String, Object?>> l) {
    if (l.isEmpty) return [Padding(padding: const EdgeInsets.symmetric(vertical: 18), child: Text('Everything asked for was saved.', style: ts(c: tk.faint)))];
    final by = <Trouble, List<Map<String, Object?>>>{};
    for (final r in l) {
      (by[Trouble.byName('${r['trouble']}')] ??= []).add(r);
    }
    return [
      for (final e in by.entries) ...[
        Padding(
          padding: const EdgeInsets.only(top: 18, bottom: 6),
          child: Wrap(spacing: 12, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text('${e.key.label}  ${e.value.length}', style: hs(21)),
            Text(e.key.next, style: ts(c: tk.sec)),
            if (e.key != Trouble.blocked && e.key != Trouble.byHand) Btn('Retry all', dense: true, icon: Icons.refresh, onTap: () => Saver.I.retry(trouble: e.key.name)),
          ]),
        ),
        const Rule(),
        for (final r in e.value.take(200))
          _row(r, note: '${hostOf('${r['url']}')}${'${r['detail']}'.isEmpty ? '' : ' · ${r['detail']}'}', trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            if (e.key == Trouble.signIn || e.key == Trouble.human || e.key == Trouble.byHand) Btn(e.key == Trouble.signIn ? 'Sign in' : 'Open', dense: true, onTap: () async { await openBrowser('${r['url']}', why: e.key.next); }),
            if (e.key == Trouble.gone) Btn('Archive copy', dense: true, tip: 'Ask the Internet Archive for its copy', onTap: () { final i = Store.I.item('${r['uid']}'); if (i != null) saveFromArchive(i); }),
            IconBtn(Icons.refresh, tip: 'Retry', onTap: () => Saver.I.retry(uid: '${r['uid']}')),
            IconBtn(Icons.close, tip: 'Leave it as a link', onTap: () => Saver.I.cancel('${r['uid']}')),
          ])),
      ],
    ];
  }
}

class _JobBox extends StatelessWidget {
  const _JobBox(this.j);
  final Job j;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(14), decoration: BoxDecoration(border: Border.all(color: tk.line2), borderRadius: radius),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [Expanded(child: Text(j.name, style: ts(w: FontWeight.w600))), if (Jobs.I.queue.isNotEmpty) Text('${Jobs.I.queue.length} more after this', style: ts(c: tk.faint)), if (j.canPause) IconBtn(j.paused ? Icons.play_arrow : Icons.pause, tip: j.paused ? 'Resume' : 'Pause', onTap: Jobs.I.togglePause), IconBtn(Icons.stop, tip: 'Stop', onTap: Jobs.I.stop)]),
      const SizedBox(height: 4),
      ProgressBlock(fraction: j.fraction, detail: j.detail, elapsed: j.elapsed, left: j.timeLeft, paused: j.paused, stalledFor: j.stalled ? DateTime.now().difference(j.lastProgress).inSeconds : null),
    ]),
  );
}

class _Task extends StatelessWidget {
  const _Task(this.t);
  final SaveTask t;
  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 10), padding: const EdgeInsets.fromLTRB(14, 10, 8, 12), decoration: BoxDecoration(color: tk.panel, border: Border(left: BorderSide(color: lk.acc, width: 2))),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(child: Text(t.title, style: hs(19), maxLines: 2, overflow: TextOverflow.ellipsis)),
        IconBtn(t.paused ? Icons.play_arrow : Icons.pause, tip: t.paused ? 'Resume' : 'Pause', onTap: () => Saver.I.pauseOne(t)),
        IconBtn(Icons.close, tip: 'Stop saving this', onTap: () => Saver.I.cancel(t.uid)),
      ]),
      const SizedBox(height: 4),
      ProgressBlock(fraction: t.fraction, detail: '${hostOf(t.url)} · ${t.step}${t.bytes > 0 ? ' · ${humanSize(t.bytes)}' : ''}', elapsed: t.clock.elapsed, left: t.left, paused: t.paused, stalledFor: t.stalled ? DateTime.now().difference(t.lastProgress).inSeconds : null),
    ]),
  );
}

class _Asking extends StatelessWidget {
  const _Asking(this.r);
  final Map<String, Object?> r;
  @override
  Widget build(BuildContext context) {
    final pages = ((jsonDecode('${r['progress']}') as Map)['pages'] as num?)?.toInt() ?? 0, uid = '${r['uid']}', secs = pages * (Settings.I.gapSeconds + 3);
    final time = secs < 3600 ? '${(secs / 60).ceil()} minutes' : '${(secs / 3600).toStringAsFixed(1)} hours';
    return Container(
      margin: const EdgeInsets.only(bottom: 10), padding: const EdgeInsets.all(14), decoration: BoxDecoration(border: Border.all(color: lk.warn.withValues(alpha: 0.7)), borderRadius: radius),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${r['title'] ?? r['url']}', style: hs(20)),
        const SizedBox(height: 5),
        Text('This is a long thread: ${count(pages)} pages. At a polite speed that\'s about $time, and it can be paused, stopped and carried on whenever you like.', style: ts(c: tk.sec, h: 1.5)),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          Btn.main('Save all of it', onTap: () => Saver.I.answer(uid, const {})),
          if (isPhone) Btn('Leave it for the PC', onTap: () { Saver.I.cancel(uid); final i = Store.I.item(uid); if (i != null) Store.I.setMeta(uid, {'forPc': true}); toast('The PC saves it after the next sync'); }),
          Btn('Only some pages…', onTap: () async {
            final t = await ask(context, 'Which pages?', body: 'There are ${count(pages)}. Type two numbers, such as ${count(pages - 20 < 1 ? 1 : pages - 20).replaceAll(',', '')}-$pages.', hint: '1-50', yes: 'Save these');
            final m = RegExp(r'(\d+)\D+(\d+)').firstMatch(t ?? '');
            if (m == null) return;
            final a = int.parse(m[1]!).clamp(1, pages), z = int.parse(m[2]!).clamp(a, pages);
            Saver.I.answer(uid, {'from': a, 'to': z == pages ? 0 : z});
          }),
          Btn('Only the original poster', tip: 'Every page is still read, but only their posts are kept', onTap: () => Saver.I.answer(uid, const {'op': true})),
          Btn('Only new posts from now', tip: 'Starts at the last page and follows the thread every day', onTap: () { Store.I.setMeta(uid, {'follow': 'daily'}); Saver.I.answer(uid, const {'tail': 1}); }),
          Btn.ghost('Don\'t save it', onTap: () => Saver.I.cancel(uid)),
        ]),
      ]),
    );
  }
}

class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key});
  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Store.I,
    builder: (_, _) {
      final l = Store.I.historyList();
      String day = '';
      return PageScroll(width: 860, children: [
        Text('History', style: hs(isPhone ? 30 : 38)),
        const SizedBox(height: 12),
        const Rule(double_: true),
        if (l.isEmpty) Padding(padding: const EdgeInsets.all(20), child: Text('What you save, skip and remove is listed here, and most of it can be undone.', style: ts(c: tk.sec))),
        for (final r in l) ...[
          if (shortDate(DateTime.fromMillisecondsSinceEpoch(r['at'] as int)) case final String d when d != day) Padding(padding: const EdgeInsets.only(top: 18, bottom: 4), child: Text(day = d, style: hs(20))),
          Hover(
            onTap: '${r['uid']}'.isEmpty || Store.I.item('${r['uid']}') == null ? null : () => Nav.I.open(Reading.item('${r['uid']}')),
            builder: (h) => Container(
              padding: const EdgeInsets.symmetric(vertical: 8), decoration: BoxDecoration(color: h ? tk.panel : null, border: Border(bottom: BorderSide(color: tk.line))),
              child: Row(children: [
                SizedBox(width: 52, child: Text(_time(r['at'] as int), style: ts(c: tk.faint, tab: true))),
                Expanded(child: Text('${r['text']}', style: ts(c: r['undone'] == 1 ? tk.faint : tk.text).copyWith(decoration: r['undone'] == 1 ? TextDecoration.lineThrough : null))),
                if (r['undone'] == 1) Text('Undone', style: ts(c: tk.faint)) else if ('${r['undo']}'.isNotEmpty) Btn('Undo', dense: true, onTap: () => toast(Store.I.undo(r['id'] as int))),
              ]),
            ),
          ),
        ],
      ]);
    },
  );
  static String _time(int ms) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }
}
