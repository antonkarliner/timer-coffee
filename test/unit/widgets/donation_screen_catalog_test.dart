import 'dart:async';

import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:coffee_timer/screens/donation_screen.dart';
import 'package:coffee_timer/widgets/base_buttons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_platform_interface/in_app_purchase_platform_interface.dart';

class _CatalogStore extends InAppPurchasePlatform {
  static const allPrices = <String, String>{
    'support_aeropress_monthly': r'$2.99',
    'support_pourover_monthly': r'$4.99',
    'support_carafe_monthly': r'$9.99',
    'tip_small_coffee': r'$1.99',
    'tip_medium_coffee': r'$3.99',
    'tip_large_coffee': r'$5.99',
  };
  final prices = {...allPrices};
  bool offline = false;
  IAPError? error;
  Future<ProductDetailsResponse>? delayedResponse;

  @override
  Stream<List<PurchaseDetails>> get purchaseStream => const Stream.empty();

  @override
  Future<ProductDetailsResponse> queryProductDetails(Set<String> ids) async {
    if (offline) throw StateError('Offline');
    if (delayedResponse case final response?) return response;
    return ProductDetailsResponse(
      error: error,
      productDetails: [
        for (final id in ids.where(prices.containsKey))
          ProductDetails(
            id: id,
            title: 'Storefront title',
            description: '',
            price: prices[id]!,
            rawPrice: 0,
            currencyCode: 'USD',
          ),
      ],
      notFoundIDs: ids.where((id) => !prices.containsKey(id)).toList(),
    );
  }
}

void main() {
  final ios = TargetPlatformVariant.only(TargetPlatform.iOS);

  _CatalogStore installStore() {
    // Initialize the facade after the iOS test variant takes effect.
    InAppPurchase.instance;
    final original = InAppPurchasePlatform.instance;
    addTearDown(() => InAppPurchasePlatform.instance = original);
    final store = _CatalogStore();
    InAppPurchasePlatform.instance = store;
    return store;
  }

  Future<AppLocalizations> open(WidgetTester tester, [Locale? locale]) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: DonationScreen(),
      ),
    );
    await tester.pumpAndSettle();
    return AppLocalizations.of(tester.element(find.byType(DonationScreen)))!;
  }

  Future<void> tap(WidgetTester tester, String label) async {
    final button = find.text(label);
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'a tier never inherits a different product’s iOS accessibility node',
    (tester) async {
      installStore();
      final l10n = await open(tester);
      Set<int> nodesFor(String prefix) => {
        for (final id in _CatalogStore.allPrices.keys.where(
          (id) => id.startsWith(prefix),
        ))
          tester
              .getSemantics(find.bySemanticsIdentifier('productButton_$id'))
              .id,
      };

      final monthly = nodesFor('support_');
      expect(monthly, hasLength(3));
      await tap(tester, l10n.oneTimeCoffee);
      final tips = nodesFor('tip_');
      expect(tips, hasLength(3));
      expect(tips.intersection(monthly), isEmpty);
      await tap(tester, l10n.monthlySupport);
      expect(nodesFor('support_').intersection(tips), isEmpty);
    },
    variant: ios,
  );

  testWidgets('a partial monthly catalog can recover without a false outage', (
    tester,
  ) async {
    final store = installStore();
    store.prices.remove('support_pourover_monthly');
    final l10n = await open(tester);
    expect(find.text(l10n.supportStoreUnavailable), findsNothing);
    expect(find.text(l10n.supportStorePartial), findsOneWidget);
    expect(find.byType(AppElevatedButton), findsNWidgets(2));
    expect(find.text(l10n.monthlySupportPourOver), findsNothing);
    for (final button in tester.widgetList<AppElevatedButton>(
      find.byType(AppElevatedButton),
    )) {
      expect(button.onPressed, isNotNull);
    }

    store.offline = true;
    await tap(tester, l10n.retry);
    expect(find.byType(AppElevatedButton), findsNWidgets(2));
    expect(find.text(l10n.supportStoreUnavailable), findsNothing);

    store.offline = false;
    store.prices['support_pourover_monthly'] = r'$4.99';
    await tap(tester, l10n.retry);
    expect(find.text(l10n.supportStorePartial), findsNothing);
    expect(find.text(l10n.retry), findsNothing);
    expect(
      tester
          .widgetList<AppElevatedButton>(find.byType(AppElevatedButton))
          .map((button) => '${button.label} · ${button.detail}'),
      [
        r'AeroPress Supporter · $2.99/month',
        r'Pour-over Supporter · $4.99/month',
        r'Chemex Supporter · $9.99/month',
      ],
    );
  }, variant: ios);

  testWidgets('a returned error cannot erase previously loaded tiers', (
    tester,
  ) async {
    final store = installStore();
    store.prices.remove('support_carafe_monthly');
    final l10n = await open(tester);

    store.prices.clear();
    store.error = IAPError(source: 'storekit', code: 'offline', message: '');
    await tap(tester, l10n.retry);
    expect(find.text(l10n.supportStoreUnavailable), findsNothing);
    expect(find.text(l10n.supportStorePartial), findsOneWidget);
    expect(find.text(l10n.monthlySupportAeropress), findsOneWidget);
    expect(find.text(l10n.monthlySupportPourOver), findsOneWidget);
    for (final button in tester.widgetList<AppElevatedButton>(
      find.byType(AppElevatedButton),
    )) {
      expect(button.onPressed, isNotNull);
    }

    // A partial error response may still supply a refreshed price.
    store.prices['support_aeropress_monthly'] = r'$3.49';
    await tap(tester, l10n.retry);
    expect(find.text(l10n.monthlySupportPrice(r'$3.49')), findsOneWidget);
    expect(find.text(l10n.monthlySupportPourOver), findsOneWidget);

    store.error = null;
    await tap(tester, l10n.retry);
    expect(find.text(l10n.monthlySupportPourOver), findsNothing);
    expect(find.byType(AppElevatedButton), findsOneWidget);
  }, variant: ios);

  testWidgets('a timed-out retry keeps tiers and ignores a late response', (
    tester,
  ) async {
    final store = installStore();
    store.prices.remove('support_carafe_monthly');
    final l10n = await open(tester);
    final stalled = Completer<ProductDetailsResponse>();
    store.delayedResponse = stalled.future;
    await tester.ensureVisible(find.text(l10n.retry));
    await tester.tap(find.text(l10n.retry));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byType(AppElevatedButton), findsNWidgets(2));
    expect(find.text(l10n.retry), findsNothing);

    await tester.pump(const Duration(seconds: 10));
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byType(AppElevatedButton), findsNWidgets(2));
    expect(find.text(l10n.supportStorePartial), findsOneWidget);
    store.delayedResponse = null;
    store.prices.addAll(_CatalogStore.allPrices);
    await tap(tester, l10n.retry);
    expect(find.byType(AppElevatedButton), findsNWidgets(3));

    stalled.complete(
      ProductDetailsResponse(
        productDetails: [],
        notFoundIDs: _CatalogStore.allPrices.keys.toList(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AppElevatedButton), findsNWidgets(3));
    expect(find.text(l10n.retry), findsNothing);
  }, variant: ios);

  testWidgets('empty and partial states follow the selected tab', (
    tester,
  ) async {
    final store = installStore();
    store.prices
      ..clear()
      ..['tip_small_coffee'] = r'$1.99';
    final l10n = await open(tester, const Locale('fr'));
    expect(find.bySemanticsLabel('${l10n.tipsmall} · \$1.99'), findsOneWidget);
    expect(find.text(l10n.supportStorePartial), findsOneWidget);
    expect(find.text(l10n.supportStoreUnavailable), findsNothing);
    expect(find.text(l10n.retry), findsOneWidget);

    await tap(tester, l10n.monthlySupport);
    expect(find.byType(AppElevatedButton), findsNothing);
    expect(find.text(l10n.supportStorePartial), findsNothing);
    expect(find.text(l10n.supportStoreUnavailable), findsOneWidget);
    expect(find.text(l10n.retry), findsOneWidget);

    store.prices.addAll(_CatalogStore.allPrices);
    await tap(tester, l10n.retry);
    expect(find.text(l10n.supportStoreUnavailable), findsNothing);
    expect(find.text(l10n.retry), findsNothing);
    await tap(tester, l10n.oneTimeCoffee);
    expect(find.byType(AppElevatedButton), findsNWidgets(3));
    expect(find.text(l10n.supportStorePartial), findsNothing);
    expect(find.text(l10n.retry), findsNothing);
  }, variant: ios);

  testWidgets(
    'tier names follow app language while prices stay with the store',
    (tester) async {
      final store = installStore();
      store.prices['support_aeropress_monthly'] = r'US$3.49';
      store.prices.remove('tip_large_coffee');
      for (final locale in AppLocalizations.supportedLocales) {
        final l10n = await open(tester, locale);
        expect(find.text('Storefront title'), findsNothing);
        expect(find.text(l10n.supportStoreUnavailable), findsNothing);
        expect(find.text(l10n.supportStorePartial), findsNothing);
        expect(find.text(l10n.retry), findsNothing);
        for (final (name, price) in [
          (l10n.monthlySupportAeropress, r'US$3.49'),
          (l10n.monthlySupportPourOver, r'$4.99'),
          (l10n.monthlySupportChemex, r'$9.99'),
        ]) {
          expect(
            find.bySemanticsLabel('$name · ${l10n.monthlySupportPrice(price)}'),
            findsOneWidget,
            reason: locale.toString(),
          );
        }
      }
    },
    variant: ios,
  );
}
