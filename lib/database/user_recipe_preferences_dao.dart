part of 'database.dart';

@DriftAccessor(tables: [UserRecipePreferences])
class UserRecipePreferencesDao extends DatabaseAccessor<AppDatabase>
    with _$UserRecipePreferencesDaoMixin {
  final AppDatabase db;

  UserRecipePreferencesDao(this.db) : super(db);

  Future<UserRecipePreference?> getPreferencesForRecipe(String recipeId) async {
    return (select(
      db.userRecipePreferences,
    )..where((tbl) => tbl.recipeId.equals(recipeId))).getSingleOrNull();
  }

  Future<void> updatePreferences(
    String recipeId, {
    bool? isFavorite,
    int? sweetnessSliderPosition,
    int? strengthSliderPosition,
    int? coffeeChroniclerSliderPosition,
    double? customCoffeeAmount,
    double? customWaterAmount,
    String? customGrindSize,
    double? customWaterTemp,
  }) async {
    // Check if the entry exists.
    final existingPreference = await (select(
      userRecipePreferences,
    )..where((tbl) => tbl.recipeId.equals(recipeId))).getSingleOrNull();

    UserRecipePreferencesCompanion preferencesCompanion;

    if (existingPreference == null) {
      // If creating a new entry, default isFavorite to false if not provided.
      preferencesCompanion = UserRecipePreferencesCompanion(
        recipeId: Value(recipeId),
        isFavorite: Value(isFavorite ?? false),
        lastUsed: Value(DateTime.now()),
        sweetnessSliderPosition: sweetnessSliderPosition == null
            ? Value.absent()
            : Value(sweetnessSliderPosition),
        strengthSliderPosition: strengthSliderPosition == null
            ? Value.absent()
            : Value(strengthSliderPosition),
        coffeeChroniclerSliderPosition: coffeeChroniclerSliderPosition == null
            ? Value.absent()
            : Value(coffeeChroniclerSliderPosition),
        customCoffeeAmount: customCoffeeAmount == null
            ? Value.absent()
            : Value(customCoffeeAmount),
        customWaterAmount: customWaterAmount == null
            ? Value.absent()
            : Value(customWaterAmount),
        customGrindSize: customGrindSize == null
            ? Value.absent()
            : Value(customGrindSize),
        customWaterTemp: customWaterTemp == null
            ? Value.absent()
            : Value(customWaterTemp),
      );
      await into(userRecipePreferences).insert(preferencesCompanion);
    } else {
      // If updating an existing entry, only include isFavorite if explicitly provided.
      preferencesCompanion = UserRecipePreferencesCompanion(
        lastUsed: Value(DateTime.now()),
        sweetnessSliderPosition: sweetnessSliderPosition == null
            ? Value.absent()
            : Value(sweetnessSliderPosition),
        strengthSliderPosition: strengthSliderPosition == null
            ? Value.absent()
            : Value(strengthSliderPosition),
        coffeeChroniclerSliderPosition: coffeeChroniclerSliderPosition == null
            ? Value.absent()
            : Value(coffeeChroniclerSliderPosition),
        customCoffeeAmount: customCoffeeAmount == null
            ? Value.absent()
            : Value(customCoffeeAmount),
        customWaterAmount: customWaterAmount == null
            ? Value.absent()
            : Value(customWaterAmount),
        customGrindSize: customGrindSize == null
            ? Value.absent()
            : Value(customGrindSize),
        customWaterTemp: customWaterTemp == null
            ? Value.absent()
            : Value(customWaterTemp),
      );

      if (isFavorite != null) {
        preferencesCompanion = preferencesCompanion.copyWith(
          isFavorite: Value(isFavorite),
        );
      }

      await (update(userRecipePreferences)
            ..where((tbl) => tbl.recipeId.equals(recipeId)))
          .write(preferencesCompanion);
    }
  }

  /// Clears the per-user custom coffee/water amount overrides for a recipe.
  ///
  /// Used when the recipe's base amounts are edited: the old absolute override
  /// (a fixed brew size from a previous "Start brewing") no longer matches the
  /// new base and would otherwise keep rescaling the steps on the detail screen.
  /// Writes explicit nulls (unlike [updatePreferences], where null means "leave
  /// unchanged"). Don't create a default preference or change the last-used
  /// recipe. Track the reset separately for the next signed-in reconciliation.
  Future<void> clearCustomAmounts(String recipeId) async {
    final resetAt = DateTime.now().toUtc();
    await (update(
      userRecipePreferences,
    )..where((tbl) => tbl.recipeId.equals(recipeId))).write(
      const UserRecipePreferencesCompanion(
        customCoffeeAmount: Value(null),
        customWaterAmount: Value(null),
      ),
    );
    await db.accountScope?.recordAmountReset(recipeId, resetAt);
  }

  /// Clears the per-user grind size override for a recipe, so it follows the
  /// recipe's default (in the app's current language) again. Writes an
  /// explicit null, like [clearCustomAmounts]. No-op when no preference row
  /// exists.
  Future<void> clearCustomGrindSize(String recipeId) async {
    await (update(
      userRecipePreferences,
    )..where((tbl) => tbl.recipeId.equals(recipeId))).write(
      const UserRecipePreferencesCompanion(customGrindSize: Value(null)),
    );
  }

  /// Clears grind size overrides that equal one of the same recipe's
  /// localized defaults (trimmed, case-sensitive). Before the recipe page
  /// saved only real edits, every Next tap stored the current language's
  /// default as an override. Writes explicit nulls, like
  /// [clearCustomGrindSize], leaving every other field unchanged. Returns
  /// the recipe ids whose overrides were cleared.
  Future<List<String>> clearGrindOverridesMatchingDefaults() async {
    return transaction(() async {
      final rows = await customSelect(
        'SELECT p.recipe_id, p.custom_grind_size, l.grind_size '
        'FROM user_recipe_preferences p '
        'JOIN recipe_localizations l ON l.recipe_id = p.recipe_id '
        'WHERE p.custom_grind_size IS NOT NULL',
        readsFrom: {userRecipePreferences, db.recipeLocalizations},
      ).get();
      final recipeIds = rows
          .where(
            (row) =>
                row.read<String>('custom_grind_size').trim() ==
                row.read<String>('grind_size').trim(),
          )
          .map((row) => row.read<String>('recipe_id'))
          .toSet();

      await batch((batch) {
        for (final recipeId in recipeIds) {
          batch.update(
            userRecipePreferences,
            const UserRecipePreferencesCompanion(customGrindSize: Value(null)),
            where: (tbl) => tbl.recipeId.equals(recipeId),
          );
        }
      });
      return recipeIds.toList();
    });
  }

  Future<UserRecipePreference?> getLastUsedRecipe() async {
    return (select(userRecipePreferences)
          ..orderBy([(tbl) => OrderingTerm.desc(tbl.lastUsed)])
          ..limit(1))
        .getSingleOrNull();
  }

  // Additional method to fetch preferences for displaying or editing in the UI
  Future<Map<String, dynamic>> getRecipePreferences(String recipeId) async {
    final prefs = await getPreferencesForRecipe(recipeId);
    return {
      "isFavorite": prefs?.isFavorite,
      "lastUsed": prefs?.lastUsed,
      "sweetnessSliderPosition": prefs?.sweetnessSliderPosition,
      "strengthSliderPosition": prefs?.strengthSliderPosition,
      "coffeeChroniclerSliderPosition": prefs?.coffeeChroniclerSliderPosition,
      "customCoffeeAmount": prefs?.customCoffeeAmount,
      "customWaterAmount": prefs?.customWaterAmount,
      "customGrindSize": prefs?.customGrindSize,
      "customWaterTemp": prefs?.customWaterTemp,
    };
  }

  Future<List<UserRecipePreference>> getFavoritePreferences() async {
    final query = select(userRecipePreferences).join([
      innerJoin(
        db.recipes,
        db.recipes.id.equalsExp(userRecipePreferences.recipeId) &
            db.recipes.isDeleted.equals(false),
        useColumns: false,
      ),
    ])..where(userRecipePreferences.isFavorite.equals(true));
    return query.map((row) => row.readTable(userRecipePreferences)).get();
  }

  Future<int> countAllPreferences() async {
    final query = customSelect(
      'SELECT COUNT(*) AS preference_count FROM user_recipe_preferences',
      readsFrom: {userRecipePreferences},
    );
    final row = await query.getSingleOrNull();
    return row?.read<int>('preference_count') ?? 0;
  }

  Future<int> countFavoritePreferences() async {
    final query = customSelect(
      'SELECT COUNT(*) AS favorite_count '
      'FROM user_recipe_preferences WHERE is_favorite = true',
      readsFrom: {userRecipePreferences},
    );
    final row = await query.getSingleOrNull();
    return row?.read<int>('favorite_count') ?? 0;
  }

  Future<void> insertOrUpdateMultiplePreferences(
    List<UserRecipePreferencesCompanion> preferences,
  ) async {
    await batch((batch) {
      batch.insertAllOnConflictUpdate(userRecipePreferences, preferences);
    });
  }

  // Also add this method to fetch all preferences
  Future<List<UserRecipePreference>> getAllPreferences() {
    return select(userRecipePreferences).get();
  }
}
