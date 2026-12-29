// Runs before the page's own scripts. On X, it keeps a copy of the answers the page receives for the
// post that was opened, so the post and its replies can be saved as data instead of guessed from the screen.
(function () {
  if (window.__alcoveStart) return;
  window.__alcoveStart = true;
  if (!/(^|\.)(x|twitter)\.com$/.test(location.hostname)) return;
  var kept = (window.__alcoveX = []);
  var wanted = /\/graphql\/[^/]+\/(TweetDetail|TweetResultByRestId|TweetResultsByRestIds)/;
  function keep(url, text) {
    try {
      kept.push({ url: String(url), json: JSON.parse(text) });
      if (kept.length > 60) kept.shift();
    } catch (_) {}
  }
  var open = XMLHttpRequest.prototype.open;
  XMLHttpRequest.prototype.open = function (method, url) {
    if (wanted.test(url)) {
      this.addEventListener('load', function () {
        try { keep(url, this.responseType === '' || this.responseType === 'text' ? this.responseText : JSON.stringify(this.response)); } catch (_) {}
      });
    }
    return open.apply(this, arguments);
  };
  var nativeFetch = window.fetch;
  window.fetch = function (input) {
    var url = typeof input === 'string' ? input : (input && input.url) || String(input);
    var p = nativeFetch.apply(this, arguments);
    if (wanted.test(url)) p.then(function (r) { r.clone().text().then(function (t) { keep(url, t); }); }).catch(function () {});
    return p;
  };
})();
// Sites asking to send notifications: Alcove never takes them, so nobody is asked.
try { if (window.Notification) { Notification.requestPermission = function (f) { if (f) f('denied'); return Promise.resolve('denied'); }; Object.defineProperty(Notification, 'permission', { get: function () { return 'denied'; } }); } } catch (_) {}
