import 'dart:convert';

import 'package:coffee_timer/database/account_database_scope.dart';
import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/recap/album.dart';
import 'package:coffee_timer/recap/company.dart';
import 'package:coffee_timer/recap/diary.dart';
import 'package:coffee_timer/recap/story.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show User, Session;

import 'story_test.dart' show harness;

AppDatabase demoDatabase(List<http.Request> log) => AppDatabase(
  NativeDatabase.memory(),
  accountScope: AccountDatabaseScope(
    userId: 'reader',
    partitionId: 'reader',
    supabaseUrl: 'https://example.invalid',
    supabaseKey: 'example',
    currentSession: () => Session(
      accessToken: 'fictional',
      tokenType: 'bearer',
      user: User(
        id: 'reader',
        appMetadata: const {},
        userMetadata: const {},
        aud: 'authenticated',
        createdAt: '',
      ),
    ),
    httpClient: MockClient((r) async {
      log.add(r);
      return http.Response(
        '[{"peer_count":2,"country_codes":["BR","br"]}]',
        200,
        request: r,
        headers: {'content-type': 'application/json'},
      );
    }),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test(
    'peer lookup samples only completed timers, no more than six minutes',
    () async {
      final log = <http.Request>[];
      final db = demoDatabase(log);
      addTearDown(db.close);
      addTearDown(db.accountScope!.client.dispose);
      Album withCups(List<Cup> cups) =>
          Album(db, Diary(cups, [], DateTime(2027)), {}, {}, {}, false);
      final manual = Cup(DateTime(2026, 1, 1, 15), 'v60', 'recipe', 15, 240);
      expect(await encounters(withCups([manual])), isEmpty);
      expect(log, isEmpty);
      final result = await encounters(
        withCups([
          manual,
          for (int i = 1; i <= 12; i++)
            Cup(DateTime(2026, 1, i, 7), 'v60', 'recipe', 15, 240, timer: true),
        ]),
      );
      expect(result, ['BR']);
      expect(log, hasLength(6));
      for (final r in log) {
        expect(r.url.path, endsWith('/rpc/get_brew_peers'));
        final body = jsonDecode(r.body) as Map;
        expect(body.keys, unorderedEquals(['p_window_start', 'p_window_end']));
        final end = DateTime.parse(body['p_window_end']).toLocal();
        expect(end.hour, 7);
        expect(
          end.difference(DateTime.parse(body['p_window_start'])),
          const Duration(minutes: 1),
        );
      }
    },
  );
  testWidgets(
    'a country match uses the personal wording and toggles worldwide',
    (t) async {
      // The client owns a background isolate and a session refresh timer.
      final db = (await t.runAsync(() async => demoDatabase([])))!;
      addTearDown(db.accountScope!.client.dispose);
      addTearDown(db.close);
      final a = Album(
        db,
        Diary(
          [Cup(DateTime(2026, 1, 3), 'v60', 'recipe', 15, 220, timer: true)],
          [],
          DateTime(2027),
        ),
        {},
        {},
        {},
        false,
      );
      await t.pumpWidget(
        harness(
          db,
          Scaffold(
            body: CafeStory(album: a, finish: () {}, close: () {}),
          ),
        ),
      );
      Future<void> tap(String label) async {
        await t.pumpAndSettle();
        final button = find.text(label).last;
        await t.ensureVisible(button);
        await t.tap(button);
        await t.pumpAndSettle();
      }

      await tap('Come inside');
      await tap('Next');
      expect(
        find.text('Someone in Brazil brewed coffee at the same time as you.'),
        findsOneWidget,
      );
      await tap('Worldwide');
      expect(
        find.text('Somewhere, another kettle is singing.'),
        findsOneWidget,
      );
    },
  );
}
