import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/recap/album.dart';
import 'package:coffee_timer/recap/collection.dart';
import 'package:coffee_timer/recap/diary.dart';
import 'package:coffee_timer/recap/pack.dart';
import 'package:coffee_timer/recap/sound.dart';
import 'package:coffee_timer/recap/story.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'story_test.dart' show harness;

class _Recorder extends RecapSound {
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
    final sound = _Recorder();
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
    await press('Come inside');
    expect(sound.cues, isEmpty);
    await tap(find.byTooltip('Turn sound on'));
    expect(sound.cues, [RecapCue.bell]);
    await t.ensureVisible(find.text('105'));
    await t.tap(find.text('105'));
    await t.pump();
    expect(sound.cues.last, RecapCue.ticket);
    await tap(find.byTooltip('Pause'));
    expect(sound.stops, 1);
    await tap(find.byTooltip('Play'));
    await press('Next');
    await press('Meet Fig.');
    await press('Scratch Fig’s chin');
    await press('To the window');
    await press('Raise my cup');
    await press('Leave the light on');
    await press('A note from Anton');
    await press('Next');
    expect(sound.cues, [
      RecapCue.bell,
      RecapCue.ticket,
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
    await press('2025');
    await press('Open the pack');
    await press('Next');
    await press('Special delivery');
    expect(sound.cues.last, RecapCue.rustle);
    await press('Reveal the postmark');
    expect(sound.cues.last, RecapCue.stamp);
    await press('Done');
    await tap(find.byTooltip('Mute sound'));
    final count = sound.cues.length;
    await press('Turn over');
    expect(sound.cues, hasLength(count));
    expect(find.byTooltip('Turn sound on'), findsOneWidget);
  });
}
