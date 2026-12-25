# Alcove: product notes

## Who and what it's for
One owner, keeping a chosen few pages from thousands of bookmarks: articles, very long ResetEra threads, posts and video details, readable offline for good on a Windows laptop and a folding phone (Honor Magic V3). Also the news and newsletters worth reading.

## Decisions
- **Look:** Night edition, a newspaper at night: near-black ink, Newsreader headlines, column rules, and one warm red used only for what's new, selected or in progress. Primary buttons are paper on ink for that reason. Also a black and a paper edition. Logo: papers on a shelf in an arched niche, cream on chestnut.
- **Toolkit:** Flutter, one codebase. Pages are loaded in a hidden browser (WebView2, Android WebView); saved text is drawn by Alcove itself (`ui/html_view.dart`), so nothing in it can run.
- **Threads** live in the database by post number and are written out as HTML pages and `posts.json`.
- **Sync:** each field remembers when it changed (`clock` table); the newest wins, field by field. Files go across one by one, only the ones that differ. Ports 47680 and 47681; one window: 47679.
- **Firefox:** once, from a copy, then everything not picked is deleted.
- **Raindrop:** GET requests only. A test checks this.
- **Not getting around blocks:** human checks, refusals and paywalls end the save, with the reason.
- **Saving queue** is separate from the job queue, because long threads would hold up everything else.
- **Updates:** app-standards kit 1.2.

## Differences from the standards, with reasons
- **Navigation:** sections along the top like a paper's, instead of the 64 px rail. The owner asked for a design of its own.
- **Appearance:** three editions, five accents, text sizes and reading fonts in Settings → Look. No theme editor or theme files.
- **GPU chip and NSFW filters:** not relevant.
- **Phone deletes:** Android has no Recycle Bin, so removing a phone copy deletes it; the PC's copy stays or goes to its Recycle Bin.

## Never in it
- Downloading videos, getting around a site's blocks, changing anything in Raindrop or Firefox, accounts of its own.
