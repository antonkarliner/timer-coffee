import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_router.gr.dart';
import '../l10n/app_localizations.dart';
import '../theme/design_tokens.dart';
import '../widgets/base_buttons.dart';
import 'pack.dart';
import 'scene_art.dart';
import 'sound.dart';

/// Only the edge of the newest unopened pack sticks out below the album.
class ArchivePocket extends StatelessWidget {
  const ArchivePocket({super.key, required this.year, required this.onPull});

  final int year;
  final VoidCallback onPull;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      const SizedBox(height: AppSpacing.base),
      const Divider(height: AppStroke.border, color: brass),
      ExcludeSemantics(
        child: GestureDetector(
          onTap: onPull,
          behavior: HitTestBehavior.opaque,
          child: ClipRect(
            child: SizedBox(
              width: 232,
              height: 74,
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Transform.rotate(
                  angle: year == 2025 ? -.075 : .065,
                  child: OverflowBox(
                    maxHeight: double.infinity,
                    alignment: Alignment.bottomCenter,
                    child: Image.asset(
                      'assets/recap26/pack-$year.webp',
                      width: 156,
                      excludeFromSemantics: true,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      AppTextButton(
        label: AppLocalizations.of(context)!.wbPull,
        foregroundColor: brass,
        icon: Icons.south_rounded,
        onPressed: onPull,
      ),
    ],
  );
}

/// Closing the sheet leaves the wrapper intact. Only a completed tear earns
/// the permanent year tab, using the existing synced opening marker.
Future<bool> unwrapArchive(
  BuildContext context,
  int year,
  Future<void> Function() open,
) async {
  final sound = context.read<RecapSound?>();
  sound?.play(RecapCue.slide);
  return _unwrap(
    context,
    (finish) => Pack(
      year,
      onOpen: () async {
        await open();
        await finish();
      },
    ),
  );
}

Future<bool> unwrapLetter(BuildContext context, {required bool gold}) =>
    _unwrap(context, (finish) => Pack.letter(onOpen: finish, gold: gold));

Future<bool> _unwrap(
  BuildContext context,
  Widget Function(Future<void> Function()) wrapper,
) async {
  final sound = context.read<RecapSound?>();
  final opened = await showModalBottomSheet<bool>(
    context: context,
    showDragHandle: true,
    backgroundColor: night,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (sheet) {
      final pack = SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.base),
          child: wrapper(() async {
            if (sheet.mounted && ModalRoute.isCurrentOf(sheet) == true) {
              Navigator.pop(sheet, true);
            }
          }),
        ),
      );
      return sound == null
          ? pack
          : ChangeNotifierProvider<RecapSound>.value(value: sound, child: pack);
    },
  );
  return opened == true;
}

class ArchiveStory extends StatelessWidget {
  const ArchiveStory(this.year, {super.key});
  final int year;
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    return Column(
      children: [
        Text(
          l.wbArchive('$year'),
          style: AppTextStyles.body.copyWith(color: cream),
          textAlign: TextAlign.center,
        ),
        AppTextButton(
          label: l.wbReplayYear('$year'),
          icon: Icons.replay_rounded,
          foregroundColor: brass,
          onPressed: () => context.router.push(
            year == 2024
                ? const YearlyStatsStoryRoute()
                : const YearlyStatsStory25Route(),
          ),
        ),
      ],
    );
  }
}
