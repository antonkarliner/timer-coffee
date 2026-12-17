import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:coffee_timer/recap/album.dart';
import 'package:coffee_timer/recap/entry.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'the album hands the home slot back after opening, except for a January booking',
    () {
      final start = DateTime(2026, 12, 24);
      expect(
        CafeInvitation.forLibrary(
          start.subtract(const Duration(seconds: 1)),
          {},
        ),
        isNull,
      );
      expect(CafeInvitation.forLibrary(start, {}), CafeInvitation.story);
      expect(
        CafeInvitation.forLibrary(start, {Album.keptKey}),
        CafeInvitation.sealed,
      );
      expect(
        CafeInvitation.forLibrary(start, {Album.keptKey, Album.openKey}),
        isNull,
      );
      expect(
        CafeInvitation.forLibrary(DateTime(2027, 1, 15), {}),
        CafeInvitation.story,
      );
      expect(CafeInvitation.forLibrary(DateTime(2027, 1, 16), {}), isNull);
      final booked = {Album.reservationKey, Album.openKey};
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
