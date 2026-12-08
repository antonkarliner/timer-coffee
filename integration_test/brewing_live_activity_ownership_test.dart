import 'dart:convert';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/test.dart';
import 'package:firebase_messaging_platform_interface/firebase_messaging_platform_interface.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'dart:async';

import 'package:coffee_timer/services/live_activity_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:live_activities/live_activities.dart';

import 'brewing_live_activity_harness.dart';

Future<void> _switchTo(String id) async {
  final claims = base64Url
      .encode(
        utf8.encode(
          jsonEncode({
            'sub': id,
            'exp':
                DateTime.now()
                    .add(const Duration(hours: 1))
                    .millisecondsSinceEpoch ~/
                1000,
          }),
        ),
      )
      .replaceAll('=', '');
  await Supabase.instance.client.auth.recoverSession(
    jsonEncode({
      'access_token': 'test.$claims.signature',
      'refresh_token': 'offline-fixture',
      'token_type': 'bearer',
      'expires_in': 3600,
      'user': {
        'id': id,
        'aud': 'authenticated',
        'app_metadata': <String, dynamic>{},
        'created_at': '2026-01-01T00:00:00Z',
      },
    }),
  );
}

class _Fcm extends FirebaseMessagingPlatform {
  @override
  FirebaseMessagingPlatform delegateFor({required FirebaseApp app}) => this;
  @override
  FirebaseMessagingPlatform setInitialValues({bool? isAutoInitEnabled}) => this;
  @override
  Future<String?> getToken({String? vapidKey}) async => 'fixture-fcm';
}

void main() {
  useLiveActivityHarness();

  testWidgets(
    'native ActivityKit creates and ends a real activity when popped',
    (tester) async {
      final service = LiveActivityService.instance;
      // Earlier channel-mocked scenarios can initialize the Dart singleton
      // without initializing ActivityKit in this process.
      await LiveActivities().init(appGroupId: 'group.timer.coffee');
      await service.initialize();
      expect(await service.isSupported, isTrue);
      await mountBrew(
        tester,
        PluginRecorder(),
        name: 'native',
        stepSeconds: 90,
      );
      expect(await until(() => service.currentActivityId != null), isTrue);
      final id = service.currentActivityId!;
      final before = await liveActivitiesChannel.invokeListMethod<String>(
        'getAllActivitiesIds',
      );
      expect(before, contains(id));
      await leaveScreen(tester);
      await settle(1200);
      final after = await liveActivitiesChannel.invokeListMethod<String>(
        'getAllActivitiesIds',
      );
      expect(after, isNot(contains(id)));
    },
    timeout: scenarioTimeout,
  );
  testWidgets(
    'new brew stays addressable when the abandoned create finishes last',
    (tester) async {
      final rec = await beginRecording(tester);
      try {
        final first = Completer<String?>();
        rec.createGates[1] = first;
        await mountBrew(tester, rec, name: 'first');
        expect(await until(() => rec.creates.length == 1), isTrue);
        await leaveScreen(tester);
        await mountBrew(tester, rec, name: 'second');
        expect(
          await until(
            () =>
                LiveActivityService.instance.currentActivityId == 'activity-2',
          ),
          isTrue,
        );
        first.complete('late-first');
        expect(
          await until(() => rec.ends.any((e) => e.activityId == 'late-first')),
          isTrue,
        );
        await settle(100);
        final current = LiveActivityService.instance.currentActivityId;
        await leaveScreen(tester);
        await settle(200);
        expect(current, 'activity-2');
        expect(rec.ends.last.activityId, 'activity-2');
      } finally {
        await endRecording(tester, rec);
      }
    },
    timeout: scenarioTimeout,
  );
  for (final delayed in [false, true]) {
    testWidgets('backend end request with start response delayed = $delayed', (
      tester,
    ) async {
      await Supabase.instance.dispose();
      final gate = Completer<void>();
      final requests = <Map<String, dynamic>>[];
      setupFirebaseCoreMocks();
      FirebaseMessagingPlatform.instance = _Fcm();
      await Firebase.initializeApp();
      await Supabase.initialize(
        url: 'https://audit.invalid',
        anonKey: 'fixture',
        httpClient: MockClient((request) async {
          if (request.url.path.endsWith('/live-activity-api')) {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            requests.add(body);
            if (delayed && body['action'] == 'start') await gate.future;
          }
          return http.Response(
            '{}',
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      await _switchTo('11111111-1111-4111-8111-111111111111');
      final rec = await beginRecording(tester);
      for (int i = 1; i <= 5; i++) {
        rec.tokenGates[i] = Completer<String?>()..complete('fixture-activity');
      }
      try {
        await mountBrew(tester, rec, name: 'backend', stepSeconds: 90);
        expect(
          await until(() => requests.any((r) => r['action'] == 'start')),
          isTrue,
        );
        await settle(300);
        await leaveScreen(tester);
        gate.complete();
        await settle(900);
        final start = requests.where((r) => r['action'] == 'start').single;
        final end = requests.where((r) => r['action'] == 'end');
        expect(end, hasLength(1));
        expect(end.single['reason'], 'abandoned');
        expect(end.single['brew_session_id'], start['brew_session_id']);
      } finally {
        if (!gate.isCompleted) gate.complete();
        await endRecording(tester, rec);
      }
    }, timeout: scenarioTimeout);
  }
}
