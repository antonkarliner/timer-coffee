import 'dart:io';

import 'package:coffee_timer/app_router.dart';
import 'package:coffee_timer/app_router.gr.dart';
import 'package:coffee_timer/main.dart' show StartupApp;
import 'package:coffee_timer/services/onboarding_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
    'loading and retry leave /recipes/v60/107 for the account router',
    (tester) async {
      const path = '/recipes/v60/107';
      tester.platformDispatcher.defaultRouteNameTestValue = path;
      addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
      final navigation = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.navigation,
        (call) async {
          navigation.add(call.method);
          // The web engine resets this when navigation takes over.
          tester.platformDispatcher.defaultRouteNameTestValue = '/';
          return null;
        },
      );
      await tester.pumpWidget(const StartupApp());
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      var retried = false;
      await tester.pumpWidget(StartupApp(onRetry: () => retried = true));
      await tester.tap(find.text('Retry'));
      await tester.pump();
      expect(retried, isTrue);
      expect(navigation, isEmpty);

      SharedPreferences.setMockInitialValues({'onboarding_complete': true});
      final onboarding = OnboardingService(
        await SharedPreferences.getInstance(),
        isWeb: true,
      );
      final router = AppRouter();
      addTearDown(router.dispose);
      final config = router.config(includePrefixMatches: false);
      final initial = config.routeInformationProvider!.value;
      final resolved = await config.routeInformationParser!
          .parseRouteInformation(initial);
      expect(resolved.uri.path, path);
      expect(resolved.segments.single.name, RecipeDetailRoute.name);
      expect(
        onboarding.routeGateDecisionForUri(
          resolved.uri,
          isValidInternalRoute: resolved.segments.isNotEmpty,
        ),
        OnboardingRouteGateDecision.continueNavigation,
      );
    },
  );

  test('web entrypoint leaves startup to the standalone Flutter bootstrap', () {
    final html = File('web/index.html').readAsStringSync();
    expect(html, contains('src="flutter_bootstrap.js"'));
    expect(html, isNot(contains('{{flutter_service_worker_version}}')));
  });
}
