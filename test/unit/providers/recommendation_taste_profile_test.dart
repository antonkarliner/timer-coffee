import 'dart:async';

import 'package:coffee_timer/models/bean_recommendation_model.dart';
import 'package:coffee_timer/providers/recommendation_provider.dart';
import 'package:coffee_timer/services/clients/bean_recommendation_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Plan 086 Phase C: taste profile model, and the provider's load / optimistic
/// write / rollback / Never-filter behaviour. Hand-written fake, no Supabase.
class _FakeClient implements BeanRecommendationClient, TasteProfileClient {
  RecommendationResult? fetchResult;
  TasteProfile? profile;
  Completer<TasteProfile?>? profileGate;
  Object? profileError;
  Object? setError;
  Completer<void>? setGate;
  int fetchCount = 0;
  int generateCount = 0;
  int profileFetchCount = 0;
  BeanRecommendationStatus generateStatus = BeanRecommendationStatus.ok;
  final List<(TasteDimension, String, TastePreference?)> setCalls = [];
  final List<BrewStylePreference?> brewStyleCalls = [];
  Future<RecommendationResult?> Function(String? locale)? fetchImpl;
  Future<BeanRecommendationStatus> Function()? generateImpl;

  @override
  Future<RecommendationResult?> fetch({String? locale}) async {
    fetchCount++;
    final impl = fetchImpl;
    if (impl != null) return impl(locale);
    return fetchResult;
  }

  @override
  Future<BeanRecommendationStatus> generate({
    required String locale,
    String? countryCode,
    bool forceRefresh = false,
  }) async {
    generateCount++;
    final impl = generateImpl;
    if (impl != null) return impl();
    return generateStatus;
  }

  @override
  Future<void> dismiss(String stockId) async {}

  @override
  Future<void> logReferredClick(String stockId, String surface) async {}

  @override
  Future<void> deleteMine() async {}

  @override
  Future<TasteProfile?> fetchTasteProfile() async {
    profileFetchCount++;
    final gate = profileGate;
    if (gate != null) return gate.future;
    if (profileError != null) throw profileError!;
    return profile;
  }

  @override
  Future<void> setTastePreference(
    TasteDimension dimension,
    String value,
    TastePreference? preference,
  ) async {
    setCalls.add((dimension, value, preference));
    final error = setError;
    final gate = setGate;
    if (gate != null) await gate.future;
    if (error != null) throw error;
    profile = profile?.withPreference(dimension, value, preference);
  }

  @override
  Future<void> setBrewStylePreference(BrewStylePreference? preference) async {
    brewStyleCalls.add(preference);
    final error = setError;
    final gate = setGate;
    if (gate != null) await gate.future;
    if (error != null) throw error;
    profile = profile?.withBrewStylePreference(preference);
  }
}

Map<String, Object?> _profileJson({
  List<Object?> preferences = const [],
  Object? brewStyleInferred,
  Object? brewStylePreference,
}) => {
  'origin': [
    {'value': 'KE', 'share': 0.2857},
    {'value': 'ET', 'share': 0.4286},
    {'value': 'co', 'share': 0.2857},
  ],
  'process': [
    {'value': 'washed', 'share': 0.5714},
    {'value': 'natural', 'share': '0.4286'},
  ],
  'roast': [
    {'value': 'light', 'share': 1},
  ],
  'flavor': [],
  'bean_count': 7,
  'brew_count': 12,
  'enough_history': true,
  'preferences': preferences,
  'brew_style_inferred': ?brewStyleInferred,
  'brew_style_preference': ?brewStylePreference,
};

BeanRecommendation _item(
  String id, {
  List<String> origins = const [],
  String? process,
  String? roast,
  List<String> flavors = const [],
}) => BeanRecommendation(
  stockId: id,
  beanName: 'Bean $id',
  roasterName: 'Roaster',
  originCountryCodes: origins,
  processFamily: process,
  roastLevel: roast,
  flavorFamilies: flavors,
);

void main() {
  group('TasteProfile.fromJson', () {
    test('parses distributions sorted by share, counts and preferences', () {
      final p = TasteProfile.fromJson(
        _profileJson(
          preferences: [
            {'dimension': 'origin', 'value': 'et', 'preference': 'never'},
            {'dimension': 'process', 'value': 'Natural', 'preference': 'less'},
          ],
        ),
      )!;
      expect(p.sharesFor(TasteDimension.origin).map((s) => s.value), [
        'ET',
        'KE',
        'CO',
      ]);
      expect(p.sharesFor(TasteDimension.process)[1].share, 0.4286);
      expect(p.sharesFor(TasteDimension.roast).single.share, 1.0);
      expect(p.sharesFor(TasteDimension.flavor), isEmpty);
      expect(p.beanCount, 7);
      expect(p.brewCount, 12);
      expect(p.enoughHistory, isTrue);
      expect(
        p.preferenceFor(TasteDimension.origin, 'et'),
        TastePreference.never,
      );
      expect(
        p.preferenceFor(TasteDimension.process, 'natural'),
        TastePreference.less,
      );
      expect(p.neverValues(TasteDimension.origin), {'ET'});
    });

    test('returns null for non-objects and skips malformed entries', () {
      expect(TasteProfile.fromJson(null), isNull);
      expect(TasteProfile.fromJson('nope'), isNull);
      final p = TasteProfile.fromJson({
        'origin': [
          'x',
          {'value': '', 'share': 0.5},
          {'value': 'BR'},
          {'value': 'BR', 'share': 0.5},
        ],
        'process': 'not a list',
        'bean_count': '3',
        'enough_history': 'yes',
        'preferences': [
          {'dimension': 'smell', 'value': 'x', 'preference': 'more'},
          {'dimension': 'roast', 'value': 'dark', 'preference': 'love'},
          {'dimension': 'roast', 'value': 'dark', 'preference': 'never'},
        ],
      })!;
      expect(p.sharesFor(TasteDimension.origin).single.value, 'BR');
      expect(p.sharesFor(TasteDimension.process), isEmpty);
      expect(p.beanCount, 0);
      expect(p.enoughHistory, isFalse);
      expect(p.preferences, hasLength(1));
    });

    test('withPreference sets, replaces and clears one entry', () {
      final base = TasteProfile.fromJson(_profileJson())!;
      final more = base.withPreference(
        TasteDimension.origin,
        'rw',
        TastePreference.more,
      );
      expect(
        more.preferenceFor(TasteDimension.origin, 'RW'),
        TastePreference.more,
      );
      final never = more.withPreference(
        TasteDimension.origin,
        'RW',
        TastePreference.never,
      );
      expect(never.preferences, hasLength(1));
      expect(
        never.preferenceFor(TasteDimension.origin, 'RW'),
        TastePreference.never,
      );
      final cleared = never.withPreference(TasteDimension.origin, 'RW', null);
      expect(cleared.preferences, isEmpty);
      expect(base.preferences, isEmpty, reason: 'original untouched');
    });

    test('parses brew_style_inferred and brew_style_preference defensively', () {
      final p = TasteProfile.fromJson(
        _profileJson(
          brewStyleInferred: 'filter',
          brewStylePreference: 'espresso',
        ),
      )!;
      expect(p.brewStyleInferred, BrewStylePreference.filter);
      expect(p.brewStylePreference, BrewStylePreference.espresso);

      final unknown = TasteProfile.fromJson(
        _profileJson(brewStyleInferred: 'omni', brewStylePreference: 123),
      )!;
      expect(unknown.brewStyleInferred, isNull);
      expect(unknown.brewStylePreference, isNull);

      final updated = p.withBrewStylePreference(BrewStylePreference.both);
      expect(updated.brewStylePreference, BrewStylePreference.both);
      expect(updated.brewStyleInferred, BrewStylePreference.filter);

      final reset = updated.withBrewStylePreference(null);
      expect(reset.brewStylePreference, isNull);
      expect(reset.brewStyleInferred, BrewStylePreference.filter);

      // withPreference preserves brewStyle fields.
      final withDim = p.withPreference(
        TasteDimension.origin,
        'ET',
        TastePreference.more,
      );
      expect(withDim.brewStyleInferred, BrewStylePreference.filter);
      expect(withDim.brewStylePreference, BrewStylePreference.espresso);
    });
  });

  group('RecommendationProvider taste profile', () {
    late SharedPreferences prefs;
    late _FakeClient client;
    late RecommendationProvider provider;
    String? userId;
    var notifications = 0;

    Future<void> settle() async {
      for (var i = 0; i < 25; i++) {
        await Future<void>.delayed(Duration.zero);
      }
    }

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      userId = 'user-1';
      notifications = 0;
      client = _FakeClient()..profile = TasteProfile.fromJson(_profileJson());
      provider = RecommendationProvider(
        client: client,
        currentUserId: () => userId,
        countryCodeLookup: (_) async => 'DE',
        prefs: prefs,
      )..addListener(() => notifications++);
    });

    tearDown(() => provider.dispose());

    Future<void> loadPicks(List<BeanRecommendation> items) async {
      client.fetchResult = RecommendationResult(
        hasRecommendations: true,
        items: items,
      );
      await provider.ensureLoaded('en');
      await settle();
      expect(provider.state, RecommendationState.ready);
    }

    test(
      'uses the main client as taste client when it implements it',
      () async {
        await provider.loadTasteProfile();
        expect(provider.tasteProfileState, TasteProfileLoadState.ready);
        expect(provider.tasteProfile!.beanCount, 7);
        expect(client.profileFetchCount, 1);
      },
    );

    test('concurrent loads share one request', () async {
      await Future.wait([
        provider.loadTasteProfile(),
        provider.loadTasteProfile(),
      ]);
      expect(client.profileFetchCount, 1);
    });

    test('load error and null answer become error state', () async {
      client.profileError = Exception('offline');
      await provider.loadTasteProfile();
      expect(provider.tasteProfileState, TasteProfileLoadState.error);
      expect(provider.tasteProfile, isNull);

      client
        ..profileError = null
        ..profile = null;
      await provider.loadTasteProfile();
      expect(provider.tasteProfileState, TasteProfileLoadState.error);
    });

    test('no user means error without a request', () async {
      userId = null;
      await provider.loadTasteProfile();
      expect(provider.tasteProfileState, TasteProfileLoadState.error);
      expect(client.profileFetchCount, 0);
    });

    test('a different user does not see the previous profile', () async {
      await provider.loadTasteProfile();
      userId = 'user-2';
      expect(provider.tasteProfile, isNull);
      expect(provider.tasteProfileState, TasteProfileLoadState.idle);
    });

    for (final switchAccount in [false, true]) {
      final change = switchAccount ? 'account switch' : 'opt-out and Undo';

      Future<void> changeSession() async {
        if (switchAccount) {
          userId = 'user-2';
        } else {
          await provider.setOptedOut(true, deferServerDelete: true);
          await provider.setOptedOut(false);
        }
      }

      test(
        'an old read cannot replace or detach a new read after $change',
        () async {
          final old = client.profileGate = Completer<TasteProfile?>();
          final first = provider.loadTasteProfile();
          await changeSession();
          final fresh = client.profileGate = Completer<TasteProfile?>();
          final second = provider.loadTasteProfile();
          expect(client.profileFetchCount, 2);

          old.complete(client.profile);
          await first;
          expect(provider.tasteProfile, isNull);
          expect(provider.tasteProfileState, TasteProfileLoadState.loading);
          final joined = provider.loadTasteProfile();
          expect(client.profileFetchCount, 2);
          fresh.complete(const TasteProfile(beanCount: 2));
          await Future.wait([second, joined]);
          expect(provider.tasteProfile!.beanCount, 2);
        },
      );

      test('old edits cannot affect a new profile after $change', () async {
        await provider.loadTasteProfile();
        final gate = client.setGate = Completer<void>();
        final style = provider.setBrewStylePreference(
          BrewStylePreference.filter,
        );
        final origin = provider.setTastePreference(
          TasteDimension.origin,
          'KE',
          TastePreference.never,
        );
        final queuedStyle = provider.setBrewStylePreference(
          BrewStylePreference.both,
        );
        final queuedOrigin = provider.setTastePreference(
          TasteDimension.origin,
          'KE',
          TastePreference.more,
        );
        await changeSession();
        await provider.loadTasteProfile();
        await loadPicks([
          _item('fresh', origins: ['KE']),
        ]);
        gate.complete();
        await Future.wait([style, origin]);
        expect(await queuedStyle, TastePreferenceWriteResult.failed);
        expect(await queuedOrigin, TastePreferenceWriteResult.failed);
        expect(client.brewStyleCalls, [BrewStylePreference.filter]);
        expect(client.setCalls, hasLength(1));

        expect(provider.tasteProfile!.brewStylePreference, isNull);
        expect(provider.tasteProfile!.preferences, isEmpty);
        expect(provider.items.single.stockId, 'fresh');
        await provider.ensureLoaded('en');
        expect(client.fetchCount, 1);
      });
    }

    for (final secondReadyFirst in [false, true]) {
      final order = secondReadyFirst ? 'first' : 'last';
      test(
        'brew style commits in tap order with Filter ready $order',
        () async {
          await provider.loadTasteProfile();
          final first = client.setGate = Completer<void>();
          final espresso = provider.setBrewStylePreference(
            BrewStylePreference.espresso,
          );
          final second = client.setGate = Completer<void>();
          final filter = provider.setBrewStylePreference(
            BrewStylePreference.filter,
          );

          if (secondReadyFirst) second.complete();
          await settle();
          expect(client.brewStyleCalls, [BrewStylePreference.espresso]);
          expect(
            provider.tasteProfile!.brewStylePreference,
            BrewStylePreference.filter,
          );
          first.complete();
          await espresso;
          expect(
            provider.tasteProfile!.brewStylePreference,
            BrewStylePreference.filter,
          );
          if (!secondReadyFirst) second.complete();
          await filter;
          expect(client.brewStyleCalls, [
            BrewStylePreference.espresso,
            BrewStylePreference.filter,
          ]);
          expect(
            client.profile!.brewStylePreference,
            BrewStylePreference.filter,
          );

          // A later failure must roll back to Filter too.
          client.setError = Exception('offline');
          await provider.setBrewStylePreference(null);
          expect(
            provider.tasteProfile!.brewStylePreference,
            BrewStylePreference.filter,
          );
          await provider.loadTasteProfile();
          expect(
            provider.tasteProfile!.brewStylePreference,
            BrewStylePreference.filter,
          );
        },
      );
    }

    for (final failMore in [false, true]) {
      final outcome = failMore ? 'fails' : 'succeeds';
      test(
        'Never then More honors the confirmed choice when More $outcome',
        () async {
          await provider.loadTasteProfile();
          await loadPicks([
            _item('ke', origins: ['KE']),
          ]);
          final gate = client.setGate = Completer<void>();
          final first = provider.setTastePreference(
            TasteDimension.origin,
            'ke',
            TastePreference.never,
          );
          client.setGate = null;
          if (failMore) client.setError = Exception('offline');
          final second = provider.setTastePreference(
            TasteDimension.origin,
            'KE',
            TastePreference.more,
          );
          expect(client.setCalls, hasLength(1));
          gate.complete();
          expect(await first, TastePreferenceWriteResult.ok);
          expect(
            await second,
            failMore
                ? TastePreferenceWriteResult.failed
                : TastePreferenceWriteResult.ok,
          );
          final expected = failMore
              ? TastePreference.never
              : TastePreference.more;
          expect(
            provider.tasteProfile!.preferenceFor(TasteDimension.origin, 'KE'),
            expected,
          );
          expect(provider.items, hasLength(failMore ? 0 : 1));
          await provider.loadTasteProfile();
          expect(
            provider.tasteProfile!.preferenceFor(TasteDimension.origin, 'KE'),
            expected,
          );
        },
      );
    }

    test('independent edits only exclude confirmed Never matches', () async {
      await provider.loadTasteProfile();
      await loadPicks([
        _item('ke', origins: ['KE']),
        _item('et', origins: ['ET']),
      ]);
      final gate = client.setGate = Completer<void>();
      client.setError = Exception('offline');
      final first = provider.setTastePreference(
        TasteDimension.origin,
        'KE',
        TastePreference.never,
      );
      client
        ..setGate = null
        ..setError = null;
      final second = provider.setTastePreference(
        TasteDimension.origin,
        'ET',
        TastePreference.never,
      );
      expect(client.setCalls, hasLength(2));
      expect(await second, TastePreferenceWriteResult.ok);
      gate.complete();
      expect(await first, TastePreferenceWriteResult.failed);
      expect(provider.items.single.stockId, 'ke');
    });

    for (final readFirst in [false, true]) {
      final stage = readFirst ? 'pending' : 'saved';
      test('a stale reload cannot undo a $stage edit', () async {
        await provider.loadTasteProfile();
        final snapshot = client.profile;
        final read = client.profileGate = Completer<TasteProfile?>();
        final reload = provider.loadTasteProfile();
        final gate = client.setGate = Completer<void>();
        final edit = provider.setBrewStylePreference(
          BrewStylePreference.filter,
        );
        if (!readFirst) {
          gate.complete();
          await edit;
        }
        read.complete(snapshot);
        await reload;
        expect(provider.tasteProfileState, TasteProfileLoadState.ready);
        expect(
          provider.tasteProfile!.brewStylePreference,
          BrewStylePreference.filter,
        );
        if (readFirst) {
          await provider.loadTasteProfile();
          expect(client.profileFetchCount, 2);
          gate.complete();
          await edit;
        }
        client.setError = Exception('offline');
        await provider.setBrewStylePreference(null);
        expect(
          provider.tasteProfile!.brewStylePreference,
          BrewStylePreference.filter,
        );
      });
    }

    test('write shows at once and normalises the value', () async {
      await provider.loadTasteProfile();
      client.setGate = Completer<void>();
      final write = provider.setTastePreference(
        TasteDimension.origin,
        ' rw ',
        TastePreference.more,
      );
      expect(
        provider.tasteProfile!.preferenceFor(TasteDimension.origin, 'RW'),
        TastePreference.more,
        reason: 'optimistic before the server answers',
      );
      client.setGate!.complete();
      expect(await write, TastePreferenceWriteResult.ok);
      expect(client.setCalls.single, (
        TasteDimension.origin,
        'RW',
        TastePreference.more,
      ));
    });

    test('setting the current value again makes no request', () async {
      client.profile = TasteProfile.fromJson(
        _profileJson(
          preferences: [
            {'dimension': 'roast', 'value': 'dark', 'preference': 'never'},
          ],
        ),
      );
      await provider.loadTasteProfile();
      final r = await provider.setTastePreference(
        TasteDimension.roast,
        'dark',
        TastePreference.never,
      );
      expect(r, TastePreferenceWriteResult.ok);
      expect(client.setCalls, isEmpty);
    });

    test('failure rolls back to the previous preference', () async {
      client.profile = TasteProfile.fromJson(
        _profileJson(
          preferences: [
            {'dimension': 'process', 'value': 'natural', 'preference': 'less'},
          ],
        ),
      );
      await provider.loadTasteProfile();
      client.setError = Exception('500');
      final r = await provider.setTastePreference(
        TasteDimension.process,
        'natural',
        TastePreference.never,
      );
      expect(r, TastePreferenceWriteResult.failed);
      expect(
        provider.tasteProfile!.preferenceFor(TasteDimension.process, 'natural'),
        TastePreference.less,
      );
    });

    test('a failed clear restores the cleared preference', () async {
      client.profile = TasteProfile.fromJson(
        _profileJson(
          preferences: [
            {'dimension': 'origin', 'value': 'ET', 'preference': 'more'},
          ],
        ),
      );
      await provider.loadTasteProfile();
      client.setError = Exception('offline');
      await provider.setTastePreference(TasteDimension.origin, 'ET', null);
      expect(
        provider.tasteProfile!.preferenceFor(TasteDimension.origin, 'ET'),
        TastePreference.more,
      );
    });

    test('the 60-row cap reports limitReached and rolls back', () async {
      await provider.loadTasteProfile();
      client.setError = const TastePreferenceLimitException();
      final r = await provider.setTastePreference(
        TasteDimension.flavor,
        'berry',
        TastePreference.more,
      );
      expect(r, TastePreferenceWriteResult.limitReached);
      expect(provider.tasteProfile!.preferences, isEmpty);
    });

    test('an older failed write does not undo a newer one', () async {
      await provider.loadTasteProfile();
      client.setGate = Completer<void>();
      client.setError = Exception('first fails');
      final first = provider.setTastePreference(
        TasteDimension.origin,
        'KE',
        TastePreference.more,
      );
      final second = provider.setTastePreference(
        TasteDimension.origin,
        'KE',
        TastePreference.never,
      );
      client.setGate!.complete();
      await first;
      await second;
      // Both failed: the display returns to what the server holds (nothing),
      // not to the first write's optimistic More.
      expect(
        provider.tasteProfile!.preferenceFor(TasteDimension.origin, 'KE'),
        isNull,
      );
    });

    test(
      'a failed write does not cancel a newer queued choice',
      () async {
        await provider.loadTasteProfile();
        final gate1 = Completer<void>();
        client.setGate = gate1;
        client.setError = Exception('first fails');
        final first = provider.setTastePreference(
          TasteDimension.origin,
          'KE',
          TastePreference.more,
        );
        client
          ..setGate = null
          ..setError = null;
        final second = provider.setTastePreference(
          TasteDimension.origin,
          'KE',
          TastePreference.never,
        );
        expect(client.setCalls, hasLength(1));
        gate1.complete();
        expect(await first, TastePreferenceWriteResult.failed);
        expect(await second, TastePreferenceWriteResult.ok);
        expect(
          provider.tasteProfile!.preferenceFor(TasteDimension.origin, 'KE'),
          TastePreference.never,
        );
      },
    );

    test('a write before the profile loaded fails without a request', () async {
      final r = await provider.setTastePreference(
        TasteDimension.origin,
        'KE',
        TastePreference.more,
      );
      expect(r, TastePreferenceWriteResult.failed);
      expect(client.setCalls, isEmpty);
    });

    test('a successful Never drops matching picks like the server', () async {
      await loadPicks([
        _item('et-only', origins: ['ET']),
        _item('blend', origins: ['ET', 'CO']),
        _item('natural', origins: ['CO'], process: 'natural'),
        _item('berry', origins: ['KE'], flavors: ['citrus', 'berry']),
        _item('keep', origins: ['KE'], process: 'washed', roast: 'light'),
      ]);
      await provider.loadTasteProfile();

      await provider.setTastePreference(
        TasteDimension.origin,
        'et',
        TastePreference.never,
      );
      expect(provider.items.map((i) => i.stockId), [
        'blend',
        'natural',
        'berry',
        'keep',
      ], reason: 'a blend with one allowed origin stays');

      await provider.setTastePreference(
        TasteDimension.process,
        'natural',
        TastePreference.never,
      );
      await provider.setTastePreference(
        TasteDimension.flavor,
        'berry',
        TastePreference.never,
      );
      expect(provider.items.map((i) => i.stockId), ['blend', 'keep']);
      expect(provider.state, RecommendationState.ready);
    });

    test(
      'Never on every pick hides the card; More and Less drop nothing',
      () async {
        await loadPicks([_item('a', roast: 'dark'), _item('b', roast: 'dark')]);
        await provider.loadTasteProfile();

        await provider.setTastePreference(
          TasteDimension.roast,
          'dark',
          TastePreference.less,
        );
        expect(provider.items, hasLength(2));

        await provider.setTastePreference(
          TasteDimension.roast,
          'dark',
          TastePreference.never,
        );
        expect(provider.items, isEmpty);
        expect(provider.state, RecommendationState.hidden);
      },
    );

    test('a failed Never keeps the picks', () async {
      await loadPicks([
        _item('a', origins: ['ET']),
      ]);
      await provider.loadTasteProfile();
      client.setError = Exception('offline');
      await provider.setTastePreference(
        TasteDimension.origin,
        'ET',
        TastePreference.never,
      );
      expect(provider.items, hasLength(1));
    });

    test('opting out drops the loaded taste profile', () async {
      client.profile = TasteProfile.fromJson(
        _profileJson(
          preferences: [
            {'dimension': 'origin', 'value': 'KE', 'preference': 'more'},
          ],
        ),
      );
      await provider.loadTasteProfile();
      expect(provider.tasteProfile, isNotNull);

      await provider.setOptedOut(true);
      expect(
        provider.tasteProfile,
        isNull,
        reason: 'the server deleted the adjustments with the picks',
      );
      expect(provider.tasteProfileState, TasteProfileLoadState.idle);

      await provider.loadTasteProfile();
      expect(client.profileFetchCount, 1);
      expect(
        await provider.setBrewStylePreference(BrewStylePreference.filter),
        TastePreferenceWriteResult.failed,
      );
      expect(
        await provider.setTastePreference(
          TasteDimension.origin,
          'KE',
          TastePreference.never,
        ),
        TastePreferenceWriteResult.failed,
      );
      expect(client.brewStyleCalls, isEmpty);
      expect(client.setCalls, isEmpty);

      // Re-enabling and reopening the screen loads fresh, with nothing stale.
      client.profile = TasteProfile.fromJson(_profileJson());
      await provider.setOptedOut(false);
      await provider.loadTasteProfile();
      expect(provider.tasteProfile!.preferences, isEmpty);
    });

    test('notifies on load and on each optimistic change', () async {
      await provider.loadTasteProfile();
      final before = notifications;
      await provider.setTastePreference(
        TasteDimension.origin,
        'CO',
        TastePreference.more,
      );
      expect(notifications, greaterThan(before));
    });

    for (final (label, preference) in [
      ('More', TastePreference.more),
      ('Less', TastePreference.less),
      ('Never', TastePreference.never),
      ('clear', null),
    ]) {
      test(
        'successful $label invalidates _decided and clears 6h throttle without forceRefresh',
        () async {
          var now = DateTime(2026, 11, 16, 12);
          final prodClient = _FakeClient()
            ..profile = TasteProfile.fromJson(
              _profileJson(
                preferences: preference == null
                    ? [
                        {
                          'dimension': 'origin',
                          'value': 'CO',
                          'preference': 'more',
                        },
                      ]
                    : const [],
              ),
            );
          final prodProvider = RecommendationProvider(
            client: prodClient,
            currentUserId: () => userId,
            countryCodeLookup: (_) async => 'DE',
            prefs: prefs,
            clock: () => now,
          );
          addTearDown(prodProvider.dispose);

          // Simulate a recent generate stamp (within the 6h client throttle,
          // past the 1h server floor).
          await prefs.setInt(
            'bean_recs_last_generate_user-1',
            now.subtract(const Duration(hours: 2)).millisecondsSinceEpoch,
          );
          prodClient.fetchResult = RecommendationResult(
            hasRecommendations: true,
            items: [_item('old', origins: ['KE'])],
          );
          await prodProvider.ensureLoaded('en');
          await prodProvider.loadTasteProfile();
          expect(prodClient.fetchCount, 1);

          final statesDuringReload = <RecommendationState>[];
          prodProvider.addListener(
            () => statesDuringReload.add(prodProvider.state),
          );

          final writeResult = await prodProvider.setTastePreference(
            TasteDimension.origin,
            'CO',
            preference,
          );
          expect(writeResult, TastePreferenceWriteResult.ok);
          expect(
            prefs.getInt('bean_recs_last_generate_user-1'),
            isNull,
            reason: '6h client throttle must be cleared on taste edit',
          );

          final fetchGate = Completer<RecommendationResult?>();
          prodClient.fetchImpl = (_) {
            if (prodClient.fetchCount == 2) return fetchGate.future;
            return Future.value(
              RecommendationResult(
                hasRecommendations: true,
                items: [_item('rebuilt', origins: ['ET'])],
              ),
            );
          };

          final reload = prodProvider.ensureLoaded('en');
          await settle();
          // Existing items stay visible while re-checking get_my_recommendations.
          expect(prodProvider.state, RecommendationState.ready);
          expect(statesDuringReload, isNot(contains(RecommendationState.loading)));

          fetchGate.complete(
            RecommendationResult(
              hasRecommendations: true,
              stale: true,
              items: [_item('old', origins: ['KE'])],
            ),
          );
          await reload;
          await settle();

          expect(prodClient.generateCount, 1);
          expect(prodProvider.items.single.stockId, 'rebuilt');
        },
      );
    }

    test('failed setTastePreference keeps _decided and 6h throttle intact', () async {
      final now = DateTime(2026, 11, 16, 12);
      final prodClient = _FakeClient()
        ..profile = TasteProfile.fromJson(_profileJson())
        ..fetchResult = RecommendationResult(
          hasRecommendations: true,
          items: [_item('old', origins: ['KE'])],
        );
      final prodProvider = RecommendationProvider(
        client: prodClient,
        currentUserId: () => userId,
        countryCodeLookup: (_) async => 'DE',
        prefs: prefs,
        clock: () => now,
      );
      addTearDown(prodProvider.dispose);

      await prefs.setInt(
        'bean_recs_last_generate_user-1',
        now.millisecondsSinceEpoch,
      );
      await prodProvider.ensureLoaded('en');
      await prodProvider.loadTasteProfile();
      prodClient.setError = Exception('500');

      final result = await prodProvider.setTastePreference(
        TasteDimension.origin,
        'CO',
        TastePreference.more,
      );
      expect(result, TastePreferenceWriteResult.failed);
      expect(
        prefs.getInt('bean_recs_last_generate_user-1'),
        now.millisecondsSinceEpoch,
      );

      await prodProvider.ensureLoaded('en');
      expect(
        prodClient.fetchCount,
        1,
        reason: 'failed write must not invalidate _decided',
      );
    });

    test('Never exhausting all picks recovers after 1h floor without looping',
        () async {
      var now = DateTime(2026, 11, 16, 12);
      final prodClient = _FakeClient()
        ..profile = TasteProfile.fromJson(_profileJson())
        ..fetchResult = RecommendationResult(
          hasRecommendations: true,
          items: [_item('et', origins: ['ET'])],
        );
      final prodProvider = RecommendationProvider(
        client: prodClient,
        currentUserId: () => userId,
        countryCodeLookup: (_) async => 'DE',
        prefs: prefs,
        clock: () => now,
      );
      addTearDown(prodProvider.dispose);

      await prodProvider.ensureLoaded('en');
      await prodProvider.loadTasteProfile();

      await prodProvider.setTastePreference(
        TasteDimension.origin,
        'ET',
        TastePreference.never,
      );
      expect(prodProvider.items, isEmpty);
      expect(prodProvider.state, RecommendationState.hidden);

      // Server is within 1h floor (cached: true returning still-stale data).
      prodClient.fetchImpl = (_) async => RecommendationResult(
        hasRecommendations: true,
        stale: true,
        items: [_item('et', origins: ['ET'])],
      );
      await prodProvider.ensureLoaded('en');
      await settle();
      expect(prodProvider.state, RecommendationState.hidden);
      expect(prodProvider.items, isEmpty);
      expect(prodClient.generateCount, 1);

      // Within the 1h floor: no loop on repeated ensureLoaded.
      now = now.add(const Duration(minutes: 30));
      await prodProvider.ensureLoaded('en');
      await settle();
      expect(prodClient.generateCount, 1);

      // Past the 1h floor in the same session: regenerates and shows new pick.
      now = now.add(const Duration(minutes: 35));
      prodClient.fetchImpl = (_) async => prodClient.fetchCount <= 4
          ? RecommendationResult(hasRecommendations: true, stale: true)
          : RecommendationResult(
              hasRecommendations: true,
              items: [_item('kenya', origins: ['KE'])],
            );
      await prodProvider.ensureLoaded('en');
      await settle();

      expect(prodClient.generateCount, 2);
      expect(prodProvider.state, RecommendationState.ready);
      expect(prodProvider.items.single.stockId, 'kenya');
    });

    test('setBrewStylePreference updates optimistically, rolls back on error, '
        'and invalidates recommendation cache on success', () async {
      final now = DateTime(2026, 11, 16, 12);
      final prodClient = _FakeClient()
        ..profile = TasteProfile.fromJson(
          _profileJson(brewStyleInferred: 'filter'),
        )
        ..fetchResult = RecommendationResult(
          hasRecommendations: true,
          items: [_item('old', origins: ['KE'])],
        );
      final prodProvider = RecommendationProvider(
        client: prodClient,
        currentUserId: () => userId,
        countryCodeLookup: (_) async => 'DE',
        prefs: prefs,
        clock: () => now,
      );
      addTearDown(prodProvider.dispose);

      await prefs.setInt(
        'bean_recs_last_generate_user-1',
        now.millisecondsSinceEpoch,
      );
      await prodProvider.ensureLoaded('en');
      await prodProvider.loadTasteProfile();

      // No-op when unchanged.
      expect(
        await prodProvider.setBrewStylePreference(null),
        TastePreferenceWriteResult.ok,
      );
      expect(prodClient.brewStyleCalls, isEmpty);

      // Optimistic update before server responds, then confirmed + invalidated.
      prodClient.setGate = Completer<void>();
      final write = prodProvider.setBrewStylePreference(
        BrewStylePreference.espresso,
      );
      expect(
        prodProvider.tasteProfile!.brewStylePreference,
        BrewStylePreference.espresso,
      );
      prodClient.setGate!.complete();
      expect(await write, TastePreferenceWriteResult.ok);
      expect(prodClient.brewStyleCalls, [BrewStylePreference.espresso]);
      expect(prefs.getInt('bean_recs_last_generate_user-1'), isNull);

      // Failure rolls back to last confirmed (espresso).
      prodClient
        ..setGate = null
        ..setError = Exception('500');
      expect(
        await prodProvider.setBrewStylePreference(null),
        TastePreferenceWriteResult.failed,
      );
      expect(
        prodProvider.tasteProfile!.brewStylePreference,
        BrewStylePreference.espresso,
      );

      // Successful reset to Auto (null).
      prodClient.setError = null;
      expect(
        await prodProvider.setBrewStylePreference(null),
        TastePreferenceWriteResult.ok,
      );
      expect(prodProvider.tasteProfile!.brewStylePreference, isNull);
      expect(prodClient.brewStyleCalls.last, isNull);
    });

    test(
      'cold-start unlock: saving >= 2 More preferences after '
      'insufficient_history clears cached status/throttle and generates picks',
      () async {
        final now = DateTime(2026, 11, 16, 12);
        final prodClient = _FakeClient()
          ..profile = TasteProfile.fromJson({
            ..._profileJson(),
            'bean_count': 0,
            'brew_count': 0,
            'enough_history': false,
          })
          ..fetchResult = const RecommendationResult(hasRecommendations: false)
          ..generateStatus = BeanRecommendationStatus.insufficientHistory;
        final prodProvider = RecommendationProvider(
          client: prodClient,
          currentUserId: () => userId,
          countryCodeLookup: (_) async => 'DE',
          prefs: prefs,
          clock: () => now,
        );
        addTearDown(prodProvider.dispose);

        // Initial load hits insufficient_history and sets 6h throttle.
        await prodProvider.ensureLoaded('en');
        expect(prodProvider.state, RecommendationState.hidden);
        expect(prodProvider.unavailableStatus, 'insufficient_history');
        expect(prodClient.generateCount, 1);
        expect(prefs.getInt('bean_recs_last_generate_user-1'), isNotNull);

        // Repeated ensureLoaded before edits stays cached (no extra fetch).
        await prodProvider.ensureLoaded('en');
        expect(prodClient.fetchCount, 1);

        // User opens taste profile and saves 2 More preferences.
        await prodProvider.loadTasteProfile();
        expect(
          await prodProvider.setTastePreference(
            TasteDimension.origin,
            'ET',
            TastePreference.more,
          ),
          TastePreferenceWriteResult.ok,
        );
        expect(
          await prodProvider.setTastePreference(
            TasteDimension.process,
            'washed',
            TastePreference.more,
          ),
          TastePreferenceWriteResult.ok,
        );
        expect(prodProvider.unavailableStatus, isNull);
        expect(prefs.getInt('bean_recs_last_generate_user-1'), isNull);

        // Backend now unlocks recommendations on generate + refetch.
        prodClient.generateStatus = BeanRecommendationStatus.ok;
        prodClient.fetchImpl = (_) async => prodClient.generateCount < 2
            ? const RecommendationResult(hasRecommendations: false)
            : RecommendationResult(
                hasRecommendations: true,
                items: [_item('unlocked', origins: ['ET'])],
              );

        await prodProvider.ensureLoaded('en');
        await settle();

        expect(prodClient.generateCount, 2);
        expect(prodProvider.state, RecommendationState.ready);
        expect(prodProvider.unavailableStatus, isNull);
        expect(prodProvider.items.single.stockId, 'unlocked');
      },
    );

    test(
      'taste edit during an in-flight insufficient_history load prevents '
      'stale throttle/decision from blocking the follow-up load',
      () async {
        final now = DateTime(2026, 11, 16, 12);
        final generateGate = Completer<BeanRecommendationStatus>();
        final prodClient = _FakeClient()
          ..profile = TasteProfile.fromJson(_profileJson())
          ..fetchResult = const RecommendationResult(hasRecommendations: false)
          ..generateImpl = () => generateGate.future;
        final prodProvider = RecommendationProvider(
          client: prodClient,
          currentUserId: () => userId,
          countryCodeLookup: (_) async => 'DE',
          prefs: prefs,
          clock: () => now,
        );
        addTearDown(prodProvider.dispose);

        await prodProvider.loadTasteProfile();
        final initialLoad = prodProvider.ensureLoaded('en');
        await settle();
        expect(prodClient.generateCount, 1);

        // Taste edit succeeds while initial generate is still in flight.
        expect(
          await prodProvider.setTastePreference(
            TasteDimension.origin,
            'ET',
            TastePreference.more,
          ),
          TastePreferenceWriteResult.ok,
        );

        // Old load finishes with insufficient_history.
        generateGate.complete(BeanRecommendationStatus.insufficientHistory);
        await initialLoad;
        expect(prefs.getInt('bean_recs_last_generate_user-1'), isNull);

        // Follow-up ensureLoaded runs fresh instead of staying locked.
        prodClient
          ..generateImpl = null
          ..generateStatus = BeanRecommendationStatus.ok
          ..fetchImpl = (_) async => prodClient.generateCount < 2
              ? const RecommendationResult(hasRecommendations: false)
              : RecommendationResult(
                  hasRecommendations: true,
                  items: [_item('fresh-pick')],
                );

        await prodProvider.ensureLoaded('en');
        await settle();

        expect(prodClient.generateCount, 2);
        expect(prodProvider.state, RecommendationState.ready);
        expect(prodProvider.items.single.stockId, 'fresh-pick');
      },
    );
  });
}
