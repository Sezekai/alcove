// Fetches every suggested source and says what came back. Run in GitHub Actions:
//   dart run tools/check_feeds.dart
import 'dart:convert';
import 'dart:io';

import 'package:alcove/core/catalog.dart';
import 'package:alcove/core/feed_parse.dart';

const more = [
  'https://www.animenewsnetwork.com/news/rss.xml', 'https://www.animenewsnetwork.com/newsroom/rss.xml', 'https://www.animenewsnetwork.com/all/rss.xml', 'https://animenomics.com/feed', 'https://www.animenomics.com/feed', 'https://anitrendz.net/feed/', 'https://anitrendz.net/news/rss/',
  'https://lovelyindies.substack.com/feed', 'https://www.lovelyindies.com/feed', 'https://lovelyindies.com/feed', 'https://buttondown.com/lovelyindies/rss', 'https://feeds.feedburner.com/crunchyroll/animenews', 'https://www.crunchyroll.com/newsrss', 'https://www.crunchyroll.com/news/rss',
  'https://www.gamesradar.com/rss/', 'https://www.gamesradar.com/totalfilm/rss/', 'https://www.gamesradar.com/feeds/articletype/news/', 'https://www.empireonline.com/movies/feed/', 'https://variety.com/v/film/feed/', 'https://www.engadget.com/rss.xml', 'https://mangablog.net/feed/', 'https://www.comicsbeat.com/category/manga/feed/', 'https://manga.tokyo/feed/', 'https://www.mangaupdates.com/rss.php', 'https://kill-the-newsletter.com/',
];

Future<String> one(String url) async {
  final c = HttpClient()
    ..connectionTimeout = const Duration(seconds: 15)
    ..userAgent = 'Mozilla/5.0 (compatible; Alcove/1.0; feed reader; +https://github.com/Sezekai/alcove)';
  try {
    final r = await (await c.getUrl(Uri.parse(url))).close().timeout(const Duration(seconds: 25));
    final body = await const Utf8Decoder(allowMalformed: true).bind(r).join().timeout(const Duration(seconds: 25));
    final f = parseFeed(body, url);
    if (f == null) return '${r.statusCode} not a feed (${body.length} b, ${r.headers.contentType}) links=${feedLinks(body, url).map((x) => x.url).take(4)}';
    final s = f.stories.firstOrNull;
    final pic = f.stories.where((x) => x.image.isNotEmpty).firstOrNull?.image ?? '';
    var got = '';
    if (pic.isNotEmpty) {
      try {
        final q = await c.getUrl(Uri.parse(pic));
        q.headers.set('accept', 'image/webp,image/*;q=0.8');
        final a = await q.close();
        final b = await a.fold<List<int>>([], (x, y) => x..addAll(y));
        got = '${a.statusCode} ${a.headers.contentType} ${b.length} ${b.take(12).toList()} $pic';
      } catch (e) {
        got = '$e $pic';
      }
    }
    return 'PIC $got || ${r.statusCode} OK "${f.title}" ${f.stories.length} stories, newest ${s?.published}, html ${s?.html.length}, img ${f.stories.where((x) => x.image.isNotEmpty).length} | ${s?.title}';
  } catch (e) {
    return 'FAILED $e';
  } finally {
    c.close(force: true);
  }
}

Future<void> main() async {
  for (final s in suggestions) {
    stdout.writeln('${s.title}: ${s.url.isEmpty ? 'no feed' : await one(s.url)}');
  }
  for (final u in more) {
    stdout.writeln('$u: ${await one(u)}');
  }
}
