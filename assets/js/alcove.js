// Alcove's page reader. It runs in the page (after it has loaded) and turns what's there into data:
// an article, a forum thread's posts, a post on X or Instagram, or a video's details.
// It only reads. It never presses anything, and it never works around a site that says no.
window.Alcove = (function () {
  'use strict';
  var q = function (s, r) { return (r || document).querySelector(s); };
  var qa = function (s, r) { return Array.prototype.slice.call((r || document).querySelectorAll(s)); };
  var clean = function (s) { return (s || '').replace(/\u00a0/g, ' ').replace(/[ \t]+/g, ' ').replace(/\n{3,}/g, '\n\n').trim(); };
  var meta = function (n, d) {
    var e = q('meta[property="' + n + '"],meta[name="' + n + '"],meta[itemprop="' + n + '"]', d);
    return e ? clean(e.getAttribute('content')) : '';
  };
  var abs = function (u, base) { try { return new URL(u, base || location.href).href; } catch (_) { return ''; } };
  var iso = function (s) { var t = Date.parse(s || ''); return t ? new Date(t).toISOString() : ''; };
  var num = function (v) { var n = Number(v); return isFinite(n) ? n : 0; };
  var host = function () { return location.hostname.replace(/^www\./, ''); };
  var sleep = function (ms) { return new Promise(function (r) { setTimeout(r, ms); }); };

  /* ---- is this really the page? ---- */

  // '' when it looks fine; otherwise why it can't be saved.
  function problem() {
    var t = clean(document.title), body = document.body ? document.body.innerText : '';
    var short = body.length < 2500, h = host();
    if (/^(x|twitter)\.com$/.test(h)) {
      var why = xGone();
      if (/suspended|deleted|deactivated/i.test(why) || /page doesn.t exist|post is from a suspended account|post was deleted/i.test(body)) return 'gone';
      if (why || /these posts are protected|age-restricted|you.re unable to view this post/i.test(body)) return 'signin';
      return '';
    }
    if (/instagram\.com$/.test(h)) return /page isn.t available|link you followed may be broken/i.test(body) ? 'gone' : (/\/accounts\/login/.test(location.pathname) ? 'signin' : '');
    if (/tiktok\.com$/.test(h)) return !tiktok() && /couldn.t find this|video currently unavailable|isn.t available/i.test(body) ? 'gone' : (!tiktok() && /drag the slider|verify to continue/i.test(body) ? 'human' : '');
    if (q('#challenge-form, #challenge-running, #cf-challenge-running, .cf-turnstile, #px-captcha, iframe[src*="captcha-delivery"], iframe[src*="challenges.cloudflare.com"]') && short) return 'human';
    if (short && /^(just a moment|attention required|are you a robot|access to this page has been denied|verify you are human|security check)/i.test(t)) return 'human';
    if (short && /(verify (that )?you are (a )?human|unusual traffic from your|checking your browser before|enable javascript and cookies to continue)/i.test(body)) return 'human';
    if (short && /(access denied|you don.t have permission to access|you have been blocked|blocked by network security|403 forbidden)/i.test(t + '\n' + body.slice(0, 600))) return 'blocked';
    if (short && /(page not found|404 not found|error 404|this page doesn.t exist|page isn.t available|requested thread could not be found|requested page could not be found|does not exist)/i.test(t + '\n' + body.slice(0, 800))) return 'gone';
    if (short && /(you must be logged in|log ?in to continue|sign ?in to continue|please log ?in|members only)/i.test(body.slice(0, 1200))) return 'signin';
    return '';
  }

  /* ---- tidying HTML so it can be kept ---- */

  function videoFrom(src) {
    var m;
    if ((m = src.match(/(?:youtube(?:-nocookie)?\.com\/(?:embed\/|watch\?(?:.*&)?v=|shorts\/|live\/)|youtu\.be\/)([\w-]{11})/)))
      return { kind: 'youtube', url: 'https://www.youtube.com/watch?v=' + m[1], thumb: 'https://i.ytimg.com/vi/' + m[1] + '/hqdefault.jpg' };
    if ((m = src.match(/vimeo\.com\/(?:video\/)?(\d+)/))) return { kind: 'vimeo', url: 'https://vimeo.com/' + m[1] };
    if ((m = src.match(/(?:twitter|x)\.com\/(?:i\/web|\w+)\/status\/(\d+)/))) return { kind: 'x', url: 'https://x.com/i/web/status/' + m[1] };
    if ((m = src.match(/tiktok\.com\/(?:@[\w.-]+\/video|embed(?:\/v2)?|player\/v1)\/(\d+)/))) return { kind: 'tiktok', url: 'https://www.tiktok.com/@_/video/' + m[1] };
    if ((m = src.match(/open\.spotify\.com\/(?:embed\/)?(\w+)\/(\w+)/))) return { kind: 'spotify', url: 'https://open.spotify.com/' + m[1] + '/' + m[2] };
    if ((m = src.match(/instagram\.com\/(p|reel)\/([\w-]+)/))) return { kind: 'instagram', url: 'https://www.instagram.com/' + m[1] + '/' + m[2] + '/' };
    return null;
  }

  // XenForo's S9e media embeds hide the address in the frame's own fragment or data.
  function s9e(el) {
    var site = el.getAttribute('data-s9e-mediaembed'), f = el.tagName === 'IFRAME' ? el : q('iframe', el), src = f ? f.getAttribute('src') || f.getAttribute('data-s9e-src') || '' : '';
    var raw = src + ' ' + (f ? f.getAttribute('onload') || '' : '') + ' ' + (el.innerHTML || '');
    var id = (src.split('#')[1] || '').split('#')[0];
    var v = videoFrom(raw);
    if (v) return v;
    if (site === 'twitter' && /^\d+$/.test(id)) return { kind: 'x', url: 'https://x.com/i/web/status/' + id };
    if (site === 'bluesky' && id) return { kind: 'bluesky', url: /^at:\/\//.test(id) ? 'https://bsky.app/profile/' + id.replace('at://', '').replace('app.bsky.feed.', '').replace(/^([^/]+)\/post\//, '$1/post/') : 'https://bsky.app/' + id };
    if (site === 'reddit' && id) return { kind: 'reddit', url: 'https://www.reddit.com/r/' + id.split('#')[0] };
    if (site === 'instagram' && id) return { kind: 'instagram', url: 'https://www.instagram.com/p/' + id + '/' };
    if (site === 'tiktok' && id) return { kind: 'tiktok', url: 'https://www.tiktok.com/@_/video/' + id };
    return { kind: site || 'embed', url: src ? abs(src) : '' };
  }

  function card(doc, v) {
    var a = doc.createElement('a');
    a.className = 'al-embed';
    a.setAttribute('data-kind', v.kind);
    if (v.url) a.href = v.url;
    if (v.thumb) { var i = doc.createElement('img'); i.src = v.thumb; i.alt = ''; a.appendChild(i); }
    var names = { youtube: 'YouTube video', vimeo: 'Vimeo video', x: 'Post on X', tiktok: 'TikTok video', spotify: 'Spotify', instagram: 'Instagram post', bluesky: 'Post on Bluesky', reddit: 'Reddit thread' };
    var s = doc.createElement('span');
    s.textContent = names[v.kind] || 'Embedded: ' + v.kind;
    a.appendChild(s);
    return a;
  }

  // A copy of [el] with every address made whole, embeds turned into links, and nothing that runs.
  function tidy(el, base) {
    var c = el.cloneNode(true), doc = c.ownerDocument;
    qa('[data-s9e-mediaembed]', c).forEach(function (e) { e.replaceWith(card(doc, s9e(e))); });
    qa('.bbMediaJustifier, .bbMediaWrapper, [data-media-site-id]', c).forEach(function (e) {
      if (!e.parentNode) return;
      var f = q('iframe,[data-media-key]', e), src = f ? f.getAttribute('src') || f.getAttribute('data-src') || '' : '';
      var site = e.getAttribute('data-media-site-id') || '', key = e.getAttribute('data-media-key') || '';
      var v = videoFrom(src) || (site === 'youtube' && key ? videoFrom('https://youtu.be/' + key) : null) || (site === 'twitter' && key ? { kind: 'x', url: 'https://x.com/i/web/status/' + key } : null);
      e.replaceWith(card(doc, v || { kind: site || 'embed', url: src ? abs(src, base) : '' }));
    });
    qa('blockquote.twitter-tweet, blockquote.instagram-media, blockquote.tiktok-embed', c).forEach(function (e) {
      var l = qa('a', e).pop(), v = videoFrom(e.getAttribute('data-instgrm-permalink') || e.getAttribute('cite') || (l ? l.href : ''));
      if (v) e.appendChild(card(doc, v));
    });
    qa('iframe', c).forEach(function (f) {
      var src = f.getAttribute('src') || f.getAttribute('data-src') || '', v = videoFrom(src);
      if (v) f.replaceWith(card(doc, v)); else if (/^https?:/.test(src) && !/doubleclick|googlesyndication|adservice/.test(src)) f.replaceWith(card(doc, { kind: 'embed', url: abs(src, base) })); else f.remove();
    });
    qa('video', c).forEach(function (v) {
      var src = v.getAttribute('src') || (q('source', v) || { getAttribute: function () { return ''; } }).getAttribute('src') || '';
      var k = card(doc, { kind: 'video', url: src ? abs(src, base) : '', thumb: v.getAttribute('poster') ? abs(v.getAttribute('poster'), base) : '' });
      k.querySelector('span').textContent = 'Video (not saved)';
      v.replaceWith(k);
    });
    // Pictures that wait until you scroll to them.
    qa('img', c).forEach(function (i) {
      var s = i.getAttribute('src') || '', lazy = i.getAttribute('data-src') || i.getAttribute('data-original') || i.getAttribute('data-lazy-src') || i.getAttribute('data-url') || '';
      if ((!s || /^data:|blank|spacer|placeholder|lazy/i.test(s)) && lazy) s = lazy;
      var set = i.getAttribute('srcset') || i.getAttribute('data-srcset') || '';
      if ((!s || /^data:/.test(s)) && set) s = set.split(',').pop().trim().split(' ')[0];
      if (!s) { i.remove(); return; }
      i.setAttribute('src', /^data:/.test(s) ? s : abs(s, base));
      ['srcset', 'data-src', 'data-srcset', 'sizes', 'loading', 'style'].forEach(function (a) { i.removeAttribute(a); });
    });
    qa('a[href]', c).forEach(function (a) { var h = abs(a.getAttribute('href'), base); if (/^(https?|mailto):/.test(h)) a.setAttribute('href', h); else a.removeAttribute('href'); });
    qa('script,style,noscript,link,meta,template,form,input,button,select,textarea,object,embed,svg,canvas,audio', c).forEach(function (e) { e.remove(); });
    qa('*', c).concat([c]).forEach(function (e) {
      Array.prototype.slice.call(e.attributes || []).forEach(function (a) {
        if (/^on/i.test(a.name) || /^data-(?!kind|author|post|smilie)/.test(a.name) || a.name === 'id' || a.name === 'style' || a.name === 'srcset') e.removeAttribute(a.name);
      });
    });
    return c;
  }

  /* ---- articles ---- */

  function jsonLd() {
    var out = [];
    qa('script[type="application/ld+json"]').forEach(function (s) {
      try { var j = JSON.parse(s.textContent); [].concat(j['@graph'] || j).forEach(function (x) { if (x) out.push(x); }); } catch (_) {}
    });
    return out;
  }

  // [from]: the page's address, when its HTML was handed over instead of opened.
  function article(from) {
    var base = from || location.href;
    // Share buttons, badges and other icons aren't the article's pictures.
    qa('img').forEach(function (i) {
      var w = i.naturalWidth || 0, r = i.getBoundingClientRect();
      var a = parseInt(i.getAttribute('width') || '', 10);
      if ((w > 0 && w <= 64) || (a > 0 && a <= 48) || (w > 0 && r.width > 0 && r.width <= 48 && r.height <= 48)) i.setAttribute('data-al-icon', '1');
    });
    var copy = document.cloneNode(true);
    qa('img[data-al-icon]', copy).forEach(function (i) { i.remove(); });
    // Consent boxes, newsletter pop-ups and the like, before the text is picked out.
    qa('[id*="cookie" i][class*="banner" i],[id*="consent" i],[class*="cookie-" i],[class*="gdpr" i],[class*="newsletter-popup" i],[aria-modal="true"],[role="dialog"]', copy).forEach(function (e) { if ((e.textContent || '').length < 4000) e.remove(); });
    qa('img', copy).forEach(function (i) { var l = i.getAttribute('data-src') || i.getAttribute('data-original'); if (l && (!i.getAttribute('src') || /^data:/.test(i.getAttribute('src')))) i.setAttribute('src', l); });
    // Its address in short, with the real ones beside it (Rock Paper Shotgun).
    qa('img', copy).forEach(function (i) {
      var set = i.getAttribute('srcset') || i.getAttribute('data-srcset') || '', full = set.split(/,\s+/).pop().trim().split(' ')[0], s = i.getAttribute('src') || '';
      if (/^(https?:)?\/\//.test(full) && !/^(https?:)?\/\//.test(s)) i.setAttribute('src', abs(full, base));
    });
    // Pictures that wait for a script often have their real address in the copy for browsers without one.
    qa('noscript', copy).forEach(function (n) {
      if (!/<img/i.test(n.textContent)) return;
      var real = q('img[src]', new DOMParser().parseFromString(n.textContent, 'text/html')), u = real && real.getAttribute('src');
      if (!u || /^data:/.test(u)) return;
      var i = [n.nextElementSibling, n.previousElementSibling].filter(function (e) { return e && e.tagName === 'IMG'; })[0];
      if (i) { if (!/^(https?:)?\/\//.test(i.getAttribute('src') || '')) i.setAttribute('src', abs(u, base)); }
    });
    // Where a site is known to put its article (taken now, because the reader below changes the page).
    var home = { 'animenewsnetwork.com': '.KonaBody .meat' }, where = Object.keys(home).filter(function (k) { return new RegExp('(^|[/.])' + k.replace('.', '\\.') + '(/|$)').test(base); })[0];
    var spot = where && q(home[where], copy);
    if (spot) {
      spot = spot.cloneNode(true);
      qa('script,style,form,nav', spot).forEach(function (e) { e.remove(); });
      spot = clean(spot.textContent).split(/\s+/).length >= 15 ? spot.innerHTML : null;
    }
    // Lists of nothing but links ("more news", archives) aren't part of the article.
    qa('ul,ol', copy).forEach(function (l) {
      var li = qa('li', l), all = clean(l.textContent).length, linked = qa('a', l).reduce(function (a, x) { return a + clean(x.textContent).length; }, 0);
      if (li.length >= 6 && all > 0 && linked / all > 0.75) l.remove();
    });
    // Embeds become links first, because Readability drops frames it doesn't know.
    var r = null;
    try { r = new Readability(copy, { charThreshold: 250, keepClasses: false, classesToPreserve: ['al-embed'] }).parse(); } catch (e) { r = null; }
    var ld = jsonLd().filter(function (x) { return /Article|BlogPosting|NewsArticle|Report/.test([].concat(x['@type'] || '').join(' ')); })[0] || {};
    var out = {
      type: 'article',
      title: clean((r && r.title) || meta('og:title') || document.title),
      byline: clean((r && r.byline) || meta('author') || (ld.author && (ld.author.name || (ld.author[0] && ld.author[0].name))) || '').replace(/^by\s+/i, '').slice(0, 160),
      site: clean((r && r.siteName) || meta('og:site_name') || host()),
      published: iso((r && r.publishedTime) || meta('article:published_time') || ld.datePublished || (q('time[datetime]') || { getAttribute: function () { return ''; } }).getAttribute('datetime')),
      excerpt: clean((r && r.excerpt) || meta('og:description') || meta('description')).slice(0, 400),
      image: abs(meta('og:image') || meta('twitter:image') || '', base),
      lang: document.documentElement.lang || '',
      html: '', words: 0
    };
    if (!meta('og:image') && !meta('twitter:image')) out.image = '';
    if (spot) r = Object.assign({}, r || {}, { content: spot, whole: true });
    // On some pages the reader settles for a part. The box a site marks as its article has the rest.
    var most = null, had = r && r.textContent ? clean(r.textContent).split(/\s+/).length : 0;
    qa('[itemprop="articleBody"],#article-body,.article-body,.article__body,.entry-content,.article-content,.post-content', document).forEach(function (e) {
      var n = qa('p', e).reduce(function (a, p) { return a + clean(p.textContent).split(/\s+/).length; }, 0);
      if (n > had * 1.4 + 40 && (!most || n > most.n)) most = { n: n, e: e };
    });
    if (most && !(r && r.whole)) {
      var m = most.e.cloneNode(true);
      qa('aside,nav,form,script,style,img[data-al-icon],[class*="newsletter" i],[class*="related" i],[class*="recommend" i],[class*="social" i],[class*="share" i],[class*="advert" i]', m).forEach(function (e) { e.remove(); });
      r = Object.assign({}, r || {}, { content: m.innerHTML });
    }
    if (r && r.content) {
      var box = document.implementation.createHTMLDocument('').createElement('div');
      box.innerHTML = r.content;
      var t = tidy(box, base);
      // The same picture twice (once for a gallery, once for the text) is shown once.
      var seen = {};
      qa('img', t).forEach(function (i) { var u = i.getAttribute('src') || '', k = /\.(jpe?g|png|webp|gif)\?/i.test(u) ? u.split('?')[0] : u; if (k && !/^data:/.test(k) && seen[k]) i.remove(); seen[k] = 1; });
      out.html = t.innerHTML;
      out.words = clean(t.textContent).split(/\s+/).length;
    }
    out.sure = !!(r && r.whole);
    return out;
  }

  /* ---- forum threads ---- */

  var forums = {
    xenforo: {
      is: function (d) { return !!q('html#XF, html[data-app="public"]', d) && !!q('article.message[data-content^="post-"], article.message--post', d); },
      read: function (d, url) {
        var last = qa('.pageNav-page a, .pageNavSimple-el--current', d).map(function (a) { return a.textContent; }).join(' ').match(/\d[\d,.]*/g) || ['1'];
        var pages = Math.max.apply(null, last.map(function (x) { return parseInt(x.replace(/[,.]/g, ''), 10); }));
        var cur = q('.pageNav-page--current', d);
        var h1 = q('.p-title-value', d), title = '';
        if (h1) { h1 = h1.cloneNode(true); qa('.label, .label-append', h1).forEach(function (l) { l.remove(); }); title = clean(h1.textContent); }
        var starter = q('.p-description .username', d);
        return {
          software: 'XenForo', title: title || clean(d.title), page: cur ? parseInt(cur.textContent.replace(/\D/g, ''), 10) || 1 : 1, pages: pages || 1,
          starter: starter ? clean(starter.textContent) : '', first: abs(url).replace(/[?#].*$/, '').replace(/\/page-\d+\/?$/, '/'), pattern: 'page-{n}',
          locked: !!q('.blockStatus-message--locked, .structItem-status--locked', d), section: qa('.p-breadcrumbs li', d).map(function (x) { return clean(x.textContent); }).pop() || '',
          posts: qa('article.message--post, article.message[data-content^="post-"]', d).map(function (m) {
            var b = q('.message-body .bbWrapper, .message-content .bbWrapper', m), t = q('.message-attribution time, time.u-dt', m), n = qa('.message-attribution-opposite li, .message-attribution-opposite a', m).map(function (x) { return clean(x.textContent); }).filter(function (x) { return /^#[\d,.]+$/.test(x); })[0] || '';
            var av = q('.message-avatar img', m), id = (m.getAttribute('data-content') || m.id || '').replace(/\D/g, '');
            if (b) {
              b = b.cloneNode(true);
              qa('.bbCodeBlock--quote', b).forEach(function (x) {
                var who = x.getAttribute('data-quote') || '', src = (x.getAttribute('data-source') || '').replace(/\D/g, ''), body = q('.bbCodeBlock-expandContent', x) || q('.bbCodeBlock-content', x), bq = d.createElement('blockquote');
                if (who) { var c = d.createElement('cite'); c.textContent = who; if (src) c.setAttribute('data-post', src); bq.appendChild(c); }
                var div = d.createElement('div'); if (body) div.innerHTML = body.innerHTML; bq.appendChild(div); x.replaceWith(bq);
              });
              qa('.bbCodeSpoiler', b).forEach(function (x) {
                var s = q('.bbCodeSpoiler-button-title', x), body = q('.bbCodeBlock-content', x), de = d.createElement('details'), su = d.createElement('summary');
                su.textContent = s ? clean(s.textContent) : 'Spoiler'; de.appendChild(su); var div = d.createElement('div'); if (body) div.innerHTML = body.innerHTML; de.appendChild(div); x.replaceWith(de);
              });
              qa('.bbCodeInlineSpoiler', b).forEach(function (x) { var de = d.createElement('span'); de.className = 'al-spoiler'; de.innerHTML = x.innerHTML; x.replaceWith(de); });
              qa('.bbCodeBlock-expandLink, .bbCodeBlock-shrinkLink, .js-lbImage-zoomer, .lbContainer-zoomer', b).forEach(function (x) { x.remove(); });
              qa('img.smilie', b).forEach(function (x) { x.setAttribute('data-smilie', '1'); });
            }
            var un = q('.message-name', m), ut = q('.message-userTitle', m);
            return { id: id, n: parseInt(n.replace(/\D/g, ''), 10) || 0, author: m.getAttribute('data-author') || (un ? clean(un.textContent) : ''), title: ut ? clean(ut.textContent) : '', avatar: av ? abs(av.getAttribute('src'), url) : '', date: t ? iso(t.getAttribute('datetime')) : '', edited: iso((q('.message-lastEdit time', m) || { getAttribute: function () { return ''; } }).getAttribute('datetime')), html: b ? tidy(b, url).innerHTML : '' };
          })
        };
      }
    },
    vbulletin: {
      is: function (d) { return /vbulletin/i.test(meta('generator', d)) && !!q('#posts [id^="post_message_"], li.postbit, li.postbitlegacy, #posts table[id^="post"]', d); },
      read: function (d, url) {
        var m = clean((q('.pagenav .vbmenu_control, .pagination .popupctrl, .pagenav', d) || {}).textContent || '').match(/page\s+(\d+)\s+of\s+(\d+)/i);
        var items = qa('li.postbit, li.postbitlegacy, #posts table[id^="post"]', d);
        return {
          software: 'vBulletin', title: clean((q('.threadtitle, .navbar strong, h1', d) || {}).textContent || d.title), page: m ? +m[1] : 1, pages: m ? +m[2] : 1, starter: '', section: '', locked: false,
          first: url, pattern: '', next: (q('a[rel="next"]', d) || {}).href || '',
          posts: items.map(function (p) {
            var b = q('[id^="post_message_"], .postcontent', p), a = q('.bigusername, .username', p), n = clean((q('a[id^="postcount"], .postcounter', p) || {}).textContent || ''), dt = clean((q('.postdate, .date, td.thead', p) || {}).textContent || '');
            return { id: (p.id || (b && b.id) || '').replace(/\D/g, ''), n: parseInt(n.replace(/\D/g, ''), 10) || 0, author: a ? clean(a.textContent) : '', title: '', avatar: '', date: iso(dt), dateText: dt.slice(0, 40), html: b ? tidy(b, url).innerHTML : '' };
          })
        };
      }
    },
    phpbb: {
      is: function (d) { return !!q('body#phpbb, .copyright a[href*="phpbb.com"]', d) && !!q('.post .content', d); },
      read: function (d, url) {
        var nums = qa('.pagination a, .pagination strong, .pagination .active', d).map(function (a) { return parseInt(clean(a.textContent), 10); }).filter(function (n) { return n > 0 && n < 100000; });
        return {
          software: 'phpBB', title: clean((q('.topic-title, h2', d) || {}).textContent || d.title), page: parseInt((q('.pagination .active, .pagination strong', d) || {}).textContent, 10) || 1, pages: nums.length ? Math.max.apply(null, nums) : 1, starter: '', section: '', locked: false,
          first: url, pattern: '', next: (q('.pagination a[rel="next"], .pagination .next a, .pagination .arrow.next a', d) || {}).href || '',
          posts: qa('.post', d).filter(function (p) { return q('.content', p); }).map(function (p) {
            var a = q('.author .username, .author .username-coloured, .postprofile .username', p), t = q('.author time', p), at = clean((q('.author', p) || {}).textContent || '');
            return { id: (p.id || '').replace(/\D/g, ''), n: 0, author: a ? clean(a.textContent) : '', title: '', avatar: '', date: iso(t ? t.getAttribute('datetime') : (at.split('»')[1] || '')), dateText: clean(at.split('»')[1] || '').slice(0, 40), html: tidy(q('.content', p), url).innerHTML };
          })
        };
      }
    }
  };

  function forumOf(d) { for (var k in forums) if (forums[k].is(d)) return k; return ''; }

  // The page that's open, as posts. '' software means it isn't a forum this knows.
  function thread() {
    var k = forumOf(document);
    if (!k) return null;
    var r = forums[k].read(document, location.href);
    r.type = 'thread'; r.key = k;
    return r;
  }

  // Another page of the same thread, fetched as the page itself would.
  async function threadPage(key, url) {
    var res = await fetch(url, { credentials: 'include' });
    if (res.status === 429 || res.status === 503) return { wait: parseInt(res.headers.get('retry-after') || '60', 10) || 60, status: res.status };
    if (res.status === 403 || res.status === 401) return { problem: 'blocked', status: res.status };
    if (res.status === 404 || res.status === 410) return { problem: 'gone', status: res.status };
    if (!res.ok) return { problem: 'error', status: res.status };
    var d = new DOMParser().parseFromString(await res.text(), 'text/html');
    if (!forums[key].is(d)) return { problem: /captcha|challenge|just a moment/i.test(d.title + (d.body ? d.body.innerHTML.slice(0, 5000) : '')) ? 'human' : 'unreadable', status: res.status };
    // The parsed page has no address of its own, so links in it are made whole from [url].
    var r = forums[key].read(d, res.url || url);
    if (r.next) r.next = abs(qa('a[rel="next"], .pagination .next a', d).map(function (a) { return a.getAttribute('href'); })[0] || '', res.url || url);
    r.type = 'thread'; r.key = key;
    return r;
  }

  // Discourse has its own way of giving posts, meant for programs.
  async function discourse() {
    if (!/^discourse/i.test(meta('generator'))) return null;
    var m = location.pathname.match(/\/t\/(?:[^/]+\/)?(\d+)/);
    if (!m) return null;
    var root = location.origin + '/t/' + m[1];
    var j = await (await fetch(root + '.json', { headers: { accept: 'application/json' } })).json();
    return { type: 'discourse', id: m[1], root: root, title: j.title, stream: j.post_stream.stream, starter: ((j.details || {}).created_by || {}).username || '', locked: !!(j.closed || j.archived), first: discoursePosts(j) };
  }
  function discoursePosts(j) {
    return j.post_stream.posts.map(function (p) {
      var b = document.createElement('div'); b.innerHTML = p.cooked;
      return { id: String(p.id), n: p.post_number, author: p.username, title: p.user_title || '', avatar: abs((p.avatar_template || '').replace('{size}', '96')), date: iso(p.created_at), edited: p.version > 1 ? iso(p.updated_at) : '', html: tidy(b, location.href).innerHTML };
    });
  }
  async function discourseMore(root, ids) {
    var r = await fetch(root + '/posts.json?' + ids.map(function (i) { return 'post_ids[]=' + i; }).join('&'), { headers: { accept: 'application/json' } });
    if (!r.ok) return { wait: r.status === 429 ? 60 : 0, status: r.status };
    return { posts: discoursePosts(await r.json()) };
  }

  // A forum or article in several pages that isn't one of the above.
  function nextLink() {
    var n = q('link[rel="next"], a[rel~="next"]');
    if (!n) n = qa('a').filter(function (a) { return /^(next|next page|next ›|next »|›|»|older posts)$/i.test(clean(a.textContent)) && a.getAttribute('href'); })[0];
    return n ? abs(n.getAttribute('href')) : '';
  }

  /* ---- X ---- */

  function xId() { var m = location.pathname.match(/\/status(?:es)?\/(\d+)/); return m ? m[1] : ''; }
  // Signed out (and lately in some answers signed in), X uses newer names for the same things.
  function modernise(o, depth) {
    if (!o || typeof o !== 'object' || depth > 40) return o;
    if (Array.isArray(o)) { o.forEach(function (x) { modernise(x, depth + 1); }); return o; }
    [['cursor_type', 'cursorType'], ['entry_id', 'entryId'], ['entry_type', 'entryType'], ['quoted_tweet_results', 'quoted_status_result'], ['module_items', 'moduleItems'], ['item_content', 'itemContent']].forEach(function (k) { if (o[k[0]] !== undefined && o[k[1]] === undefined) o[k[1]] = o[k[0]]; });
    if (o.details && o.details.full_text !== undefined) {
      var l = o.legacy = o.legacy || {}, d = o.details, c = o.counts || {};
      if (l.full_text === undefined) {
        l.full_text = d.full_text;
        l.created_at = d.created_at_ms ? new Date(Number(d.created_at_ms)).toISOString() : '';
        ['bookmark_count', 'favorite_count', 'quote_count', 'reply_count', 'retweet_count'].forEach(function (k) { l[k] = c[k]; });
        l.id_str = o.rest_id;
        var perma = ((l.quoted_status_permalink || {}).expanded || '');
        l.entities = { urls: [].concat(o.url_entities || [], perma ? [{ url: (d.full_text.match(/https:\/\/t\.co\/\w+\s*$/) || [''])[0].trim(), expanded_url: perma }] : []) };
        if (o.media_entities2) {
          l.extended_entities = { media: o.media_entities2.map(function (m) { return Object.assign({}, m, { url: m.url || '' }); }) };
          // The link to the post's own pictures is shown as the pictures, not as words.
          l.full_text = l.full_text.replace(/\s*https:\/\/t\.co\/\w+\s*$/, '');
        }
        if (o.reply_to_results || o.in_reply_to_status_id) l.in_reply_to_status_id_str = String(o.in_reply_to_status_id || (o.reply_to_results || {}).rest_id || '');
      }
    }
    Object.keys(o).forEach(function (k) { if (k !== 'quoted_tweet_results') modernise(o[k], depth + 1); });
    return o;
  }
  function xGone() {
    var why = '';
    (window.__alcoveX || []).forEach(function (a) { var r = a.json && a.json.data && (a.json.data.tweet_result_by_rest_id || a.json.data.tweetResult); r = r && r.result; if (r && /Unavailable|Tombstone/.test(r.__typename || '')) why = r.unavailable_reason || r.reason || 'Unavailable'; });
    return why;
  }
  function xPost() {
    var P = window.__alcoveXParse, id = window.__alcoveXId || xId(), seen = {}, list = [], more = false;
    (window.__alcoveX || []).forEach(function (a) {
      if (!a.read) { modernise(a.json, 0); a.read = true; }
      if (/TweetResultByRestId/.test(a.url)) {
        var r = a.json && a.json.data && (a.json.data.tweetResult || a.json.data.tweet_result || a.json.data.tweet_result_by_rest_id), t = r ? P.normTweet(r) : null;
        if (t && !seen[t.id]) { seen[t.id] = 1; list.push(t); }
        return;
      }
      var o = P.parseTimeline(a.json); more = !!(o.bottom || o.press);
      o.tweets.forEach(function (t) { if (!seen[t.id]) { seen[t.id] = 1; list.push(t); } });
    });
    var main = list.filter(function (t) { return t.id === id; })[0];
    var seenOn = xScreen(id);
    // Signed out, X sends an answer with the words left out; the screen has them.
    if (!main || (!main.full_text && !(main.media || []).length && seenOn && (seenOn.post.text || seenOn.post.media.length))) return seenOn;
    var at = list.indexOf(main);
    return { type: 'post', network: 'x', id: id, post: slim(main), before: list.slice(0, at).filter(function (t) { return t.conv === main.conv; }).map(slim), replies: list.slice(at + 1).filter(function (t) { return !t.conv || t.conv === main.conv; }).map(slim), more: more, from: 'data' };
  }
  function slim(t) {
    return { id: t.id, name: t.name, handle: t.screen_name, avatar: t.profile_image_url, date: t.created_at, text: t.full_text, url: t.url, group: t._g || '', replyTo: t.in_reply_to || '',
      media: (t.media || []).map(function (m) { return { type: m.type, thumb: m.thumbnail, src: m.type === 'photo' ? m.original : '', w: m.w, h: m.h, alt: m.alt }; }),
      stats: { replies: t.reply_count, reposts: t.retweet_count, likes: t.favorite_count, views: t.views_count },
      quote: t._q ? { name: t._q.name, handle: t._q.screen_name, text: t._q.text, url: t._q.url, media: (t._q.media || []).map(function (m) { return { type: m.type, thumb: m.thumbnail, src: '' }; }) } : null };
  }
  // Signed out, X sometimes draws the page without the answers above. Then it's read from the screen.
  function xScreen(id) {
    var arts = qa('article').map(function (a) {
      var link = qa('a[href*="/status/"]', a).filter(function (l) { return q('time', l); })[0], m = link ? link.getAttribute('href').match(/^(?:https:\/\/x\.com)?\/(\w+)\/status\/(\d+)/) : null;
      var tx = q('[data-testid="tweetText"]', a), nm = q('[data-testid="User-Name"]', a), av = q('[data-testid="Tweet-User-Avatar"] img', a), tm = q('time', a);
      var words = nm ? clean(nm.innerText).split('\n') : [];
      return { id: m ? m[2] : '', handle: m ? m[1] : ((words.join(' ').match(/@(\w+)/) || [])[1] || ''), name: words[0] || '', avatar: av ? av.src : '', date: tm ? iso(tm.getAttribute('datetime')) : '', text: tx ? clean(tx.innerText) : '', url: m ? 'https://x.com/' + m[1] + '/status/' + m[2] : '', group: '', replyTo: '',
        media: qa('[data-testid="tweetPhoto"] img, img[src*="pbs.twimg.com/media"], video', a).filter(function (x, i, all) { return all.indexOf(x) === i; }).map(function (i) { return i.tagName === 'VIDEO' ? { type: 'video', thumb: i.poster, src: '' } : { type: 'photo', thumb: i.src, src: i.src.replace(/name=\w+/, 'name=orig'), alt: i.alt }; }), stats: {}, quote: null };
    }).filter(function (t) { return t.id || t.text; });
    var main = arts.filter(function (t) { return t.id === id; })[0] || arts[0];
    if (!main) return null;
    main.id = main.id || id; if (!main.url) main.url = 'https://x.com/i/web/status/' + id;
    var at = arts.indexOf(main);
    return { type: 'post', network: 'x', id: id, post: main, before: arts.slice(0, at), replies: arts.slice(at + 1), more: true, from: 'screen' };
  }
  // One more helping of replies: scrolls down as you would, and opens "Show more replies" when that's what is there.
  async function xMore() {
    var before = (window.__alcoveX || []).length, c;
    for (var i = 0; i < 16 && (window.__alcoveX || []).length === before; i++) {
      if (i) window.scrollTo(0, Math.max(0, document.documentElement.scrollHeight - innerHeight - 600));
      window.scrollTo(0, document.documentElement.scrollHeight);
      if (i === 6) { c = qa('[data-testid="cellInnerDiv"]').reverse().filter(function (x) { return !q('article', x) && q('button,[role="button"]', x) && /show/i.test(x.textContent); })[0]; if (c) q('button,[role="button"]', c).click(); }
      await sleep(500);
    }
    await sleep(600);
    return (window.__alcoveX || []).length > before;
  }

  /* ---- Instagram ---- */

  function instagram() {
    var m = location.pathname.match(/\/(p|reel|reels|tv)\/([\w-]+)/);
    if (!m) return null;
    var t = meta('og:title'), d = meta('og:description');
    var cap = (t.match(/on Instagram: ["“]([\s\S]*)["”]\s*$/) || [])[1] || (d.match(/: ["“]([\s\S]*)["”]\.?\s*$/) || [])[1] || '';
    var handle = (d.match(/- ([\w.]+) on /) || [])[1] || '', name = (t.match(/^([\s\S]*?) on Instagram/) || [])[1] || handle;
    var likes = (d.match(/^([\d.,KMB]+) likes/) || [])[1] || '', comments = (d.match(/([\d.,KMB]+) comments/) || [])[1] || '';
    var times = qa('time[datetime]'), pics = [], seen = {};
    var tiles = qa('main article img, main [role="presentation"] img, article img, main img').filter(function (i) { return (i.naturalWidth || 0) >= 400 && !/profile picture/i.test(i.alt || ''); });
    tiles.forEach(function (i) { var k = (i.currentSrc || i.src).split('?')[0]; if (!seen[k] && !i.closest('a[href*="/p/"]:not([href*="' + m[2] + '"])')) { seen[k] = 1; pics.push({ type: 'photo', src: i.currentSrc || i.src, thumb: i.currentSrc || i.src, alt: i.alt || '', w: i.naturalWidth, h: i.naturalHeight }); } });
    if (!pics.length && meta('og:image')) pics.push({ type: /reel|tv/.test(m[1]) ? 'video' : 'photo', src: meta('og:image'), thumb: meta('og:image'), alt: '' });
    var video = !!q('main video, article video') || /reel|tv/.test(m[1]);
    if (video) { pics = [{ type: 'video', src: '', thumb: meta('og:image') || (q('video') || {}).poster || '', alt: '' }]; }
    var av = qa('img').filter(function (i) { return /profile picture/i.test(i.alt || '') && (!handle || (i.alt || '').indexOf(handle) >= 0); })[0];
    // Comments: each is a small block with a name link, a time and some text.
    var com = [], had = {};
    qa('ul li, div').forEach(function (b) {
      if (com.length > 400 || b.children.length > 8 || b.children.length < 1) return;
      var tm = qa('time', b); if (tm.length !== 1) return;
      var a = qa('a[href^="/"]', b).filter(function (x) { return /^\/[\w.]+\/$/.test(x.getAttribute('href')) && clean(x.textContent); })[0]; if (!a) return;
      var who = a.getAttribute('href').replace(/\//g, ''), lines = clean(b.innerText).split('\n').map(clean).filter(function (l) { return l && l !== who && !/^(like|reply|follow|•|see translation|view replies.*|verified|edited|\d+[smhdwy]|[\d,.]+ likes?|hide replies)$/i.test(l); });
      var text = lines.join('\n'); if (!text || text.length > 2500 || (who === handle && text === clean(cap))) return;
      var key = who + '|' + text; if (had[key]) return; had[key] = 1;
      var ci = q('img', b);
      com.push({ id: key.slice(0, 80), handle: who, name: who, avatar: ci ? ci.src : '', date: iso(tm[0].getAttribute('datetime')), text: text, media: [], stats: {}, url: '' });
    });
    if (!cap && !pics.length) return null;
    return { type: 'post', network: 'instagram', id: m[2], post: { id: m[2], name: clean(name), handle: handle, avatar: av ? av.src : '', date: times[0] ? iso(times[0].getAttribute('datetime')) : '', text: clean(cap), url: 'https://www.instagram.com/' + (m[1] === 'reels' ? 'reel' : m[1]) + '/' + m[2] + '/', media: pics, stats: { likes: likes, replies: comments }, quote: null }, before: [], replies: com, more: false, from: 'screen' };
  }
  async function instagramMore() {
    var n = document.body.innerText.length;
    var box = qa('main div, article ul').filter(function (e) { return e.scrollHeight > e.clientHeight + 80 && /auto|scroll/.test(getComputedStyle(e).overflowY); })[0];
    for (var i = 0; i < 6; i++) {
      if (box) box.scrollTop = box.scrollHeight; else window.scrollTo(0, document.documentElement.scrollHeight);
      await sleep(700);
      if (document.body.innerText.length > n + 40) return true;
    }
    return false;
  }

  /* ---- videos ---- */

  function tiktok() {
    var v = null;
    try { v = JSON.parse(q('#__UNIVERSAL_DATA_FOR_REHYDRATION__').textContent).__DEFAULT_SCOPE__['webapp.video-detail'].itemInfo.itemStruct; } catch (_) {}
    if (!v || !v.id) return null;
    var s = v.stats || {}, au = v.author || {};
    return { type: 'video', network: 'tiktok', id: v.id, title: clean(v.desc) || 'TikTok by @' + au.uniqueId, channel: au.nickname || au.uniqueId, handle: au.uniqueId, avatar: au.avatarThumb || '', date: v.createTime ? new Date(v.createTime * 1000).toISOString() : '', seconds: num((v.video || {}).duration), text: v.desc || '', thumb: (v.video || {}).originCover || (v.video || {}).cover || '', w: num((v.video || {}).width), h: num((v.video || {}).height), extra: (v.music || {}).title || '',
      images: ((v.imagePost || {}).images || []).map(function (i) { return ((i.imageURL || {}).urlList || [])[0]; }).filter(Boolean),
      stats: { views: num(s.playCount), likes: num(s.diggCount), replies: num(s.commentCount), shares: num(s.shareCount) }, url: 'https://www.tiktok.com/@' + au.uniqueId + '/video/' + v.id };
  }
  function youtube() {
    var p = window.ytInitialPlayerResponse;
    if (!p) { var s = qa('script').filter(function (x) { return /ytInitialPlayerResponse\s*=/.test(x.textContent); })[0]; try { p = JSON.parse(s.textContent.match(/ytInitialPlayerResponse\s*=\s*(\{[\s\S]*?\});(?:var|<\/script>|$)/)[1]); } catch (_) {} }
    var v = (p || {}).videoDetails;
    if (!v || !v.title) {
      // Nothing but the page's own description of itself: still enough for a card.
      var vid = (location.search.match(/[?&]v=([\w-]{11})/) || location.pathname.match(/\/(?:shorts|live)\/([\w-]{11})/) || [])[1], tt = meta('og:title') || meta('title');
      if (!vid || !tt) return null;
      var dm = meta('duration').match(/PT(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?/), nm = q('[itemprop="author"] [itemprop="name"]');
      return { type: 'video', network: 'youtube', id: vid, title: tt, channel: nm ? nm.getAttribute('content') : '', handle: '', avatar: '', date: iso(meta('datePublished') || meta('uploadDate')), seconds: dm ? num(dm[1] || 0) * 3600 + num(dm[2] || 0) * 60 + num(dm[3] || 0) : 0, text: meta('og:description') || meta('description'), thumb: 'https://i.ytimg.com/vi/' + vid + '/maxresdefault.jpg', thumb2: 'https://i.ytimg.com/vi/' + vid + '/hqdefault.jpg', w: 1280, h: 720, extra: '', stats: { views: num(meta('interactionCount')) }, url: 'https://www.youtube.com/watch?v=' + vid, live: false };
    }
    var m = ((p.microformat || {}).playerMicroformatRenderer) || {}, id = v.videoId;
    return { type: 'video', network: 'youtube', id: id, title: v.title, channel: v.author, handle: '', avatar: '', date: iso(m.publishDate || m.uploadDate), seconds: num(v.lengthSeconds), text: v.shortDescription || '', thumb: 'https://i.ytimg.com/vi/' + id + '/maxresdefault.jpg', thumb2: 'https://i.ytimg.com/vi/' + id + '/hqdefault.jpg', w: 1280, h: 720, extra: m.category || '', stats: { views: num(v.viewCount), likes: num(m.likeCount) }, url: 'https://www.youtube.com/watch?v=' + id, live: !!v.isLiveContent };
  }
  function otherVideo() {
    var ld = jsonLd().filter(function (x) { return x['@type'] === 'VideoObject'; })[0];
    if (!ld && !/^video/.test(meta('og:type'))) return null;
    ld = ld || {};
    var d = String(ld.duration || '').match(/PT(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?/), au = ld.author || {};
    return { type: 'video', network: host(), id: location.href, title: clean(ld.name || meta('og:title') || document.title), channel: clean(au.name || meta('og:site_name') || host()), handle: '', avatar: '', date: iso(ld.uploadDate), seconds: d ? num(d[1] || 0) * 3600 + num(d[2] || 0) * 60 + num(d[3] || 0) : num(meta('og:video:duration') || meta('video:duration')), text: clean(ld.description || meta('og:description')), thumb: abs([].concat(ld.thumbnailUrl || meta('og:image'))[0] || ''), w: 1280, h: 720, extra: '', stats: {}, url: location.href };
  }

  /* ---- which kind of page is it? ---- */

  function kind() {
    var h = host(), p = location.pathname;
    if (/^(x|twitter|mobile\.twitter|mobile\.x)\.com$/.test(h) && /\/status(es)?\/\d+/.test(p)) return 'x';
    if (/(^|\.)instagram\.com$/.test(h) && /\/(p|reel|reels|tv)\//.test(p)) return 'instagram';
    if (/(^|\.)tiktok\.com$/.test(h) && /\/(video|photo)\/\d+/.test(p)) return 'tiktok';
    if (/(^|\.)youtube\.com$/.test(h) && (/^\/watch/.test(p) || /^\/(shorts|live)\//.test(p))) return 'youtube';
    if (/^(vimeo\.com|dailymotion\.com|bilibili\.com|nicovideo\.jp|streamable\.com|twitch\.tv)$/.test(h)) return 'video';
    if (/(^|\.)reddit\.com$/.test(h)) return 'reddit';
    if (forumOf(document)) return 'thread';
    if (/^discourse/i.test(meta('generator')) && /\/t\//.test(p)) return 'discourse';
    return 'article';
  }

  // Waits (politely, up to [ms]) until what [kind] needs is on the page.
  async function ready(ms) {
    var k = kind(), end = Date.now() + ms;
    while (Date.now() < end) {
      if (k === 'x' && ((window.__alcoveX || []).length || q('article [data-testid="tweetText"], article time') || /page doesn.t exist|something went wrong/i.test(document.body.innerText))) { await sleep(1200); return true; }
      if (k === 'instagram' && (meta('og:description') || q('main img'))) { await sleep(1500); return true; }
      if (k === 'tiktok' && tiktok()) return true;
      if (k === 'youtube' && youtube()) return true;
      if (!/^(x|instagram|tiktok|youtube)$/.test(k)) return true;
      await sleep(300);
    }
    return false;
  }

  // Scrolls to the bottom and back, so pictures that wait to be seen are loaded.
  async function wake(maxMs) {
    var end = Date.now() + (maxMs || 12000), y = 0;
    while (Date.now() < end && y < document.documentElement.scrollHeight) { y += Math.max(400, innerHeight * 0.9); window.scrollTo(0, y); await sleep(140); }
    window.scrollTo(0, 0);
    await sleep(500);
  }

  // Hides what's left of banners and pop-ups before the full page is kept. Nothing is pressed.
  function unclutter(extra) {
    var gone = 0;
    (extra || []).forEach(function (s) { try { qa(s).forEach(function (e) { e.remove(); gone++; }); } catch (_) {} });
    qa('body *').forEach(function (e) {
      var st = getComputedStyle(e); if (st.position !== 'fixed' && st.position !== 'sticky') return;
      var r = e.getBoundingClientRect(), t = (e.innerText || '').slice(0, 1500), id = (e.id + ' ' + e.className).toLowerCase();
      var covers = r.width * r.height > innerWidth * innerHeight * 0.45;
      if (/cookie|consent|gdpr|privacy choices|your privacy/i.test(t + id) || (covers && /subscribe|newsletter|sign up|ad ?blocker|allow ads|notifications/i.test(t)) || /(^|[-_ ])(ad|ads|advert|sponsor)([-_ ]|$)/.test(id) || (covers && !t.trim() && st.position === 'fixed')) { e.remove(); gone++; }
    });
    [document.documentElement, document.body].forEach(function (e) { if (e && getComputedStyle(e).overflow === 'hidden') { e.style.setProperty('overflow', 'visible', 'important'); if (e === document.body && getComputedStyle(e).position === 'fixed') e.style.setProperty('position', 'static', 'important'); } });
    return gone;
  }

  function read() {
    var k = kind();
    switch (k) {
      case 'x': return xPost();
      case 'instagram': return instagram();
      case 'tiktok': return tiktok();
      case 'youtube': return youtube();
      case 'video': return otherVideo() || article();
      case 'thread': return thread();
      default: return article();
    }
  }

  /* ---- answers that take a while: started here, then collected in pieces ---- */

  var jobs = {}, nextJob = 1;
  function start(name, args) {
    var id = String(nextJob++), j = (jobs[id] = { done: false, note: '' });
    Promise.resolve().then(function () { return api[name].apply(null, args || []); }).then(function (v) { j.text = JSON.stringify(v === undefined ? null : v); j.done = true; }, function (e) { j.error = String((e && e.message) || e); j.done = true; });
    return id;
  }
  function poll(id) { var j = jobs[id]; return j ? JSON.stringify({ done: j.done, error: j.error || '', length: j.text ? j.text.length : 0, note: api.note || '' }) : JSON.stringify({ done: true, error: 'The page was reloaded' }); }
  function piece(id, from, to) { return jobs[id].text.slice(from, to); }
  function drop(id) { delete jobs[id]; return true; }

  // The full page as one file, made by SingleFile (when it's installed).
  async function singleFile(options) {
    var o = Object.assign({}, options);
    api.note = 'Reading the page';
    o.onprogress = function (e) {
      if (e.type === e.RESOURCES_INITIALIZED) api.total = e.detail.max;
      if (e.type === e.RESOURCE_LOADED) { api.got = (api.got || 0) + 1; api.note = 'Pictures and styles: ' + api.got + ' of ' + (api.total || '?'); }
      if (e.type === e.PAGE_ENDED) api.note = 'Writing the file';
    };
    api.got = 0;
    var d = await window.singlefile.getPageData(o);
    return { title: d.title, content: d.content };
  }

  var api = { note: '', kind: kind, problem: problem, ready: ready, wake: wake, unclutter: unclutter, read: read, article: article, thread: thread, threadPage: threadPage, discourse: discourse, discourseMore: discourseMore, nextLink: nextLink, xMore: xMore, instagramMore: instagramMore, singleFile: singleFile, start: start, poll: poll, piece: piece, drop: drop };
  return api;
})();
true;
