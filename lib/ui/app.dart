import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import '../core/feeds.dart';
import '../core/jobs.dart';
import '../core/log.dart';
import '../core/model.dart';
import '../core/platform.dart';
import '../core/saver.dart';
import '../core/settings.dart';
import '../core/single_file.dart';
import '../core/store.dart';
import '../core/sync.dart';
import 'actions.dart';
import 'beside.dart';
import 'firefox_page.dart';
import 'front.dart';
import 'inbox.dart';
import 'library.dart';
import 'nav.dart';
import 'pic.dart';
import 'reader.dart';
import 'saving.dart';
import 'settings.dart';
import 'sources.dart';
import 'update_ui.dart';
import 'widgets.dart';

class AlcoveApp extends StatelessWidget {
  const AlcoveApp({super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Look.I,
    builder: (_, _) => MaterialApp(
      navigatorKey: navKey, debugShowCheckedModeBanner: false, title: 'Alcove', theme: Look.I.theme(),
      builder: (_, child) => Listener(
        // The mouse's back button works everywhere, over dialogs too.
        onPointerDown: (e) {
          if (e.buttons & kBackMouseButton == 0) return;
          final n = navKey.currentState;
          if (n != null && n.canPop()) {
            n.maybePop();
          } else {
            Nav.I.back();
          }
        },
        child: Stack(children: [Positioned.fill(child: child ?? const SizedBox()), const ToastLayer()]),
      ),
      home: isPhone ? const PhoneShell() : const DeskShell(),
    ),
  );
}

bool get typing {
  final c = FocusManager.instance.primaryFocus?.context;
  return c != null && (c.widget is EditableText || c.findAncestorWidgetOfExactType<EditableText>() != null || c.findAncestorStateOfType<EditableTextState>() != null);
}

Widget pageFor(PageId p) => switch (p) {
  PageId.front => const FrontPage(),
  PageId.inbox => const InboxPage(),
  PageId.library => const LibraryPage(),
  PageId.sources => const SourcesPage(),
  PageId.saving => const SavingPage(),
  PageId.history => const HistoryPage(),
  PageId.firefox => const FirefoxPage(),
  PageId.settings || PageId.look => const SettingsPage(),
};

/// The list stays where it was while something is open on top of it.
class _Stage extends StatelessWidget {
  const _Stage({this.split = false});
  final bool split;
  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: Nav.I, builder: (c, _) => _show(c));

  Widget _show(BuildContext context) {
    final n = Nav.I, r = n.reading;
    if (split && r != null) {
      return Row(children: [
        SizedBox(width: (MediaQuery.sizeOf(context).width * 0.4).clamp(300, 430), child: n.page == PageId.library ? const LibraryPage(narrow: true) : pageFor(n.page)),
        Container(width: 1, color: tk.line2),
        Expanded(child: ReaderView(r, beside: true)),
      ]);
    }
    return Stack(fit: StackFit.expand, children: [
      Offstage(offstage: r != null, child: TickerMode(enabled: r == null, child: ExcludeFocus(excluding: r != null, child: KeyedSubtree(key: ValueKey(n.page), child: pageFor(n.page))))),
      if (r != null) Positioned.fill(child: ReaderView(r)),
    ]);
  }
}

/* ---- the PC ---- */

class DeskShell extends StatefulWidget {
  const DeskShell({super.key});
  @override
  State<DeskShell> createState() => _DeskShellState();
}

class _DeskShellState extends State<DeskShell> {
  int _errors = 0;
  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_key);
    AppLog.I.addListener(_log);
    Nav.I.menu = !Settings.I.b('menuHidden', false);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_key);
    AppLog.I.removeListener(_log);
    super.dispose();
  }

  void _log() {
    if (AppLog.I.errorCount > _errors) {
      _errors = AppLog.I.errorCount;
      if (!Nav.I.log) {
        Nav.I.log = true;
        Nav.I.changed();
      }
    }
  }

  bool _key(KeyEvent e) {
    if (e is! KeyDownEvent) return false;
    final k = e.logicalKey, n = Nav.I, kb = HardwareKeyboard.instance;
    final over = navKey.currentState?.canPop() ?? false;
    void flip(void Function() f) {
      f();
      n.changed();
    }

    if (kb.isControlPressed && k == LogicalKeyboardKey.keyW) {
      windowManager.close();
      return true;
    }
    if (n.keys) {
      if (k == LogicalKeyboardKey.keyK || k == LogicalKeyboardKey.escape) flip(() => n.keys = false);
      return true;
    }
    if (over) return false;
    if (k == LogicalKeyboardKey.escape) {
      if (typing && n.reading == null) {
        FocusManager.instance.primaryFocus?.unfocus();
      } else if (n.log) {
        flip(() => n.log = false);
      } else if (!n.bars) {
        flip(() => n.bars = true);
      } else if (n.full) {
        n.toggleFull();
      } else if (n.reading != null) {
        n.back();
      } else {
        return false;
      }
      return true;
    }
    if (k == LogicalKeyboardKey.f11) {
      n.toggleFull();
      return true;
    }
    if (kb.isControlPressed) {
      if (k == LogicalKeyboardKey.keyF && !(n.reading != null && !n.reading!.story && Store.I.item(n.reading!.uid)?.kind == 'thread')) {
        n.find();
        return true;
      }
      if (k == LogicalKeyboardKey.keyZ && !typing) {
        final id = Store.I.lastUndoable;
        if (id != null) toast(Store.I.undo(id));
        return true;
      }
      return false;
    }
    if (typing || kb.isAltPressed || kb.isMetaPressed) return false;
    final item = n.reading == null || n.reading!.story ? null : Store.I.item(n.reading!.uid);
    switch (k) {
      case LogicalKeyboardKey.keyK:
        flip(() => n.keys = true);
      case LogicalKeyboardKey.slash:
        n.find();
      case LogicalKeyboardKey.keyF:
        n.toggleFull();
      case LogicalKeyboardKey.keyH:
        flip(() => n.bars = !n.bars);
      case LogicalKeyboardKey.keyL:
        flip(() => n.log = !n.log);
      case LogicalKeyboardKey.keyM:
        flip(() => n.menu = !n.menu);
        Settings.I.set('menuHidden', !n.menu);
      case LogicalKeyboardKey.keyS:
        n.go(PageId.settings);
      case LogicalKeyboardKey.keyN:
        addLinkDialog(rootContext);
      case LogicalKeyboardKey.keyR when n.reading == null:
        Feeds.I.refresh(force: true);
      case LogicalKeyboardKey.keyA when n.reading != null:
        textPanel(rootContext);
      case LogicalKeyboardKey.keyV when item != null:
        Store.I.toggleFav(item);
      case LogicalKeyboardKey.keyP when n.reading != null:
        final s = n.reading!.story ? Feeds.I.story(n.reading!.uid) : null;
        toggleBeside(rootContext, item?.url ?? s?.url ?? '', story: s);
      case LogicalKeyboardKey.keyO when n.reading != null:
        openOutside(item?.url ?? Feeds.I.story(n.reading!.uid)?.url ?? '');
      case LogicalKeyboardKey.digit1:
        n.go(PageId.front);
      case LogicalKeyboardKey.digit2:
        n.go(PageId.inbox);
      case LogicalKeyboardKey.digit3:
        n.go(PageId.library);
      case LogicalKeyboardKey.digit4:
        n.go(PageId.sources);
      case LogicalKeyboardKey.digit5:
        n.go(PageId.saving);
      default:
        return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Nav.I,
    builder: (_, _) {
      final n = Nav.I;
      return Scaffold(
        backgroundColor: tk.ground,
        body: Stack(children: [
          Column(children: [
            if (!n.full) const TitleStrip(),
            if (n.menu && n.bars) const Masthead(),
            const FirstRunBar(),
            const Expanded(child: _Stage()),
            const UpdateBanner(),
            if (n.bars) const StatusLine(),
          ]),
          if (n.log) const Positioned(left: 0, right: 0, bottom: 34, child: LogDrawer()),
          if (n.keys) const Positioned.fill(child: KeysPopup()),
        ]),
      );
    },
  );
}

class TitleStrip extends StatelessWidget {
  const TitleStrip({super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: Nav.I, builder: (_, _) => _strip());

  Widget _strip() => GestureDetector(
    onDoubleTap: () async => await windowManager.isMaximized() ? windowManager.unmaximize() : windowManager.maximize(),
    child: DragToMoveArea(
      child: Container(
        height: 30, color: tk.ground, padding: const EdgeInsets.only(left: 12),
        child: Row(children: [
          ClipRRect(borderRadius: BorderRadius.circular(3), child: Image.asset('assets/icon.png', width: 17, height: 17, filterQuality: FilterQuality.medium)),
          const SizedBox(width: 8),
          Text('Alcove', style: ts(size: 12, w: FontWeight.w600)),
          Expanded(child: Text('  ·  ${Nav.I.title}', style: ts(size: 12, c: tk.faint), maxLines: 1, overflow: TextOverflow.ellipsis)),
          const WindowButtons(),
        ]),
      ),
    ),
  );
}

class WindowButtons extends StatefulWidget {
  const WindowButtons({super.key});
  @override
  State<WindowButtons> createState() => _WindowButtonsState();
}

class _WindowButtonsState extends State<WindowButtons> with WindowListener {
  bool maxed = false;
  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    windowManager.isMaximized().then((v) => mounted ? setState(() => maxed = v) : null);
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void onWindowMaximize() => setState(() => maxed = true);
  @override
  void onWindowUnmaximize() => setState(() => maxed = false);

  Widget _b(IconData i, VoidCallback t, {bool close = false, double size = 15}) => Hover(onTap: t, cursor: SystemMouseCursors.basic, builder: (h) => Container(width: 45, height: 30, color: h ? (close ? const Color(0xFFE81123) : tk.raised2) : Colors.transparent, child: Icon(i, size: size, color: h && close ? Colors.white : tk.sec)));
  @override
  Widget build(BuildContext context) => Row(children: [
    _b(Icons.remove, windowManager.minimize),
    _b(maxed ? Icons.filter_none : Icons.crop_square, () => maxed ? windowManager.unmaximize() : windowManager.maximize(), size: 12),
    _b(Icons.close, windowManager.close, close: true),
  ]);
}

/// The sections, along the top like a paper's.
class Masthead extends StatelessWidget {
  const Masthead({super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([Nav.I, Store.I, Feeds.I, Saver.I]),
    builder: (_, _) {
      final n = Store.I.inboxCounts(), s = Saver.I;
      Widget item(PageId p, String label, {String badge = '', bool hot = false}) {
        final on = Nav.I.page == p || (p == PageId.settings && Nav.I.page == PageId.look) || (p == PageId.inbox && Nav.I.page == PageId.firefox);
        return Hover(
          onTap: () => Nav.I.go(p),
          builder: (h) => Container(
            height: 46, padding: const EdgeInsets.symmetric(horizontal: 13), alignment: Alignment.center,
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: on ? lk.acc : Colors.transparent, width: 2))),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(label, style: hs(18.5, c: on || h ? tk.text : tk.sec)),
              if (badge.isNotEmpty) Padding(padding: const EdgeInsets.only(left: 7), child: Text(badge, style: ts(size: 12, w: FontWeight.w600, c: hot ? lk.acc : tk.faint, tab: true))),
            ]),
          ),
        );
      }

      return Column(children: [
        const Rule(),
        LayoutBuilder(
          builder: (_, b) => Padding(
            padding: EdgeInsets.symmetric(horizontal: b.maxWidth > 1300 ? 27 : 8),
            child: Row(children: [
              item(PageId.front, 'Front page'),
              item(PageId.inbox, 'Inbox', badge: n.fresh > 0 ? count(n.fresh) : '', hot: true),
              item(PageId.library, 'Library'),
              item(PageId.sources, 'Sources'),
              item(PageId.saving, 'Saving', badge: s.busy || s.waiting > 0 ? '${(s.fraction * 100).floor()}%' : (s.asking > 0 ? '${s.asking}?' : (s.failed > 0 ? '${s.failed} not saved' : '')), hot: s.busy || s.asking > 0),
              item(PageId.history, 'History'),
              const Spacer(),
              IconBtn(Icons.search, tip: 'Search the library (/)', onTap: Nav.I.find),
              IconBtn(Icons.add, tip: 'Save a page (N)', onTap: () => addLinkDialog(context)),
              IconBtn(Icons.settings_outlined, tip: 'Settings (S)', on: Nav.I.page == PageId.settings, onTap: () => Nav.I.go(PageId.settings)),
              IconBtn(Icons.keyboard_outlined, tip: 'Keyboard shortcuts (K)', onTap: () { Nav.I.keys = true; Nav.I.changed(); }),
            ]),
          ),
        ),
        const Rule(),
      ]);
    },
  );
}

/// Asks once whether to fetch what full pages need.
class FirstRunBar extends StatelessWidget {
  const FirstRunBar({super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([Settings.I, Jobs.I, Store.I]),
    builder: (_, _) {
      if (SingleFile.I.installed || Settings.I.b('askedSingleFile', false) || !Settings.I.fullPages || Store.I.itemCount == 0 && !(Saver.I.busy)) return const SizedBox.shrink();
      if (Jobs.I.isQueued('Downloading SingleFile')) return const SizedBox.shrink();
      return Container(
        width: double.infinity, padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9), color: lk.acc.withValues(alpha: 0.1),
        child: Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Text('To keep whole pages as they look, Alcove needs SingleFile, a free tool of about 1 MB. Without it only the clean reading version is saved.', style: ts()),
          Btn.main('Download it', dense: true, onTap: getSingleFile),
          Btn.ghost('Not now', dense: true, onTap: () => Settings.I.set('askedSingleFile', true)),
        ]),
      );
    },
  );
}

/// What's running, at the bottom of every screen.
class StatusLine extends StatelessWidget {
  const StatusLine({super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([Nav.I, Jobs.I, Saver.I]),
    builder: (_, _) {
      final j = Jobs.I.current, s = Saver.I, saving = s.busy || (s.waiting > 0 && s.started);
      Widget run(String name, String detail, double? f, Duration el, Duration? left, bool paused, int? stalled, List<Widget> buttons) => Expanded(
        child: Row(children: [
          Text(name, style: ts(w: FontWeight.w600)),
          const SizedBox(width: 9),
          Expanded(flex: 3, child: Text(detail, style: ts(c: tk.sec, tab: true), maxLines: 1, overflow: TextOverflow.ellipsis)),
          const SizedBox(width: 10),
          SizedBox(width: 110, child: Bar(f, color: paused ? tk.line2 : null)),
          SizedBox(width: 44, child: Text(f == null ? '' : '${(f * 100).floor()}%', textAlign: TextAlign.right, style: ts(w: FontWeight.w600, tab: true))),
          const SizedBox(width: 10),
          Expanded(flex: 2, child: Text(ProgressBlock.times(f, el, left, paused, stalled), style: ts(c: stalled != null ? lk.warn : tk.faint, tab: true), maxLines: 1, overflow: TextOverflow.ellipsis)),
          ...buttons,
        ]),
      );
      final one = s.active.firstOrNull;
      return Container(
        height: 34, padding: const EdgeInsets.symmetric(horizontal: 12), decoration: BoxDecoration(color: tk.panel, border: Border(top: BorderSide(color: tk.line2))),
        child: Row(children: [
          if (saving)
            run('Saving', '${count(s.runDone + s.runFailed)} of ${count(s.runTotal)}${one == null ? '' : ' · ${one.title} · ${one.step}'}', s.fraction, s.elapsed, s.left, s.paused, one != null && one.stalled ? DateTime.now().difference(one.lastProgress).inSeconds : null, [IconBtn(s.paused ? Icons.play_arrow : Icons.pause, tip: s.paused ? 'Resume' : 'Pause', onTap: s.togglePause), if (j == null) Btn.ghost('Details', dense: true, onTap: () => Nav.I.go(PageId.saving))]),
          if (saving && j != null) Container(width: 1, height: 18, margin: const EdgeInsets.symmetric(horizontal: 12), color: tk.line2),
          if (j != null)
            run(j.name, '${j.detail}${Jobs.I.queue.isNotEmpty ? ' · ${Jobs.I.queue.length} more after this' : ''}', j.fraction, j.elapsed, j.timeLeft, j.paused, j.stalled ? DateTime.now().difference(j.lastProgress).inSeconds : null, [if (j.canPause) IconBtn(j.paused ? Icons.play_arrow : Icons.pause, tip: j.paused ? 'Resume' : 'Pause', onTap: Jobs.I.togglePause), IconBtn(Icons.stop, tip: 'Stop', onTap: Jobs.I.stop)]),
          if (!saving && j == null) ...[
            Text('Ready', style: ts(w: FontWeight.w600)),
            const SizedBox(width: 10),
            Expanded(child: Text(Jobs.I.lastResult.isNotEmpty ? Jobs.I.lastResult : s.lastRun, style: ts(c: Jobs.I.lastFailed ? lk.danger : tk.faint), maxLines: 1, overflow: TextOverflow.ellipsis)),
          ],
          const UpdateChip(),
          IconBtn(Icons.receipt_long_outlined, tip: 'Log (L)', on: Nav.I.log, onTap: () { Nav.I.log = !Nav.I.log; Nav.I.changed(); }),
        ]),
      );
    },
  );
}

class LogDrawer extends StatelessWidget {
  const LogDrawer({super.key, this.height = 230});
  final double height;
  @override
  Widget build(BuildContext context) => Container(
    height: height, decoration: BoxDecoration(color: tk.panel, border: Border(top: BorderSide(color: tk.line2)), boxShadow: const [BoxShadow(color: Colors.black38, blurRadius: 12)]),
    child: Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 6, 8, 4),
        child: Row(children: [
          Expanded(child: Text('Log', style: hs(18))),
          Btn.ghost('Copy', dense: true, onTap: () { Clipboard.setData(ClipboardData(text: AppLog.I.lines.join('\n'))); toast('Log copied'); }),
          Btn.ghost('Clear', dense: true, onTap: AppLog.I.clear),
          Btn.ghost('Close', dense: true, onTap: () { Nav.I.log = false; Nav.I.changed(); }),
        ]),
      ),
      Expanded(
        child: ListenableBuilder(
          listenable: AppLog.I,
          builder: (_, _) {
            final l = AppLog.I.lines;
            return SelectionArea(child: ListView.builder(reverse: true, padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4), itemCount: l.length, itemBuilder: (_, i) { final x = l[l.length - 1 - i]; return Text(x, style: ts(mono: true, size: 11.5, c: x.contains('  ERROR  ') ? lk.danger : (x.contains('  WARN  ') ? lk.warn : tk.sec))); }));
          },
        ),
      ),
    ]),
  );
}

const keyGroups = <(String, List<(String, String)>)>[
  ('Anywhere', [('1 – 5', 'Front page, Inbox, Library, Sources, Saving'), ('/  Ctrl+F', 'Search the library'), ('N', 'Save a page from its address'), ('S', 'Settings'), ('Ctrl+Z', 'Undo the last change'), ('K', 'These shortcuts'), ('L', 'Log'), ('M', 'Show or hide the menu'), ('H', 'Hide everything but the page'), ('F  F11', 'Full screen'), ('Esc', 'Close or go back'), ('Mouse ◀', 'Back'), ('Ctrl+W', 'Close Alcove')]),
  ('Reading', [('Space  PgDn', 'On a screen'), ('↑ ↓', 'Scroll'), ('Home  End', 'Start, end'), ('A', 'Text size and font'), ('V', 'Favourite'), ('P', 'Show the page beside'), ('O', 'Open in your own browser')]),
  ('In a thread', [('Ctrl+F', 'Search in the thread'), ('G', 'Go to a post or page')]),
  ('Lists', [('Ctrl+click', 'Tick'), ('Shift+click', 'Tick a range'), ('Right-click', 'Everything you can do with it'), ('R', 'Fetch the news')]),
];

class KeysPopup extends StatelessWidget {
  const KeysPopup({super.key});
  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: () { Nav.I.keys = false; Nav.I.changed(); },
    child: Container(
      color: Colors.black54, alignment: Alignment.center, padding: const EdgeInsets.all(24),
      child: GestureDetector(
        onTap: () {},
        child: Container(
          constraints: const BoxConstraints(maxWidth: 780), padding: const EdgeInsets.all(24), decoration: BoxDecoration(color: tk.panel, borderRadius: BorderRadius.circular(5), border: Border.all(color: tk.line2)),
          child: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [Text('Keyboard shortcuts', style: hs(26)), const SizedBox(width: 12), Text('K or Esc closes', style: ts(c: tk.faint))]),
              const SizedBox(height: 14),
              Wrap(spacing: 28, runSpacing: 18, children: [
                for (final (g, l) in keyGroups)
                  SizedBox(width: 340, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(g, style: hs(18)),
                    const Padding(padding: EdgeInsets.symmetric(vertical: 5), child: Rule()),
                    for (final (k, d) in l) Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Row(children: [SizedBox(width: 112, child: Text(k, style: ts(mono: true, size: 12, c: tk.text))), Expanded(child: Text(d, style: ts(c: tk.sec)))])),
                  ])),
              ]),
            ]),
          ),
        ),
      ),
    ),
  );
}

/* ---- the phone ---- */

class PhoneShell extends StatefulWidget {
  const PhoneShell({super.key});
  @override
  State<PhoneShell> createState() => _PhoneShellState();
}

class _PhoneShellState extends State<PhoneShell> {
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Nav.I,
    builder: (_, _) {
      final n = Nav.I, split = MediaQuery.sizeOf(context).width >= 680, reading = n.reading != null;
      return PopScope(
        canPop: n.reading == null && n.page == PageId.front && !n.log,
        onPopInvokedWithResult: (did, _) {
          if (did) return;
          if (!n.back() || (n.reading == null && n.page != PageId.front && !n.canBack)) n.go(PageId.front);
        },
        child: Scaffold(
          backgroundColor: tk.ground,
          body: Column(children: [
            Expanded(
              child: Stack(children: [
                Column(children: [
                  if (!reading || split) SizedBox(height: MediaQuery.paddingOf(context).top),
                  if (!reading) const FirstRunBar(),
                  Expanded(child: MediaQuery.removePadding(context: context, removeTop: split || !reading, child: _Stage(split: split))),
                ]),
                if (n.log) Positioned(left: 0, right: 0, bottom: 0, child: LogDrawer(height: MediaQuery.sizeOf(context).height * 0.6)),
              ]),
            ),
            const UpdateBanner(),
            if (!reading || split) ...[const PhoneProgress(), const PhoneBar()],
          ]),
        ),
      );
    },
  );
}

/// One line above the menu while something runs. Press it for the details.
class PhoneProgress extends StatelessWidget {
  const PhoneProgress({super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([Jobs.I, Saver.I]),
    builder: (_, _) {
      final j = Jobs.I.current, s = Saver.I, saving = s.busy || s.waiting > 0;
      if (j == null && !saving) return const SizedBox.shrink();
      final one = s.active.firstOrNull;
      return Hover(
        onTap: () => Nav.I.go(PageId.saving),
        builder: (_) => Container(
          color: tk.panel, padding: const EdgeInsets.fromLTRB(16, 8, 16, 7),
          child: ProgressBlock(
            fraction: saving ? s.fraction : j!.fraction,
            detail: saving ? 'Saving ${count(s.runDone + s.runFailed + (s.busy ? 1 : 0))} of ${count(s.runTotal)}${one == null ? '' : ' · ${one.title}'}' : '${j!.name} · ${j.detail}',
            elapsed: saving ? s.elapsed : j!.elapsed, left: saving ? s.left : j!.timeLeft, paused: saving ? s.paused : j!.paused,
            stalledFor: saving ? (one != null && one.stalled ? DateTime.now().difference(one.lastProgress).inSeconds : null) : (j!.stalled ? DateTime.now().difference(j.lastProgress).inSeconds : null),
          ),
        ),
      );
    },
  );
}

class PhoneBar extends StatelessWidget {
  const PhoneBar({super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([Nav.I, Store.I, SyncClient.I, Saver.I]),
    builder: (_, _) {
      final fresh = Store.I.inboxCounts().fresh, bad = Saver.I.asking;
      Widget b(PageId? p, String label, IconData icon, {int n = 0}) {
        final on = p == null ? const {PageId.sources, PageId.history, PageId.settings, PageId.look}.contains(Nav.I.page) : Nav.I.page == p;
        return Expanded(
          child: Hover(
            onTap: () => p == null ? _more(context) : Nav.I.go(p),
            builder: (_) => SizedBox(
              height: 58,
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Stack(clipBehavior: Clip.none, children: [Icon(icon, size: 23, color: on ? lk.acc : tk.sec), if (n > 0) Positioned(left: 16, top: -4, child: Container(padding: const EdgeInsets.symmetric(horizontal: 5), decoration: BoxDecoration(color: lk.acc, borderRadius: BorderRadius.circular(8)), child: Text(n > 999 ? '999+' : '$n', style: ts(size: 10.5, w: FontWeight.w700, c: lk.onAcc))))]),
                const SizedBox(height: 3),
                Text(label, style: ts(size: 11.5, c: on ? tk.text : tk.faint, w: on ? FontWeight.w600 : null)),
              ]),
            ),
          ),
        );
      }

      return Container(
        decoration: BoxDecoration(color: tk.ground, border: Border(top: BorderSide(color: tk.line2))), padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
        child: Row(children: [b(PageId.front, 'Front page', Icons.newspaper), b(PageId.inbox, 'Inbox', Icons.inbox_outlined, n: fresh), b(PageId.library, 'Library', Icons.auto_stories_outlined), b(PageId.saving, 'Saving', Icons.download_outlined, n: bad), b(null, 'More', Icons.menu)]),
      );
    },
  );

  Future<void> _more(BuildContext c) async {
    final s = SyncClient.I;
    final r = await menuAt<String>(c, [
      MenuRow('add', 'Save a page', icon: Icons.add),
      MenuRow('sync', s.paired ? 'Sync now' : 'Connect to your PC', icon: Icons.sync, note: s.paired ? '${s.online ? 'Connected' : 'Not reachable right now'} · ${s.lastResult}' : 'Keeps this phone and Alcove on the PC the same'),
      MenuRow('sources', 'Sources', icon: Icons.rss_feed),
      MenuRow('history', 'History', icon: Icons.history),
      MenuRow('settings', 'Settings', icon: Icons.settings_outlined),
      MenuRow('log', 'Log', icon: Icons.receipt_long_outlined),
    ]);
    switch (r?.v) {
      case 'add':
        if (c.mounted) unawaited(addLinkDialog(c));
      case 'sync':
        s.paired ? unawaited(s.sync().catchError((Object e) => toast('$e', bad: true))) : Nav.I.go(PageId.settings, at: 'phone');
      case 'sources':
        Nav.I.go(PageId.sources);
      case 'history':
        Nav.I.go(PageId.history);
      case 'settings':
        Nav.I.go(PageId.settings);
      case 'log':
        Nav.I.log = true;
        Nav.I.changed();
    }
  }
}
