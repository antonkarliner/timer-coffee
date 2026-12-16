import 'package:coffee_timer/widgets/stories/story_player.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late List<String> events;
  late Animation<double> clock;
  const second = Duration(seconds: 1);

  setUp(() => events = []);

  Widget player({
    List<String> ids = const ['a', 'b'],
    bool manualEnd = false,
    bool reduce = false,
    bool accessible = false,
    bool paused = false,
    bool rtl = false,
    bool visible = true,
  }) => MaterialApp(
    home: Scaffold(
      body: MediaQuery(
        data: MediaQueryData(
          disableAnimations: reduce,
          accessibleNavigation: accessible,
        ),
        child: TickerMode(
          enabled: visible,
          child: Directionality(
            textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
            child: StoryPlayer(
              scenes: [
                for (final id in ids)
                  StoryScene(
                    id: id,
                    duration: second,
                    autoAdvance: !manualEnd || id != ids.last,
                    builder: (context, progress) {
                      clock = progress;
                      return Center(
                        child: IconButton(
                          tooltip: id,
                          onPressed: () => events.add('button'),
                          icon: const Icon(Icons.coffee),
                        ),
                      );
                    },
                  ),
              ],
              paused: paused,
              pauseLabel: 'Pause',
              playLabel: 'Play',
              onSceneChanged: events.add,
              onClose: () => events.add('closed'),
              onFinished: () => events.add('finished'),
            ),
          ),
        ),
      ),
    ),
  );

  const right = Offset(750, 300);
  const left = Offset(50, 300);

  testWidgets(
    'one animation clock drives the scene and progress, finishing once',
    (tester) async {
      await tester.pumpWidget(player());
      await tester.pump(second ~/ 2);
      expect(clock.value, closeTo(.5, .001));
      expect(
        tester
            .widgetList<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .first
            .value,
        clock.value,
      );
      await tester.pump(second ~/ 2);
      // Flutter completes an interpolation on the first frame past its duration.
      await tester.pump(const Duration(milliseconds: 16));
      expect(events, ['a', 'b']);
      await tester.pump();
      await tester.pump(second + const Duration(milliseconds: 16));
      expect(events, ['a', 'b', 'finished']);
      await tester.tapAt(right);
      expect(events, ['a', 'b', 'finished']);
    },
  );

  testWidgets('tap zones work in both directions and respect nested controls', (
    tester,
  ) async {
    await tester.pumpWidget(player());
    await tester.tap(find.byTooltip('a'));
    await tester.pump();
    await tester.tapAt(right);
    await tester.pump();
    await tester.tapAt(left);
    await tester.pump();
    await tester.pumpWidget(player(rtl: true));
    await tester.tapAt(left);
    await tester.pump();
    expect(events, ['a', 'button', 'b', 'a', 'b']);
  });

  testWidgets('long press freezes the timeline and resumes at that frame', (
    tester,
  ) async {
    await tester.pumpWidget(player());
    final touch = await tester.startGesture(left);
    await tester.pump(const Duration(milliseconds: 520));
    final value = clock.value;
    await tester.pump(second);
    expect(clock.value, value);
    await touch.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(clock.value, greaterThan(value));
    expect(events, ['a']);
  });

  testWidgets('manual pause survives hold, route, host and app pauses', (
    tester,
  ) async {
    await tester.pumpWidget(player());
    await tester.pump(second ~/ 4);
    await tester.tap(find.byTooltip('Pause'));
    await tester.pump();
    await tester.longPressAt(left);
    await tester.pumpWidget(player(paused: true));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(second);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(player());
    await tester.pump(second);
    expect(clock.value, .25);
    await tester.tap(find.byTooltip('Play'));
    await tester.pump();
    await tester.pump(second ~/ 4);
    expect(clock.value, .5);
    await tester.pumpWidget(player(visible: false));
    await tester.pump(second);
    await tester.pumpWidget(player());
    await tester.pump();
    await tester.pump(second ~/ 4);
    expect(clock.value, .75);
    await tester.pumpWidget(player(paused: true));
    await tester.pump(second);
    expect(clock.value, .75);
  });

  testWidgets('system pause does not skip scenes on return', (tester) async {
    await tester.pumpWidget(player());
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump(second * 3);
    expect(events, ['a']);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump(second + const Duration(milliseconds: 16));
    expect(events, ['a', 'b']);
  });

  testWidgets('a dialog covers the route and freezes playback', (tester) async {
    await tester.pumpWidget(player());
    final context = tester.element(find.byType(StoryPlayer));
    final dialog = showDialog<void>(
      context: context,
      builder: (_) => const AlertDialog(),
    );
    await tester.pump();
    await tester.pump(second * 2);
    expect(events, ['a']);
    Navigator.pop(context);
    await tester.pumpAndSettle();
    await dialog;
    expect(events, contains('b'));
  });

  for (final reduce in [true, false]) {
    testWidgets(
      'reduced motion or assistive navigation shows final frames manually ($reduce)',
      (tester) async {
        await tester.pumpWidget(player(reduce: reduce, accessible: !reduce));
        await tester.pump(second * 5);
        expect(find.byTooltip('Pause'), findsNothing);
        expect(clock.value, 1);
        expect(events, ['a']);
        await tester.tap(find.byTooltip('Next page'));
        await tester.pump();
        await tester.tap(find.byTooltip('Previous page'));
        await tester.pump();
        await tester.tap(find.byTooltip('Close'));
        await tester.pump(second * 2);
        expect(events, ['a', 'b', 'a', 'closed']);
      },
    );
  }

  testWidgets('reorder preserves the scene and replacement resets it', (
    tester,
  ) async {
    await tester.pumpWidget(player());
    await tester.pump(second ~/ 2);
    await tester.pumpWidget(player(ids: ['b', 'a']));
    expect(clock.value, .5);
    await tester.pumpWidget(player(ids: ['c']));
    expect(clock.value, 0);
    expect(events, ['a', 'c']);
  });

  testWidgets('invitation waits for explicit navigation', (tester) async {
    await tester.pumpWidget(player(ids: ['give'], manualEnd: true));
    await tester.pump(second * 2);
    expect(events, ['give']);
    expect(find.byTooltip('Pause'), findsNothing);
    await tester.tapAt(right);
    expect(events, ['give', 'finished']);
  });

  testWidgets('a hold at the end of a scene prevents accidental advancement', (
    tester,
  ) async {
    await tester.pumpWidget(player());
    await tester.pump(const Duration(milliseconds: 950));
    final touch = await tester.startGesture(left);
    await tester.pump(second);
    expect(events, ['a']);
    expect(clock.value, closeTo(.95, .001));
    await touch.cancel();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(events, ['a', 'b']);
  });

  test('empty decks and ambiguous identities fail early', () {
    expect(() => player(ids: []), throwsArgumentError);
    expect(() => player(ids: ['a', 'a']), throwsArgumentError);
  });
}
