import 'dart:convert';
import 'dart:io';

import 'samples.dart';

/// A tiny web site for the self-test: an article with a pop-up and lazy
/// pictures, a XenForo-style thread of five pages, a page that's gone and one that refuses.
class TestSite {
  TestSite._(this._s);
  final HttpServer _s;
  bool later = false;
  int get port => _s.port;
  Future<void> stop() => _s.close(force: true);

  static Future<TestSite> start() async {
    final t = TestSite._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    t._s.listen(t._answer);
    return t;
  }

  Future<void> _answer(HttpRequest q) async {
    final r = q.response, path = q.uri.path;
    void html(String s) {
      r.headers.contentType = ContentType.html;
      r.write(s);
    }

    final body = '${[for (var i = 0; i < 9; i++) '<p>${Samples.words[i]} ${Samples.words[i + 3]} ${Samples.words[i + 5]}</p>'].join()}<p>The end of it.</p>';
    if (path == '/late') {
      // Its text arrives after the page has.
      html('<title>Late</title><body><div id="app">Loading</div><script>setTimeout(function(){document.getElementById("app").innerHTML=${jsonEncode('<article><h1>Late</h1>$body<img src="/picky.jpg" width="800"><img src="short.jpg" srcset="http://127.0.0.1:${_s.port}/a.jpg 400w, http://127.0.0.1:${_s.port}/real.jpg 900w"></article>')}},3000)</script></body>');
    } else if (path == '/moved') {
      // Sends you on to another page once it has loaded.
      html('<title>Moved</title><body><p>One moment</p><script>setTimeout(function(){location.href="/moved-here"},400)</script></body>');
    } else if (path == '/moved-here') {
      html('<title>Here</title><body><article><h1>Here</h1>$body</article></body>');
    } else if (path == '/teaser') {
      // Gives less than the feed did.
      html('<title>Teaser</title><body><article><h1>Teaser</h1><p>${Samples.words[2]} ${Samples.words[4]} Join us to read on, and see everything we have written about this and much more.</p></article></body>');
    } else if (path == '/check') {
      // "Are you human", until the box is pressed.
      html(q.cookies.any((c) => c.name == 'human') ? '<title>Checked</title><body><article><h1>Checked</h1>$body</article></body>' : '<title>Just a moment...</title><body><div class="cf-turnstile"></div><p>Verify you are human</p><button onclick="document.cookie=\'human=1\';location.reload()">I am</button></body>');
    } else if (path == '/picky.jpg' && (q.headers.value('user-agent') ?? '').contains('Chrome')) {
      r.statusCode = 403;
      html('No');
    } else if (path.startsWith('/article')) {
      html(_article);
    } else if (path.endsWith('.jpg')) {
      r.headers.contentType = ContentType('image', 'jpeg');
      r.add(Samples.picture(path.hashCode, w: 800, h: 450));
    } else if (path.endsWith('.pdf')) {
      r.headers.contentType = ContentType('application', 'pdf');
      r.add(utf8.encode('%PDF-1.4\n%alcove test\n%%EOF\n'));
    } else if (path.startsWith('/threads/')) {
      final m = RegExp(r'page-(\d+)').firstMatch(path);
      html(_thread(int.parse(m?[1] ?? '1')));
    } else if (path.startsWith('/parts/')) {
      final n = int.parse(path.split('/').last);
      html('<html><head><title>In three parts</title></head><body><article><h1>In three parts</h1><div class="promo-box"><p>${Samples.words[5]} Promo words. ${Samples.words[6]}</p></div>${[for (var i = 0; i < 6; i++) '<p>${Samples.words[i + n]} ${Samples.words[i + 4]} ${Samples.words[i + 7]}</p>'].join()}<p>End of part $n.</p></article>${n < 3 ? '<a rel="next" href="/parts/${n + 1}">Next</a>' : ''}</body></html>');
    } else if (path == '/no') {
      r.statusCode = 403;
      html('<title>403 Forbidden</title><h1>403 Forbidden</h1><p>You don\'t have permission to access this.</p>');
    } else {
      r.statusCode = 404;
      html('<title>Not found</title><h1>404 Not Found</h1>');
    }
    await r.close();
  }

  static final String _article = '<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>The lamp in the window | Test Paper</title><meta property="og:title" content="The lamp in the window"><meta property="og:site_name" content="Test Paper"><meta name="author" content="Ines Corvale"><meta property="og:image" content="/cover.jpg"><meta property="article:published_time" content="2026-11-02T09:00:00Z">'
      '<style>body{font:18px Georgia;margin:0}main{display:grid;grid-template-columns:3fr 1fr;gap:20px;max-width:1100px;margin:auto}@media(max-width:700px){main{display:block}}.pop{position:fixed;inset:0;background:#000c;color:#fff}</style></head><body><main><article><h1>The lamp in the window</h1><p class="byline">By Ines Corvale</p>'
      '${[for (var i = 0; i < 9; i++) '<p>${Samples.words[i]} ${Samples.words[i + 3]} ${Samples.words[i + 5]} ${Samples.words[(i * 4) % 15]}</p>'].join()}<figure><img data-src="/a.jpg" src="data:image/gif;base64,R0lGODlhAQABAAAAACw=" alt=""><figcaption>The window</figcaption></figure><p>This is the last paragraph, and it matters.</p></article><aside>Side column</aside></main>'
      '<div class="pop" id="newsletter-popup"><h2>Subscribe now to our newsletter</h2></div><script>document.querySelectorAll("img[data-src]").forEach(function(i){i.src=i.dataset.src});window.onbeforeunload=null;function x(){alert(1)}</script></body></html>';

  String _thread(int page) {
    final total = later ? 262 : 230, pages = (total / 50).ceil();
    final b = StringBuffer('<!doctype html><html id="XF" data-app="public"><head><title>Lamps and where to find them | Forum</title></head><body><div class="p-title"><h1 class="p-title-value"><span class="label">OT</span><span class="label-append">&nbsp;</span>Lamps and where to find them</h1></div><div class="p-description"><a class="username">harrow</a></div><ul class="p-breadcrumbs"><li>Home</li><li>Hangouts</li></ul>');
    b.write('<ul class="pageNav-main">${[for (final n in {1, page, pages}.toList()..sort()) '<li class="pageNav-page${n == page ? ' pageNav-page--current' : ''}"><a href="/threads/lamps.12/page-$n">$n</a></li>'].join()}</ul>');
    for (var k = (page - 1) * 50 + 1; k <= total && k <= page * 50; k++) {
      if (later && k == 227) continue;
      final who = k == 1 || k % 9 == 0 ? 'harrow' : Samples.names[1 + k % 11];
      b.write('<article class="message message--post" data-author="$who" data-content="post-${5000 + k * 3}"><div class="message-avatar"><img src="/av-$who.jpg"></div><h4 class="message-name">$who</h4><header class="message-attribution"><time datetime="2026-11-0${1 + k % 9}T10:00:00+0000">x</time><ul class="message-attribution-opposite"><li><a>#$k</a></li></ul></header>'
          '<div class="message-body"><div class="bbWrapper">${k % 5 == 0 ? '<blockquote class="bbCodeBlock bbCodeBlock--quote" data-quote="harrow" data-source="post: ${5000 + (k - 2) * 3}"><div class="bbCodeBlock-content"><div class="bbCodeBlock-expandContent">Quoted words</div><div class="bbCodeBlock-expandLink">Click to expand...</div></div></blockquote>' : ''}'
          '${k == 225 ? (later ? 'Edited: it was the attic all along.' : 'Said before the edit.') : 'Post $k. ${Samples.words[k % 15]}'}${k % 40 == 3 ? '<img src="/pic-$k.jpg">' : ''}</div></div></article>');
    }
    return '$b</body></html>';
  }
}
