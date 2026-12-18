import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:provider/provider.dart';

import '../l10n/app_localizations.dart';
import '../services/date_time_format_service.dart';
import '../theme/design_tokens.dart';
import '../widgets/base_buttons.dart';
import 'abilities/stage.dart' show doseLabel;
import 'diary.dart';
import 'edition.dart';
import 'earn.dart';
import 'scene_art.dart';

String dateLabel(BuildContext context, DateTime at) {
  final l = AppLocalizations.of(context)!;
  final fmt = context.read<DateTimeFormatService>();
  return DateFormat(fmt.datePattern(l.dateFormat), l.localeName).format(at);
}

String abilityName(AppLocalizations l, Design d) => switch (d.no) {
  25 => l.wbTwentyCups,
  112 => l.explore,
  138 => l.wbFlipPot,
  _ => d.power,
};

// Keep the edition's names as print captions and reveal titles. On either
// face, give the player a localized action when the name is English-only.
String abilityAction(AppLocalizations l, Design d) => switch (d.no) {
  25 || 112 || 138 => abilityName(l, d),
  _ => l.localeName == 'en' ? d.power : l.wbPlayAnimation,
};

String ruleFor(BuildContext context, Design d) {
  final l = AppLocalizations.of(context)!;
  final time = context.read<DateTimeFormatService>().use24Hour(
    MediaQuery.alwaysUse24HourFormatOf(context),
  );
  String hour(int h) => MaterialLocalizations.of(
    context,
  ).formatTimeOfDay(TimeOfDay(hour: h, minute: 0), alwaysUse24HourFormat: time);
  String number(int n) => NumberFormat.decimalPattern(l.localeName).format(n);
  if (d.method != null) {
    return switch (d.instrument) {
      'Espresso' => l.wbEspresso,
      'Cupping' => l.wbCupping,
      'Batch Brew' => l.wbBatch,
      'Fellow Stagg' => l.wbRuleStagg,
      _ => l.wbRuleMethod(d.instrument!),
    };
  }
  return switch (d.no) {
    1 => l.wbRuleEarly(hour(8)),
    2 => l.wbRuleLate(hour(20)),
    3 => l.wbRuleWindow(hour(12), hour(14)),
    4 => l.wbRuleWindow(hour(15), hour(17)),
    5 => l.wbSaturday,
    6 => l.wbSunday,
    7 => l.wbRule7,
    8 => l.wbRule8,
    9 => l.wbRuleWeekend,
    10 => l.wbRuleWeekday(hour(9)),
    11 => l.wbRule11,
    12 => l.wbRule12,
    25 || 126 => l.wbRuleRecipe(number(d.no == 25 ? 20 : 100)),
    40 => l.wbRule40,
    41 => l.wbRuleTriptych,
    42 => l.wbRuleControl,
    43 => l.wbRule43,
    46 => l.wbRule46,
    49 => l.wbRule49,
    109 || 110 => l.wbEdition,
    111 => l.wbRuleFirst,
    112 => l.wbRuleScout(l.beans, l.explore),
    113 ||
    114 ||
    153 ||
    154 => l.wbLegacyRule(NumberFormat('0', l.localeName).format(d.year)),
    121 || 122 => l.wbRuleStreak(number(d.no == 121 ? 50 : 100)),
    123 => l.wbRuleYear,
    152 => l.wbRuleShelf,
    _ => '',
  };
}

String skyNote(AppLocalizations l, Award award) => award.refs.contains('shelf')
    ? l.wbShelf
    : award.trail.isEmpty
    ? l.wbSeat
    : l.wbStarDays;

/// Only the numbers on the original print are used here. In particular
/// older awards can have inconsistent decimal text or a directional arrow.
String cardStat(BuildContext context, Award a) {
  final l = AppLocalizations.of(context)!;
  // Old snapshots keep a fixed delimiter. Localize only after parsing.
  return _stat(context, a, l).replaceAll(' · ', l.summarySeparator);
}

String _stat(BuildContext context, Award a, AppLocalizations l) {
  final trail = a.trail;
  final value = a.value;
  String number(int n) => NumberFormat.decimalPattern(l.localeName).format(n);
  if (a.design.method != null) {
    final dose = trail.isEmpty
        ? (value.contains(' · ') ? value.split(' · ').last : null)
        : switch (medianDose(trail)) {
            final String g => '$g g',
            null => null,
          };
    return [
      '${number(5)} × ${a.design.instrument}',
      if (dose != null) '${l.wbMedianDose} ${dose.replaceAll(' g', '\u00a0g')}',
    ].join('\n');
  }
  switch (a.no) {
    case 1:
      final cups = int.tryParse(
        RegExp(r'· (\d+)').firstMatch(value)?.group(1) ?? '',
      );
      return cups == null ? value : l.wbEarlyTotal(number(cups));
    case 9:
      return '${l.wbWeekendDays} · $value';
    case 11:
      return '${l.wbDay} · ${number(15)}';
    case 40:
      return trail.length == 3 ? doseSummary(trail) : value;
    case 41:
      return l.wbOneBag;
    case 42:
      return l.wbFiveBags;
    case 43:
      if (trail.length != 2) return value.replaceAll(' → ', ' · ');
      final ratio = value.split(' · ').last;
      final pair = doseSummary(trail);
      return ratio.startsWith('1∶') ? '$pair · $ratio' : pair;
    case 113:
      return '${l.wbTopRecipe} · ${l.wbBrew} $value';
    case 114:
      final month = int.tryParse(a.refs.firstOrNull ?? '');
      final name = month != null && month >= 1 && month <= 12
          ? DateFormat.MMMM(l.localeName).format(DateTime(a.at.year, month))
          : '';
      return '${l.wbPeakMonth}\n$name · ${l.wbBrew} $value';
    case 154 when trail.isNotEmpty:
      return '${l.wbPeakDay}\n${dateLabel(context, a.at)} · ${l.wbBrew} × ${number(trail.first)}';
    case 25 || 126 || 153:
      return '${l.wbBrew} $value';
    case 2 || 3 || 4 || 5 || 6 || 8 || 10 || 121 || 122 || 123
        when trail.isNotEmpty:
      return '${l.wbDays} · ${number(trail.length)}';
    default:
      return value;
  }
}

/// Tell the story of this particular print, using only the facts frozen at
/// issue. Live recipe and bag names stay inside the private ability sheet.
String _memory(BuildContext context, Award a) {
  final l = AppLocalizations.of(context)!;
  final trail = a.trail;
  String day(int i) => dateLabel(context, DateTime(a.at.year, 1, i + 1));
  String span() => trail.isEmpty
      ? a.value
      : trail.first == trail.last
      ? day(trail.first)
      : '${day(trail.first)}  –  ${day(trail.last)}';
  String clock(int minute) => MaterialLocalizations.of(context).formatTimeOfDay(
    TimeOfDay(hour: minute ~/ 60 % 24, minute: minute % 60),
    alwaysUse24HourFormat: context.read<DateTimeFormatService>().use24Hour(
      MediaQuery.alwaysUse24HourFormatOf(context),
    ),
  );
  return switch (a.no) {
    7 => l.wbSleepDetail,
    8 when trail.isNotEmpty => trail.map(day).join('\n'),
    11 when trail.isNotEmpty =>
      '${clock(trail.first)} – ${clock(trail.first + 15)}',
    12 when trail.isNotEmpty =>
      trail
          .map((i) => '${clock(i * 240)} – ${clock((i + 1) * 240)}')
          .join('\n'),
    1 ||
    2 ||
    3 ||
    4 ||
    5 ||
    6 ||
    9 ||
    10 ||
    25 ||
    46 ||
    121 ||
    122 ||
    123 ||
    126 => span(),
    41 when a.refs.length > 1 =>
      a.refs
          .skip(1)
          .map((id) => edition[brewerCards[id]]?.instrument ?? id)
          .join(l.summarySeparator),
    49 || 152 when a.refs.isNotEmpty =>
      '${l.wbBag}${l.summarySeparator}${NumberFormat.decimalPattern(l.localeName).format(a.refs.length)}',
    109 => l.wbFigStory,
    110 => skyNote(l, a),
    111 => l.wbFirst,
    112 => l.wbFeather,
    113 when trail.isNotEmpty => [
      for (int i = 0; i < trail.length; i++)
        '№ ${i + 1}${l.summarySeparator}${l.wbBrew}  ${trail[i]}',
    ].join('\n'),
    114 => l.wbMailStory,
    153 => a.singleShift ? '${l.wbApprentice} ${l.wbJustOne}' : l.wbApprentice,
    154 => '${l.wbPostmaster}\n${l.wbDays} ${a.value}',
    _ when a.design.method != null && trail.isNotEmpty =>
      trail.map(doseLabel).join(l.summarySeparator),
    _ => cardStat(context, a),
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
    this.onAbility,
    this.forExport = false,
  });
  final Award award;
  final bool back, stats, mini, forExport;
  final VoidCallback? onAbility;
  final String seal;
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final d = award.design,
        metal = Color(award.design.foil),
        ink = Color(award.design.ink);
    final rule = ruleFor(context, d);
    final earned = !stats
        ? ''
        : switch (d.no) {
            113 || 114 || 154 => l.wbArchiveYear(
              NumberFormat('0', l.localeName).format(d.year),
            ),
            _ => l.wbEarned(dateLabel(context, award.at)),
          };
    final power = abilityName(l, d);
    final memory = back && stats ? _memory(context, award) : '';
    final result = !stats
        ? ''
        : back && d.no == 113
        ? l.wbPodiumHeading
        : cardStat(context, award);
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
      label: back ? null : [d.title, rule, if (stats) earned].join('. '),
      excludeSemantics: !back,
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
                        art(140),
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
                        if (stats && result.isNotEmpty && result != memory)
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxHeight: 80),
                            child: line(result, 22, gold: true, lines: 3),
                          ),
                        Expanded(child: line(memory, 19, lines: 6)),
                        if (onAbility != null)
                          AppElevatedButton(
                            label: abilityAction(l, d),
                            icon: d.no == 112
                                ? Icons.explore_outlined
                                : Icons.play_arrow_rounded,
                            foregroundColor: ink,
                            backgroundColor: metal,
                            height: 64,
                            onPressed: onAbility,
                          )
                        else
                          line('✦  $power', 23, italic: true, gold: true),
                      ] else if (stats && forExport) ...[
                        // Fit the entire caption together so a long translated
                        // result cannot push the rule or date off the print.
                        Expanded(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                line(rule, 20, lines: 6),
                                line(result, 17, italic: true, lines: 2),
                                line(earned, 17, gold: true, lines: 2),
                              ],
                            ),
                          ),
                        ),
                      ] else ...[
                        Expanded(child: line(rule, 20, lines: 6)),
                        if (stats)
                          line(earned, 17, gold: true, lines: 2)
                        else
                          line('✦  $power', 20, italic: true, gold: true),
                      ],
                      const SizedBox(height: AppSpacing.sm),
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
