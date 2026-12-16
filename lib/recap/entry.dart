import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../database/database.dart';
import '../l10n/app_localizations.dart';
import '../theme/design_tokens.dart';
import '../widgets/base_buttons.dart';
import 'album.dart';
import 'recap_screen.dart';

/// One seasonal invitation, subordinate to account notices. More and About
/// provide permanent access independently of the seasonal window.
class CafeEntry extends StatelessWidget {
  const CafeEntry({super.key});
  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    if (now.isBefore(DateTime(2026, 12, 24)) ||
        !now.isBefore(DateTime(2027, 2))) {
      return const SizedBox.shrink();
    }
    final db = context.watch<AppDatabase?>();
    if (db == null) return const SizedBox.shrink();
    return StreamBuilder<List<RecapPrint>>(
      stream:
          (db.select(db.recapPrints)..where(
                (t) => t.editionKey.isIn([
                  Album.openKey,
                  Album.keptKey,
                  Album.reservationKey,
                ]),
              ))
              .watch(),
      builder: (context, snapshot) {
        final rows = snapshot.data;
        if (rows == null) return const SizedBox.shrink();
        final january =
            now.year == 2027 &&
            rows.any((p) => p.editionKey == Album.reservationKey);
        if (!january &&
            (rows.any((p) => p.editionKey == Album.openKey) ||
                !now.isBefore(DateTime(2027, 1, 16)))) {
          return const SizedBox.shrink();
        }
        final l = AppLocalizations.of(context)!;
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.base),
          child: AppTextButton(
            icon: Icons.local_cafe_outlined,
            label: january ? l.wbReady : '${l.wbYear} · 2026',
            onPressed: () =>
                openRecap(context, album: true, reservation: january),
          ),
        );
      },
    );
  }
}
