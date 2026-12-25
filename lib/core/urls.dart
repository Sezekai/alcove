/// Web addresses: making two spellings of the same page match, and finding
/// the real page behind a share link.
library;

const _tracking = {
  'fbclid', 'gclid', 'dclid', 'msclkid', 'igshid', 'igsh', 'mc_cid', 'mc_eid', 'ref_src', 'ref_url', 'si', 'feature', 'spm', 'yclid', '_ga', '_gl', 'bqrl', 'avpt', 'shem', 'kgs', '_r', '_t', 'cmpid', 'ocid', 'smid', 'share_id', 'guccounter', 'guce_referrer', 'guce_referrer_sig', 'sfnsn', 'mibextid', 'rdid', 'share_url', 'img_index', 'hl',
};

/// The same page always gives the same text: no http/https or www difference,
/// no tracking bits, no page number for a thread, and posts by their number
/// (accounts get renamed).
String canon(String raw) {
  var u = Uri.tryParse(raw.trim());
  if (u == null || u.host.isEmpty) return raw.trim();
  var host = u.host.toLowerCase().replaceFirst(RegExp(r'^(www|m|mobile|amp)\.'), '');
  var path = u.path;
  if (host == 'twitter.com') host = 'x.com';
  if (host == 'youtu.be' && path.length > 1) return 'youtube.com/watch?v=${path.substring(1).split('/').first}';
  if (host == 'youtube.com' || host == 'music.youtube.com') {
    final v = u.queryParameters['v'] ?? RegExp(r'^/(?:shorts|live|embed)/([\w-]{11})').firstMatch(path)?.group(1);
    if (v != null) return 'youtube.com/watch?v=$v';
  }
  if (host == 'x.com') {
    final m = RegExp(r'/status(?:es)?/(\d+)').firstMatch(path);
    if (m != null) return 'x.com/status/${m[1]}';
  }
  if (host == 'tiktok.com') {
    final m = RegExp(r'/(?:video|photo)/(\d+)').firstMatch(path);
    if (m != null) return 'tiktok.com/video/${m[1]}';
  }
  if (host == 'instagram.com') {
    final m = RegExp(r'/(?:p|reel|reels|tv)/([\w-]+)').firstMatch(path);
    if (m != null) return 'instagram.com/p/${m[1]}';
  }
  if (host == 'old.reddit.com' || host == 'new.reddit.com') host = 'reddit.com';
  // A forum thread is one thing, whichever page was bookmarked.
  final t = RegExp(r'^(.*/threads/)(?:[^/]*\.)?(\d+)(?:/.*)?$').firstMatch(path);
  if (t != null) return '$host/threads/${t[2]}';
  final d = RegExp(r'^/t/(?:[^/]+/)?(\d+)(?:/\d+)?/?$').firstMatch(path);
  if (d != null) return '$host/t/${d[1]}';
  final q = Map.of(u.queryParametersAll)..removeWhere((k, _) => _tracking.contains(k.toLowerCase()) || k.toLowerCase().startsWith('utm_'));
  if (path.endsWith('/') && path.length > 1) path = path.substring(0, path.length - 1);
  if (path == '/') path = '';
  final keys = q.keys.toList()..sort();
  final qs = [for (final k in keys) for (final v in q[k]!) v.isEmpty ? k : '$k=$v'].join('&');
  // A "#…" only matters when it's an address of its own (#!/page).
  final frag = u.fragment.startsWith('!') || u.fragment.startsWith('/') ? '#${u.fragment}' : '';
  return '$host$path${qs.isEmpty ? '' : '?$qs'}$frag';
}

String hostOf(String url) {
  final h = Uri.tryParse(url)?.host.toLowerCase() ?? '';
  return h.replaceFirst(RegExp(r'^(www|m|mobile)\.'), '');
}

/// Links that only point somewhere else.
bool isShareLink(String url) {
  final h = hostOf(url);
  return const {'share.google', 't.co', 'bit.ly', 'tinyurl.com', 'vm.tiktok.com', 'vt.tiktok.com', 'goo.gl', 'g.co', 'lnkd.in', 'ow.ly', 'buff.ly', 'redd.it', 'amzn.to', 'youtu.be', 'fb.watch', 'is.gd', 'search.app'}.contains(h) ||
      (h == 'tiktok.com' && (Uri.parse(url).path.startsWith('/t/'))) ||
      (h == 'instagram.com' && Uri.parse(url).path.startsWith('/share/')) ||
      (h.startsWith('google.') && const {'/url', '/imgres'}.contains(Uri.parse(url).path));
}

/// The page named inside a Google result or redirect address, if that's what [url] is.
String? innerLink(String url) {
  final u = Uri.tryParse(url);
  if (u == null) return null;
  final h = hostOf(url);
  if (!h.startsWith('google.')) return null;
  final q = u.queryParameters;
  final to = u.path == '/imgres' ? q['imgrefurl'] : (u.path == '/url' ? q['url'] ?? q['q'] : null);
  return to != null && to.startsWith('http') ? to : null;
}

/// Finds a web address in shared text ("Look at this https://…").
String? linkIn(String text) => RegExp(r'https?://[^\s<>"]+').firstMatch(text)?.group(0)?.replaceFirst(RegExp(r'[).,;!?\]]+$'), '');

List<String> linksIn(String text) => [for (final m in RegExp(r'https?://[^\s<>"]+').allMatches(text)) m[0]!.replaceFirst(RegExp(r'[).,;\]]+$'), '')];

/// What a link is likely to be, before it's opened (for icons and filters).
String guessKind(String url) {
  final c = canon(url);
  if (c.startsWith('x.com/status/') || c.startsWith('instagram.com/p/')) return 'post';
  if (c.startsWith('youtube.com/watch') || c.startsWith('tiktok.com/video') || RegExp(r'^(vimeo\.com/\d|dailymotion\.com/video|streamable\.com/|twitch\.tv/videos)').hasMatch(c)) return 'video';
  if (RegExp(r'/threads/\d+$|/t/\d+$|viewtopic\.php|showthread\.php').hasMatch(c)) return 'thread';
  if (RegExp(r'\.(pdf|jpe?g|png|gif|webp|avif|epub)$', caseSensitive: false).hasMatch(Uri.tryParse(url)?.path ?? '')) return 'file';
  return 'article';
}
