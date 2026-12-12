import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:coffee_timer/models/bean_recommendation_model.dart';
import 'package:coffee_timer/models/coffee_beans_model.dart';
import 'package:coffee_timer/models/ui_state/coffee_beans_view_state.dart';
import 'package:coffee_timer/providers/coffee_beans_provider.dart';
import 'package:coffee_timer/providers/database_provider.dart';
import 'package:coffee_timer/providers/recommendation_provider.dart';
import 'package:coffee_timer/services/clients/bean_recommendation_client.dart';
import 'package:coffee_timer/theme/design_tokens.dart';
import 'package:coffee_timer/widgets/coffee_beans/coffee_beans_grid_view.dart';
import 'package:coffee_timer/widgets/coffee_beans/for_you_bean_tile.dart';
import 'package:coffee_timer/widgets/for_you_sheet.dart';
import 'package:flutter/material.dart';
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
  Future<void> logReferredClick(String stockId, String surface) async {}

  @override
  Future<void> deleteMine() async => deleteMineCount++;
}

BeanRecommendation _pick(
  String id, {
  required String name,
  required String roaster,
  String? reason,
  String? mode,
}) => BeanRecommendation(
  stockId: id,
  beanName: name,
  roasterName: roaster,
  roasterSlug: 'slug-$id',
  reason: reason,
  mode: mode,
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
    featureFlagEnabled: () => true,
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

void main() {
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
}
