part of 'preview.dart';

typedef _Fields = Map<String, Object?>;

// Shared by preview and copy, in foreign-key insertion order. Naming every
// column makes SQLite reject an incomplete schema even on an empty table.
const _tables = {
  'brewing_methods': (key: 'brewing_method_id', fields: 'brewing_method'),
  'supported_locales': (key: 'locale', fields: 'locale_name'),
  'recipes': (
    key: 'id',
    fields:
        'brewing_method_id, coffee_amount, water_amount, water_temp, '
        'brew_time, vendor_id, last_modified, import_id, is_imported, '
        'original_author_id, needs_moderation_review, is_public, is_deleted, deleted_at',
  ),
  'recipe_localizations': (
    key: 'id',
    fields: 'recipe_id, locale, name, grind_size, short_description',
  ),
  'steps': (
    key: 'id',
    fields: 'recipe_id, step_order, description, time, locale',
  ),
  'coffee_beans': (
    key: 'beans_uuid',
    fields:
        'id, roaster, name, origin, variety, tasting_notes, processing_method, '
        'elevation, harvest_date, roast_date, region, roast_level, grind_size, '
        'cupping_score, package_weight_grams, notes, farmer, farm, is_favorite, '
        'version_vector, is_deleted, photo_url, review_nudge_scheduled_at, deleted_at',
  ),
  'user_stats': (
    key: 'stat_uuid',
    fields:
        'id, recipe_id, coffee_amount, water_amount, sweetness_slider_position, '
        'strength_slider_position, brewing_method_id, created_at, notes, beans, '
        'roaster, rating, coffee_beans_id, is_marked, coffee_beans_uuid, '
        'grind_size, tds_percent, extraction_yield_percent, water_temp, '
        'taste_balance, entry_source, tags, version_vector, is_deleted, deleted_at',
  ),
  'user_recipe_preferences': (
    key: 'recipe_id',
    fields:
        'last_used, is_favorite, sweetness_slider_position, strength_slider_position, '
        'custom_coffee_amount, custom_water_amount, coffee_chronicler_slider_position, '
        'custom_grind_size, custom_water_temp',
  ),
};

ResultSet _selectRows(Database db, String table) {
  final spec = _tables[table]!;
  return db.select(
    'SELECT ${spec.key}, ${spec.fields} FROM $table ORDER BY ${spec.key}',
  );
}

class _MergePlan {
  final inserts = <String, Map<String, _Fields>>{
    for (final table in _tables.keys) table: {},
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
  MemberRecovery? member,
) {
  final legacyRows = <String, Map<String, _Fields>>{};
  final targetRows = <String, Map<String, _Fields>>{};
  for (final entry in _tables.entries) {
    for (final (db, rows) in [(source, legacyRows), (target, targetRows)]) {
      rows[entry.key] = {
        for (final r in _selectRows(db, entry.key))
          r[entry.value.key] as String: _orderedFields(r),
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

  bool permitted(String id, _Fields? row) {
    if (member == null) return true;
    if (member.pendingDeletions.contains(id)) return false;
    final vendor = row?['vendor_id'];
    if (!id.startsWith('usr-')) {
      return vendor is! String || !vendor.startsWith('usr-');
    }
    return id.startsWith('usr-${member.owner}-') &&
        vendor == 'usr-${member.owner}';
  }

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
        permitted(id, entry.value) &&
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
      var valid =
          (member?.includePrivateRows ?? true) &&
          (row['id'] == null || !usedNumbers.contains(row['id']));
      if (table != 'coffee_beans') {
        final recipe = row['recipe_id'] as String;
        valid =
            valid &&
            permitted(
              recipe,
              legacyRows['recipes']![recipe] ?? targetRows['recipes']![recipe],
            ) &&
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
