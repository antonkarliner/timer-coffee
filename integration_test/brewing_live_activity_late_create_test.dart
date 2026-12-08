// Integration test for the other half of audit finding S03-02: a brew that is
// abandoned while its Live Activity is still being created.
//
// The brewing screen starts its Live Activity without awaiting it, so leaving
// in the moment before ActivityKit hands one back makes the end in dispose()
// find nothing. `LiveActivityService` then ends the activity the moment it
// exists. These scenarios hold the stub's replies open to put the abandon
// inside that moment, which no amount of tapping could time reliably.
//
// Why integration_test/ and what is not verified: see
// brewing_live_activity_end_test.dart. The third and fifth scenarios pass
// without the fix too; they pin what the service must keep doing while it ends
// a late activity — never end on behalf of a create that yielded nothing, and
// never an activity that belongs to a newer brew.
import 'dart:async';

import 'package:coffee_timer/services/live_activity_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'brewing_live_activity_harness.dart';

const List<String> _createThenEnd = ['createActivity', 'endActivity'];

void main() {
  useLiveActivityHarness();

  testWidgets(
    'a brew abandoned before its Live Activity exists ends it on arrival',
    (tester) async {
      final rec = await beginRecording(tester);
      try {
        final createReply = Completer<String?>();
        rec.createGates[1] = createReply;
        await mountBrew(tester, rec, name: 'early');

        // The screen has asked for its activity and is waiting for it.
        expect(await until(() => rec.creates.isNotEmpty), isTrue);
        expect(LiveActivityService.instance.currentActivityId, isNull);

        await leaveScreen(tester);
        expect(rec.ends, isEmpty, reason: 'nothing exists to end yet');

        createReply.complete('created-after-the-brew-ended');
        expect(
          await until(() => rec.ends.length == 1, const Duration(seconds: 4)),
          isTrue,
          reason:
              'the activity must be ended the moment it exists: '
              '${rec.describe()}',
        );
        expect(rec.ends.single.activityId, 'created-after-the-brew-ended');
        expect(rec.methods, _createThenEnd);
        expect(LiveActivityService.instance.currentActivityId, isNull);

        // And the next brew does not inherit it.
        await mountBrew(tester, rec, name: 'next');
        expect(await until(() => rec.creates.length == 2), isTrue);
        await settle(700);
        expect(rec.methods, [
          ..._createThenEnd,
          'createActivity',
        ], reason: rec.describe());
        expect(LiveActivityService.instance.currentActivityId, isNotNull);
        recordScenario('abandon_before_activity_exists', rec);
      } finally {
        await endRecording(tester, rec);
      }
    },
    timeout: scenarioTimeout,
  );

  testWidgets(
    'a brew abandoned during the support checks ends its activity on arrival',
    (tester) async {
      final rec = await beginRecording(tester);
      try {
        final enabledReply = Completer<bool>();
        rec.enabledGate = enabledReply;
        await mountBrew(tester, rec, name: 'support-check');

        // The checks run before the service asks for an activity, so the
        // abandon lands before the create is even requested.
        expect(
          await until(() => rec.enabledGate == null),
          isTrue,
          reason: 'the service never reached its support checks',
        );
        expect(rec.creates, isEmpty);

        await leaveScreen(tester);
        enabledReply.complete(true);

        expect(
          await until(() => rec.ends.length == 1, const Duration(seconds: 4)),
          isTrue,
          reason:
              'the activity must be ended the moment it exists: '
              '${rec.describe()}',
        );
        expect(rec.methods, _createThenEnd, reason: rec.describe());
        expect(LiveActivityService.instance.currentActivityId, isNull);
        recordScenario('abandon_during_support_checks', rec);
      } finally {
        await endRecording(tester, rec);
      }
    },
    timeout: scenarioTimeout,
  );

  testWidgets(
    'a create that yields no activity after the brew was abandoned ends '
    'nothing',
    (tester) async {
      final rec = await beginRecording(tester);
      try {
        final createReply = Completer<String?>();
        rec.createGates[1] = createReply;
        await mountBrew(tester, rec, name: 'no-activity');
        expect(await until(() => rec.creates.isNotEmpty), isTrue);

        await leaveScreen(tester);
        createReply.complete(null);
        await settle(700);

        expect(rec.methods, ['createActivity'], reason: rec.describe());
        expect(LiveActivityService.instance.currentActivityId, isNull);
        recordScenario('abandon_before_a_failed_create', rec);
      } finally {
        await endRecording(tester, rec);
      }
    },
    timeout: scenarioTimeout,
  );

  testWidgets(
    'a push token that arrives after its brew was abandoned never ends the '
    'next brew\'s activity',
    (tester) async {
      final rec = await beginRecording(tester);
      try {
        final tokenReply = Completer<String?>();
        rec.tokenGates[1] = tokenReply;
        await mountBrew(tester, rec, name: 'slow-token', steps: 2);
        expect(await until(() => rec.creates.length == 1), isTrue);
        expect(
          await until(() => rec.tokensRequested == 1),
          isTrue,
          reason: 'the service never asked for a push token',
        );

        // The activity exists, so leaving ends it as usual. The start call is
        // still open on the push token.
        await leaveScreen(tester);
        expect(rec.ends, hasLength(1), reason: rec.describe());
        expect(rec.ends.single.activityId, 'activity-1');

        await mountBrew(tester, rec, name: 'next');
        expect(await until(() => rec.creates.length == 2), isTrue);
        await settle(500);
        expect(rec.methods, [..._createThenEnd, 'createActivity']);

        tokenReply.complete('token-of-the-abandoned-brew');
        await settle(800);

        expect(
          rec.methods,
          [..._createThenEnd, 'createActivity'],
          reason:
              'nothing may follow the next brew\'s create, above all not '
              'an end: ${rec.describe()}',
        );
        expect(LiveActivityService.instance.currentActivityId, 'activity-2');
        recordScenario('late_push_token_after_abandon', rec);
      } finally {
        await endRecording(tester, rec);
      }
    },
    timeout: scenarioTimeout,
  );

  testWidgets(
    'an end with nothing being created does not end the next brew\'s activity',
    (tester) async {
      final rec = await beginRecording(tester);
      try {
        // What a brewing screen's dispose() does where Live Activities are
        // unavailable: an end that never had an activity.
        await LiveActivityService.instance.endBrewingActivity();

        await mountBrew(tester, rec, name: 'after-an-empty-end');
        expect(await until(() => rec.creates.length == 1), isTrue);
        await settle(700);

        expect(rec.ends, isEmpty, reason: rec.describe());
        expect(LiveActivityService.instance.currentActivityId, 'activity-1');
        recordScenario('empty_end_then_next_brew', rec);
      } finally {
        await endRecording(tester, rec);
      }
    },
    timeout: scenarioTimeout,
  );
}
