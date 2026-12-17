import 'dart:ui' show Tristate;

import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:coffee_timer/providers/recipe_collection_provider.dart';
import 'package:coffee_timer/providers/recipe_provider.dart';
import 'package:coffee_timer/services/analytics_service.dart';
import 'package:coffee_timer/services/collection_new_badge_service.dart';
import 'package:coffee_timer/services/collections_preferences_service.dart';
import 'package:coffee_timer/widgets/collections_carousel.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/test_database.dart';
import 'settings_section_forwarding_test.mocks.dart' show MockRecipeProvider;

void main() {
  late SharedPreferences store;
  late CollectionNewBadgeService badges;
  late final header = find.bySemanticsIdentifier('collectionsHeader');
  final hide = find.byTooltip('Hide collections');

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    store = await SharedPreferences.getInstance();
    await AnalyticsService.initialize(store);
    badges = CollectionNewBadgeService();
    addTearDown(badges.dispose);
  });
  tearDown(AnalyticsService.resetForTesting);

  Future<CollectionsPreferencesService> loadPreferences() async {
    final prefs = CollectionsPreferencesService();
    addTearDown(prefs.dispose);
    expect(prefs.collapsed, isTrue);
    await prefs.init();
    return prefs;
  }

  Future<void> pumpCollections(WidgetTester tester) async {
    final prefs = await loadPreferences();
    final db = openTestDatabase();
    addTearDown(db.close);
    for (final id in ['First', 'Second', 'Draft']) {
      await db.recipeCollectionsDao.upsertCollection(
        RecipeCollectionsCompanion.insert(
          id: id,
          emoji: '☕',
          isPublished: Value(id != 'Draft'),
        ),
      );
    }
    await db
        .into(db.recipeCollectionLocalizations)
        .insert(
          RecipeCollectionLocalizationsCompanion.insert(
            collectionId: 'First',
            locale: 'en',
            name: 'First',
            description: const Value(
              'Bigger brews of about half a litre and up, for guests, a long breakfast, or a pot to share.',
            ),
          ),
        );
    final recipes = MockRecipeProvider();
    when(recipes.currentLocale).thenReturn(const Locale('en'));
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<RecipeProvider>.value(value: recipes),
          ChangeNotifierProvider<CollectionsPreferencesService>.value(
            value: prefs,
          ),
          ChangeNotifierProvider<CollectionNewBadgeService>.value(
            value: badges,
          ),
          ChangeNotifierProvider(
            create: (_) => RecipeCollectionProvider(db, badges),
          ),
        ],
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: Locale('en'),
          home: Scaffold(body: CollectionsCarousel()),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('starts folded and remembers both choices', (tester) async {
    await pumpCollections(tester);
    final section = find.byType(CollectionsCarousel);
    final foldedHeight = tester.getSize(section).height;
    expect(find.text('Collections'), findsOneWidget);
    expect(
      tester.getSemantics(header).flagsCollection.isExpanded,
      Tristate.isFalse,
    );
    expect(find.byType(PageView), findsNothing);
    expect(hide, findsNothing);

    await tester.tap(header);
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(header).flagsCollection.isExpanded,
      Tristate.isTrue,
    );
    expect(tester.getSize(section).height, foldedHeight + 124);
    expect(find.text('First'), findsOneWidget);
    expect(hide, findsOneWidget);
    expect((await loadPreferences()).collapsed, isFalse);

    await tester.tap(header);
    await tester.pumpAndSettle();
    expect(tester.getSize(section).height, foldedHeight);
    expect(hide, findsNothing);
    expect(store.getBool('collections_section_collapsed'), isTrue);
  });

  testWidgets('large text fits the expanded cards on narrow screens', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await store.setBool('collections_section_collapsed', false);
    await pumpCollections(tester);
    final description = find.textContaining('Bigger brews');
    expect(tester.widget<Text>(description).maxLines, inInclusiveRange(1, 2));
    expect(tester.getSize(find.byType(PageView)).height, 124);
  });

  testWidgets('saved expansion and confirmed dismissal survive reload', (
    tester,
  ) async {
    await store.setBool('collections_section_collapsed', false);
    await pumpCollections(tester);
    await tester.tap(hide);
    await tester.pumpAndSettle();
    expect(find.text('Hide collections?'), findsOneWidget);
    expect(store.getBool('collections_section_dismissed'), isNull);
    await tester.tap(find.text('Hide'));
    await tester.pumpAndSettle();
    expect(header, findsNothing);
    expect(find.byType(PageView), findsNothing);
    final restored = await loadPreferences();
    expect(restored.dismissed, isTrue);
    expect(restored.collapsed, isFalse);
  });

  testWidgets(
    'new recipes flag the folded row until all published updates are viewed',
    (tester) async {
      await pumpCollections(tester);
      String headerLabel() => tester.getSemantics(header).label;
      expect(headerLabel(), isNot(contains('New recipes')));

      await badges.reconcile({
        'First': {'1'},
        'Second': {'2'},
        'Draft': {'3'},
      });
      await tester.pumpAndSettle();
      expect(headerLabel(), contains('New recipes'));
      expect(find.byType(PageView), findsNothing);

      await tester.tap(header);
      await tester.pumpAndSettle();
      expect(headerLabel(), isNot(contains('New recipes')));
      expect(
        find.bySemanticsLabel(RegExp('First, New recipes')),
        findsOneWidget,
      );
      await tester.tap(header);
      await tester.pumpAndSettle();
      await badges.markViewed('First');
      await tester.pump();
      expect(headerLabel(), contains('New recipes'));
      await badges.markViewed('Second');
      await tester.pump();
      expect(badges.hasNew('Draft'), isTrue);
      expect(headerLabel(), isNot(contains('New recipes')));
    },
  );
}
