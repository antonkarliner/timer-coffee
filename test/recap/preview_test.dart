import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/recap/album.dart';
import 'package:coffee_timer/recap/entry.dart';
import 'package:coffee_timer/recap/preview.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'letters_test.dart' show addBrew, winterAlbum;
import 'story_test.dart' show harness;

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });
  test('only preview builds redirect print storage', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    expect(identical(printsFor(db), db), !previewWildBrews);
  });
  if (!previewWildBrews) return;

  test(
    'preview reads real history and cannot change or sync previous prints',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await addBrew(db, DateTime(2026, 1, 1, 7));
      await db
          .into(db.recapPrints)
          .insert(
            RecapPrintsCompanion.insert(
              editionKey: Album.openKey,
              snapshot: '1',
            ),
          );
      final before = await db.select(db.recapPrints).get();
      final preview = await Album.load(db, 'en', today: DateTime(2026, 12, 17));
      expect(preview.diary.cups, hasLength(1));
      expect(preview.opened, false);
      final full = winterAlbum(db);
      await full.collect();
      await full.pin(1);
      await full.openLetter(0);
      await full.reserve('recipe');
      await Album.discoverScout(db, visible: () => true);
      final again = await Album.load(db, 'en');
      expect(again.opened, true);
      expect(again.cards.containsKey(112), true);
      expect(again.pins, {1});
      expect(again.nextLetter, 1);
      expect(again.booking, 'recipe');
      expect(again.signedIn, false);
      expect(await db.select(db.recapPrints).get(), before);
      final other = AppDatabase(NativeDatabase.memory());
      addTearDown(other.close);
      final fresh = await Album.load(other, 'en');
      expect(fresh.cards, isEmpty);
      expect(fresh.opened, false);
      expect(fresh.booking, isNull);
    },
  );
  testWidgets('a previously opened live album still gets the preview banner', (
    t,
  ) async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await db
        .into(db.recapPrints)
        .insert(
          RecapPrintsCompanion.insert(editionKey: Album.openKey, snapshot: '1'),
        );
    await t.pumpWidget(harness(db, const Scaffold(body: CafeEntry())));
    await t.pumpAndSettle();
    expect(find.text('Your year in coffee'), findsOneWidget);
    final album = await Album.load(db, 'en');
    await album.collect(keep: true);
    await t.pumpAndSettle();
    expect(find.text('Open the pack'), findsOneWidget);
    await album.collect();
    await t.pumpAndSettle();
    expect(find.byType(CafeBanner), findsNothing);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pump(Duration.zero);
  });
}
