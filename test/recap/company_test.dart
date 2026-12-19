import 'dart:async';
import 'dart:convert';

import 'package:audio_session/audio_session.dart';
import 'package:coffee_timer/database/account_database_scope.dart';
import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/providers/database_provider.dart';
import 'package:coffee_timer/recap/album.dart';
import 'package:coffee_timer/recap/company.dart';
import 'package:coffee_timer/recap/diary.dart';
import 'package:coffee_timer/recap/globe.dart';
import 'package:coffee_timer/recap/story.dart';
import 'package:coffee_timer/recap/sound.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:just_audio/just_audio.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show User, Session;

import 'story_test.dart' show harness;

class _Session extends Fake implements AudioSession {
  @override
  Stream<AudioInterruptionEvent> get interruptionEventStream =>
      const Stream.empty();
  @override
  Stream<void> get becomingNoisyEventStream => const Stream.empty();
}

class _Player extends Fake implements AudioPlayer {
  final clips = <String>[];
  String? current;
  bool active = false;
  @override
  Future<Duration?> setAsset(
    String assetPath, {
    String? package,
    bool preload = true,
    Duration? initialPosition,
    dynamic tag,
  }) async {
    current = assetPath;
    return null;
  }

  @override
  Future<void> play() async {
    active = true;
    clips.add(current!);
  }

  @override
  Future<void> pause() async {
    active = false;
  }

  @override
  Future<void> dispose() async {}
}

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
  bool guest = false,
  String? annualError,
  bool Function()? active,
  Future<List<String>> Function(int)? lookup,
}) => AppDatabase(
  NativeDatabase.memory(),
  accountScope: AccountDatabaseScope(
    userId: 'reader',
    partitionId: 'reader',
    supabaseUrl: 'https://example.invalid',
    supabaseKey: 'example',
    localPartitionIsActive: active,
    currentSession: () => Session(
      accessToken: 'fictional',
      tokenType: 'bearer',
      user: User(
        id: 'reader',
        appMetadata: const {},
        userMetadata: const {},
        aud: 'authenticated',
        isAnonymous: guest,
        createdAt: '',
      ),
    ),
    httpClient: MockClient((r) async {
      log.add(r);
      final annual = r.url.path.endsWith('/rpc/get_recap_countries_2026');
      if (annual && annualError != null) {
        return http.Response(
          jsonEncode({'code': annualError, 'message': 'Unavailable'}),
          annualError == 'PGRST202' ? 404 : 403,
          request: r,
          headers: {'content-type': 'application/json'},
        );
      }
      final countries = await lookup?.call(log.length) ?? codes;
      return http.Response(
        jsonEncode([
          {
            if (!annual) 'peer_count': countries.length,
            'country_codes': countries,
          },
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
    'guest lookup samples only completed timers, no more than six minutes',
    () async {
      final log = <http.Request>[];
      final db = demoDatabase(log, guest: true);
      addTearDown(db.close);
      addTearDown(db.accountScope!.client.dispose);
      Album withCups(List<Cup> cups) =>
          Album(db, Diary(cups, [], DateTime(2027)), {}, {}, {}, false);
      final manual = Cup(DateTime(2026, 1, 1, 15), 'v60', 'recipe', 15, 240);
      expect((await encounters(withCups([manual]))).countries, isEmpty);
      expect(log, isEmpty);
      final result = await encounters(
        withCups([
          manual,
          for (int i = 1; i <= 12; i++)
            Cup(DateTime(2026, 1, i, 7), 'v60', 'recipe', 15, 240, timer: true),
        ]),
      );
      expect(result.countries, ['BR']);
      expect(result.sample!.checked, 6);
      expect(result.sample!.eligible, 12);
      expect(result.sample!.failed, 0);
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
  Album library(AppDatabase db, {int brews = 12}) {
    addTearDown(db.close);
    addTearDown(db.accountScope!.client.dispose);
    return Album(
      db,
      Diary(
        [
          for (int i = 0; i < brews; i++)
            Cup(
              DateTime(2026, 1, i + 1, 7),
              'v60',
              'recipe',
              15,
              240,
              timer: true,
            ),
        ],
        [],
        DateTime(2027),
      ),
      {},
      {},
      {},
      false,
    );
  }

  test(
    'signed-in globe sends only year offsets and works during a fresh install',
    () async {
      final log = <http.Request>[];
      final album = library(
        demoDatabase(
          log,
          codes: [' JP ', 'br', 'BR', 'US', 'FR', 'ID', 'KE', 'AU'],
        ),
        brews: 0,
      );
      final result = await encounters(album);
      expect(result.countries, ['AU', 'BR', 'FR', 'ID', 'JP', 'KE', 'US']);
      expect(result.sample, isNull);
      expect(result.unavailable, isFalse);
      expect(log.single.url.path, endsWith('/rpc/get_recap_countries_2026'));
      expect(jsonDecode(log.single.body), {
        'p_start_offset_minutes': DateTime(2026).timeZoneOffset.inMinutes,
        'p_end_offset_minutes': DateTime(2027).timeZoneOffset.inMinutes,
      });
    },
  );

  test(
    'an empty annual result or denied access never sends individual times',
    () async {
      for (final error in [null, '42501']) {
        final log = <http.Request>[];
        final result = await encounters(
          library(demoDatabase(log, codes: [], annualError: error)),
        );
        expect(result.countries, isEmpty);
        expect(result.sample, isNull);
        expect(result.unavailable, error != null);
        expect(log.single.url.path, endsWith('/rpc/get_recap_countries_2026'));
      }
    },
  );

  test('a server missing only the new RPC keeps the six-brew sample', () async {
    final log = <http.Request>[];
    final result = await encounters(
      library(demoDatabase(log, annualError: 'PGRST202')),
    );
    expect(log.first.url.path, endsWith('/rpc/get_recap_countries_2026'));
    expect(
      log.skip(1).map((r) => r.url.path),
      everyElement(endsWith('/rpc/get_brew_peers')),
    );
    expect(log, hasLength(7));
    expect(result.countries, ['BR']);
    expect(result.sample, (checked: 6, eligible: 12, failed: 0));
  });

  test('a late annual reply cannot cross an account switch', () async {
    var active = true;
    final db = demoDatabase(
      [],
      active: () => active,
      lookup: (_) async {
        active = false;
        return ['JP'];
      },
    );
    final result = await encounters(library(db));
    expect(result.countries, isEmpty);
  });

  Future<void> tap(WidgetTester t, String label) async {
    final button = find.text(label).last;
    await t.ensureVisible(button);
    await t.tap(button);
    await t.pumpAndSettle();
  }

  Future<void> openGlobe(
    WidgetTester t,
    List<String> codes, {
    RecapSound? sound,
    bool guest = false,
    Future<List<String>> Function(int)? lookup,
    int brews = 1,
  }) async {
    // The client owns a background isolate and a session refresh timer.
    final db = (await t.runAsync(
      () async => demoDatabase([], codes: codes, lookup: lookup, guest: guest),
    ))!;
    addTearDown(db.accountScope!.client.dispose);
    addTearDown(db.close);
    final a = Album(
      db,
      Diary(
        [
          for (int i = 0; i < brews; i++)
            Cup(
              DateTime(2026, 1, i + 3),
              'v60',
              'recipe$i',
              15,
              220,
              timer: true,
            ),
        ],
        [],
        DateTime(2027),
      ),
      {},
      {},
      {},
      false,
    );
    await t.pumpWidget(
      ChangeNotifierProvider<RecapSound?>.value(
        value: sound,
        child: harness(
          db,
          Provider<DatabaseProvider>.value(
            value: _WaterTotal(),
            child: Scaffold(
              body: CafeStory(album: a, finish: () {}, close: () {}),
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    if (sound != null) await tap(t, 'Turn sound on');
    await tap(t, 'Come inside');
    await tap(t, 'Next');
    expect(find.text('Meet Fig.'), findsNothing);
    expect(find.textContaining('Tap or swipe the globe'), findsOneWidget);
    expect(t.widget<CoffeeGlobe>(find.byType(CoffeeGlobe)).country, isNull);
  }

  testWidgets('Sound follows the globe, its controls and interruptions', (
    t,
  ) async {
    final player = _Player();
    final sound = RecapSound(
      prefs: await SharedPreferences.getInstance(),
      player: () => player,
      session: () async => _Session(),
    );
    addTearDown(sound.dispose);
    await openGlobe(t, ['DE', 'BR', 'JP'], sound: sound);
    expect(player.clips, [RecapCue.bell.asset, 'assets/recap26/globe.wav']);
    final globe = find.byType(CoffeeGlobe);
    await tap(t, 'Spin the globe');
    await t.tap(globe);
    await t.pumpAndSettle();
    await t.drag(globe, const Offset(-140, 0));
    await t.pumpAndSettle();
    final nav = MaterialLocalizations.of(t.element(globe));
    await t.tap(find.byTooltip(nav.previousPageTooltip).last);
    await t.pumpAndSettle();
    await t.tap(find.byTooltip(nav.nextPageTooltip).last);
    await t.pumpAndSettle();
    await tap(t, 'See worldwide totals');
    await tap(t, 'My globe');
    expect(player.clips.skip(2), List.filled(7, 'assets/recap26/spin.wav'));
    final count = player.clips.length;
    expect(player.active, isTrue);
    final route = Navigator.of(t.element(globe));
    unawaited(
      route.push<void>(MaterialPageRoute(builder: (_) => const SizedBox())),
    );
    await t.pumpAndSettle();
    expect(player.active, isFalse);
    route.pop();
    await t.pumpAndSettle();
    expect(player.clips, hasLength(count));
    await t.tap(find.byIcon(Icons.volume_up));
    await t.pumpAndSettle();
    await t.tap(globe);
    await t.pumpAndSettle();
    await t.drag(globe, const Offset(135, 0));
    await t.pumpAndSettle();
    expect(player.clips, hasLength(count));
    expect(player.active, isFalse);
  });

  testWidgets('A failed minute does not hide matches from the later sample', (
    t,
  ) async {
    await openGlobe(
      t,
      [],
      guest: true,
      brews: 12,
      lookup: (n) async {
        if (n == 2) throw http.ClientException('offline');
        return switch (n) {
          1 => ['DE', 'BR'],
          3 => [' KE ', 'JP', 'jp', 'ZZ', '123'],
          _ => [],
        };
      },
    );
    await tap(t, 'Spin the globe');
    expect(find.text('1 / 4'), findsOneWidget);
    expect(
      find.textContaining('Timed brews checked · 5 of 12'),
      findsOneWidget,
    );
    expect(
      find.textContaining('We couldn’t check some brews.'),
      findsOneWidget,
    );
  });

  testWidgets(
    'A quick spin reveals late matches without a detour via My globe',
    (t) async {
      final pending = Completer<List<String>>();
      await openGlobe(t, [], lookup: (_) => pending.future);
      await tap(t, 'Spin the globe');
      expect(find.text('Looking for other brewers…'), findsOneWidget);
      pending.complete(['KE']);
      await t.pumpAndSettle();
      expect(t.widget<CoffeeGlobe>(find.byType(CoffeeGlobe)).country, 'KE');
    },
  );

  testWidgets('Worldwide stays open if I chose it before the sample arrived', (
    t,
  ) async {
    final pending = Completer<List<String>>();
    await openGlobe(t, [], lookup: (_) => pending.future);
    // Choose totals while the globe is still turning, before the timeout.
    await t.tap(find.text('Spin the globe'));
    await t.pump();
    await t.tap(find.text('See worldwide totals'));
    await t.pump();
    expect(find.text('Looking for other brewers…'), findsOneWidget);
    pending.complete(['BR']);
    await t.pumpAndSettle();
    expect(find.textContaining('at least 116 countries'), findsOneWidget);
    expect(t.widget<CoffeeGlobe>(find.byType(CoffeeGlobe)).country, isNull);
    await tap(t, 'My globe');
    expect(t.widget<CoffeeGlobe>(find.byType(CoffeeGlobe)).country, 'BR');
  });

  testWidgets(
    'A stalled minute preserves all other replies and never changes the sample later',
    (t) async {
      final pending = Completer<List<String>>();
      var requests = 0;
      await openGlobe(
        t,
        [],
        guest: true,
        brews: 38,
        lookup: (n) async {
          requests++;
          if (n == 1) return pending.future;
          return ['FR'];
        },
      );
      await tap(t, 'Spin the globe');
      await t.pump(const Duration(seconds: 3));
      await t.pumpAndSettle();
      expect(
        find.textContaining('Timed brews checked · 5 of 38'),
        findsOneWidget,
      );
      expect(
        find.textContaining('We couldn’t check some brews.'),
        findsOneWidget,
      );
      expect(t.widget<CoffeeGlobe>(find.byType(CoffeeGlobe)).country, 'FR');
      pending.complete(['JP']);
      await t.pumpAndSettle();
      expect(requests, 6);
      expect(find.text('1 / 2'), findsNothing);
    },
  );

  testWidgets(
    'Offline checks leave worldwide totals accessible and flag missing results',
    (t) async {
      await openGlobe(
        t,
        [],
        guest: true,
        brews: 4,
        lookup: (_) async => throw http.ClientException('offline'),
      );
      await tap(t, 'Spin the globe');
      expect(
        find.textContaining('Timed brews checked · 0 of 4'),
        findsOneWidget,
      );
      expect(
        find.textContaining('We couldn’t check some brews.'),
        findsOneWidget,
      );
      expect(find.textContaining('at least 116 countries'), findsOneWidget);
      expect(find.text('My globe'), findsNothing);
      expect(find.text('Meet Fig.'), findsOneWidget);
    },
  );

  testWidgets(
    'annual lookup timeout leaves worldwide available without sending local timings',
    (t) async {
      final pending = Completer<List<String>>();
      var requests = 0;
      await openGlobe(
        t,
        [],
        brews: 53,
        lookup: (_) {
          requests++;
          return pending.future;
        },
      );
      await tap(t, 'Spin the globe');
      await t.pump(const Duration(seconds: 5));
      await t.pumpAndSettle();
      expect(find.text('We couldn’t load your globe.'), findsOneWidget);
      expect(find.text('Meet Fig.'), findsOneWidget);
      pending.complete(['KE']);
      await t.pumpAndSettle();
      expect(requests, 1);
      expect(find.text('My globe'), findsNothing);
    },
  );

  testWidgets('A single match leads to worldwide totals before Fig', (t) async {
    await openGlobe(t, ['BR', 'br']);
    await tap(t, 'Spin the globe');
    expect(
      find.text('Based on your synced timer brews in 2026'),
      findsOneWidget,
    );
    expect(find.textContaining('Timed brews checked'), findsNothing);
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
