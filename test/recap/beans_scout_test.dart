import 'package:auto_route/auto_route.dart';
import 'package:coffee_timer/app_router.gr.dart';
import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:coffee_timer/providers/coffee_beans_provider.dart';
import 'package:coffee_timer/providers/database_provider.dart';
import 'package:coffee_timer/recap/album.dart';
import 'package:coffee_timer/recap/print_face.dart';
import 'package:coffee_timer/screens/coffee_beans_screen.dart';
import 'package:coffee_timer/services/date_time_format_service.dart';
import 'package:coffee_timer/utils/beans_explore_link.dart';
import 'package:coffee_timer/widgets/coffee_beans/beans_explore.dart';
import 'package:coffee_timer/widgets/home_tab_bar.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../unit/widgets/brew_flow_async_context_test.mocks.dart';

class _Router extends RootStackRouter {
  @override
  List<AutoRoute> get routes => [
    AutoRoute(
      path: '/',
      page: PageInfo(
        HomeRoute.name,
        builder: (_) => AutoTabsRouter.tabBar(
          routes: const [
            BrewingMethodsRoute(),
            CoffeeBeansRoute(),
            HubHomeRoute(),
          ],
          builder: (context, child, controller) => Scaffold(
            body: child,
            bottomNavigationBar: HomeTabBar(
              controller: controller,
              onTap: (i) => AutoTabsRouter.of(context).setActiveIndex(i),
            ),
          ),
        ),
      ),
      children: [
        AutoRoute(
          path: '',
          page: PageInfo(
            BrewingMethodsRoute.name,
            builder: (_) => const SizedBox(),
          ),
        ),
        AutoRoute(path: 'beans', page: CoffeeBeansRoute.page),
        AutoRoute(
          path: 'hub',
          page: PageInfo(HubHomeRoute.name, builder: (_) => const SizedBox()),
        ),
      ],
    ),
    AutoRoute(path: '/yearly_stats_story_26', page: RecapRoute.page),
  ];
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test(
    'Explore leaves unopened packs alone and awards The Scout only once',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      Future<bool> visit({bool visible = true}) async =>
          (await Album.discoverScout(db, visible: () => visible)) != null;
      expect(await visit(), isFalse);
      final album = await Album.load(db, 'en');
      await album.collect(keep: true);
      expect(await visit(), isFalse);
      expect((await Album.load(db, 'en')).opened, isFalse);
      await album.collect();
      expect(await visit(visible: false), isFalse);
      final results = await Future.wait([visit(), visit()]);
      expect(results.where((v) => v), hasLength(1));
      expect((await Album.load(db, 'en')).cards[112]?.no, 112);
    },
  );

  Future<void> pumpBeans(
    WidgetTester t,
    AppDatabase db,
    _Router router,
    Locale locale,
  ) async {
    final beans = MockCoffeeBeansProvider();
    when(beans.fetchAllDistinctRoasters()).thenAnswer((_) async => []);
    when(beans.fetchAllDistinctOrigins()).thenAnswer((_) async => []);
    when(beans.fetchAllCoffeeBeans()).thenAnswer((_) async => []);
    when(beans.fetchFilteredCoffeeBeans()).thenAnswer((_) async => []);
    when(
      beans.fetchFilteredCoffeeBeans(isFavorite: true),
    ).thenAnswer((_) async => []);
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MultiProvider(
        providers: [
          Provider.value(value: db),
          ChangeNotifierProvider(create: (_) => DateTimeFormatService()),
          ChangeNotifierProvider(create: (_) => BeansExploreLink()),
          ChangeNotifierProvider<CoffeeBeansProvider>.value(value: beans),
          Provider<DatabaseProvider>.value(value: MockDatabaseProvider()),
        ],
        child: MaterialApp.router(
          routerConfig: router.config(),
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  for (final locale in [const Locale('en'), const Locale('ar')]) {
    testWidgets('My Beans opens inventory on cold and warm tabs ($locale)', (
      t,
    ) async {
      final db = AppDatabase(NativeDatabase.memory());
      final router = _Router();
      addTearDown(db.close);
      addTearDown(router.dispose);
      await pumpBeans(t, db, router, locale);
      final tabs = router.innerRouterOf<TabsRouter>(HomeRoute.name)!;
      Future<void> launch() async {
        await openBeansSection(router, db, BeansSection.inventory);
        await t.pumpAndSettle();
        expect(router.stackData, hasLength(1));
        expect(tabs.current.name, CoffeeBeansRoute.name);
        expect(find.byType(BeansExplore), findsNothing);
        expect(find.byType(TextField), findsOneWidget);
      }

      await launch();
      await launch();
      final loc = AppLocalizations.of(
        t.element(find.byType(CoffeeBeansScreen)),
      )!;
      expect(loc.localeName, locale.languageCode);
      await t.tap(find.text(loc.explore));
      await t.pumpAndSettle();
      expect(find.byType(BeansExplore), findsOneWidget);
      await openBeansSection(
        router,
        db,
        BeansSection.inventory,
        isCurrent: () => false,
      );
      await t.pumpAndSettle();
      expect(find.byType(BeansExplore), findsOneWidget);
      await launch();
      await t.pumpWidget(const SizedBox.shrink());
      await t.pump(Duration.zero);
    });
  }

  for (final feather in [true, false]) {
    testWidgets(
      'Scout appears once on visible Explore (from feather $feather)',
      (t) async {
        final db = AppDatabase(NativeDatabase.memory());
        final router = _Router();
        addTearDown(db.close);
        addTearDown(router.dispose);
        final album = await Album.load(db, 'en');
        await album.collect();
        await pumpBeans(t, db, router, const Locale('en'));
        final tabs = router.innerRouterOf<TabsRouter>(HomeRoute.name)!;
        Future<void> tap(String label) async {
          final finder = find.text(label).last;
          if (finder.hitTestable().evaluate().isEmpty) {
            await t.ensureVisible(finder);
          }
          await t.tap(finder);
          await t.pumpAndSettle();
        }

        final scout = find.byWidgetPredicate(
          (w) => w is PrintFace && w.award.no == 112 && !w.mini,
        );
        if (feather) {
          tabs.setActiveIndex(2);
          await t.pumpAndSettle();
          router.push(RecapRoute(album: true));
          await t.pumpAndSettle();
          expect((await Album.load(db, 'en')).cards.containsKey(112), isFalse);
          await tap('Follow the blue feather');
        } else {
          tabs.setActiveIndex(1);
          await t.pumpAndSettle();
          expect(find.byType(CoffeeBeansScreen), findsOneWidget);
          expect(scout, findsNothing);
          expect((await Album.load(db, 'en')).cards.containsKey(112), isFalse);
          await tap('Explore');
        }
        expect(tabs.activeIndex, 1);
        expect(find.byType(BeansExplore, skipOffstage: false), findsOneWidget);
        expect(scout, findsNothing);
        expect((await Album.load(db, 'en')).cards.containsKey(112), isFalse);
        await tap('Pick up the feather');
        expect(scout, findsOneWidget);
        final saved = (await Album.load(db, 'en')).cards[112]!.encode();
        if (feather) {
          await tap('My album');
          expect(
            find.byWidgetPredicate(
              (w) => w is PrintFace && w.award.no == 112 && w.mini,
            ),
            findsOneWidget,
          );
          await tap('Explore');
          expect(tabs.activeIndex, 1);
          expect(scout, findsNothing);
        } else {
          await tap('Done');
        }
        expect(find.byType(BeansExplore), findsOneWidget);
        await tap('More');
        await tap('Beans');
        expect(find.byType(BeansExplore), findsOneWidget);
        await tap('Beans');
        expect(find.byType(BeansExplore), findsNothing);
        expect(find.byType(TextField), findsOneWidget);
        await tap('Explore');
        expect(scout, findsNothing);
        expect(find.text('Pick up the feather'), findsNothing);
        expect((await Album.load(db, 'en')).cards[112]!.encode(), saved);
        // Let Drift retire the last Explore subscription before closing the DB.
        await t.pumpWidget(const SizedBox.shrink());
        await t.pump(Duration.zero);
      },
    );
  }
}
