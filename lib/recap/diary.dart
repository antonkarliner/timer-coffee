import 'dart:convert';
import 'dart:math' as math;

import 'edition.dart';

class Cup {
  const Cup(
    this.at,
    this.method,
    this.recipe,
    this.dose,
    this.water, {
    this.bag,
    this.balance,
    this.timer = false,
    this.custom = false,
  });
  final DateTime at;
  final String method, recipe;
  final String? bag;
  final int? balance;
  final double dose, water;
  final bool timer, custom;
  int get minute => at.hour * 60 + at.minute;
  bool get weekend => at.weekday >= 6;
  int get day => civilDay(at);
}

// Compare calendar days, including 23- and 25-hour days.
int civilDay(DateTime d) => DateTime.utc(
  d.year,
  d.month,
  d.day,
).difference(DateTime.utc(d.year)).inDays;

typedef Bag = ({String id, DateTime at, String roaster});

DateTime? bagDate(String uuid) {
  if (!RegExp(
    r'^[\da-f]{8}-[\da-f]{4}-7[\da-f]{3}-[89ab][\da-f]{3}-[\da-f]{12}$',
    caseSensitive: false,
  ).hasMatch(uuid)) {
    return null;
  }
  final stamp = int.parse(uuid.substring(0, 13).replaceAll('-', ''), radix: 16);
  return DateTime.fromMillisecondsSinceEpoch(stamp);
}

/// Public figures and small, private ability payloads only. No account IDs,
/// tasting notes or names are part of the PNG renderer's input.
class Award {
  const Award(
    this.no,
    this.at,
    this.value, {
    this.trail = const [],
    this.refs = const [],
    this.postscript,
  });
  final int no;
  final DateTime at;
  final String value;
  final List<int> trail;
  final List<String> refs;

  /// The first design number in a group earned together after issue.
  /// Absent on the original prints and on yearly stamps.
  final int? postscript;
  Design get design => edition[no]!;
  // Two brews on one day still have two endpoints. The frozen total is
  // authoritative, including for prints created before the single-cup art.
  bool get singleShift => no == 153 && value == '× 1';
  String encode({int? envelope}) => jsonEncode({
    'v': 1,
    'n': no,
    'day': [at.year, at.month, at.day],
    'value': value,
    'trail': trail,
    'refs': refs,
    'ps': ?(envelope ?? postscript),
  });
  static Award? decode(String text) {
    try {
      final data = jsonDecode(text) as Map;
      final day = data['day'] as List;
      if (data['v'] != 1 || !edition.containsKey(data['n'])) return null;
      return Award(
        data['n'],
        DateTime(day[0], day[1], day[2]),
        data['value'],
        trail: List<int>.from(data['trail']),
        refs: List<String>.from(data['refs']),
        postscript: data['ps'] is int ? data['ps'] : null,
      );
    } catch (_) {
      return null;
    }
  }
}

class Diary {
  Diary(
    Iterable<Cup> history,
    Iterable<Bag> additions,
    this.now, {
    int year = 2026,
  }) {
    final ordered =
        history
            .where(
              (e) =>
                  (e.at.year == year ||
                      (year == 2026 &&
                          (e.at.year == 2024 || e.at.year == 2025))) &&
                  !e.at.isAfter(now),
            )
            .toList()
          ..sort((a, b) => a.at.compareTo(b.at));
    for (final e in ordered) {
      if (e.at.year != year) {
        earlier.putIfAbsent(e.at.year, () => []).add(e);
        continue;
      }
      cups.add(e);
      days.add(e.day);
      if (e.recipe.isNotEmpty) {
        orders.putIfAbsent((e.recipe, e.dose, e.water), () => []).add(e);
      }
    }
    bags.addAll(
      {
        for (final b in additions)
          if (b.at.year == year && !b.at.isAfter(now)) b.id: b,
      }.values,
    );
    bags.sort((a, b) => a.at.compareTo(b.at));
  }
  final DateTime now;
  final cups = <Cup>[], bags = <Bag>[], days = <int>{};
  final earlier = <int, List<Cup>>{};
  final orders = <(String, double, double), List<Cup>>{};
  bool get shelf => cups.isEmpty && bags.isNotEmpty;
  bool get empty => cups.isEmpty && bags.isEmpty;
  int get lights => shelf ? bags.length : days.length;
  List<int> get sky =>
      shelf ? bags.map((b) => civilDay(b.at)).toList() : days.toList();
  String get sign => 'Café ${lights == 0 ? 2026 : lights}';
  int get roasters => bags
      .map((b) => b.roaster.trim().toLowerCase())
      .where((v) => v.isNotEmpty)
      .toSet()
      .length;
  List<Cup>? get usual {
    final groups = orders.values.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    if (groups.isEmpty ||
        groups.first.length < 2 ||
        groups.length > 1 && groups[1].length == groups[0].length) {
      return null;
    }
    return groups.first;
  }

  List<int> options() {
    final correct = usual!.length;
    return [
      correct,
      math.max(1, correct ~/ 2),
      correct + math.max(2, correct ~/ 3),
    ]..shuffle(math.Random(cups.length + correct));
  }
}

/// One card per design. The two house gifts always bookend the pack.
List<Award> highlights(Iterable<Award> album) {
  final pool = album
      .where((a) => a.design.year == 2026 && a.no != 112)
      .toList();
  final byId = {for (final a in pool) a.no: a};
  final picks = <int>{};
  final middle = pool.where((a) => a.no != 109 && a.no != 110).toList()
    ..sort(
      (a, b) => a.at.compareTo(b.at) != 0
          ? a.at.compareTo(b.at)
          : a.no.compareTo(b.no),
    );
  for (final group in [
    'Daily rhythm',
    'Brewers',
    'Recipes',
    'Experiments',
    'Beans',
    'Gold',
  ]) {
    final matches = middle.where((a) => a.design.group == group);
    if (matches.isNotEmpty) {
      picks.add((group == 'Gold' ? matches.last : matches.first).no);
    }
  }
  picks.addAll(middle.map((a) => a.no));
  return [
    for (final n in [109, ...picks.take(6), 110])
      if (byId[n] != null) byId[n]!,
  ];
}
