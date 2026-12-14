import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:coffee_timer/services/date_time_format_service.dart';
import 'package:coffee_timer/theme/design_tokens.dart';
import 'package:coffee_timer/utils/brew_method_palette.dart';
import 'package:coffee_timer/utils/diary_digest.dart';
import 'package:coffee_timer/utils/icon_utils.dart';
import 'package:coffee_timer/visual/color_schemes.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:provider/provider.dart';

/// The "share this week" image card (audit S07-20): layout W1 of the design
/// pass, with the coloured strip of `brew_method_palette.dart`, rule b for
/// days with two or three methods (A.11, "the one built"), the legend from
/// two methods, and an outlined empty day.
///
/// An export layout of its own, never the on-screen digest card: fixed 360 ×
/// 450 logical pixels, square corners, opaque paper and a fixed light look —
/// every colour is a constant here, so nothing follows the ambient theme.
/// Text does not scale with the system setting (share-cards/NOTES.md, "Rules
/// for both cards"). A test constructs it from a digest and a locale, without
/// the preview sheet.
class WeekShareCard extends StatelessWidget {
  const WeekShareCard({super.key, required this.digest});

  final DiaryWeekDigest digest;

  /// The card's own image-only sizes (share-cards/NOTES.md, "Tokens": layout
  /// constants, not tokens).
  static const double cardWidth = 360;
  static const double cardHeight = 450;

  /// The strip keeps the first pass's cell, 41 × 40 pt (A.11, point 2: seven
  /// cells, six [AppSpacing.xs] gaps across 312 pt of content).
  static const double _dayCellWidth = 41;
  static const double _dayCellHeight = 40;

  /// The legend's small day cell and glyph ("Token mapping": sizes no token
  /// meets — 20 × 20 cell, 13 pt glyph, 6 pt to the name).
  static const double _legendCellSize = 20;
  static const double _legendGlyphSize = 13;
  static const double _legendGap = 6;

  /// Ink at 12 %: the hairline above the fact rows, the same ink the empty
  /// day's outline uses (A.9; the first pass's "Hairline" rule).
  static const Color _hairline = weekEmptyDayOutline;

  /// Muted text of the first pass's proposal (share-cards/NOTES.md,
  /// "Tokens": `Colors.grey.shade700`, 5.68:1 on the paper).
  static const Color _muted = Color(0xFF616161);

  /// The card's ink. `#000`, what the design pass calls ink (A.1).
  static const Color _ink = Colors.black;

  TextStyle get _numeralStyle =>
      AppTextStyles.caption.copyWith(fontWeight: FontWeight.w600, color: _ink);

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context)!;
    final fmtSvc = context.watch<DateTimeFormatService>();
    final localeName = Localizations.localeOf(context).toString();
    // The user's date-format preference applies to the exported card too.
    final dateFormat = DateFormat(
      fmtSvc.datePattern(loc.dateFormat),
      localeName,
    );
    final weekdayFormat = DateFormat.E(localeName);
    final legend = weekLegend(digest.brewsPerMethod);

    return MediaQuery.withNoTextScaling(
      child: Container(
        width: cardWidth,
        height: cardHeight,
        color: AppShareColors.paper,
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              loc.diaryWeekOf(dateFormat.format(digest.weekStart)),
              style: AppTextStyles.itemTitle.copyWith(color: _ink),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              loc.diaryMonthBrews(digest.brewCount),
              style: AppTextStyles.display.copyWith(color: _ink),
            ),
            const SizedBox(height: AppSpacing.sm),
            _weekdayLabels(weekdayFormat),
            const SizedBox(height: AppSpacing.xs),
            _strip(),
            if (legend.methodIds.isNotEmpty) ...[
              // The legend sits 12 pt under the strip, in the band the first
              // pass left empty, so no other row moves (A.8).
              const SizedBox(height: AppSpacing.sm),
              _legend(loc, legend),
            ],
            const Spacer(),
            Container(height: AppStroke.border, color: _hairline),
            const SizedBox(height: AppSpacing.sm),
            if (digest.bestCup case final bestCup?) ...[
              _factRow(
                loc.journeyBestCup,
                '${bestCup.label} ★ ${bestCup.rating.toStringAsFixed(1)}',
                maxLines: 3,
              ),
              const SizedBox(height: AppSpacing.xs),
            ],
            if (digest.topMethodName case final topMethodName?) ...[
              _factRow(loc.diaryWeekTopMethod, topMethodName),
              const SizedBox(height: AppSpacing.xs),
            ],
            if (digest.dialIn case final dialIn?) ...[
              Text(
                loc.diaryDialedIn(dialIn.beanName, dialIn.methodName),
                style: AppTextStyles.body.copyWith(color: _ink),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
            const Spacer(),
            // The brand line is the handle alone, forced left to right so
            // bidi cannot render it as "timercoffeeapp@" under an RTL locale.
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Text(
                  loc.yearlyStats25ShareHandle,
                  textDirection: TextDirection.ltr,
                  style: AppTextStyles.caption.copyWith(color: _ink),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Monday to Sunday weekday labels, one above each cell.
  Widget _weekdayLabels(DateFormat weekdayFormat) {
    final labels = List.generate(
      7,
      (index) => weekdayFormat.format(DateTime(2024, 1, 1 + index)),
    );
    return Row(
      children: [
        for (var i = 0; i < labels.length; i++) ...[
          SizedBox(
            width: _dayCellWidth,
            child: Text(
              labels[i],
              textAlign: TextAlign.center,
              style: AppTextStyles.badge.copyWith(color: _muted),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (i < labels.length - 1) const SizedBox(width: AppSpacing.xs),
        ],
      ],
    );
  }

  /// Seven day cells, Monday to Sunday of the digest's week. Rule b divides a
  /// multi-method day into stripes laid out by `layoutWeekDayCell`; an empty
  /// day is an outline (A.9).
  Widget _strip() {
    return Row(
      children: [
        for (var i = 0; i < digest.brewsPerDay.length; i++) ...[
          SizedBox(
            width: _dayCellWidth,
            height: _dayCellHeight,
            child: _dayCell(i),
          ),
          if (i < digest.brewsPerDay.length - 1)
            const SizedBox(width: AppSpacing.xs),
        ],
      ],
    );
  }

  Widget _dayCell(int dayIndex) {
    final total = digest.brewsPerDay[dayIndex];
    if (total == 0) {
      return DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadius.small),
          border: Border.all(color: weekEmptyDayOutline, width: AppStroke.border),
        ),
      );
    }
    final dayMethods = digest.methodsPerDay[dayIndex];
    final layout = layoutWeekDayCell(
      dayTotal: total,
      dayMethods: dayMethods,
      weekBrewsPerMethod: digest.brewsPerMethod,
      cellWidth: _dayCellWidth,
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.small),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            // Nothing between the stripes: no line, no outline (A.11, point
            // 11) — the fills sit edge to edge and greyscale takes the split.
            child: layout.dividedCell
                ? Row(
                    children: [
                      for (final stripe in layout.stripes)
                        SizedBox(
                          width: stripe.width,
                          child: ColoredBox(
                            color: weekCellTint(
                              stripe.methodId,
                              total,
                              dividedCell: true,
                            ),
                          ),
                        ),
                    ],
                  )
                : ColoredBox(
                    color: weekCellTint(
                      dayMethods.isEmpty ? '' : dayMethods.first.$1,
                      total,
                    ),
                  ),
          ),
          Text('$total', style: _numeralStyle.copyWith(color: layout.numeralColor)),
        ],
      ),
    );
  }

  /// Every method with a colour on the strip, most brewed first; a custom
  /// method joins with the neutral cell and the generic glyph (A.8).
  Widget _legend(AppLocalizations loc, WeekLegend legend) {
    return Wrap(
      spacing: AppSpacing.base,
      runSpacing: AppSpacing.xs,
      children: [
        for (final methodId in legend.methodIds)
          _legendEntry(
            methodId,
            digest.methodNamesById[methodId] ?? methodId,
          ),
        if (legend.overflowCount > 0)
          SizedBox(
            height: _legendCellSize,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                loc.shareCardLegendMore(legend.overflowCount),
                style: AppTextStyles.badge.copyWith(color: _ink),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
      ],
    );
  }

  Widget _legendEntry(String methodId, String name) {
    final glyph = getIconByBrewingMethod(methodId).icon;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.small),
          child: SizedBox(
            width: _legendCellSize,
            height: _legendCellSize,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Positioned.fill(
                  // The legend cell holds the 4+ fill (A.8).
                  child: ColoredBox(color: weekCellTint(methodId, 4)),
                ),
                Icon(glyph, size: _legendGlyphSize, color: _ink),
              ],
            ),
          ),
        ),
        const SizedBox(width: _legendGap),
        Flexible(
          child: Text(
            name,
            style: AppTextStyles.badge.copyWith(color: _ink),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  /// A label on the left, the value right-aligned — "Best cup" and "Most
  /// used method".
  Widget _factRow(String label, String value, {int maxLines = 1}) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: AppTextStyles.caption.copyWith(color: _muted)),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: AppTextStyles.itemTitle.copyWith(color: _ink),
            maxLines: maxLines,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}
