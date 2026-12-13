import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:coffee_timer/models/coffee_beans_model.dart';
import 'package:coffee_timer/models/ui_state/coffee_beans_sort_options.dart';
import 'package:coffee_timer/providers/coffee_beans_provider.dart';
import 'package:coffee_timer/providers/database_provider.dart';
import 'package:coffee_timer/utils/date_utils.dart' as app_date_utils;
import 'package:coffee_timer/widgets/coffee_beans/coffee_bean_card.dart';
import 'package:coffee_timer/widgets/coffee_beans/coffee_bean_grid_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';

import '../unit/controllers/coffee_beans_controller_async_context_test.mocks.dart'
    show MockCoffeeBeansProvider;
import '../unit/widgets/widget_async_context_batch_test.mocks.dart'
    show MockDatabaseProvider;

CoffeeBeansModel _bean({
  String origin = 'Ethiopia',
  String? roastLevel,
  DateTime? roastDate,
}) => CoffeeBeansModel(
  beansUuid: 'bean-1',
  roaster: 'Coffee Collective',
  name: 'Kieni Washed',
  origin: origin,
  roastLevel: roastLevel,
  roastDate: roastDate,
  versionVector: '{}',
);

Future<void> _pumpCard(
  WidgetTester tester,
  Widget child, {
  double width = 360,
  double? height,
}) async {
  final database = MockDatabaseProvider();
  when(
    database.fetchCachedRoasterLogoUrls(any),
  ).thenAnswer((_) async => {'original': null, 'mirror': null});

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<CoffeeBeansProvider>(
          create: (_) => MockCoffeeBeansProvider(),
        ),
        Provider<DatabaseProvider>.value(value: database),
      ],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: Scaffold(
          body: height != null
              ? SizedBox(width: width, height: height, child: child)
              : SizedBox(
                  width: width,
                  child: ListView(children: [child]),
                ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('CoffeeBeanCard roast level', () {
    testWidgets('appends trimmed roastLevel inline to origin with ellipsis', (
      tester,
    ) async {
      await _pumpCard(
        tester,
        CoffeeBeanCard(
          bean: _bean(roastLevel: '  Light  '),
          isEditMode: false,
          onDelete: () {},
        ),
      );

      final text = tester.widget<Text>(find.text('Ethiopia · Light'));
      expect(text.maxLines, 1);
      expect(text.overflow, TextOverflow.ellipsis);
      expect(tester.takeException(), isNull);
    });

    testWidgets('appends roastLevel inline to roast date when sorted by roastDate', (
      tester,
    ) async {
      final roastDate = DateTime(2026, 12, 1);
      final expectedDate = app_date_utils.DateUtils.formatMediumDate(roastDate);
      await _pumpCard(
        tester,
        CoffeeBeanCard(
          bean: _bean(roastLevel: 'Medium', roastDate: roastDate),
          isEditMode: false,
          onDelete: () {},
          sortOption: SortOption.roastDate,
        ),
      );

      expect(
        find.text('Roast Date: $expectedDate · Medium'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('omits separator when roastLevel is null or blank', (
      tester,
    ) async {
      for (final roast in [null, '', '   ']) {
        await _pumpCard(
          tester,
          CoffeeBeanCard(
            bean: _bean(roastLevel: roast),
            isEditMode: false,
            onDelete: () {},
          ),
        );
        expect(find.text('Ethiopia'), findsOneWidget);
        expect(find.textContaining('·'), findsNothing);
      }
    });
  });

  group('CoffeeBeanGridCard roast level', () {
    testWidgets('appends roastLevel inline when sortOption is not roastDate', (
      tester,
    ) async {
      await _pumpCard(
        tester,
        CoffeeBeanGridCard(
          bean: _bean(roastLevel: '  Filter Light '),
          isEditMode: false,
          onDelete: () {},
          sortOption: SortOption.dateAdded,
        ),
        width: 180,
        height: 260,
      );

      final text = tester.widget<Text>(find.text('Ethiopia · Filter Light'));
      expect(text.maxLines, 1);
      expect(text.overflow, TextOverflow.ellipsis);
      expect(tester.takeException(), isNull);
    });

    testWidgets('omits roastLevel when sortOption is roastDate', (
      tester,
    ) async {
      final roastDate = DateTime(2026, 12, 1);
      final expectedDate = app_date_utils.DateUtils.formatMediumDate(roastDate);
      await _pumpCard(
        tester,
        CoffeeBeanGridCard(
          bean: _bean(roastLevel: 'Light', roastDate: roastDate),
          isEditMode: false,
          onDelete: () {},
          sortOption: SortOption.roastDate,
        ),
        width: 180,
        height: 260,
      );

      expect(find.text('Roast Date: $expectedDate'), findsOneWidget);
      expect(find.textContaining('Light'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('omits separator when roastLevel is null or blank', (
      tester,
    ) async {
      for (final roast in [null, '', '   ']) {
        await _pumpCard(
          tester,
          CoffeeBeanGridCard(
            bean: _bean(roastLevel: roast),
            isEditMode: false,
            onDelete: () {},
          ),
          width: 180,
          height: 260,
        );
        expect(find.text('Ethiopia'), findsOneWidget);
        expect(find.textContaining('·'), findsNothing);
      }
    });
  });
}
