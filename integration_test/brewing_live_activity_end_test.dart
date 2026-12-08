// Integration test for audit finding S03-02: the Live Activity plugin calls a
// brew makes when it is abandoned, skipped or finished.
//
// This lives in integration_test/, not next to the other brewing screen widget
// tests, because the screen only talks to the `live_activities` plugin when
// `Platform.isIOS` is true, and dart:io's Platform cannot be overridden on the
// macOS host that runs `flutter test test/` (the same limit the note at the
// bottom of test/screens/brewing_end_animation_test.dart records).
//
// What is and is not verified: the plugin channel is stubbed, so the test
// records what the app hands to the plugin, in which order and how long after
// the screen mounted. Live Activities do not render on a simulator and no
// backend session is opened; only a real device can show the Lock Screen and
// Dynamic Island.
//
// Time is real here (the integration binding's pump waits on the clock), so
// every test waits for a condition and asserts on the order of the recorded
// calls. A call the screen makes synchronously — every `endActivity` it issues
// — is in the log before the next line runs.
//
// What tells an end made by leaving apart from an end made before it: dispose()
// tracks `brew_abandoned` first, so an `endActivity` with `abandonsBefore` one
// up on the screen's earlier calls came from dispose().
import 'package:coffee_timer/services/live_activity_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'brewing_live_activity_harness.dart';

final Finder _fab = find.byType(FloatingActionButton);

void main() {
  useLiveActivityHarness();

  testWidgets(
    'abandon while running ends the Live Activity once, from dispose()',
    (tester) async {
      final rec = await beginRecording(tester);
      try {
        await mountBrew(tester, rec, name: 'running', steps: 2);
        await waitForActivity(tester, rec);
        expect(rec.ends, isEmpty);

        await leaveScreen(tester);

        expect(rec.ends, hasLength(1), reason: rec.describe());
        expect(
          rec.ends.single.abandonsBefore,
          1,
          reason:
              'the end must come from dispose(), which tracks '
              'brew_abandoned first: ${rec.describe()}',
        );
        expect(rec.creates.single.abandonsBefore, 0);
        expect(LiveActivityService.instance.currentActivityId, isNull);
        recordScenario('abandon_running', rec);
      } finally {
        await endRecording(tester, rec);
      }
    },
    timeout: scenarioTimeout,
  );

  testWidgets(
    'the brew after an abandoned one starts without a stale end before it',
    (tester) async {
      final rec = await beginRecording(tester);
      try {
        await mountBrew(tester, rec, name: 'first', steps: 2);
        await waitForActivity(tester, rec);
        await leaveScreen(tester);
        expect(rec.ends, hasLength(1), reason: rec.describe());
        expect(rec.methods, ['createActivity', 'endActivity']);

        await mountBrew(tester, rec, name: 'second', steps: 2);
        expect(await until(() => rec.creates.length == 2), isTrue);
        await settle(700);

        // An abandoned activity nobody ended is only cleared here, by the
        // service's "end any existing activity first".
        expect(
          rec.methods,
          ['createActivity', 'endActivity', 'createActivity'],
          reason:
              'a stale end right before the next brew\'s create means '
              'the abandoned activity was still alive: ${rec.describe()}',
        );
        expect(rec.ends, hasLength(1));
        recordScenario('abandon_then_next_brew', rec);
      } finally {
        await endRecording(tester, rec);
      }
    },
    timeout: scenarioTimeout,
  );

  testWidgets('abandon while paused ends the Live Activity once', (
    tester,
  ) async {
    final rec = await beginRecording(tester);
    try {
      await mountBrew(tester, rec, name: 'paused', steps: 2);
      await waitForActivity(tester, rec);

      await tester.tap(_fab);
      expect(rec.updates, hasLength(1), reason: rec.describe());
      expect(rec.updates.single.paused, isTrue);
      await settle(500);
      expect(rec.ends, isEmpty);

      await leaveScreen(tester);

      expect(rec.ends, hasLength(1), reason: rec.describe());
      expect(rec.ends.single.abandonsBefore, 1);
      expect(rec.methods, ['createActivity', 'updateActivity', 'endActivity']);
      recordScenario('abandon_paused', rec);
    } finally {
      await endRecording(tester, rec);
    }
  }, timeout: scenarioTimeout);

  testWidgets(
    'back navigation ends the Live Activity when the screen is disposed, '
    'not when the pop starts',
    (tester) async {
      final rec = await beginRecording(tester);
      try {
        await mountBrew(tester, rec, name: 'popped', steps: 2, asRoute: true);
        await waitForActivity(tester, rec);
        final navigator = tester.state<NavigatorState>(find.byType(Navigator));

        navigator.pop();
        // The route stays on stage for its exit transition, so the brew is
        // still on screen and its activity must still be alive.
        await settle(120);
        expect(rec.ends, isEmpty, reason: rec.describe());

        expect(
          await until(() => rec.ends.length == 1, const Duration(seconds: 4)),
          isTrue,
          reason:
              'the end must arrive once the popped route is disposed: '
              '${rec.describe()}',
        );
        expect(rec.ends.single.abandonsBefore, 1);
        await settle();
        expect(rec.ends, hasLength(1), reason: rec.describe());
        recordScenario('abandon_back_navigation', rec);
      } finally {
        await endRecording(tester, rec);
      }
    },
    timeout: scenarioTimeout,
  );

  testWidgets(
    'a natural finish ends the Live Activity once, at completion; dispose() '
    'adds none',
    (tester) async {
      final rec = await beginRecording(tester);
      try {
        await mountBrew(tester, rec, name: 'timer', steps: 2, stepSeconds: 2);

        expect(
          await until(() => rec.ends.length == 1, const Duration(seconds: 12)),
          isTrue,
          reason: 'the timer never completed the brew: ${rec.describe()}',
        );
        expect(rec.ends.single.abandonsBefore, 0);
        expect(rec.updates, hasLength(1), reason: rec.describe());
        expect(rec.updates.single.step, '2/2');
        final firstEnd = rec.ends.single;

        // Ride the end sequence onto the finish screen, then leave it: the
        // brewing screen is disposed by the pushReplacement and must not end
        // the activity a second time.
        expect(
          await until(finishScreenOnStage, const Duration(seconds: 6)),
          isTrue,
        );
        await settle(800);
        await leaveScreen(tester);
        await settle();

        expect(rec.ends, hasLength(1), reason: rec.describe());
        expect(rec.ends.single, same(firstEnd));
        expect(countEvent('brew_abandoned'), 0);
        expect(countEvent('brew_finished'), 1);
        recordScenario('natural_finish', rec);
      } finally {
        await endRecording(tester, rec);
      }
    },
    timeout: scenarioTimeout,
  );

  testWidgets('skip on the last step ends the Live Activity at the tap', (
    tester,
  ) async {
    final rec = await beginRecording(tester);
    try {
      await mountBrew(tester, rec, name: 'skipped');
      await waitForActivity(tester, rec);
      expect(find.byIcon(Icons.skip_next), findsOneWidget);

      await tester.tap(_fab);

      expect(rec.ends, hasLength(1), reason: rec.describe());
      expect(rec.ends.single.abandonsBefore, 0);
      expect(countEvent('brew_finished'), 1);

      expect(
        await until(finishScreenOnStage, const Duration(seconds: 6)),
        isTrue,
      );
      await settle(800);
      await leaveScreen(tester);
      await settle();
      expect(rec.ends, hasLength(1), reason: rec.describe());
      recordScenario('skip_last_step', rec);
    } finally {
      await endRecording(tester, rec);
    }
  }, timeout: scenarioTimeout);

  testWidgets(
    'leaving during the end sequence of a skipped brew adds no second end',
    (tester) async {
      final rec = await beginRecording(tester);
      try {
        await mountBrew(tester, rec, name: 'skipped-and-left');
        await waitForActivity(tester, rec);

        await tester.tap(_fab);
        await leaveScreen(tester);
        await settle();

        expect(rec.ends, hasLength(1), reason: rec.describe());
        expect(
          rec.ends.single.abandonsBefore,
          0,
          reason:
              'the end belongs to the skip, not to leaving: '
              '${rec.describe()}',
        );
        expect(countEvent('brew_finished'), 1);
        recordScenario('skip_then_leave_during_end_sequence', rec);
      } finally {
        await endRecording(tester, rec);
      }
    },
    timeout: scenarioTimeout,
  );

  testWidgets(
    'leaving during the end sequence of a finished brew adds no second end',
    (tester) async {
      final rec = await beginRecording(tester);
      try {
        await mountBrew(tester, rec, name: 'finished-and-left', stepSeconds: 2);
        expect(
          await until(() => rec.ends.length == 1, const Duration(seconds: 8)),
          isTrue,
          reason: 'the timer never completed the brew: ${rec.describe()}',
        );

        await leaveScreen(tester);
        await settle();

        expect(rec.ends, hasLength(1), reason: rec.describe());
        expect(rec.ends.single.abandonsBefore, 0);
        expect(countEvent('brew_finished'), 1);
        expect(countEvent('brew_abandoned'), 1);
        recordScenario('timer_finish_then_leave_during_end_sequence', rec);
      } finally {
        await endRecording(tester, rec);
      }
    },
    timeout: scenarioTimeout,
  );

  testWidgets(
    'manual next on the last step ends the Live Activity at the tap, once',
    (tester) async {
      final rec = await beginRecording(tester);
      try {
        await mountBrew(tester, rec, name: 'manual', manualControl: true);
        await waitForActivity(tester, rec);
        expect(find.byIcon(Icons.chevron_right), findsOneWidget);

        await tester.tap(find.byIcon(Icons.chevron_right));

        expect(rec.ends, hasLength(1), reason: rec.describe());
        expect(rec.ends.single.abandonsBefore, 0);
        await settle(500);
        expect(rec.ends, hasLength(1), reason: rec.describe());
        recordScenario('manual_next_last_step', rec);
      } finally {
        await endRecording(tester, rec);
      }
    },
    timeout: scenarioTimeout,
  );

  testWidgets('backgrounding the app does not end the Live Activity', (
    tester,
  ) async {
    final rec = await beginRecording(tester);
    try {
      await mountBrew(tester, rec, name: 'backgrounded', steps: 2);
      await waitForActivity(tester, rec);
      final binding = tester.binding;

      // The sequence iOS reports for a trip to the background and back; the
      // listener asserts on shortcuts.
      void lifecycle(AppLifecycleState state) =>
          binding.handleAppLifecycleStateChanged(state);

      lifecycle(AppLifecycleState.inactive);
      lifecycle(AppLifecycleState.hidden);
      lifecycle(AppLifecycleState.paused);
      await settle(600);
      expect(rec.ends, isEmpty, reason: rec.describe());

      lifecycle(AppLifecycleState.hidden);
      lifecycle(AppLifecycleState.inactive);
      lifecycle(AppLifecycleState.resumed);
      await settle(900);
      expect(rec.ends, isEmpty, reason: rec.describe());
      expect(LiveActivityService.instance.currentActivityId, isNotNull);

      await leaveScreen(tester);
      expect(rec.ends, hasLength(1), reason: rec.describe());
      recordScenario('background_then_abandon', rec);
    } finally {
      await endRecording(tester, rec);
    }
  }, timeout: scenarioTimeout);
}
