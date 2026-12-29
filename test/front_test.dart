import 'dart:io';

import 'package:alcove/core/db.dart';
import 'package:alcove/core/feeds.dart';
import 'package:alcove/core/log.dart';
import 'package:alcove/core/paths.dart';
import 'package:alcove/core/settings.dart';
import 'package:alcove/core/store.dart';
import 'package:alcove/samples.dart';
import 'package:alcove/ui/front.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Nothing on the front page may be drawn over anything else, at any width.
void main() {
  late Directory tmp;
  setUpAll(() {
    tmp = Directory.systemTemp.createTempSync('front');
    AppPaths.I = AppPaths.phone('${tmp.path}/d', '${tmp.path}/r');
    AppLog.I.init(AppPaths.I.logs);
    Db.I = Db.open(':memory:');
    Store.I = Store(Db.I);
    Samples.news();
  });
  tearDownAll(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {
      // Windows won't delete the log while it's open; it's in the temporary folder anyway.
    }
  });

  for (final w in [390.0, 760.0, 1024.0, 1100.0, 1440.0, 2048.0]) {
    for (final (section, sort) in [('', 'popular'), ('Tech', 'popular'), ('Gaming', 'newest')]) {
      testWidgets('no overlaps at ${w.round()} wide, ${section.isEmpty ? 'All' : section}, $sort', (t) async {
        t.view.physicalSize = Size(w, 1100);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        Settings.I.m['newsSort'] = sort;
        showSection(section);
        await t.pumpWidget(MaterialApp(home: const Scaffold(body: FrontPage())));
        var seen = 0;
        for (var screen = 0; screen < 12; screen++) {
          await t.pump(const Duration(milliseconds: 400));
          expect(t.takeException(), null);
          final rects = <Rect>[for (final e in find.byType(StoryRow).evaluate().followedBy(find.byType(LeadStory).evaluate())) t.getRect(find.byWidget(e.widget))];
          seen += rects.length;
          for (var a = 0; a < rects.length; a++) {
            for (var b = a + 1; b < rects.length; b++) {
              final x = rects[a].intersect(rects[b]);
              expect(x.width > 0.5 && x.height > 0.5, false, reason: '${rects[a]} and ${rects[b]} overlap');
            }
          }
          await t.drag(find.byType(CustomScrollView), const Offset(0, -900));
        }
        expect(seen, greaterThan(30));
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 1));
      });
    }
  }

  test('the most popular first, with the sources mixed', () {
    final l = Feeds.popular(Feeds.I.stories(section: 'Tech'));
    expect(l.length, Feeds.I.stories(section: 'Tech').length);
    expect(l.map((s) => s.uid).toSet().length, l.length);
    for (var i = 0; i < 20; i++) {
      expect(l[i].feed == l[i + 1].feed, false, reason: 'two in a row from ${l[i].feedTitle} at $i');
    }
    expect(l.take(3).any((s) => s.also.isNotEmpty), true, reason: 'what several sources cover comes near the top');
  });
}
