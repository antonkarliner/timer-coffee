import 'dart:async';
import 'dart:convert';

import 'package:auto_route/auto_route.dart';
import 'package:coffee_timer/app_router.gr.dart';
import 'package:coffee_timer/database/account_data_store.dart';
import 'package:coffee_timer/database/shared_device_library.dart';
import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:coffee_timer/screens/account_screen.dart';
import 'package:coffee_timer/services/auth/project_session_storage.dart';
import 'package:coffee_timer/services/settings_analytics.dart';
import 'package:coffee_timer/widgets/account/account_entry_tile.dart';
import 'package:coffee_timer/widgets/account/library_status_banner.dart';
import 'package:coffee_timer/widgets/account/sign_out_options.dart';
import 'package:coffee_timer/widgets/base_buttons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Auth extends Fake implements GoTrueClient {
  @override
  Session? currentSession;

  @override
  User? get currentUser => currentSession?.user;

  @override
  Future<void> setInitialSession(String jsonStr) async {
    currentSession = Session.fromJson(jsonDecode(jsonStr));
  }

  @override
  Future<AuthResponse> signInAnonymously({
    Map<String, dynamic>? data,
    String? captchaToken,
  }) async => throw const AuthException('offline');

  void signIn(String id, {bool guest = false}) {
    currentSession = Session(
      accessToken: 'test-only',
      tokenType: 'bearer',
      user: User(
        id: id,
        appMetadata: {},
        userMetadata: {},
        aud: 'authenticated',
        createdAt: '',
        isAnonymous: guest,
      ),
    );
  }
}

void main() {
  late _Auth auth;
  late AccountDataStore store;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(url: 'http://localhost:54321', anonKey: 'test');
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    auth = _Auth();
    store = AccountDataStore(
      auth: auth,
      prefs: await SharedPreferences.getInstance(),
      supabaseUrl: 'http://localhost:54321',
      supabaseKey: 'test',
    );
  });

  Future<void> mount(
    WidgetTester tester,
    Widget body, {
    Locale? locale,
    ThemeData? theme,
  }) async {
    await tester.pumpWidget(
      ChangeNotifierProvider<AccountDataStore>.value(
        value: store,
        child: MaterialApp(
          locale: locale,
          theme: theme,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: body),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('transfer names the account and cancel keeps sync paused', (
    tester,
  ) async {
    auth.signIn('original');
    store = AccountDataStore(
      auth: auth,
      prefs: store.prefs,
      supabaseUrl: 'https://account.example',
      supabaseKey: 'test-key',
      sharedLibrary: SharedDeviceLibrary(store.prefs),
    );
    await store.observeAuthState();
    await mount(tester, const LibraryStatusBanner());
    expect(find.text('Library sync paused'), findsNothing);
    auth.signIn('destination');
    await store.observeAuthState();
    await mount(tester, const LibraryStatusBanner());
    await tester.tap(find.text('Library sync paused'));
    await tester.pumpAndSettle();
    expect(find.textContaining('destination'), findsOneWidget);
    expect(find.textContaining('other accounts'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(store.needsLibraryTransfer, isTrue);
    expect(store.libraryRevision, 0);
  });

  Future<void> loseSession() async {
    auth.signIn('previous-account');
    await store.observeAuthState();
    auth.currentSession = null;
    await store.observeAuthState();
  }

  testWidgets('recovery notice survives rebuild and opens the sign-in sheet', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(375, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await mount(tester, const LibraryStatusBanner());
    expect(find.byType(ListTile), findsNothing);
    await loseSession();
    await tester.pump();
    expect(find.text('Sign in again to sync'), findsOneWidget);
    await tester.tap(find.text('Sign in again to sync'));
    await tester.pumpAndSettle();
    expect(find.text('Sign in with Google'), findsOneWidget);
    Navigator.pop(tester.element(find.text('Sign in with Google')));
    await tester.pumpAndSettle();
    auth.signIn('previous-account');
    await store.observeAuthState();
    await tester.pump();
    expect(find.text('Sign in again to sync'), findsNothing);
  });

  testWidgets(
    'dismissing Home leaves sign-in in the Hub and Account until reauthentication',
    (tester) async {
      tester.view.physicalSize = const Size(375, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const homeAndHub = Column(
        children: [
          LibraryStatusBanner(onHome: true),
          AccountEntryTile(source: AccountEntrySource.hub),
        ],
      );
      await loseSession();
      await mount(tester, homeAndHub);
      final dismiss = MaterialLocalizations.of(
        tester.element(find.byType(LibraryStatusBanner)),
      ).modalBarrierDismissLabel;
      final close = find.byTooltip(dismiss);
      final target = tester.getSize(close);
      expect(target.width, greaterThanOrEqualTo(kMinInteractiveDimension));
      expect(target.height, greaterThanOrEqualTo(kMinInteractiveDimension));
      expect(find.text('Changes are saved on this device.'), findsOneWidget);
      await tester.tap(close);
      await tester.pumpAndSettle();
      expect(close, findsNothing);
      expect(find.text('Changes are saved on this device.'), findsNothing);
      expect(find.text('Sign in with Google'), findsNothing);
      final row = find.byType(AccountEntryTile);
      final badge = find.descendant(
        of: row,
        matching: find.byIcon(Icons.error_outline_rounded),
      );
      expect(badge, findsOneWidget);
      final hubLabel = find.descendant(of: row, matching: find.text('Sign In'));
      expect(hubLabel, findsOneWidget);
      await tester.tap(hubLabel);
      await tester.pumpAndSettle();
      expect(find.text('Sign in with Google'), findsOneWidget);
      Navigator.pop(tester.element(find.text('Sign in with Google')));
      await tester.pumpAndSettle();

      // Rebuild with a fresh store sharing only the persisted preferences.
      store = AccountDataStore(
        auth: auth,
        prefs: store.prefs,
        supabaseUrl: 'http://localhost:54321',
        supabaseKey: 'test',
      );
      await store.observeAuthState();
      await mount(tester, homeAndHub);
      expect(close, findsNothing);
      expect(badge, findsOneWidget);
      await mount(tester, const AccountScreen(userId: 'previous-account'));
      expect(find.text('Sign in again to sync'), findsOneWidget);
      expect(close, findsNothing);

      // Return to Home before reauth; a second loss on the same account is a
      // fresh interruption, even if the app stayed open.
      await mount(tester, homeAndHub);
      auth.signIn('previous-account');
      await store.observeAuthState();
      await tester.pumpAndSettle();
      expect(badge, findsNothing);
      auth.currentSession = null;
      await store.observeAuthState();
      await tester.pumpAndSettle();
      expect(close, findsOneWidget);
      expect(badge, findsOneWidget);
    },
  );

  for (final brightness in Brightness.values) {
    testWidgets('recovery banner color contrast in ${brightness.name} mode', (
      tester,
    ) async {
      await loseSession();
      await mount(
        tester,
        const LibraryStatusBanner(onHome: true),
        theme: ThemeData(brightness: brightness),
      );
      final banner = find.byType(LibraryStatusBanner);
      final tile = tester.widget<ListTile>(
        find.descendant(of: banner, matching: find.byType(ListTile)),
      );
      final material = tester.widget<Material>(
        find.descendant(of: banner, matching: find.byType(Material)).first,
      );
      final levels = [
        tile.textColor!.computeLuminance(),
        material.color!.computeLuminance(),
      ]..sort();
      expect(
        (levels.last + 0.05) / (levels.first + 0.05),
        greaterThanOrEqualTo(4.5),
      );
    });
  }

  testWidgets('an interrupted account offers sign-out without local deletion', (
    tester,
  ) async {
    await loseSession();
    final router = RootStackRouter.build(
      routes: [
        NamedRouteDef(
          name: 'AccountTest',
          path: '/',
          builder: (_, _) => const AccountScreen(userId: 'previous-account'),
        ),
        NamedRouteDef(
          name: HubHomeRoute.name,
          path: '/hub',
          builder: (_, _) => const Scaffold(body: Text('Guest library')),
        ),
      ],
    );
    await tester.pumpWidget(
      ChangeNotifierProvider<AccountDataStore>.value(
        value: store,
        child: MaterialApp.router(
          routerConfig: router.config(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Sign in again to sync'), findsOneWidget);
    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();
    expect(
      find.text('Your library will be here when you sign back in.'),
      findsOneWidget,
    );
    expect(find.text('Remove library from this device'), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(store.needsSignIn, isTrue);
    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(AppElevatedButton, 'Sign out'));
    await tester.pumpAndSettle();
    expect(store.localOwnerId, isNull);
    expect(store.needsSignIn, isFalse);
    expect(find.text('Guest library'), findsOneWidget);
  });

  testWidgets('a guest and an ambiguous session get distinct prompts', (
    tester,
  ) async {
    auth.signIn('guest', guest: true);
    await store.observeAuthState();
    await mount(tester, const LibraryStatusBanner());
    expect(find.byType(ListTile), findsNothing);
    auth.currentSession = null;
    await store.prefs.setBool(ProjectSessionStorage.selectionKey, true);
    await store.prefs.setString(
      ProjectSessionStorage.previousGuestKey,
      'legacy-guest-storage-key',
    );
    await store.observeAuthState();
    await tester.pump();
    expect(
      find.text('Choose the account you want to use on this device.'),
      findsOneWidget,
    );
    expect(find.text('Open guest library'), findsOneWidget);
    expect(find.text('Sign in again to sync'), findsNothing);
  });

  testWidgets(
    'both guest actions are explicit and a failed switch keeps the active guest',
    (tester) async {
      for (final (host, uid) in [
        ('project', 'private-a'),
        ('api', 'private-b'),
      ]) {
        await store.prefs.setString(
          'sb-$host-auth-token',
          jsonEncode({
            'access_token': 'token-$uid',
            'token_type': 'bearer',
            'user': {'id': uid, 'is_anonymous': true},
          }),
        );
      }
      await ProjectSessionStorage.prepare(
        directUrl: 'https://project.example',
        proxyUrl: 'https://api.example',
        prefs: store.prefs,
      );
      const banner = LibraryStatusBanner(onHome: true);
      await mount(tester, banner);
      final direct = find.text('Open guest library (direct)');
      final proxy = find.text('Open guest library (proxy)');
      expect(direct, findsOneWidget);
      expect(proxy, findsOneWidget);
      expect(find.textContaining('private-'), findsNothing);
      expect(find.textContaining('token-'), findsNothing);
      Future<void> tap(Finder choice, String id, {bool fail = false}) async {
        await http.runWithClient(
          () async {
            await tester.tap(choice);
            await tester.pumpAndSettle();
          },
          () => MockClient((request) async {
            expect(request.headers['authorization'], 'Bearer token-$id');
            return http.Response(
              jsonEncode({'id': id, 'is_anonymous': true}),
              fail ? 401 : 200,
            );
          }),
        );
      }

      await tap(proxy, 'private-b');
      expect(store.localOwnerId, 'private-b');
      expect(proxy, findsNothing);
      expect(direct, findsOneWidget);
      await tap(direct, 'private-a', fail: true);
      expect(store.localOwnerId, 'private-b');
      expect(find.byType(SnackBar), findsOneWidget);
      await tap(direct, 'private-a');
      expect(store.localOwnerId, 'private-a');
      expect(proxy, findsOneWidget);
    },
  );

  testWidgets(
    'different-account flow allows staying or requesting a verified transfer',
    (tester) async {
      final calls = <Uri>[];
      const channel = MethodChannel('plugins.flutter.io/url_launcher');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(Uri.parse(call.arguments['url'] as String));
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await loseSession();
      auth.signIn('new-account');
      await store.observeAuthState();
      var stayed = false;
      await mount(tester, LibraryStatusBanner(onContinue: () => stayed = true));
      final notice = find.text('Your previous library is still on this device');
      await tester.tap(notice);
      await tester.pumpAndSettle();
      expect(find.textContaining('verify both accounts'), findsOneWidget);
      await tester.tap(find.text('Keep using this account'));
      await tester.pumpAndSettle();
      expect(stayed, isTrue);
      expect(calls, isEmpty);
      await tester.tap(notice);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Request a library transfer'));
      await tester.pumpAndSettle();
      expect(calls.single.path, 'support@timer.coffee');
      expect(
        calls.single.queryParameters['body'],
        contains('from account previous-account to account new-account'),
      );
      expect(store.currentUserId, 'new-account');
      expect(store.interruptedOwnerId, 'previous-account');
    },
  );

  testWidgets(
    'account changes while transfer options are open invalidate the request',
    (tester) async {
      await loseSession();
      auth.signIn('new-account');
      await store.observeAuthState();
      var stayed = false;
      await mount(tester, LibraryStatusBanner(onContinue: () => stayed = true));
      await tester.tap(
        find.text('Your previous library is still on this device'),
      );
      await tester.pumpAndSettle();
      auth.signIn('third-account');
      await store.observeAuthState();
      await tester.tap(find.text('Keep using this account'));
      await tester.pumpAndSettle();
      expect(stayed, isFalse);
    },
  );

  for (final language in ['ar', 'de', 'fr', 'ja']) {
    testWidgets(
      'recovery options at large text size on a narrow phone ($language)',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 1.6;
        addTearDown(() {
          tester.view.reset();
          tester.platformDispatcher.clearTextScaleFactorTestValue();
        });
        await loseSession();
        auth.signIn('new-account');
        await store.observeAuthState();
        await mount(
          tester,
          const LibraryStatusBanner(),
          locale: Locale(language),
        );
        final l10n = AppLocalizations.of(
          tester.element(find.byType(LibraryStatusBanner)),
        )!;
        await tester.tap(find.text(l10n.libraryOtherAccount));
        await tester.pumpAndSettle();
        expect(find.text(l10n.libraryRequestTransfer), findsOneWidget);
        expect(find.text(l10n.libraryPreviousSignIn), findsOneWidget);
        await tester.ensureVisible(find.text(l10n.libraryContinueHere));
        await tester.tap(find.text(l10n.libraryContinueHere));
        await tester.pumpAndSettle();
        expect(find.text(l10n.libraryContinueHere), findsNothing);
      },
    );
  }

  for (final choice in [
    'keep',
    'remove',
    'cancel',
    'cancelRemoval',
    'unmount',
  ]) {
    testWidgets('sign-out decision: $choice', (tester) async {
      DeviceSignOut? result;
      var finished = false;
      var counts = 0;
      final count = Completer<int>();
      await mount(
        tester,
        Builder(
          builder: (context) => AppTextButton(
            label: 'Open',
            onPressed: () async {
              result = await showDeviceSignOutOptions(
                context,
                countUnconfirmed: () async => choice == 'remove' ? 3 : null,
                countRecords: () {
                  counts++;
                  return count.future;
                },
              );
              finished = true;
            },
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      if (choice == 'keep') {
        await tester.tap(find.widgetWithText(AppElevatedButton, 'Sign out'));
      } else if (choice == 'cancel') {
        await tester.tap(find.text('Cancel'));
      } else {
        await tester.tap(find.text('Remove library from this device'));
        await tester.pumpAndSettle();
        expect(finished, isFalse);
        if (choice == 'unmount') await tester.pumpWidget(const SizedBox());
        count.complete(7);
        await tester.pumpAndSettle();
        if (choice != 'unmount') {
          expect(
            find.textContaining('Records on this device: 7'),
            findsOneWidget,
          );
          expect(
            find.textContaining('saved only on this device will be lost'),
            findsOneWidget,
          );
          expect(
            find.textContaining('unconfirmed cloud copy: 3'),
            choice == 'remove' ? findsOneWidget : findsNothing,
          );
          await tester.tap(
            choice == 'cancelRemoval'
                ? find.text('Cancel')
                : find.widgetWithText(
                    AppElevatedButton,
                    'Remove library from this device',
                  ),
          );
        }
      }
      await tester.pumpAndSettle();
      expect(finished, isTrue);
      expect(result, switch (choice) {
        'keep' => DeviceSignOut.keep,
        'remove' => DeviceSignOut.remove,
        _ => null,
      });
      expect(counts, choice == 'keep' || choice == 'cancel' ? 0 : 1);
    });
  }
}
