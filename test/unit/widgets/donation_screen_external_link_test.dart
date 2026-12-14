import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:coffee_timer/screens/donation_screen.dart';
import 'package:coffee_timer/services/analytics_service.dart';
import 'package:coffee_timer/services/support_entry_point.dart';
import 'package:coffee_timer/widgets/base_buttons.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_platform_interface/in_app_purchase_platform_interface.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

const _coffee = 'https://www.buymeacoffee.com/timercoffee';
const _membership = '$_coffee/membership';

class _Launcher extends UrlLauncherPlatform {
  final urls = <String>[];
  Future<bool> Function() result = () async => true;

  @override
  Null get linkDelegate => null;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) {
    urls.add(url);
    return result();
  }
}

class _Store extends InAppPurchasePlatform {
  @override
  Stream<List<PurchaseDetails>> get purchaseStream => const Stream.empty();
}

void main() {
  late _Launcher launcher;

  setUpAll(() {
    PackageInfo.setMockInitialValues(
      appName: 'Timer.Coffee',
      packageName: 'timer.coffee',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
    if (kIsWeb) return;
    // Initialize the facade without connecting Android billing. Restore the
    // test platform before building any widgets or subscribing to the stream.
    final previous = debugDefaultTargetPlatformOverride;
    try {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      InAppPurchase.instance;
      InAppPurchasePlatform.instance = _Store();
    } finally {
      debugDefaultTargetPlatformOverride = previous;
    }
  });

  setUp(() async {
    final original = UrlLauncherPlatform.instance;
    launcher = _Launcher();
    UrlLauncherPlatform.instance = launcher;
    addTearDown(() => UrlLauncherPlatform.instance = original);
    addTearDown(AnalyticsService.resetForTesting);
    SharedPreferences.setMockInitialValues({});
    AnalyticsService.sendOverride = (_) async {};
    await AnalyticsService.initialize(await SharedPreferences.getInstance());
  });

  Future<void> openScreen(WidgetTester tester) async {
    final router = RootStackRouter.build(
      routes: [
        NamedRouteDef(
          name: 'Start',
          path: '/',
          builder: (_, _) => const Scaffold(),
        ),
        NamedRouteDef(
          name: 'Donate',
          path: '/donate',
          builder: (_, _) => DonationScreen(),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        routerConfig: router.config(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
      ),
    );
    await tester.pumpAndSettle();
    SupportEntryPoint.finishCampaign.open(router);
    await tester.pumpAndSettle();
  }

  final buttons = find.byType(AppElevatedButton);

  for (final (label, url, product) in [
    ('Monthly support', _membership, 'buymeacoffee_membership'),
    ('One-time coffee', _coffee, 'buymeacoffee_external'),
  ]) {
    testWidgets('$label launches synchronously before a slow analytics send', (
      tester,
    ) async {
      final send = Completer<void>();
      final urlsAtSend = <String>[];
      final sent = <Map<String, dynamic>>[];
      AnalyticsService.sendOverride = (batch) {
        urlsAtSend.addAll(launcher.urls);
        sent.addAll(batch);
        return send.future;
      };
      await openScreen(tester);

      // Inspect the click before even yielding to a microtask on web.
      final button = tester.widget<AppElevatedButton>(
        find.widgetWithText(AppElevatedButton, label),
      );
      button.onPressed!();
      expect(launcher.urls, [url]);
      expect(urlsAtSend, [url]);
      final view = sent.singleWhere(
        (e) => e['event_name'] == 'donation_screen_viewed',
      );
      expect(view['properties']['platform'], kIsWeb ? 'web' : 'android');
      final taps = sent.where(
        (e) => e['event_name'] == 'donation_button_tapped',
      );
      expect(taps.single['properties'], {
        'product_id': product,
        'entry_point': 'finish_campaign',
        'source_screen': 'donation_screen',
      });

      // A stale callback before the next build must also respect the lock.
      button.onPressed!();
      await tester.pump(const Duration(milliseconds: 400));
      expect(send.isCompleted, isFalse);
      expect(launcher.urls, [url]);
      expect(
        tester
            .widgetList<AppElevatedButton>(buttons)
            .every((b) => b.onPressed != null),
        isTrue,
      );
      send.complete();
      await tester.pump();
      expect(AnalyticsService.instance.bufferLength, 0);
      expect(taps, hasLength(1));
    });
  }

  testWidgets(
    'a pending launch locks both choices and shows only one spinner',
    (tester) async {
      final launch = Completer<bool>();
      launcher.result = () => launch.future;
      await openScreen(tester);
      await tester.tap(find.text('One-time coffee'));
      await tester.tap(find.text('Monthly support'));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(tester.widget<AppElevatedButton>(buttons.last).isLoading, isTrue);
      expect(
        tester
            .widgetList<AppElevatedButton>(buttons)
            .every((b) => b.onPressed == null),
        isTrue,
      );
      await tester.tap(buttons.first);
      expect(launcher.urls, [_coffee]);

      launch.complete(true);
      await tester.pumpAndSettle();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await tester.tap(find.text('Monthly support'));
      await tester.pumpAndSettle();
      expect(launcher.urls, [_coffee, _membership]);
    },
  );

  testWidgets('a fast launcher cannot open a second tab on a double tap', (
    tester,
  ) async {
    await openScreen(tester);
    await tester.tap(buttons.first);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(buttons.first);
    await tester.tap(buttons.last);
    await tester.pumpAndSettle();
    expect(launcher.urls, [_membership]);
  });

  for (final throws in [false, true]) {
    testWidgets(
      'can retry after the launcher ${throws ? 'throws' : 'returns false'}',
      (tester) async {
        launcher.result = () async {
          if (throws) throw StateError('No browser');
          return false;
        };
        await openScreen(tester);
        await tester.tap(find.text('Monthly support'));
        await tester.pumpAndSettle();
        expect(find.text('Unexpected error occurred'), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        launcher.result = () async => true;
        await tester.tap(find.text('Monthly support'));
        await tester.pumpAndSettle();
        expect(launcher.urls, [_membership, _membership]);
      },
    );
  }

  testWidgets('a launch failure after disposal does not update the screen', (
    tester,
  ) async {
    final launch = Completer<bool>();
    launcher.result = () => launch.future;
    await openScreen(tester);
    await tester.tap(find.text('Monthly support'));
    await tester.pumpWidget(const SizedBox.shrink());
    launch.complete(false);
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
  });
}
