import 'dart:convert';

import 'package:sqlite3/sqlite3.dart' show Row;

Map<String, dynamic> _map(Object? s) {
  try {
    return (jsonDecode('$s') as Map).cast<String, dynamic>();
  } catch (_) {
    return {};
  }
}

List<String> _list(Object? s) {
  try {
    return (jsonDecode('$s') as List).cast<String>();
  } catch (_) {
    return [];
  }
}

DateTime? _date(Object? v) => v is int && v > 0 ? DateTime.fromMillisecondsSinceEpoch(v) : null;

/// Something in the library: a saved page, thread, post, video or file, or just a link.
class Item {
  Item.of(Row r)
    : uid = r['uid'] as String,
      kind = r['kind'] as String,
      network = r['network'] as String? ?? '',
      url = r['url'] as String,
      canon = r['canon'] as String,
      title = r['title'] as String? ?? '',
      site = r['site'] as String? ?? '',
      byline = r['byline'] as String? ?? '',
      excerpt = r['excerpt'] as String? ?? '',
      published = _date(r['published']),
      added = _date(r['added']) ?? DateTime.fromMillisecondsSinceEpoch(0),
      saved = _date(r['saved']),
      source = r['source'] as String? ?? '',
      fav = r['fav'] == 1,
      read = r['read'] == 1,
      place = _map(r['place']),
      words = r['words'] as int? ?? 0,
      note = r['note'] as String? ?? '',
      tags = _list(r['tags']),
      folders = _list(r['folders']),
      meta = _map(r['meta']),
      dead = r['dead'] == 1,
      content = r['content'] as String? ?? '',
      size = r['size'] as int? ?? 0,
      textSize = r['textSize'] as int? ?? 0,
      thumb = r['thumb'] as String? ?? '',
      linkOnly = r['linkOnly'] == 1,
      here = r['l_content'] as String? ?? '',
      dir = r['l_dir'] as String? ?? '',
      mode = r['l_mode'] as String? ?? 'full',
      bytesHere = r['l_bytes'] as int? ?? 0,
      want = r['l_want'] as String? ?? '';

  final String uid, kind, network, url, canon, title, site, byline, excerpt, source, note, content, thumb;
  final DateTime? published, saved;
  final DateTime added;
  final bool fav, read, dead, linkOnly;
  final Map<String, dynamic> place, meta;
  final int words, size, textSize;
  final List<String> tags, folders;

  /// This device's copy: which version, where, whole or text only, and how big.
  final String here, dir, mode, want;
  final int bytesHere;

  bool get isThread => kind == 'thread';
  bool get isSaved => saved != null;
  bool get onThisDevice => here.isNotEmpty;

  /// Saved here, but the other device doesn't have it yet, or the other way round.
  bool get behind => content.isNotEmpty && here != content;
  int get pages => (meta['pages'] as num?)?.toInt() ?? 0;
  int get posts => (meta['posts'] as num?)?.toInt() ?? 0;
  int get newPosts => (meta['new'] as num?)?.toInt() ?? 0;
  bool get following => meta['follow'] != null && meta['follow'] != 'off';
  int get minutes => words == 0 ? 0 : (words / 230).ceil();
  String get heading => title.isEmpty ? url : title;

  /// Threads and long pages remember how far you got (0–1).
  double get progress => ((place['at'] as num?)?.toDouble() ?? 0).clamp(0.0, 1.0);
}

/// A bookmark waiting for a decision.
class Waiting {
  Waiting.of(Row r)
    : uid = r['uid'] as String,
      source = r['source'] as String? ?? '',
      url = r['url'] as String? ?? '',
      canon = r['canon'] as String? ?? '',
      title = r['title'] as String? ?? '',
      site = r['site'] as String? ?? '',
      cover = r['cover'] as String? ?? '',
      folder = r['folder'] as String? ?? '',
      tags = _list(r['tags']),
      note = r['note'] as String? ?? '',
      created = _date(r['created']) ?? DateTime.fromMillisecondsSinceEpoch(0),
      state = r['state'] as String? ?? 'waiting',
      fresh = r['fresh'] == 1,
      dead = r['dead'] == 1;
  final String uid, source, url, canon, title, site, cover, folder, note, state;
  final List<String> tags;
  final DateTime created;
  final bool fresh, dead;
  String get heading => title.isEmpty ? url : title;
}

class Feed {
  Feed.of(Row r)
    : uid = r['uid'] as String,
      url = r['url'] as String? ?? '',
      title = r['title'] as String? ?? '',
      site = r['site'] as String? ?? '',
      section = r['section'] as String? ?? '',
      kind = r['kind'] as String? ?? 'feed',
      keepFull = r['keepFull'] == 1,
      muted = r['muted'] == 1,
      error = r['error'] as String? ?? '',
      checked = _date(r['checked']),
      unread = r['unread'] as int? ?? 0;
  final String uid, url, title, site, section, kind, error;
  final bool keepFull, muted;
  final DateTime? checked;
  final int unread;
}

class Story {
  Story.of(Row r)
    : uid = r['uid'] as String,
      feed = r['feed'] as String,
      url = r['url'] as String? ?? '',
      canon = r['canon'] as String? ?? '',
      title = r['title'] as String? ?? '',
      author = r['author'] as String? ?? '',
      summary = r['summary'] as String? ?? '',
      image = r['image'] as String? ?? '',
      published = _date(r['published']) ?? DateTime.fromMillisecondsSinceEpoch(0),
      full = r['full'] == 1,
      grp = r['grp'] as String? ?? '',
      feedTitle = r['feedTitle'] as String? ?? '',
      section = r['section'] as String? ?? '',
      kind = r['kind'] as String? ?? 'feed',
      read = r['isRead'] == 1,
      buzz = (r['buzz'] as num?)?.toDouble() ?? 0;
  final String uid, feed, url, canon, title, author, summary, image, grp, feedTitle, section, kind;
  final DateTime published;
  final bool full, read;

  /// How much it's being talked about, from 0 (see Feeds._measure).
  final double buzz;

  /// The same story from other sources.
  List<Story> also = [];
}

/// "3 h ago", "12 Dec", "12 Dec 2023".
String ago(DateTime d) {
  final n = DateTime.now(), x = n.difference(d);
  if (x.inMinutes < 1) return 'just now';
  if (x.inMinutes < 60) return '${x.inMinutes} min ago';
  if (x.inHours < 24) return '${x.inHours} h ago';
  if (x.inDays < 7) return '${x.inDays} d ago';
  return shortDate(d);
}

const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
String shortDate(DateTime d) => '${d.day} ${months[d.month - 1]}${d.year == DateTime.now().year ? '' : ' ${d.year}'}';
String count(int n) => n.toString().replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},');
String big(num n) => n >= 1e6 ? '${(n / 1e6).toStringAsFixed(1).replaceFirst('.0', '')}M' : (n >= 10000 ? '${(n / 1000).toStringAsFixed(1).replaceFirst('.0', '')}K' : count(n.toInt()));
String plural(int n, String one, [String? many]) => '${count(n)} ${n == 1 ? one : (many ?? '${one}s')}';
