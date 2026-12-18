import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/recap/album.dart';
import 'package:coffee_timer/recap/collection.dart';
import 'package:coffee_timer/recap/diary.dart';
import 'package:coffee_timer/recap/fig_letter.dart';
import 'package:coffee_timer/recap/letters.dart';
import 'package:coffee_timer/recap/pack.dart';
import 'package:drift/drift.dart' show Value, InsertMode;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'story_test.dart' show harness;

Album winterAlbum(AppDatabase db) {
  final cups = [
    for (int i = 1; i <= 260; i++)
      Cup(DateTime(2026, 1, i, 7, 30), 'v60', 'house', 15, 250, bag: 'bag$i'),
    for (int i = 1; i <= 12; i++)
      for (final h in [12, 16, 20])
        Cup(DateTime(2026, 2, i, h), 'v60', 'house', 15, 250, bag: 'bag$i'),
    for (final m in [
      'aeropress',
      'frenchpress',
      'chemex',
      'mokapot',
      'espresso',
      'kalita',
      'origami',
      'switch',
    ])
      for (int i = 1; i <= 5; i++)
        Cup(DateTime(2026, 3, i, 9), m, m, 15, 250, bag: 'bag1'),
    Cup(DateTime(2026, 4, 8, 7), 'v60', 'house', 30, 500),
  ];
  final bags = [
    for (int i = 1; i <= 24; i++)
      (id: 'bag$i', at: DateTime(2026, 1, i * 10), roaster: 'Roaster $i'),
  ];
  return Album(
    db,
    Diary(cups, bags, DateTime(2026, 12, 24)),
    {},
    {},
    {},
    false,
  );
}

Future<void> addBag(AppDatabase db, DateTime at) async {
  final stamp = at.millisecondsSinceEpoch.toRadixString(16).padLeft(12, '0');
  await db
      .into(db.coffeeBeans)
      .insert(
        CoffeeBeansCompanion.insert(
          beansUuid:
              '${stamp.substring(0, 8)}-${stamp.substring(8)}-7000-8000-000000000000',
          roaster: 'Test',
          name: 'Coffee',
          origin: 'Brazil',
          versionVector: '',
        ),
      );
}

Future<void> addBrew(AppDatabase db, DateTime at) async {
  await db
      .into(db.brewingMethods)
      .insert(
        BrewingMethodsCompanion.insert(
          brewingMethodId: 'v60',
          brewingMethod: 'V60',
        ),
        mode: InsertMode.insertOrIgnore,
      );
  await db
      .into(db.recipes)
      .insert(
        RecipesCompanion.insert(
          id: 'recipe',
          brewingMethodId: 'v60',
          coffeeAmount: 14,
          waterAmount: 240,
          waterTemp: 93,
          brewTime: 180,
        ),
        mode: InsertMode.insertOrIgnore,
      );
  await db
      .into(db.userStats)
      .insert(
        UserStatsCompanion.insert(
          statUuid: at.toIso8601String(),
          recipeId: 'recipe',
          coffeeAmount: 14,
          waterAmount: 240,
          sweetnessSliderPosition: 1,
          strengthSliderPosition: 2,
          brewingMethodId: 'v60',
          createdAt: Value(at),
          versionVector: '',
        ),
      );
}

void main() {
  late AppDatabase db;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase(NativeDatabase.memory());
  });
  tearDown(() => db.close());
  test(
    '31 earned prints become eight and six themed letters, Scout stays separate',
    () async {
      final a = winterAlbum(db);
      await a.collect(keep: true);
      expect(a.nextLetter, isNull);
      expect(a.cards, hasLength(31));
      await a.collect();
      final initial = a.opening.map((e) => e.no).toList();
      expect(initial, hasLength(8));
      expect(initial.first, 109);
      expect(initial.last, 110);
      expect(a.visible.map((a) => a.no), unorderedEquals(initial));
      expect(a.letterCount, 6);
      final all = [...initial];
      for (int i = 0; i < a.letterCount; i++) {
        final ids = a.contents(i);
        expect(ids.length, inInclusiveRange(1, 4));
        expect(ids.map(themeOf).toSet(), hasLength(1));
        all.addAll(ids);
      }
      expect(all, unorderedEquals(a.cards.keys));
      expect(await a.openLetter(1), isEmpty);
      final opened = await Future.wait([a.openLetter(0), a.openLetter(0)]);
      expect(opened.expand((e) => e), a.contents(0));
      expect(a.ready(1), false);
      expect(await a.openLetter(1), isEmpty);
      await Album.discoverScout(db, visible: () => true);
      await addBag(db, DateTime(2026, 12, 25));
      final b = await Album.load(db, 'en', today: DateTime(2026, 12, 26));
      expect(b.opening.map((e) => e.no), initial);
      expect(b.visible.map((e) => e.no), contains(112));
      expect(b.nextLetter, 1);
      expect(b.ready(1), true);
      expect(b.ready(2), false);
      await db.delete(db.coffeeBeans).go();
      final c = await Album.load(db, 'en', today: DateTime(2026, 12, 27));
      expect(c.ready(1), true);
      await c.openLetter(1);
      await addBrew(db, DateTime(2026, 12, 28, 8));
      final afterDeletion = await Album.load(
        db,
        'en',
        today: DateTime(2026, 12, 29),
      );
      expect(afterDeletion.ready(2), true);
      expect(afterDeletion.ready(3), false);
      for (int i = 1; i <= 10; i++) {
        await addBrew(db, DateTime(2027, 1, i, 7));
      }
      final d = await Album.load(db, 'en', today: DateTime(2027, 2));
      for (int i = 2; i < 6; i++) {
        expect(await d.openLetter(i), d.contents(i));
      }
      expect(d.nextLetter, isNull);
      expect(d.visible, hasLength(32));
      expect(d.stamps[1]!.single.at, DateTime(2027, 1, 10));
      expect(d.stamps[13]!.single.value, contains('14 g'));
      expect(d.cards[13]!.value, contains('15 g'));
      expect(d.stamps.keys, unorderedEquals([1, 13]));
      await addBrew(db, DateTime(2027, 1, 1, 6));
      final later = await Album.load(db, 'de', today: DateTime(2028));
      expect(later.stamps[1]!.single.value, d.stamps[1]!.single.value);
      expect(later.cards[1]!.encode(), a.cards[1]!.encode());
    },
  );
  test('previously issued albums never have cards taken away', () async {
    final a = winterAlbum(db);
    await a.collect();
    await (db.update(db.recapPrints)
          ..where((p) => p.editionKey.equals('2026:wb.109')))
        .write(RecapPrintsCompanion(snapshot: Value(a.cards[109]!.encode())));
    final old = await Album.load(db, 'en');
    await old.collect();
    expect(old.visible, hasLength(31));
    expect(old.nextLetter, isNull);
  });
  test(
    'bean-only collector gets the actual shelf, no filler or empty letters',
    () async {
      for (int i = 1; i <= 24; i++) {
        await addBag(db, DateTime(2026, 1, i));
      }
      final a = await Album.load(db, 'en', today: DateTime(2026, 12, 25));
      await a.collect();
      expect(a.opening.map((e) => e.no), [109, 152, 110]);
      expect(a.letterCount, 0);
      for (int i = 1; i <= 24; i++) {
        await addBag(db, DateTime(2027, 1, i));
      }
      final b = await Album.load(db, 'en', today: DateTime(2027, 2));
      expect(b.stamps.keys, [152]);
      expect(b.stamps[152]!.single.at, DateTime(2027, 1, 24));
    },
  );
  testWidgets('a replacement envelope stays sealed during a tear', (t) async {
    final a = winterAlbum(db);
    await a.collect();
    final original = a.envelope!;
    await t.pumpWidget(
      harness(
        db,
        Scaffold(
          body: Collection(
            a,
            onEnd: () {},
            onPicks: () async {},
            onReserve: () {},
            onReplay: () {},
            onClose: () {},
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.byType(FigLetter));
    await t.pumpAndSettle();
    expect(find.byType(SealedLetter), findsOneWidget);
    await (db.update(
      db.recapPrints,
    )..where((r) => r.editionKey.equals(FigPost.hostKey))).write(
      RecapPrintsCompanion(
        snapshot: Value(FigPost.seal(a.cards, DateTime(2026, 12, 25))),
      ),
    );
    await t.pumpAndSettle();
    expect(a.envelope!.key, isNot(original.key));
    expect(a.envelope!.ids, original.ids);
    await t.tap(find.text('Tear open the envelope'));
    await t.pumpAndSettle();
    expect(a.nextLetter, 0);
    expect((await Album.load(db, 'en')).nextLetter, 0);
  });
  for (final lang in ['en', 'ru', 'ar']) {
    testWidgets(
      'a small album opens mail once and X returns to the index in $lang',
      (t) async {
        t.view.physicalSize = const Size(320, 670);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        final a = winterAlbum(db);
        await a.collect();
        await t.pumpWidget(
          harness(
            db,
            Scaffold(
              body: Collection(
                a,
                onEnd: () {},
                onPicks: () async {},
                onReserve: () {},
                onReplay: () {},
                onClose: () => fail('closed'),
              ),
            ),
            locale: lang,
          ),
        );
        await t.pumpAndSettle();
        await t.tap(find.byType(FigLetter));
        await t.pumpAndSettle();
        expect(find.byType(SealedLetter), findsOneWidget);
        expect(a.nextLetter, 0);
        Navigator.pop(t.element(find.byType(SealedLetter)));
        await t.pumpAndSettle();
        expect(a.nextLetter, 0);
        await t.tap(find.byType(FigLetter));
        await t.pumpAndSettle();
        if (lang == 'en') {
          await t.tap(find.text('Tear open the envelope'));
        } else {
          await t.drag(find.byType(SealedLetter), const Offset(165, 0));
        }
        await t.pumpAndSettle();
        expect(find.byType(Pack), findsNothing);
        expect(find.text('Night Shift'), findsWidgets);
        await t.tap(find.byIcon(Icons.close));
        await t.pumpAndSettle();
        expect(a.nextLetter, 1);
        expect(t.widget<FigLetter>(find.byType(FigLetter)).ready, false);
        expect(t.takeException(), isNull);
      },
    );
  }
}
