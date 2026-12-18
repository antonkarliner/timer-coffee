import 'dart:io';

import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:coffee_timer/recap/album.dart';
import 'package:coffee_timer/recap/collection.dart';
import 'package:coffee_timer/recap/edition.dart';
import 'package:coffee_timer/recap/print_face.dart';
import 'package:coffee_timer/screens/brew_diary_screen.dart';
import 'package:coffee_timer/screens/settings/library_check_screen.dart';
import 'package:coffee_timer/services/date_time_format_service.dart';
import 'package:coffee_timer/services/library_check/preview.dart';
import 'package:coffee_timer/theme/design_tokens.dart';
import 'package:coffee_timer/widgets/section_tab_bar.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';

Widget _app(Locale locale, Widget child, {double scale = 1}) => MaterialApp(
  locale: locale,
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  theme: ThemeData.dark(),
  home: Scaffold(
    body: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child,
      ),
    ),
  ),
);

void main() {
  for (final locale in const [Locale('ar'), Locale('de')]) {
    testWidgets('large $locale tabs keep the entire label and both actions', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final loc = lookupAppLocalizations(locale);
      final diary = locale.languageCode == 'ar';
      final labels = diary
          ? [loc.diaryAxisTimeline, loc.diaryGroupByBean]
          : [loc.myBeans, loc.explore];
      var selected = 0;
      await tester.pumpWidget(
        _app(
          locale,
          diary
              ? DiaryAxisControl(
                  groupedByBean: false,
                  onTimelineSelected: () => selected = 0,
                  onBeansSelected: () => selected = 1,
                )
              : DefaultTabController(
                  length: 2,
                  child: Builder(
                    builder: (context) => SectionTabBar(
                      controller: DefaultTabController.of(context),
                      labelStyle: AppTextStyles.itemTitle,
                      unselectedLabelStyle: AppTextStyles.fieldLabel,
                      labels: labels,
                      onTap: (i) => selected = i,
                    ),
                  ),
                ),
          scale: 2.5,
        ),
      );
      await tester.pumpAndSettle();
      final first = tester.getCenter(find.text(labels.first));
      final last = tester.getCenter(find.text(labels.last));
      expect(first.dx > last.dx, diary);
      for (final i in [1, 0]) {
        final label = find.text(labels[i]);
        await tester.ensureVisible(label);
        await tester.pumpAndSettle();
        await tester.tap(label);
        await tester.pumpAndSettle();
        expect(selected, i);
        final text = tester.renderObject<RenderParagraph>(label);
        expect(text.didExceedMaxLines, isFalse);
        expect(
          text.size.width,
          greaterThanOrEqualTo(
            text.getMinIntrinsicWidth(double.infinity) - 0.01,
          ),
        );
        expect(text.size.height, text.getMaxIntrinsicHeight(text.size.width));
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('unsupported library format has an Arabic explanation', (
    tester,
  ) async {
    final folder = Directory.systemTemp.createTempSync('recovery-locale');
    addTearDown(() => folder.deleteSync(recursive: true));
    const guest = 'account-Z3Vlc3Q=.sqlite';
    for (final name in ['db.sqlite', guest]) {
      final db = sqlite3.open('${folder.path}/$name');
      db.execute('PRAGMA user_version=40');
      db.dispose();
    }
    final preview = runGuestRecovery(folder, guest, '');
    expect(preview.text, contains('unsupported Legacy schema'));
    const locale = Locale('ar');
    final loc = lookupAppLocalizations(locale);
    await tester.pumpWidget(
      _app(locale, RecoveryNotice(result: preview, restoring: false)),
    );
    await tester.pumpAndSettle();
    final message = find.text(loc.supportRecoveryUnsupported);
    expect(Directionality.of(tester.element(message)), TextDirection.rtl);
    expect(find.textContaining('Recovery preview unavailable'), findsNothing);
    expect(tester.getSemantics(message).flagsCollection.isLiveRegion, isTrue);
    for (final (token, applied, restoring, expected) in [
      ('preview', false, false, loc.supportRecoveryReady),
      (null, false, false, loc.supportRecoveryUnavailable),
      (null, true, true, loc.supportRecoveryRestored),
      (null, false, true, loc.supportRecoveryRetry),
    ]) {
      await tester.pumpWidget(
        _app(
          locale,
          RecoveryNotice(
            result: (text: 'Technical details', token: token, applied: applied),
            restoring: restoring,
          ),
        ),
      );
      expect(find.text(expected), findsOneWidget);
    }
  });

  testWidgets('both sides of The Host have a localized action in Arabic', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final album = await Album.load(db, 'ar');
    await album.collect();
    const locale = Locale('ar');
    final loc = lookupAppLocalizations(locale);
    await tester.pumpWidget(
      _app(
        locale,
        ChangeNotifierProvider(
          create: (_) => DateTimeFormatService(),
          child: Collection(
            album,
            pack: true,
            onEnd: () {},
            onPicks: () async {},
            onReserve: () {},
            onReplay: () {},
            onClose: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('The Host'), findsOneWidget);
    expect(find.text('Paw print'), findsNothing);
    expect(find.text(loc.wbPlayAnimation), findsOneWidget);
    await tester.ensureVisible(find.text(loc.wbTurn));
    await tester.tap(find.text(loc.wbTurn));
    await tester.pumpAndSettle();
    expect(find.text(loc.wbPlayAnimation), findsOneWidget);
    expect(find.text('Paw print'), findsNothing);
    for (final design in edition.values) {
      expect(abilityAction(loc, design), isNot(design.power));
    }
    expect(abilityAction(loc, edition[112]!), loc.explore);
  });

  test(
    'diary counts are bags and preserve the number in every plural form',
    () {
      final ru = lookupAppLocalizations(const Locale('ru'));
      final uk = lookupAppLocalizations(const Locale('uk'));
      for (final n in [1, 2, 5, 21, 101]) {
        final ruBag = n == 2
            ? 'пачки'
            : n == 5
            ? 'пачек'
            : 'пачка';
        final ukBag = n == 2
            ? 'пачки'
            : n == 5
            ? 'пачок'
            : 'пачка';
        expect(ru.diaryBeanCount(n), '$n $ruBag кофе');
        expect(uk.diaryBeanCount(n), '$n $ukBag кави');
        expect(ru.diarySelectedBeanCount(n), endsWith('$n $ruBag'));
        expect(
          uk.diarySelectedBeanCount(n),
          endsWith('$n ${ukBag == 'пачка' ? 'пачку' : ukBag}'),
        );
      }
    },
  );
}
