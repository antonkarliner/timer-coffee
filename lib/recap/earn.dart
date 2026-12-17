import 'diary.dart';
import 'edition.dart';

String grams(double v) => v.toStringAsFixed(v.roundToDouble() == v ? 0 : 1);

// Use the very same measured tenths for text and artwork. Existing
// prints also carry these values even if the old text rounded differently.
String? medianDose(List<int> doses) {
  final measured = doses.where((v) => v > 0).toList();
  return measured.isEmpty ? null : grams(_median(measured).round() / 10);
}

String doseSummary(List<int> tenths) =>
    '${tenths.map((v) => grams(v / 10)).join(' · ')} g';

/// Scan in time order. Test each threshold against the prefix that existed at
/// that cup. Adding later entries must never rewrite an earned print.
Map<int, Award> earn(Diary diary) {
  final result = <int, Award>{};
  void give(
    int no,
    DateTime at,
    String value, {
    List<int> trail = const [],
    Iterable<String> refs = const [],
  }) {
    result.putIfAbsent(
      no,
      () => Award(no, at, value, trail: List.of(trail), refs: refs.toList()),
    );
  }

  give(109, diary.now, diary.sign);
  give(
    110,
    diary.now,
    '✦ × ${diary.lights}',
    trail: diary.sky,
    refs: [if (diary.shelf) 'shelf'],
  );
  if (diary.bags.length >= 24) {
    final bags = diary.bags.take(24);
    give(152, bags.last.at, '24 / 24', refs: bags.map((e) => e.id));
  }
  for (final year in diary.earlier.keys) {
    final cups = diary.earlier[year]!;
    if (year == 2024) {
      give(
        153,
        cups.first.at,
        '× ${cups.length}',
        trail: [cups.first.day, cups.last.day],
      );
    } else {
      final days = <int, int>{};
      for (final c in cups) {
        days.update(c.day, (n) => n + 1, ifAbsent: () => 1);
      }
      final busiest = days.keys.reduce((a, b) => days[a]! >= days[b]! ? a : b);
      give(
        154,
        DateTime(year, 1, 1 + busiest),
        '✦ × ${days.length}',
        trail: [days[busiest]!],
      );
    }
    final counts = <String, int>{};
    for (final cup in diary.earlier[year]!) {
      final id = year == 2024 ? cup.recipe : cup.at.month.toString();
      counts.update(id, (n) => n + 1, ifAbsent: () => 1);
    }
    final ranked = counts.keys.toList()
      ..sort((a, b) {
        final count = counts[b]!.compareTo(counts[a]!);
        if (count != 0) return count;
        return year == 2025
            ? int.parse(a).compareTo(int.parse(b))
            : a.compareTo(b);
      });
    final winners = ranked.take(year == 2024 ? 3 : 1);
    give(
      year == 2024 ? 113 : 114,
      diary.earlier[year]!.last.at,
      '× ${counts[ranked.first]}',
      refs: winners,
      trail: winners.map((x) => counts[x]!).toList(),
    );
  }
  final calendar = <int, Cup>{};
  final rhythm = <int, Set<int>>{};
  final weekday = <int>[], weekend = <int>[];
  final slots = <int, int>{}, blocks = <int>{};
  int run = 0, early = 0;
  final instruments = <String, List<Cup>>{}, recipes = <String, List<Cup>>{};
  final byBag = <String, Set<String>>{}, byRecipe = <String, Set<String>>{};
  final doses = <(String, String), Set<int>>{};
  final ratios = <(String, int), Set<int>>{};
  final prior = <(String, String), Cup>{};
  for (final cup in diary.cups) {
    final at = cup.at,
        day = cup.day,
        time = cup.minute,
        method = cup.method,
        recipe = cup.recipe;
    final first = calendar[day];
    void hit(int no, int target, [String? stat]) {
      final days = rhythm.putIfAbsent(no, () => {});
      if (days.add(day) && days.length == target) {
        give(no, at, stat ?? '× $target', trail: days.toList());
      }
    }

    give(111, at, edition[brewerCards[method]]?.instrument ?? method);
    if (first == null) {
      run = calendar.isNotEmpty && day == calendar.keys.last + 1 ? run + 1 : 1;
      calendar[day] = cup;
      if (run == 50 || run == 100) {
        give(
          run == 50 ? 121 : 122,
          at,
          '✦ × $run',
          trail: List.generate(run, (j) => day - run + j + 1),
        );
      }
      if (calendar.length == 250) {
        give(123, at, '✦ × 250', trail: calendar.keys.toList());
      }
      (cup.weekend ? weekend : weekday).add(time);
      if (!cup.weekend && time < 540) hit(10, 15);
      final slot = time ~/ 15;
      if (slots.update(slot, (v) => v + 1, ifAbsent: () => 1) == 15) {
        give(11, at, '15 × 15 min', trail: [slot * 15]);
      }
      if (calendar.length >= 10 && weekend.length * 10 >= calendar.length * 7) {
        give(
          9,
          at,
          '${weekend.length} / ${calendar.length}',
          trail: calendar.keys.toList(),
        );
      }
      if (!result.containsKey(7) &&
          weekend.length >= 6 &&
          weekday.length >= 6) {
        final difference = _median(weekend) - _median(weekday);
        if (difference >= 60) {
          give(7, at, '+${difference.round()} min');
        }
      }
    } else if (at.difference(first.at).inMinutes >= 480) {
      hit(8, 5);
    }
    if (time < 480) {
      early++;
      hit(1, 10, '10 · $early ☕');
    }
    if (time >= 1200) hit(2, 10);
    if (time >= 720 && time < 840) hit(3, 12);
    if (time >= 900 && time < 1020) hit(4, 12);
    if (at.weekday == 6) hit(5, 8);
    if (at.weekday == 7) hit(6, 8);
    if (blocks.add(time ~/ 240) && blocks.length == 6) {
      give(12, at, '6 / 6', trail: blocks.toList());
    }

    final brewer = brewerCards[method];
    if (brewer != null && (brewer != 151 || cup.custom)) {
      final five = instruments.putIfAbsent(method, () => [])..add(cup);
      if (five.length == 5) {
        final trail = [
          for (final c in five)
            c.dose.isFinite && c.dose > 0 ? (c.dose * 10).round() : 0,
        ];
        final dose = medianDose(trail);
        final median = dose == null ? '' : ' · $dose g';
        give(
          brewer,
          at,
          '5 × ${edition[brewer]!.instrument!}$median',
          trail: trail,
        );
      }
    }
    if (recipe.isEmpty) continue;
    final same = recipes.putIfAbsent(recipe, () => [])..add(cup);
    if (same.length == 20 || same.length == 100) {
      give(
        same.length == 20 ? 25 : 126,
        at,
        '× ${same.length}',
        trail: same.map((c) => c.day).toList(),
      );
    }
    final dose = (cup.dose * 1000).round();
    if (dose > 0 && cup.water > 0) {
      final ratio = (cup.water / cup.dose * 10).round();
      final seen = ratios.putIfAbsent((recipe, ratio), () => {});
      if (seen.contains(dose * 2) || dose.isEven && seen.contains(dose ~/ 2)) {
        final small = seen.contains(dose * 2) ? dose : dose ~/ 2;
        final pair = [(small / 100).round(), (small / 50).round()];
        give(
          43,
          at,
          '${doseSummary(pair)} · 1∶${grams(ratio / 10)}',
          trail: pair,
        );
      }
      seen.add(dose);
    }
    final bag = cup.bag?.trim();
    if (bag == null || bag.isEmpty) continue;
    final methods = byBag.putIfAbsent(bag, () => {})..add(method);
    if (methods.length == 3) give(41, at, '1 × 3', refs: [bag, ...methods]);
    final bags = byRecipe.putIfAbsent(recipe, () => {})..add(bag);
    if (bags.length == 5) give(42, at, '5 × 1', refs: bags);
    if (byBag.length == 10) give(49, at, '10 / 10', refs: byBag.keys);
    final key = (recipe, bag);
    if (dose > 0 && !result.containsKey(40)) {
      final set = doses.putIfAbsent(key, () => {})..add(dose);
      if (set.length >= 3) {
        final ordered = set.toList()..sort();
        for (final mid in ordered) {
          if (mid - ordered.first >= 1000 && ordered.last - mid >= 1000) {
            final trio = [
              for (final v in [ordered.first, mid, ordered.last])
                (v / 100).round(),
            ];
            give(40, at, doseSummary(trio), trail: trio);
            break;
          }
        }
      }
    }
    if (cup.balance == 0 && prior[key] != null && at.isAfter(prior[key]!.at)) {
      give(46, at, '2 ☕', trail: [prior[key]!.day, day]);
    } else if (cup.balance == -1 || cup.balance == 1) {
      prior.putIfAbsent(key, () => cup);
    }
  }
  return result;
}

double _median(List<num> values) {
  final v = values.toList()..sort();
  return (v[(v.length - 1) ~/ 2] + v[v.length ~/ 2]) / 2;
}
