import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/recap/abilities/stage.dart';
import 'package:coffee_timer/recap/ability.dart';
import 'package:coffee_timer/recap/album.dart';
import 'package:coffee_timer/recap/diary.dart';
import 'package:coffee_timer/recap/edition.dart';
import 'package:coffee_timer/recap/print_face.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'story_test.dart' show harness;

Award _sample(Design d) {
  final count = switch (d.no) {
    121 => 50,
    122 || 126 => 100,
    123 => 250,
    25 => 20,
    5 || 6 => 8,
    3 || 4 => 12,
    10 => 15,
    8 => 5,
    46 || 153 => 2,
    1 || 2 || 9 || 110 => 10,
    _ => 0,
  };
  return Award(
    d.no,
    DateTime(d.year, 12, 16),
    'frozen № ${d.number}',
    trail: switch (d.no) {
      11 => [465],
      12 => [3, 0, 1, 2, 4, 5],
      40 => [120, 140, 170],
      43 => [150, 300],
      113 => [32, 14, 7],
      114 || 154 => [5],
      _ when d.method != null => [125, 0, 250, 175, 160],
      _ => List.generate(count, (i) => i),
    },
    refs: switch (d.no) {
      41 => ['private-bag', 'v60', 'aeropress', 'chemex'],
      42 || 49 || 152 => List.generate(
        d.no == 152
            ? 24
            : d.no == 49
            ? 10
            : 5,
        (i) => 'private-bag-$i',
      ),
      113 => ['recipe1', 'recipe2', 'recipe3'],
      114 => ['12'],
      _ => [],
    },
  );
}

void main() {
  late AppDatabase db;
  late Album album;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase(NativeDatabase.memory());
    album = Album(
      db,
      Diary([], [], DateTime(2027)),
      {},
      {
        'private-bag-0':
            'A very long printed name for a favourite coffee from the local library',
      },
      {},
      false,
    );
  });
  tearDown(() async => db.close());

  Future<BuildContext> start(
    WidgetTester t, {
    double width = 320,
    double scale = 1.45,
    bool reduced = false,
    bool accessible = false,
  }) async {
    t.view.physicalSize = Size(width, 680);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MediaQuery(
        data: MediaQueryData(
          disableAnimations: reduced,
          accessibleNavigation: accessible,
          textScaler: TextScaler.linear(scale),
        ),
        child: harness(db, const Scaffold()),
      ),
    );
    return t.element(find.byType(Scaffold));
  }

  for (final (width, scale, chips) in [
    (320.0, 1.0, true),
    (390.0, 1.0, false),
    (390.0, 1.4, true),
  ]) {
    testWidgets(
      'Brewer labels are readable at $width dp and $scale text scale',
      (t) async {
        final ctx = await start(t, width: width, scale: scale);
        final sheet = reveal(ctx, album, _sample(edition[13]!));
        await t.pumpAndSettle();
        expect(
          find.textContaining('12.5 g'),
          chips ? findsOneWidget : findsNothing,
        );
        expect(find.bySemanticsLabel(RegExp('12.5 g')), findsOneWidget);
        Navigator.pop(ctx);
        await t.pumpAndSettle();
        await sheet;
      },
    );
  }

  testWidgets('Every illustration plays at phone width using the saved print', (
    t,
  ) async {
    final ctx = await start(t);
    for (final d in edition.values) {
      final a = _sample(d);
      final original = a.encode();
      final sheet = reveal(ctx, album, a);
      await t.pump();
      await t.pump(const Duration(milliseconds: 830));
      await t.pumpAndSettle(const Duration(milliseconds: 500));
      expect(find.byType(AbilityStage), findsOneWidget, reason: d.title);
      expect(find.text('Save PNG'), findsOneWidget);
      if (d.no != 154) {
        expect(find.text(cardStat(ctx, a)), findsOneWidget, reason: d.title);
      }
      if (d.method != null) {
        expect(find.textContaining('12.5 g'), findsOneWidget);
        expect(find.textContaining('—'), findsOneWidget);
      }
      if (d.no == 152) {
        expect(find.text('Bags № 24'), findsOneWidget);
        expect(find.textContaining('private-bag'), findsNothing);
      }
      if (d.no == 114) expect(find.textContaining('December'), findsOneWidget);
      expect(t.takeException(), isNull, reason: d.title);
      Navigator.pop(ctx);
      await t.pumpAndSettle();
      await sheet;
      expect(a.encode(), original);
    }
  });

  testWidgets(
    'The stamp sounds once per opening and replay replaces the envelope',
    (t) async {
      final ctx = await start(t);
      int cues = 0;
      final sheet = reveal(
        ctx,
        album,
        _sample(edition[154]!),
        onReplay: () => cues++,
      );
      await t.pumpAndSettle();
      for (final swipe in [false, true]) {
        expect(find.textContaining('Brews × 5'), findsNothing);
        if (swipe) {
          await t.drag(find.byType(AbilityStage), const Offset(95, 0));
        } else {
          await t.tap(find.byType(AbilityStage));
        }
        await t.pumpAndSettle();
        expect(find.textContaining('Brews × 5'), findsOneWidget);
        await t.ensureVisible(find.text('Replay'));
        await t.tap(find.text('Replay'));
        await t.pumpAndSettle();
        expect(cues, swipe ? 2 : 1);
      }
      Navigator.pop(ctx);
      await t.pumpAndSettle();
      await sheet;
    },
  );

  for (final reduced in [true, false]) {
    testWidgets(
      'Still frames under ${reduced ? "reduced motion" : "accessible navigation"}',
      (t) async {
        final ctx = await start(t, reduced: reduced, accessible: !reduced);
        int cues = 0;
        final sheet = reveal(
          ctx,
          album,
          _sample(edition[122]!),
          onReplay: () => cues++,
        );
        await t.pumpAndSettle();
        final tween = t.widget<TweenAnimationBuilder<double>>(
          find.descendant(
            of: find.byType(AbilityStage),
            matching: find.byType(TweenAnimationBuilder<double>),
          ),
        );
        expect(tween.duration, Duration.zero);
        await t.ensureVisible(find.text('Replay'));
        await t.tap(find.text('Replay'));
        await t.pumpAndSettle();
        expect(cues, 1);
        Navigator.pop(ctx);
        await t.pumpAndSettle();
        await sheet;
      },
    );
  }

  testWidgets(
    'old frozen figures get consistent labels without changing their snapshots',
    (t) async {
      final ctx = await start(t);
      final day = DateTime(2026, 1, 7);
      final v60 = Award(
        13,
        day,
        '5 × Hario V60 · 15.3 g',
        trail: [154, 154, 154, 154, 154],
      );
      final saved = v60.encode();
      expect(cardStat(ctx, v60), '5 × Hario V60\nMedian dose 15.4\u00a0g');
      expect(v60.encode(), saved);
      expect(
        cardStat(
          ctx,
          Award(43, day, '15.3 → 30.7 g · 1∶16', trail: [154, 307]),
        ),
        '15.4 · 30.7 g · 1∶16',
      );
      expect(
        cardStat(ctx, Award(43, day, '15 · 30 g · 1∶16')),
        '15 · 30 g · 1∶16',
      );
      expect(
        cardStat(
          ctx,
          Award(40, day, '15.3 · 16.4 · 17.4 g', trail: [154, 164, 174]),
        ),
        '15.4 · 16.4 · 17.4 g',
      );
      expect(
        cardStat(ctx, Award(1, day, '10 · 19 ☕')),
        '10 mornings · 19 early brews',
      );
      expect(cardStat(ctx, Award(41, day, '1 × 3')), '1 bag · 3 methods');
      expect(cardStat(ctx, Award(42, day, '5 × 1')), '5 bags · 1 recipe');
      expect(
        cardStat(ctx, Award(114, DateTime(2025, 12, 30), '× 2', refs: ['1'])),
        'Your busiest month of 2025\nJanuary · Brews × 2',
      );
      final peak = cardStat(
        ctx,
        Award(154, DateTime(2025, 1, 3), '✦ × 7', trail: [4]),
      );
      expect(peak, contains('Busiest day'));
      expect(peak, endsWith('Brews × 4'));
      expect(peak, isNot(contains('× 7')));
    },
  );
}
