import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:coffee_timer/models/diary_entry.dart';
import 'package:coffee_timer/providers/database_provider.dart';
import 'package:coffee_timer/providers/user_stat_provider.dart';
import 'package:coffee_timer/screens/brew_diary_screen.dart';
import 'package:coffee_timer/services/date_time_format_service.dart';
import 'package:coffee_timer/widgets/base_buttons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';
import 'package:share_plus_platform_interface/share_plus_platform_interface.dart';

import 'brew_flow_async_context_test.mocks.dart';

/// The week digest card's share flow (audit S07-20): the button on the card,
/// the preview sheet, and the PNG handed to share_plus.
///
/// `share_plus` has no registered platform channel handler under
/// `flutter_test`, so the tests install a fake [SharePlatform] — the same
/// double the brew-export tests use.
class _RecordingSharePlatform extends SharePlatform {
  ShareParams? lastParams;
  int callCount = 0;

  void reset() {
    lastParams = null;
    callCount = 0;
  }

  @override
  Future<ShareResult> share(ShareParams params) async {
    callCount++;
    lastParams = params;
    return const ShareResult('ok', ShareResultStatus.success);
  }
}

void main() {
  // One fake for the whole file, reset between tests — see
  // brew_diary_export_test.dart: `SharePlus.instance` binds to whichever
  // `SharePlatform.instance` it first sees.
  final sharePlatform = _RecordingSharePlatform();

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharePlatform.instance = sharePlatform;
    sharePlatform.reset();
  });

  Widget localizedApp(Widget child) {
    return MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('en'),
      home: child,
    );
  }

  // Three brews seven days back: always a week before the current one, so
  // the digest card (and its share button) exists.
  DateTime pastWeekDay() {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day).subtract(
      const Duration(days: 7),
    );
  }

  List<DiaryEntry> pastWeekEntries() {
    final day = pastWeekDay();
    DiaryEntry brew(String id, int hour, String methodId, String methodName) {
      return DiaryEntry(
        statUuid: id,
        recipeId: 'recipe-$id',
        recipeName: 'Test recipe $id',
        brewingMethodId: methodId,
        methodName: methodName,
        createdAt: day.add(Duration(hours: hour)),
        coffeeAmount: 15,
        waterAmount: 250,
        isMarked: false,
      );
    }

    return [
      brew('a', 8, 'switch', 'Hario Switch'),
      brew('b', 10, 'switch', 'Hario Switch'),
      brew('c', 12, 'v60', 'V60'),
    ];
  }

  DatabaseProvider stubbedDatabaseProvider() {
    final mock = MockDatabaseProvider();
    when(
      mock.fetchCachedRoasterLogoUrls(any),
    ).thenAnswer((_) async => const {'original': null, 'mirror': null});
    return mock;
  }

  Widget diaryApp(UserStatProvider provider, {DatabaseProvider? database}) {
    final resolvedDatabase = database ?? stubbedDatabaseProvider();
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<UserStatProvider>.value(value: provider),
        Provider<DatabaseProvider>.value(value: resolvedDatabase),
        ChangeNotifierProvider<DateTimeFormatService>(
          create: (_) => DateTimeFormatService(),
        ),
      ],
      child: localizedApp(const BrewDiaryScreen()),
    );
  }

  UserStatProvider providerWithPastWeek() {
    final provider = MockUserStatProvider();
    when(
      provider.fetchDiaryEntries('en'),
    ).thenAnswer((_) async => pastWeekEntries());
    when(
      provider.topMethodsLast90Days('en'),
    ).thenAnswer((_) async => const []);
    return provider;
  }

  Future<UserStatProvider> pumpDiary(WidgetTester tester) async {
    final provider = providerWithPastWeek();
    await tester.pumpWidget(diaryApp(provider));
    await tester.pumpAndSettle();
    return provider;
  }

  testWidgets(
    'the week digest card carries the share button with its tooltip',
    (tester) async {
      await pumpDiary(tester);

      final button = tester.widget<IconButton>(
        find.byKey(const Key('weekShareButton')),
      );
      final loc = AppLocalizations.of(
        tester.element(find.byType(BrewDiaryScreen)),
      )!;
      expect(button.tooltip, loc.shareCardWeekTitle);
      expect(button.onPressed, isNotNull);
      // The card still opens Stats: the chevron stays on the card's header.
      expect(find.byIcon(Icons.chevron_right), findsWidgets);
    },
  );

  testWidgets(
    'a tap on the share button opens the preview sheet with one action',
    (tester) async {
      await pumpDiary(tester);

      await tester.tap(find.byKey(const Key('weekShareButton')));
      await tester.pumpAndSettle();

      final loc = AppLocalizations.of(
        tester.element(find.byType(BrewDiaryScreen)),
      )!;
      expect(find.text(loc.shareCardWeekTitle), findsOneWidget);
      expect(tester.widget<AppElevatedButton>(
        find.byKey(const Key('weekShareImageButton')),
      ).label, loc.shareCardImageAction);
      // No "Share as text" for a week: the sheet has exactly one button.
      expect(find.byKey(const Key('weekShareImageButton')), findsOneWidget);
    },
  );

  testWidgets(
    'the share action hands share_plus one PNG of 1080 x 1350',
    (tester) async {
      await pumpDiary(tester);

      await tester.tap(find.byKey(const Key('weekShareButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('weekShareImageButton')));
      // PNG rasterization runs on the real event loop, not the test clock,
      // so give it a beat of real time before settling.
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(sharePlatform.callCount, 1);
      final params = sharePlatform.lastParams!;
      expect(params.text, isNull);
      expect(params.files, hasLength(1));
      final file = params.files!.single;
      expect(file.mimeType, 'image/png');
      expect(file.path, isEmpty);
      expect(params.fileNameOverrides, hasLength(1));
      expect(params.fileNameOverrides!.single, endsWith('.png'));
      expect(params.fileNameOverrides!.single, startsWith('timer_coffee_week_'));
      // The system share sheet's headline, so the image is not unnamed there.
      final loc = AppLocalizations.of(
        tester.element(find.byType(BrewDiaryScreen)),
      )!;
      expect(params.title, loc.shareCardWeekTitle);
      // The capture is 1080 × 1350: the 360 × 450 card at pixelRatio 3.
      final bytes = await file.readAsBytes();
      int chunk(List<int> b, int start) =>
          (b[start] << 24) | (b[start + 1] << 16) | (b[start + 2] << 8) | b[start + 3];
      // PNG header: 8-byte signature, then the IHDR chunk's data at 16.
      expect(bytes.sublist(0, 8), [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
      expect(chunk(bytes, 16), 1080);
      expect(chunk(bytes, 20), 1350);
    },
  );

  testWidgets('the share button is not shown while a filter is active', (
    tester,
  ) async {
    await pumpDiary(tester);
    expect(find.byKey(const Key('weekShareButton')), findsOneWidget);

    // A search that matches the entries keeps the digest card on screen —
    // but the card would then describe the filtered subset, so no share.
    await tester.enterText(find.byType(TextField), 'Test recipe');
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('weekShareButton')), findsNothing);
    expect(find.textContaining('Week of'), findsOneWidget);
  });

  testWidgets(
    'in a landscape phone the sheet scrolls to its share action',
    (tester) async {
      // A phone in landscape: 402 pt high, less than the sheet's content.
      // The app allows landscape on iPhone, and a fixed column laid its
      // share button out below the screen edge.
      tester.view.physicalSize = const Size(874, 402);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await pumpDiary(tester);

      final shareButton = find.byKey(const Key('weekShareButton'));
      await tester.ensureVisible(shareButton);
      await tester.tap(shareButton);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final action = find.byKey(const Key('weekShareImageButton'));
      expect(action, findsOneWidget);
      await tester.ensureVisible(action);
      await tester.pumpAndSettle();

      await tester.tap(action);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(sharePlatform.callCount, 1);
    },
  );

  testWidgets(
    'a preview dismissed while its image is made shares nothing',
    (tester) async {
      await pumpDiary(tester);

      final action = find.byKey(const Key('weekShareImageButton'));
      await tester.tap(find.byKey(const Key('weekShareButton')));
      await tester.pumpAndSettle();
      await tester.tap(action);
      // Swiped away at once: the capture and the encoding are still running
      // when the sheet starts to leave.
      Navigator.of(tester.element(action)).pop();
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(sharePlatform.callCount, 0);
    },
  );

  testWidgets('the share action ends above the home indicator', (
    tester,
  ) async {
    // An iPhone with an indicator: the last 34 pt of the screen's edge.
    tester.view.padding = const FakeViewPadding(bottom: 34);
    tester.view.viewPadding = const FakeViewPadding(bottom: 34);
    addTearDown(tester.view.reset);

    await pumpDiary(tester);
    await tester.tap(find.byKey(const Key('weekShareButton')));
    await tester.pumpAndSettle();

    final action = find.byKey(const Key('weekShareImageButton'));
    expect(
      tester.getRect(action).bottom,
      lessThanOrEqualTo(tester.view.physicalSize.height - 34),
    );
  });
}
