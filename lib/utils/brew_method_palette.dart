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
    required this.leadMethodId,
  });

  final int dayTotal;

  /// False when the day has a single method, or so many methods its stripes
  /// could not all keep the minimum ([layoutWeekDayCell]): no stripes, the
  /// cell in one colour.
  final bool dividedCell;

  /// The method whose colour an undivided cell paints: the day's lead, the
  /// one that would hold the left stripe. Null when the day names none.
  final String? leadMethodId;

  /// The stripes left to right, in rule-b order; empty when
  /// [dividedCell] is false.
  final List<WeekDayStripe> stripes;

  final Color numeralColor;

  /// Sum of the stripe widths; equals the cell's width when divided.
  double get stripesWidth => stripes.fold(0, (sum, s) => sum + s.width);
}

/// Rule b (A.11, "Rule b, the one built"): lays out one day cell of the week
/// strip. One method in the day: no stripes. Two or more: the cell is
/// divided by method, in proportion to the brews, every stripe at the day's
/// fill step, no line between the stripes (point 11), a stripe never under
/// [minStripeWidth] (`AppSpacing.xs`; a clamped stripe takes the minimum and
/// the others give the difference back in proportion, point 4 — 15 + 1 draws
/// 37 + 4 in a 41 pt cell).
///
/// A day whose stripes can all keep the minimum is divided (A.11, points 2,
/// 4 and 9); ten stripes of 4 pt fit a 41 pt cell, so only a day of eleven
/// methods or more is drawn undivided, in the lead's colour, which
/// [WeekDayCellLayout.leadMethodId] names.
///
/// [isWeekTop] says of a method id that it is the week's most used method of
/// A.0 point 7 — the one the card's "Most used method" row names; it is read
/// for one rule only, which of a day's tied leaders holds the left stripe;
/// the row counts by name and two methods can share a name, so more than one
/// id may be the week's top, and the first of them among the tied leaders
/// wins.
WeekDayCellLayout layoutWeekDayCell({
  required int dayTotal,
  required List<(String methodId, int brews)> dayMethods,
  required bool Function(String methodId) isWeekTop,
  required double cellWidth,
  double minStripeWidth = AppSpacing.xs,
}) {
  assert(dayTotal > 0, 'an empty day is drawn as an outline, not laid out');
  final divided =
      dayMethods.length >= 2 && dayMethods.length * minStripeWidth <= cellWidth;
  final leadIndex = _dayLead(dayMethods, isWeekTop);
  final lead = dayMethods.isEmpty ? null : dayMethods[leadIndex];
  final numeral = weekCellNumeral(
    lead?.$1 ?? '',
    dayTotal,
    dividedCell: divided,
  );
  if (!divided) {
    return WeekDayCellLayout(
      dayTotal: dayTotal,
      dividedCell: false,
      stripes: const [],
      numeralColor: numeral,
      leadMethodId: lead?.$1,
    );
  }

  final ordered = _ruleBStripeOrder(dayMethods, leadIndex);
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
    leadMethodId: lead?.$1,
  );
}

/// The index in [dayMethods] of the day's lead (A.11, point 3): the method
/// with the most brews that day. A tie goes to the first tied leader whose id
/// [isWeekTop] answers true for — the week's most used method, by name
/// (A.0, point 7); if none, to the one higher in the table, then to the
/// day's first.
int _dayLead(
  List<(String methodId, int brews)> dayMethods,
  bool Function(String methodId) isWeekTop,
) {
  if (dayMethods.isEmpty) return 0;
  var maxDayBrews = 0;
  for (final (_, brews) in dayMethods) {
    if (brews > maxDayBrews) maxDayBrews = brews;
  }

  final leaders = [
    for (var i = 0; i < dayMethods.length; i++)
      if (dayMethods[i].$2 == maxDayBrews) i,
  ];
  for (final i in leaders) {
    if (isWeekTop(dayMethods[i].$1)) return i;
  }
  // Dart's List.sort is not stable, so the original index is the final
  // tie-break: the same week always gives the same card.
  return (leaders.toList()..sort((a, b) {
    final rank = weekMethodColourRank(dayMethods[a].$1).compareTo(
      weekMethodColourRank(dayMethods[b].$1),
    );
    return rank != 0 ? rank : a.compareTo(b);
  })).first;
}

/// The stripe order (A.11, point 3): the lead, at [leadIndex], from the left.
/// The rest follow in descending brews, ties in the table's order; the week's
/// counts play no part here, only the lead's tie reads them.
List<(String, int)> _ruleBStripeOrder(
  List<(String methodId, int brews)> dayMethods,
  int leadIndex,
) {
  final rest = [
    for (var i = 0; i < dayMethods.length; i++)
      if (i != leadIndex) (i, dayMethods[i]),
  ]..sort((a, b) {
    if (a.$2.$2 != b.$2.$2) return b.$2.$2.compareTo(a.$2.$2);
    final rank = weekMethodColourRank(a.$2.$1).compareTo(
      weekMethodColourRank(b.$2.$1),
    );
    return rank != 0 ? rank : a.$1.compareTo(b.$1);
  });
  return [dayMethods[leadIndex], ...rest.map((entry) => entry.$2)];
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
/// The caller passes the counts of the painted methods only: a method brewed
/// only inside a day rule b cannot divide has no colour on the strip and no
/// entry. [methodsInWeek] is how many methods the week brewed when that map
/// is narrower than the week: the legend starts from two methods in the week
/// (A.8), and one painted method is listed when the week has more, because the
/// "Most used method" row may then name a method the strip does not paint.
class WeekLegend {
  const WeekLegend({required this.methodIds, required this.overflowCount});

  /// The ids to draw, in order. Empty when the week has at most one method —
  /// then the "Most used method" row already names it.
  final List<String> methodIds;

  /// How many methods a week of more than four did not get an entry: the
  /// legend shows the first three and `shareCardLegendMore(overflowCount)`.
  final int overflowCount;
}

WeekLegend weekLegend(
  Map<String, int> brewsPerMethod, {
  int? methodsInWeek,
}) {
  // Map iteration is insertion order (the digest's oldest-first pass). Only
  // methods with a brew get an entry; a zero count is no colour on the strip.
  final entries = brewsPerMethod.entries.toList();
  final brewed = [
    for (final (index, entry) in entries.indexed)
      if (entry.value > 0) (index, entry.key),
  ];
  if (brewed.isEmpty || (methodsInWeek ?? brewed.length) <= 1) {
    return const WeekLegend(methodIds: [], overflowCount: 0);
  }
  final ids = brewed.toList()
    ..sort((a, b) {
      final byBrews = brewsPerMethod[b.$2]!.compareTo(brewsPerMethod[a.$2]!);
      if (byBrews != 0) return byBrews;
      final rank = weekMethodColourRank(a.$2).compareTo(
        weekMethodColourRank(b.$2),
      );
      if (rank != 0) return rank;
      // Dart's List.sort is not stable, so the insertion index is the final
      // tie-break — two ids of one rank keep their first-seen order.
      return a.$1.compareTo(b.$1);
    });
  final methodIds = [for (final (_, id) in ids) id];
  if (methodIds.length <= 4) {
    return WeekLegend(methodIds: methodIds, overflowCount: 0);
  }
  return WeekLegend(
    methodIds: methodIds.take(3).toList(),
    overflowCount: methodIds.length - 3,
  );
}
