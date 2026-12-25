// From Tweet Browser (lib/xparse.js): reads the answers X sends to its own page. Kept in step with that file.
window.__alcoveXParse = (function () {
// Turns the answers X's own page receives into this app's tweet format (the same one the export files use).
// Pure functions, no Electron, so they can be tested on their own.

const get = (o, ...ks) => ks.reduce((a, k) => (a == null ? undefined : a[k]), o);
const first = (...v) => v.find((x) => x !== undefined && x !== null);
const num = (v) => { const n = Number(v); return Number.isFinite(n) ? n : 0; };
const dec = (s) => String(s || '').replace(/&(amp|lt|gt|quot|#39);/g, (m, e) => ({ amp: '&', lt: '<', gt: '>', quot: '"', '#39': "'" }[e]));

// X's request addresses look like /i/api/graphql/<id>/<Name>?variables=…
function opOf(url) {
  const m = String(url).match(/\/graphql\/[^/]+\/([A-Za-z0-9_]+)/);
  if (m) return m[1];
  const r = String(url).match(/\/i\/api\/(?:1\.1|2)\/(.+?)\.json/);
  return r ? r[1] : '';
}
function varsOf(url, body) {
  try { const v = new URL(url).searchParams.get('variables'); if (v) return JSON.parse(v); } catch {}
  try { const b = JSON.parse(body || ''); if (b && b.variables) return b.variables; } catch {}
  return {};
}

function normUser(res) {
  const r = res && res.result ? res.result : res;
  if (!r || r.__typename === 'UserUnavailable') return null;
  const l = r.legacy || {}, core = r.core || {}, rel = r.relationship_perspectives || {}, rc = r.relationship_counts || {}, tc = r.tweet_counts || {};
  const screen = first(core.screen_name, l.screen_name);
  if (!screen || !/^[A-Za-z0-9_]{1,20}$/.test(screen)) return null;
  const w = r.website || {}, site = first(get(l, 'entities', 'url', 'urls', 0, 'expanded_url'), w.expanded_url, w.url, get(w, 'urls', 0, 'expanded_url'));
  const map = {};
  (get(l, 'entities', 'description', 'urls') || get(r, 'profile_bio', 'entities', 'description', 'urls') || get(r, 'profile_bio', 'entities', 'urls') || []).forEach((u) => { map[u.url] = u.expanded_url; });
  const made = Date.parse(first(core.created_at, l.created_at) || '');
  return {
    _u: 1, id: String(r.rest_id || l.id_str || ''), screen_name: screen, name: dec(first(core.name, l.name, screen)),
    profile_image_url: first(get(r, 'avatar', 'image_url'), l.profile_image_url_https, ''),
    profile_banner_url: first(l.profile_banner_url, get(r, 'banner', 'image_url'), ''),
    description: dec(first(l.description, get(r, 'profile_bio', 'description'), '')), desc_urls: map,
    location: first(get(r, 'location', 'location'), typeof l.location === 'string' ? l.location : undefined, ''),
    website: site || '', url: 'https://x.com/' + screen,
    followers_count: num(first(l.followers_count, rc.followers)), friends_count: num(first(l.friends_count, rc.following)), statuses_count: num(first(l.statuses_count, tc.tweets)),
    favourites_count: num(first(l.favourites_count, get(r, 'action_counts', 'favorites_count'))), media_count: num(first(l.media_count, tc.media_tweets)),
    is_blue_verified: !!r.is_blue_verified, verified_type: first(get(r, 'verification', 'verified_type'), l.verified_type) || null,
    protected: !!first(get(r, 'privacy', 'protected'), l.protected),
    following: !!first(rel.following, rel.live_following, l.following), followed_by: !!first(rel.followed_by, l.followed_by),
    muting: !!first(rel.muting, l.muting), blocking: !!first(rel.blocking, l.blocking),
    created_at: made ? new Date(made).toISOString() : '',
  };
}

function normMedia(list) {
  return (list || []).filter((m) => m && (m.media_url_https || m.media_url)).map((m) => {
    const o = m.media_url_https || m.media_url, inf = m.original_info || {};
    const mp4 = ((m.video_info || {}).variants || []).filter((a) => a.content_type === 'video/mp4').sort((a, b) => num(b.bitrate) - num(a.bitrate))[0];
    const ext = (o.match(/\.(jpg|jpeg|png|webp)$/i) || [])[1];
    const photo = (name) => (ext ? o.replace(/\.\w+$/, '') + `?format=${ext.toLowerCase()}&name=${name}` : o);
    return {
      type: m.type === 'photo' ? 'photo' : m.type === 'animated_gif' ? 'animated_gif' : 'video',
      thumbnail: photo('medium'), original: m.type === 'photo' ? photo('orig') : mp4 ? mp4.url : '',
      url: m.url || '', w: inf.width, h: inf.height, alt: m.ext_alt_text || '',
    };
  });
}

function unwrap(r) {
  r = r && r.result ? r.result : r;
  if (r && r.__typename === 'TweetWithVisibilityResults') r = r.tweet;
  return r && r.legacy ? r : null;
}

function normTweet(res, depth = 0) {
  const r = unwrap(res);
  if (!r) return null;
  const l = r.legacy, u = normUser(get(r, 'core', 'user_results'));
  if (!u) return null;
  const inner = l.retweeted_status_result || r.retweeted_status_result;
  if (inner && depth === 0) {
    const t = normTweet(inner, 1);
    if (!t) return null;
    t.retweeted_status = u.screen_name;
    t._rt = { screen_name: u.screen_name, name: u.name, id: String(r.rest_id || l.id_str), at: iso(l.created_at) };
    return t;
  }
  const note = get(r, 'note_tweet', 'note_tweet_results', 'result');
  let text = note && note.text ? note.text : l.full_text || '';
  const media = normMedia(get(l, 'extended_entities', 'media') || get(l, 'entities', 'media'));
  media.forEach((m) => { if (m.url) text = text.split(m.url).join(''); });
  const qr = r.quoted_status_result || l.quoted_status_result, q = depth < 2 && qr ? normTweet(qr, 2) : null;
  const ent = (note && note.entity_set) || l.entities || {};
  (ent.urls || []).forEach((x) => {
    const full = x.expanded_url || x.url;
    if (q && /\/status\/\d+/.test(full) && full.includes(q.id)) text = text.split(x.url).join('');
    else if (x.url) text = text.split(x.url).join(full);
  });
  const id = String(r.rest_id || l.id_str);
  if (!/^\d+$/.test(id)) return null;
  const t = {
    id, created_at: iso(l.created_at), full_text: dec(text).trim(), media,
    screen_name: u.screen_name, name: u.name, profile_image_url: u.profile_image_url, user_id: u.id,
    in_reply_to: l.in_reply_to_screen_name || l.in_reply_to_status_id_str || null, retweeted_status: null,
    quoted_status: l.quoted_status_id_str || (q ? q.id : null),
    favorite_count: num(l.favorite_count), retweet_count: num(l.retweet_count), quote_count: num(l.quote_count),
    reply_count: num(l.reply_count), bookmark_count: num(l.bookmark_count), views_count: num(get(r, 'views', 'count')),
    url: `https://x.com/${u.screen_name}/status/${id}`, conv: l.conversation_id_str || '', lang: l.lang || '',
    favorited: !!l.favorited, bookmarked: !!l.bookmarked, following: u.following, muting: u.muting, blocking: u.blocking, _live: 1,
  };
  if (q) t._q = { id: q.id, name: q.name, screen_name: q.screen_name, text: q.full_text, url: q.url, media: q.media };
  return t;
}
function iso(s) { const d = Date.parse(s || ''); return d ? new Date(d).toISOString() : ''; }

// Every place X lists things uses "instructions" with "entries". Finds them wherever they are in the answer.
function findInstructions(o, out = [], depth = 0) {
  if (!o || typeof o !== 'object' || depth > 12) return out;
  if (Array.isArray(o.instructions)) { out.push(...o.instructions); return out; }
  for (const k of Object.keys(o)) findInstructions(o[k], out, depth + 1);
  return out;
}

function parseTimeline(json) {
  const out = { tweets: [], users: [], lists: [], bottom: '', press: '', entries: 0, ads: 0, unread: 0, found: false };
  const seen = new Set(), ins = findInstructions(json);
  out.found = ins.length > 0;
  let group = '', last = null; // replies that belong together arrive as one group
  const item = (c, pinned) => {
    if (!c) return;
    if (c.cursorType) { if (last && /^ShowMore$/i.test(c.cursorType)) last._more = 1; return; }
    if (c.promotedMetadata || c.promoted_metadata) { out.ads++; return; }
    if (c.tweet_results) {
      const t = normTweet(c.tweet_results);
      if (t) { if (pinned) t._pin = 1; t._g = group; last = t; if (!seen.has(t.id)) { seen.add(t.id); out.tweets.push(t); } } else out.unread++;
    } else if (c.user_results) { const u = normUser(c.user_results); if (u) out.users.push(u); else out.unread++; } else if (c.list) { const l = normList(c.list); if (l) out.lists.push(l); }
  };
  const entry = (e, pinned) => {
    if (!e) return;
    const id = String(e.entryId || ''), c = e.content || {};
    if (/^promoted/i.test(id)) { out.ads++; return; }
    if (c.cursorType === 'Bottom' || (c.entryType === 'TimelineTimelineCursor' && /cursor-bottom/.test(id))) { out.bottom = c.value || ''; return; }
    // In replies the "there is more" marker is wrapped once more.
    const cu = c.itemContent && c.itemContent.cursorType ? c.itemContent : null;
    if (cu) { if (cu.cursorType === 'Bottom') out.bottom = cu.value || ''; else if (/^ShowMoreThreads/.test(cu.cursorType)) out.press = cu.value || '1'; return; }
    if (/^cursor-/.test(id)) return;
    if (/^(who-to-follow|who-to-subscribe|community-to-join|messageprompt|relevanceprompt)/i.test(id)) return;
    out.entries++; group = id; last = null;
    item(c.itemContent || get(e, 'item', 'itemContent'), pinned);
    (c.items || []).forEach((i) => { if (!/promoted/i.test(i.entryId || '')) item(get(i, 'item', 'itemContent')); });
  };
  ins.filter(Boolean).forEach((i) => {
    if (i.entry) entry(i.entry, i.type === 'TimelinePinEntry');
    (i.entries || []).forEach((e) => entry(e));
    (i.moduleItems || []).forEach((m) => { out.entries++; group = String(i.moduleEntryId || ''); item(get(m, 'item', 'itemContent')); });
  });
  return out;
}

function normList(l) {
  l = l.list || l;
  const id = String(l.id_str || l.rest_id || '');
  if (!id || !l.name) return null;
  const o = normUser(l.user_results) || {};
  return { id, name: dec(l.name), members: num(l.member_count), private: /private/i.test(l.mode || ''), owner: o.screen_name || '', banner: get(l, 'custom_banner_media', 'media_info', 'original_img_url') || get(l, 'default_banner_media', 'media_info', 'original_img_url') || '' };
}

function findUser(json) { return normUser(get(json, 'data', 'user') || get(json, 'data', 'user_result_by_screen_name')); }

// What an answer looks like, without any of its contents: only key names. For the report the owner can copy.
function shape(o, depth = 0) {
  if (Array.isArray(o)) return o.length ? [shape(o[0], depth + 1)] : [];
  if (!o || typeof o !== 'object') return typeof o;
  if (depth > 6) return '…';
  const r = {};
  Object.keys(o).filter((k) => /^[A-Za-z_]{1,48}$/.test(k)).slice(0, 25).forEach((k) => { r[k] = shape(o[k], depth + 1); });
  return r;
}

return { opOf, varsOf, normUser, normTweet, normMedia, parseTimeline };
})();
