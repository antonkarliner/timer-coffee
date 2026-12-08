part of 'database.dart';

@DriftAccessor(tables: [CoffeeBeans])
class CoffeeBeansDao extends DatabaseAccessor<AppDatabase>
    with _$CoffeeBeansDaoMixin {
  final AppDatabase db;

  CoffeeBeansDao(this.db) : super(db);

  CoffeeBeansModel _coffeeBeansFromRow(CoffeeBean row) {
    return CoffeeBeansModel(
      beansUuid: row.beansUuid,
      id: row.id,
      roaster: row.roaster,
      name: row.name,
      origin: row.origin,
      variety: row.variety,
      tastingNotes: row.tastingNotes,
      processingMethod: row.processingMethod,
      elevation: row.elevation,
      harvestDate: row.harvestDate,
      roastDate: row.roastDate,
      region: row.region,
      roastLevel: row.roastLevel,
      grindSize: row.grindSize,
      cuppingScore: row.cuppingScore,
      notes: row.notes,
      farmer: row.farmer,
      farm: row.farm,
      isFavorite: row.isFavorite,
      versionVector: row.versionVector,
      packageWeightGrams: row.packageWeightGrams,
      isDeleted: row.isDeleted,
      photoUrl: row.photoUrl,
      reviewNudgeScheduledAt: row.reviewNudgeScheduledAt,
      deletedAt: row.deletedAt,
    );
  }

  CoffeeBeansCompanion _coffeeBeansToCompanion(CoffeeBeansModel model) {
    return CoffeeBeansCompanion(
      beansUuid: Value(model.beansUuid),
      roaster: Value(model.roaster),
      name: Value(model.name),
      origin: Value(model.origin),
      variety: Value(model.variety),
      tastingNotes: Value(model.tastingNotes),
      processingMethod: Value(model.processingMethod),
      elevation: Value(model.elevation),
      harvestDate: Value(model.harvestDate),
      roastDate: Value(model.roastDate),
      region: Value(model.region),
      roastLevel: Value(model.roastLevel),
      grindSize: Value(model.grindSize),
      cuppingScore: Value(model.cuppingScore),
      notes: Value(model.notes),
      farmer: Value(model.farmer),
      farm: Value(model.farm),
      isFavorite: Value(model.isFavorite),
      versionVector: Value(model.versionVector),
      packageWeightGrams: Value(model.packageWeightGrams),
      isDeleted: Value(model.isDeleted),
      photoUrl: Value(model.photoUrl),
      reviewNudgeScheduledAt: Value(model.reviewNudgeScheduledAt),
      deletedAt: Value(model.deletedAt),
    );
  }

  Future<void> insertCoffeeBeans(CoffeeBeansModel beans) async {
    await into(
      coffeeBeans,
    ).insertOnConflictUpdate(_coffeeBeansToCompanion(beans));
  }

  Future<List<String>> fetchAllDistinctFarmers() async {
    final query = selectOnly(coffeeBeans, distinct: true)
      ..addColumns([coffeeBeans.farmer])
      ..where(
        coffeeBeans.farmer.isNotNull() & coffeeBeans.isDeleted.equals(false),
      );
    final farmers = await query
        .map((row) => row.read(coffeeBeans.farmer))
        .get();
    return farmers.whereType<String>().toList();
  }

  Future<List<String>> fetchAllDistinctGrindSizes() async {
    final query = selectOnly(coffeeBeans, distinct: true)
      ..addColumns([coffeeBeans.grindSize])
      ..where(
        coffeeBeans.grindSize.isNotNull() &
            coffeeBeans.isDeleted.equals(false),
      );
    final grindSizes = await query
        .map((row) => row.read(coffeeBeans.grindSize))
        .get();
    return grindSizes
        .whereType<String>()
        .where((value) => value.trim().isNotEmpty)
        .toList();
  }

  Future<List<String>> fetchAllDistinctFarms() async {
    final query = selectOnly(coffeeBeans, distinct: true)
      ..addColumns([coffeeBeans.farm])
      ..where(
        coffeeBeans.farm.isNotNull() & coffeeBeans.isDeleted.equals(false),
      );
    final farms = await query.map((row) => row.read(coffeeBeans.farm)).get();
    return farms.whereType<String>().toList();
  }

  Future<List<CoffeeBeansModel>> fetchAllCoffeeBeans() async {
    final query = select(coffeeBeans)
      ..orderBy([
        (t) => OrderingTerm(expression: t.roastDate, mode: OrderingMode.desc),
      ])
      ..where((t) => t.isDeleted.equals(false)); // Fetch only non-deleted beans
    final List<CoffeeBean> beansList = await query.get();
    return beansList.map(_coffeeBeansFromRow).toList();
  }

  Future<int> countActiveCoffeeBeans() async {
    final query = customSelect(
      'SELECT COUNT(*) AS bean_count '
      'FROM coffee_beans WHERE is_deleted = false',
      readsFrom: {coffeeBeans},
    );
    final row = await query.getSingleOrNull();
    return row?.read<int>('bean_count') ?? 0;
  }

  Future<List<String>> fetchAllDistinctRoasters() async {
    final query = selectOnly(coffeeBeans, distinct: true)
      ..addColumns([coffeeBeans.roaster])
      ..where(
        coffeeBeans.roaster.isNotNull() & coffeeBeans.isDeleted.equals(false),
      );

    final roasters = await query
        .map((row) => row.read(coffeeBeans.roaster)!)
        .get();

    // Group roasters case-insensitively
    final roasterSet = <String, String>{};
    for (final roaster in roasters) {
      final lowerRoaster = roaster.toLowerCase();
      if (!roasterSet.containsKey(lowerRoaster)) {
        roasterSet[lowerRoaster] = roaster;
      }
    }
    return roasterSet.values.toList();
  }

  Future<List<String>> fetchAllDistinctNames() async {
    final query = selectOnly(coffeeBeans, distinct: true)
      ..addColumns([coffeeBeans.name])
      ..where(
        coffeeBeans.name.isNotNull() & coffeeBeans.isDeleted.equals(false),
      ); // Exclude deleted beans
    final names = await query.map((row) => row.read(coffeeBeans.name)).get();
    return names.whereType<String>().toList();
  }

  Future<List<String>> fetchAllDistinctVarieties() async {
    final query = selectOnly(coffeeBeans, distinct: true)
      ..addColumns([coffeeBeans.variety])
      ..where(
        coffeeBeans.variety.isNotNull() & coffeeBeans.isDeleted.equals(false),
      ); // Exclude deleted beans
    final varieties = await query
        .map((row) => row.read(coffeeBeans.variety))
        .get();
    return varieties.whereType<String>().toList();
  }

  Future<List<String>> fetchAllDistinctProcessingMethods() async {
    final query = selectOnly(coffeeBeans, distinct: true)
      ..addColumns([coffeeBeans.processingMethod])
      ..where(
        coffeeBeans.processingMethod.isNotNull() &
            coffeeBeans.isDeleted.equals(false),
      ); // Exclude deleted beans
    final processingMethods = await query
        .map((row) => row.read(coffeeBeans.processingMethod))
        .get();
    return processingMethods.whereType<String>().toList();
  }

  Future<List<String>> fetchAllDistinctRoastLevels() async {
    final query = selectOnly(coffeeBeans, distinct: true)
      ..addColumns([coffeeBeans.roastLevel])
      ..where(
        coffeeBeans.roastLevel.isNotNull() &
            coffeeBeans.isDeleted.equals(false),
      ); // Exclude deleted beans
    final roastLevels = await query
        .map((row) => row.read(coffeeBeans.roastLevel))
        .get();
    return roastLevels.whereType<String>().toList();
  }

  Future<List<String>> fetchAllDistinctOrigins() async {
    final query = selectOnly(coffeeBeans, distinct: true)
      ..addColumns([coffeeBeans.origin])
      ..where(
        coffeeBeans.origin.isNotNull() & coffeeBeans.isDeleted.equals(false),
      );

    final origins = await query
        .map((row) => row.read(coffeeBeans.origin)!)
        .get();

    // Group origins case-insensitively
    final originSet = <String, String>{};
    for (final origin in origins) {
      final lowerOrigin = origin.toLowerCase();
      if (!originSet.containsKey(lowerOrigin)) {
        originSet[lowerOrigin] = origin;
      }
    }
    return originSet.values.toList();
  }

  Future<List<String>> fetchAllDistinctTastingNotes() async {
    final query = selectOnly(coffeeBeans, distinct: true)
      ..addColumns([coffeeBeans.tastingNotes])
      ..where(
        coffeeBeans.tastingNotes.isNotNull() &
            coffeeBeans.isDeleted.equals(false),
      ); // Exclude deleted beans
    final tastingNotes = await query
        .map((row) => row.read(coffeeBeans.tastingNotes))
        .get();
    return tastingNotes
        .whereType<String>()
        .expand((note) => note.split(', '))
        .toList();
  }

  Future<List<String>> fetchAllDistinctRegions() async {
    final query = selectOnly(coffeeBeans, distinct: true)
      ..addColumns([coffeeBeans.region])
      ..where(
        coffeeBeans.region.isNotNull() & coffeeBeans.isDeleted.equals(false),
      ); // Exclude deleted beans
    final regions = await query
        .map((row) => row.read(coffeeBeans.region))
        .get();
    return regions.whereType<String>().toList();
  }

  Future<CoffeeBeansModel?> fetchCoffeeBeansById(int id) async {
    final query = select(coffeeBeans)
      ..where(
        (tbl) => tbl.id.equals(id) & tbl.isDeleted.equals(false),
      ); // Exclude deleted beans
    final beans = await query.getSingleOrNull();
    AppLogger.debug(
      '[CoffeeBeansDao] Query result for ID $id: ${AppLogger.sanitize(beans)}',
    );
    if (beans == null) return null;
    return _coffeeBeansFromRow(beans);
  }

  Future<CoffeeBeansModel?> fetchCoffeeBeansByUuid(String uuid) async {
    final query = select(coffeeBeans)
      ..where(
        (tbl) => tbl.beansUuid.equals(uuid) & tbl.isDeleted.equals(false),
      ); // Exclude deleted beans
    final beans = await query.getSingleOrNull();
    return beans != null ? _coffeeBeansFromRow(beans) : null;
  }

  /// Finds a bean by UUID, including tombstoned rows. INTENDED: unlike
  /// [fetchCoffeeBeansByUuid] this does not filter `is_deleted`, so the
  /// restore path can fetch the row a delete has just tombstoned.
  Future<CoffeeBeansModel?> fetchCoffeeBeansByUuidIncludingDeleted(
    String uuid,
  ) async {
    final query = select(coffeeBeans)
      ..where((tbl) => tbl.beansUuid.equals(uuid));
    final beans = await query.getSingleOrNull();
    return beans != null ? _coffeeBeansFromRow(beans) : null;
  }

  Future<void> updateCoffeeBeans(CoffeeBeansModel beans) async {
    final sanitizedUuid = AppLogger.sanitize(beans.beansUuid);
    final sanitizedName = AppLogger.sanitize(beans.name);
    final sanitizedRoaster = AppLogger.sanitize(beans.roaster);
    AppLogger.debug(
      '[CoffeeBeansDao] DAO updateCoffeeBeans called for UUID: $sanitizedUuid',
    );
    AppLogger.debug(
      '[CoffeeBeansDao] Updating with data - Name: $sanitizedName, Roaster: $sanitizedRoaster',
    );

    try {
      final rowsAffected =
          await (update(coffeeBeans)
                ..where((tbl) => tbl.beansUuid.equals(beans.beansUuid)))
              .write(_coffeeBeansToCompanion(beans));

      AppLogger.debug(
        '[CoffeeBeansDao] Database update completed. Rows affected: $rowsAffected',
      );

      if (rowsAffected == 0) {
        AppLogger.warning(
          '[CoffeeBeansDao] WARNING - No rows were updated! Bean may not exist.',
        );
      }
    } catch (e) {
      AppLogger.error(
        '[CoffeeBeansDao] ERROR in DAO updateCoffeeBeans',
        errorObject: e,
      );
      throw e;
    }
  }

  Future<void> writeEditorFields(CoffeeBeansModel bean) async {
    final fields = _coffeeBeansToCompanion(bean).copyWith(
      isFavorite: const Value.absent(),
      reviewNudgeScheduledAt: const Value.absent(),
      isDeleted: const Value.absent(),
      deletedAt: const Value.absent(),
    );
    await (update(
      coffeeBeans,
    )..where((row) => row.beansUuid.equals(bean.beansUuid))).write(fields);
  }

  Future<void> softDeleteCoffeeBeans(String uuid) async {
    final query = update(coffeeBeans)
      ..where((tbl) => tbl.beansUuid.equals(uuid));
    await query.write(CoffeeBeansCompanion(isDeleted: Value(true)));
  }

  Future<void> deleteCoffeeBeans(String uuid) async {
    // Physical delete only if necessary
    await (delete(
      coffeeBeans,
    )..where((tbl) => tbl.beansUuid.equals(uuid))).go();
  }

  Future<void> insertOrUpdateMultipleCoffeeBeans(
    List<CoffeeBeansModel> beansList,
  ) => mergeCoffeeBeans(
    beansList.map((bean) => _coffeeBeansToCompanion(bean).copyWith(
      // Scheduling state belongs to this installation.
      reviewNudgeScheduledAt: const Value.absent(),
    )),
  );

  /// Downloads and verified account handoffs both reconcile by bag UUID. Read
  /// the destination inside the transaction since the user can brew while a
  /// network request is in flight. A newer local weight must survive the reply.
  Future<void> mergeCoffeeBeans(Iterable<CoffeeBeansCompanion> incoming) async {
    final beans = incoming.toList();
    if (beans.isEmpty) return;
    await transaction(() async {
      // Stay below SQLite's host parameter limit even for a large handoff.
      for (var i = 0; i < beans.length; i += 200) {
        final chunk = beans.skip(i).take(200);
        final ids = chunk.map((bean) => bean.beansUuid.value);
        final rows = await (select(coffeeBeans)
              ..where((t) => t.beansUuid.isIn(ids)))
            .get();
        final existing = {for (final row in rows) row.beansUuid: row};
        await batch((batch) {
          for (final bean in chunk) {
            final old = existing[bean.beansUuid.value];
            if (old == null ||
                beanRevisionWins(bean.versionVector.value, bean.isDeleted.value,
                    old.versionVector, old.isDeleted)) {
              batch.insert(
                coffeeBeans,
                bean,
                onConflict: DoUpdate((_) => bean),
              );
            }
          }
        });
      }
    });
  }

  Future<void> updateReviewNudgeScheduledAt(
      String uuid, DateTime scheduledAt) async {
    await (update(coffeeBeans)..where((tbl) => tbl.beansUuid.equals(uuid)))
        .write(
            CoffeeBeansCompanion(reviewNudgeScheduledAt: Value(scheduledAt)));
  }

  /// Returns beans that are candidates for a "write a review" nudge: not deleted,
  /// never nudged yet, with at least [minBrews] entries in `user_stats` and the
  /// most recent brew within the last [activeWithinDays] days. Ordered by most
  /// recent brew first, limited to [limit].
  Future<List<CoffeeBeansModel>> fetchBeanReviewBacklogCandidates({
    required int activeWithinDays,
    required int minBrews,
    required int limit,
  }) async {
    final cutoff = DateTime.now().subtract(Duration(days: activeWithinDays));
    final rows = await customSelect(
      '''
      SELECT cb.*
      FROM coffee_beans cb
      JOIN user_stats us ON us.coffee_beans_uuid = cb.beans_uuid
      WHERE cb.is_deleted = 0
        AND cb.review_nudge_scheduled_at IS NULL
        AND us.is_deleted = 0
      GROUP BY cb.beans_uuid
      HAVING COUNT(us.stat_uuid) >= ?
        AND MAX(us.created_at) >= ?
      ORDER BY MAX(us.created_at) DESC
      LIMIT ?
      ''',
      variables: [
        Variable.withInt(minBrews),
        Variable.withDateTime(cutoff),
        Variable.withInt(limit),
      ],
      readsFrom: {coffeeBeans, db.userStats},
    ).get();

    return rows.map((row) {
      final bean = coffeeBeans.map(row.data);
      return _coffeeBeansFromRow(bean);
    }).toList();
  }

  /// Returns beans that currently have a pending review nudge: not deleted, with
  /// `review_nudge_scheduled_at` set on or after [since]. The column stores the
  /// *decision* timestamp; the caller derives the fire time from it and drops
  /// any already-past nudges. Ordered most-recent-decision first and limited to
  /// [limit], so the soonest-firing nudges win the limited notification slots.
  Future<List<CoffeeBeansModel>> fetchPendingBeanReviewNudges({
    required DateTime since,
    required int limit,
  }) async {
    final query = select(coffeeBeans)
      ..where((t) =>
          t.isDeleted.equals(false) &
          t.reviewNudgeScheduledAt.isNotNull() &
          t.reviewNudgeScheduledAt.isBiggerOrEqualValue(since))
      ..orderBy([
        (t) => OrderingTerm(
            expression: t.reviewNudgeScheduledAt, mode: OrderingMode.desc),
      ])
      ..limit(limit);
    final List<CoffeeBean> beansList = await query.get();
    return beansList.map(_coffeeBeansFromRow).toList();
  }

  Future<void> updateFavoriteStatus(String uuid, bool isFavorite) async {
    await (update(coffeeBeans)..where((tbl) => tbl.beansUuid.equals(uuid)))
        .write(CoffeeBeansCompanion(isFavorite: Value(isFavorite)));
  }

  Future<void> batchUpdateMissingUuidsAndTimestamps(
    List<CoffeeBeansCompanion> updates,
  ) async {
    await batch((batch) {
      for (final update in updates) {
        if (update.id.present && update.id.value != null) {
          batch.update(
            coffeeBeans,
            update,
            where: (tbl) => tbl.id.equals(update.id.value!),
          );
        } else if (update.beansUuid.present) {
          batch.update(
            coffeeBeans,
            update,
            where: (tbl) => tbl.beansUuid.equals(update.beansUuid.value),
          );
        }
      }
    });
  }

  Future<List<CoffeeBean>> fetchBeansNeedingUpdate() {
    return (select(
      coffeeBeans,
    )..where((tbl) => tbl.versionVector.isNull())).get();
  }

  Future<List<CoffeeBeansModel>> fetchAllBeansWithVersionVectors() async {
    final query = select(coffeeBeans);
    final results = await query.get();
    return results.map(_coffeeBeansFromRow).toList();
  }

  Future<List<CoffeeBeansModel>> fetchBeansByUuids(List<String> uuids) async {
    final query = select(coffeeBeans)
      ..where(
        (tbl) => tbl.beansUuid.isIn(uuids) & tbl.isDeleted.equals(false),
      ); // Fetch only non-deleted beans
    final results = await query.get();
    return results.map(_coffeeBeansFromRow).toList();
  }

  Future<List<CoffeeBeansModel>> fetchCoffeeBeansFiltered({
    List<String>? roasters,
    List<String>? origins,
    bool? isFavorite,
  }) async {
    final query = select(coffeeBeans)..where((t) => t.isDeleted.equals(false));

    if (roasters != null && roasters.isNotEmpty) {
      final lowerRoasters = roasters.map((r) => r.toLowerCase()).toList();
      query.where((t) => t.roaster.lower().isIn(lowerRoasters));
    }

    if (origins != null && origins.isNotEmpty) {
      final lowerOrigins = origins.map((o) => o.toLowerCase()).toList();
      query.where((t) => t.origin.lower().isIn(lowerOrigins));
    }

    if (isFavorite != null) {
      query.where((t) => t.isFavorite.equals(isFavorite));
    }

    query.orderBy([
      (t) => OrderingTerm(expression: t.roastDate, mode: OrderingMode.desc),
    ]);

    final beansList = await query.get();
    return beansList.map(_coffeeBeansFromRow).toList();
  }

  Future<List<String>> fetchOriginsForRoasters(
    List<String> selectedRoasters,
  ) async {
    if (selectedRoasters.isEmpty) {
      return await fetchAllDistinctOrigins();
    }

    final lowerRoasters = selectedRoasters.map((r) => r.toLowerCase()).toList();

    final query = selectOnly(coffeeBeans, distinct: true)
      ..addColumns([coffeeBeans.origin])
      ..where(
        coffeeBeans.origin.isNotNull() &
            coffeeBeans.isDeleted.equals(false) &
            coffeeBeans.roaster.lower().isIn(lowerRoasters),
      );

    final origins = await query
        .map((row) => row.read(coffeeBeans.origin)!)
        .get();

    // Group origins case-insensitively
    final originSet = <String, String>{};
    for (final origin in origins) {
      final lowerOrigin = origin.toLowerCase();
      if (!originSet.containsKey(lowerOrigin)) {
        originSet[lowerOrigin] = origin;
      }
    }
    return originSet.values.toList();
  }
}
