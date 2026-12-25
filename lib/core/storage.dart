import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'item_files.dart';
import 'jobs.dart';
import 'log.dart';
import 'paths.dart';

/// Sizes and moving of the places Alcove keeps things (STANDARDS.md, Storage).
Future<({int bytes, int files})> folderSize(String dir) async {
  var b = 0, n = 0;
  final d = Directory(dir);
  if (!await d.exists()) return (bytes: 0, files: 0);
  try {
    await for (final f in d.list(recursive: true, followLinks: false)) {
      if (f is File) {
        b += await f.length();
        n++;
      }
    }
  } catch (_) {}
  return (bytes: b, files: n);
}

/// Moves the saved pages: copies everything, checks the copy, switches over,
/// and only then removes the old one.
void moveLibrary(String to, void Function(String said, bool ok) done) {
  Jobs.I.add(
    Job('Moving the saved pages', (job) async {
      final from = AppPaths.I.library, target = p.join(to, p.basename(to).toLowerCase() == 'library' ? '' : 'Alcove Library');
      if (p.equals(from, target) || p.isWithin(from, target)) throw Exception('That\'s inside the folder they\'re in now.');
      if (Directory(target).existsSync() && Directory(target).listSync().isNotEmpty) throw Exception('$target already has things in it.');
      job.setDetail('Working out how much there is');
      final all = <(String, int)>[];
      var total = 0;
      if (Directory(from).existsSync()) {
        await for (final f in Directory(from).list(recursive: true, followLinks: false)) {
          if (f is! File) continue;
          final n = await f.length();
          all.add((p.relative(f.path, from: from), n));
          total += n;
        }
      }
      var b = 0;
      job.progress(0, total: total);
      for (final (rel, n) in all) {
        if (!await job.checkpoint()) {
          await Directory(target).delete(recursive: true);
          done('Moving was stopped. Nothing changed.', false);
          return null;
        }
        final t = File(p.join(target, rel));
        await t.parent.create(recursive: true);
        await File(p.join(from, rel)).copy(t.path);
        b += n;
        final s = job.elapsed.inMilliseconds < 500 ? 0 : b / job.elapsed.inMilliseconds * 1000;
        job.progress(b, detail: '${humanSize(b)} of ${humanSize(total)}${s > 0 ? ' · ${humanSize(s)}/s' : ''}');
      }
      job.setDetail('Checking the copy');
      for (final (rel, n) in all) {
        final t = File(p.join(target, rel));
        if (!t.existsSync() || t.lengthSync() != n) throw Exception('The copy of $rel doesn\'t match, so nothing was switched. The old folder is untouched.');
      }
      Directory(target).createSync(recursive: true);
      writeStringSafelySync(p.join(AppPaths.I.data, 'library_location.json'), jsonEncode({'library': target}));
      AppPaths.I.library = target;
      for (final (rel, _) in all) {
        ItemFiles.forget(p.dirname(p.join(from, rel)));
      }
      job.setDetail('Removing the old copy');
      if (Directory(from).existsSync()) await Directory(from).delete(recursive: true);
      AppLog.I.info('Saved pages moved to $target');
      done('Saved pages moved to $target', true);
      return 'Saved pages moved (${humanSize(total)})';
    }, canPause: true),
  );
}
