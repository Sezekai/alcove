import 'dart:io';

import 'package:alcove/core/db.dart';
import 'package:alcove/core/log.dart';
import 'package:alcove/core/paths.dart';
import 'package:alcove/core/settings.dart';
import 'package:alcove/core/store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('thousands of bookmarks stay quick, here and on the phone', () {
    final tmp = Directory.systemTemp.createTempSync('alcovebig');
    AppPaths.I = AppPaths.phone(p.join(tmp.path, 'd'), p.join(tmp.path, 'r'));
    AppLog.I.init(AppPaths.I.logs);
    Settings.I.m = {};
    Db.I = Db.open(p.join(tmp.path, 'a.db'));
    Store.I = Store(Db.I);
    int ms(void Function() f) {
      final s = Stopwatch()..start();
      f();
      return s.elapsedMilliseconds;
    }

    final offer = ms(() {
      for (var g = 0; g < 160; g++) {
        Store.I.offer([for (var k = g * 50; k < g * 50 + 50; k++) {'source': 'raindrop', 'ext': k, 'url': 'https://s${k % 90}.com/$k', 'title': 'Bookmark $k', 'folder': 'F${k % 30}', 'created': 1500000000000 + k * 1000000}], fresh: false);
      }
    });
    final list = ms(() => Store.I.inbox(tab: 'older', group: 'site')), skip = ms(() => Store.I.decide(Store.I.inbox(tab: 'older'), 'skipped'));
    final b = Db.open(p.join(tmp.path, 'b.db'));
    var since = 0, worst = 0, rounds = 0;
    while (true) {
      final c = Db.I.changesSince(since, limit: 8000);
      final t = ms(() => b.applyChanges(c.rows));
      if (t > worst) worst = t;
      since = c.upTo;
      rounds++;
      if (!c.more) break;
    }
    // ignore: avoid_print
    print('8,000 bookmarks: in $offer ms, listed $list ms, skipped $skip ms; phone took them in $rounds goes, the slowest $worst ms');
    expect(Store.I.inboxCounts().skipped, 8000);
    expect(b.raw.select("SELECT COUNT(*) c FROM inbox WHERE state='skipped'").single['c'], 8000);
    expect(offer ~/ 160 < 200 && list < 1500 && worst < 3000, true);
  });
}
