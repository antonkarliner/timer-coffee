import 'package:auto_route/auto_route.dart';
import 'package:coffee_timer/app_router.gr.dart';
import 'package:coffee_timer/controllers/coffee_beans_controller.dart';
import 'package:coffee_timer/models/roaster_profile_model.dart';
import 'package:coffee_timer/providers/roasters_provider.dart';
import 'package:coffee_timer/utils/explore_roasters.dart';
import 'package:coffee_timer/widgets/coffee_beans/beans_explore.dart';
import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:coffee_timer/models/bean_recommendation_model.dart';
import 'package:coffee_timer/models/coffee_beans_model.dart';
import 'package:coffee_timer/models/ui_state/coffee_beans_view_state.dart';
import 'package:coffee_timer/providers/coffee_beans_provider.dart';
import 'package:coffee_timer/providers/database_provider.dart';
import 'package:coffee_timer/providers/recommendation_provider.dart';
import 'package:coffee_timer/services/analytics_service.dart';
import 'package:coffee_timer/services/clients/bean_recommendation_client.dart';
import 'package:coffee_timer/theme/design_tokens.dart';
import 'package:coffee_timer/widgets/coffee_beans/coffee_beans_grid_view.dart';
import 'package:coffee_timer/widgets/coffee_beans/for_you_bean_tile.dart';
import 'package:coffee_timer/widgets/for_you_sheet.dart';
import 'package:coffee_timer/widgets/roasters/roaster_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockCoffeeBeansProvider extends Mock implements CoffeeBeansProvider {}

class _FakeDatabaseProvider extends Mock implements DatabaseProvider {
  @override
  Future<Map<String, String?>> fetchCachedRoasterLogoUrls(
    String roasterName,
  ) async => {'original': null, 'mirror': null};
}

class _FakeRecommendationClient implements BeanRecommendationClient {
  _FakeRecommendationClient(this.items);

  List<BeanRecommendation> items;
  final List<String> dismissedIds = [];
  final List<(String, String)> referredClicks = [];
  int deleteMineCount = 0;

  @override
  Future<RecommendationResult?> fetch({String? locale}) async =>
      RecommendationResult(
        hasRecommendations: items.isNotEmpty,
        items: List.unmodifiable(items),
      );

  @override
  Future<BeanRecommendationStatus> generate({
    required String locale,
    String? countryCode,
    bool forceRefresh = false,
  }) async => BeanRecommendationStatus.ok;

  @override
  Future<void> dismiss(String stockId) async {
    dismissedIds.add(stockId);
    items = items.where((e) => e.stockId != stockId).toList(growable: false);
  }

  @override
  Future<void> logReferredClick(String stockId, String surface) async {
    referredClicks.add((stockId, surface));
  }

  @override
  Future<void> deleteMine() async => deleteMineCount++;
}

class _CountingProvider extends RecommendationProvider {
  _CountingProvider({
    required super.client,
    required super.currentUserId,
    required super.countryCodeLookup,
    required super.prefs,
  });

  int ensureLoadedCalls = 0;

  @override
  Future<void> ensureLoaded(String localeCode) {
    ensureLoadedCalls++;
    return super.ensureLoaded(localeCode);
  }
}

class _RecordingStackRouter extends Mock implements StackRouter {
  PageRouteInfo? pushedRoute;

  @override
  Future<T?> push<T extends Object?>(
    PageRouteInfo route, {
    OnNavigationFailure? onFailure,
  }) async {
    pushedRoute = route;
    return null;
  }
}

BeanRecommendation _pick(
  String id, {
  required String name,
  required String roaster,
  String? reason,
  String? mode,
  String? productUrl,
}) => BeanRecommendation(
  stockId: id,
  beanName: name,
  roasterName: roaster,
  roasterSlug: 'slug-$id',
  reason: reason,
  mode: mode,
  productUrl: productUrl,
);

List<CoffeeBeansModel> _ownedBeans(int count) => List.generate(
  count,
  (i) => CoffeeBeansModel(
    beansUuid: 'owned-$i',
    roaster: 'Roaster $i',
    name: 'Owned Bean $i',
    origin: 'Kenya',
    versionVector: '{}',
  ),
);

Future<RecommendationProvider> _readyProvider(
  _FakeRecommendationClient client,
) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final provider = RecommendationProvider(
    client: client,
    currentUserId: () => 'user-1',
    countryCodeLookup: (_) async => 'DE',
    prefs: prefs,
  );
  await provider.ensureLoaded('en');
  return provider;
}

Widget _app({
  required Widget home,
  RecommendationProvider? recommendations,
  TextScaler textScaler = TextScaler.noScaling,
}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<CoffeeBeansProvider>(
        create: (_) => _MockCoffeeBeansProvider(),
      ),
      Provider<DatabaseProvider>(create: (_) => _FakeDatabaseProvider()),
      if (recommendations != null)
        ChangeNotifierProvider<RecommendationProvider>.value(
          value: recommendations,
        ),
    ],
    child: MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: textScaler),
          child: home,
        ),
      ),
    ),
  );
}

class _Directory extends RoastersProvider {
  @override
  Future<ExploreRoasters> loadExplore(int day) async => ExploreRoasters(
    country: 'France',
    candidates: [
      const RoasterProfileModel(
        country: 'France',
        id: '1',
        slug: 'ridge',
        coffeeRoasterId: 1,
        roasterName: 'Ridge',
        isActive: true,
      ),
      for (var i = 0; i < 16; i++)
        RoasterProfileModel(
          id: 'extra-$i',
          slug: 'extra-$i',
          coffeeRoasterId: i + 2,
          roasterName: 'Extra $i',
          country: i.isEven ? 'Italy' : 'France',
          isActive: true,
        ),
    ],
  );
}

void main() {
  Future<_RecordingStackRouter> openExplore(
    WidgetTester tester, {
    RecommendationProvider? recommendations,
    double scale = 1,
  }) async {
    tester.view.physicalSize = const Size(375, 750);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final router = _RecordingStackRouter();
    await tester.pumpWidget(
      StackRouterScope(
        controller: router,
        stateHash: 0,
        child: _app(
          recommendations: recommendations,
          textScaler: TextScaler.linear(scale),
          home: MultiProvider(
            providers: [
              ChangeNotifierProvider(create: (_) => CoffeeBeansController()),
              ChangeNotifierProvider<RoastersProvider>(
                create: (_) => _Directory(),
              ),
            ],
            child: Scaffold(
              body: BeansExplore(active: true, onBagAdded: () {}),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return router;
  }

  for (final scale in [1.0, 1.6]) {
    testWidgets('Explore aligns mixed title lengths at scale $scale', (
      tester,
    ) async {
      final recommendations = await _readyProvider(
        _FakeRecommendationClient([
          const BeanRecommendation(
            stockId: 'a',
            beanName: 'Café Bogota',
            roasterName: 'Dose',
            flavorFamilies: ['chocolate', 'caramel_sweet'],
          ),
          _pick('b', name: 'Coffee beans | Peru Red Caturra', roaster: 'Muwad'),
          _pick('c', name: 'Bogota', roaster: 'Ritual'),
        ]),
      );
      await openExplore(tester, recommendations: recommendations, scale: scale);
      final cards = find.byType(Card);
      expect(cards, findsNWidgets(3));
      final first = tester.getRect(cards.first);
      for (final i in [1, 2]) {
        final next = tester.getRect(cards.at(i));
        expect(next.top, first.top);
        expect(next.bottom, first.bottom);
      }
      expect(
        tester.getTopLeft(find.text('Dose')).dy,
        closeTo(tester.getTopLeft(find.text('Muwad')).dy, 0.01),
      );
      expect(tester.takeException(), isNull);
      if (scale == 1) expect(find.byType(RoasterTile), findsNWidgets(3));
    });
  }

  testWidgets('Explore fills the screen with roasters when picks are empty', (
    tester,
  ) async {
    final recommendations = await _readyProvider(_FakeRecommendationClient([]));
    final router = await openExplore(tester, recommendations: recommendations);
    expect(find.text('Picked for you'), findsNothing);
    final tiles = find.byType(RoasterTile);
    expect(tester.widget<RoasterTile>(tiles.first).roaster.country, 'France');
    expect(tester.getBottomLeft(tiles.last).dy, greaterThanOrEqualTo(750));
    await tester.tap(find.text('Your taste profile'));
    await tester.pumpAndSettle();
    expect(router.pushedRoute, isA<TasteProfileRoute>());
    await recommendations.setOptedOut(true);
    await tester.pumpAndSettle();
    expect(find.text('Your taste profile'), findsNothing);
    expect(tester.getBottomLeft(tiles.last).dy, greaterThanOrEqualTo(750));
  });

  testWidgets('Explore loads picks on its first visit without any flags', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final recommendations = RecommendationProvider(
      client: _FakeRecommendationClient([
        _pick('a', name: 'Kii', roaster: 'Dose'),
      ]),
      currentUserId: () => 'user-1',
      countryCodeLookup: (_) async => 'FR',
      prefs: await SharedPreferences.getInstance(),
    );
    addTearDown(recommendations.dispose);
    expect(recommendations.state, RecommendationState.idle);
    await openExplore(tester, recommendations: recommendations);
    expect(find.text('Picked for you'), findsOneWidget);
    expect(find.text('Kii'), findsOneWidget);
    await recommendations.dismiss('a');
    await tester.pumpAndSettle();
    expect(find.text('Picked for you'), findsNothing);
    expect(
      tester.getBottomLeft(find.byType(RoasterTile).last).dy,
      greaterThanOrEqualTo(750),
    );
  });

  testWidgets('Explore bookmarks a pick and opens an editable bag from Saved', (
    tester,
  ) async {
    final recommendations = await _readyProvider(
      _FakeRecommendationClient([
        const BeanRecommendation(
          stockId: 'id-1',
          beanName: 'Kii AA',
          roasterName: 'Drop Coffee',
          originCountryCodes: ['KE'],
        ),
      ]),
    );
    final router = await openExplore(tester, recommendations: recommendations);
    await tester.tap(find.byTooltip('Save coffee'));
    await tester.pumpAndSettle();
    expect(recommendations.savedCoffees.single.stockId, 'id-1');
    expect(router.pushedRoute, isNull);
    await tester.ensureVisible(find.text('Saved coffees'));
    await tester.tap(find.text('Saved coffees'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add beans'));
    await tester.pumpAndSettle();
    final args = (router.pushedRoute as NewBeansRoute).args!;
    expect(args.initialName, 'Kii AA');
    expect(args.initialRoaster, 'Drop Coffee');
    expect(args.initialOrigin, 'Kenya');
    expect(args.uuid, isNull);
  });

  testWidgets('Explore opens the full directory and the selected profile', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final router = await openExplore(tester);
    await tester.tap(find.text('See all'));
    expect(router.pushedRoute, isA<RoastersRoute>());
    await tester.tap(find.text('Ridge'));
    expect((router.pushedRoute as RoasterProfileRoute).args!.slug, 'ridge');
  });

  testWidgets('See all lets you save and add picks beyond the preview', (
    tester,
  ) async {
    final provider = await _readyProvider(
      _FakeRecommendationClient([
        for (var i = 1; i <= 4; i++)
          _pick('id-$i', name: 'Coffee $i', roaster: 'Roaster $i'),
      ]),
    );
    final router = await openExplore(tester, recommendations: provider);
    expect(find.text('Coffee 4'), findsNothing);
    await tester.tap(find.text('See all').first);
    await tester.pumpAndSettle();
    final sheet = find.byType(ForYouSheetContent);
    final save = find
        .descendant(of: sheet, matching: find.byTooltip('Save coffee'))
        .last;
    await tester.ensureVisible(save);
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(provider.savedCoffees.single.stockId, 'id-4');
    final add = find
        .descendant(of: sheet, matching: find.text('Add beans'))
        .last;
    await tester.ensureVisible(add);
    await tester.pumpAndSettle();
    await tester.tap(add);
    await tester.pumpAndSettle();
    expect((router.pushedRoute as NewBeansRoute).args!.initialName, 'Coffee 4');
  });

  test(
    'bookmarks survive a reload, stay isolated and omit private reasons',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      var owner = 'first';
      RecommendationProvider create() => RecommendationProvider(
        client: _FakeRecommendationClient([]),
        currentUserId: () => owner,
        countryCodeLookup: (_) async => null,
        prefs: prefs,
      );
      final item = _pick(
        'stock',
        name: 'Ethiopia',
        roaster: 'Test',
        reason: 'private',
      );
      final provider = create();
      expect(await provider.toggleSavedCoffee(item), isTrue);
      expect(create().savedCoffees.single.reason, isNull);
      owner = 'second';
      expect(provider.savedCoffees, isEmpty);
      expect(create().savedCoffees, isEmpty);
      owner = 'first';
      expect(await provider.toggleSavedCoffee(item), isTrue);
      expect(create().savedCoffees, isEmpty);
    },
  );

  testWidgets(
    'CoffeeBeansGridView places ForYouBeanCard full-width above owned grid cards',
    (tester) async {
      final beans = _ownedBeans(4);
      final picks = [
        _pick('r1', name: 'Ethiopia Worka', roaster: 'La Cabra'),
        _pick('r2', name: 'Kenya Kii AA', roaster: 'Drop Coffee'),
        _pick('r3', name: 'Pink Bourbon', roaster: 'Manhattan'),
      ];
      CoffeeBeansModel? tappedBean;
      var teaserTapped = false;

      await tester.pumpWidget(
        _app(
          home: Scaffold(
            body: CoffeeBeansGridView(
              beans: beans,
              header: ForYouBeanCard(
                picks: picks,
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.base + AppSpacing.xs,
                ),
                onTap: () => teaserTapped = true,
              ),
              viewState: const CoffeeBeansViewState(viewMode: ViewMode.grid),
              onDelete: (_) {},
              onFavoriteToggle: (_) {},
              onTap: (bean) => tappedBean = bean,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final bannerCard = find.descendant(
        of: find.byType(ForYouBeanCard),
        matching: find.byType(Card),
      );
      final firstBean = find.byKey(ValueKey(beans[0].beansUuid));
      final secondBean = find.byKey(ValueKey(beans[1].beansUuid));
      expect(bannerCard, findsOneWidget);
      expect(firstBean, findsOneWidget);
      expect(secondBean, findsOneWidget);

      final bannerRect = tester.getRect(bannerCard);
      final firstBeanRect = tester.getRect(firstBean);
      final secondBeanRect = tester.getRect(secondBean);

      // Banner sits above Row 1 and spans across both owned grid columns.
      expect(bannerRect.bottom, lessThan(firstBeanRect.top));
      expect(firstBeanRect.top, closeTo(secondBeanRect.top, 0.5));
      expect(bannerRect.width, greaterThan(firstBeanRect.width));

      expect(find.text('Picked for you'), findsOneWidget);
      expect(find.text('Ethiopia Worka'), findsOneWidget);
      expect(find.text('+2 more in stock'), findsOneWidget);

      await tester.tap(bannerCard);
      await tester.pump();
      expect(teaserTapped, isTrue);

      await tester.tap(firstBean);
      await tester.pump();
      expect(tappedBean, same(beans.first));
    },
  );

  testWidgets('ForYouBeanCard shows roaster name when only 1 pick exists', (
    tester,
  ) async {
    final picks = [_pick('r1', name: 'Ethiopia Worka', roaster: 'La Cabra')];

    await tester.pumpWidget(
      _app(
        home: Scaffold(
          body: ForYouBeanCard(picks: picks, onTap: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Picked for you'), findsOneWidget);
    expect(find.text('Ethiopia Worka'), findsOneWidget);
    expect(find.text('La Cabra'), findsOneWidget);
    expect(find.textContaining('more in stock'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ForYouBeanCard does not overflow at 2x text scale on 360dp', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final picks = [
      _pick(
        'r1',
        name: 'Ethiopia Worka Chelbessa Washed Filter Roast',
        roaster: 'La Cabra Coffee Roasters',
      ),
      _pick('r2', name: 'Kenya Kii AA', roaster: 'Drop Coffee'),
    ];

    await tester.pumpWidget(
      _app(
        textScaler: const TextScaler.linear(2.0),
        home: Scaffold(
          body: ListView(
            children: [
              ForYouBeanCard(picks: picks, onTap: () {}),
              ForYouBeanCard(
                picks: picks,
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.base + AppSpacing.xs,
                ),
                onTap: () {},
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'showForYouSheet lists all picks, dismisses live, and auto-closes on last pick',
    (tester) async {
      final client = _FakeRecommendationClient([
        _pick(
          'r1',
          name: 'Ethiopia Worka',
          roaster: 'La Cabra',
          reason: 'Floral washed filter.',
          mode: 'your_roaster',
        ),
        _pick(
          'r2',
          name: 'Kenya Kii AA',
          roaster: 'Drop Coffee',
          reason: 'Juicy red currant.',
        ),
      ]);
      final provider = await _readyProvider(client);
      addTearDown(provider.dispose);

      await tester.pumpWidget(
        _app(
          recommendations: provider,
          home: Scaffold(
            body: Builder(
              builder: (context) => ForYouBeanCard(
                picks: provider.items,
                onTap: () => showForYouSheet(context),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(ForYouBeanCard));
      await tester.pumpAndSettle();

      expect(find.byType(ForYouSheetContent), findsOneWidget);
      expect(find.text('Ethiopia Worka'), findsAtLeastNWidgets(1));
      expect(find.text('Kenya Kii AA'), findsOneWidget);
      expect(find.text('Floral washed filter.'), findsOneWidget);
      expect(find.text('Your taste profile'), findsOneWidget);
      expect(find.text('Turn off'), findsOneWidget);

      // Dismiss pick #1 — pick #2 stays open in the sheet.
      await tester.tap(find.text('Not for me').first);
      await tester.pumpAndSettle();
      expect(client.dismissedIds, ['r1']);
      expect(find.byType(ForYouSheetContent), findsOneWidget);
      expect(find.text('Kenya Kii AA'), findsOneWidget);

      // Dismiss final pick — sheet auto-closes cleanly.
      await tester.tap(find.text('Not for me').first);
      await tester.pumpAndSettle();
      expect(client.dismissedIds, ['r1', 'r2']);
      expect(find.byType(ForYouSheetContent), findsNothing);
    },
  );

  testWidgets(
    'Turn off in ForYouSheet closes sheet, shows Undo snackbar, and Undo restores picks',
    (tester) async {
      final client = _FakeRecommendationClient([
        _pick('r1', name: 'Ethiopia Worka', roaster: 'La Cabra'),
      ]);
      final provider = await _readyProvider(client);
      addTearDown(provider.dispose);

      await tester.pumpWidget(
        _app(
          recommendations: provider,
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showForYouSheet(context),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.byType(ForYouSheetContent), findsOneWidget);

      await tester.tap(find.text('Turn off'));
      await tester.pumpAndSettle();

      expect(find.byType(ForYouSheetContent), findsNothing);
      expect(provider.optedOut, isTrue);
      expect(find.text('Undo'), findsOneWidget);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();

      expect(provider.optedOut, isFalse);
      expect(provider.items, hasLength(1));
    },
  );

  group('ForYouSheet surface attribution & route return', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      AnalyticsService.resetForTesting();
      await AnalyticsService.initialize(await SharedPreferences.getInstance());
      AnalyticsService.sendOverride = (_) async {};
    });
    tearDown(AnalyticsService.resetForTesting);

    List<Map<String, dynamic>> events(String name) => AnalyticsService
        .instance
        .bufferedEventsForTesting
        .where((e) => e['event_name'] == name)
        .toList();

    testWidgets(
      'surface my_beans forwards to logLinkOpened, sheet opened, and row events',
      (tester) async {
        const channel = MethodChannel('plugins.flutter.io/url_launcher');
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (_) async => true);
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

        final client = _FakeRecommendationClient([
          _pick(
            'r1',
            name: 'Ethiopia Worka',
            roaster: 'La Cabra',
            mode: 'your_roaster',
            productUrl: 'https://shop.example.com/r1',
          ),
          _pick(
            'r2',
            name: 'Kenya Kii AA',
            roaster: 'Drop Coffee',
            mode: 'near_you',
          ),
        ]);
        final provider = await _readyProvider(client);
        addTearDown(provider.dispose);

        await tester.pumpWidget(
          _app(
            recommendations: provider,
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () =>
                      showForYouSheet(context, surface: 'my_beans'),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        expect(events('for_you_sheet_opened'), hasLength(1));
        expect(events('for_you_sheet_opened').single['category'], 'beans');
        expect(events('for_you_sheet_opened').single['properties'], {
          'count': 2,
          'modes': 'near_you,your_roaster',
          'surface': 'my_beans',
        });

        await tester.tap(find.text('View at roaster'));
        await tester.pumpAndSettle();

        expect(client.referredClicks, [('r1', 'my_beans')]);
        expect(events('for_you_link_opened').single['properties'], {
          'stock_id': 'r1',
          'position': 0,
          'mode': 'your_roaster',
          'surface': 'my_beans',
        });

        await tester.tap(find.text('Not for me').last);
        await tester.pumpAndSettle();

        expect(events('for_you_dismissed').single['properties'], {
          'stock_id': 'r2',
          'position': 1,
          'mode': 'near_you',
          'surface': 'my_beans',
        });
      },
    );

    testWidgets(
      'opening TasteProfileRoute from sheet calls ensureLoaded upon return',
      (tester) async {
        final client = _FakeRecommendationClient([
          _pick('r1', name: 'Ethiopia Worka', roaster: 'La Cabra'),
        ]);
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final provider = _CountingProvider(
          client: client,
          currentUserId: () => 'user-1',
          countryCodeLookup: (_) async => 'DE',
          prefs: prefs,
        );
        addTearDown(provider.dispose);
        await provider.ensureLoaded('en');
        final callsBefore = provider.ensureLoadedCalls;
        final router = _RecordingStackRouter();

        await tester.pumpWidget(
          StackRouterScope(
            controller: router,
            stateHash: 0,
            child: _app(
              recommendations: provider,
              home: Scaffold(
                body: Builder(
                  builder: (context) => ElevatedButton(
                    onPressed: () =>
                        showForYouSheet(context, surface: 'my_beans'),
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Your taste profile'));
        await tester.pumpAndSettle();

        expect(router.pushedRoute, isA<TasteProfileRoute>());
        expect(provider.ensureLoadedCalls, callsBefore + 1);
      },
    );
  });
}
