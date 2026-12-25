import 'package:material_ui/material_ui.dart';

import '../core/firefox.dart';
import '../core/jobs.dart';
import '../core/model.dart';
import '../core/saver.dart';
import '../core/store.dart';
import 'nav.dart';
import 'pic.dart';
import 'widgets.dart';

/// Picking the few Firefox bookmarks worth keeping, once.
class FirefoxPage extends StatefulWidget {
  const FirefoxPage({super.key});
  @override
  State<FirefoxPage> createState() => _FirefoxPageState();
}

class _FirefoxPageState extends State<FirefoxPage> {
  String text = '', folder = '', site = '', year = '', sort = 'created';
  bool desc = true, hide = true, only = false;
  int last = -1;
  final TextEditingController q = TextEditingController();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([Jobs.I, Store.I]),
    builder: (_, _) {
      final job = Jobs.I.current;
      if (job?.name.contains('Firefox') ?? false) return Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 480), child: ProgressBlock(fraction: job!.fraction, detail: 'Reading Firefox\'s bookmarks: ${job.detail}', elapsed: job.elapsed, left: job.timeLeft)));
      if (!Firefox.open) return _start();
      final l = Firefox.list(text: text, folder: folder, site: site, year: year, hideHave: hide, ticked: only, sort: sort, desc: desc), n = Firefox.tickedCount;
      final total = Store.I.db.raw.select('SELECT COUNT(*) c, SUM(have) h FROM firefox').first;
      return LayoutBuilder(
        builder: (_, b) {
          final side = b.maxWidth > 1260 ? (b.maxWidth - 1180) / 2 : 32.0;
          return Column(children: [
            Padding(
              padding: EdgeInsets.fromLTRB(side, 22, side, 0),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Pick from Firefox', style: hs(38)),
                const SizedBox(height: 6),
                Text('${count(total['c'] as int)} bookmarks. Tick the ones to keep, then press Finish: they\'re saved, and the rest are forgotten.${(total['h'] as int? ?? 0) > 0 ? ' ${count(total['h'] as int)} are already in Raindrop or your library.' : ''}', style: ts(c: tk.sec)),
                const SizedBox(height: 12),
                const Rule(double_: true),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    SizedBox(width: 250, child: Field(controller: q, autofocus: true, hint: 'Words in the title or address', icon: Icons.search, onChanged: (v) => setState(() => text = v), onClear: () => setState(() => text = ''))),
                    _pick('folder', folder, 'Any folder', (v) => folder = v),
                    _pick('site', site, 'Any site', (v) => site = v),
                    _pick('year', year, 'Any year', (v) => year = v),
                    Chip1('Hide ones I have', on: hide, onTap: () => setState(() => hide = !hide)),
                    Chip1('Ticked only', on: only, onTap: () => setState(() => only = !only)),
                    Pick(value: sort, items: const {'created': 'Date', 'title': 'Title', 'site': 'Site'}, label: 'Sort', onChange: (v) => setState(() => sort = v)),
                    IconBtn(desc ? Icons.arrow_downward : Icons.arrow_upward, tip: 'Reverse', onTap: () => setState(() => desc = !desc)),
                  ]),
                ),
                Row(children: [Expanded(child: Text('${count(l.length)} shown', style: ts(c: tk.faint, tab: true))), if (l.isNotEmpty && l.length <= 300) Btn.ghost(l.every((m) => m.ticked) ? 'Untick these' : 'Tick these ${l.length}', dense: true, onTap: () => setState(() => Firefox.tick(l.map((m) => m.id), !l.every((m) => m.ticked))))]),
                const Rule(),
              ]),
            ),
            Expanded(
              child: l.isEmpty
                  ? const Empty('Nothing matches')
                  : Smooth(
                      builder: (c) => Scrollbar(
                        controller: c,
                        child: ListView.builder(
                          controller: c, padding: EdgeInsets.symmetric(horizontal: side), itemCount: l.length,
                          itemBuilder: (_, k) {
                            final m = l[k];
                            void tick() => setState(() {
                              if (shiftHeld && last >= 0 && last < l.length) {
                                final a = last < k ? last : k, z = last < k ? k : last;
                                Firefox.tick([for (var j = a; j <= z; j++) l[j].id], true);
                              } else {
                                Firefox.tick([m.id], !m.ticked);
                              }
                              last = k;
                            });
                            return Hover(
                              onTap: tick,
                              builder: (h) => Container(
                                padding: const EdgeInsets.symmetric(vertical: 7), decoration: BoxDecoration(color: m.ticked ? lk.acc.withValues(alpha: 0.09) : (h ? tk.panel : null), border: Border(bottom: BorderSide(color: tk.line))),
                                child: Row(children: [
                                  Tick(m.ticked, onTap: tick),
                                  const SizedBox(width: 6),
                                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(m.title.isEmpty ? m.url : m.title, style: ts(w: FontWeight.w600), maxLines: 1, overflow: TextOverflow.ellipsis), Text([m.site, shortDate(m.created), m.folder, if (m.have) 'already have it'].join('  ·  '), style: ts(size: lk.uiSize - 1.5, c: tk.faint), maxLines: 1, overflow: TextOverflow.ellipsis)])),
                                  IconBtn(Icons.open_in_new, tip: 'Look at the page', size: 16, onTap: () => openOutside(m.url)),
                                ]),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
            ),
            Container(
              width: double.infinity, padding: EdgeInsets.symmetric(horizontal: side, vertical: 10), decoration: BoxDecoration(color: tk.panel, border: Border(top: BorderSide(color: n > 0 ? lk.acc : tk.line2))),
              child: Row(children: [
                Expanded(child: Text(n == 0 ? 'Nothing ticked yet. Your ticks are kept if you leave and come back.' : '${count(n)} ticked', style: ts(w: n == 0 ? null : FontWeight.w600, c: n == 0 ? tk.sec : tk.text))),
                Btn.ghost('Cancel the import', onTap: () => finish(false, 0)),
                const SizedBox(width: 8),
                Btn.main(n == 0 ? 'Finish' : 'Finish and save $n', icon: Icons.check, onTap: n == 0 ? null : () => finish(true, n)),
              ]),
            ),
          ]);
        },
      );
    },
  );

  Widget _pick(String what, String v, String any, void Function(String) set) {
    final g = Firefox.groups(what);
    return Pick(value: v, items: {'': any, for (final (x, n) in g.take(400)) if (x.isNotEmpty) x: '$x  (${count(n)})'}, onChange: (x) => setState(() => set(x)));
  }

  Future<void> finish(bool save, int n) async {
    if (!await confirm(context, save ? 'Save $n and forget the rest?' : 'Cancel the import?', save ? 'The ${plural(n, 'bookmark')} you ticked go into the library and are saved. Everything else from Firefox is deleted from Alcove, and it won\'t look at Firefox again. Firefox itself isn\'t changed.' : 'Everything read from Firefox is deleted from Alcove, ticks included. Firefox itself isn\'t changed.', yes: save ? 'Finish' : 'Delete the list')) return;
    final made = Firefox.finish(save: save);
    Saver.I.addAll([for (final i in made) if (!i.isSaved) i]);
    Nav.I.go(save ? PageId.saving : PageId.inbox);
    if (save) toast('Saving ${plural(made.length, 'page')} from Firefox');
  }

  Widget _start() {
    final p = Firefox.profiles();
    return Empty(Firefox.done ? 'The Firefox import is finished' : 'Bring in Firefox bookmarks', body: p.isEmpty ? 'No Firefox bookmarks were found on this PC.' : '${Firefox.done ? 'You can do it again if you like. ' : ''}Alcove makes a copy of Firefox\'s bookmarks file and reads the copy, so Firefox isn\'t touched. You tick the ones to keep; the rest are forgotten.', actions: [
      for (final x in p.take(4)) Btn.main(p.length == 1 ? 'Read the bookmarks' : 'Read "${x.name}" (used ${ago(x.changed)})', onTap: () => Firefox.read(x, then: Store.I.changed)),
    ]);
  }
}
