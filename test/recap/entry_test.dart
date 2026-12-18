import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:coffee_timer/recap/album.dart';
import 'package:coffee_timer/recap/entry.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('an unopened album is invited immediately, with no start date', () {
    for (final now in [
      DateTime(2026, 1, 1),
      DateTime(2026, 12, 18),
      DateTime(2026, 12, 23, 23, 59, 59),
      DateTime(2026, 12, 24),
    ]) {
      expect(CafeInvitation.forLibrary(now, {}), CafeInvitation.story);
      expect(
        CafeInvitation.forLibrary(now, {Album.keptKey}),
        CafeInvitation.sealed,
      );
      expect(CafeInvitation.forLibrary(now, {Album.openKey}), isNull);
    }
  });

  test(
    'the album hands the home slot back after opening, except for a January booking',
    () {
      expect(
        CafeInvitation.forLibrary(DateTime(2026, 12, 18), {
          Album.keptKey,
          Album.openKey,
        }),
        isNull,
      );
      expect(
        CafeInvitation.forLibrary(DateTime(2027, 1, 15), {}),
        CafeInvitation.story,
      );
      expect(CafeInvitation.forLibrary(DateTime(2027, 1, 16), {}), isNull);
      final booked = {Album.reservationKey, Album.openKey};
      expect(CafeInvitation.forLibrary(DateTime(2026, 12, 31), booked), isNull);
      expect(
        CafeInvitation.forLibrary(DateTime(2027, 1, 1), booked),
        CafeInvitation.january,
      );
      expect(
        CafeInvitation.forLibrary(DateTime(2027, 1, 31), booked),
        CafeInvitation.january,
      );
      expect(CafeInvitation.forLibrary(DateTime(2027, 2), booked), isNull);
    },
  );
  testWidgets(
    'each invitation has separate open and close actions on narrow screens',
    (t) async {
      t.view.physicalSize = const Size(320, 640);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      int opened = 0, dismissed = 0;
      for (final kind in CafeInvitation.values) {
        await t.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('en'),
            home: Scaffold(
              body: CafeBanner(
                invitation: kind,
                open: () => opened++,
                dismiss: () => dismissed++,
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        final caption = switch (kind) {
          CafeInvitation.story => 'Your year in coffee',
          CafeInvitation.sealed => 'Open the pack',
          CafeInvitation.january => 'Your table is ready.',
        };
        expect(
          find.text(
            kind == CafeInvitation.january
                ? 'Timer.Coffee  ·  2027'
                : 'Wild Brews  ·  2026',
          ),
          findsOneWidget,
        );
        await t.tap(find.byTooltip('Close'));
        expect(opened, kind.index);
        expect(dismissed, kind.index + 1);
        await t.tap(find.text(caption));
        expect(opened, kind.index + 1);
        expect(t.takeException(), isNull);
      }
    },
  );
}
