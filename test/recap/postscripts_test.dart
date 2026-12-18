import 'dart:async';

import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:coffee_timer/recap/album.dart';
import 'package:coffee_timer/recap/collection.dart';
import 'package:coffee_timer/recap/diary.dart';
import 'package:coffee_timer/recap/fig_letter.dart';
import 'package:coffee_timer/recap/fig_mailbox.dart';
import 'package:coffee_timer/recap/letters.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'letters_test.dart' show addBag, addBrew, winterAlbum;
import 'story_test.dart' show harness;

void main() {
  late AppDatabase db;
  final issue = DateTime(2026, 12, 18);
  final last = DateTime(2026, 12, 31, 23, 59, 59);
  final january = DateTime(2027);
  Future<Album> load(DateTime now) => Album.load(db, 'en', today: now);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase(NativeDatabase.memory());
  });
  tearDown(() => db.close());

  test(
    'a 23-bag pack gets gold after December 31 sync, never for a January bag',
    () async {
      for (int i = 1; i < 24; i++) {
        await addBag(db, DateTime(2026, 1, i));
      }
      final first = await load(issue);
      await first.collect(keep: true);
      await addBag(db, january);
      await addBrew(db, january);
      final sealed = await load(january);
      expect(sealed.cards.keys, unorderedEquals([109, 110]));
      await sealed.collect();
      expect(sealed.nextLetter, isNull);
      expect(sealed.showFinalNote, isFalse);
      await addBag(db, last);
      final mail = await Album.checkMail(db, january);
      expect(mail.letter!.ids, [152]);
      final a = await load(january);
      expect(a.envelope!.key, mail.letter!.key);
      expect(a.opening.map((e) => e.no), [109, 110]);
      expect(a.visible.map((e) => e.no), unorderedEquals([109, 110]));
      expect(a.cards[110]!.value, '✦ × 23');
      expect(a.cards[152]!.refs, hasLength(24));
      expect(a.cards[152]!.at, DateTime(2026, 12, 31));
      expect(a.showFinalNote, isFalse);
      final index = a.nextLetter!;
      final tears = await Future.wait([
        a.openLetter(index),
        a.openLetter(index),
      ]);
      expect(tears.expand((e) => e), [152]);
      await db.delete(db.coffeeBeans).go();
      final restored = await load(DateTime(2027, 3));
      expect(restored.nextLetter, isNull);
      expect(restored.showFinalNote, isTrue);
      expect(restored.cards[152]!.encode(), a.cards[152]!.encode());
    },
  );

  test('new activity reaches a mailbox with no scheduled letters', () async {
    final a = await load(issue);
    await a.collect();
    final prefs = await SharedPreferences.getInstance();
    final box = FigMailbox(db, prefs, clock: () => last);
    await box.refresh();
    expect(box.letter, isNull);
    final arrival = Completer<void>();
    box.addListener(() {
      if (box.letter != null && !arrival.isCompleted) arrival.complete();
    });
    try {
      await addBrew(db, last);
      await arrival.future.timeout(const Duration(seconds: 3));
      expect(box.letter!.ids, [111]);
      expect((await box.forBrew(last.toIso8601String()))!.key, box.letter!.key);
      final loaded = await load(last);
      await loaded.openLetter(loaded.nextLetter!);
      await box.refresh();
      expect(box.letter, isNull);
      expect(loaded.showFinalNote, isFalse);
      expect((await load(january)).showFinalNote, isTrue);
    } finally {
      box.dispose();
    }
  });

  test(
    'separate brews stack letters without reopening an earlier print',
    () async {
      for (var i = 1; i <= 4; i++) {
        await addBrew(db, DateTime(2026, 12, i, 7));
      }
      final first = await load(issue);
      await first.collect();
      await first.pin(111);
      for (var i = 19; i <= 24; i++) {
        await addBrew(db, DateTime(2026, 12, i, 7));
      }
      final a = await load(last);
      expect(a.envelope!.ids, [13]);
      await a.openLetter(a.nextLetter!);
      expect(a.envelope!.ids, [1]);
      await a.openLetter(a.nextLetter!);
      expect(a.nextLetter, isNull);
      expect(a.pins, {111});
      expect(a.cards[111]!.encode(), first.cards[111]!.encode());
      expect(a.cards[110]!.encode(), first.cards[110]!.encode());
      expect(a.cards[112], isNull);
    },
  );

  test(
    'one brew earns two cards, one tear and two permanent receipts',
    () async {
      for (var i = 1; i <= 9; i++) {
        await addBrew(db, DateTime(2026, 12, i, 7));
        await addBrew(db, DateTime(2026, 12, i, 10));
      }
      await addBrew(db, DateTime(2026, 12, 10, 10));
      final first = await load(issue);
      await first.collect();
      await addBrew(db, DateTime(2026, 12, 31, 7));
      final mail = await Album.checkMail(db, last);
      expect(mail.letter!.ids, [1, 25]);
      final a = await load(last);
      expect(a.envelope!.key, mail.letter!.key);
      expect(await a.openLetter(a.nextLetter!), [1, 25]);
      final again = await load(january);
      expect(again.envelope, isNull);
      expect(again.visible.map((a) => a.no), containsAll([1, 25]));
      expect(again.showFinalNote, isTrue);
      final rows = await db.select(db.recapPrints).get();
      expect(
        rows.map((p) => p.editionKey),
        containsAll([FigPost.seen(1), FigPost.seen(25)]),
      );
      final post = FigPost.fromHost(FigPost.seal(first.cards, issue))!;
      final t = DateTime(2026, 12, 24, 7);
      final extra = post.additions([
        Award(25, t, '× 20'),
        Award(121, t, '✦ × 50'),
        Award(111, t, 'reuse'),
        Award(112, t, 'Scout'),
        Award(114, t, 'archive'),
      ], first.cards);
      final grouped = post.postscripts(
        extra.values.map((e) => Award.decode(e)!),
      );
      expect(grouped, [
        [121, 25],
      ]);
    },
  );

  test(
    'postscripts bypass a locked letter without advancing its schedule',
    () async {
      final first = winterAlbum(db);
      await first.collect();
      await first.openLetter(0);
      final locked = first.contents(1);
      expect(first.ready(1), isFalse);
      // A late import from before issue cannot count as a new unlocking brew.
      for (var i = 1; i <= 10; i++) {
        await addBrew(db, DateTime(2026, 11, i, 7));
      }
      final before = await load(last);
      expect(before.envelope, isNull);
      expect(before.nextLetter, 1);
      expect(before.contents(1), locked);
      expect(before.showFinalNote, isFalse);
      final post = FigPost.fromHost(FigPost.seal(first.cards, issue))!;
      final add = post.additions([Award(151, issue, '5 × Stagg')], first.cards);
      await db
          .into(db.recapPrints)
          .insert(
            RecapPrintsCompanion.insert(
              editionKey: add.keys.single,
              snapshot: add.values.single,
            ),
          );
      final a = await load(last);
      expect(a.envelope!.ids, [151]);
      expect(a.visible.map((e) => e.no), isNot(contains(151)));
      await a.openLetter(a.envelope!.index);
      expect(a.nextLetter, 1);
      expect(a.ready(1), isFalse);
      expect(a.contents(1), locked);
      await addBrew(db, last);
      final after = await load(last);
      expect(after.envelope!.ids, locked);
      expect(after.nextLetter, 1);
    },
  );

  test('a read postscript survives handoff to a different small Host', () {
    final small = {
      109: Award(109, issue, 'Host'),
      110: Award(110, issue, 'sky'),
    };
    final incoming = {
      FigPost.hostKey: FigPost.seal(small, issue),
      Album.openKey: '1',
      FigPost.seen(152): '1',
      '2026:wb.152': Award(152, last, '24 / 24', postscript: 152).encode(),
    };
    expect(FigPost.transfer(incoming, FigPost.seal(small, last)), {
      FigPost.seen(152): '1',
    });
  });

  testWidgets('Fifty Lights arrives with a golden seal, tear and final note', (
    t,
  ) async {
    t.view.physicalSize = const Size(320, 670);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final day = DateTime(2026, 12, 31, 9);
    for (int i = 49; i > 0; i--) {
      await addBrew(db, day.subtract(Duration(days: i)));
    }
    final first = await load(DateTime(2026, 12, 30, 20));
    await first.collect();
    await addBrew(db, day);
    final a = await load(january);
    expect(a.envelope!.ids, [121]);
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
    expect(find.textContaining('fiftieth window'), findsOneWidget);
    expect(find.byType(FigFinalNote), findsNothing);
    await t.tap(find.text('Open the letter'));
    await t.pumpAndSettle();
    expect(t.widget<SealedLetter>(find.byType(SealedLetter)).gold, isTrue);
    await t.tap(find.text('Tear open the envelope'));
    await t.pumpAndSettle();
    expect(find.text('Fifty Lights'), findsWidgets);
    await t.tap(find.byIcon(Icons.close));
    await t.pumpAndSettle();
    expect(find.byType(FigFinalNote), findsOneWidget);
    expect(find.textContaining('See you next December'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('postscript and farewell fit narrow screens in all locales', (
    t,
  ) async {
    t.view.physicalSize = const Size(320, 670);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    for (final l in AppLocalizations.supportedLocales) {
      await t.pumpWidget(
        harness(
          db,
          Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  for (final n in [121, 13])
                    FigLetter(
                      index: FigPost.maxLetters + n,
                      total: 0,
                      ids: [n],
                      onOpen: () {},
                      ready: true,
                      finish: n == 13,
                    ),
                  const FigFinalNote(),
                ],
              ),
            ),
          ),
          locale: l.languageCode,
        ),
      );
      await t.pumpAndSettle();
      final strings = AppLocalizations.of(
        t.element(find.byType(FigFinalNote)),
      )!;
      expect(find.text(strings.wbFiftiethWindow), findsOneWidget);
      expect(find.text(strings.wbPostscript), findsOneWidget);
      expect(find.text(strings.wbFinalNote), findsOneWidget);
      expect(t.takeException(), isNull, reason: l.languageCode);
    }
  });
}
