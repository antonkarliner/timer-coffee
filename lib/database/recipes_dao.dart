part of 'database.dart';

@DriftAccessor(
  tables: [Recipes, RecipeLocalizations, Steps, UserRecipePreferences],
)
class RecipesDao extends DatabaseAccessor<AppDatabase> with _$RecipesDaoMixin {
  final AppDatabase db;

  RecipesDao(this.db) : super(db);

  /// INTENDED: tombstoned recipes are NOT filtered here — a diary entry must
  /// still be able to open the recipe it was brewed with; keeping history
  /// viewable is the point of tombstoning.
  Future<RecipeModel?> getRecipeModelById(
    String recipeId,
    String locale,
  ) async {
    final recipeData = await (select(
      recipes,
    )..where((tbl) => tbl.id.equals(recipeId))).getSingleOrNull();
    if (recipeData == null) return null;

    final localizationData = await db.recipeLocalizationsDao
        .getLocalizationForRecipe(recipeId, locale);
    final List<BrewStepModel> steps = await db.stepsDao
        .getLocalizedBrewStepsForRecipe(recipeId, locale);
    final preferences = await db.userRecipePreferencesDao
        .getPreferencesForRecipe(recipeId);

    return RecipeModel(
      id: recipeId,
      name: localizationData?.name ?? '',
      brewingMethodId: recipeData.brewingMethodId,
      coffeeAmount: recipeData.coffeeAmount,
      waterAmount: recipeData.waterAmount,
      waterTemp: recipeData.waterTemp,
      grindSize: localizationData?.grindSize ?? '',
      brewTime: Duration(seconds: recipeData.brewTime),
      shortDescription: localizationData?.shortDescription ?? '',
      steps: steps,
      lastUsed: preferences?.lastUsed,
      isFavorite: preferences?.isFavorite ?? false,
      sweetnessSliderPosition: preferences?.sweetnessSliderPosition ?? 1,
      strengthSliderPosition: preferences?.strengthSliderPosition ?? 2,
      coffeeChroniclerSliderPosition:
          preferences?.coffeeChroniclerSliderPosition ?? 0,
      customCoffeeAmount: preferences?.customCoffeeAmount,
      customWaterAmount: preferences?.customWaterAmount,
      customGrindSize: preferences?.customGrindSize,
      customWaterTemp: preferences?.customWaterTemp,
      vendorId: recipeData.vendorId,
      importId: recipeData.importId,
      isImported: recipeData.isImported,
      originalAuthorId: recipeData.originalAuthorId,
      isPublic: recipeData.isPublic,
    );
  }

  /// Whether [recipeId] is tombstoned (soft-deleted). [getRecipeModelById]
  /// intentionally resolves tombstoned recipes so diary entries stay
  /// readable; callers that must not deep-link a deleted recipe (e.g. the
  /// journey card's favorite tile) check this first and fall back instead.
  Future<bool> isRecipeTombstoned(String recipeId) async {
    final row = await (select(
      recipes,
    )..where((tbl) => tbl.id.equals(recipeId))).getSingleOrNull();
    return row?.isDeleted ?? false;
  }

  Stream<List<({String id, String name, String brewingMethodId})>>
  watchFavoriteRecipeRows(String languageCode) {
    // Preserve preference insertion order and use the first saved name for
    // user recipes, matching getLocalizationForRecipe.
    return customSelect(
      '''
      SELECT r.id, r.brewing_method_id, l.name
      FROM user_recipe_preferences p
      JOIN recipes r ON r.id = p.recipe_id
      LEFT JOIN recipe_localizations l ON l.recipe_id = r.id
        AND (substr(r.id, 1, 4) = 'usr-' OR l.locale = ?)
      WHERE p.is_favorite = 1 AND r.is_deleted = 0
      ORDER BY p.rowid, l.rowid
      ''',
      variables: [Variable(languageCode)],
      readsFrom: {userRecipePreferences, recipes, recipeLocalizations},
    ).watch().map((rows) {
      final favorites =
          <String, ({String id, String name, String brewingMethodId})>{};
      for (final row in rows) {
        final id = row.read<String>('id');
        favorites.putIfAbsent(
          id,
          () => (
            id: id,
            name: row.readNullable<String>('name') ?? id,
            brewingMethodId: row.read<String>('brewing_method_id'),
          ),
        );
      }
      return favorites.values.toList();
    });
  }

  Future<List<RecipeModel>> getAllRecipes(String locale) async {
    // Browse surface: tombstoned recipes must not appear.
    final recipeDatas =
        await (select(recipes)
              ..where((tbl) => tbl.isDeleted.equals(false)))
            .get();
    return await _getRecipeModelsFromQuery(recipeDatas, locale);
  }

  Future<List<RecipeModel>> fetchRecipesForBrewingMethod(
    String brewingMethodId,
    String locale,
  ) async {
    // Browse surface: tombstoned recipes must not appear.
    final recipeDatas =
        await (select(recipes)
              ..where(
                (tbl) =>
                    tbl.brewingMethodId.equals(brewingMethodId) &
                    tbl.isDeleted.equals(false),
              ))
            .get();
    return await _getRecipeModelsFromQuery(recipeDatas, locale);
  }

  Future<List<RecipeModel>> _getRecipeModelsFromQuery(
    List<Recipe> queryResult,
    String locale,
  ) async {
    List<RecipeModel> recipeModels = [];
    for (final recipeData in queryResult) {
      final localizationData = await db.recipeLocalizationsDao
          .getLocalizationForRecipe(recipeData.id, locale);
      final List<BrewStepModel> steps = await db.stepsDao
          .getLocalizedBrewStepsForRecipe(recipeData.id, locale);
      final preferences = await db.userRecipePreferencesDao
          .getPreferencesForRecipe(recipeData.id);

      recipeModels.add(
        RecipeModel(
          id: recipeData.id,
          name: localizationData?.name ?? recipeData.id,
          brewingMethodId: recipeData.brewingMethodId,
          coffeeAmount: recipeData.coffeeAmount,
          waterAmount: recipeData.waterAmount,
          waterTemp: recipeData.waterTemp,
          grindSize: localizationData?.grindSize ?? '',
          brewTime: Duration(seconds: recipeData.brewTime),
          shortDescription: localizationData?.shortDescription ?? '',
          steps: steps,
          lastUsed: preferences?.lastUsed,
          isFavorite: preferences?.isFavorite ?? false,
          sweetnessSliderPosition: preferences?.sweetnessSliderPosition ?? 1,
          strengthSliderPosition: preferences?.strengthSliderPosition ?? 2,
          coffeeChroniclerSliderPosition:
              preferences?.coffeeChroniclerSliderPosition ?? 0,
          customCoffeeAmount: preferences?.customCoffeeAmount,
          customWaterAmount: preferences?.customWaterAmount,
          customGrindSize: preferences?.customGrindSize,
          customWaterTemp: preferences?.customWaterTemp,
          vendorId: recipeData.vendorId,
          importId: recipeData.importId,
          isImported: recipeData.isImported,
          originalAuthorId: recipeData.originalAuthorId,
          isPublic: recipeData.isPublic,
        ),
      );
    }
    return recipeModels;
  }

  /// Sync reconciliation. INTENDED: tombstoned recipes are NOT filtered here —
  /// hiding the row would make sync think it is missing locally and
  /// re-download it, resurrecting the recipe.
  Future<Map<String, DateTime>> fetchIdsAndLastModifiedDates() async {
    final queryResult = await select(recipes).map((row) {
      return MapEntry(row.id, row.lastModified ?? DateTime(0));
    }).get();
    return Map.fromEntries(queryResult);
  }

  Future<void> insertOrUpdateRecipe(RecipesCompanion recipe) async {
    await into(recipes).insertOnConflictUpdate(recipe);
  }

  /// Hard-deletes the recipe row. That cascades through user_stats.recipe_id
  /// and destroys brew history, so user-facing deletion must go through
  /// [softDeleteRecipe] instead. Kept for callers that genuinely need a
  /// physical delete.
  Future<void> deleteRecipe(String recipeId) async {
    await (delete(recipes)..where((t) => t.id.equals(recipeId))).go();
  }

  /// Tombstones a recipe instead of hard-deleting it: the row, its
  /// localizations and its steps survive so diary entries logged with the
  /// recipe stay readable and keep resolving their name and derived water
  /// temperature. [deleteRecipe] would cascade through user_stats and destroy
  /// that history. `lastModified` is deliberately NOT bumped: it feeds the
  /// catalog sync watermark via [fetchLastModified].
  Future<void> softDeleteRecipe(String recipeId) async {
    await (update(recipes)..where((tbl) => tbl.id.equals(recipeId))).write(
      RecipesCompanion(
        isDeleted: const Value(true),
        deletedAt: Value(DateTime.now().toUtc()),
      ),
    );
  }

  /// Clears a tombstone written by [softDeleteRecipe]: the recipe becomes
  /// live again on the browse surfaces while its localizations, steps and
  /// diary history stay untouched. `lastModified` is deliberately NOT bumped,
  /// for the same reason [softDeleteRecipe] does not bump it: it feeds the
  /// catalog sync watermark via [fetchLastModified].
  Future<void> restoreRecipe(String recipeId) async {
    await (update(recipes)..where((tbl) => tbl.id.equals(recipeId))).write(
      RecipesCompanion(
        isDeleted: const Value(false),
        deletedAt: const Value(null),
      ),
    );
  }

  /// Applies confirmed catalog membership without changing recipe content or
  /// its sync timestamp. A returning recipe can still have its old timestamp.
  Future<void> reconcileCatalogMembership(Set<String> catalogIds) async {
    final catalogRows = await (select(
      recipes,
    )..where((row) => row.id.like('usr-%').not())).get();
    for (final recipe in catalogRows) {
      final isInCatalog = catalogIds.contains(recipe.id);
      if (isInCatalog && recipe.isDeleted) {
        await restoreRecipe(recipe.id);
      } else if (!isInCatalog && !recipe.isDeleted) {
        await softDeleteRecipe(recipe.id);
      }
    }
  }

  /// Sync watermark for the catalog fetch. INTENDED: tombstoned recipes are
  /// NOT filtered here — filtering could move the watermark and break
  /// incremental catalog sync.
  Future<DateTime?> fetchLastModified() async {
    final query = select(recipes)
      ..where((row) => row.id.like('usr-%').not())
      ..orderBy([
        (t) =>
            OrderingTerm(expression: t.lastModified, mode: OrderingMode.desc),
      ])
      ..limit(1);
    final result = await query.getSingleOrNull();
    return result?.lastModified;
  }

  Future<List<Recipe>> getUserRecipes() async {
    // Management surface ("Your recipes"): tombstoned recipes must not appear.
    return (select(recipes)
          ..where(
            (tbl) => tbl.id.like('usr-%') & tbl.isDeleted.equals(false),
          ))
        .get();
  }

  Future<List<Recipe>> getImportedRecipes() async {
    // Imported-recipes listing: tombstoned recipes must not appear.
    return (select(recipes)..where(
          (tbl) =>
              tbl.isImported.equals(true) &
              tbl.importId.isNotNull() &
              tbl.isDeleted.equals(false),
        ))
        .get();
  }

  /// Finds a recipe by its import ID, including tombstoned rows. INTENDED: a
  /// re-import must find the existing (possibly tombstoned) row so it updates
  /// it instead of creating a duplicate; the import/save path then clears the
  /// tombstone.
  Future<Recipe?> getRecipeByImportId(String importId) async {
    return (select(
      recipes,
    )..where((tbl) => tbl.importId.equals(importId))).getSingleOrNull();
  }

  // Get imported recipes for a specific user (used to check for initial upload)
  Future<List<Recipe>> getImportedRecipesForUserNotYetUploaded(
    String userId,
  ) async {
    return (select(recipes)..where(
          (tbl) =>
              tbl.vendorId.equals('usr-$userId') & // Belongs to the user
              tbl.isImported.equals(true),
        )) // Is marked as imported
        .get();
  }

  // Generic update method for a recipe
  Future<int> updateRecipe(String recipeId, RecipesCompanion data) async {
    return (update(
      recipes,
    )..where((tbl) => tbl.id.equals(recipeId))).write(data);
  }

  // Get user recipes modified after a certain time
  // Include recipes needing moderation so they can sync their status
  // INTENDED: tombstoned recipes are NOT filtered here — the sync upload leg
  // must still see them so deletion state can travel up to Supabase.
  Future<List<Recipe>> getUserRecipesModifiedAfter(
    DateTime? afterTime,
    String userId,
  ) async {
    final query = select(recipes)
      ..where(
        (tbl) => tbl.vendorId.equals('usr-$userId'),
      ); // Include all user recipes

    if (afterTime != null) {
      // Ensure comparison is done in UTC
      query.where(
        (tbl) => tbl.lastModified.isBiggerThanValue(afterTime.toUtc()),
      );
    }

    return query.get();
  }

  // --- Methods for Moderation Flag ---

  // Set the needs_moderation_review flag to true for a specific recipe
  Future<void> setNeedsModerationReview(
    String recipeId,
    bool needsReview,
  ) async {
    await (update(recipes)..where((tbl) => tbl.id.equals(recipeId))).write(
      RecipesCompanion(needsModerationReview: Value(needsReview)),
    );
  }

  // Get all recipes that need moderation review (only public recipes)
  // A deleted recipe needs no moderation, so tombstones are filtered out.
  Future<List<Recipe>> getRecipesNeedingModeration() async {
    return (select(recipes)..where(
          (tbl) =>
              tbl.needsModerationReview.equals(true) &
              tbl.isPublic.equals(true) &
              tbl.isDeleted.equals(false),
        ))
        .get();
  }
}
