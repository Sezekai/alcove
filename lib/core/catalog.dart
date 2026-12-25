/// Sources Alcove suggests on the Discover page. Checked by `tools/check_feeds.dart`.
class Suggestion {
  const Suggestion(this.title, this.section, this.url, this.about, {this.letter = false, this.page = ''});
  final String title, section, url, about;

  /// A newsletter. Without a feed of its own, [url] is empty and [page] is where to sign up.
  final bool letter;
  final String page;
}

const sectionNames = ['Tech', 'Gaming', 'Anime', 'Manga', 'Movies'];

const suggestions = [
  Suggestion('Ars Technica', 'Tech', 'https://feeds.arstechnica.com/arstechnica/index', 'Long, careful tech and science reporting'),
  Suggestion('The Verge', 'Tech', 'https://www.theverge.com/rss/index.xml', 'Gadgets, software and the companies behind them'),
  Suggestion('BBC Technology', 'Tech', 'https://feeds.bbci.co.uk/news/technology/rss.xml', 'The day\'s tech news, briefly'),
  Suggestion('9to5Google', 'Tech', 'https://9to5google.com/feed/', 'Android and Google'),
  Suggestion('Tom\'s Hardware', 'Tech', 'https://www.tomshardware.com/feeds/all', 'PC parts, laptops and graphics cards'),
  Suggestion('Hacker News, front page', 'Tech', 'https://hnrss.org/frontpage', 'What programmers are reading'),
  Suggestion('TLDR', 'Tech', 'https://tldr.tech/api/rss/tech', 'A daily digest of tech and programming', letter: true, page: 'https://tldr.tech/'),
  Suggestion('PC Gamer', 'Gaming', 'https://www.pcgamer.com/rss/', 'PC games: news, reviews and guides'),
  Suggestion('Eurogamer', 'Gaming', 'https://www.eurogamer.net/feed', 'News, reviews and Digital Foundry'),
  Suggestion('Rock Paper Shotgun', 'Gaming', 'https://www.rockpapershotgun.com/feed', 'PC games, with a sense of humour'),
  Suggestion('Gematsu', 'Gaming', 'https://www.gematsu.com/feed', 'Japanese games, as they\'re announced'),
  Suggestion('Siliconera', 'Gaming', 'https://www.siliconera.com/feed/', 'Japanese games and their characters'),
  Suggestion('VGC', 'Gaming', 'https://www.videogameschronicle.com/feed/', 'Games industry news'),
  Suggestion('Automaton West', 'Gaming', 'https://automaton-media.com/en/feed/', 'News and interviews from Japan'),
  Suggestion('GameDiscoverCo', 'Gaming', 'https://newsletter.gamediscover.co/feed', 'How games get found and sold', letter: true, page: 'https://newsletter.gamediscover.co/'),
  Suggestion('Lovely Indies', 'Gaming', '', 'Small and unusual indie games', letter: true, page: 'https://www.google.com/search?q=Lovely+Indies+newsletter'),
  Suggestion('Anime News Network', 'Anime', 'https://www.animenewsnetwork.com/all/rss.xml?ann-edition=us', 'The most complete anime news', page: 'https://www.animenewsnetwork.com/'),
  Suggestion('MyAnimeList News', 'Anime', 'https://myanimelist.net/rss/news.xml', 'Announcements, casts and air dates'),
  Suggestion('Crunchyroll News', 'Anime', 'https://cr-news-api-service.prd.crunchyrollsvc.com/v1/en-US/rss', 'Premieres, trailers and features'),
  Suggestion('Anime Corner', 'Anime', 'https://animecorner.me/feed/', 'News and weekly rankings'),
  Suggestion('Anime Trending', 'Anime', 'https://anitrendz.net/news/feed/', 'Charts, interviews and seasonal previews', letter: true, page: 'https://anitrendz.net/news/'),
  Suggestion('Animenomics', 'Anime', 'https://animenomics.substack.com/feed', 'The business of anime and manga', letter: true, page: 'https://animenomics.com/'),
  Suggestion('Otaku USA', 'Manga', 'https://otakuusamagazine.com/feed/', 'Manga and anime news and reviews'),
  Suggestion('The Beat', 'Manga', 'https://www.comicsbeat.com/feed/', 'Comics and manga news and culture'),
  Suggestion('Anime UK News', 'Manga', 'https://animeuknews.net/feed/', 'Manga and light novel reviews'),
  Suggestion('Okazu', 'Manga', 'https://okazu.yuricon.com/feed/', 'Manga reviews, every week'),
  Suggestion('/Film', 'Movies', 'https://www.slashfilm.com/feed/', 'Film and TV news and features'),
  Suggestion('Collider', 'Movies', 'https://collider.com/feed/', 'Film and TV news and interviews'),
  Suggestion('IndieWire', 'Movies', 'https://www.indiewire.com/feed/', 'Independent film, festivals and awards'),
  Suggestion('Deadline', 'Movies', 'https://deadline.com/v/film/feed/', 'Who\'s making what'),
  Suggestion('Total Film', 'Movies', 'https://www.gamesradar.com/feeds/tag/movies/', 'The magazine\'s film coverage on GamesRadar', letter: true, page: 'https://www.gamesradar.com/totalfilm/'),
  Suggestion('JoBlo', 'Movies', 'https://www.joblo.com/feed/', 'Film news, trailers and the weekly letter', letter: true, page: 'https://www.joblo.com/'),
];
