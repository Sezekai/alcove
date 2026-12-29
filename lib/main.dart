import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:window_manager/window_manager.dart';

import 'core/adblock.dart';
import 'core/app_updater.dart';
import 'core/db.dart';
import 'core/feeds.dart';
import 'core/jobs.dart';
import 'core/log.dart';
import 'core/model.dart';
import 'core/paths.dart';
import 'core/platform.dart';
import 'core/raindrop.dart';
import 'core/saver.dart';
import 'core/settings.dart';
import 'core/single_file.dart';
import 'core/store.dart';
import 'core/sync.dart';
import 'core/urls.dart';
import 'core/version.dart';
import 'core/win_screen.dart';
import 'selftest.dart';
import 'ui/actions.dart';
import 'ui/app.dart';
import 'ui/browser.dart';
import 'ui/nav.dart';
import 'ui/update_ui.dart';
import 'ui/widgets.dart';

/// Only one Alcove at a time: this port is how a second start finds the first.
const _onePort = 47679;
final GlobalKey shotKey = GlobalKey();
const _native = MethodChannel('alcove');

Future<void> main(List<String> args) async {
  final env = Platform.environment;
  final selftest = args.contains('--selftest') || env['ALCOVE_SELFTEST'] != null || builtIn.isNotEmpty;
  final updateTest = args.contains('--selftest-update');
  // "Alcove.exe --quit" asks the copy that's running to close properly (Tether
  // uses it before an update), and never opens a window itself.
  final quit = args.contains('--quit');
  WidgetsFlutterBinding.ensureInitialized();

  ServerSocket? one;
  if (!selftest && isDesktop && !args.contains('--selftest-update-done') && !updateTest) {
    try {
      one = await ServerSocket.bind(InternetAddress.loopbackIPv4, _onePort);
    } catch (_) {
      try {
        final s = await Socket.connect(InternetAddress.loopbackIPv4, _onePort, timeout: const Duration(seconds: 2));
        final link = args.where((a) => a.startsWith('http')).firstOrNull;
        s.add(utf8.encode(quit ? 'quit' : (link == null ? 'show' : 'save:$link')));
        await s.flush();
        await s.close();
      } catch (_) {}
      exit(0);
    }
    if (quit) {
      await one.close();
      exit(0);
    }
  }

  if (Platform.isAndroid) {
    final data = await getApplicationSupportDirectory(), ext = await getExternalStorageDirectory();
    AppPaths.I = AppPaths.phone(data.path, ext?.path ?? data.path);
  } else {
    AppPaths.I = AppPaths.resolve();
  }
  AppLog.I.init(AppPaths.I.logs);
  AppUpdater.setUp(UpdateConfig(appName: 'Alcove', repo: 'Sezekai/alcove', current: updateTest ? (env['ALCOVE_PRETEND_VERSION'] ?? '0.0.1') : appVersion, log: (m, {warn = false}) => warn ? AppLog.I.warn(m) : AppLog.I.info(m)));
  if (updateTest) AppUpdater.I.api = env['ALCOVE_UPDATE_API'] ?? '';
  if (args.contains('--selftest-update-done')) {
    // Started by apply-update.ps1 after the update test: report and stop.
    final f = File(p.join(AppPaths.I.logs, 'update-selftest.txt'));
    f.parent.createSync(recursive: true);
    f.writeAsStringSync('UPDATED $appVersion ${Platform.resolvedExecutable}\n');
    await end(0);
  }
  if (updateTest) await _updateTest();
  AppLog.I.info('Alcove $appVersion starting. Data: ${AppPaths.I.data} · Saved pages: ${AppPaths.I.library}');

  FlutterError.onError = (d) {
    AppLog.I.error('Interface error', d.exception, d.stack);
    AppLog.I.writeCrash('drawing the interface', d.exception, d.stack);
  };
  ui.PlatformDispatcher.instance.onError = (e, s) {
    // The browser part (a package) redraws a page that was closed while it was still starting. The page is closed all the same.
    if ('$e'.contains('Null check') && '$s'.contains('custom_platform_view.dart')) {
      AppLog.I.fileOnly('A page was closed before it had opened.');
      return true;
    }
    AppLog.I.error('Unexpected error', e, s);
    AppLog.I.writeCrash('running', e, s);
    return true;
  };

  Settings.I.load();
  Look.I.load();
  final lastVersion = Settings.I.s('lastVersion');
  if (!selftest && appVersion != 'dev' && lastVersion != appVersion) Settings.I.set('lastVersion', appVersion);

  // After two crashes in a row, the built-in browser stays off until it's asked for.
  final marker = File(p.join(AppPaths.I.data, 'running.marker'));
  var crashes = 0;
  if (!isPhone && !selftest) {
    if (marker.existsSync()) crashes = (int.tryParse(marker.readAsStringSync().trim()) ?? 0) + 1;
    marker.writeAsStringSync('$crashes');
    if (crashes > 0) _nativeCrash();
  }

  Db.I = Db.open(AppPaths.I.db);
  Db.I.backup(AppPaths.I.backups);
  Store.I = Store(Db.I);
  if (!AppPaths.I.ensureCache()) AppLog.I.warn('The folder ${AppPaths.I.cache} can\'t be reached. Is its drive connected? Pictures won\'t show in lists until it is.');
  if (!AppPaths.I.ensureLibrary()) AppLog.I.warn('Saved pages are in ${AppPaths.I.library}, which can\'t be reached. Connect the drive and they\'re back; nothing is lost.');
  if (isPhone) SyncClient.I.load();
  if (selftest) await prepareSelftest();
  PaintingBinding.instance.imageCache
    ..maximumSize = 3000
    ..maximumSizeBytes = (isPhone ? 200 : 400) << 20;

  if (isPhone && !Platform.isAndroid) {
    // The phone app on a computer, for testing its screens.
    await windowManager.ensureInitialized();
    final wh = (env['ALCOVE_SIZE'] ?? '412x892').split('x').map(double.parse).toList();
    await windowManager.waitUntilReadyToShow(WindowOptions(size: Size(wh[0], wh[1]), title: 'Alcove (phone)'), windowManager.show);
  }
  if (isDesktop) {
    await windowManager.ensureInitialized();
    final m = Settings.I.m['window'] as Map? ?? const {}, wh = env['ALCOVE_SIZE']?.split('x').map(double.parse).toList();
    await windowManager.waitUntilReadyToShow(
      WindowOptions(size: Size(wh?[0] ?? (m['w'] as num?)?.toDouble() ?? 1440, wh?[1] ?? (m['h'] as num?)?.toDouble() ?? 900), minimumSize: const Size(1100, 680), center: m['x'] == null, title: 'Alcove', titleBarStyle: TitleBarStyle.hidden, backgroundColor: Look.I.t.ground),
      () async {
        if ((selftest || !WinScreen.moveToPointerScreen()) && m['x'] != null) await windowManager.setPosition(Offset((m['x'] as num).toDouble(), (m['y'] as num).toDouble()));
        await windowManager.show();
        if (!selftest) {
          await windowManager.maximize();
          for (final ms in const [300, 1200]) {
            Future<void>.delayed(Duration(milliseconds: ms), () async {
              if (!await windowManager.isMaximized()) await windowManager.maximize();
            });
          }
        }
        await windowManager.focus();
      },
    );
    windowManager.addListener(_Window(marker));
    await windowManager.setPreventClose(true);
  }
  quitApp = () => windowManager.close();
  one?.listen((s) {
    final b = <int>[];
    s.listen(b.addAll, onDone: () async {
      final m = utf8.decode(b, allowMalformed: true).trim();
      if (m == 'quit') {
        AppLog.I.info('Asked to close by another program (Alcove.exe --quit).');
        return quitApp?.call();
      }
      if (await windowManager.isMinimized()) await windowManager.restore();
      await windowManager.show();
      await windowManager.focus();
      if (m.startsWith('save:')) saveLink(m.substring(5), source: 'link');
    });
  });

  // The accessibility bridge crashes on Windows when lists rebuild quickly
  // (found in Sable), so the tree is kept empty.
  runApp(RepaintBoundary(key: shotKey, child: const ExcludeSemantics(child: AlcoveApp())));

  WidgetsBinding.instance.addPostFrameCallback((_) async {
    if (selftest) return runSelftest();
    if (crashes >= 2) {
      Saver.I.paused = true;
      Settings.I.set('savingPaused', true);
      toast('Alcove closed unexpectedly twice in a row, so saving is paused. Press Resume to carry on.', bad: true);
    }
    _work();
    checkForUpdateSoon();
    Timer(const Duration(seconds: 3), () => reportUpdateOnStart(lastVersion: lastVersion, result: null));
    if (Platform.isWindows) {
      Timer(const Duration(seconds: 60), () {
        final r = AppUpdater.I.finishOnStart();
        if (r != null && !r.ok) reportUpdateOnStart(lastVersion: '', result: r);
      });
    }
    Timer.periodic(const Duration(seconds: 30), (_) {
      final j = Jobs.I.current;
      AppLog.I.fileOnly('Heartbeat · ${ProcessInfo.currentRss >> 20} MB · saving ${Saver.I.active.length}, waiting ${Saver.I.waiting}${j == null ? '' : ' · ${j.name} ${j.done}/${j.total ?? '?'}'}');
    });
  });
}

/// Kept so it isn't thrown away while the app runs.
AppLifecycleListener? life;

/// Everything that goes on by itself.
void _work() {
  Saver.I.start();
  if (SingleFile.I.installed) unawaited(AdBlock.I.refresh().catchError((Object e) => AppLog.I.warn('The ad lists couldn\'t be updated: $e')));
  void news() {
    if (Feeds.I.feeds().isEmpty) return;
    final last = Feeds.I.lastFetch;
    if (last == null || DateTime.now().difference(last).inMinutes >= Settings.I.i('newsEvery', 30)) Feeds.I.refresh();
  }

  void drop() {
    final last = Raindrop.I.lastCheck;
    if (Raindrop.I.connected && (last == null || DateTime.now().difference(last).inMinutes >= 30)) Raindrop.I.check();
  }

  // On opening, both are looked at whatever the time.
  if (Raindrop.I.connected) Raindrop.I.check();
  if (Feeds.I.feeds().isNotEmpty && (Feeds.I.lastFetch == null || DateTime.now().difference(Feeds.I.lastFetch!).inMinutes >= 10)) Feeds.I.refresh();
  Timer(const Duration(seconds: 20), () => Saver.I.checkFollowed());
  Timer.periodic(const Duration(minutes: 1), (_) {
    news();
    drop();
  });
  Timer.periodic(const Duration(minutes: 10), (_) => Saver.I.checkFollowed());

  if (isPhone) {
    SyncClient.I.startAuto();
    unawaited(SyncClient.I.sync(quiet: true));
    var away = false;
    life = AppLifecycleListener(onResume: () {
      away = false;
      unawaited(SyncClient.I.sync(quiet: true));
      drop();
      news();
    }, onPause: () => away = true);
    if (Platform.isAndroid) {
      _native.setMethodCallHandler((c) async {
        if (c.method == 'shared') _shared('${c.arguments}');
      });
      _native.invokeMethod<String>('shared').then((s) => s == null ? null : _shared(s));
      Timer.periodic(const Duration(milliseconds: 1500), (_) => _notification());
      Feeds.I.onNew = (n) {
        if (away && Settings.I.newsNotify) _native.invokeMethod('tell', {'title': 'Alcove', 'text': plural(n, 'new story', 'new stories')});
      };
    }
    SyncClient.I.addListener(_syncTold);
  } else {
    unawaited(SyncServer.I.start());
  }
}

String _lastSync = '';
void _syncTold() {
  if (SyncClient.I.lastFailed && SyncClient.I.lastResult != _lastSync) {
    _lastSync = SyncClient.I.lastResult;
    if (SyncClient.I.lastResult.contains('Pair')) toast(SyncClient.I.lastResult, bad: true);
  }
}

bool _working = false, _asked = false;
void _notification() {
  final s = Saver.I, j = Jobs.I.current;
  final on = s.busy || (j != null && (j.name == SyncClient.copyName || j.name == Raindrop.name || j.name.startsWith('Downloading')));
  if (!on) {
    if (_working) _native.invokeMethod('workDone');
    _working = false;
    return;
  }
  if (!_asked) {
    _asked = true;
    _native.invokeMethod('askNotify');
  }
  _working = true;
  final f = s.busy ? s.fraction : j!.fraction, left = s.busy ? s.left : j!.timeLeft;
  _native.invokeMethod('work', {
    'title': s.busy ? 'Saving ${s.runDone + s.runFailed + 1} of ${s.runTotal}' : j!.name,
    'text': '${f == null ? '' : '${(f * 100).floor()}% · '}${formatDuration(s.busy ? s.elapsed : j!.elapsed)}${left == null ? '' : ' · ${humanLeft(left)}'}${s.busy ? ' · ${s.active.first.title}' : ''}',
    'percent': f == null ? -1 : (f * 100).floor(),
  });
}

/// A page shared to Alcove from another app.
void _shared(String text) {
  final url = linkIn(text);
  if (url == null) return toast('There was no web address in what was shared.', bad: true);
  final ctx = navKey.currentContext;
  if (ctx == null) {
    Timer(const Duration(milliseconds: 400), () => _shared(text));
    return;
  }
  final had = Store.I.byUrl(url);
  unawaited(() async {
    final r = await menuAt<String>(ctx, title: hostOf(url), [
      if (had != null && had.isSaved) MenuRow('open', 'Already saved. Open it', icon: Icons.menu_book_outlined) else MenuRow('save', 'Save it', icon: Icons.download_outlined, note: url),
      MenuRow('link', 'Keep only the link', icon: Icons.link),
      if (canBrowse) MenuRow('see', 'Open in Alcove\'s browser', icon: Icons.public),
    ]);
    switch (r?.v) {
      case 'open':
        Nav.I.open(Reading.item(had!.uid));
      case 'save':
        saveLink(url, title: '', source: 'share');
      case 'link':
        saveLink(url, source: 'share', linkOnly: true);
      case 'see':
        unawaited(openBrowser(url));
    }
  }());
}

class _Window with WindowListener {
  _Window(this.marker);
  final File marker;
  Timer? _t;
  bool _closing = false;
  void _keep() {
    _t?.cancel();
    _t = Timer(const Duration(milliseconds: 600), () async {
      if (await windowManager.isMaximized() || await windowManager.isFullScreen()) return;
      final b = await windowManager.getBounds();
      Settings.I.set('window', {'x': b.left, 'y': b.top, 'w': b.width, 'h': b.height});
    });
  }

  @override
  void onWindowResized() => _keep();
  @override
  void onWindowMoved() => _keep();
  @override
  void onWindowClose() async {
    if (_closing) return;
    _closing = true;
    try {
      await windowManager.hide();
    } catch (_) {}
    Jobs.I.stop();
    if (installOnQuit && AppUpdater.I.ready) {
      try {
        await AppUpdater.I.install(restart: false);
      } catch (_) {}
    }
    try {
      await SyncServer.I.stop();
    } catch (_) {}
    Settings.I.flush();
    try {
      Db.I.close();
    } catch (_) {}
    try {
      marker.deleteSync();
    } catch (_) {}
    AppLog.I.info('Closed');
    await AppLog.I.flush();
    WinScreen.terminate(0);
  }
}

void _nativeCrash() {
  try {
    final l = Directory(AppPaths.I.logs).listSync().whereType<File>().where((f) => p.basename(f.path).startsWith('native-crash-') && f.path.endsWith('.txt')).toList()..sort((a, b) => b.path.compareTo(a.path));
    AppLog.I.warn('Alcove didn\'t close properly last time.${l.isEmpty || DateTime.now().difference(l.first.statSync().modified).inDays > 2 ? '' : ' Report: ${l.first.path}'} What was being saved carries on from where it was.');
  } catch (_) {}
}

/// Ends the process for the update test hooks.
Future<Never> end(int code) async {
  await AppLog.I.flush();
  if (Platform.isWindows) WinScreen.terminate(code);
  exit(code);
}

/// The end-to-end update test (UPDATES.md, "Test hooks").
Future<void> _updateTest() async {
  final u = AppUpdater.I;
  void say(String m) => AppLog.I.info('Update test: $m');
  await u.check();
  if (!u.available) {
    say('FAILED: no newer version found (${u.checkError ?? u.latest?.version})');
    await end(2);
  }
  if (!await u.download(onProgress: (d, t) {})) {
    say('FAILED: ${u.error}');
    await end(3);
  }
  if (!await u.install(restart: true, restartArgs: '--selftest-update-done')) {
    say('FAILED: ${u.error}');
    await end(4);
  }
  await end(0);
}

Future<void> screenshot(String name) async {
  try {
    final ro = shotKey.currentContext?.findRenderObject();
    if (ro is! RenderRepaintBoundary) return;
    final im = await ro.toImage(pixelRatio: 1), png = await im.toByteData(format: ui.ImageByteFormat.png);
    File(p.join(AppPaths.I.logs, 'selftest-$name.png')).writeAsBytesSync(png!.buffer.asUint8List());
  } catch (e) {
    AppLog.I.warn('Self-test screenshot failed: $e');
  }
}
