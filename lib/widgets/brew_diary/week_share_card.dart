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
/// multi-method days (A.11, "the one built"), the legend from two methods,
/// and an outlined empty day.
///
/// An export layout of its own, never the on-screen digest card: 360 logical
/// pixels wide and [cardHeight] tall, square corners, opaque paper and a
/// fixed light look — every colour is a constant here, so nothing follows the
/// ambient theme. Text does not scale with the system setting
/// (share-cards/NOTES.md, "Rules for both cards"). A test constructs it from a
/// digest and a locale, without the preview sheet.
class WeekShareCard extends StatelessWidget {
  const WeekShareCard({super.key, required this.digest});

  final DiaryWeekDigest digest;

  /// The card's own image-only sizes (share-cards/NOTES.md, "Tokens": layout
  /// constants, not tokens).
  static const double cardWidth = 360;

  /// The design's height, and the least the card is: see [build] for when it
  /// is taller.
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

  /// The most a legend entry or its count may take: half of the 312 pt of
  /// content, less its share of the column gap. Two fit on a line, so the
  /// legend's four items never take more than the two lines the height leaves
  /// them; a long name ends in an ellipsis inside its half.
  static const double _legendSlotWidth =
      (cardWidth - 2 * AppSpacing.lg - _legendColumnGap) / 2;

  /// Gaps the mock draws that no token meets (12 pt is between `sm` and
  /// `base`): 12 under the count before the weekday labels
  /// (`.strip{margin-top:12px}`), 12 under the strip before the legend and
  /// 12 between two legend entries on a line (`.legend{margin-top:12px;
  /// gap:4px 12px}`).
  static const double _stripTopGap = 12;
  static const double _legendTopGap = 12;
  static const double _legendColumnGap = 12;

  /// The mock's two blocks carry their own padding (`.blk{padding:8px 0}`)
  /// and each fact row its own (`.kv{padding:4px 0}`): the first block
  /// starts and ends with [AppSpacing.sm], a fact row is
  /// [AppSpacing.xs] away from whatever is above and below it.
  static const double _blockPadding = AppSpacing.sm;
  static const double _factRowPadding = AppSpacing.xs;

  /// Between the best cup's name and its rating (`.kv .v{gap:6px}`); a size
  /// no token meets.
  static const double _factValueGap = 6;

  /// The most a fact row's label takes, 52 % of the content: the value gets
  /// the rest (`.kv .k{flex:none; max-width:52%}`), so a long label in any
  /// language ends in an ellipsis and never crowds its value out.
  static const double _factLabelMaxWidth =
      (cardWidth - 2 * AppSpacing.lg) * 0.52;

  /// Ink at 12 %: the hairline above the fact rows, the same ink the empty
  /// day's outline uses (A.9; the first pass's "Hairline" rule).
  static const Color _hairline = weekEmptyDayOutline;

  /// Muted text of the first pass's proposal (share-cards/NOTES.md,
  /// "Tokens": `Colors.grey.shade700`, 5.68:1 on the paper).
  static const Color _muted = Color(0xFF616161);

  /// The card's ink. `#000`, what the design pass calls ink (A.1).
  static const Color _ink = Colors.black;

  /// The mock's line height: the system font's own (`line-height: normal`,
  /// about 1.2 of the size), and 1.3 for the dial-in (`.c-dial`). A [Text]
  /// merges its style with the theme's body text, whose line height is 1.43;
  /// unset, the card's lines would be a fifth taller than the design's and
  /// its longest card 50 pt past the 450. The mock sets no letter spacing
  /// either (`.card{letter-spacing:0}`); the theme's body text has 0.25.
  static const double _lineHeight = 1.2;
  static const double _dialInLineHeight = 1.3;

  /// An app text style as the card draws it: in [color] (ink by default), at
  /// the mock's line height and letter spacing.
  static TextStyle _cardStyle(
    TextStyle style, {
    Color color = _ink,
    double height = _lineHeight,
  }) => style.copyWith(
    color: color,
    height: height,
    letterSpacing: 0,
  );

  /// A day cell's numeral: the badge style as it is (12 pt, weight 500, as
  /// the mock's `.cell`), in ink.
  TextStyle get _numeralStyle =>
      _cardStyle(AppTextStyles.badge, height: 1.0);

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
    // Counts and the rating in the locale's digits and decimal sign, as the
    // month strip writes its rating.
    final countFormat = NumberFormat.decimalPattern(localeName);
    final ratingFormat = NumberFormat('0.0', localeName);
    // The seven day cells' rule-b layouts, computed once: the strip draws
    // them, and the legend's set reads the same layouts.
    final dayLayouts = List<WeekDayCellLayout?>.generate(
      digest.brewsPerDay.length,
      (index) => digest.brewsPerDay[index] == 0
          ? null
          : layoutWeekDayCell(
              dayTotal: digest.brewsPerDay[index],
              dayMethods: digest.methodsPerDay[index],
              // The tie rule reads the week's top by name, as the row counts.
              isWeekTop: (methodId) =>
                  digest.topMethodName != null &&
                  digest.methodNamesById[methodId]?.trim() ==
                      digest.topMethodName,
              cellWidth: _dayCellWidth,
            ),
    );
    // The legend lists what the strip paints (A.11, rule 4): a day rule b
    // cannot divide is drawn in one colour, so a method brewed only inside
    // it has no colour anywhere and no entry. The digest's insertion order
    // is kept — the legend's last tie-break.
    final paintedIds = <String>{
      for (final layout in dayLayouts) ...[
        // Null-aware elements: an empty day adds nothing.
        ?layout?.leadMethodId,
        ...?layout?.stripes.map((stripe) => stripe.methodId),
      ],
    };
    final legend = weekLegend({
      for (final entry in digest.brewsPerMethod.entries)
        if (paintedIds.contains(entry.key)) entry.key: entry.value,
    }, methodsInWeek: digest.brewsPerMethod.values.where((c) => c > 0).length);

    // The mock's two blocks (`.blk{padding:8px 0}`), each with its own
    // padding, and its footer: the brand line.
    final topBlock = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: _blockPadding),
        Text(
          loc.diaryWeekOf(dateFormat.format(digest.weekStart)),
          style: _cardStyle(AppTextStyles.itemTitle),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(
          loc.diaryMonthBrews(digest.brewCount),
          style: _cardStyle(AppTextStyles.display),
        ),
        const SizedBox(height: _stripTopGap),
        _weekdayLabels(weekdayFormat),
        const SizedBox(height: AppSpacing.xs),
        _strip(countFormat, dayLayouts),
        if (legend.methodIds.isNotEmpty) ...[
          const SizedBox(height: _legendTopGap),
          _legend(loc, legend),
        ],
        const SizedBox(height: _blockPadding),
      ],
    );
    final factsBlock = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(height: AppStroke.border, color: _hairline),
        const SizedBox(height: AppSpacing.base),
        if (digest.bestCup case final bestCup?)
          _factRow(
            loc.journeyBestCup,
            _bestCupValue(bestCup, ratingFormat),
          ),
        if (digest.topMethodName case final topMethodName?)
          _factRow(
            loc.diaryWeekTopMethod,
            Text(
              topMethodName,
              textAlign: TextAlign.end,
              style: _cardStyle(AppTextStyles.itemTitle),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        if (digest.dialIn case final dialIn?)
          // 8 pt above the "Dialed in …" line (`.c-dial{margin-top:8px}`).
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: Text(
              loc.diaryDialedIn(dialIn.beanName, dialIn.methodName),
              style: _cardStyle(
                AppTextStyles.body,
                height: _dialInLineHeight,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        const SizedBox(height: _blockPadding),
      ],
    );

    return MediaQuery.withNoTextScaling(
      child: Container(
        width: cardWidth,
        // 360 × 450, and taller only where the content needs it. The tallest
        // card the rules allow — three lines in the best cup, two in the
        // dial-in, two in the legend — still fits. A line more and the card
        // grows, and the image with it: at a fixed height the surplus would
        // lie below the card's edge, outside the shared image, and take the
        // brand line with it.
        constraints: const BoxConstraints(minHeight: cardHeight),
        color: AppShareColors.paper,
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          // The mock spreads its three parts over the height
          // (`justify-content: space-between`): the one free space is halved
          // into two equal gaps.
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            topBlock,
            factsBlock,
            // The brand line is the handle alone, forced left to right so
            // bidi cannot render it as "timercoffeeapp@" under an RTL locale.
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Text(
                  loc.yearlyStats25ShareHandle,
                  textDirection: TextDirection.ltr,
                  style: _cardStyle(AppTextStyles.caption),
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
              style: _cardStyle(AppTextStyles.badge, color: _muted),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (i < labels.length - 1) const SizedBox(width: AppSpacing.xs),
        ],
      ],
    );
  }

  /// Seven day cells, Monday to Sunday of the digest's week, laid out by
  /// [build] once. Rule b divides a multi-method day into stripes; an empty
  /// day is an outline (A.9).
  Widget _strip(NumberFormat countFormat, List<WeekDayCellLayout?> dayLayouts) {
    return Row(
      children: [
        for (var i = 0; i < digest.brewsPerDay.length; i++) ...[
          SizedBox(
            width: _dayCellWidth,
            height: _dayCellHeight,
            child: _dayCell(i, countFormat, dayLayouts[i]),
          ),
          if (i < digest.brewsPerDay.length - 1)
            const SizedBox(width: AppSpacing.xs),
        ],
      ],
    );
  }

  Widget _dayCell(
    int dayIndex,
    NumberFormat countFormat,
    WeekDayCellLayout? layout,
  ) {
    final total = digest.brewsPerDay[dayIndex];
    if (total == 0 || layout == null) {
      return DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadius.small),
          border: Border.all(
            color: weekEmptyDayOutline,
            width: AppStroke.border,
          ),
        ),
      );
    }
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
                    // Left to right in every locale: rule b puts the lead
                    // from the left (A.11, point 3). The strip mirrors with
                    // the weekday labels above it; the stripes in a cell do
                    // not.
                    textDirection: TextDirection.ltr,
                    // Stretch: a Row gives its children a loose height, and a
                    // `ColoredBox` without a child would take none — every
                    // stripe must be as tall as the cell.
                    crossAxisAlignment: CrossAxisAlignment.stretch,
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
                // One colour for a day of one method, and for a day whose
                // stripes could not keep the minimum (eleven methods or more
                // in a 41 pt cell): the lead's.
                : ColoredBox(
                    color: weekCellTint(layout.leadMethodId ?? '', total),
                  ),
          ),
          Text(
            countFormat.format(total),
            style: _numeralStyle.copyWith(color: layout.numeralColor),
          ),
        ],
      ),
    );
  }

  /// Every method with a colour on the strip, most brewed first; a custom
  /// method joins with the neutral cell and the generic glyph (A.8). Each
  /// entry and the count take half a line at most ([_legendSlotWidth]).
  Widget _legend(AppLocalizations loc, WeekLegend legend) {
    return Wrap(
      spacing: _legendColumnGap,
      runSpacing: AppSpacing.xs,
      children: [
        for (final methodId in legend.methodIds)
          _legendSlot(
            _legendEntry(methodId, digest.methodNamesById[methodId] ?? methodId),
          ),
        if (legend.overflowCount > 0)
          _legendSlot(
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                loc.shareCardLegendMore(legend.overflowCount),
                style: _cardStyle(AppTextStyles.badge, height: 1.0),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
      ],
    );
  }

  /// One legend item: a small day cell, as tall as the legend's line, and no
  /// wider than its half of that line.
  Widget _legendSlot(Widget child) {
    return SizedBox(
      height: _legendCellSize,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: _legendSlotWidth),
        child: child,
      ),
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
                  // The 4+ fill (A.8); an unknown method's is the neutral's darkest step (68 %), where the numeral-coloured
                  // glyph reads 7.8:1 in paper, against ink's 2.5:1 — the ratio that forced the divided day's 50 % cap.
                  child: ColoredBox(color: weekCellTint(methodId, 4)),
                ),
                Icon(
                  glyph,
                  size: _legendGlyphSize,
                  color: weekCellNumeral(methodId, 4, dividedCell: false),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: _legendGap),
        Flexible(
          child: Text(
            name,
            style: _cardStyle(AppTextStyles.badge, height: 1.0),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  /// The best cup's value: the name, up to three lines, and the rating beside
  /// it on the first — two items of one row (`.kv .v`), so a long name never
  /// wraps or crowds its rating out.
  Widget _bestCupValue(
    ({String label, double rating}) bestCup,
    NumberFormat ratingFormat,
  ) {
    final valueStyle = _cardStyle(AppTextStyles.itemTitle);
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Flexible(
          child: Text(
            bestCup.label,
            style: valueStyle,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(width: _factValueGap),
        Text('★ ${ratingFormat.format(bestCup.rating)}', style: valueStyle),
      ],
    );
  }

  /// A label on the left, the value at the end — "Best cup" and "Most used
  /// method" — on one baseline, each row 4 pt away from what is above and
  /// below it (`.kv{padding:4px 0; gap:16px; align-items:baseline}`).
  Widget _factRow(String label, Widget value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: _factRowPadding),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: _factLabelMaxWidth),
            child: Text(
              label,
              style: _cardStyle(AppTextStyles.caption, color: _muted),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsetsDirectional.only(start: AppSpacing.base),
              child: Align(
                alignment: AlignmentDirectional.centerEnd,
                child: value,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
