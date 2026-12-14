/// Method → colour for the week share card's strip (audit S07-20).
///
/// Everything here is the design pass's table, not a hand-picked palette:
/// fourteen colours generated from OKLCH, the long tail's "same as" list, and
/// the neutral grey of the first pass for a method the table does not know
/// (custom, added later, or an empty id) — so no invented colour can collide
/// with it. Source of truth: `output/design/share-cards-2/NOTES.md`, A.0/A.1
/// and A.11 ("Rule b, the one built"); the checks in that pass's
/// `tools/palette.py` are repeated by `test/unit/brew_method_palette_test.dart`.
library;

import 'package:coffee_timer/theme/design_tokens.dart';
import 'package:coffee_timer/visual/color_schemes.dart';
import 'package:flutter/material.dart';

/// The coloured fill steps (ramp B, 36 / 55 / 75 / 95 %). The neutral grey
/// keeps the first pass's 22 / 36 / 50 / 68 % (ramp A), so an unknown method
/// looks exactly as it did next to coloured cells.
const List<double> weekColouredFillSteps = [0.36, 0.55, 0.75, 0.95];
const List<double> weekNeutralFillSteps = [0.22, 0.36, 0.50, 0.68];

/// The table's order (A.1). Ties everywhere — the stripe order and the
/// legend's order — break by it.
const List<String> weekMethodColourOrder = [
  'v60',
  'switch',
  'aeropress',
  'origami',
  'chemex',
  'frenchpress',
  'kalita',
  'espresso',
  'clever',
  'oreabrewer',
  'mokapot',
  'aprilbrewer',
  'melitacone',
  'batchbrew',
];

/// The fourteen methods that get a colour, in [weekMethodColourOrder] order.
const Map<String, Color> weekMethodBaseColours = {
  'v60': Color(0xFF1F81E2),
  'switch': Color(0xFF957F00),
  'aeropress': Color(0xFFBD50A3),
  'origami': Color(0xFF02976D),
  'chemex': Color(0xFF0291A0),
  'frenchpress': Color(0xFF8667DB),
  'kalita': Color(0xFFD14A5F),
  'espresso': Color(0xFFF6AF03),
  'clever': Color(0xFFBACA01),
  'oreabrewer': Color(0xFFFF9AC0),
  'mokapot': Color(0xFF04DACC),
  'aprilbrewer': Color(0xFFE29EFF),
  'melitacone': Color(0xFF5ACCFF),
  'batchbrew': Color(0xFFA8BAFF),
};

/// The long tail (sixteen methods under 0.15 % of brews each) has no colour
/// of its own: it borrows the colour of its closest popular relative (A.0,
/// point 5). Values are ids in [weekMethodBaseColours].
const Map<String, String> weekTailMethodColours = {
  'wilfa': 'v60',
  'beehousedripper': 'kalita',
  'phinfilter': 'v60',
  'neapolitanflippot': 'mokapot',
  'siphonbrewer': 'aeropress',
  'cezve': 'mokapot',
  'tricolate': 'origami',
  'pulsar': 'origami',
  'ufodripper': 'origami',
  'oxorapidbrewer': 'batchbrew',
  'ceadohoopbrewer': 'batchbrew',
  'timemoreb75': 'origami',
  'esprobloom': 'switch',
  'weberworkshopsbird': 'origami',
  'cafecflower': 'origami',
  'cupping': 'frenchpress',
};

/// The empty day: an outline, not a fill — ink at 12 %, 1 px
/// ([AppStroke.border]), `AppRadius.small` in the widget (A.9).
const Color weekEmptyDayOutline = Colors.black12;

/// Resolves [methodId] to its base colour, or null when the table does not
/// know it. The id is trimmed by the digest before it gets here.
Color? weekMethodBaseColour(String methodId) {
  final direct = weekMethodBaseColours[methodId];
  if (direct != null) return direct;
  final alias = weekTailMethodColours[methodId];
  if (alias == null) return null;
  return weekMethodBaseColours[alias];
}

/// Position of [methodId] in the table; methods without a colour rank after
/// every known one, so a tie never puts an unknown method first.
int weekMethodColourRank(String methodId) {
  final index = weekMethodColourOrder.indexOf(methodId);
  if (index >= 0) return index;
  final alias = weekTailMethodColours[methodId];
  if (alias != null) return weekMethodColourOrder.indexOf(alias);
  return weekMethodColourOrder.length;
}

/// The fill step index (0–3) of a day's total count: 1, 2, 3 and 4 or more
/// brews.
int weekFillStep(int dayTotal) => (dayTotal - 1).clamp(0, 3);

/// The tint painted in a day cell for [methodId] on a day of [dayTotal]
/// brews: the base colour blended over [AppShareColors.paper] at the day's
/// fill step (`Color.alphaBlend` of the colour at alpha `a` over the paper,
/// what the mock computes). An unknown method keeps the neutral ink ramp; on
/// a divided day of 4+ brews its stripe is capped at the neutral's third step
/// (50 %), the darkest tint the single ink numeral still reads on (A.11,
/// point 8).
Color weekCellTint(
  String methodId,
  int dayTotal, {
  bool dividedCell = false,
}) {
  final stepIndex = weekFillStep(dayTotal);
  final base = weekMethodBaseColour(methodId);
  if (base != null) {
    return Color.alphaBlend(
      base.withValues(alpha: weekColouredFillSteps[stepIndex]),
      AppShareColors.paper,
    );
  }
  final neutralIndex = dividedCell && dayTotal >= 4 ? 2 : stepIndex;
  return Color.alphaBlend(
    Colors.black.withValues(alpha: weekNeutralFillSteps[neutralIndex]),
    AppShareColors.paper,
  );
}

/// The numeral colour on a day cell: ink everywhere except the one case the
/// first pass keeps — an undivided neutral cell of 4 or more brews turns the
/// numeral paper (A.1: no coloured cell ever needs a light numeral; A.11
/// point 6: every divided cell is ink).
Color weekCellNumeral(String methodId, int dayTotal,
    {required bool dividedCell}) {
  final unknown = weekMethodBaseColour(methodId) == null;
  if (!dividedCell && unknown && dayTotal >= 4) return AppShareColors.paper;
  return Colors.black;
}

/// One stripe of a divided day cell: its method and its width in logical
/// pixels.
class WeekDayStripe {
  const WeekDayStripe({required this.methodId, required this.width});

  final String methodId;
  final double width;
}

/// The layout of one day cell, computed by [layoutWeekDayCell] so the rule-b
/// arithmetic is tested without painting.
class WeekDayCellLayout {
  const WeekDayCellLayout({
    required this.dayTotal,
    required this.dividedCell,
    required this.stripes,
    required this.numeralColor,
  });

  final int dayTotal;

  /// False when the day has a single method: no stripes, the cell as it was.
  final bool dividedCell;

  /// The stripes left to right, in rule-b order; empty when
  /// [dividedCell] is false.
  final List<WeekDayStripe> stripes;

  final Color numeralColor;

  /// Sum of the stripe widths; equals the cell's width when divided.
  double get stripesWidth => stripes.fold(0, (sum, s) => sum + s.width);
}

/// Rule b (A.11, "Rule b, the one built"): lays out one day cell of the week
/// strip. One method in the day: no stripes. Two or three: the cell is
/// divided by method, in proportion to the brews, every stripe at the day's
/// fill step, no line between the stripes (point 11), a stripe never under
/// [minStripeWidth] (`AppSpacing.xs`; a clamped stripe takes the minimum and
/// the others give the difference back in proportion, point 4 — 15 + 1 draws
/// 37 + 4 in a 41 pt cell).
WeekDayCellLayout layoutWeekDayCell({
  required int dayTotal,
  required List<(String methodId, int brews)> dayMethods,
  required Map<String, int> weekBrewsPerMethod,
  required double cellWidth,
  double minStripeWidth = AppSpacing.xs,
}) {
  assert(dayTotal > 0, 'an empty day is drawn as an outline, not laid out');
  final numeral = weekCellNumeral(
    dayMethods.isEmpty ? '' : dayMethods.first.$1,
    dayTotal,
    dividedCell: dayMethods.length > 1,
  );
  if (dayMethods.length <= 1) {
    return WeekDayCellLayout(
      dayTotal: dayTotal,
      dividedCell: false,
      stripes: const [],
      numeralColor: numeral,
    );
  }

  final ordered = _ruleBStripeOrder(dayMethods, weekBrewsPerMethod);
  final widths = _stripeWidths(
    brews: ordered.map((m) => m.$2).toList(),
    cellWidth: cellWidth,
    minWidth: minStripeWidth,
  );
  return WeekDayCellLayout(
    dayTotal: dayTotal,
    dividedCell: true,
    stripes: [
      for (var i = 0; i < ordered.length; i++)
        WeekDayStripe(methodId: ordered[i].$1, width: widths[i]),
    ],
    numeralColor: numeral,
  );
}

/// The stripe order (A.11, point 3): the day's lead from the left — the
/// method with the most brews that day; a tie, the week's most used method;
/// if neither, the one higher in the table. The rest follow in descending
/// brews, ties in the table's order.
List<(String, int)> _ruleBStripeOrder(
  List<(String, int)> dayMethods,
  Map<String, int> weekBrewsPerMethod,
) {
  var maxDayBrews = 0;
  for (final (_, brews) in dayMethods) {
    if (brews > maxDayBrews) maxDayBrews = brews;
  }

  int weekBrews(String methodId) => weekBrewsPerMethod[methodId] ?? 0;

  // Dart's List.sort is not stable, so the original index is the final
  // tie-break: the same week always gives the same card.
  final withIndex = [
    for (var i = 0; i < dayMethods.length; i++) (i, dayMethods[i]),
  ];
  int compare(
    (int, (String, int)) a,
    (int, (String, int)) b, {
    required bool byWeekFirst,
  }) {
    final (_, (aId, aBrews)) = a;
    final (_, (bId, bBrews)) = b;
    if (byWeekFirst) {
      // Only the lead's tie rule looks at the week's counts (A.0, point 7).
      final week = weekBrews(bId).compareTo(weekBrews(aId));
      if (week != 0) return week;
    }
    if (aBrews != bBrews) return bBrews.compareTo(aBrews);
    final rank = weekMethodColourRank(aId).compareTo(weekMethodColourRank(bId));
    if (rank != 0) return rank;
    return a.$1.compareTo(b.$1);
  }

  final leads = withIndex
      .where((entry) => entry.$2.$2 == maxDayBrews)
      .toList()
    ..sort((a, b) => compare(a, b, byWeekFirst: true));
  final rest = withIndex
      .where((entry) => entry.$2.$2 < maxDayBrews)
      .toList()
    ..sort((a, b) => compare(a, b, byWeekFirst: false));
  return [...leads, ...rest].map((entry) => entry.$2).toList();
}

/// Stripe widths with the [minWidth] floor: each stripe's share of the cell,
/// a clamped stripe takes the minimum and the others give the difference
/// back in proportion to their brews (A.11, point 4).
List<double> _stripeWidths({
  required List<int> brews,
  required double cellWidth,
  required double minWidth,
}) {
  final widths = List<double>.filled(brews.length, 0);
  var poolBrews = brews.fold(0, (a, b) => a + b);
  var poolWidth = cellWidth;
  final free = List<int>.generate(brews.length, (i) => i);
  var clampedSomething = true;
  while (clampedSomething && poolBrews > 0) {
    clampedSomething = false;
    for (final i in List.of(free)) {
      final share = poolWidth * brews[i] / poolBrews;
      if (share < minWidth) {
        widths[i] = minWidth;
        poolWidth -= minWidth;
        poolBrews -= brews[i];
        free.remove(i);
        clampedSomething = true;
      }
    }
  }
  for (final i in free) {
    widths[i] = poolBrews > 0 ? poolWidth * brews[i] / poolBrews : minWidth;
  }
  return widths;
}

/// The week legend's entries (A.8, A.11 point 10): every method that has a
/// colour on the strip, the most brewed first, ties in the table's order.
class WeekLegend {
  const WeekLegend({required this.methodIds, required this.overflowCount});

  /// The ids to draw, in order. Empty when the week has at most one method —
  /// then the "Most used method" row already names it.
  final List<String> methodIds;

  /// How many methods a week of more than four did not get an entry: the
  /// legend shows the first three and `shareCardLegendMore(overflowCount)`.
  final int overflowCount;
}

WeekLegend weekLegend(Map<String, int> brewsPerMethod) {
  if (brewsPerMethod.length <= 1) {
    return const WeekLegend(methodIds: [], overflowCount: 0);
  }
  // Map iteration is insertion order (the digest's oldest-first pass), which
  // keeps unknown ids — no table rank — deterministic among themselves.
  final ids = brewsPerMethod.keys.toList()
    ..sort((a, b) {
      final byBrews = (brewsPerMethod[b] ?? 0).compareTo(brewsPerMethod[a] ?? 0);
      if (byBrews != 0) return byBrews;
      return weekMethodColourRank(a).compareTo(weekMethodColourRank(b));
    });
  if (ids.length <= 4) {
    return WeekLegend(methodIds: ids, overflowCount: 0);
  }
  return WeekLegend(
    methodIds: ids.take(3).toList(),
    overflowCount: ids.length - 3,
  );
}
