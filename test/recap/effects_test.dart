import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/recap/album.dart';
import 'package:coffee_timer/recap/collection.dart';
import 'package:coffee_timer/recap/diary.dart';
import 'package:coffee_timer/recap/pack.dart';
import 'package:coffee_timer/recap/scene_art.dart';
import 'package:coffee_timer/recap/sound.dart';
import 'package:coffee_timer/recap/story.dart';
import 'package:coffee_timer/recap/window_toast.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'story_test.dart' show harness;

class _Recorder extends RecapSound {
  _Recorder({required super.prefs});

  final cues = <RecapCue>[];
  int stops = 0;
  @override
  void play(RecapCue cue) {
    if (enabled) cues.add(cue);
  }

  @override
  void stop() => stops++;
}

void main() {
  testWidgets('The cups clink once at contact and motion can be skipped', (
    t,
  ) async {
    final progress = AnimationController(vsync: t);
    addTearDown(progress.dispose);
    int cues = 0;
    Widget toast(bool reduced) => MediaQuery(
      key: ValueKey(reduced),
      data: MediaQueryData(disableAnimations: reduced),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: WindowToast(
          progress: reduced ? const AlwaysStoppedAnimation(1.0) : progress,
          raised: true,
          onClink: () => cues++,
        ),
      ),
    );
    await t.pumpWidget(toast(false));
    progress.value = .12;
    await t.pump();
    expect(cues, 0);
    progress.value = .30;
    await t.pump();
    expect(cues, 1);
    progress.value = 1;
    await t.pump();
    expect(cues, 1);
    await t.pumpWidget(toast(true));
    expect(t.widget<SceneArt>(find.byType(SceneArt)).scene, 'raised');
    expect(cues, 2);
  });
  for (final shelf in [false, true]) {
    testWidgets('No pour without a usual order (shelf $shelf)', (t) async {
      SharedPreferences.setMockInitialValues({});
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final diary = Diary([], [
        if (shelf) (id: 'bag', at: DateTime(2026, 5), roaster: 'Sample'),
      ], DateTime(2027));
      final album = Album(db, diary, {}, {}, {}, false);
      final sound = _Recorder(prefs: await SharedPreferences.getInstance());
      addTearDown(sound.dispose);
      await t.pumpWidget(
        harness(
          db,
          ChangeNotifierProvider<RecapSound>.value(
            value: sound,
            child: Scaffold(
              body: CafeStory(album: album, finish: () {}, close: () {}),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Turn sound on'));
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('Come inside'));
      await t.tap(find.text('Come inside'));
      await t.pumpAndSettle();
      expect(sound.cues, [RecapCue.bell]);
    });
  }

  testWidgets('One opt-in spans the café, wrappers, powers and album', (
    t,
  ) async {
    SharedPreferences.setMockInitialValues({});
    t.view.physicalSize = const Size(320, 700);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final a = Album(
      db,
      Diary(
        [
          Cup(DateTime(2024, 3, 1), 'v60', 'old', 15, 250),
          Cup(DateTime(2025, 3, 1), 'v60', 'old', 15, 250),
          for (var i = 1; i <= 105; i++)
            Cup(DateTime(2026, 1, i, 7), 'v60', 'house', 16, 260),
        ],
        [],
        DateTime(2027),
      ),
      {},
      {},
      {},
      false,
    );
    final sound = _Recorder(prefs: await SharedPreferences.getInstance());
    addTearDown(sound.dispose);
    Future<void> start(Widget child) async {
      await t.pumpWidget(
        harness(
          db,
          ChangeNotifierProvider<RecapSound>.value(
            value: sound,
            child: Scaffold(body: child),
          ),
        ),
      );
      await t.pumpAndSettle();
    }

    Future<void> tap(Finder finder) async {
      await t.ensureVisible(finder);
      await t.tap(finder);
      await t.pumpAndSettle();
    }

    Future<void> press(String label) => tap(find.text(label).last);

    await start(CafeStory(album: a, finish: () {}, close: () {}));
    expect(sound.cues, isEmpty);
    expect(find.text('Turn sound on'), findsOneWidget);
    await tap(find.byTooltip('Turn sound on'));
    await press('Come inside');
    expect(sound.cues, [RecapCue.bell, RecapCue.pour]);
    await t.ensureVisible(find.text('105'));
    await t.tap(find.text('105'));
    await t.pump();
    expect(sound.cues.last, RecapCue.ticket);
    expect(find.byTooltip('Pause'), findsNothing);
    await press('Next');
    await press('Spin the globe');
    await press('Meet Fig.');
    await press('Scratch Fig’s chin');
    await press('To the window');
    await press('Raise my cup');
    await press('Leave the light on');
    await press('A note from Anton');
    await press('Next');
    expect(sound.cues, [
      RecapCue.bell,
      RecapCue.pour,
      RecapCue.ticket,
      RecapCue.globe,
      RecapCue.spin,
      RecapCue.purr,
      RecapCue.toast,
      RecapCue.lights,
      RecapCue.gift,
    ]);
    await start(
      SingleChildScrollView(child: Pack(2026, onOpen: () => a.collect())),
    );
    await press('Open the pack');
    expect(sound.cues.last, RecapCue.tear);
    await start(
      Collection(
        a,
        pack: true,
        onEnd: () {},
        onPicks: () async {},
        onReserve: () {},
        onReplay: () {},
        onClose: () {},
      ),
    );
    expect(find.byTooltip('Mute sound'), findsOneWidget);
    await tap(find.byTooltip('Pin'));
    expect(sound.cues.last, RecapCue.pin);
    await press('Turn over');
    expect(sound.cues.last, RecapCue.turn);
    expect(find.text('Visit the year-end café.'), findsNothing);
    expect(find.text('Paw print'), findsOneWidget);
    await press('Paw print');
    expect(sound.cues.last, RecapCue.purr);
    await press('Replay');
    expect(sound.cues.last, RecapCue.purr);
    await press('Done');
    for (final card in highlights(a.cards.values).skip(1)) {
      await press('Next');
      if (card.design.gold) expect(sound.cues.last, RecapCue.gold);
    }
    expect(sound.cues, contains(RecapCue.gold));
    expect(sound.cues.last, RecapCue.foil);
    await press('My album');
    await press('Look under the album');
    await press('Pull it out');
    await press('Open the pack');
    expect(sound.cues.last, RecapCue.airMail);
    await press('Postmark');
    expect(sound.cues.last, RecapCue.postmark);
    await press('Done');
    await press('Next');
    await press('Special delivery');
    expect(sound.cues.last, RecapCue.delivery);
    await press('Reveal the postmark');
    expect(sound.cues.last, RecapCue.stamp);
    await press('Replay');
    expect(sound.cues.last, RecapCue.delivery);
    await press('Reveal the postmark');
    expect(sound.cues.last, RecapCue.stamp);
    await press('Done');
    await press('My album');
    expect(find.text('Replay the 2025 story'), findsOneWidget);
    await press('There’s one more underneath');
    await press('Pull it out');
    await press('Open the pack');
    expect(sound.cues.last, RecapCue.grandPrix);
    await press('Medal stand');
    expect(sound.cues.last, RecapCue.podium);
    await press('Done');
    await press('Next');
    expect(sound.cues.last, RecapCue.slide);
    await press('First shift');
    expect(sound.cues.last, RecapCue.singleCup);
    await press('Done');
    await tap(find.byTooltip('Mute sound'));
    final count = sound.cues.length;
    await press('Turn over');
    expect(sound.cues, hasLength(count));
    expect(find.byTooltip('Turn sound on'), findsOneWidget);
  });
}
