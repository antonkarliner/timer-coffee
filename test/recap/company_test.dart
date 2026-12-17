import 'dart:convert';

import 'package:coffee_timer/database/account_database_scope.dart';
import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/providers/database_provider.dart';
import 'package:coffee_timer/recap/album.dart';
import 'package:coffee_timer/recap/company.dart';
import 'package:coffee_timer/recap/diary.dart';
import 'package:coffee_timer/recap/globe.dart';
import 'package:coffee_timer/recap/story.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show User, Session;

import 'story_test.dart' show harness;

class _WaterTotal extends Fake implements DatabaseProvider {
  @override
  Future<double> fetchGlobalBrewedCoffeeAmountAggregated(
    DateTime start,
    DateTime end,
  ) async => 68990.8;
}

AppDatabase demoDatabase(
  List<http.Request> log, {
  List<String> codes = const ['BR', 'br'],
}) => AppDatabase(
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
        jsonEncode([
          {'peer_count': codes.length, 'country_codes': codes},
        ]),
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
  Future<void> tap(WidgetTester t, String label) async {
    final button = find.text(label).last;
    await t.ensureVisible(button);
    await t.tap(button);
    await t.pumpAndSettle();
  }

  Future<void> openGlobe(WidgetTester t, List<String> codes) async {
    // The client owns a background isolate and a session refresh timer.
    final db = (await t.runAsync(() async => demoDatabase([], codes: codes)))!;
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
        Provider<DatabaseProvider>.value(
          value: _WaterTotal(),
          child: Scaffold(
            body: CafeStory(album: a, finish: () {}, close: () {}),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await tap(t, 'Come inside');
    await tap(t, 'Next');
    expect(find.text('Meet Fig.'), findsNothing);
    expect(find.textContaining('Tap or swipe the globe'), findsOneWidget);
    expect(t.widget<CoffeeGlobe>(find.byType(CoffeeGlobe)).country, isNull);
  }

  testWidgets('A single match leads to worldwide totals before Fig', (t) async {
    await openGlobe(t, ['BR', 'br']);
    await tap(t, 'Spin the globe');
    const peer = 'Someone in Brazil brewed coffee at the same time as you.';
    expect(find.text(peer), findsOneWidget);
    expect(find.text('1 / 1'), findsNothing);
    expect(find.text('Meet Fig.'), findsNothing);
    await tap(t, 'See worldwide totals');
    expect(
      find.textContaining('at least 116 countries and regions'),
      findsOneWidget,
    );
    expect(
      find.textContaining('68,991 litres of water to brew coffee'),
      findsOneWidget,
    );
    expect(find.text('Meet Fig.'), findsOneWidget);
    await tap(t, 'My globe');
    expect(find.text(peer), findsOneWidget);
  });

  testWidgets(
    'Gesture reveals the first match, then cycles and keeps our place',
    (t) async {
      await openGlobe(t, ['KE', 'DE', 'JP']);
      final globe = find.byType(CoffeeGlobe);
      await t.drag(globe, const Offset(-140, 0));
      await t.pumpAndSettle();
      expect(t.widget<CoffeeGlobe>(globe).country, 'DE');
      expect(find.text('1 / 3'), findsOneWidget);
      await t.tap(globe);
      await t.pumpAndSettle();
      expect(t.widget<CoffeeGlobe>(globe).country, 'JP');
      expect(find.text('2 / 3'), findsOneWidget);
      // A slow swipe has zero fling velocity.
      await t.drag(globe, const Offset(-100, 0));
      await t.pumpAndSettle();
      expect(t.widget<CoffeeGlobe>(globe).country, 'KE');
      await t.drag(globe, const Offset(100, 0));
      await t.pumpAndSettle();
      expect(t.widget<CoffeeGlobe>(globe).country, 'JP');
      await tap(t, 'See worldwide totals');
      await tap(t, 'My globe');
      expect(t.widget<CoffeeGlobe>(globe).country, 'JP');
    },
  );
}
