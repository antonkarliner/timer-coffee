import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../l10n/app_localizations.dart';
import '../services/date_time_format_service.dart';
import '../theme/design_tokens.dart';
import '../widgets/base_buttons.dart';
import 'abilities/stage.dart';
import 'album.dart';
import 'diary.dart';
import 'edition.dart';
import 'print_face.dart';
import 'print_studio.dart';

/// The reveal always uses the printed prefix. Resolve private labels only
/// inside the active library. Missing or removed names fall back to a number.
List<String> _details(BuildContext context, Album album, Award a) {
  final l = AppLocalizations.of(context)!;
  String bag(int index, {bool numbered = false}) {
    final name = album.active ? album.bagNames[a.refs[index]]?.trim() : null;
    return name == null || name.isEmpty
        ? '${l.wbBag} № ${index + 1}'
        : numbered
        ? '№ ${index + 1}  $name'
        : name;
  }

  String date(int day) => dateLabel(context, DateTime(a.at.year, 1, 1 + day));
  String time(int minute) => MaterialLocalizations.of(context).formatTimeOfDay(
    TimeOfDay(hour: minute ~/ 60 % 24, minute: minute % 60),
    alwaysUse24HourFormat: context.read<DateTimeFormatService>().use24Hour(
      MediaQuery.alwaysUse24HourFormatOf(context),
    ),
  );
  String period(int minute, int span) =>
      '${time(minute)} – ${time(minute + span)}';
  String rule() => ruleFor(context, a.design);
  final trail = a.trail;
  final month = a.refs.isEmpty ? null : int.tryParse(a.refs.first);
  return switch (a.no) {
    109 => [l.wbSigned],
    110 => [a.refs.contains('shelf') ? l.wbShelf : l.wbSun],
    111 => [l.wbFirst, dateLabel(context, a.at)],
    153 => [for (final day in trail.toSet()) date(day)],
    154 => [
      if (trail.isNotEmpty)
        '${dateLabel(context, a.at)}  ·  ${l.wbBrew} × ${trail.first}',
    ],
    113 => [
      for (var i = 0; i < a.refs.length && i < trail.length; i++)
        '№ ${i + 1}   ${(album.active ? album.labels[a.refs[i]] : null) ?? l.unknownRecipe}  × ${trail[i]}',
    ],
    114 when month != null && month >= 1 && month <= 12 => [
      DateFormat.MMMM(l.localeName).format(DateTime(a.design.year, month)),
    ],
    41 when a.refs.isNotEmpty => [
      bag(0),
      for (final id in a.refs.skip(1))
        edition[brewerCards[id]]?.instrument ?? id,
    ],
    42 ||
    49 ||
    152 => [for (int i = 0; i < a.refs.length; i++) bag(i, numbered: true)],
    121 || 122 || 123 || 126 || 25 || 46 || 9 => [
      rule(),
      if (trail.isNotEmpty) '${date(trail.first)}  →  ${date(trail.last)}',
    ],
    11 => [rule(), if (trail.isNotEmpty) period(trail.first, 15)],
    12 => [rule(), for (final block in trail) period(block * 240, 240)],
    40 || 43 => [rule()],
    _ when a.design.method != null => [
      for (int i = 0; i < trail.length; i++)
        '№ ${i + 1}   ${doseLabel(trail[i])}',
    ],
    _ => [rule(), for (final day in trail) date(day)],
  };
}

Future<void> reveal(
  BuildContext context,
  Album album,
  Award a, {
  VoidCallback? onReplay,
}) async {
  final l = AppLocalizations.of(context)!;
  final data = _details(context, album, a);
  final stat = switch (a.no) {
    153 || 114 => '${l.wbBrew} ${a.value}',
    154 => '${l.wbDays} ${a.value}',
    _ => a.value,
  };
  int replay = 0;
  bool covered = a.no == 154;
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) {
        void uncover() {
          if (!covered) return;
          onReplay?.call();
          set(() => covered = false);
        }

        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(AppSpacing.base),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  a.design.power,
                  style: AppTextStyles.headline,
                  textAlign: TextAlign.center,
                ),
                Text(a.design.title, style: AppTextStyles.caption),
                const SizedBox(height: AppSpacing.base),
                GestureDetector(
                  excludeFromSemantics: true,
                  onTap: covered ? uncover : null,
                  onHorizontalDragEnd: covered ? (_) => uncover() : null,
                  child: AbilityStage(
                    a,
                    key: ValueKey((replay, covered)),
                    covered: covered,
                  ),
                ),
                const SizedBox(height: AppSpacing.base),
                if (covered)
                  AppElevatedButton(
                    label: l.wbPostmark,
                    icon: Icons.local_post_office_outlined,
                    onPressed: uncover,
                  )
                else
                  LayoutBuilder(
                    builder: (ctx, bounds) {
                      // The 320-unit stage prints each dose at 12 dp. Preserve
                      // reflowing labels when the painting is scaled down.
                      final inArt =
                          a.design.method != null &&
                          bounds.maxWidth >= 320 &&
                          MediaQuery.textScalerOf(ctx).scale(12) <= 12;
                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            stat,
                            style: AppTextStyles.title,
                            textAlign: TextAlign.center,
                            semanticsLabel: inArt
                                ? [stat, ...data].join('. ')
                                : null,
                          ),
                          if (!inArt) ...[
                            const SizedBox(height: AppSpacing.sm),
                            _detailsWrap(ctx, data, live: a.no == 154),
                          ],
                        ],
                      );
                    },
                  ),
                const SizedBox(height: AppSpacing.base),
                Wrap(
                  alignment: WrapAlignment.center,
                  children: [
                    AppTextButton(
                      label: '${l.save} PNG',
                      icon: Icons.download_outlined,
                      onPressed: () => openStudio(ctx, album.diary, card: a),
                    ),
                    AppTextButton(
                      label: l.wbAgain,
                      icon: Icons.replay,
                      onPressed: () {
                        if (a.no != 154) onReplay?.call();
                        set(() {
                          replay++;
                          covered = a.no == 154;
                        });
                      },
                    ),
                  ],
                ),
                AppElevatedButton(
                  label: l.done,
                  onPressed: () => Navigator.pop(ctx),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

Widget _detailsWrap(
  BuildContext ctx,
  List<String> data, {
  required bool live,
}) => Semantics(
  liveRegion: live,
  child: Wrap(
    alignment: WrapAlignment.center,
    spacing: AppSpacing.sm,
    runSpacing: AppSpacing.sm,
    children: [
      for (final text in data)
        DecoratedBox(
          decoration: BoxDecoration(
            color: Theme.of(ctx).colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(AppRadius.chip),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm,
              vertical: AppSpacing.xs,
            ),
            child: Text(
              text,
              style: AppTextStyles.body,
              textAlign: TextAlign.center,
            ),
          ),
        ),
    ],
  ),
);
