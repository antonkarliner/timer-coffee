import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../database/database.dart';
import '../l10n/app_localizations.dart';
import '../theme/design_tokens.dart';
import 'album.dart';
import 'preview.dart';
import 'recap_screen.dart';
import 'scene_art.dart';

enum CafeInvitation {
  story('street'),
  sealed('sealed'),
  january('arrival');

  const CafeInvitation(this.scene);
  final String scene;

  // The update starts the invitation. January bookings outlast the story.
  static bool inSeason(DateTime now) => now.isBefore(DateTime(2027, 2));

  static CafeInvitation? forLibrary(DateTime now, Set<String> keys) {
    if (!inSeason(now)) return null;
    if (now.year == 2027 && keys.contains(Album.reservationKey)) return january;
    if (keys.contains(Album.openKey) || !now.isBefore(DateTime(2027, 1, 16))) {
      return null;
    }
    return keys.contains(Album.keptKey) ? sealed : story;
  }
}

/// One seasonal invitation, subordinate to account notices. More and About
/// provide permanent access independently of the seasonal window.
class CafeEntry extends StatefulWidget {
  const CafeEntry({super.key, this.fallback = const SizedBox.shrink()});
  final Widget fallback;

  @override
  State<CafeEntry> createState() => _CafeEntryState();
}

class _CafeEntryState extends State<CafeEntry> {
  (AppDatabase, CafeInvitation)? dismissed;
  late final AppLifecycleListener life;

  @override
  void initState() {
    super.initState();
    life = AppLifecycleListener(onResume: () => setState(() {}));
  }

  @override
  void dispose() {
    life.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Change the banner window only. Diary timestamps stay on the real clock.
    final now = previewWildBrews ? DateTime(2026, 12, 24) : DateTime.now();
    if (!CafeInvitation.inSeason(now)) return widget.fallback;
    final library = context.watch<AppDatabase?>();
    if (library == null) return widget.fallback;
    final db = printsFor(library);
    return StreamBuilder<List<RecapPrint>>(
      key: ObjectKey(db),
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
        if (rows == null) {
          return snapshot.hasError ? widget.fallback : const SizedBox.shrink();
        }
        final invitation = CafeInvitation.forLibrary(
          now,
          rows.map((r) => r.editionKey).toSet(),
        );
        if (invitation == null || dismissed == (db, invitation)) {
          return widget.fallback;
        }
        return CafeBanner(
          invitation: invitation,
          open: () => openRecap(
            context,
            album: true,
            reservation: invitation == CafeInvitation.january,
          ),
          dismiss: () => setState(() => dismissed = (db, invitation)),
        );
      },
    );
  }
}

class CafeBanner extends StatelessWidget {
  const CafeBanner({
    super.key,
    required this.invitation,
    required this.open,
    required this.dismiss,
  });

  final CafeInvitation invitation;
  final VoidCallback open, dismiss;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final title = switch (invitation) {
      CafeInvitation.story => l.wbHome,
      CafeInvitation.sealed => l.wbOpen,
      CafeInvitation.january => l.wbReady,
    };
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.base,
        vertical: AppSpacing.xs,
      ),
      child: Material(
        color: night,
        clipBehavior: Clip.antiAlias,
        borderRadius: BorderRadius.circular(AppRadius.card),
        child: Row(
          children: [
            Expanded(
              child: InkWell(
                onTap: open,
                child: Row(
                  children: [
                    SizedBox.square(
                      dimension: 80,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Image.asset(
                            'assets/recap26/${invitation.scene}.webp',
                            fit: BoxFit.cover,
                            excludeFromSemantics: true,
                          ),
                          const DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: AlignmentDirectional.centerStart,
                                end: AlignmentDirectional.centerEnd,
                                colors: [Color(0x00102739), night],
                                stops: [.72, 1],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsetsDirectional.fromSTEB(
                          AppSpacing.sm,
                          AppSpacing.sm,
                          0,
                          AppSpacing.sm,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              invitation == CafeInvitation.january
                                  ? 'Timer.Coffee  ·  2027'
                                  : 'Wild Brews  ·  2026',
                              style: AppTextStyles.caption.copyWith(
                                color: brass,
                              ),
                            ),
                            const SizedBox(height: AppSpacing.xs),
                            Text(
                              title,
                              style: AppTextStyles.itemTitle.copyWith(
                                color: cream,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            IconButton(
              onPressed: dismiss,
              tooltip: l.dialogClose,
              icon: const Icon(
                Icons.close,
                color: cream,
                size: AppIconSize.small,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
