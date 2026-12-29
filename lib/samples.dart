import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:image/image.dart' as im;
import 'package:path/path.dart' as p;

import 'core/catalog.dart';
import 'core/db.dart';
import 'core/feed_parse.dart';
import 'core/feeds.dart';
import 'core/item_files.dart';
import 'core/model.dart';
import 'core/paths.dart';
import 'core/saver.dart';
import 'core/store.dart';
import 'core/sync.dart';
import 'ui/pic.dart' show Thumbs;

/// Made-up pages, for the self-test and its screenshots.
class Samples {
  static final Random _r = Random(7);

  static List<int> picture(int seed, {int w = 960, int h = 540}) {
    final r = Random(seed), a = im.Image(width: w, height: h);
    final hue = r.nextDouble() * 360, dark = r.nextBool();
    (int, int, int) hsl(double hh, double s, double l) {
      final c = (1 - (2 * l - 1).abs()) * s, x = c * (1 - ((hh / 60) % 2 - 1).abs()), m = l - c / 2;
      final k = (hh ~/ 60) % 6;
      final (rr, g, b) = [(c, x, 0.0), (x, c, 0.0), (0.0, c, x), (0.0, x, c), (x, 0.0, c), (c, 0.0, x)][k];
      return (((rr + m) * 255).round(), ((g + m) * 255).round(), ((b + m) * 255).round());
    }

    for (var y = 0; y < h; y++) {
      final t = y / h;
      final (rr, g, b) = hsl((hue + t * 50) % 360, 0.35, dark ? 0.16 + t * 0.2 : 0.72 - t * 0.25);
      for (var x = 0; x < w; x++) {
        a.setPixelRgb(x, y, rr, g, b);
      }
    }
    for (var layer = 0; layer < 4; layer++) {
      final base = h * (0.45 + layer * 0.14), f = 1 + r.nextDouble() * 3, ph = r.nextDouble() * 6;
      final (rr, g, b) = hsl((hue + 20 + layer * 14) % 360, 0.3, dark ? 0.26 - layer * 0.05 : 0.5 - layer * 0.1);
      for (var x = 0; x < w; x++) {
        final top = (base + sin(x / w * f * 6.28 + ph) * h * 0.09 + sin(x / w * f * 17 + ph) * h * 0.02).round().clamp(0, h - 1);
        for (var y = top; y < h; y++) {
          a.setPixelRgb(x, y, rr, g, b);
        }
      }
    }
    final (sr, sg, sb) = hsl((hue + 180) % 360, 0.6, 0.75);
    im.fillCircle(a, x: (w * (0.2 + r.nextDouble() * 0.6)).round(), y: (h * 0.28).round(), radius: h ~/ 9, color: im.ColorRgb8(sr, sg, sb), antialias: true);
    return im.encodeJpg(a, quality: 86);
  }

  static const words = [
    'The first thing you notice is how quiet it is.', 'Nobody had expected the rain to last until March.', 'There are three ways in, and two of them are locked.', 'She kept the receipts in a biscuit tin under the stairs.', 'It takes about an hour to learn and a year to stop getting wrong.',
    'By the second evening the whole street knew.', 'What survives is a map, a ledger and half a photograph.', 'The developers call it a mistake that worked.', 'It runs at a steady sixty frames, even in the market square.', 'You can hear the harbour from every room but one.',
    'The new version keeps everything that mattered and drops the rest.', 'An extra battery fits in the lid, if you take out the manual.', 'He drew it again from memory, and got the windows right.', 'None of this is written down anywhere, which is part of the trouble.', 'The last chapter is the shortest, and the best.',
  ];
  static String para(Random r, [int n = 5]) => [for (var i = 0; i < n; i++) words[r.nextInt(words.length)]].join(' ');

  static Future<ItemFiles> _folder(Item i) async {
    final dir = ItemFiles.placeFor(i.site, i.heading, DateTime.now()), f = ItemFiles(p.join(AppPaths.I.library, dir));
    Directory(f.dir).createSync(recursive: true);
    Store.I.setLocal(i.uid, content: '', dir: dir);
    return f;
  }

  static void _done(Item i, ItemFiles f, Map<String, Object?> x, [Map<String, Object?> meta = const {}]) {
    final v = '1.${Db.I.device}', dir = p.relative(f.dir, from: AppPaths.I.library);
    f.saveMap();
    Store.I.set(i.uid, {...x, 'saved': nowMs() - _r.nextInt(20) * 86400000, 'content': v, 'size': f.bytes(), 'textSize': f.bytes(textOnly: true), 'meta': {...i.meta, ...meta}}, quiet: true);
    Store.I.setLocal(i.uid, content: v, dir: dir, bytes: f.bytes());
    f.writeDetails(Store.I.item(i.uid)!);
  }

  static Future<Item> article(String url, String title, int seed, {String by = '', List<String> tags = const [], List<String> folders = const [], String kindOf = ''}) async {
    final r = Random(seed), i = Store.I.add(url, title: title, source: 'raindrop', tags: tags, folders: folders), f = await _folder(i);
    final cover = 'https://pics.example/$seed.jpg', second = 'https://pics.example/$seed-b.jpg';
    await f.addImage(cover, 'image/jpeg', picture(seed));
    await f.addImage(second, 'image/jpeg', picture(seed + 500, w: 900, h: 600));
    final html = '<p>${para(r, 4)}</p><p>${para(r, 6)} <a href="https://example.com/more">${words[3]}</a> ${para(r, 2)}</p><h2>What changed</h2><p>${para(r, 5)}</p><figure><img src="$second" alt=""><figcaption>The view from the upper floor, before the work began.</figcaption></figure>'
        '<p>${para(r, 5)}</p><blockquote><p>${para(r, 2)}</p></blockquote><ul><li>${words[1]}</li><li>${words[8]}</li><li>${words[11]}</li></ul><h3>By the numbers</h3><table><tr><th>Room</th><th>Then</th><th>Now</th></tr><tr><td>Hall</td><td>12</td><td>18</td></tr><tr><td>Library</td><td>340</td><td>1,204</td></tr></table><p>${para(r, 7)}</p><p><b>${words[13]}</b> ${para(r, 4)}</p>';
    final x = {'title': title, 'byline': by, 'excerpt': words[seed % words.length], 'thumb': cover, 'words': 900 + seed * 37 % 2400, 'published': nowMs() - seed * 86400000, 'kind': 'article'};
    Store.I.set(i.uid, x, quiet: true);
    f.saveMap();
    f.writeReading(Store.I.item(i.uid)!, html);
    f.file('full-page.html').writeAsStringSync(ItemFiles.shell(title, html));
    Store.I.index(i.uid, title, html.replaceAll(RegExp('<[^>]+>'), ' '));
    _done(i, f, x, {'full': true, 'clean': true, 'siteName': i.site});
    return Store.I.item(i.uid)!;
  }

  static const names = ['harrow', 'Mira_K', 'Tidewater', 'oldlamp', 'Pim', 'Vesna', 'grapefruit', 'Northgate', 'Quill', 'Saffy', 'bramble', 'Doctor Teeth'];

  static Future<Item> thread(String url, String title, int posts, {bool follow = false, int fresh = 0}) async {
    final i = Store.I.add(url, title: title, source: 'raindrop'), f = await _folder(i), r = Random(posts);
    for (var k = 0; k < names.length; k++) {
      await f.addImage('https://pics.example/av$k.jpg', 'image/jpeg', picture(900 + k, w: 96, h: 96));
    }
    for (var k = 0; k < 6; k++) {
      await f.addImage('https://pics.example/t$k.jpg', 'image/jpeg', picture(40 + k, w: 800, h: 450));
    }
    var id = 100000;
    final start = nowMs() - posts * 300000;
    for (var pg = 0; pg * 50 < posts; pg++) {
      final l = <Map<String, dynamic>>[];
      for (var k = pg * 50; k < posts && k < pg * 50 + 50; k++) {
        final a = k == 0 ? 0 : r.nextInt(names.length);
        id += 1 + r.nextInt(9);
        final quote = k > 3 && r.nextInt(3) == 0 ? '<blockquote><cite data-post="${id - 5}">${names[r.nextInt(names.length)]} said:</cite><div>${words[r.nextInt(words.length)]}</div></blockquote>' : '';
        final pic = k % 23 == 0 ? '<img src="https://pics.example/t${k ~/ 23 % 6}.jpg" alt="">' : '';
        final sp = k % 31 == 7 ? '<details><summary>Ending</summary><div>${words[14]}</div></details>' : '';
        final yt = k % 47 == 5 ? '<a class="al-embed" data-kind="youtube" href="https://www.youtube.com/watch?v=abcdefghijk"><span>YouTube video</span></a>' : '';
        l.add({'id': '$id', 'n': k + 1, 'author': names[a], 'avatar': 'https://pics.example/av$a.jpg', 'date': DateTime.fromMillisecondsSinceEpoch(start + k * 300000).toIso8601String(), 'html': '$quote<p>${para(r, 1 + r.nextInt(4))}</p>$pic$sp$yt${k == 77 ? '<p>The lighthouse key is under the third step.</p>' : ''}'});
      }
      Store.I.threads.merge(i.uid, l, starter: names[0], page: pg + 1);
    }
    // One edited and one deleted since.
    final e = Store.I.threads.read(i.uid, from: 2, limit: 3);
    if (e.length == 3) {
      Store.I.threads.merge(i.uid, [{...e[0], 'date': null, 'html': '${e[0]['html']}<p>Edit: thanks, all sorted now.</p>'}, {...e[2], 'date': null}], starter: names[0], page: 1);
    }
    final meta = {'pages': (posts / 50).ceil(), 'posts': posts, 'first': url, 'pattern': 'page-{n}', 'software': 'XenForo', 'checked': nowMs() - 3600000, if (follow) 'follow': 'daily', if (fresh > 0) 'new': fresh};
    final x = {'title': title, 'byline': names[0], 'kind': 'thread', 'thumb': 'https://pics.example/t0.jpg', 'excerpt': words[0], 'published': start};
    Store.I.set(i.uid, {...x, 'meta': meta}, quiet: true);
    f.saveMap();
    await Store.I.threads.write(Store.I.item(i.uid)!, f);
    _done(Store.I.item(i.uid)!, f, x);
    return Store.I.item(i.uid)!;
  }

  static Future<Item> post(String url, String text, int seed, {int photos = 2, int replies = 9}) async {
    final i = Store.I.add(url, source: 'raindrop'), f = await _folder(i), r = Random(seed);
    for (var k = 0; k < 5; k++) {
      await f.addImage('https://pics.example/av$k.jpg', 'image/jpeg', picture(900 + k, w: 96, h: 96));
    }
    final media = <Map<String, dynamic>>[];
    for (var k = 0; k < photos; k++) {
      final u = 'https://pics.example/p$seed-$k.jpg';
      await f.addImage(u, 'image/jpeg', picture(seed * 10 + k, w: 720, h: 900));
      media.add({'type': 'photo', 'src': u, 'thumb': u});
    }
    Map<String, dynamic> one(int k, String t, {List m = const []}) => {'id': '$seed$k', 'name': names[k % 5], 'handle': names[k % 5].toLowerCase().replaceAll(RegExp(r'\W'), ''), 'avatar': 'https://pics.example/av${k % 5}.jpg', 'date': DateTime.now().subtract(Duration(days: seed, hours: -k)).toIso8601String(), 'text': t, 'url': url, 'media': m, 'stats': {'likes': r.nextInt(9000), 'replies': r.nextInt(80), 'reposts': r.nextInt(900), 'views': r.nextInt(900000)}, 'quote': null};
    final d = {'type': 'post', 'network': 'x', 'id': '$seed', 'post': one(1, text, m: media), 'before': const [], 'replies': [for (var k = 0; k < replies; k++) one(k + 2, words[r.nextInt(words.length)])], 'more': true};
    f.saveMap();
    Saver.writePost(f, i, d);
    final x = {'kind': 'post', 'network': 'x', 'title': text, 'byline': names[1], 'thumb': media.isEmpty ? '' : media.first['src'], 'published': nowMs() - seed * 86400000, 'excerpt': text};
    Store.I.index(i.uid, names[1], text);
    _done(i, f, x, {'handle': 'mira_k', 'replies': replies});
    return Store.I.item(i.uid)!;
  }

  static Future<Item> video(String url, String title, int seed) async {
    final i = Store.I.add(url, title: title, source: 'raindrop'), f = await _folder(i), u = 'https://pics.example/v$seed.jpg';
    await f.addImage(u, 'image/jpeg', picture(seed, w: 1280, h: 720));
    f.file('video.json').writeAsStringSync(jsonEncode({'type': 'video', 'network': 'youtube', 'title': title, 'channel': 'Slow Rooms', 'seconds': 754, 'text': '${para(Random(seed), 4)}\n\nhttps://example.com/notes\n#rooms #light', 'thumb': u, 'w': 1280, 'h': 720, 'stats': {'views': 1204000, 'likes': 58200}}));
    f.file('reading.html').writeAsStringSync(ItemFiles.shell(title, '<p>${para(Random(seed), 4)}</p>'));
    Store.I.index(i.uid, title, 'Slow Rooms');
    _done(i, f, {'kind': 'video', 'network': 'youtube', 'title': title, 'byline': 'Slow Rooms', 'thumb': u, 'published': nowMs() - 9 * 86400000}, {'seconds': 754});
    return Store.I.item(i.uid)!;
  }

  static Future<void> library() async {
    await article('https://longreads.example/lamplighters', 'The last lamplighters of the harbour quarter', 3, by: 'Ines Corvale', tags: ['history', 'to read'], folders: ['Reading / Essays']);
    await article('https://gamesdesk.example/quiet-maps', 'Why the best game maps leave room for nothing', 5, by: 'Tom Arkwell', tags: ['games', 'design'], folders: ['Games']);
    await article('https://inkandpanel.example/paper-stock', 'How a manga magazine chooses its paper', 9, by: 'Rei Tanabe', tags: ['manga'], folders: ['Manga / Craft']);
    await article('https://frames.example/colour-script', 'Reading a film by its colour script', 12, by: 'Ada Lin', tags: ['films', 'design'], folders: ['Films']);
    await article('https://bench.example/quiet-laptop', 'Making a loud laptop quiet, one fan curve at a time', 16, tags: ['tech'], folders: ['Tech']);
    await thread('https://forum.example/threads/what-are-you-reading-this-winter.399/', 'What are you reading this winter?', 3120, follow: true, fresh: 38);
    await thread('https://forum.example/threads/small-games-that-stayed-with-you.1690/', 'Small games that stayed with you', 264);
    await post('https://x.com/mira_k/status/2104587230295597447', 'Four rooms from the same house, drawn a year apart. The light gets in differently every time.', 4, photos: 4);
    await post('https://x.com/mira_k/status/2104587230295597999', 'Finished the last page this morning.', 6, photos: 1, replies: 3);
    await video('https://www.youtube.com/watch?v=abcdefghijk', 'A year in one window', 21);
    Store.I.add('https://shop.example/desk-lamp', title: 'Brass desk lamp, small', linkOnly: true, tags: ['wishlist'], source: 'typed');
    final a = Store.I.list(Query()..kinds['article'] = true..flags['saved'] = true);
    Store.I.set(a.first.uid, {'fav': 1, 'place': {'at': 0.42, 'when': nowMs()}});
    Store.I.set(a.last.uid, {'read': 1, 'note': 'Good on why empty space matters. Compare with the harbour piece.'});
    Store.I.changed();
  }

  static void inbox() {
    const t = ['A field guide to painted backgrounds', 'The case for slower patch notes', 'Every opening sequence from the spring season, ranked by a colourist', 'How to rebind a paperback at home', 'Interview: drawing crowds without losing the lead', 'Thirty small tools for sorting pictures', 'The museum that only opens in fog', 'What a good save system feels like', 'Notes from a week with a folding phone', 'Restoring a 1974 film print, frame by frame'];
    const sites = ['longreads.example', 'gamesdesk.example', 'forum.example', 'inkandpanel.example', 'frames.example'], folders = ['Reading', 'Games', 'Manga / Craft', 'Films', ''];
    for (var k = 0; k < t.length; k++) {
      final f = File(Thumbs.pathOf('https://covers.example/$k.jpg'));
      f.parent.createSync(recursive: true);
      f.writeAsBytesSync(picture(70 + k, w: 480, h: 300));
    }
    Map<String, Object?> one(int k) => {'source': 'raindrop', 'ext': k, 'url': 'https://${sites[k % 5]}/${k ~/ 5}/$k', 'title': k < t.length ? t[k] : '${t[k % t.length]} (${k ~/ t.length + 1})', 'cover': 'https://covers.example/${k % t.length}.jpg', 'folder': folders[k % 5], 'tags': [if (k % 3 == 0) 'art', if (k % 4 == 0) 'later'], 'note': k == 2 ? 'The one Pim mentioned.' : '', 'created': nowMs() - k * 5 * 86400000};
    Store.I.offer([for (var k = 6; k < 140; k++) one(k)], fresh: false);
    Store.I.offer([for (var k = 0; k < 6; k++) one(k)], fresh: true);
  }

  static void news() {
    const heads = {
      'Tech': ['Folding phones finally get a crease nobody can feel', 'Browser makers agree on a common way to block pop-ups', 'A laptop you can repair with one screwdriver goes on sale', 'Why your headphones sound different after an update', 'Open maps project reaches a billion roads'],
      'Gaming': ['Harbour Lights gets a surprise free expansion', 'Studio behind Tin Garden opens a second office', 'The quiet return of the instruction manual', 'Speedrunners find a way through the locked museum', 'Winter sale starts Thursday, with a catch'],
      'Anime': ['Paper Lantern Street confirms a second season for autumn', 'A studio shows how it paints rain', 'Twelve new series to try this winter', 'Voice cast revealed for The Clockmaker\'s Daughter', 'Classic space opera returns to cinemas in 4K'],
      'Manga': ['Long-running cooking manga ends after 31 volumes', 'Publisher brings eleven older titles back into print', 'Inside the weekly schedule of a two-person team', 'New prize for first-time artists opens in January'],
      'Movies': ['Festival opens with a three-hour silent film', 'Restored print of The Salt Road tours in March', 'The editor who cut five of this year\'s best films', 'Cinemas report their busiest December in ten years'],
    };
    var k = 0;
    for (final e in heads.entries) {
      final src = suggestions.where((s) => s.section == e.key && s.url.isNotEmpty).take(3).toList();
      for (var j = 0; j < e.value.length; j++) {
        final s = src[j % src.length], cover = 'https://news.example/$k.jpg';
        final f = File(Thumbs.pathOf(cover));
        f.parent.createSync(recursive: true);
        f.writeAsBytesSync(picture(200 + k, w: 900, h: 506));
        _story(s, e.value[j], k, cover);
        if (j == 0) _story(src[1], '${e.value[j]}, says maker', k + 100, '');
        if (k == 5) _story(src[2], 'Surprise free expansion for Harbour Lights', k + 200, '');
        k++;
      }
    }
    // Enough for a full section: headlines of every length, some without a picture, one source busier than the rest.
    const short = ['Rain delays the launch', 'A second look', 'What the maps left out, and why the people who drew them kept quiet about it for thirty years', 'Prices rise again in spring', 'The long way round: nine stops between the harbour and the old observatory', 'It works now', 'Three questions about the new lamp', 'Critics are split on the ending, and so are the people who made it'];
    var m = 1000;
    for (final e in heads.entries) {
      final src = suggestions.where((s) => s.section == e.key && s.url.isNotEmpty).take(6).toList();
      for (var j = 0; j < 40; j++) {
        _story(src[j % 3 == 0 ? 0 : j % src.length], '${short[j % short.length]}${j >= short.length ? ' (part ${j ~/ short.length + 1})' : ''}', m, j % 7 == 6 ? '' : 'https://news.example/${(m * 5) % k}.jpg');
        m++;
      }
    }
    Feeds.I.changed();
  }

  static void _story(Suggestion s, String title, int k, String cover) {
    final uid = Feeds.idFor(s.url);
    if (!Feeds.I.has(s.url)) Store.I.db.put('feeds', uid, {'url': s.url, 'title': s.title, 'section': s.section, 'site': s.page, 'kind': s.letter ? 'letter' : 'feed', 'deleted': 0, 'muted': 0, 'added': nowMs()});
    final r = Random(k), at = DateTime.now().subtract(Duration(minutes: 14 + k * 37 % 1500));
    Feeds.I.takeForTest(uid, ParsedStory(id: 'sample-$k', url: 'https://news.example/story/$k', title: title, author: names[k % names.length], html: '<p>${para(r, 5)}</p><p>${para(r, 8)}</p><blockquote><p>${words[k % words.length]}</p></blockquote><p>${para(r, 9)}</p><p>${para(r, 9)}</p><p>${para(r, 9)}</p><p>${para(r, 9)}</p>', summary: para(r, 2), image: cover, published: at));
  }

  /// What both sides of the sync test check.
  static List<List<Object>> filesOf(Item i) => manifest(Store.I.files(i));
}
