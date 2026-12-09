part of 'preview.dart';

typedef _Fields = Map<String, Object?>;

const _keys = {
  'brewing_methods': 'brewing_method_id',
  'supported_locales': 'locale',
  'recipes': 'id',
  'recipe_localizations': 'id',
  'steps': 'id',
  'coffee_beans': 'beans_uuid',
  'user_stats': 'stat_uuid',
  'user_recipe_preferences': 'recipe_id',
};

class _MergePlan {
  final inserts = <String, Map<String, _Fields>>{
    for (final table in _keys.keys) table: {},
  };
  final ready = <String, int>{};
  final held = <String, int>{};

  String? token(String guest, String summary) {
    if (ready.isEmpty) return null;
    return sha256
        .convert(utf8.encode(jsonEncode([guest, summary, inserts])))
        .toString();
  }

  void apply(Database guest) {
    for (final table in inserts.entries) {
      for (final row in table.value.values) {
        final columns = row.keys
            .map((s) => '"${s.replaceAll('"', '""')}"')
            .join(',');
        final placeholders = List.filled(row.length, '?').join(',');
        guest.execute(
          'INSERT INTO ${table.key} ($columns) VALUES ($placeholders)',
          row.values.toList(),
        );
      }
    }
  }
}

_MergePlan _plan(
  Database source,
  Database target,
  _Library old,
  _Library guest,
) {
  final legacyRows = <String, Map<String, _Fields>>{};
  final targetRows = <String, Map<String, _Fields>>{};
  for (final entry in _keys.entries) {
    for (final (db, rows) in [(source, legacyRows), (target, targetRows)]) {
      rows[entry.key] = {
        for (final r in db.select(
          'SELECT * FROM ${entry.key} ORDER BY ${entry.value}',
        ))
          r[entry.value] as String: _orderedFields(r),
      };
    }
  }
  final plan = _MergePlan();
  void record(String label, bool allowed) {
    final counts = allowed ? plan.ready : plan.held;
    counts[label] = (counts[label] ?? 0) + 1;
  }

  bool hasLookup(String table, Object? key) =>
      targetRows[table]!.containsKey(key) ||
      legacyRows[table]!.containsKey(key);
  void addLookup(String table, Object? id) {
    if (id is String && !targetRows[table]!.containsKey(id)) {
      plan.inserts[table]![id] = legacyRows[table]![id]!;
    }
  }

  bool parentReady(String table, String id, _Record? a, _Record? b) =>
      plan.inserts[table]!.containsKey(id) ||
      (b != null && !_needsReview(a, b));

  final children = <Object?, List<(String, String, _Fields)>>{};
  for (final table in ['recipe_localizations', 'steps']) {
    for (final entry in legacyRows[table]!.entries) {
      children.putIfAbsent(entry.value['recipe_id'], () => []).add((
        table,
        entry.key,
        entry.value,
      ));
    }
  }
  for (final entry in legacyRows['recipes']!.entries) {
    final id = entry.key;
    if (old.recipe(id)!.deleted || guest.recipe(id) != null) continue;
    final rows = children[id] ?? [];
    final valid =
        hasLookup('brewing_methods', entry.value['brewing_method_id']) &&
        rows.every(
          (r) =>
              !targetRows[r.$1]!.containsKey(r.$2) &&
              hasLookup('supported_locales', r.$3['locale']),
        );
    record(
      id.startsWith('usr-') ? 'custom recipes' : 'built-in recipes',
      valid,
    );
    if (!valid) continue;
    addLookup('brewing_methods', entry.value['brewing_method_id']);
    plan.inserts['recipes']![id] = entry.value;
    for (final (table, key, row) in rows) {
      addLookup('supported_locales', row['locale']);
      plan.inserts[table]![key] = row;
    }
  }
  for (final (table, label) in [
    ('coffee_beans', 'bags'),
    ('user_stats', 'brews'),
    ('user_recipe_preferences', 'preferences'),
  ]) {
    final usedNumbers = {
      for (final r in targetRows[table]!.values)
        if (r['id'] != null) r['id'],
    };
    for (final entry in legacyRows[table]!.entries) {
      final id = entry.key;
      final row = entry.value;
      if (row['is_deleted'] == 1 || targetRows[table]!.containsKey(id)) {
        continue;
      }
      var valid = row['id'] == null || !usedNumbers.contains(row['id']);
      if (table != 'coffee_beans') {
        final recipe = row['recipe_id'] as String;
        valid =
            valid &&
            parentReady(
              'recipes',
              recipe,
              old.recipe(recipe),
              guest.recipe(recipe),
            );
      }
      if (table == 'user_stats') {
        final link = old.brewLinks[id]!;
        final bag = link.bag;
        valid =
            valid &&
            !link.numericBagOnly &&
            hasLookup('brewing_methods', row['brewing_method_id']) &&
            (bag == null ||
                (parentReady(
                      'coffee_beans',
                      bag,
                      old.categories['Bags']![bag],
                      guest.categories['Bags']![bag],
                    ) &&
                    (row['coffee_beans_id'] == null ||
                        row['coffee_beans_id'] ==
                            (targetRows['coffee_beans']![bag] ??
                                legacyRows['coffee_beans']![bag])?['id'])));
      }
      record(label, valid);
      if (!valid) continue;
      if (table == 'user_stats') {
        addLookup('brewing_methods', row['brewing_method_id']);
      }
      if (row['id'] != null) usedNumbers.add(row['id']);
      plan.inserts[table]![id] = row;
    }
  }
  return plan;
}
