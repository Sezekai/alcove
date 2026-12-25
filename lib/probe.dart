// The saving test: opens real pages in the real browser and reports what could be saved.
// Not part of the app. Built with: flutter build windows -t lib/probe.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'core/adblock.dart';
import 'core/log.dart';
import 'core/page_browser.dart';
import 'core/paths.dart';
import 'core/single_file.dart';

const links = [
  'https://www.resetera.com/threads/grand-theft-auto-vi-%E2%80%93-review-thread.1690751/page-48',
  'https://www.resetera.com/threads/japanese-music-era-ot.399/',
  'https://www.resetera.com/threads/artbooks-gaming-books-ot-a-new-era-a-new-shelf.1086/page-253',
  'https://x.com/postweaboo/status/2104587230295597447',
  'https://x.com/airbagg3d/status/2104610903551328547',
  'https://www.instagram.com/p/DhRfG0iNcfa/',
  'https://www.tiktok.com/@camdenmusique/video/7440585009125248288',
  'https://www.tiktok.com/@brennatalkstoomuch/video/7458017484898258222',
  'https://www.youtube.com/watch?v=TWPD7DJ_I_o',
  'https://arstechnica.com/gadgets/',
  'https://www.theguardian.com/technology/2019/jul/19/world-wide-web-30-years-tim-berners-lee-interview',
  'https://en.wikipedia.org/wiki/Alcove_(architecture)',
  'https://www.pcgamer.com/best-pc-games/',
  'https://www.animenewsnetwork.com/news/',
  'https://meta.discourse.org/t/what-is-discourse/2',
  'https://www.phpbb.com/community/viewtopic.php?t=2650881',
  'https://example.com/this-page-does-not-exist',
];

final again = Platform.environment['ALCOVE_AGAIN'] == '1';
const hard = [
  'https://example.com/',
  'https://example.com/this-page-does-not-exist',
  'https://en.wikipedia.org/wiki/Alcove_(architecture)',
  'https://en.wikipedia.org/wiki/Alcove_(architecture)',
  'https://www.youtube.com/watch?v=TWPD7DJ_I_o',
  'https://example.com/',
  'https://www.animenewsnetwork.com/news/',
  'https://x.com/postweaboo/status/2104587230295597447',
  'https://x.com/airbagg3d/status/2104610903551328547',
];
final out = <String>[];
void say(String s) {
  out.add(s);
  AppLog.I.info(s);
  // ignore: avoid_print
  print('PROBE $s');
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isAndroid) {
    final d = await getApplicationSupportDirectory();
    AppPaths.I = AppPaths.phone(d.path, (await getExternalStorageDirectory())?.path ?? d.path);
  } else {
    AppPaths.I = AppPaths.resolve();
  }
  AppLog.I.init(AppPaths.I.logs);
  runApp(const Directionality(textDirection: TextDirection.ltr, child: ColoredBox(color: Color(0xFF101317))));
  final dir = Directory(p.join(AppPaths.I.root, 'probe'))..createSync(recursive: true);
  try {
    await AdBlock.I.refresh();
    say('Ad lists: ${AdBlock.I.rules} rules');
    await SingleFile.I.install();
    say('SingleFile installed: ${SingleFile.I.installed}');
  } catch (e) {
    say('SETUP FAILED $e');
  }
  var n = 0;
  for (final l in again ? hard : links) {
    n++;
    final sw = Stopwatch()..start();
    PageBrowser? b;
    try {
      b = await PageBrowser.open();
      if (again) b.trace = (w) => say('  ${sw.elapsedMilliseconds} $w');
      await b.go(l);
      final ready = await b.call('ready', args: [15000]);
      final kind = await b.call('kind');
      if (again) {
        if (kind == 'x') File(p.join(dir.path, '$n-x.json')).writeAsStringSync('${await b.js('JSON.stringify(window.__alcoveX||[])')}');
        if (kind == 'youtube') say('  yt ${await b.js('JSON.stringify({p:Object.keys(window.ytInitialPlayerResponse||{}),s:(window.ytInitialPlayerResponse||{}).playabilityStatus,t:document.title,u:location.href})')}');
        say('  text ${'${await b.js('document.body.innerText.slice(0,300)')}'.replaceAll('\n', ' / ')}');
      }
      final problem = await b.call('problem');
      var line = '#$n $kind status=${b.httpStatus ?? 200} ready=$ready problem="$problem" blocked=${b.blocked}/${b.requests} ${await b.address}';
      final d = kind == 'discourse' ? await b.call('discourse') : await b.call('read');
      File(p.join(dir.path, '$n.json')).writeAsStringSync(const JsonEncoder.withIndent(' ').convert(d));
      if (d is Map) {
        final posts = d['posts'] as List?;
        if (kind == 'thread' && posts != null) {
          line += ' | "${d['title']}" page ${d['page']}/${d['pages']} posts=${posts.length} starter=${d['starter']} first=${posts.first['n']} by ${posts.first['author']} ${posts.first['date']} html=${posts.fold<int>(0, (a, x) => a + '${x['html']}'.length)}';
          for (final pg in [1, 2, 3]) {
            await Future<void>.delayed(const Duration(seconds: 4));
            final r = await b.call('threadPage', args: [d['key'], '${d['first']}${pg == 1 ? '' : 'page-$pg'}']) as Map;
            line += ' | p$pg: ${r['problem'] ?? r['wait'] ?? '${(r['posts'] as List).length} posts, #${(r['posts'] as List).first['n']}'}';
          }
        } else if (d['type'] == 'post') {
          final post = d['post'] as Map;
          line += ' | from=${d['from']} ${post['name']} @${post['handle']} ${post['date']} media=${(post['media'] as List).length} replies=${(d['replies'] as List).length} "${'${post['text']}'.replaceAll('\n', ' ')}"';
          final more = await b.call(kind == 'x' ? 'xMore' : 'instagramMore', timeout: const Duration(seconds: 40));
          final again = await b.call('read') as Map?;
          line += ' | more=$more -> ${(again?['replies'] as List?)?.length} replies';
        } else {
          line += ' | "${d['title']}" by ${d['byline'] ?? d['channel']} ${d['published'] ?? d['date']} words=${d['words']} secs=${d['seconds']} img=${'${d['image'] ?? d['thumb']}'.length > 10}';
        }
      } else {
        line += ' | NOTHING READ';
      }
      say(line);
      await b.call('wake', args: [9000]);
      final t = Stopwatch()..start();
      final html = await b.fullPage();
      File(p.join(dir.path, '$n-full.html')).writeAsStringSync(html);
      say('#$n full page ${(html.length / 1048576).toStringAsFixed(2)} MB in ${t.elapsed.inSeconds}s, media queries ${'@media'.allMatches(html).length}, images ${'data:image'.allMatches(html).length}, scripts ${RegExp('<script(?![^>]*json)').allMatches(html).length}');
    } catch (e, st) {
      say('#$n FAILED $l $e');
      AppLog.I.fileOnly('$st');
    } finally {
      await b?.close();
    }
    say('#$n took ${sw.elapsed.inSeconds}s');
  }
  File(p.join(dir.path, 'report.txt')).writeAsStringSync(out.join('\n'));
  say('DONE');
  await Future<void>.delayed(const Duration(seconds: 1));
  exit(0);
}
