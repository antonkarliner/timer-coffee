import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/recap/album.dart';
import 'package:coffee_timer/recap/card_pager.dart';
import 'package:coffee_timer/recap/collection.dart';
import 'package:coffee_timer/recap/diary.dart';
import 'package:coffee_timer/recap/print_face.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'story_test.dart' show harness;

void main() {
  testWidgets('closing a print keeps the same grid position in a large album', (
    t,
  ) async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    t.view.physicalSize = const Size(375, 812);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final album = Album(db, Diary([], [], DateTime(2027)), {}, {}, {}, false);
    for (final n in [for (var i = 1; i <= 25; i++) i, 40, 41, 42, 43, 46, 49]) {
      album.cards[n] = Award(n, DateTime(2026, 1, 1), '2');
    }
    await t.pumpWidget(
      harness(
        db,
        Scaffold(
          body: Collection(
            album,
            onEnd: () {},
            onPicks: () async {},
            onReserve: () {},
            onReplay: () {},
            onClose: () => fail('Closed the entire album'),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    final target = find.byWidgetPredicate(
      (w) => w is PrintFace && w.mini && w.award.no == 24,
    );
    await Scrollable.ensureVisible(t.element(target), alignment: .5);
    await t.pumpAndSettle();
    final y = t.getCenter(target).dy;
    await t.tap(target);
    await t.pumpAndSettle();
    expect(find.byType(CardPager), findsOneWidget);
    await t.tap(find.byTooltip('Close'));
    await t.pumpAndSettle();
    expect(target.hitTestable(), findsOneWidget);
    expect(t.getCenter(target).dy, closeTo(y, 1));
  });

  for (final rtl in [false, true]) {
    testWidgets('Drag slides flat cards, tap flips in place, RTL $rtl', (
      t,
    ) async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final cards = [
        for (final n in [1, 2, 110]) Award(n, DateTime(2026, 1, 1), '2'),
      ];
      var index = 0, back = false, finished = false;
      await t.pumpWidget(
        harness(
          db,
          Scaffold(
            body: Directionality(
              textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
              child: Center(
                child: StatefulBuilder(
                  builder: (_, update) => CardPager(
                    cards: cards,
                    index: index,
                    back: back,
                    onFlip: () => update(() => back = !back),
                    onChange: (i) => update(() {
                      index = i;
                      back = false;
                    }),
                    onFinish: () => finished = true,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      final pager = find.byType(CardPager);
      Finder face(int n) =>
          find.byWidgetPredicate((w) => w is PrintFace && w.award.no == n);
      final width = t.getSize(pager).width;
      final center = t.getCenter(pager);
      final dx = rtl ? 1.0 : -1.0;
      final drag = await t.startGesture(center);
      await drag.moveBy(Offset(dx * 25, 0));
      await drag.moveBy(Offset(dx * width * .42, 0));
      await t.pump();
      expect(
        (t.getCenter(face(1)).dx - center.dx) * dx,
        greaterThan(width * .3),
      );
      expect((t.getCenter(face(2)).dx - center.dx) * dx, lessThan(0));
      for (final n in [1, 2]) {
        expect(t.getRect(face(n)).width, closeTo(width, .01));
        expect(t.widget<PrintFace>(face(n)).back, isFalse);
      }
      await drag.up();
      await t.pumpAndSettle();
      expect(index, 1);
      await t.tap(pager);
      await t.pumpAndSettle();
      expect(t.widget<PrintFace>(face(2)).back, isTrue);
      await t.drag(pager, Offset(-dx * width * .65, 0));
      await t.pumpAndSettle();
      expect(index, 0);
      expect(t.widget<PrintFace>(face(1)).back, isFalse);
      await t.drag(pager, Offset(-dx * width * .7, 0));
      await t.pumpAndSettle();
      expect(index, 0);
      expect(finished, isFalse);
    });
  }
}
