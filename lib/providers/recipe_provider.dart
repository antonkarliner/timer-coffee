import 'dart:async';

import 'package:coffee_timer/models/coffee_fact_model.dart';
import 'package:coffee_timer/models/launch_popup_model.dart';
import 'package:coffee_timer/providers/database_provider.dart';
import 'package:coffee_timer/services/resolved_app_locale.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../database/database.dart';
import '../models/recipe_model.dart';
import '../models/supported_locale_model.dart';
import '../utils/app_logger.dart'; // Import AppLogger

class RecipeProvider extends ChangeNotifier {
  List<RecipeModel> _recipes = [];
  final ValueNotifier<Set<String>> _favoriteRecipeIds =
      ValueNotifier<Set<String>>({});
  final ValueNotifier<Set<String>> _shownBrewingMethodIds =
      ValueNotifier<Set<String>>({});
  final ValueNotifier<Set<String>> _hiddenBrewingMethodIds =
      ValueNotifier<Set<String>>({});
  Locale _locale;
  final AppDatabase db;
  final DatabaseProvider databaseProvider;

  Future<void>? _initFuture;

  RecipeProvider(this._locale, List<Locale> _, this.db, this.databaseProvider) {
    db.accountScope?.guestCopyRevision.addListener(_afterGuestCopy);
    ensureDataReady();
  }

  bool _disposed = false;

  Future<void> _afterGuestCopy() async {
    try {
      await ensureDataReady();
      if (!_disposed && db.accountScope!.isLocalLibraryActive) {
        await fetchAllRecipes();
      }
    } catch (error) {
      AppLogger.warning(
        'Could not reload copied guest recipes',
        errorObject: error,
      );
    }
  }

  @override
  void dispose() {
    _disposed = true;
    db.accountScope?.guestCopyRevision.removeListener(_afterGuestCopy);
    super.dispose();
  }

  Future<void> _initialize() async {
    await _loadFavoriteRecipeIds();
    await _loadBrewingMethodPreferences(); // Load brewing method preferences
    await fetchAllRecipes();
    if (!_disposed) notifyListeners();
  }

  List<RecipeModel> get recipes => _recipes;
  ValueNotifier<Set<String>> get shownBrewingMethodIds =>
      _shownBrewingMethodIds;
  ValueNotifier<Set<String>> get hiddenBrewingMethodIds =>
      _hiddenBrewingMethodIds;

  // Concurrent callers all await the same initialization run; without this,
  // each early caller kicked off its own _initialize() and the overlapping
  // fetchAllRecipes() calls stacked duplicate entries into the recipe list.
  Future<void> ensureDataReady() => _initFuture ??= _initialize();

  Locale get currentLocale => _locale;

  Future<void> _loadFavoriteRecipeIds() async {
    final prefs = await SharedPreferences.getInstance();
    List<String> favoriteRecipeIds =
        prefs.getStringList('favoriteRecipes') ?? [];
    _favoriteRecipeIds.value = Set.from(favoriteRecipeIds);
  }

  Future<void> _loadBrewingMethodPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    List<String> shownIds = prefs.getStringList('shownBrewingMethodIds') ?? [];
    List<String> hiddenIds =
        prefs.getStringList('hiddenBrewingMethodIds') ?? [];
    _shownBrewingMethodIds.value = Set.from(shownIds);
    _hiddenBrewingMethodIds.value = Set.from(hiddenIds);
  }

  Future<void> setUserBrewingMethodPreference(
    String methodId,
    bool show,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    Set<String> shownIds = Set.from(_shownBrewingMethodIds.value);
    Set<String> hiddenIds = Set.from(_hiddenBrewingMethodIds.value);

    if (show) {
      shownIds.add(methodId);
      hiddenIds.remove(methodId);
    } else {
      hiddenIds.add(methodId);
      shownIds.remove(methodId);
    }

    await prefs.setStringList('shownBrewingMethodIds', shownIds.toList());
    await prefs.setStringList('hiddenBrewingMethodIds', hiddenIds.toList());

    _shownBrewingMethodIds.value = shownIds;
    _hiddenBrewingMethodIds.value = hiddenIds;
    notifyListeners();
  }

  /// Clears every explicit shown/hidden brewing-method choice, so the Home
  /// screen falls back to "shown if the method has recipes".
  ///
  /// Returns true when something was actually cleared, so callers can skip
  /// the analytics event for a no-op reset.
  Future<bool> resetBrewingMethodPreferences() async {
    final hadShown = _shownBrewingMethodIds.value.isNotEmpty;
    final hadHidden = _hiddenBrewingMethodIds.value.isNotEmpty;
    if (!hadShown && !hadHidden) {
      return false;
    }

    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('shownBrewingMethodIds', <String>[]);
    await prefs.setStringList('hiddenBrewingMethodIds', <String>[]);

    _shownBrewingMethodIds.value = <String>{};
    _hiddenBrewingMethodIds.value = <String>{};
    notifyListeners();
    return true;
  }

  Future<void> fetchAllRecipes() async {
    // Use languageCode to match DB locale keys like 'en', 'ru', etc.
    final String localeKey = _locale.languageCode;
    List<RecipeModel> recipesList = await db.recipesDao.getAllRecipes(
      localeKey,
    );
    // Replace the list instead of clear+addAll: overlapping calls must not
    // append onto each other's results (last writer wins).
    if (_disposed) return;
    _recipes = recipesList;
    notifyListeners();
  }

  Future<List<RecipeModel>> fetchRecipesForBrewingMethod(
    String brewingMethodId,
  ) async {
    await ensureDataReady();
    return _recipes
        .where((recipe) => recipe.brewingMethodId == brewingMethodId)
        .toList();
  }

  Future<String> getBrewingMethodName(String? brewingMethodId) async {
    if (brewingMethodId == null) {
      return "Default name";
    }

    // Use the DAO to fetch the brewing method name
    String? brewingMethodName = await db.brewingMethodsDao
        .getBrewingMethodNameById(brewingMethodId);

    if (brewingMethodName != null) {
      return brewingMethodName;
    } else {
      throw Exception('Unknown brewing method ID: $brewingMethodId');
    }
  }

  Future<RecipeModel?> getRecipeById(String recipeId) async {
    await ensureDataReady();
    // Assume _locale is a variable holding the current locale set in RecipeProvider
    RecipeModel? recipe = await db.recipesDao.getRecipeModelById(
      recipeId,
      _locale.languageCode,
    );
    return recipe; // Simply return null if recipe is not found
  }

  // Keep a quick Undo behind its removal on the server, without making
  // local edits wait for the network or for writes to other recipes.
  final _favoriteSyncs = <String, Future<void>>{};

  void _syncFavorite(String recipeId, bool isFavorite) {
    final prior = _favoriteSyncs[recipeId] ?? Future<void>.value();
    final sync = prior
        .then(
          (_) => databaseProvider.updateUserPreferenceInSupabase(
            recipeId,
            isFavorite: isFavorite,
          ),
        )
        .catchError((Object error, StackTrace stack) {
          AppLogger.error(
            'Favorite sync failed',
            errorObject: error,
            stackTrace: stack,
          );
        });
    _favoriteSyncs[recipeId] = sync;
    unawaited(
      sync.whenComplete(() {
        if (_favoriteSyncs[recipeId] == sync) _favoriteSyncs.remove(recipeId);
      }),
    );
  }

  Future<void> toggleFavorite(String recipeId) async {
    final index = _recipes.indexWhere((recipe) => recipe.id == recipeId);
    if (index == -1) throw Exception('Recipe not found: $recipeId');
    await setFavorite(recipeId, !_recipes[index].isFavorite);
  }

  Future<void> setFavorite(String recipeId, bool isFavorite) async {
    if (_disposed || db.accountScope?.isLocalLibraryActive == false) {
      throw StateError('The recipe library is no longer active');
    }

    await db.userRecipePreferencesDao.updatePreferences(
      recipeId,
      isFavorite: isFavorite,
    );

    _syncFavorite(recipeId, isFavorite);

    if (_disposed) return;
    final index = _recipes.indexWhere((recipe) => recipe.id == recipeId);
    if (index != -1) {
      _recipes[index] = _recipes[index].copyWith(isFavorite: isFavorite);
    }

    final ids = _favoriteRecipeIds.value;
    if (isFavorite ? ids.add(recipeId) : ids.remove(recipeId)) {
      _favoriteRecipeIds.notifyListeners();
    }
    notifyListeners();
  }

  Future<void> saveCustomAmounts(
    String recipeId,
    double coffeeAmount,
    double waterAmount, {
    String? customGrindSize,
    double? customWaterTemp,
  }) async {
    // Update local database
    await db.userRecipePreferencesDao.updatePreferences(
      recipeId,
      customCoffeeAmount: coffeeAmount,
      customWaterAmount: waterAmount,
      customGrindSize: customGrindSize,
      customWaterTemp: customWaterTemp,
    );

    // Sync to Supabase fire-and-forget so navigating to the preparation screen is
    // never blocked on the network. Local DB is the source of truth; a missed write
    // is reconciled by uploadUserPreferencesToSupabase().
    unawaited(
      databaseProvider.updateUserPreferenceInSupabase(
        recipeId,
        customCoffeeAmount: coffeeAmount,
        customWaterAmount: waterAmount,
        customGrindSize: customGrindSize,
        customWaterTemp: customWaterTemp,
      ),
    );

    await fetchAllRecipes();
  }

  /// Removes the recipe's grind override locally, then in Supabase
  /// fire-and-forget. Does not refetch: the caller's [saveCustomAmounts]
  /// that follows does.
  Future<void> clearCustomGrindSize(String recipeId) async {
    await db.userRecipePreferencesDao.clearCustomGrindSize(recipeId);
    unawaited(databaseProvider.clearCustomGrindSizeInSupabase(recipeId));
  }

  Future<void> saveSliderPositions(
    String recipeId, {
    int? sweetnessSliderPosition,
    int? strengthSliderPosition,
    int? coffeeChroniclerSliderPosition,
  }) async {
    // Update local database
    await db.userRecipePreferencesDao.updatePreferences(
      recipeId,
      sweetnessSliderPosition: sweetnessSliderPosition,
      strengthSliderPosition: strengthSliderPosition,
      coffeeChroniclerSliderPosition:
          coffeeChroniclerSliderPosition, // Add this line
    );

    // Sync to Supabase fire-and-forget so navigating to the preparation screen is
    // never blocked on the network. Local DB is the source of truth; a missed write
    // is reconciled by uploadUserPreferencesToSupabase().
    unawaited(
      databaseProvider.updateUserPreferenceInSupabase(
        recipeId,
        sweetnessSliderPosition: sweetnessSliderPosition,
        strengthSliderPosition: strengthSliderPosition,
        coffeeChroniclerSliderPosition:
            coffeeChroniclerSliderPosition, // Add this line
      ),
    );

    await fetchAllRecipes();
  }

  Future<RecipeModel?> getLastUsedRecipe() async {
    var lastUsedPreference = await db.userRecipePreferencesDao
        .getLastUsedRecipe();
    if (lastUsedPreference != null) {
      return getRecipeById(lastUsedPreference.recipeId);
    }
    return null;
  }

  Future<String> fetchBrewingMethodName(String brewingMethodId) async {
    String? brewingMethodName = await db.brewingMethodsDao
        .getBrewingMethodNameById(brewingMethodId);
    return brewingMethodName ?? "Unknown Brewing Method";
  }

  List<RecipeModel> getFavoriteRecipes() {
    return _recipes
        .where((recipe) => _favoriteRecipeIds.value.contains(recipe.id))
        .toList();
  }

  Stream<List<({String id, String name, String brewingMethodId})>>
  watchFavoriteRecipeRows(String languageCode) =>
      db.recipesDao.watchFavoriteRecipeRows(languageCode);

  Future<List<RecipeModel>> fetchRecipesForVendor(String vendorId) async {
    await ensureDataReady(); // Ensure all initial data is loaded.
    return _recipes.where((recipe) => recipe.vendorId == vendorId).toList();
  }

  Future<LaunchPopupModel?> fetchLatestLaunchPopup(String locale) async {
    await ensureDataReady(); // Make sure the database is initialized

    // Use the pre-fetched data from DatabaseProvider
    return databaseProvider.launchPopupModel;
  }

  Future<List<SupportedLocaleModel>> fetchAllSupportedLocales() async {
    List<SupportedLocaleModel> supportedLocales = await db.supportedLocalesDao
        .getAllSupportedLocales();

    // Sorting the list alphabetically by localeName
    supportedLocales.sort((a, b) => a.locale.compareTo(b.locale));

    return supportedLocales;
  }

  Future<String> getLocaleName(String localeCode) async {
    final supportedLocales = await fetchAllSupportedLocales();
    return supportedLocales
        .firstWhere(
          (locale) => locale.locale == localeCode,
          orElse: () =>
              SupportedLocaleModel(locale: localeCode, localeName: "Unknown"),
        )
        .localeName;
  }

  Future<void> setLocale(Locale newLocale) async {
    if (_locale != newLocale) {
      _locale = newLocale;
      ResolvedAppLocale.languageCode.value = newLocale.languageCode;
      await fetchAllRecipes(); // Fetch all recipes with the new locale
      notifyListeners();
    }
  }

  Future<String> getRandomCoffeeFactFromDB() async {
    final CoffeeFactModel? coffeeFact = await db.coffeeFactsDao
        .getRandomCoffeeFact(_locale.languageCode);
    if (coffeeFact != null) {
      return coffeeFact.fact;
    } else {
      throw Exception('No coffee facts found for the current locale');
    }
  }

  Future<String> getLocalizedRecipeName(String recipeId) async {
    RecipeLocalization? localization = await db.recipeLocalizationsDao
        .getLocalizationForRecipe(recipeId, _locale.languageCode);
    return localization?.name ?? "Unknown Recipe";
  }

  // Fetch all distinct roasters from the database
  Future<List<String>> fetchAllDistinctRoasters() async {
    try {
      return await db.userStatsDao.fetchAllDistinctRoasters();
    } catch (e) {
      AppLogger.error('Error fetching roasters', errorObject: e);
      return [];
    }
  }

  // Fetch all distinct beans from the database
  Future<List<String>> fetchAllDistinctBeans() async {
    try {
      return await db.userStatsDao.fetchAllDistinctBeans();
    } catch (e) {
      AppLogger.error('Error fetching beans', errorObject: e);
      return [];
    }
  }

  // Search for roasters that match a given filter
  Future<List<String>> searchRoasters(String filter) async {
    List<String> roasters = await fetchAllDistinctRoasters();
    return roasters.where((roaster) => roaster.contains(filter)).toList();
  }

  // Search for beans that match a given filter
  Future<List<String>> searchBeans(String filter) async {
    List<String> beans = await fetchAllDistinctBeans();
    return beans.where((bean) => bean.contains(filter)).toList();
  }

  ValueNotifier<Set<String>> get favoriteRecipeIds => _favoriteRecipeIds;
}
