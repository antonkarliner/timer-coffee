import '../utils/recipe_schedule_limits.dart';
import 'dart:async';
import 'package:flutter/foundation.dart';
import '../models/recipe_model.dart';
import '../database/database.dart';
import 'package:drift/drift.dart' as drift;
import 'package:uuid/uuid.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:coffee_timer/config/network_timeouts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/recipe_publication.dart';
import '../services/analytics_service.dart';
import '../utils/app_logger.dart';

class UserRecipeProvider with ChangeNotifier {
  List<RecipeModel> _userRecipes = [];
  final AppDatabase _database;
  final Uuid uuid = const Uuid();

  SupabaseClient get _client =>
      _database.accountScope?.client ?? Supabase.instance.client;

  User? get _currentUser {
    final scope = _database.accountScope;
    return scope == null
        ? Supabase.instance.client.auth.currentUser
        : scope.syncUser;
  }

  UserRecipeProvider(this._database);

  List<RecipeModel> get userRecipes => [..._userRecipes];

  Future<void> createUserRecipe(RecipeModel recipe) async {
    validateRecipeSchedule(recipe.steps.map((step) => step.time.inSeconds));
    // Get current user from Supabase
    final owner = localRecipeOwner(_database, _currentUser?.id);
    if (owner == null || !recipe.id.startsWith('usr-$owner-')) {
      throw StateError('Recipe belongs to another account');
    }
    // Locale-agnostic policy for user recipes: canonicalize to 'en' on write
    const String effectiveLocale = 'en';

    // Create a recipe with vendor ID
    final recipeWithVendorId = recipe.copyWith(
      vendorId: 'usr-$owner',
      isPublic: false,
    );

    // Add debug logging
    AppLogger.debug(
      'Creating user recipe with vendor_id: ${AppLogger.sanitize(recipeWithVendorId.vendorId)}',
    );

    // Wrap database operations in a transaction
    await _database.transaction(() async {
      final recipeCompanion = RecipesCompanion(
        id: drift.Value(recipeWithVendorId.id),
        brewingMethodId: drift.Value(recipeWithVendorId.brewingMethodId),
        coffeeAmount: drift.Value(recipeWithVendorId.coffeeAmount),
        waterAmount: drift.Value(recipeWithVendorId.waterAmount),
        waterTemp: recipeWithVendorId.waterTemp != null
            ? drift.Value(recipeWithVendorId.waterTemp!)
            : const drift.Value.absent(),
        brewTime: drift.Value(recipeWithVendorId.brewTime.inSeconds),
        vendorId: drift.Value(recipeWithVendorId.vendorId),
        importId: drift.Value(recipeWithVendorId.importId),
        originalAuthorId: drift.Value(recipeWithVendorId.originalAuthorId),
        lastModified: drift.Value(DateTime.now().toUtc()), // Use UTC time
        isPublic: drift.Value(
          recipeWithVendorId.isPublic,
        ), // Include isPublic field
        // A write (re)creating a recipe id always produces a live recipe;
        // never leave a stale tombstone on it.
        isDeleted: const drift.Value(false),
        deletedAt: const drift.Value(null),
      );
      await _database.recipesDao.insertOrUpdateRecipe(recipeCompanion);

      // Clean any existing steps for this recipe across all locales before inserting (defensive)
      await _database.stepsDao.deleteStepsForRecipe(recipeWithVendorId.id);

      // Insert steps using canonical locale 'en'
      for (final step in recipeWithVendorId.steps) {
        final stepCompanion = StepsCompanion(
          id: drift.Value(uuid.v4()),
          recipeId: drift.Value(recipeWithVendorId.id),
          stepOrder: drift.Value(step.order),
          description: drift.Value(step.description),
          time: drift.Value(step.time.inSeconds.toString()),
          locale: drift.Value(effectiveLocale),
        );
        await _database.stepsDao.insertOrUpdateStep(stepCompanion);
      }

      // Insert localization using canonical locale 'en'
      final localizationCompanion = RecipeLocalizationsCompanion(
        id: drift.Value(uuid.v4()),
        recipeId: drift.Value(recipeWithVendorId.id),
        name: drift.Value(recipeWithVendorId.name),
        grindSize: drift.Value(recipeWithVendorId.grindSize),
        shortDescription: drift.Value(recipeWithVendorId.shortDescription),
        locale: drift.Value(effectiveLocale),
      );
      await _database.recipeLocalizationsDao.insertOrUpdateLocalization(
        localizationCompanion,
      );
    });

    // Removed duplicate call here

    _userRecipes.add(recipeWithVendorId);
    notifyListeners();
  }

  Future<void> updateUserRecipe(RecipeModel recipe) async {
    validateRecipeSchedule(recipe.steps.map((step) => step.time.inSeconds));
    // Locale-agnostic policy for user recipes: canonicalize to 'en' on write
    const String effectiveLocale = 'en';
    AppLogger.debug(
      "UserRecipeProvider.updateUserRecipe: using canonical effectiveLocale = '$effectiveLocale'",
    );

    // Get current user from Supabase for authentication check
    final user = _currentUser;

    final existingRecipe = await (_database.select(
      _database.recipes,
    )..where((tbl) => tbl.id.equals(recipe.id))).getSingleOrNull();
    final owner = localRecipeOwner(_database, user?.id);
    if (!canUseLocalRecipe(
      _database,
      recipe.id,
      existingRecipe?.vendorId ?? recipe.vendorId,
      owner,
    )) {
      throw StateError('Recipe belongs to another account');
    }

    // When the recipe's base coffee/water amounts change, any saved per-user
    // custom amount override (written by "Start brewing") becomes stale: it is a
    // fixed brew size that no longer matches the new base and would keep
    // rescaling the steps on the detail screen. Clear it so the edit takes hold.
    final bool baseAmountsChanged =
        existingRecipe != null &&
        (existingRecipe.coffeeAmount != recipe.coffeeAmount ||
            existingRecipe.waterAmount != recipe.waterAmount);

    final recipeCompanion = RecipesCompanion(
      id: drift.Value(recipe.id),
      brewingMethodId: drift.Value(recipe.brewingMethodId),
      coffeeAmount: drift.Value(recipe.coffeeAmount),
      waterAmount: drift.Value(recipe.waterAmount),
      waterTemp: recipe.waterTemp != null
          ? drift.Value(recipe.waterTemp!)
          : const drift.Value.absent(),
      brewTime: drift.Value(recipe.brewTime.inSeconds),
      vendorId: drift.Value(recipe.vendorId),
      lastModified: drift.Value(DateTime.now().toUtc()), // Use UTC time
      importId: recipe.importId != null
          ? drift.Value(recipe.importId!)
          : const drift.Value.absent(),
      isImported: drift.Value(recipe.isImported),
      originalAuthorId: recipe.originalAuthorId != null
          ? drift.Value(recipe.originalAuthorId!)
          : const drift.Value.absent(),
      // A content edit cannot change the audience. A public row's new local
      // content is a draft until the server publishes that exact revision.
      needsModerationReview: drift.Value(existingRecipe?.isPublic ?? false),
      // Saving over an existing recipe id always produces a live recipe:
      // clear any tombstone so a deleted-then-recreated recipe is visible
      // again instead of staying invisible in every filtered list.
      isDeleted: const drift.Value(false),
      deletedAt: const drift.Value(null),
    );

    // Wrap database operations in a transaction
    await _database.transaction(() async {
      await _database.recipesDao.insertOrUpdateRecipe(recipeCompanion);

      if (baseAmountsChanged) {
        await _database.userRecipePreferencesDao.clearCustomAmounts(recipe.id);
      }

      // Update steps for user recipes: delete ALL existing steps across locales, then recreate under canonical 'en'
      await _database.stepsDao.deleteStepsForRecipe(recipe.id);

      for (final step in recipe.steps) {
        final stepCompanion = StepsCompanion(
          id: drift.Value(uuid.v4()),
          recipeId: drift.Value(recipe.id),
          stepOrder: drift.Value(step.order),
          description: drift.Value(step.description),
          time: drift.Value(step.time.inSeconds.toString()),
          locale: drift.Value(effectiveLocale),
        );
        await _database.stepsDao.insertOrUpdateStep(stepCompanion);
      }

      // Update localization: remove all localizations for this recipe, then insert canonical 'en'
      try {
        await _database.recipeLocalizationsDao.deleteLocalizationsForRecipe(
          recipe.id,
        );
      } catch (e) {
        AppLogger.error("Error deleting localizations", errorObject: e);
      }

      // Then create a new localization entry using the canonical locale 'en'.
      final localizationCompanion = RecipeLocalizationsCompanion(
        id: drift.Value(uuid.v4()),
        recipeId: drift.Value(recipe.id),
        name: drift.Value(recipe.name),
        grindSize: drift.Value(recipe.grindSize),
        shortDescription: drift.Value(recipe.shortDescription),
        locale: drift.Value(effectiveLocale),
      );
      await _database.recipeLocalizationsDao.insertOrUpdateLocalization(
        localizationCompanion,
      );
    });

    // Mirror the cleared override to Supabase so the next preference download
    // does not restore the stale amount. Fire-and-forget; the local DB is the
    // source of truth. Skipped for anonymous users (no remote prefs).
    if (baseAmountsChanged &&
        user != null &&
        !user.isAnonymous &&
        recipe.id.startsWith('usr-')) {
      unawaited(_clearCustomAmountsInSupabase(recipe.id, user.id));
    }

    final index = _userRecipes.indexWhere((element) => element.id == recipe.id);
    if (index >= 0) {
      _userRecipes[index] = recipe.copyWith(
        isPublic: existingRecipe?.isPublic ?? false,
      );
      notifyListeners();
    }
  }

  /// Nulls the custom coffee/water override for [recipeId] in Supabase so a
  /// later preference download cannot re-apply a stale brew size after the
  /// recipe's base amounts were edited.
  Future<void> _clearCustomAmountsInSupabase(
    String recipeId,
    String userId,
  ) async {
    try {
      await _client
          .from('user_recipe_preferences')
          .update({
            'custom_coffee_amount': null,
            'custom_water_amount': null,
            'last_used': DateTime.now().toUtc().toIso8601String(),
          })
          .eq('user_id', userId)
          .eq('recipe_id', recipeId)
          .timeout(NetworkTimeouts.handshake);
    } catch (e) {
      AppLogger.warning(
        'Failed to clear custom amounts in Supabase',
        errorObject: e,
      );
    }
  }

  Future<Recipe> _ownedRecipeForDeletion(String recipeId) async {
    final row = await (_database.select(
      _database.recipes,
    )..where((r) => r.id.equals(recipeId))).getSingleOrNull();
    if (row == null) throw StateError('Recipe not found');
    final userId = _currentUser?.id;
    if ((_database.accountScope != null || userId != null) &&
        !canUseLocalRecipe(
          _database,
          recipeId,
          row.vendorId,
          localRecipeOwner(_database, userId),
        )) {
      throw StateError('Recipe belongs to another account');
    }
    return row;
  }

  Future<void> deleteUserRecipe(String recipeId) async {
    final user = _currentUser;
    final prefs = await SharedPreferences.getInstance();
    final owner = user?.id ?? _database.accountScope?.userId;
    final key =
        owner == null ||
            user?.isAnonymous == true ||
            !recipeId.startsWith('usr-$owner-')
        ? null
        : pendingRecipeDeletionKey(owner, recipeId);
    final prior = key == null ? null : prefs.getString(key);
    final recipe = await _ownedRecipeForDeletion(recipeId);

    bool superseded() {
      final pending = key == null ? null : prefs.getString(key);
      return pending != null && pending != prior;
    }

    Future<void> commitDelete() async {
      final brewCount = await _database.userStatsDao.countBrewsForRecipe(
        recipeId,
      );
      final committed = await _database.transaction(() async {
        await _ownedRecipeForDeletion(recipeId);
        // Undo can commit locally while the remote delete is in flight.
        // Its journal entry stays in place until this operation finishes.
        if (superseded()) return false;

        // Keep the steps, localizations and linked diary entries intact.
        await _database.recipesDao.softDeleteRecipe(recipeId);
        await _database.recipesDao.updateRecipe(
          recipeId,
          const RecipesCompanion(isPublic: drift.Value(false)),
        );
        if (key != null && user == null) {
          await queueRecipeDeletion(prefs, key, true);
        }
        return true;
      });
      if (!committed) return;
      if (user != null &&
          key != null &&
          prior != null &&
          prefs.getString(key) == prior) {
        await prefs.remove(key);
      }

      AnalyticsService.maybeInstance?.track(
        'user_recipe_deleted',
        properties: {'brew_count': brewCount, 'is_public': recipe.isPublic},
      );
      _userRecipes.removeWhere((element) => element.id == recipeId);
      notifyListeners();
    }

    if (user == null || key == null) {
      await commitDelete();
      return;
    }

    // Signed-in deletes remain remote-first. A failed request must neither
    // change the local recipe nor supersede a previously queued Undo.
    await inRecipeDeletionOrder(key, () async {
      if (superseded()) return;
      if (_currentUser?.id != user.id) throw StateError('Recipe owner changed');
      final modified = DateTime.now().toUtc().toIso8601String();
      final deleted = await _client
          .from('user_recipes')
          .update({
            'is_deleted': true,
            'ispublic': false,
            'deleted_at': modified,
            'last_modified': modified,
          })
          .eq('id', recipeId)
          .eq('vendor_id', 'usr-${user.id}')
          .select('id')
          .timeout(NetworkTimeouts.handshake);
      if (deleted.isEmpty) {
        // A local recipe may never have been uploaded. A live remote row,
        // however, means the delete failed and must not cancel a pending Undo.
        final remote = await _client
            .from('user_recipes')
            .select('is_deleted')
            .eq('id', recipeId)
            .eq('vendor_id', 'usr-${user.id}')
            .maybeSingle()
            .timeout(NetworkTimeouts.handshake);
        if (remote != null && remote['is_deleted'] != true) {
          throw StateError('Recipe deletion was not confirmed');
        }
      }

      // Preference cleanup is best effort. Never delete related user_stats.
      try {
        await _client
            .from('user_recipe_preferences')
            .delete()
            .match({'user_id': user.id, 'recipe_id': recipeId})
            .timeout(NetworkTimeouts.handshake);
      } catch (error) {
        AppLogger.warning(
          'Could not delete recipe preferences',
          errorObject: error,
        );
      }
      await commitDelete();
    });
  }

  /// Undo is immediate locally. Keep a durable intent until the matching
  /// owner's remote row confirms it, even when the session is still valid.
  Future<void> restoreUserRecipe(String recipeId) async {
    final prefs = await SharedPreferences.getInstance();
    final owner = await _database.transaction(() async {
      await _ownedRecipeForDeletion(recipeId);
      final user = _currentUser;
      final owner = user?.id ?? _database.accountScope?.userId;
      await _database.recipesDao.restoreRecipe(recipeId);
      if (owner == null ||
          user?.isAnonymous == true ||
          !recipeId.startsWith('usr-$owner-')) {
        return null;
      }
      await queueRecipeDeletion(
        prefs,
        pendingRecipeDeletionKey(owner, recipeId),
        false,
      );
      return owner;
    });

    if (owner != null && _currentUser?.id == owner) {
      unawaited(
        syncPendingRecipeDeletion(
          _database,
          _client,
          owner,
          prefs,
          recipeId,
        ).catchError((Object error) {
          AppLogger.warning('Recipe restore is pending', errorObject: error);
        }),
      );
    }
    await loadUserRecipes();
  }

  Future<void> unpublishRecipe(String recipeId) async {
    final client = _client;
    final user = _currentUser;
    final row = await (_database.select(
      _database.recipes,
    )..where((tbl) => tbl.id.equals(recipeId))).getSingleOrNull();
    if (user == null ||
        user.isAnonymous ||
        row == null ||
        !ownsUserRecipe(recipeId, row.vendorId, user.id)) {
      throw StateError('Recipe belongs to another account');
    }

    final prefs = await SharedPreferences.getInstance();
    final key = pendingRecipeWithdrawalKey(user.id, recipeId);
    if (!await prefs.setBool(key, true)) {
      throw StateError('Could not save pending recipe withdrawal');
    }
    if (!await confirmRecipeWithdrawal(_database, client, user.id, recipeId)) {
      throw const PendingRecipeWithdrawal();
    }

    final index = _userRecipes.indexWhere((element) => element.id == recipeId);
    if (index >= 0) {
      _userRecipes[index] = _userRecipes[index].copyWith(isPublic: false);
    }
    notifyListeners();
  }

  // Returns the ID of the newly created recipe, or null on failure.
  Future<String?> copyUserRecipe(RecipeModel originalRecipe) async {
    validateRecipeSchedule(
      originalRecipe.steps.map((step) => step.time.inSeconds),
    );
    final owner = localRecipeOwner(_database, _currentUser?.id);
    if (owner == null) {
      throw StateError('The local recipe library is no longer active');
    }
    // Locale-agnostic policy for user recipes: canonicalize to 'en' on write
    const String effectiveLocale = 'en';

    // Generate new ID and vendor ID
    final now = DateTime.now(); // Keep local 'now' for timestamp generation
    final nowUtc = now.toUtc(); // Get UTC time for database storage
    final timestamp =
        '${now.year.toString().substring(2)}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}${now.second.toString().padLeft(2, '0')}';
    final newRecipeId = 'usr-$owner-$timestamp';
    // Make sure to use the full user ID to match the RLS policy
    final newVendorId = 'usr-$owner';

    try {
      await _database.transaction(() async {
        // 1. Insert new Recipe entry
        final recipeCompanion = RecipesCompanion(
          id: drift.Value(newRecipeId),
          brewingMethodId: drift.Value(originalRecipe.brewingMethodId),
          coffeeAmount: drift.Value(originalRecipe.coffeeAmount),
          waterAmount: drift.Value(originalRecipe.waterAmount),
          waterTemp: originalRecipe.waterTemp != null
              ? drift.Value(originalRecipe.waterTemp!)
              : const drift.Value.absent(),
          brewTime: drift.Value(originalRecipe.brewTime.inSeconds),
          vendorId: drift.Value(newVendorId),
          lastModified: drift.Value(nowUtc), // Use UTC time
          // importId is provenance (original author attribution) and must
          // survive copying; isImported is a UX flag meaning "not yours yet"
          // and a copy is always the user's own recipe.
          importId: originalRecipe.importId != null
              ? drift.Value(originalRecipe.importId!)
              : const drift.Value.absent(),
          isImported: const drift.Value(false),
          originalAuthorId: originalRecipe.originalAuthorId != null
              ? drift.Value(originalRecipe.originalAuthorId!)
              : const drift.Value.absent(),
          isPublic: const drift.Value(false),
          // A copy is always a live recipe.
          isDeleted: const drift.Value(false),
          deletedAt: const drift.Value(null),
        );
        // Use insertOrUpdate, which handles potential (though unlikely) conflicts
        await _database.recipesDao.insertOrUpdateRecipe(recipeCompanion);

        // 2. Insert new Steps entries (canonical 'en')
        for (final step in originalRecipe.steps) {
          final stepCompanion = StepsCompanion(
            id: drift.Value(uuid.v4()), // New unique ID for the step
            recipeId: drift.Value(newRecipeId), // Link to the new recipe
            stepOrder: drift.Value(step.order),
            description: drift.Value(step.description),
            time: drift.Value(step.time.inSeconds.toString()),
            locale: drift.Value(effectiveLocale), // Canonical 'en'
          );
          // Use insertOrUpdate
          await _database.stepsDao.insertOrUpdateStep(stepCompanion);
        }

        // 3. Insert new RecipeLocalizations entry (canonical 'en')
        final localizationCompanion = RecipeLocalizationsCompanion(
          id: drift.Value(uuid.v4()), // New unique ID for localization
          recipeId: drift.Value(newRecipeId), // Link to the new recipe
          name: drift.Value('${originalRecipe.name} (Copy)'), // Add suffix
          grindSize: drift.Value(originalRecipe.grindSize),
          shortDescription: drift.Value(originalRecipe.shortDescription),
          locale: drift.Value(effectiveLocale), // Canonical 'en'
        );
        // Use insertOrUpdate
        await _database.recipeLocalizationsDao.insertOrUpdateLocalization(
          localizationCompanion,
        );

        // 4. Insert default UserRecipePreferences using the existing update method
        // which handles insertion if the record doesn't exist.
        await _database.userRecipePreferencesDao.updatePreferences(
          newRecipeId,
          isFavorite: false, // Explicitly set default
          customGrindSize: originalRecipe.customGrindSize,
          customWaterTemp: originalRecipe.customWaterTemp,
        );
      });

      // Add to local state (optional, as refresh should handle it)
      // final copiedRecipeModel = await _database.recipesDao.getRecipeModelById(newRecipeId, effectiveLocale);
      // if (copiedRecipeModel != null) {
      //   _userRecipes.add(copiedRecipeModel);
      // }
      notifyListeners(); // Notify that user recipes might have changed
      return newRecipeId; // Return the ID of the created recipe
    } catch (e) {
      AppLogger.error("Error copying recipe", errorObject: e);
      // rethrow; // Don't rethrow, return null to indicate failure
      return null;
    }
  }

  // Extracts the author's user id from a 'usr-<uuid>-<timestamp>' recipe id
  // or 'usr-<uuid>' vendor id. Returns null for legacy/truncated ids.
  static final _authorIdPattern = RegExp(
    r'^usr-([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})',
  );
  static String? _extractAuthorUserId(dynamic id) {
    if (id is! String) return null;
    return _authorIdPattern.firstMatch(id)?.group(1);
  }

  // Import a recipe fetched from Supabase
  Future<String?> importSupabaseRecipe(
    Map<String, dynamic> supabaseRecipeData,
  ) async {
    final user = _database.accountScope?.currentUser ?? _currentUser;
    if (user == null) {
      AppLogger.warning("User not logged in, cannot import recipe.");
      return null; // Or throw an exception
    }

    final String originalSupabaseId = supabaseRecipeData['id'];
    final String userId = user.id;
    final originalSourceId = supabaseRecipeData['import_id'];
    final originalAuthorId =
        supabaseRecipeData['original_author_id'] as String? ??
        (originalSourceId == null
            ? _extractAuthorUserId(supabaseRecipeData['vendor_id']) ??
                  _extractAuthorUserId(originalSupabaseId)
            : supabaseRecipeData.containsKey('original_author_id')
            ? null
            : _extractAuthorUserId(originalSourceId));

    final nowUtc = DateTime.now().toUtc();
    var newLocalRecipeId = importedRecipeId(userId, originalSupabaseId);
    // Make sure to use the full user ID to match the RLS policy
    final newVendorId = 'usr-$userId';

    try {
      validateImportedRecipeSchedule(supabaseRecipeData);
      final added = await _database.transaction(() async {
        if ((_database.accountScope?.currentUser ?? _currentUser)?.id !=
            userId) {
          throw StateError('Recipe import account changed');
        }
        final matching =
            await (_database.select(_database.recipes)..where(
                  (tbl) =>
                      tbl.importId.equals(originalSupabaseId) &
                      (_database.accountScope?.isShared == true
                          ? const drift.Constant(true)
                          : tbl.vendorId.equals(newVendorId)) &
                      tbl.isImported.equals(true),
                ))
                .get();
        for (final existing in matching) {
          if (!existing.isDeleted &&
              (_database.accountScope?.isShared == true ||
                  isExactImportedRecipe(
                    existing.id,
                    userId,
                    originalSupabaseId,
                  ))) {
            newLocalRecipeId = existing.id;
            return false;
          }
        }
        if (matching.any((row) => row.id == newLocalRecipeId)) {
          // The old copy's tombstone remains part of cross-device sync.
          newLocalRecipeId = '$newLocalRecipeId-${uuid.v7()}';
        }
        // 1. Insert Recipe
        final recipeCompanion = RecipesCompanion(
          importId: drift.Value(originalSupabaseId),
          // A present null on an adaptation can be an ON DELETE SET NULL
          // from the server. Re-deriving that UID would break the sync FK.
          originalAuthorId: drift.Value(originalAuthorId),
          id: drift.Value(newLocalRecipeId),
          brewingMethodId: drift.Value(supabaseRecipeData['brewing_method_id']),
          coffeeAmount: drift.Value(
            (supabaseRecipeData['coffee_amount'] as num).toDouble(),
          ),
          waterAmount: drift.Value(
            (supabaseRecipeData['water_amount'] as num).toDouble(),
          ),
          waterTemp: supabaseRecipeData['water_temp'] != null
              ? drift.Value(
                  (supabaseRecipeData['water_temp'] as num).toDouble(),
                )
              : const drift.Value.absent(),
          brewTime: drift.Value(supabaseRecipeData['brew_time']),
          vendorId: drift.Value(newVendorId),
          lastModified: drift.Value(nowUtc), // Use UTC time
          isImported: drift.Value(true), // Mark as imported
          isPublic: const drift.Value(false),
          // An import (re)creating a recipe id always produces a live recipe;
          // never leave a stale tombstone on it.
          isDeleted: const drift.Value(false),
          deletedAt: const drift.Value(null),
        );
        await _database.recipesDao.insertOrUpdateRecipe(recipeCompanion);

        // 2. Preserve the publication's localizations.
        final localizationsData =
            supabaseRecipeData['user_recipe_localizations'] as List<dynamic>? ??
            [];
        // Delete any pre-existing localizations for safety
        await _database.recipeLocalizationsDao.deleteLocalizationsForRecipe(
          newLocalRecipeId,
        );
        for (final locData in localizationsData) {
          final localizationCompanion = RecipeLocalizationsCompanion(
            id: drift.Value(uuid.v4()), // New unique ID
            recipeId: drift.Value(newLocalRecipeId), // Link to new local recipe
            locale: drift.Value(locData['locale']),
            name: drift.Value(locData['name']),
            grindSize: drift.Value(locData['grind_size']),
            shortDescription: drift.Value(locData['short_description']),
          );
          await _database.recipeLocalizationsDao.insertOrUpdateLocalization(
            localizationCompanion,
          );
        }

        // 3. Preserve the localized steps.
        final stepsData =
            supabaseRecipeData['user_steps'] as List<dynamic>? ?? [];
        // Delete any pre-existing steps for safety
        await _database.stepsDao.deleteStepsForRecipe(newLocalRecipeId);
        for (final stepData in stepsData) {
          final stepCompanion = StepsCompanion(
            id: drift.Value(uuid.v4()), // New unique ID
            recipeId: drift.Value(newLocalRecipeId), // Link to new local recipe
            stepOrder: drift.Value(stepData['step_order']),
            description: drift.Value(stepData['description']),
            time: drift.Value(stepData['time'].toString()),
            locale: drift.Value(stepData['locale']),
          );
          await _database.stepsDao.insertOrUpdateStep(stepCompanion);
        }

        // 4. Insert default UserRecipePreferences
        await _database.userRecipePreferencesDao.updatePreferences(
          newLocalRecipeId,
          isFavorite: false, // Default value
        );
        return true;
      });
      if (added && _currentUser?.id == userId) {
        try {
          await _client
              .rpc(
                'log_recipe_import',
                params: {'p_import_id': originalSupabaseId},
              )
              .timeout(NetworkTimeouts.handshake);
        } catch (error) {
          AppLogger.warning(
            'Could not record recipe import',
            errorObject: error,
          );
        }
      }

      AppLogger.debug(
        "Recipe imported successfully with new ID: ${AppLogger.sanitize(newLocalRecipeId)}",
      );
      notifyListeners(); // Notify UI about potential changes
      return newLocalRecipeId;
    } catch (e) {
      AppLogger.error(
        "Error importing recipe ${AppLogger.sanitize(originalSupabaseId)}",
        errorObject: e,
      );
      return null;
    }
  }

  Future<void> loadUserRecipes() async {
    // Load all user recipes without applying a locale filter.
    final recipes = await _database.recipesDao.getAllRecipes('');
    _userRecipes = recipes;
    notifyListeners();
  }

  Future<void> updateUserRecipeIdsAfterLogin(
    String oldUserId,
    String newUserId,
  ) async {
    AppLogger.debug(
      'Attempting to update recipe IDs from anonymous user ${AppLogger.sanitize(oldUserId)} to ${AppLogger.sanitize(newUserId)}',
    );
    final oldVendorId = 'usr-$oldUserId';
    // Make sure to use the full user ID to match the RLS policy
    final newVendorId = 'usr-$newUserId';

    try {
      await _database.transaction(() async {
        await _database.customStatement('PRAGMA defer_foreign_keys = ON');

        // Find recipes belonging to the old anonymous user
        final userRecipesToUpdate = await (_database.select(
          _database.recipes,
        )..where((tbl) => tbl.vendorId.equals(oldVendorId))).get();

        AppLogger.debug(
          'Found ${userRecipesToUpdate.length} recipes to update.',
        );

        for (final recipe in userRecipesToUpdate) {
          final oldRecipeId = recipe.id;
          AppLogger.debug(
            'Processing recipe with old ID: ${AppLogger.sanitize(oldRecipeId)}',
          );

          // Extract timestamp part from the old ID
          final expectedPrefix = 'usr-$oldUserId-';
          if (!oldRecipeId.startsWith(expectedPrefix) ||
              oldRecipeId.length == expectedPrefix.length) {
            AppLogger.warning(
              'Skipping invalid recipe ID format: ${AppLogger.sanitize(oldRecipeId)}',
            );
            continue; // Skip if the ID format is unexpected
          }
          final timestampPart = oldRecipeId.substring(expectedPrefix.length);
          final newRecipeId = 'usr-$newUserId-$timestampPart';

          AppLogger.debug(
            '  New Recipe ID: ${AppLogger.sanitize(newRecipeId)}',
          );
          AppLogger.debug(
            '  New Vendor ID: ${AppLogger.sanitize(newVendorId)}',
          );

          // 1. Update RecipeLocalizations table
          final updatedLocalizationsCount =
              await (_database.update(
                _database.recipeLocalizations,
              )..where((tbl) => tbl.recipeId.equals(oldRecipeId))).write(
                RecipeLocalizationsCompanion(
                  recipeId: drift.Value(newRecipeId),
                ),
              );
          AppLogger.debug(
            '  Updated $updatedLocalizationsCount localizations for recipe ${AppLogger.sanitize(oldRecipeId)}',
          );

          // 2. Update Steps table
          final updatedStepsCount =
              await (_database.update(_database.steps)
                    ..where((tbl) => tbl.recipeId.equals(oldRecipeId)))
                  .write(StepsCompanion(recipeId: drift.Value(newRecipeId)));
          AppLogger.debug(
            '  Updated $updatedStepsCount steps for recipe ${AppLogger.sanitize(oldRecipeId)}',
          );

          // 3. Update UserRecipePreferences table
          final updatedPreferencesCount =
              await (_database.update(
                _database.userRecipePreferences,
              )..where((tbl) => tbl.recipeId.equals(oldRecipeId))).write(
                UserRecipePreferencesCompanion(
                  recipeId: drift.Value(newRecipeId),
                ),
              );
          AppLogger.debug(
            '  Updated $updatedPreferencesCount preferences for recipe ${AppLogger.sanitize(oldRecipeId)}',
          );

          // 4. Update UserStats table
          final updatedStatsCount =
              await (_database.update(
                _database.userStats,
              )..where((tbl) => tbl.recipeId.equals(oldRecipeId))).write(
                UserStatsCompanion(recipeId: drift.Value(newRecipeId)),
              );
          AppLogger.debug(
            '  Updated $updatedStatsCount stats for recipe ${AppLogger.sanitize(oldRecipeId)}',
          );

          // 5. Update RecipeCollectionMembers table
          final updatedCollectionMembersCount =
              await (_database.update(
                _database.recipeCollectionMembers,
              )..where((tbl) => tbl.recipeId.equals(oldRecipeId))).write(
                RecipeCollectionMembersCompanion(
                  recipeId: drift.Value(newRecipeId),
                ),
              );
          AppLogger.debug(
            '  Updated $updatedCollectionMembersCount collection members for recipe ${AppLogger.sanitize(oldRecipeId)}',
          );

          // 6. Update Recipes table (update ID and vendorId)
          final updatedRecipesCount =
              await (_database.update(
                _database.recipes,
              )..where((tbl) => tbl.id.equals(oldRecipeId))).write(
                RecipesCompanion(
                  id: drift.Value(newRecipeId),
                  vendorId: drift.Value(newVendorId),
                  lastModified: drift.Value(
                    DateTime.now().toUtc(),
                  ), // Use UTC time
                ),
              );
          AppLogger.debug(
            '  Updated $updatedRecipesCount recipe entry from ${AppLogger.sanitize(oldRecipeId)} to ${AppLogger.sanitize(newRecipeId)}',
          );

          if (updatedRecipesCount == 0) {
            AppLogger.warning(
              'Warning: Recipe with ID ${AppLogger.sanitize(oldRecipeId)} not found for final update step.',
            );
          }
        }
      });
      AppLogger.debug(
        'Completed updating recipe IDs from anonymous user ${AppLogger.sanitize(oldUserId)} to ${AppLogger.sanitize(newUserId)}',
      );
      // Optionally reload recipes if needed, though sync might handle this
      // await loadUserRecipes();
    } catch (e) {
      AppLogger.error(
        'Error updating user recipe IDs after login',
        errorObject: e,
      );
      rethrow;
    }
  }

  // Get the name of a user recipe from its single localization entry
  Future<String?> getUserRecipeName(String recipeId) async {
    if (!recipeId.startsWith('usr-')) {
      // This method is only intended for user recipes
      AppLogger.warning(
        "Warning: getUserRecipeName called for non-user recipe: ${AppLogger.sanitize(recipeId)}",
      );
      return null; // Or throw an error
    }
    try {
      // Fetch the first (and only) localization for this user recipe ID
      final localization =
          await (_database.select(_database.recipeLocalizations)
                ..where((tbl) => tbl.recipeId.equals(recipeId))
                ..limit(1))
              .getSingleOrNull();

      return localization?.name;
    } catch (e) {
      AppLogger.error(
        "Error fetching name for user recipe ${AppLogger.sanitize(recipeId)}",
        errorObject: e,
      );
      return null; // Return null on error
    }
  }

  // Method to handle moderation checks after user authentication
  Future<void> checkModerationAfterLogin() async {
    final user = _currentUser;
    if (user == null || user.isAnonymous) {
      AppLogger.debug(
        'DEBUG: Skipping post-login moderation check - user not authenticated or anonymous',
      );
      return;
    }

    try {
      AppLogger.debug(
        'DEBUG: Performing post-login moderation check for user: ${AppLogger.sanitize(user.id)}',
      );

      // Clean up any existing incorrect moderation flags for unpublished recipes
      await clearModerationFlagsForUnpublishedRecipes();

      // Check for recipes that need moderation
      final recipesNeedingModeration = await _database.recipesDao
          .getRecipesNeedingModeration();
      AppLogger.debug(
        'DEBUG: Found ${recipesNeedingModeration.length} recipes needing moderation after login',
      );

      // The actual popup display will be handled by the UI layer (HomeScreen)
      // This method just ensures the data is clean and up-to-date
    } catch (e) {
      AppLogger.error(
        'ERROR: Failed to perform post-login moderation check',
        errorObject: e,
      );
      // Don't throw - this is a background operation
    }
  }

  // Method to clear moderation flags for unpublished recipes owned by the current user
  Future<int> clearModerationFlagsForUnpublishedRecipes() async {
    final user = _currentUser;
    if (user == null || user.isAnonymous) {
      AppLogger.debug(
        'DEBUG: Skipping moderation cleanup - user not authenticated or anonymous',
      );
      return 0;
    }

    try {
      final userVendorId = 'usr-${user.id}';

      // Find unpublished recipes owned by this user that have moderation flags
      final unpublishedRecipes =
          await (_database.select(_database.recipes)..where(
                (tbl) =>
                    tbl.vendorId.equals(userVendorId) &
                    tbl.isPublic.equals(false) &
                    tbl.needsModerationReview.equals(true),
              ))
              .get();

      if (unpublishedRecipes.isEmpty) {
        AppLogger.debug(
          'DEBUG: No unpublished recipes with moderation flags found for user ${AppLogger.sanitize(user.id)}',
        );
        return 0;
      }

      final recipeIds = unpublishedRecipes.map((r) => r.id).toList();
      AppLogger.debug(
        'DEBUG: Clearing moderation flags for ${recipeIds.length} unpublished recipes: ${AppLogger.sanitize(recipeIds.toString())}',
      );

      int clearedCount = 0;
      for (final recipeId in recipeIds) {
        await _database.recipesDao.setNeedsModerationReview(recipeId, false);
        clearedCount++;
      }

      AppLogger.debug(
        'DEBUG: Successfully cleared moderation flags for $clearedCount unpublished recipes',
      );
      return clearedCount;
    } catch (e) {
      AppLogger.error(
        'ERROR: Failed to clear moderation flags for unpublished recipes',
        errorObject: e,
      );
      return 0;
    }
  }
}
