import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:coffee_timer/app_router.gr.dart';
import 'package:coffee_timer/services/analytics_service.dart';
import 'package:coffee_timer/services/support_entry_point.dart';
import 'package:coffee_timer/services/supporter_status_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:coffee_timer/providers/theme_provider.dart';
import 'package:coffee_timer/widgets/support_payment_dialog.dart';
import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:coffee_timer/purchase_manager.dart';
import 'package:coffee_timer/screens/donation_screen.dart';
import 'package:coffee_timer/widgets/base_buttons.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_platform_interface/in_app_purchase_platform_interface.dart';

import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import '../../helpers/fake_purchase_store.dart';

class _TestLauncher extends UrlLauncherPlatform {
  @override
  Null get linkDelegate => null;

  final opened = <(String, PreferredLaunchMode)>[];
  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    opened.add((url, options.mode));
    return true;
  }
}

class _TestStore extends InAppPurchasePlatform {
  final available = <String, String>{
    'support_aeropress_monthly': '€3.49',
    'support_pourover_monthly': '€5.99',
    'support_carafe_monthly': '€9.99',
    'tip_small_coffee': '€1.99',
  };
  final consumables = <String>[];
  final subscriptions = <String>[];
  var restores = 0;

  static final updates = StreamController<List<PurchaseDetails>>.broadcast(
    sync: true,
  );

  @override
  Stream<List<PurchaseDetails>> get purchaseStream => updates.stream;

  @override
  Future<ProductDetailsResponse> queryProductDetails(Set<String> ids) async =>
      ProductDetailsResponse(
        productDetails: [
          for (final id in ids.where(available.containsKey))
            ProductDetails(
              id: id,
              title: id,
              description: '',
              price: available[id]!,
              rawPrice: 0,
              currencyCode: 'EUR',
            ),
        ],
        notFoundIDs: ids.where((id) => !available.containsKey(id)).toList(),
      );

  @override
  Future<bool> buyNonConsumable({required PurchaseParam purchaseParam}) async {
    subscriptions.add(purchaseParam.productDetails.id);
    return true;
  }

  @override
  Future<bool> buyConsumable({
    required PurchaseParam purchaseParam,
    bool autoConsume = true,
  }) async {
    consumables.add(purchaseParam.productDetails.id);
    return true;
  }

  @override
  Future<void> restorePurchases({String? applicationUserName}) async {
    restores++;
  }
}

void main() {
  late _TestStore store;

  setUpAll(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    InAppPurchase.instance;
    InAppPurchasePlatform.instance = _TestStore();
    PurchaseManager();
    debugDefaultTargetPlatformOverride = null;
  });
  tearDownAll(() => _TestStore.updates.close());

  Future<void> openScreen(WidgetTester tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    // Let the facade register its native implementation before installing the fake.
    InAppPurchase.instance;
    store = _TestStore();
    InAppPurchasePlatform.instance = store;
    final key = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: key,
        builder: (_, child) =>
            SupportPaymentPresenter(navigatorKey: key, child: child!),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: DonationScreen(),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('each support placement carries through to its screen view', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await tester.runAsync(() async {
      await AnalyticsService.initialize(await SharedPreferences.getInstance());
    });
    InAppPurchase.instance;
    InAppPurchasePlatform.instance = _TestStore();
    addTearDown(AnalyticsService.resetForTesting);
    final router = RootStackRouter.build(
      routes: [
        NamedRouteDef(
          name: 'Start',
          path: '/',
          builder: (_, _) => const Scaffold(),
        ),
        AutoRoute(page: DonationRoute.page, path: '/donate'),
      ],
    );
    await tester.pumpWidget(
      MaterialApp.router(
        routerConfig: router.config(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
      ),
    );
    await tester.pumpAndSettle();
    for (final placement in SupportEntryPoint.values) {
      placement.open(router);
      await tester.pumpAndSettle();
      final events = AnalyticsService.instance.bufferedEventsForTesting;
      for (final name in ['donation_entry_tapped', 'donation_screen_viewed']) {
        expect(
          events.where(
            (e) =>
                e['event_name'] == name &&
                e['properties']['entry_point'] == placement.id,
          ),
          hasLength(1),
        );
      }
      router.pop();
      await tester.pumpAndSettle();
    }
    router.pushPath('/donate');
    await tester.pumpAndSettle();
    final lastView = AnalyticsService.instance.bufferedEventsForTesting
        .lastWhere((e) => e['event_name'] == 'donation_screen_viewed');
    expect(lastView['properties']['entry_point'], 'direct');
    await tester.pumpWidget(const SizedBox());
    router.dispose();
  });

  testWidgets('support dialogs render and dismiss in both app themes', (
    tester,
  ) async {
    final themes = ThemeProvider(ThemeMode.light);
    for (final theme in [themes.lightTheme, themes.darkTheme]) {
      for (final success in [true, false]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => SupportPaymentDialog(success: success),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        expect(
          find.text(
            success
                ? 'Thank you for your support!'
                : 'Couldn’t complete your payment',
          ),
          findsOneWidget,
        );
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
      }
    }
  });

  testWidgets('opens legal pages in app and billing links externally', (
    tester,
  ) async {
    final original = UrlLauncherPlatform.instance;
    final launcher = _TestLauncher();
    UrlLauncherPlatform.instance = launcher;
    try {
      await openScreen(tester);
      Future<void> tapLabel(String label) async {
        final finder = find.text(label);
        await tester.ensureVisible(finder);
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      await tapLabel('Terms of use');
      await tapLabel('Privacy policy');
      await tester.tap(find.byTooltip('Show menu'));
      await tester.pumpAndSettle();
      await tapLabel('Manage subscription');
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: DonationScreen(),
        ),
      );
      await tester.pumpAndSettle();
      await tapLabel('Monthly support');
      await tapLabel('One-time coffee');
      expect(launcher.opened, [
        (
          'https://www.apple.com/legal/internet-services/itunes/dev/stdeula/',
          PreferredLaunchMode.inAppBrowserView,
        ),
        (
          'https://www.timer.coffee/app-privacy/',
          PreferredLaunchMode.inAppBrowserView,
        ),
        (
          'https://apps.apple.com/account/subscriptions',
          PreferredLaunchMode.externalApplication,
        ),
        (
          'https://www.buymeacoffee.com/timercoffee/membership',
          PreferredLaunchMode.externalApplication,
        ),
        (
          'https://www.buymeacoffee.com/timercoffee',
          PreferredLaunchMode.externalApplication,
        ),
      ]);
    } finally {
      UrlLauncherPlatform.instance = original;
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('offers store-localized monthly prices and repeatable coffees', (
    tester,
  ) async {
    try {
      await openScreen(tester);
      final monthly = find.bySemanticsLabel(
        'support_aeropress_monthly · €3.49/month',
      );
      expect(monthly, findsOneWidget);
      await tester.tap(monthly);
      await tester.pumpAndSettle();
      expect(store.subscriptions, ['support_aeropress_monthly']);
      expect(store.consumables, isEmpty);
      _TestStore.updates.add([
        transaction('support_aeropress_monthly', PurchaseStatus.canceled),
      ]);
      await tester.pumpAndSettle();
      await tester.tap(find.text('One-time coffee'));
      await tester.pumpAndSettle();
      final coffee = find.bySemanticsLabel('Buy a small coffee · €1.99');
      await tester.tap(coffee);
      await tester.pumpAndSettle();
      expect(store.consumables, ['tip_small_coffee']);
      _TestStore.updates.add([
        transaction('tip_small_coffee', PurchaseStatus.canceled),
      ]);
      await tester.pumpAndSettle();
      expect(monthly, findsNothing);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.text('Restore purchases'), findsNothing);
      await tester.tap(find.byTooltip('Show menu'));
      await tester.pumpAndSettle();
      expect(find.text('Home'), findsNothing);
      expect(find.text('Manage subscription'), findsOneWidget);
      final restore = find.text('Restore purchases');
      await tester.ensureVisible(restore);
      await tester.tap(restore);
      await tester.pumpAndSettle();
      expect(store.restores, 1);
      expect(find.text('Purchase history restored.'), findsNothing);
      _TestStore.updates.add([
        transaction('support_aeropress_monthly', PurchaseStatus.restored),
      ]);
      await tester.pumpAndSettle();
      expect(find.text('Purchase history restored.'), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('Android support returns to the previous screen using Back', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: Text('Previous screen')),
          routes: {'/donate': (_) => DonationScreen()},
          initialRoute: '/donate',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Home'), findsNothing);
      expect(find.text('Monthly support'), findsOneWidget);
      expect(find.text('One-time coffee'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Previous screen'), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets(
    'shows the localized note and heading in every supported locale',
    (tester) async {
      for (final locale in AppLocalizations.supportedLocales) {
        await tester.pumpWidget(
          MaterialApp(
            locale: locale,
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            home: DonationScreen(),
          ),
        );
        await tester.pumpAndSettle();
        final strings = AppLocalizations.of(
          tester.element(find.byType(DonationScreen)),
        )!;
        expect(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.text(strings.supportdevtnx),
          ),
          findsOneWidget,
        );
        expect(find.text(strings.supportdevmsg), findsOneWidget);
        expect(strings.supportdevmsg.split('\n\n'), hasLength(3));
      }
    },
  );

  testWidgets('wraps the complete price below the tier when space is tight', (
    tester,
  ) async {
    for (final scenario in [
      (width: 395.0, price: '249.00 RUB/month', stacked: true),
      (width: 610.0, price: r'$2.99/month', stacked: false),
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: scenario.width,
              child: AppElevatedButton(
                label: 'Aeropress Supporter',
                detail: scenario.price,
                icon: Icons.coffee,
                onPressed: () {},
              ),
            ),
          ),
        ),
      );
      final title = tester.getRect(find.text('Aeropress Supporter'));
      final price = tester.getRect(find.text(scenario.price));
      expect(
        price.top >= title.bottom,
        scenario.stacked,
        reason: "$title $price",
      );
      expect(price.height, closeTo(title.height, 1));
    }
  });

  testWidgets(
    'monthly disclosure sits between the product buttons and the legal links',
    (tester) async {
      try {
        await openScreen(tester);
        final l10n = AppLocalizations.of(
          tester.element(find.byType(DonationScreen)),
        )!;
        final disclosure = find.text(l10n.monthlySupportDisclosure);
        expect(disclosure, findsOneWidget);
        final disclosureTop = tester.getTopLeft(disclosure).dy;
        final termsTop = tester.getTopLeft(find.text(l10n.termsOfUse)).dy;

        final buttons = find.byType(AppElevatedButton);
        final buttonCount = tester.widgetList(buttons).length;
        expect(
          buttonCount,
          PurchaseManager.monthlyProducts.length,
          reason: 'every monthly product button is loaded',
        );
        for (var i = 0; i < buttonCount; i++) {
          expect(
            disclosureTop,
            greaterThan(tester.getBottomLeft(buttons.at(i)).dy),
            reason: 'disclosure must sit below product button $i',
          );
        }
        expect(
          disclosureTop,
          lessThan(termsTop),
          reason: 'disclosure must sit above the Terms link',
        );

        await tester.tap(find.text('One-time coffee'));
        await tester.pumpAndSettle();
        expect(disclosure, findsNothing);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  testWidgets(
    'one purchased tip event yields one delivery and one donation_completed',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.runAsync(() async {
        await AnalyticsService.initialize(
          await SharedPreferences.getInstance(),
        );
      });
      try {
        await openScreen(tester);
        await tester.tap(find.text('One-time coffee'));
        await tester.pumpAndSettle();
        await tester.tap(find.bySemanticsLabel('Buy a small coffee · €1.99'));
        await tester.pumpAndSettle();
        _TestStore.updates.add([
          PurchaseDetails(
            productID: 'tip_small_coffee',
            verificationData: PurchaseVerificationData(
              localVerificationData: '',
              serverVerificationData: '',
              source: 'test',
            ),
            transactionDate: null,
            status: PurchaseStatus.purchased,
          ),
        ]);
        await tester.pump();
        await tester.pump();

        expect(find.byType(SupportPaymentDialog), findsOneWidget);
        final events = AnalyticsService.instance.bufferedEventsForTesting;
        expect(
          events.where((event) => event['event_name'] == 'donation_completed'),
          hasLength(1),
        );

        // The store stream is subscribed before the fake widget clock starts.
        // Drain the real event queue for its fire-and-forget preferences write.
        await tester.runAsync(() async {
          await Future<void>.delayed(Duration.zero);
          final prefs = await SharedPreferences.getInstance();
          expect(prefs.getBool(SupporterStatusService.hasSupportedKey), isTrue);
        });

        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
        expect(find.byType(SupportPaymentDialog), findsNothing);
      } finally {
        debugDefaultTargetPlatformOverride = null;
        addTearDown(AnalyticsService.resetForTesting);
      }
    },
  );

  for (final status in [
    PurchaseStatus.purchased,
    PurchaseStatus.error,
    PurchaseStatus.canceled,
  ]) {
    testWidgets(
      'a late ${status.name} survives leaving Support with its original placement',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        await tester.runAsync(() async {
          await AnalyticsService.initialize(
            await SharedPreferences.getInstance(),
          );
        });
        addTearDown(AnalyticsService.resetForTesting);
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        InAppPurchasePlatform.instance = store = _TestStore();
        final router = RootStackRouter.build(
          routes: [
            NamedRouteDef(
              name: 'Start',
              path: '/',
              builder: (_, _) => const Scaffold(body: Text('Previous screen')),
            ),
            AutoRoute(page: DonationRoute.page, path: '/donate'),
          ],
        );
        try {
          await tester.pumpWidget(
            MaterialApp.router(
              routerConfig: router.config(),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              builder: (_, child) => SupportPaymentPresenter(
                navigatorKey: router.navigatorKey,
                child: child!,
              ),
            ),
          );
          await tester.pumpAndSettle();
          SupportEntryPoint.finish.open(router);
          await tester.pumpAndSettle();
          final monthly = find.bySemanticsLabel(
            'support_aeropress_monthly · €3.49/month',
          );
          await tester.tap(monthly);
          await tester.tap(monthly);
          await tester.pumpAndSettle();
          expect(store.subscriptions, ['support_aeropress_monthly']);
          expect(find.text('Waiting for the App Store…'), findsOneWidget);
          _TestStore.updates.add([
            transaction('support_aeropress_monthly', PurchaseStatus.pending),
          ]);
          await tester.pumpAndSettle();
          router.pop();
          await tester.pumpAndSettle();
          expect(find.byType(DonationScreen), findsNothing);
          SupportEntryPoint.hub.open(router);
          await tester.pumpAndSettle();
          expect(find.text('Waiting for the App Store…'), findsOneWidget);
          router.pop();
          await tester.pumpAndSettle();
          expect(find.text('Previous screen'), findsOneWidget);
          final event = transaction(
            'support_aeropress_monthly',
            status,
            reference: 'late-${status.name}',
          );
          _TestStore.updates.add([event, event]);
          await tester.pumpAndSettle();
          expect(PurchaseManager().busy, isFalse);
          final events = AnalyticsService.instance.bufferedEventsForTesting;
          final name = switch (status) {
            PurchaseStatus.purchased => 'donation_completed',
            PurchaseStatus.canceled => 'donation_cancelled',
            _ => 'donation_failed',
          };
          expect(
            events
                .where((e) => e['event_name'] == name)
                .single['properties']['entry_point'],
            'finish',
          );
          if (status == PurchaseStatus.canceled) {
            expect(find.byType(SupportPaymentDialog), findsNothing);
          } else {
            expect(find.byType(SupportPaymentDialog), findsOneWidget);
            expect(
              find.text(
                status == PurchaseStatus.purchased
                    ? 'Thank you for your support!'
                    : 'Couldn’t complete your payment',
              ),
              findsOneWidget,
            );
            await tester.tap(find.text('OK'));
            await tester.pumpAndSettle();
            expect(find.byType(SupportPaymentDialog), findsNothing);
          }
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox());
          router.dispose();
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );
  }

  testWidgets(
    'restoring no purchases or a stream error never reports success',
    (tester) async {
      try {
        await openScreen(tester);
        Future<void> restore() async {
          await tester.tap(find.byTooltip('Show menu'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Restore purchases'));
          await tester.pumpAndSettle();
        }

        await restore();
        expect(find.text('Purchase history restored.'), findsNothing);
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
        expect(find.text('No active subscription found.'), findsOneWidget);
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
        await restore();
        _TestStore.updates.addError(StateError('restore failed'));
        await tester.pumpAndSettle();
        expect(find.text('Purchase history restored.'), findsNothing);
        final loc = AppLocalizations.of(
          tester.element(find.byType(DonationScreen)),
        )!;
        expect(find.text(loc.unexpectedErrorOccurred), findsOneWidget);
        expect(find.byType(SupportPaymentDialog), findsNothing);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );
}
