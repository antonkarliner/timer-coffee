import 'package:drift/drift.dart';

import '../database/database.dart';
import 'diary.dart';

/// Read only the fields used by the card rules. No notes, names, photos
/// or recipe instructions are needed on Finish. Later dates can unlock
/// scheduled mail, but only 2026 activity can earn an extra print.
Future<({Diary diary, List<DateTime> activity})> postscriptHistory(
  AppDatabase db,
  DateTime now,
) async {
  final s = db.userStats;
  final r = db.recipes;
  final b = db.coffeeBeans;
  final activity = <DateTime>[];
  final cups = <Cup>[];
  final bags = <Bag>[];
  final rows =
      await (db.selectOnly(s)
            ..addColumns([
              s.createdAt,
              s.brewingMethodId,
              s.recipeId,
              s.coffeeAmount,
              s.waterAmount,
              s.tasteBalance,
              s.coffeeBeansUuid,
            ])
            ..where(
              s.isDeleted.equals(false) &
                  s.createdAt.isBiggerOrEqualValue(DateTime(2026)) &
                  s.createdAt.isSmallerOrEqualValue(now),
            )
            ..orderBy([
              OrderingTerm.asc(s.createdAt),
              OrderingTerm.asc(s.statUuid),
            ]))
          .get();
  final custom = <String>{};
  if (rows.any((row) => row.read(s.brewingMethodId) == 'fellowstagg')) {
    custom.addAll(
      await (db.selectOnly(r)
            ..addColumns([r.id])
            ..where(r.vendorId.like('usr-%')))
          .map((row) => row.read(r.id)!)
          .get(),
    );
  }
  for (final row in rows) {
    final at = row.read(s.createdAt)!.toLocal();
    activity.add(at);
    if (at.year != 2026) continue;
    final dose = row.read(s.coffeeAmount)!;
    final water = row.read(s.waterAmount)!;
    final recipe = row.read(s.recipeId)!;
    cups.add(
      Cup(
        at,
        row.read(s.brewingMethodId)!,
        recipe,
        dose.isFinite ? dose : 0,
        water.isFinite ? water : 0,
        balance: row.read(s.tasteBalance),
        bag: row.read(s.coffeeBeansUuid),
        custom: custom.contains(recipe),
      ),
    );
  }
  final ids =
      await (db.selectOnly(b)
            ..addColumns([b.beansUuid])
            ..where(b.isDeleted.equals(false)))
          .map((row) => row.read(b.beansUuid)!)
          .get();
  for (final id in ids) {
    final at = bagDate(id);
    if (at == null || at.isAfter(now)) continue;
    activity.add(at);
    if (at.year == 2026) bags.add((at: at, id: id, roaster: ''));
  }
  return (diary: Diary(cups, bags, now), activity: activity);
}
