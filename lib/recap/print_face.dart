import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:provider/provider.dart';

import '../l10n/app_localizations.dart';
import '../services/date_time_format_service.dart';
import '../theme/design_tokens.dart';
import 'diary.dart';
import 'edition.dart';
import 'scene_art.dart';

String dateLabel(BuildContext context, DateTime at) {
  final l = AppLocalizations.of(context)!;
  final fmt = context.read<DateTimeFormatService>();
  return DateFormat(fmt.datePattern(l.dateFormat), l.localeName).format(at);
}

String ruleFor(BuildContext context, Design d) {
  final l = AppLocalizations.of(context)!;
  final time = context.read<DateTimeFormatService>().use24Hour(
    MediaQuery.alwaysUse24HourFormatOf(context),
  );
  String hour(int h) => MaterialLocalizations.of(
    context,
  ).formatTimeOfDay(TimeOfDay(hour: h, minute: 0), alwaysUse24HourFormat: time);
  final days = l.wbDay, first = l.wbFirst, recipe = l.wbRecipe, bag = l.wbBag;
  final different = l.wbDifferent;
  final week = DateFormat.EEEE(l.localeName);
  if (d.method != null) return '${l.wbBrew} × 5  ·  ${d.instrument!}';
  return switch (d.no) {
    1 => '$days × 10   ·   < ${hour(8)}',
    2 => '$days × 10   ·   ≥ ${hour(20)}',
    3 => '$days × 12   ·   ${hour(12)} – ${hour(14)}',
    4 => '$days × 12   ·   ${hour(15)} – ${hour(17)}',
    5 => '${week.format(DateTime(2026, 1, 3))} × 8',
    6 => '${week.format(DateTime(2026, 1, 4))} × 8',
    7 => l.wbRule7,
    8 => l.wbRule8,
    9 => '${l.wbWeekend} ≥ 70%   ·   ${l.wbDays} ≥ 10',
    10 => '${l.wbCalendar} × 15   ·   $first < ${hour(9)}',
    11 => l.wbRule11,
    12 => l.wbRule12,
    25 ||
    126 => '$recipe × 1   ·   ${l.wbBrew}${d.no == 25 ? ' × 20' : ' × 100'}',
    40 => l.wbRule40,
    41 => '$bag × 1   ·   ${l.diaryMethods} × 3',
    42 => '$recipe × 1   ·   $different · $bag × 5',
    43 => l.wbRule43,
    46 => l.wbRule46,
    49 => l.wbRule49,
    109 || 110 => l.wbEdition,
    111 => '$first · 2026',
    112 => '${l.wbFeather} · ${l.forYouTitle}',
    113 || 114 || 153 || 154 => '${d.year} · ${l.wbBrew} ≥ 1',
    121 || 122 => l.wbStreak + (d.no == 121 ? ' × 50' : ' × 100'),
    123 => '${l.wbDays} × 250',
    152 => '${l.wbBags} × 24',
    _ => '',
  };
}

/// The exact same face is rendered in the pack, album and export preview.
/// The fixed design coordinate system scales as a whole. Accessible labels
/// and the surrounding reflowing controls are independent of its typography.
class PrintFace extends StatelessWidget {
  const PrintFace(
    this.award, {
    super.key,
    this.back = false,
    this.stats = true,
    this.seal = '',
    this.mini = false,
  });
  final Award award;
  final bool back, stats, mini;
  final String seal;
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final d = award.design,
        metal = Color(award.design.foil),
        ink = Color(award.design.ink);
    final rule = ruleFor(context, d);
    Widget line(
      String text,
      double size, {
      bool italic = false,
      bool gold = false,
      int lines = 1,
    }) => FittedBox(
      fit: BoxFit.scaleDown,
      child: SizedBox(
        width: 314,
        child: Text(
          text,
          style: AppTextStyles.title.copyWith(
            color: gold ? metal : cream,
            fontFamily: italic ? 'serif' : null,
            fontSize: size,
            height: 1.15,
            fontStyle: italic ? FontStyle.italic : FontStyle.normal,
          ),
          textAlign: TextAlign.center,
          maxLines: lines == 1 ? 1 : null,
          overflow: lines == 1 ? TextOverflow.ellipsis : null,
        ),
      ),
    );
    Widget art(double side) => SizedBox.square(
      dimension: side,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(back ? side / 2 : AppRadius.large),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Image.asset(d.art, fit: BoxFit.cover, cacheWidth: mini ? 300 : 960),
            if (d.no == 110)
              CustomPaint(
                painter: Sky(
                  stats ? award.trail : List.generate(12, (j) => j),
                  1,
                  foil: true,
                ),
              ),
          ],
        ),
      ),
    );
    return Semantics(
      label: [d.title, rule, if (stats) award.value].join('. '),
      excludeSemantics: true,
      child: AspectRatio(
        aspectRatio: 3 / 5,
        child: FittedBox(
          child: MediaQuery.withNoTextScaling(
            child: Container(
              width: 360,
              height: 600,
              padding: const EdgeInsets.all(AppSpacing.xs),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    metal,
                    cream,
                    metal,
                    if (d.no == 110) const Color(0xff77c7ec),
                    metal,
                  ],
                ),
                borderRadius: BorderRadius.circular(AppRadius.large),
              ),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: ink,
                  borderRadius: BorderRadius.circular(AppRadius.card),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.base,
                    vertical: AppSpacing.sm,
                  ),
                  child: Column(
                    children: [
                      SizedBox(
                        height: 32,
                        child: line(
                          '№ ${d.number}  /  ${d.year}     ✦     ${d.grade}',
                          14,
                          gold: true,
                        ),
                      ),
                      if (!back)
                        art(320)
                      else ...[
                        const SizedBox(height: AppSpacing.lg),
                        art(158),
                        const SizedBox(height: AppSpacing.base),
                        line(d.group, 18, gold: true),
                      ],
                      SizedBox(
                        height: 55,
                        child: Row(
                          children: [
                            if (d.method != null)
                              Image.asset(
                                'assets/recap26/mark-${d.number}.webp',
                                width: 44,
                              ),
                            Expanded(child: line(d.title, 33, italic: true)),
                          ],
                        ),
                      ),
                      Divider(color: metal, height: AppSpacing.sm),
                      if (back) ...[
                        const Spacer(),
                        line(l.wbEarn, 19, gold: true),
                        Expanded(flex: 5, child: line(rule, 22, lines: 6)),
                        line('✦  ${d.power}', 23, italic: true, gold: true),
                        const Spacer(),
                      ] else ...[
                        if (stats) ...[
                          line(award.value, 19, italic: true),
                          line(dateLabel(context, award.at), 14, gold: true),
                        ] else
                          line('✦  ${d.power}', 20, italic: true, gold: true),
                        const SizedBox(height: AppSpacing.xs),
                        line(l.wbEarn, 14, gold: true),
                        Expanded(child: line(rule, 16, lines: 4)),
                      ],
                      Divider(color: metal, height: AppSpacing.xs),
                      SizedBox(
                        height: 42,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Flexible(
                              flex: 4,
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Row(
                                  children: [
                                    CircleAvatar(
                                      radius: 15,
                                      backgroundColor: metal,
                                      child: Transform.scale(
                                        scale: 1.32,
                                        child: Image.asset(
                                          'assets/icons/app_icon_1024.png',
                                          cacheWidth: 128,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: AppSpacing.xs),
                                    Text(
                                      'Timer.Coffee',
                                      style: AppTextStyles.itemTitle.copyWith(
                                        color: metal,
                                        fontFamily: 'serif',
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            if (seal.isEmpty)
                              Text('✦', style: TextStyle(color: metal))
                            else
                              CollectorSeal(seal),
                            Flexible(
                              flex: 3,
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  'WILD BREWS',
                                  style: AppTextStyles.caption.copyWith(
                                    color: metal,
                                    letterSpacing: 1,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class CollectorSeal extends StatelessWidget {
  const CollectorSeal(this.initials, {super.key});
  final String initials;
  @override
  Widget build(BuildContext context) => CircleAvatar(
    backgroundColor: brass,
    radius: 20,
    child: CircleAvatar(
      radius: 18,
      backgroundColor: const Color(0xff9a302b),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xs),
        child: FittedBox(
          child: Text(
            initials,
            style: AppTextStyles.itemTitle.copyWith(
              color: cream,
              fontFamily: 'serif',
            ),
          ),
        ),
      ),
    ),
  );
}
