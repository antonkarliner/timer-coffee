import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../l10n/app_localizations.dart';
import '../theme/design_tokens.dart';
import '../widgets/base_buttons.dart';
import 'album.dart';
import 'diary.dart';
import 'earn.dart';
import 'edition.dart';
import 'print_face.dart';
import 'print_studio.dart';
import 'scene_art.dart';

/// The reveal always uses the printed prefix. Resolve private labels only
/// inside the active library. Missing or removed names fall back to a number.
Future<void> reveal(BuildContext context, Album album, Award a) async {
  final l = AppLocalizations.of(context)!;
  String bag(int index) =>
      album.bagNames[a.refs[index]] ?? ('${l.wbBag} № ${index + 1}');
  String date(int day) => dateLabel(context, DateTime(a.at.year, 1, 1 + day));
  final data = switch (a.no) {
    109 => [l.wbSigned, l.wbCritic, '🐾'],
    110 => [a.refs.contains('shelf') ? l.wbShelf : l.wbSun],
    153 => ['${l.wbBrew} ${a.value}', for (final day in a.trail) date(day)],
    154 => [
      '${l.wbDays} ${a.value}',
      if (a.trail.isNotEmpty)
        '${dateLabel(context, a.at)}  ·  ${l.wbBrew} × ${a.trail.first}',
    ],
    113 => [
      for (var i = 0; i < a.refs.length && i < a.trail.length; i++)
        '№ ${i + 1}   ${album.labels[a.refs[i]] ?? l.unknownRecipe}  × ${a.trail[i]}',
    ],
    114 when a.refs.isNotEmpty && int.tryParse(a.refs.first) != null => [
      DateFormat.MMMM(
        l.localeName,
      ).format(DateTime(2025, int.parse(a.refs.first))),
      a.value,
    ],
    41 when a.refs.isNotEmpty => [
      bag(0),
      for (final id in a.refs.skip(1))
        edition[brewerCards[id]]?.instrument ?? id,
    ],
    42 || 49 || 152 => [for (int i = 0; i < a.refs.length; i++) bag(i)],
    121 || 122 || 123 || 126 || 25 || 46 => [
      if (a.trail.isNotEmpty)
        '${date(a.trail.first)}  →  ${date(a.trail.last)}',
      a.value,
    ],
    11 || 12 || 7 || 111 => [ruleFor(context, a.design), a.value],
    _ =>
      a.design.method != null || a.no == 40 || a.no == 43
          ? [
              for (final dose in a.trail)
                if (dose > 0) '${grams(dose / 10)} g',
            ]
          : [for (final day in a.trail) date(day)],
  };
  int replay = 0;
  bool covered = a.no == 154;
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.base),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(a.design.power, style: AppTextStyles.headline),
              Text(a.design.title, style: AppTextStyles.caption),
              const SizedBox(height: AppSpacing.base),
              TweenAnimationBuilder<double>(
                key: ValueKey(replay),
                tween: Tween(begin: 0, end: 1),
                duration: MediaQuery.disableAnimationsOf(ctx)
                    ? Duration.zero
                    : const Duration(milliseconds: 1250),
                builder: (_, t, child) => Column(
                  children: [
                    SizedBox.square(
                      dimension: 184,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          ClipOval(
                            child: Image.asset(a.design.art, fit: BoxFit.cover),
                          ),
                          if (a.no == 110 || a.design.gold)
                            ClipOval(
                              child: CustomPaint(
                                painter: Sky(a.trail, t, foil: true),
                              ),
                            ),
                          if (a.no == 109)
                            Align(
                              alignment: Alignment.bottomRight,
                              child: Transform.scale(
                                scale: t * 1.6,
                                child: const CollectorSeal('🐾'),
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (a.design.gold && a.no != 152)
                      Padding(
                        padding: const EdgeInsets.all(AppSpacing.sm),
                        child: Wrap(
                          alignment: WrapAlignment.center,
                          children: [
                            for (int i = 0; i < a.trail.length; i++)
                              Icon(
                                Icons.star,
                                size: AppIconSize.small,
                                color: i < t * a.trail.length
                                    ? Colors.amber
                                    : Theme.of(ctx).dividerColor,
                              ),
                          ],
                        ),
                      ),
                    const SizedBox(height: AppSpacing.base),
                    if (covered)
                      GestureDetector(
                        onHorizontalDragEnd: (_) => set(() => covered = false),
                        child: AppElevatedButton(
                          label: l.wbPostmark,
                          icon: Icons.local_post_office_outlined,
                          onPressed: () => set(() => covered = false),
                        ),
                      )
                    else
                      Wrap(
                        alignment: WrapAlignment.center,
                        spacing: AppSpacing.sm,
                        runSpacing: AppSpacing.sm,
                        children: [
                          for (int i = 0; i < data.length; i++)
                            Opacity(
                              opacity: (t * 2 - i / data.length).clamp(0, 1),
                              child: Transform.translate(
                                offset: Offset(0, (1 - t) * 18),
                                child: Chip(label: Text(data[i])),
                              ),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.base),
              AppTextButton(
                label: '${l.save} PNG',
                icon: Icons.download_outlined,
                onPressed: () => openStudio(ctx, album.diary, card: a),
              ),
              AppTextButton(
                label: l.wbAgain,
                icon: Icons.replay,
                onPressed: () => set(() {
                  replay++;
                  covered = a.no == 154;
                }),
              ),
              AppElevatedButton(
                label: l.done,
                onPressed: () => Navigator.pop(ctx),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
