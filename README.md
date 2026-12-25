# Alcove

An offline library of the pages worth keeping (articles, long forum threads, posts and videos), with a front page for news and newsletters. For Windows and Android.

Saved pages are ordinary HTML files in ordinary folders. They open in any browser, without Alcove and without the internet.

## Install

**Windows:** download `Alcove-vX.Y.Z-windows.zip` from the [latest release](../../releases/latest) and unzip it to `E:\Pictures\`. You get `E:\Pictures\Alcove\App\Alcove.exe`. There's no installer and no admin rights are needed. Saving uses Microsoft Edge WebView2, which comes with Windows 11.

**Android:** open `Alcove-vX.Y.Z-android.apk` from the same release on the phone (allow installing from your browser if Android asks). Then on the PC open Alcove → Settings → Phone, and on the phone go to Settings → Connection and type the 6-digit code. The first time, Windows asks whether Alcove can use the network: allow it for private networks.

**Updating:** press **Update** in Alcove, on the PC or the phone. It shows the size and what's new, downloads with a progress bar, checks the download, and puts the new version in place. If that fails, the old one is put back. [Tether](https://github.com/Sezekai/tether) can update the PC app too. Saved pages, sign-ins and settings aren't touched.

## What it does

### Bookmarks
- **Raindrop:** paste a test token in Settings → Bookmarks. Every bookmark waits in the **Inbox**, under New or Older, until you choose **Save**, **Link only** or **Skip**: one at a time, for ticked ones, or for a whole folder, site or year. Skipped ones are remembered by bookmark and by address, and never suggested again (undo is under Skipped). It looks for new ones on opening, every 30 minutes, and when you press Check now. Alcove only ever reads from Raindrop.
- **Firefox, once:** Alcove copies Firefox's bookmarks file and reads the copy. Tick the few to keep, press Finish, and the rest are forgotten.
- Or paste an address (**N**), or share a page to Alcove from any Android app.

### Saving
- **Articles** are kept twice: a clean reading version, and the full page as it looked, in one file. Ads and trackers are blocked while the page loads (EasyList, EasyPrivacy, Fanboy). Full pages need [SingleFile](https://github.com/gildas-lormeau/single-file-core), which is downloaded once after asking.
- **Forum threads** are saved whole, as one continuous thread: XenForo (ResetEra and others), vBulletin, phpBB and Discourse. Jump to a post or page, search inside, show only the original poster, and carry on where you stopped. **Follow** a thread to add new replies hourly, daily or weekly. If a post is edited, the old wording is kept. If one is deleted, it stays and is marked.
- **Posts** on X and Instagram are drawn like posts, with pictures and replies, and more replies at the press of a button. **Videos** (YouTube, TikTok and others) keep their picture, title, channel, length and description, not the video.
- **PDFs and pictures** are kept as the file.
- **Politely:** one page at a time from each site, with a pause between pages, and up to three sites at once. If a site refuses or asks whether you're human, Alcove says so and stops there. It doesn't try to get around it.
- **Progress:** a bar, percentage, time elapsed and time left for everything, with pause, resume and stop. What couldn't be saved is listed by reason, with what to do about it. Closing Alcove part way loses nothing.
- **Reddit** is saved by hand: open the thread in Alcove's browser and press Save this page.

### Library
Full-text search through every page and every forum post, which opens at the matching words. Folders, tags, favourites, notes, read and unread, a list or a grid, and filters that combine, each with its opposite. A slow check for dead links, with the Internet Archive's copy offered when a page has gone. EPUBs of articles and threads, for [Sable](https://github.com/Sezekai/sable).

### News
A front page from the sites and newsletters you choose, led by what most of them are covering. Sections, muted words, OPML in and out, whole articles for feeds that only send the start, and a Discover page. Newsletters that only come by email work through Kill the Newsletter. Press **Keep** to move a story into the library; the rest clear after 30 days.

### PC and phone
Both can save, and both work away from home. When they're on the same Wi-Fi with Alcove open, they swap changes and saved pages directly, with no account and nothing passing through the internet. On the phone, everything downloads by itself except items over 50 MB, which wait for you to choose (all of it, or just the text).

## Where things are kept

| What | Where |
| --- | --- |
| The program | `E:\Pictures\Alcove\App\` (replaced by each update) |
| Saved pages | `E:\Pictures\Alcove\Library\<site>\<date title>\` (movable in Settings → Storage) |
| SingleFile and the ad lists | `E:\Pictures\Alcove\Models\` |
| Small pictures | `E:\Pictures\Alcove\Cache\` (safe to delete) |
| Library list, settings, logs, daily backups | `%LOCALAPPDATA%\Alcove\` |
| Site sign-ins | `%LOCALAPPDATA%\Alcove\browser\` |

A saved page's folder holds `reading.html`, `full-page.html`, `images\` and `details.json`. A thread's holds `index.html`, `page-001.html` and so on, `images\` and `posts.json`. If the library list is ever lost, Settings → Storage rebuilds it from these folders.

Removing something sends its folder to the Recycle Bin.

## Keys

K shows them all. The main ones: 1–5 for the sections, / to search, N to save a page, G to jump in a thread, A for text size, H to hide everything but the page, Esc to go back.

## Building

Flutter 3.50.0. GitHub Actions tests, builds and publishes on every push to `main`: unit tests, every screen, saving with the real browser from a small test site, a PC and a phone syncing, and a real in-app update. Nothing is published if any of them fails.

## Licences

Mozilla Readability (Apache-2.0) is included. The fonts are under the SIL Open Font License (texts in `assets/fonts`). SingleFile (AGPL-3.0) isn't included or modified: it's downloaded by the app from npm.
