import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../core/epub.dart';
import '../core/jobs.dart' show humanSize;
import '../core/model.dart';
import '../core/platform.dart';
import '../core/saver.dart';
import '../core/settings.dart';
import '../core/store.dart';
import '../core/sync.dart';
import '../core/urls.dart';
import 'browser.dart';
import 'nav.dart';
import 'pic.dart';
import 'reader.dart' show textPanel;
import 'widgets.dart';

/// Saves a link the user gave (typed, shared, or pressed in a page).
void saveLink(String url, {String title = '', String source = '', Map<String, Object?> opts = const {}, bool linkOnly = false}) {
  final had = Store.I.byUrl(url);
  final i = Store.I.add(url, title: title, source: source, linkOnly: linkOnly);
  if (linkOnly) {
    toast('Kept as a link');
    return;
  }
  if (had != null && had.isSaved) {
    toast('Already saved on ${shortDate(had.saved!)}', action: 'Open', onAction: () => Nav.I.open(Reading.item(had.uid)));
    return;
  }
  Saver.I.add(i, opts: opts, first: true);
  toast('Saving ${hostOf(url)}', action: 'See progress', onAction: () => Nav.I.go(PageId.saving));
}

Future<void> addLinkDialog(BuildContext c) async {
  final clip = linkIn((await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '') ?? '';
  if (!c.mounted) return;
  final t = await ask(c, 'Save a page', body: 'Paste an address, or several on separate lines.', initial: clip, hint: 'https://', yes: 'Save', lines: 6);
  if (t == null || t.isEmpty) return;
  var ls = linksIn(t);
  if (ls.isEmpty && RegExp(r'^[\w-]+(\.[\w-]+)+(/\S*)?$').hasMatch(t.trim())) ls = ['https://${t.trim()}'];
  if (ls.isEmpty) return toast('There\'s no web address in that.', bad: true);
  if (ls.length == 1) return saveLink(ls.first, source: 'typed');
  Saver.I.addAll([for (final l in ls) Store.I.add(l, source: 'typed')]);
  toast('Saving ${plural(ls.length, 'page')}', action: 'See progress', onAction: () => Nav.I.go(PageId.saving));
}

/// A link inside something saved was pressed.
void followLink(String url, {bool inApp = false}) {
  final had = Store.I.byUrl(url);
  if (had != null && had.onThisDevice) return Nav.I.open(Reading.item(had.uid));
  openOutside(url);
}

Future<void> linkMenu(BuildContext c, String url, Offset at) async {
  final had = Store.I.byUrl(url);
  final r = await menuAt<String>(c, at: at == Offset.zero ? null : at, title: url, [
    if (had != null && had.onThisDevice) MenuRow('lib', 'Open the saved copy', icon: Icons.menu_book_outlined),
    if (had == null || !had.isSaved) MenuRow('save', 'Save to Alcove', icon: Icons.download_outlined, note: hostOf(url)),
    MenuRow('out', 'Open in your browser', icon: Icons.open_in_new),
    if (canBrowse) MenuRow('in', 'Open in Alcove\'s browser', icon: Icons.public),
    MenuRow('copy', 'Copy the address', icon: Icons.copy),
  ]);
  switch (r?.v) {
    case 'lib':
      Nav.I.open(Reading.item(had!.uid));
    case 'save':
      saveLink(url, source: 'link');
    case 'out':
      openOutside(url);
    case 'in':
      openBrowser(url);
    case 'copy':
      Clipboard.setData(ClipboardData(text: url));
      toast('Address copied');
  }
}

/// Tags or folders, typed with commas, with the ones in use to pick from.
Future<void> editLabels(BuildContext c, List<Item> items, {required bool folders}) async {
  if (items.isEmpty) return;
  List<String> of(Item i) => folders ? i.folders : i.tags;
  final all = folders ? Store.I.folders() : Store.I.tags();
  final on = <String>{...of(items.first)}, some = <String>{};
  for (final i in items) {
    some.addAll(of(i));
    on.removeWhere((t) => !of(i).contains(t));
  }
  some.removeAll(on);
  final add = <String>{}, drop = <String>{};
  final t = TextEditingController();
  final ok = await showDialog<bool>(
    context: c,
    builder: (x) => StatefulBuilder(
      builder: (x, set) {
        final names = {...all.map((e) => e.$1), ...add}.toList();
        final q = t.text.trim().toLowerCase();
        void enter() {
          for (final v in t.text.split(',').map((v) => v.trim()).where((v) => v.isNotEmpty)) {
            add.add(names.firstWhere((n) => n.toLowerCase() == v.toLowerCase(), orElse: () => v));
            drop.remove(v);
          }
          t.clear();
          set(() {});
        }

        return AppDialog(
          title: '${folders ? 'Folders' : 'Tags'} for ${items.length == 1 ? 'this' : plural(items.length, 'item')}',
          body: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Field(controller: t, autofocus: true, hint: folders ? 'Find or make a folder (use / for one inside another)' : 'Find or make a tag', onChanged: (_) => set(() {}), onSubmit: (_) => enter()),
              const SizedBox(height: 12),
              Flexible(
                child: SingleChildScrollView(
                  child: Wrap(
                    spacing: 6, runSpacing: 6,
                    children: [
                      if (q.isNotEmpty && !names.any((n) => n.toLowerCase() == q)) Chip1('Make "${t.text.trim()}"', icon: Icons.add, onTap: enter),
                      for (final n in names.where((n) => q.isEmpty || n.toLowerCase().contains(q)).take(150))
                        Chip1(
                          some.contains(n) && !add.contains(n) && !drop.contains(n) ? '$n (some)' : n,
                          on: add.contains(n) || (on.contains(n) && !drop.contains(n)),
                          onTap: () => set(() {
                            final is_ = add.contains(n) || (on.contains(n) && !drop.contains(n));
                            is_ ? (add.remove(n), drop.add(n)) : (drop.remove(n), add.add(n));
                          }),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          actions: [Btn.ghost('Cancel', onTap: () => Navigator.pop(x, false)), Btn.main('Done', onTap: () { if (t.text.trim().isNotEmpty) enter(); Navigator.pop(x, true); })],
        );
      },
    ),
  );
  if (ok != true) return;
  Store.I.db.tx(() {
    for (final i in items) {
      final l = {...of(i), ...add}..removeAll(drop);
      Store.I.set(i.uid, {folders ? 'folders' : 'tags': l.toList()}, quiet: true);
    }
  });
  Store.I.changed();
}

Future<void> removeItems(BuildContext c, List<Item> l) async {
  if (l.isEmpty) return;
  final files = l.where((i) => i.dir.isNotEmpty).length;
  final what = l.length == 1 ? '"${l.first.heading}"' : plural(l.length, 'item');
  final where = isPhone
      ? 'The copy on this phone is deleted, and the one on the PC goes to its Recycle Bin at the next sync.'
      : files > 0
      ? '${files == 1 ? 'Its folder of saved pages goes' : 'Their folders of saved pages go'} to the Recycle Bin, and the phone\'s copies are removed at the next sync.'
      : 'Only links are kept for ${l.length == 1 ? 'it' : 'these'}, so no files are touched.';
  if (!await confirm(c, 'Remove ${l.length == 1 ? 'this' : plural(l.length, 'item')} from the library?', '$what\n\n$where\n\nNothing changes in Raindrop.', yes: 'Remove', danger: true)) return;
  final open = Nav.I.reading;
  if (open != null && !open.story && l.any((i) => i.uid == open.uid)) Nav.I.close();
  final n = await Store.I.remove(l);
  n == l.length ? toast('Removed ${plural(n, 'item')}') : toast('${l.length - n} couldn\'t be removed. The log says why.', bad: true);
}

Future<void> followDialog(BuildContext c, Item i) async {
  final r = await menuAt<String>(c, title: 'Follow ${i.heading}', [
    for (final e in const {'hourly': 'Every hour', 'daily': 'Every day', 'weekly': 'Every week', 'manual': 'Only when I press "Get new replies"', 'off': 'Don\'t follow'}.entries) MenuRow(e.key, e.value, on: (i.meta['follow'] ?? 'off') == e.key),
  ]);
  if (r == null) return;
  Store.I.setMeta(i.uid, {'follow': r.v});
  if (r.v != 'off') toast('Following. New replies are added to the saved thread${r.v == 'manual' ? ' when you ask' : ''}.');
}

Future<void> makeEpub(BuildContext c, Item i) async {
  if (isPhone) return toast('Making an EPUB is done on the PC.', bad: true);
  try {
    var dir = Settings.I.s('epubFolder');
    if (dir.isEmpty || !Directory(dir).existsSync()) {
      final d = await pickFolder('Where should EPUBs go? (A folder that\'s in Sable shows them there.)');
      if (d == null) return;
      Settings.I.set('epubFolder', dir = d);
    }
    toast('Making the EPUB…');
    final f = await Epub.make(i, dir);
    toast('Made ${p.basename(f)}', action: 'Show', onAction: () => showInFolder(f));
  } catch (e) {
    toast('The EPUB couldn\'t be made: $e', bad: true);
  }
}

Future<void> showInFolder(String path) async {
  if (Platform.isWindows) {
    await Process.start('explorer.exe', FileSystemEntity.isDirectorySync(path) ? [path] : ['/select,', path]);
  } else if (Platform.isLinux) {
    await Process.start('xdg-open', [FileSystemEntity.isDirectorySync(path) ? path : p.dirname(path)]);
  }
}

/// Everything that can be done with an item.
Future<void> itemMenu(BuildContext c, Item i, {Offset? at}) async {
  final thread = i.isThread;
  final r = await menuAt<String>(c, at: at, title: i.heading, [
    MenuRow('open', 'Open the live page', icon: Icons.open_in_new, note: i.site),
    if (canBrowse) MenuRow('in', 'Open in Alcove\'s browser', icon: Icons.public),
    if (!i.isSaved) MenuRow('save', 'Save a copy', icon: Icons.download_outlined),
    if (thread && i.isSaved) MenuRow('new', 'Get new replies', icon: Icons.refresh),
    if (thread && i.isSaved) MenuRow('follow', i.following ? 'Following: ${const {'hourly': 'every hour', 'daily': 'every day', 'weekly': 'every week', 'manual': 'by hand'}[i.meta['follow']]}' : 'Follow this thread', icon: Icons.notifications_none, on: i.following),
    if (!thread && i.isSaved) MenuRow('again', 'Save again', icon: Icons.refresh, note: 'Replaces the saved copy with how it is now'),
    if (i.kind == 'article' && i.isSaved && i.meta['phone'] != true) MenuRow('phone', 'Also save its phone version', icon: Icons.phone_android),
    if (i.kind == 'article' && i.isSaved) MenuRow('join', 'Join its next pages', icon: Icons.playlist_add, note: 'For an article in parts, or a forum Alcove doesn\'t know'),
    if (i.dead) MenuRow('archive', 'Save the Internet Archive\'s copy', icon: Icons.account_balance_outlined),
    if (isPhone) MenuRow('text size', 'Text size and font', icon: Icons.text_fields, line: true),
    MenuRow('fav', i.fav ? 'Not a favourite' : 'Favourite', icon: i.fav ? Icons.star : Icons.star_outline, line: true),
    MenuRow('read', i.read ? 'Mark unread' : 'Mark read', icon: i.read ? Icons.radio_button_unchecked : Icons.check_circle_outline),
    MenuRow('tags', 'Tags…', icon: Icons.sell_outlined, note: i.tags.join(', ')),
    MenuRow('folders', 'Folders…', icon: Icons.folder_outlined, note: i.folders.join(', ')),
    MenuRow('note', i.note.isEmpty ? 'Add a note…' : 'Edit the note…', icon: Icons.edit_note),
    if (i.onThisDevice && !isPhone) MenuRow('dir', 'Show its folder', icon: Icons.folder_open, line: true),
    if (i.onThisDevice && (i.kind == 'article' || thread) && !isPhone) MenuRow('epub', 'Make an EPUB', icon: Icons.menu_book_outlined),
    MenuRow('copy', 'Copy the address', icon: Icons.copy),
    if (isPhone && !i.onThisDevice && i.isSaved) MenuRow('get', 'Download to this phone', icon: Icons.download_outlined, note: humanSize(i.size), line: true),
    if (isPhone && !i.onThisDevice && i.isSaved) MenuRow('gettext', 'Download the text only', icon: Icons.notes, note: humanSize(i.textSize)),
    if (isPhone && i.onThisDevice && i.mode != 'text' && i.kind != 'file') MenuRow('text', 'Keep only the text here', icon: Icons.notes, note: 'Frees ${humanSize((i.bytesHere - i.textSize).clamp(0, 1 << 60))} on this phone', line: true),
    if (isPhone && i.onThisDevice) MenuRow('off', 'Take it off this phone', icon: Icons.phone_android, note: 'The PC keeps its copy'),
    MenuRow('del', 'Remove from the library…', icon: Icons.delete_outline, danger: true, line: true),
  ]);
  if (r == null || !c.mounted) return;
  switch (r.v) {
    case 'open':
      openOutside(i.url);
    case 'in':
      openBrowser(i.url);
    case 'save' || 'again':
      Saver.I.add(i, first: true);
      toast('Saving ${i.heading}', action: 'See progress', onAction: () => Nav.I.go(PageId.saving));
    case 'phone':
      Saver.I.add(i, opts: {'phone': true}, first: true);
      toast('Saving it again, with its phone version');
    case 'join':
      final n = await ask(c, 'Join its next pages', body: 'Alcove follows "next page" and puts the pages together, one every few seconds. How many at most?', initial: '10', yes: 'Join them');
      final k = int.tryParse(n ?? '');
      if (k != null && k > 1) {
        Saver.I.add(i, opts: {'join': k.clamp(2, 300)}, first: true);
        toast('Joining up to $k pages', action: 'See progress', onAction: () => Nav.I.go(PageId.saving));
      }
    case 'new':
      getNew(i);
    case 'follow':
      await followDialog(c, i);
    case 'archive':
      await saveFromArchive(i);
    case 'text size':
      await textPanel(c);
    case 'fav':
      Store.I.toggleFav(i);
    case 'read':
      Store.I.setRead(i, !i.read);
    case 'tags':
      await editLabels(c, [i], folders: false);
    case 'folders':
      await editLabels(c, [i], folders: true);
    case 'note':
      final n = await ask(c, 'Note', initial: i.note, lines: 10, yes: 'Keep');
      if (n != null) Store.I.set(i.uid, {'note': n});
    case 'dir':
      showInFolder(Store.I.folderOf(i));
    case 'epub':
      await makeEpub(c, i);
    case 'copy':
      Clipboard.setData(ClipboardData(text: i.url));
      toast('Address copied');
    case 'get' || 'gettext':
      SyncClient.I.want(i, r.v == 'get' ? 'full' : 'text');
      toast(SyncClient.I.online ? 'Downloading from the PC' : 'It downloads when the PC is reachable');
    case 'text':
      await keepText(i) ? toast('Only the text is kept here now') : toast('The PC doesn\'t have the full copy yet. Sync first.', bad: true);
    case 'off':
      try {
        await SyncClient.I.removeCopy(i);
        toast('Taken off this phone');
      } catch (e) {
        toast('$e', bad: true);
      }
    case 'del':
      await removeItems(c, [i]);
  }
}

void getNew(Item i) {
  Saver.I.add(i, mode: 'follow', first: true);
  toast('Looking for new replies', action: 'See progress', onAction: () => Nav.I.go(PageId.saving));
}

Future<void> saveFromArchive(Item i) async {
  toast('Asking the Internet Archive…');
  try {
    final a = await archiveCopy(i.url);
    if (a == null) return toast('The Internet Archive doesn\'t have a copy of this page.', bad: true);
    if (!rootContext.mounted) return;
    if (await confirm(rootContext, 'Save the archived copy?', 'The Internet Archive has this page as it was on ${shortDate(a.at)}. Alcove saves that instead.', yes: 'Save it')) {
      Saver.I.add(i, opts: {'archive': a.url}, first: true);
    }
  } catch (e) {
    toast('The Internet Archive couldn\'t be asked: $e', bad: true);
  }
}

/// Text only on this phone. Not until the PC has the whole thing.
Future<bool> keepText(Item i) async {
  if (Store.I.db.kv('sent:${i.uid}') != i.here) return false;
  await Saver.I.makeTextOnly(i);
  Store.I.db.raw.execute("UPDATE local SET want='text' WHERE uid=?", [i.uid]);
  return true;
}
