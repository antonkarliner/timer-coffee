import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:coffee_timer/services/recipe_publication.dart';
import 'package:coffee_timer/config/network_timeouts.dart';
import 'package:coffee_timer/database/database.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:coffee_timer/database/extensions.dart';
import 'package:diacritic/diacritic.dart';
import 'package:drift/drift.dart' as drift;
import 'package:shared_preferences/shared_preferences.dart'; // Added for sync timestamps
import 'package:uuid/uuid.dart';
import 'package:coffee_timer/models/launch_popup_model.dart';
import 'package:coffee_timer/models/help_models.dart';
import 'package:coffee_timer/utils/app_logger.dart';
import 'package:coffee_timer/models/gift_offer_model.dart';
import 'package:coffee_timer/services/launch_popup_fetcher.dart';
import 'package:coffee_timer/services/region_service.dart';
import 'package:coffee_timer/services/roaster_directory_service.dart';
import 'package:coffee_timer/utils/stats_civil_date.dart';
import 'package:flutter/material.dart';

class YearlyPercentileResult {
  final double? percentile;
  final int? topPct;
  final double? liters;
  final int? activeUsers;

  const YearlyPercentileResult({
    required this.percentile,
    required this.topPct,
    required this.liters,
    required this.activeUsers,
  });
}

class DatabaseProvider {
  final AppDatabase _db;
  final RoasterDirectoryService _roasterDirectoryService;
  late int _roasterDirectoryCacheGeneration;
  LaunchPopupModel? _launchPopupModel; // Field to store fetched launch popup
  // Constants for SharedPreferences keys
  static const String _lastSyncTimestampKey = 'lastUserRecipeSyncTimestamp';
  static const String _lastDeferredModerationCheckKey =
      'lastDeferredModerationCheckTimestamp';
  // Recipe ids whose per-edit preference sync to Supabase failed (offline/timeout).
  // Flushed by reconcileUserPreferences() at startup before the download, so a
  // missed fire-and-forget upload can't be clobbered by stale remote data.
  static const String _pendingPrefSyncKey = 'pendingPrefSyncRecipeIds';

  SupabaseClient get _client =>
      _db.accountScope?.client ?? Supabase.instance.client;

  User? get _currentUser {
    final scope = _db.accountScope;
    return scope == null
        ? Supabase.instance.client.auth.currentUser
        : scope.syncUser;
  }

  bool Function() _captureSync(String owner) =>
      _db.accountScope?.captureSync(owner) ?? () => _currentUser?.id == owner;

  DatabaseProvider(this._db)
    : _roasterDirectoryService = RoasterDirectoryService.instance {
    _roasterDirectoryCacheGeneration = _roasterDirectoryService.cacheGeneration;
  }

  @visibleForTesting
  DatabaseProvider.withRoasterDirectoryService(
    this._db,
    this._roasterDirectoryService,
  ) {
    _roasterDirectoryCacheGeneration = _roasterDirectoryService.cacheGeneration;
  }

  String _accountSyncKey(String key) {
    final partition = _db.accountScope?.partitionId;
    return partition == null ? key : '$key.$partition';
  }

  // --- SharedPreferences Helpers ---

  /// Last completed private recipe sync for this partition.
  Future<DateTime?> getLastRecipeSyncTimestamp() async {
    final prefs = await SharedPreferences.getInstance();
    final timestampString = prefs.getString(
      _accountSyncKey(_lastSyncTimestampKey),
    );
    return timestampString != null ? DateTime.parse(timestampString) : null;
  }

  Future<void> _setLastSyncTimestamp(DateTime timestamp) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _accountSyncKey(_lastSyncTimestampKey),
      timestamp.toIso8601String(),
    );
  }

  Future<DateTime?> _getLastDeferredModerationCheckTimestamp() async {
    final prefs = await SharedPreferences.getInstance();
    final timestampString = prefs.getString(
      _accountSyncKey(_lastDeferredModerationCheckKey),
    );
    return timestampString != null ? DateTime.parse(timestampString) : null;
  }

  Future<void> _setLastDeferredModerationCheckTimestamp(
    DateTime timestamp,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _accountSyncKey(_lastDeferredModerationCheckKey),
      timestamp.toIso8601String(),
    );
  }

  Future<Set<String>> _getPendingPrefSyncIds() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getStringList(_accountSyncKey(_pendingPrefSyncKey)) ??
            const <String>[])
        .toSet();
  }

  Future<void> _markPendingPrefSync(String recipeId) async {
    final prefs = await SharedPreferences.getInstance();
    final ids =
        (prefs.getStringList(_accountSyncKey(_pendingPrefSyncKey)) ??
                <String>[])
            .toSet();
    if (ids.add(recipeId)) {
      await prefs.setStringList(
        _accountSyncKey(_pendingPrefSyncKey),
        ids.toList(),
      );
    }
  }

  Future<void> _clearPendingPrefSync(String recipeId) async {
    final prefs = await SharedPreferences.getInstance();
    final ids =
        (prefs.getStringList(_accountSyncKey(_pendingPrefSyncKey)) ??
                <String>[])
            .toSet();
    if (ids.remove(recipeId)) {
      await prefs.setStringList(
        _accountSyncKey(_pendingPrefSyncKey),
        ids.toList(),
      );
    }
  }

  // --- End SharedPreferences Helpers ---

  Future<void> initializeDatabase({
    required bool isFirstLaunch,
    String? locale,
  }) async {
    // 1. Network sync first. Online users get the freshest data and never touch the
    //    bundled seed. A bounded timeout (generous on first launch so a normal online
    //    first launch can complete a real full sync) guarantees we never hang offline.
    try {
      await _initializeDatabaseInternal(
        isFirstLaunch: isFirstLaunch,
        locale: locale,
      ).timeout(
        isFirstLaunch
            ? NetworkTimeouts.firstLaunchBulk
            : NetworkTimeouts.subsequentBulk,
        onTimeout: () {
          AppLogger.warning(
            'initializeDatabase timed out; will seed from bundle if DB is empty',
          );
          return;
        },
      );
    } catch (error) {
      AppLogger.error(
        'Error initializing database: ${AppLogger.sanitize(error)}',
      );
    }

    // 2. Offline fallback. If the sync produced no recipes (no network / failure),
    //    seed the local DB from the bundled assets so the app is usable. On a
    //    successful online sync the table is non-empty and this is skipped entirely.
    if (await _shouldSeed()) {
      await _seedFromBundledAssets();
    }
  }

  /// True when the local recipes table is empty — the single signal that the
  /// network sync failed to deliver (offline or timed out), regardless of cause.
  Future<bool> _shouldSeed() async {
    final ids = await _db.recipesDao.fetchIdsAndLastModifiedDates();
    return !ids.keys.any((id) => !id.startsWith('usr-'));
  }

  /// Seeds the local Drift DB from the bundled JSON snapshot under
  /// `assets/data/seed/`. The JSON mirrors the Supabase nested-select response
  /// shape, so the same `*CompanionExtension.fromJson` parsers used by the network
  /// path are reused verbatim. Best-effort: never throws into the init flow.
  Future<void> _seedFromBundledAssets() async {
    const dir = 'assets/data/seed';
    try {
      final recipesJson =
          (jsonDecode(await rootBundle.loadString('$dir/recipes.json')) as List)
              .cast<Map<String, dynamic>>();
      final brewingJson =
          (jsonDecode(await rootBundle.loadString('$dir/brewing_methods.json'))
                  as List)
              .cast<Map<String, dynamic>>();
      final localesJson =
          (jsonDecode(
                    await rootBundle.loadString('$dir/supported_locales.json'),
                  )
                  as List)
              .cast<Map<String, dynamic>>();
      final factsJson =
          (jsonDecode(await rootBundle.loadString('$dir/coffee_facts.json'))
                  as List)
              .cast<Map<String, dynamic>>();

      final recipes = recipesJson
          .map((j) => RecipesCompanionExtension.fromJson(j))
          .toList();
      final localizations = recipesJson
          .expand((j) => (j['recipe_localization'] as List? ?? const []))
          .cast<Map<String, dynamic>>()
          .map((j) => RecipeLocalizationsCompanionExtension.fromJson(j))
          .toList();
      final steps = recipesJson
          .expand((j) => (j['steps'] as List? ?? const []))
          .cast<Map<String, dynamic>>()
          .map((j) => StepsCompanionExtension.fromJson(j))
          .toList();
      final brewingMethods = brewingJson
          .map((j) => BrewingMethodsCompanionExtension.fromJson(j))
          .toList();
      final supportedLocales = localesJson
          .map((j) => SupportedLocalesCompanionExtension.fromJson(j))
          .toList();
      final coffeeFacts = factsJson
          .map((j) => CoffeeFactsCompanionExtension.fromJson(j))
          .toList();

      await _db.transaction(() async {
        await _db.batch((batch) {
          // Reference data first, then recipes, then their dependent rows — correct
          // FK order even though constraints are disabled during first launch.
          batch.insertAllOnConflictUpdate(_db.brewingMethods, brewingMethods);
          batch.insertAllOnConflictUpdate(
            _db.supportedLocales,
            supportedLocales,
          );
          batch.insertAllOnConflictUpdate(_db.recipes, recipes);
          batch.insertAllOnConflictUpdate(
            _db.recipeLocalizations,
            localizations,
          );
          batch.insertAllOnConflictUpdate(_db.steps, steps);
          batch.insertAllOnConflictUpdate(_db.coffeeFacts, coffeeFacts);
        });
      });

      AppLogger.warning(
        'Seeded local DB from bundled assets: ${recipes.length} recipes, '
        '${coffeeFacts.length} coffee facts',
      );
    } catch (error) {
      AppLogger.error(
        'Error seeding from bundled assets',
        errorObject: AppLogger.sanitize(error),
      );
    }
  }

  Future<void> _initializeDatabaseInternal({
    required bool isFirstLaunch,
    String? locale,
  }) async {
    // Added locale parameter
    await _fetchAndStoreReferenceData(isFirstLaunch: isFirstLaunch);
    await Future.wait([
      _fetchAndStoreRecipes(isFirstLaunch: isFirstLaunch),
      _fetchAndStoreExtraData(isFirstLaunch: isFirstLaunch),
      if (locale != null)
        _fetchAndStoreLaunchPopup(locale), // Pass locale to fetch popup
      // Perform deferred moderation checks after main sync, but don't block forever if offline
      _performDeferredModerationChecks().timeout(
        NetworkTimeouts.handshake,
        onTimeout: () {
          AppLogger.warning('Deferred moderation checks timed out');
          return;
        },
      ),
    ]);

    // Collections sync depends on recipes already existing locally
    // (RecipeCollectionMembers has a FK on recipes.id), so run it after the
    // parallel batch above completes.
    await _fetchAndStoreCollections(isFirstLaunch: isFirstLaunch);
  }

  Future<void> _fetchAndStoreCollections({required bool isFirstLaunch}) async {
    try {
      final base = _client
          .from('recipe_collections')
          .select(
            '*, recipe_collection_localization(*), recipe_collection_members(*)',
          );
      final response = isFirstLaunch
          ? await base
          : await base.timeout(NetworkTimeouts.smallSync);

      final rows = (response as List<dynamic>).cast<Map<String, dynamic>>();

      // RLS filters to is_published = TRUE rows on the server, so anything we
      // receive is publishable.
      final remoteIds = rows.map((r) => r['id'] as String).toSet();

      final collectionRows = <RecipeCollectionsCompanion>[];
      final localizationRows = <RecipeCollectionLocalizationsCompanion>[];
      final membersByCollection =
          <String, List<RecipeCollectionMembersCompanion>>{};

      for (final row in rows) {
        final id = row['id'] as String;
        final lastModifiedStr = row['last_modified'] as String?;

        collectionRows.add(
          RecipeCollectionsCompanion(
            id: drift.Value(id),
            emoji: drift.Value(row['emoji'] as String? ?? ''),
            displayOrder: drift.Value(row['display_order'] as int? ?? 0),
            isPublished: drift.Value(row['is_published'] as bool? ?? true),
            lastModified: drift.Value(
              lastModifiedStr != null ? DateTime.parse(lastModifiedStr) : null,
            ),
          ),
        );

        final locs =
            (row['recipe_collection_localization'] as List<dynamic>? ??
                    const [])
                .cast<Map<String, dynamic>>();
        for (final l in locs) {
          localizationRows.add(
            RecipeCollectionLocalizationsCompanion(
              collectionId: drift.Value(l['collection_id'] as String? ?? id),
              locale: drift.Value(l['locale'] as String),
              name: drift.Value(l['name'] as String? ?? ''),
              description: drift.Value(l['description'] as String?),
            ),
          );
        }

        final members =
            (row['recipe_collection_members'] as List<dynamic>? ?? const [])
                .cast<Map<String, dynamic>>();
        membersByCollection[id] = [
          for (final m in members)
            RecipeCollectionMembersCompanion(
              collectionId: drift.Value(m['collection_id'] as String? ?? id),
              recipeId: drift.Value(m['recipe_id'] as String),
              sortOrder: drift.Value(m['sort_order'] as int? ?? 0),
            ),
        ];
      }

      // Local recipe ids — used to skip member rows pointing at unknown recipes
      // (e.g. user-only recipes deleted server-side, or recipes that haven't
      // been synced yet for some reason).
      final localRecipeIds =
          (await _db.recipesDao.fetchIdsAndLastModifiedDates()).keys.toSet();

      await _db.transaction(() async {
        // Layer 2: full-list reconciliation — drop local collections no longer
        // present remotely. Cascades remove their localizations + members.
        await _db.recipeCollectionsDao.deleteCollectionsNotIn(remoteIds);

        // Upsert collections themselves first (FKs depend on them).
        if (collectionRows.isNotEmpty) {
          await _db.batch((b) {
            b.insertAllOnConflictUpdate(_db.recipeCollections, collectionRows);
          });
        }

        // Replace localizations per collection (in lieu of fragile id-based
        // upsert from a server-generated SERIAL).
        for (final id in remoteIds) {
          await _db.recipeCollectionsDao.deleteLocalizationsForCollection(id);
        }
        for (final loc in localizationRows) {
          await _db.recipeCollectionsDao.upsertLocalization(loc);
        }

        // Layer 3: per-collection member replacement, filtering out any
        // members whose recipe doesn't exist locally yet.
        for (final entry in membersByCollection.entries) {
          final filtered = entry.value
              .where((m) => localRecipeIds.contains(m.recipeId.value))
              .toList();
          await _db.recipeCollectionsDao.replaceMembersForCollection(
            entry.key,
            filtered,
          );
        }
      });
    } catch (error) {
      AppLogger.error(
        'Error fetching and storing recipe collections',
        errorObject: AppLogger.sanitize(error),
      );
    }
  }

  // ---------------------------------------------------------------------------
  // Gift Box (online-only, no Drift tables)
  // ---------------------------------------------------------------------------

  /// Fetches active Gift Box offers from Supabase and applies client-side
  /// validity + region ordering. Returns an empty list on failure.
  Future<List<GiftOffer>> fetchGiftBoxOffers({
    required Locale locale,
    String? regionCode,
  }) async {
    final now = DateTime.now().toUtc();
    try {
      final response = await _client
          .from('giftbox_offers')
          .select()
          .eq('is_active', true)
          // Higher priority value should float to the top; fetch in that order.
          .order('priority', ascending: false)
          .order('updated_at', ascending: false)
          .timeout(NetworkTimeouts.smallSync);

      final rawList = (response as List<dynamic>).cast<Map<String, dynamic>>();
      final offers = rawList.map((row) => GiftOffer.fromMap(row, locale)).where(
        (offer) {
          final vt = offer.validTo;
          if (vt != null && vt.isBefore(now)) return false;
          return true;
        },
      ).toList();

      _sortOffers(offers, regionCode);
      return offers;
    } catch (e) {
      AppLogger.error('Failed to fetch giftbox offers', errorObject: e);
      return [];
    }
  }

  /// Fetch a single offer by id. Returns null on not found / error.
  Future<GiftOffer?> fetchGiftOfferById(
    String id, {
    required Locale locale,
    String? regionCode,
  }) async {
    try {
      final response = await _client
          .from('giftbox_offers')
          .select()
          .eq('id', id)
          .limit(1)
          .single()
          .timeout(NetworkTimeouts.smallSync);

      final offer = GiftOffer.fromMap(response, locale);

      if (_isOfferExpired(offer)) return null;
      return offer;
    } catch (e) {
      AppLogger.error('Failed to fetch giftbox offer $id', errorObject: e);
      return null;
    }
  }

  /// Fetch a single active offer by slug. Returns null on not found / inactive / error.
  Future<GiftOffer?> fetchGiftOfferBySlug(
    String slug, {
    required Locale locale,
    String? regionCode,
  }) async {
    try {
      final response = await _client
          .from('giftbox_offers')
          .select()
          .eq('slug', slug)
          .eq('is_active', true)
          .limit(1)
          .single()
          .timeout(NetworkTimeouts.smallSync);

      final offer = GiftOffer.fromMap(response, locale);

      if (_isOfferExpired(offer)) return null;
      return offer;
    } catch (e) {
      AppLogger.error(
        'Failed to fetch active giftbox offer $slug',
        errorObject: e,
      );
      return null;
    }
  }

  bool _isOfferExpired(GiftOffer offer) {
    final now = DateTime.now().toUtc();
    if (offer.validTo != null && offer.validTo!.isBefore(now)) return true;
    return false;
  }

  void _sortOffers(List<GiftOffer> offers, String? regionCode) {
    if (offers.isEmpty) return;
    final region = regionCode?.toUpperCase();

    int score(GiftOffer o) {
      final regions = o.regions.map((e) => e.toUpperCase()).toList();
      if (region != null && regions.contains(region)) return 0;
      if (regions.contains('WORLDWIDE') || regions.contains('WW')) return 1;
      return 2;
    }

    offers.sort((a, b) {
      final s = score(a).compareTo(score(b));
      if (s != 0) return s;
      // Higher numeric priority should appear first.
      final prio = (b.priority ?? 0).compareTo(a.priority ?? 0);
      if (prio != 0) return prio;
      final aValid = a.validTo ?? DateTime.utc(2100);
      final bValid = b.validTo ?? DateTime.utc(2100);
      return aValid.compareTo(bValid);
    });
  }

  Future<void> _fetchAndStoreReferenceData({
    required bool isFirstLaunch,
  }) async {
    try {
      // Define individual futures
      final brewingMethodsFuture = _client
          .from('brewing_methods')
          .select(
            'brewing_method_id,brewing_method',
          ); // Removed show_on_main from select
      final supportedLocalesFuture = _client.from('supported_locales').select();

      // Apply timeouts if it's not the first launch
      final brewingMethodsRequest = isFirstLaunch
          ? brewingMethodsFuture
          : brewingMethodsFuture.timeout(NetworkTimeouts.handshake);
      final supportedLocalesRequest = isFirstLaunch
          ? supportedLocalesFuture
          : supportedLocalesFuture.timeout(NetworkTimeouts.handshake);

      // Run all requests in parallel
      final responses = await Future.wait([
        brewingMethodsRequest,
        supportedLocalesRequest,
      ]);

      // Process the responses
      final brewingMethodsResponse = responses[0] as List<dynamic>;
      final supportedLocalesResponse = responses[1] as List<dynamic>;

      final brewingMethods = brewingMethodsResponse
          .map((json) => BrewingMethodsCompanionExtension.fromJson(json))
          .toList();
      final supportedLocales = supportedLocalesResponse
          .map((json) => SupportedLocalesCompanionExtension.fromJson(json))
          .toList();

      await _db.transaction(() async {
        await _db.batch((batch) {
          batch.insertAllOnConflictUpdate(_db.brewingMethods, brewingMethods);
          batch.insertAllOnConflictUpdate(
            _db.supportedLocales,
            supportedLocales,
          );
        });
      });
    } catch (error) {
      AppLogger.error(
        'Error fetching and storing reference data: ${AppLogger.sanitize(error)}',
      );
      // Optionally, handle the error (e.g., provide default data)
    }
  }

  Future<void> _fetchAndStoreRecipes({required bool isFirstLaunch}) async {
    try {
      final lastModified = await _db.recipesDao.fetchLastModified();

      var request = _client
          .from('recipes')
          .select('*, recipe_localization(*), steps(*)');
      if (lastModified != null && !isFirstLaunch) {
        request = request.gt(
          'last_modified',
          lastModified.toUtc().toIso8601String(),
        );
      }

      final response = isFirstLaunch
          ? await request
          : await request.timeout(NetworkTimeouts.smallSync);

      final recipes = response.map(RecipesCompanionExtension.fromJson).toList();
      final localizations = response
          .expand((json) => json['recipe_localization'] as List<dynamic>)
          .map((json) => RecipeLocalizationsCompanionExtension.fromJson(json))
          .toList();
      final steps = response
          .expand((json) => json['steps'] as List<dynamic>)
          .map((json) => StepsCompanionExtension.fromJson(json))
          .toList();

      // The incremental payload says nothing about unchanged or retired rows.
      // Check membership independently of timestamps, and require a complete,
      // nonempty snapshot before changing visibility.
      final catalogIds = await _fetchCatalogMembership();

      await _db.transaction(() async {
        await _db.batch((batch) {
          batch.insertAllOnConflictUpdate(_db.recipes, recipes);
          batch.insertAllOnConflictUpdate(
            _db.recipeLocalizations,
            localizations,
          );
          batch.insertAllOnConflictUpdate(_db.steps, steps);
        });
        if (catalogIds != null &&
            catalogIds.containsAll(recipes.map((recipe) => recipe.id.value))) {
          await _db.recipesDao.reconcileCatalogMembership(catalogIds);
        }
      });

      // Sync user recipes and imported recipes only for non-anonymous users
      final user = _currentUser;
      if (user != null && !user.isAnonymous) {
        await _syncUserRecipes(user.id);
        await _syncImportedRecipes(user.id);
      }
    } catch (error) {
      AppLogger.error(
        'Error fetching and storing recipes: ${AppLogger.sanitize(error)}',
      );
      // Optionally, handle the error
    }
  }

  Future<Set<String>?> _fetchCatalogMembership() async {
    try {
      final result = await _client
          .from('recipes')
          .select('id')
          .count(CountOption.exact)
          .timeout(NetworkTimeouts.handshake);
      final ids = result.data.map((json) => json['id'] as String).toSet();
      if (ids.isNotEmpty &&
          ids.length == result.count &&
          ids.length == result.data.length &&
          ids.every((id) => id.isNotEmpty && !id.startsWith('usr-'))) {
        return ids;
      }
    } catch (error) {
      AppLogger.warning(
        'Cannot confirm catalog membership: ${AppLogger.sanitize(error)}',
      );
      return null;
    }
    AppLogger.warning(
      'Cannot confirm catalog membership from an invalid snapshot',
    );
    return null;
  }

  // Sync user-created recipes with Supabase (Optimized with Timestamps)
  Future<void> _syncUserRecipes(String userId) async {
    final DateTime syncStartTime = DateTime.now().toUtc();
    final DateTime? lastSyncTime = await getLastRecipeSyncTimestamp();
    AppLogger.debug(
      'Starting user recipe sync. Last sync: ${lastSyncTime?.toIso8601String() ?? 'Never'}',
      errorObject: {'userId': AppLogger.sanitize(userId)},
    );

    try {
      if (_currentUser?.id != userId) return;
      final prefs = await SharedPreferences.getInstance();
      await syncPendingRecipeDeletions(_db, _client, userId, prefs);
      final prefix = pendingRecipeWithdrawalPrefix(userId);
      for (final key in prefs.getKeys().where(
        (key) => key.startsWith(prefix),
      )) {
        await confirmRecipeWithdrawal(
          _db,
          _client,
          userId,
          key.substring(prefix.length),
        );
      }

      // --- UPLOAD ---
      AppLogger.debug('Checking for local recipes to upload...');
      // Get local user recipes modified since last sync AND not flagged for moderation
      // AND recipes that were newly imported but not yet uploaded.
      final recipesToUpload = await _db.recipesDao.getUserRecipesModifiedAfter(
        lastSyncTime,
        userId,
      );
      final newlyImportedRecipes = await _db.recipesDao
          .getImportedRecipesForUserNotYetUploaded(
            userId,
          ); // New DAO method needed

      // Combine the lists, ensuring uniqueness based on recipe ID
      final allRecipesToPotentiallyUpload = {
        for (var r in recipesToUpload) r.id: r,
      };
      for (var r in newlyImportedRecipes) {
        allRecipesToPotentiallyUpload.putIfAbsent(r.id, () => r);
      }

      AppLogger.debug(
        'Found ${allRecipesToPotentiallyUpload.length} local recipes to potentially upload (modified or newly imported).',
      );

      for (final recipe in allRecipesToPotentiallyUpload.values) {
        // Double-check ownership (already filtered in DAO, but good practice)
        if (recipe.vendorId != 'usr-$userId') {
          AppLogger.warning(
            'Skipping upload for recipe due to vendor ID mismatch',
            errorObject: {
              'recipeId': AppLogger.sanitize(recipe.id),
              'vendorId': AppLogger.sanitize(recipe.vendorId),
            },
          );
          continue;
        }

        // Fetch current remote status (needed for ispublic check AND to see if it exists)
        final remoteData = await _client
            .from('user_recipes')
            .select('id, last_modified, is_deleted, ispublic, revision')
            .eq('id', recipe.id)
            .eq('vendor_id', 'usr-$userId')
            .maybeSingle()
            .timeout(NetworkTimeouts.handshake);

        if (remoteData != null) {
          final isPublic = remoteData['ispublic'] == true;
          if (recipe.isPublic != isPublic) {
            await _db.recipesDao.updateRecipe(
              recipe.id,
              RecipesCompanion(
                isPublic: drift.Value(isPublic),
                needsModerationReview: isPublic
                    ? const drift.Value(true)
                    : const drift.Value.absent(),
              ),
            );
          }
        }
        if (recipe.isDeleted ||
            recipe.needsModerationReview ||
            remoteData?['ispublic'] == true ||
            remoteData?['is_deleted'] == true) {
          continue;
        }

        final isFirstUploadForImport = recipe.isImported && remoteData == null;
        final remoteTimestamp = remoteData?['last_modified'] as String?;
        final remoteModified = remoteTimestamp == null
            ? null
            : parseCloudTimestamp(remoteTimestamp);
        final localModified = recipe.lastModified?.toUtc();
        final hasNewerLocalEdit =
            localModified != null &&
            (remoteModified == null || localModified.isAfter(remoteModified)) &&
            recipesToUpload.any((row) => row.id == recipe.id);
        if (isFirstUploadForImport || hasNewerLocalEdit) {
          await _uploadRecipeToSupabase(
            recipe.id,
            userId,
            remoteData?['revision'] as String?,
          );
        }
      }
      AppLogger.debug('Finished processing potential uploads.');

      if (!await _downloadUserRecipes(userId, prefs, lastSyncTime)) return;

      // --- Update Last Sync Timestamp ---
      await _setLastSyncTimestamp(syncStartTime);
      AppLogger.debug(
        'User recipe sync completed. Updated last sync time to: ${syncStartTime.toIso8601String()}',
      );
    } catch (e, stacktrace) {
      AppLogger.error(
        'Error during user recipe sync',
        errorObject: e,
        stackTrace: stacktrace,
      );
      // Consider not updating the timestamp on error to retry next time
    }
  }

  // Private saves retain the original edit time. A late upload can be older
  // than this device's last successful sync, even when it is new to us.
  Future<bool> _downloadUserRecipes(
    String userId,
    SharedPreferences prefs,
    DateTime? lastSyncTime,
  ) async {
    final local = {
      for (final row in await _db.recipesDao.getUserRecipesModifiedAfter(
        null,
        userId,
      ))
        row.id: row,
    };
    // Recovery preserves original edit times. A recipe absent from both
    // remote lists may predate the upload cursor or have no timestamp.
    final missing = {
      for (final row in local.values)
        if (row.lastModified == null ||
            (lastSyncTime != null && !row.lastModified!.isAfter(lastSyncTime)))
          row.id,
    };
    var complete = true;
    const pageSize = 200;
    const batchSize = 40;
    // An Undo may commit and clear its journal while the deletion list is
    // in flight. Only tombstone a recipe that was and still is unchanged.
    for (var offset = 0; ; offset += pageSize) {
      if (_currentUser?.id != userId) return false;
      final deleted = await _client
          .from('user_recipes')
          .select('id')
          .eq('vendor_id', 'usr-$userId')
          .eq('is_deleted', true)
          .order('id')
          .range(offset, offset + pageSize - 1)
          .timeout(NetworkTimeouts.handshake);
      for (final item in deleted) {
        missing.remove(item['id']);
      }
      final ids = [
        for (final item in deleted)
          if (local[item['id']]?.isDeleted == false) item['id'] as String,
      ];
      if (ids.isNotEmpty) {
        await _db.transaction(() async {
          final table = _db.recipes;
          final current = await (_db.select(
            table,
          )..where((r) => r.id.isIn(ids))).get();
          final unchanged = [
            for (final row in current)
              if (row == local[row.id] &&
                  ownsUserRecipe(row.id, row.vendorId, userId) &&
                  !prefs.containsKey(pendingRecipeDeletionKey(userId, row.id)))
                row.id,
          ];
          if (unchanged.isEmpty || _currentUser?.id != userId) return;
          // Hard deletion cascades through user_stats.
          await (_db.update(table)..where((r) => r.id.isIn(unchanged))).write(
            RecipesCompanion(
              isDeleted: const drift.Value(true),
              isPublic: const drift.Value(false),
              deletedAt: drift.Value(DateTime.now().toUtc()),
            ),
          );
        });
      }
      if (deleted.length < pageSize) break;
    }

    for (var offset = 0; ; offset += pageSize) {
      if (_currentUser?.id != userId) return false;
      final page = await _client
          .from('user_recipes')
          .select('id, last_modified, ispublic')
          .eq('vendor_id', 'usr-$userId')
          .eq('is_deleted', false)
          .order('id')
          .range(offset, offset + pageSize - 1)
          .timeout(NetworkTimeouts.smallSync);
      final ids = <String>[];
      for (final status in page) {
        final id = status['id'];
        if (id is! String || !id.startsWith('usr-$userId-')) continue;
        missing.remove(id);
        final row = local[id];
        try {
          if (row == null ||
              row.isPublic != status['ispublic'] ||
              _hasNewerRecipeContent(row, status)) {
            ids.add(id);
          }
        } on FormatException {
          complete = false;
        }
      }

      for (var i = 0; i < ids.length; i += batchSize) {
        if (_currentUser?.id != userId) return false;
        final requested = ids.skip(i).take(batchSize).toSet();
        final snapshots = await _client
            .from('user_recipes')
            .select('*, user_recipe_localizations(*), user_steps(*)')
            .eq('vendor_id', 'usr-$userId')
            .eq('is_deleted', false)
            .inFilter('id', requested.toList())
            .timeout(NetworkTimeouts.smallSync);
        for (final snapshot in snapshots) {
          if (_currentUser?.id != userId) return false;
          final id = snapshot['id'];
          if (id is! String ||
              snapshot['is_deleted'] == true ||
              snapshot['vendor_id'] != 'usr-$userId' ||
              !requested.remove(id)) {
            continue;
          }
          // One malformed revision must not roll back its valid siblings.
          try {
            await _applyUserRecipe(snapshot, local[id], userId, prefs);
          } catch (error) {
            complete = false;
            AppLogger.warning(
              'Could not apply a recipe revision',
              errorObject: error,
            );
          }
        }
        if (requested.isNotEmpty) complete = false;
      }
      if (page.length < pageSize) break;
    }

    // Only create missing private records. The null expected revision makes
    // a concurrent insert or deletion fail closed. Retry on the next sync.
    for (final id in missing) {
      final row = local[id]!;
      if (!ownsUserRecipe(id, row.vendorId, userId) ||
          row.isDeleted ||
          row.isPublic ||
          row.needsModerationReview ||
          row.isImported ||
          prefs.containsKey(pendingRecipeDeletionKey(userId, id)) ||
          prefs.containsKey(pendingRecipeWithdrawalKey(userId, id))) {
        continue;
      }
      if (_currentUser?.id != userId) return false;
      try {
        await _uploadRecipeToSupabase(id, userId, null);
      } catch (error) {
        complete = false;
        AppLogger.warning(
          'Could not sync a missing private recipe',
          errorObject: error,
        );
      }
    }
    return complete && _currentUser?.id == userId;
  }

  bool _hasNewerRecipeContent(Recipe row, Map<String, dynamic> remote) {
    final timestamp = remote['last_modified'];
    if (row.needsModerationReview || timestamp is! String) return false;
    // Drift persists whole seconds. A fractional remainder alone cannot
    // distinguish an already applied revision from a newer one.
    final modified = parseCloudTimestamp(timestamp);
    return row.lastModified == null ||
        modified.millisecondsSinceEpoch ~/ 1000 >
            row.lastModified!.millisecondsSinceEpoch ~/ 1000;
  }

  Future<void> _applyUserRecipe(
    Map<String, dynamic> remote,
    Recipe? before,
    String userId,
    SharedPreferences prefs,
  ) {
    final id = remote['id'] as String;
    return _db.transaction(() async {
      final row = await (_db.select(
        _db.recipes,
      )..where((r) => r.id.equals(id))).getSingleOrNull();
      // Protect an edit or tombstone committed while the request was in flight.
      // Only the owner's rows were included in the pre-download snapshot.
      if (row != before ||
          _currentUser?.id != userId ||
          prefs.containsKey(pendingRecipeDeletionKey(userId, id))) {
        return;
      }
      if (row != null) {
        // Reconcile the audience even when keeping a draft or legacy content.
        final isPublic = remote['ispublic'] == true;
        if (row.isPublic != isPublic) {
          await _db.recipesDao.updateRecipe(
            id,
            RecipesCompanion(isPublic: drift.Value(isPublic)),
          );
        }
        if (!_hasNewerRecipeContent(row, remote)) return;
      }

      final localizations = remote['user_recipe_localizations'];
      final steps = remote['user_steps'];
      if (localizations is! List ||
          steps is! List ||
          localizations
              .followedBy(steps)
              .any((child) => child is! Map || child['recipe_id'] != id)) {
        throw const FormatException('Incomplete recipe download');
      }

      // Some legacy recipes have empty or conflicting child sets. Restore
      // them verbatim for diary links, but keep existing content if ambiguous.
      if (row != null && !_canReplaceRecipeChildren(localizations, steps)) {
        AppLogger.warning(
          'Keeping local recipe with ambiguous remote children',
        );
        return;
      }

      // Edits regenerate child IDs. Keep the parent for diary links and
      // replace both child sets without upserting over another recipe.
      await _db.recipesDao.insertOrUpdateRecipe(
        RecipesCompanionExtension.fromUserRecipeJson(remote).copyWith(
          isDeleted: const drift.Value(false),
          deletedAt: const drift.Value(null),
        ),
      );
      if (row != null) {
        await _db.recipeLocalizationsDao.deleteLocalizationsForRecipe(id);
        await _db.stepsDao.deleteStepsForRecipe(id);
      }
      await _db.batch((batch) {
        batch.insertAll(_db.recipeLocalizations, [
          for (final loc in localizations)
            RecipeLocalizationsCompanionExtension.fromUserRecipeLocalizationJson(
              loc,
            ),
        ]);
        batch.insertAll(_db.steps, [
          for (final step in steps)
            StepsCompanionExtension.fromUserStepJson(step),
        ]);
      });
    });
  }

  bool _canReplaceRecipeChildren(List localizations, List steps) {
    final orders = <String, Set<int>>{};
    for (final loc in localizations) {
      final locale = loc['locale'] as String;
      if (orders.containsKey(locale)) return false;
      orders[locale] = {};
    }
    for (final step in steps) {
      if (orders[step['locale']]?.add(step['step_order']) != true) {
        return false;
      }
    }
    return orders.isNotEmpty && orders.values.every((set) => set.isNotEmpty);
  }

  /// Captures one consistent parent and child revision for sync or publication.
  Future<({Recipe recipe, Map<String, Object?> snapshot})?>
  _localRecipeRevision(String recipeId, String userId) async {
    return _db.transaction(() async {
      final recipe = await (_db.select(
        _db.recipes,
      )..where((tbl) => tbl.id.equals(recipeId))).getSingleOrNull();
      if (recipe == null ||
          recipe.isDeleted ||
          !ownsUserRecipe(recipe.id, recipe.vendorId, userId)) {
        return null;
      }
      final localizations = await _db.recipeLocalizationsDao
          .getLocalizationsForRecipe(recipe.id);
      final steps = await _db.stepsDao.getStepsForRecipe(recipe.id);

      return (
        recipe: recipe,
        snapshot: <String, Object?>{
          'recipe': {
            'id': recipe.id,
            'brewing_method_id': recipe.brewingMethodId,
            'coffee_amount': recipe.coffeeAmount,
            'water_amount': recipe.waterAmount,
            'water_temp': recipe.waterTemp,
            'brew_time': recipe.brewTime,
            'last_modified': recipe.lastModified?.toUtc().toIso8601String(),
            'import_id': recipe.importId,
            'is_imported': recipe.isImported,
            'original_author_id': recipe.originalAuthorId,
          },
          'localizations': localizations
              .map(
                (loc) => {
                  'id': loc.id,
                  'locale': loc.locale,
                  'name': loc.name,
                  'grind_size': loc.grindSize,
                  'short_description': loc.shortDescription,
                },
              )
              .toList(),
          'steps': steps
              .map(
                (step) => {
                  'id': step.id,
                  'step_order': step.stepOrder,
                  'description': step.description,
                  'time': step.time,
                  'locale': step.locale,
                },
              )
              .toList(),
        },
      );
    });
  }

  Future<void> _uploadRecipeToSupabase(
    String recipeId,
    String userId,
    String? expectedRevision,
  ) async {
    final local = await _localRecipeRevision(recipeId, userId);
    if (local == null ||
        local.recipe.needsModerationReview ||
        _currentUser?.id != userId) {
      return;
    }
    final saved = await _client
        .rpc(
          'save_recipe_revision',
          params: {
            'p_snapshot': local.snapshot,
            'p_expected_revision': expectedRevision,
          },
        )
        .timeout(NetworkTimeouts.smallSync);
    if (saved != true) {
      throw StateError('Recipe changed before sync could save it');
    }
  }

  Future<({bool published, String? reason})> publishRecipeRevision(
    String recipeId,
    String userId, {
    bool requirePublic = false,
  }) async {
    final denied = (published: false, reason: null);
    if (_currentUser?.id != userId) return denied;
    final local = await _localRecipeRevision(recipeId, userId);
    if (local == null || _currentUser?.id != userId) return denied;

    final remote = await _client
        .from('user_recipes')
        .select('revision, ispublic, is_deleted')
        .eq('id', recipeId)
        .eq('vendor_id', 'usr-$userId')
        .maybeSingle()
        .timeout(NetworkTimeouts.handshake);
    if (remote?['is_deleted'] == true || _currentUser?.id != userId) {
      return denied;
    }
    final remotePublic = remote?['ispublic'] == true;

    // A formerly public draft must not make the link public again after a
    // separate withdrawal. The server compares the revision through commit.
    if (requirePublic && !remotePublic) {
      if (remote != null) {
        await _db.recipesDao.updateRecipe(
          recipeId,
          const RecipesCompanion(isPublic: drift.Value(false)),
        );
      }
      return denied;
    }
    if (!requirePublic &&
        remotePublic &&
        local.recipe.isPublic &&
        !local.recipe.needsModerationReview) {
      return (published: true, reason: null);
    }

    final prefs = await SharedPreferences.getInstance();
    if (_currentUser?.id != userId ||
        prefs.getBool(pendingRecipeWithdrawalKey(userId, recipeId)) == true) {
      return denied;
    }
    final response = await _client.functions
        .invoke(
          'content-moderation',
          body: {
            'recipe_publication': local.snapshot,
            'expected_revision': remote?['revision'],
            'require_public': requirePublic,
          },
        )
        .timeout(NetworkTimeouts.smallSync);
    final result = response.data;
    if (response.status != 200 ||
        result is! Map<String, dynamic> ||
        _currentUser?.id != userId) {
      return denied;
    }
    if (result['published'] != true) {
      return (published: false, reason: result['reason'] as String?);
    }

    await _db.transaction(() async {
      final current = await _localRecipeRevision(recipeId, userId);
      if (current == null ||
          prefs.getBool(pendingRecipeWithdrawalKey(userId, recipeId)) == true) {
        return;
      }
      final isSameRevision =
          jsonEncode(current.snapshot) == jsonEncode(local.snapshot);
      await _db.recipesDao.updateRecipe(
        recipeId,
        RecipesCompanion(
          isPublic: const drift.Value(true),
          needsModerationReview: drift.Value(!isSameRevision),
        ),
      );
    });
    return (published: true, reason: null);
  }

  // Sync imported recipes with their originals (Minor adjustments for consistency)
  Future<void> _syncImportedRecipes(String userId) async {
    try {
      // Get all local imported recipes
      final importedRecipes = await _db.recipesDao.getImportedRecipes();

      for (final recipe in importedRecipes) {
        if (_currentUser?.id != userId) return;
        final importId = recipe.importId;
        if (importId == null ||
            recipe.vendorId != 'usr-$userId' ||
            !isExactImportedRecipe(recipe.id, userId, importId) ||
            recipe.needsModerationReview ||
            recipe.isPublic) {
          continue;
        }

        final response = await _client
            .from('user_recipes')
            .select('*, user_recipe_localizations(*), user_steps(*)')
            .eq('id', importId)
            .eq('ispublic', true)
            .eq('is_deleted', false) // Only get non-deleted recipes
            .maybeSingle()
            .timeout(NetworkTimeouts.smallSync);

        if (response == null) {
          // Original recipe not found, not public, or deleted
          continue;
        }

        final DateTime? originalLastModified = response['last_modified'] != null
            ? DateTime.parse(response['last_modified']).toUtc()
            : null;
        final DateTime localLastModified =
            recipe.lastModified?.toUtc() ?? DateTime(0);

        // If original is newer than local copy
        if (originalLastModified != null &&
            originalLastModified.isAfter(localLastModified)) {
          AppLogger.debug(
            'Updating local imported recipe',
            errorObject: {
              'recipeId': AppLogger.sanitize(recipe.id),
              'importId': AppLogger.sanitize(importId),
            },
          );
          // Update local copy with original's data
          final updatedRecipe = RecipesCompanion(
            id: drift.Value(recipe.id), // Keep local ID
            brewingMethodId: drift.Value(response['brewing_method_id']),
            coffeeAmount: drift.Value(
              (response['coffee_amount'] as num).toDouble(),
            ),
            waterAmount: drift.Value(
              (response['water_amount'] as num).toDouble(),
            ),
            waterTemp: response['water_temp'] != null
                ? drift.Value((response['water_temp'] as num).toDouble())
                : const drift.Value.absent(),
            brewTime: drift.Value(response['brew_time']),
            vendorId: drift.Value(recipe.vendorId), // Keep local vendor
            lastModified: drift.Value(
              DateTime.now().toUtc(),
            ), // Update local time
            importId: drift.Value(recipe.importId), // Keep import ID
            isImported: drift.Value(true),
            // Refresh attribution from the original; keep local value as
            // fallback for rows imported before the column existed remotely
            originalAuthorId: drift.Value(
              response['original_author_id'] ?? recipe.originalAuthorId,
            ),
            // Ensure needs_moderation_review is false when updating from cloud
            needsModerationReview: const drift.Value(false),
          );

          // Extract and update localizations
          final localizationsJson =
              response['user_recipe_localizations'] as List<dynamic>;
          final localizations = localizationsJson.map((json) {
            return RecipeLocalizationsCompanion(
              id: drift.Value(const Uuid().v4()), // Generate new ID
              recipeId: drift.Value(recipe.id), // Use local recipe ID
              locale: drift.Value(json['locale']),
              name: drift.Value(json['name']),
              grindSize: drift.Value(json['grind_size']),
              shortDescription: drift.Value(json['short_description']),
            );
          }).toList();

          // Extract and update steps
          final stepsJson = response['user_steps'] as List<dynamic>;
          final steps = stepsJson.map((json) {
            return StepsCompanion(
              id: drift.Value(const Uuid().v4()), // Generate new ID
              recipeId: drift.Value(recipe.id), // Use local recipe ID
              stepOrder: drift.Value(json['step_order']),
              description: drift.Value(json['description']),
              time: drift.Value(json['time']),
              locale: drift.Value(json['locale']),
            );
          }).toList();

          // Update in local DB
          await _db.transaction(() async {
            // Update recipe
            await _db.recipesDao.insertOrUpdateRecipe(updatedRecipe);

            // Delete existing localizations and steps
            await _db.recipeLocalizationsDao.deleteLocalizationsForRecipe(
              recipe.id,
            );
            await _db.stepsDao.deleteStepsForRecipe(recipe.id);

            // Insert new localizations and steps
            for (final localization in localizations) {
              await _db.recipeLocalizationsDao.insertOrUpdateLocalization(
                localization,
              );
            }

            for (final step in steps) {
              await _db.stepsDao.insertOrUpdateStep(step);
            }
          });
        }
      }
    } catch (e) {
      AppLogger.error('Error syncing imported recipes', errorObject: e);
    }
  }

  // Public wrapper for syncing user recipes
  Future<void> syncUserRecipes(String userId) async {
    final user = _currentUser;
    if (user == null || user.isAnonymous || user.id != userId) {
      AppLogger.debug('Skipping user recipe sync for anonymous user.');
      return;
    }
    try {
      await _syncUserRecipes(userId);
    } catch (e) {
      AppLogger.error('Error in public syncUserRecipes', errorObject: e);
      // Rethrow or handle as needed
      rethrow;
    }
  }

  // Public wrapper for syncing imported recipes
  Future<void> syncImportedRecipes(String userId) async {
    final user = _currentUser;
    if (user == null || user.isAnonymous || user.id != userId) {
      AppLogger.debug('Skipping imported recipe sync for anonymous user.');
      return;
    }
    try {
      await _syncImportedRecipes(userId);
    } catch (e) {
      AppLogger.error('Error in public syncImportedRecipes', errorObject: e);
      // Rethrow or handle as needed
      rethrow;
    }
  }

  Future<void> _fetchAndStoreLaunchPopup(String locale) async {
    final String currentPlatform;
    if (kIsWeb) {
      currentPlatform = 'web';
    } else if (defaultTargetPlatform == TargetPlatform.iOS) {
      currentPlatform = 'ios';
    } else if (defaultTargetPlatform == TargetPlatform.android) {
      currentPlatform = 'android';
    } else {
      currentPlatform = 'all';
    }

    try {
      final client = _client;
      // Cache only: launch must not wait on a geo lookup. The refresh below
      // serves the next launch (popups are skipped in the first session).
      final geo = await RegionService.getCachedGeoLocation();
      unawaited(RegionService(client).getGeoLocation());

      final response = await LaunchPopupFetcher(
        client,
      ).fetch(locale: locale, platform: currentPlatform, geo: geo);

      if (response != null) {
        _launchPopupModel = LaunchPopupModel.fromMap(response);
      } else {
        _launchPopupModel = null;
      }
    } on TimeoutException {
      AppLogger.warning('Launch popup fetch timed out. Proceeding without it.');
      _launchPopupModel = null; // Ensure it's null on timeout
    } catch (e) {
      AppLogger.error(
        'Error fetching and storing remote launch popup',
        errorObject: e,
      );
      _launchPopupModel = null; // Ensure it's null on error
    }
  }

  // Public getter for the cached launch popup model
  LaunchPopupModel? get launchPopupModel => _launchPopupModel;

  Future<void> _fetchAndStoreExtraData({required bool isFirstLaunch}) async {
    try {
      // Define individual futures
      final coffeeFactsFuture = _client.from('coffee_facts').select();
      final coffeeFactsRequest = isFirstLaunch
          ? coffeeFactsFuture
          : coffeeFactsFuture.timeout(NetworkTimeouts.smallSync);

      final helpCategoriesFuture = _client.from('help_categories').select();
      final helpCategoriesRequest = isFirstLaunch
          ? helpCategoriesFuture
          : helpCategoriesFuture.timeout(NetworkTimeouts.smallSync);

      final helpArticlesFuture = _client.from('help_articles').select();
      final helpArticlesRequest = isFirstLaunch
          ? helpArticlesFuture
          : helpArticlesFuture.timeout(NetworkTimeouts.smallSync);

      // Run all requests in parallel
      final responses = await Future.wait([
        coffeeFactsRequest,
        helpCategoriesRequest,
        helpArticlesRequest,
      ]);

      // Process the responses
      final coffeeFactsResponse = responses[0] as List<dynamic>;
      final coffeeFacts = coffeeFactsResponse
          .map((json) => CoffeeFactsCompanionExtension.fromJson(json))
          .toList();

      final helpCategories = (responses[1] as List<dynamic>)
          .map((json) => HelpCategoriesCompanionExtension.fromJson(json))
          .toList();
      final helpArticles = (responses[2] as List<dynamic>)
          .map((json) => HelpArticlesCompanionExtension.fromJson(json))
          .toList();

      await _db.transaction(() async {
        await _db.batch((batch) {
          batch.insertAllOnConflictUpdate(_db.coffeeFacts, coffeeFacts);
        });
      });

      // Guard against a transient empty response wiping the offline cache.
      if (helpCategories.isNotEmpty) {
        await _db.helpDao.replaceAll(helpCategories, helpArticles);
      }
    } catch (error) {
      AppLogger.error(
        'Error fetching and storing extra data',
        errorObject: AppLogger.sanitize(error),
      );
      // Optionally, handle the error
    }
  }

  // --- Help / FAQ content (read from local cache, English fallback) ---

  Future<List<HelpCategoryModel>> getHelpCategories(String locale) =>
      _db.helpDao.getCategories(locale);

  Future<List<HelpArticleModel>> getHelpArticles(
    String categorySlug,
    String locale,
  ) => _db.helpDao.getArticles(categorySlug, locale);

  Future<List<HelpArticleModel>> getAllHelpArticles(String locale) =>
      _db.helpDao.getAllArticles(locale);

  List<HelpArticleModel> searchHelpArticles(
    List<HelpArticleModel> articles,
    String query,
  ) => _db.helpDao.searchArticles(articles, query);

  Future<HelpArticleModel?> getHelpArticle(String slug, String locale) =>
      _db.helpDao.getArticle(slug, locale);

  /// Re-fetches help content from Supabase and refreshes the local cache.
  /// Rethrows on failure so callers (e.g. a retry button) can surface an error.
  Future<void> refreshHelpContent() async {
    try {
      final categoriesResponse = await _client.from('help_categories').select();
      final articlesResponse = await _client.from('help_articles').select();

      final helpCategories = (categoriesResponse as List<dynamic>)
          .map((json) => HelpCategoriesCompanionExtension.fromJson(json))
          .toList();
      final helpArticles = (articlesResponse as List<dynamic>)
          .map((json) => HelpArticlesCompanionExtension.fromJson(json))
          .toList();

      if (helpCategories.isNotEmpty) {
        await _db.helpDao.replaceAll(helpCategories, helpArticles);
      }
    } catch (error) {
      AppLogger.error(
        'Error refreshing help content',
        errorObject: AppLogger.sanitize(error),
      );
      rethrow;
    }
  }

  // Inside DatabaseProvider
  Future<double> fetchGlobalBrewedCoffeeAmount(
    DateTime start,
    DateTime end,
  ) async {
    final startUtc = start.toUtc();
    final endUtc = end.toUtc();
    final response = await _client
        .from('global_stats')
        .select('water_amount')
        .gte('created_at', startUtc.toIso8601String())
        .lte('created_at', endUtc.toIso8601String())
        .gte('water_amount', 50) // Filter out impossibly low values (< 50ml)
        .lte(
          'water_amount',
          5000,
        ) // Filter out impossibly high values (> 5000ml)
        .timeout(NetworkTimeouts.handshake);
    final data = response as List<dynamic>;
    return data.fold<double>(
      0.0,
      (sum, element) => sum + element['water_amount'] / 1000,
    );
  }

  /// Preferred aggregate query that avoids row-limit truncation.
  /// Combines daily aggregates with raw rows for dates not yet aggregated, such
  /// as today. Returns 0 on failure (do not fall back to global_stats).
  Future<double> fetchGlobalBrewedCoffeeAmountAggregated(
    DateTime start,
    DateTime end,
  ) async {
    final client = _client;
    final startDate = formatStatsCivilDate(start);
    final endDate = formatStatsCivilDate(end);

    try {
      final response = await client
          .rpc(
            'global_stats_range_sum',
            params: {
              // Function arguments are p_start_date, p_end_date (dates)
              'p_start_date': startDate,
              'p_end_date': endDate,
            },
          )
          .timeout(NetworkTimeouts.handshake);
      final maybe = _extractTotalLiters(response);
      if (maybe != null) return maybe;
      return 0.0;
    } catch (e) {
      AppLogger.error(
        'global_stats_range_sum failed',
        errorObject: AppLogger.sanitize(e),
      );
      // Intentionally swallow and return 0.
      return 0.0;
    }
  }

  /// Aggregated count of global brews in the date range.
  /// Uses global_stats_daily; returns 0 on failure.
  Future<int> fetchGlobalBrewsCountAggregated(
    DateTime start,
    DateTime end,
  ) async {
    final client = _client;
    final startDate = formatStatsCivilDate(start);
    final endDate = formatStatsCivilDate(end);
    try {
      final response = await client
          .rpc(
            'global_stats_daily_range_count',
            params: {'p_start_date': startDate, 'p_end_date': endDate},
          )
          .timeout(NetworkTimeouts.handshake);
      final count = _extractCount(response);
      if (count != null) return count;
      return 0;
    } catch (e) {
      AppLogger.error(
        'global_stats_daily_range_count failed',
        errorObject: AppLogger.sanitize(e),
      );
      // Intentionally swallow and return 0.
      return 0;
    }
  }

  Future<List<String>> fetchGlobalTopRecipes(
    DateTime start,
    DateTime end,
  ) async {
    final startUtc = start.toUtc();
    final endUtc = end.toUtc();
    final response = await _client
        .from('global_stats')
        .select('recipe_id')
        .gte('created_at', startUtc.toIso8601String())
        .lte('created_at', endUtc.toIso8601String())
        .gte('water_amount', 50) // Filter out impossibly low values (< 50ml)
        .lte(
          'water_amount',
          5000,
        ) // Filter out impossibly high values (> 5000ml)
        .timeout(NetworkTimeouts.handshake);

    // Aggregate counts of recipe_id
    final Map<String, int> recipeCounts = {};
    for (var entry in response) {
      final recipeId = entry['recipe_id'] as String;
      recipeCounts[recipeId] = (recipeCounts[recipeId] ?? 0) + 1;
    }

    // Sort and get top 3 recipe_ids based on usage count
    final sortedRecipes = recipeCounts.keys.toList()
      ..sort((a, b) => recipeCounts[b]!.compareTo(recipeCounts[a]!));
    return sortedRecipes.take(3).toList();
  }

  /// Aggregated top recipes that leverages server-side grouping to avoid row limits.
  /// Returns top [topN] recipe_ids; falls back to legacy method if RPC is missing.
  Future<List<String>> fetchGlobalTopRecipesAggregated(
    DateTime start,
    DateTime end, {
    int topN = 3,
  }) async {
    final client = _client;
    final startDate = formatStatsCivilDate(start);
    final endDate = formatStatsCivilDate(end);
    try {
      // Primary: matches deployed function signature (p_start_date / p_end_date / p_top_n)
      final response = await client
          .rpc(
            'global_stats_top_recipes',
            params: {
              'p_start_date': startDate,
              'p_end_date': endDate,
              'p_top_n': topN,
            },
          )
          .timeout(NetworkTimeouts.handshake);
      final recipes = _extractRecipeIds(response);
      if (recipes != null) return recipes;
      return const <String>[];
    } catch (_) {
      // Intentionally swallow and fallback.
    }

    return fetchGlobalTopRecipes(start, end);
  }

  /// Fetches the user's yearly percentile based on precomputed yearly_user_liters.
  /// Optionally takes [liters] to calculate ranking against the distribution using a live value.
  Future<YearlyPercentileResult?> fetchUserYearlyPercentile(
    int year, {
    double? liters,
  }) async {
    final user = _currentUser;
    if (user == null) return null;
    try {
      final response = await _client
          .rpc(
            'yearly_user_liters_percentile',
            params: {'p_year': year, 'p_user_id': user.id, 'p_liters': ?liters},
          )
          .timeout(NetworkTimeouts.handshake);
      if (response is List && response.isNotEmpty && response.first is Map) {
        final row = response.first as Map;
        return YearlyPercentileResult(
          percentile: (row['percentile'] as num?)?.toDouble(),
          topPct: (row['top_pct'] as num?)?.toInt(),
          liters: (row['liters'] as num?)?.toDouble(),
          activeUsers: (row['active_users'] as num?)?.toInt(),
        );
      }
    } catch (e) {
      AppLogger.error(
        'yearly_user_liters_percentile failed',
        errorObject: AppLogger.sanitize(e),
      );
      // Ignore and return null.
    }
    return null;
  }

  double? _extractTotalLiters(dynamic response) {
    // Function returns SETOF table; PostgREST returns a list of rows.
    if (response is num) {
      return response.toDouble();
    }
    if (response is List && response.isNotEmpty) {
      final first = response.first;
      if (first is Map) {
        final map = first;
        if (map['total'] != null) return (map['total'] as num).toDouble();
        if (map['total_liters'] != null) {
          return (map['total_liters'] as num).toDouble();
        }
        if (map['sum_liters'] != null)
          return (map['sum_liters'] as num).toDouble();
        if (map.values.isNotEmpty && map.values.first is num) {
          return (map.values.first as num).toDouble();
        }
      }
    } else if (response is Map) {
      if (response['total'] != null)
        return (response['total'] as num).toDouble();
      if (response['total_liters'] != null) {
        return (response['total_liters'] as num).toDouble();
      }
      if (response['sum_liters'] != null)
        return (response['sum_liters'] as num).toDouble();
    }
    return null;
  }

  List<String>? _extractRecipeIds(dynamic response) {
    // The RPC returns jsonb array; PostgREST decodes it as List<dynamic>.
    if (response is List) {
      return response
          .map((e) => e is Map ? e['recipe_id']?.toString() : e?.toString())
          .whereType<String>()
          .toList();
    } else if (response is Map && response.isNotEmpty) {
      // If PostgREST wraps scalar in a row, try to unwrap common keys
      for (final value in response.values) {
        if (value is List) {
          return value
              .map((e) => e is Map ? e['recipe_id']?.toString() : e?.toString())
              .whereType<String>()
              .toList();
        }
      }
    }
    return null;
  }

  int? _extractCount(dynamic response) {
    if (response is num) return response.toInt();
    if (response is List && response.isNotEmpty) {
      final first = response.first;
      if (first is Map) {
        if (first['count'] != null && first['count'] is num) {
          return (first['count'] as num).toInt();
        }
        if (first['total'] != null && first['total'] is num) {
          return (first['total'] as num).toInt();
        }
        if (first.values.isNotEmpty && first.values.first is num) {
          return (first.values.first as num).toInt();
        }
      }
    } else if (response is Map) {
      if (response['count'] != null && response['count'] is num) {
        return (response['count'] as num).toInt();
      }
      if (response['total'] != null && response['total'] is num) {
        return (response['total'] as num).toInt();
      }
      if (response.values.isNotEmpty && response.values.first is num) {
        return (response.values.first as num).toInt();
      }
    }
    return null;
  }

  Future<List<String>> fetchCountriesForLocale(String locale) async {
    try {
      final response = await _client
          .from('coffee_countries')
          .select('country_name')
          .eq('locale', locale)
          .timeout(NetworkTimeouts.handshake);

      final data = response as List<dynamic>;
      return data.map((e) => e['country_name'] as String).toList();
    } on TimeoutException catch (e) {
      AppLogger.warning('Supabase request timed out', errorObject: e);
      // Return an empty list or handle the timeout as needed
      return [];
    } catch (error) {
      AppLogger.error(
        'Error fetching countries',
        errorObject: AppLogger.sanitize(error),
      );
      return [];
    }
  }

  Future<List<String>> fetchTastingNotesForLocale(String locale) async {
    try {
      final response = await _client
          .from('coffee_descriptors')
          .select('descriptor_name')
          .eq('locale', locale)
          .timeout(NetworkTimeouts.handshake);

      final data = response as List<dynamic>;
      return data.map((e) => e['descriptor_name'] as String).toList();
    } on TimeoutException catch (e) {
      AppLogger.warning('Supabase request timed out', errorObject: e);
      // Return an empty list or handle the timeout as needed
      return [];
    } catch (error) {
      AppLogger.error(
        'Error fetching tasting notes',
        errorObject: AppLogger.sanitize(error),
      );
      return [];
    }
  }

  Future<List<String>> fetchProcessingMethodsForLocale(String locale) async {
    try {
      final response = await _client
          .from('coffee_processing_methods')
          .select('method_name')
          .eq('locale', locale)
          .timeout(NetworkTimeouts.handshake);

      final data = response as List<dynamic>;
      return data.map((e) => e['method_name'] as String).toList();
    } on TimeoutException catch (e) {
      AppLogger.warning('Supabase request timed out', errorObject: e);
      // Return an empty list or handle the timeout as needed
      return [];
    } catch (error) {
      AppLogger.error(
        'Error fetching processing methods',
        errorObject: AppLogger.sanitize(error),
      );
      return [];
    }
  }

  Future<List<String>> fetchRoasters() async {
    try {
      final response = await _client
          .from('roaster_profiles')
          .select('roaster_name')
          .eq('is_active', true)
          .timeout(NetworkTimeouts.handshake);

      final data = response as List<dynamic>;
      return data.map((e) => e['roaster_name'] as String).toList();
    } on TimeoutException catch (e) {
      AppLogger.warning('Supabase request timed out', errorObject: e);
      // Return an empty list or handle the timeout as needed
      return [];
    } catch (error) {
      AppLogger.error(
        'Error fetching roasters',
        errorObject: AppLogger.sanitize(error),
      );
      return [];
    }
  }

  // 1) Add a private field to store cached logo URLs in memory:
  final Map<String, Map<String, String?>> _roasterLogoCache = {};

  // 2) Optionally, expose a method that uses the cache:
  Future<Map<String, String?>> fetchCachedRoasterLogoUrls(
    String roasterName,
  ) async {
    _syncRoasterDirectoryCacheGeneration();
    final normalizedRoasterName = removeDiacritics(roasterName).toLowerCase();

    if (_roasterLogoCache.containsKey(normalizedRoasterName)) {
      return _roasterLogoCache[normalizedRoasterName]!;
    }

    try {
      final bundle = await _roasterDirectoryService.fetchBundle(roasterName);
      final logoUrls = <String, String?>{
        'original': bundle?['roaster_logo_url'],
        'mirror': bundle?['roaster_logo_mirror_url'],
        'dominant_color_hex': bundle?['dominant_color_hex'],
      };
      if (bundle != null) {
        _roasterLogoCache[normalizedRoasterName] = logoUrls;
      }
      return logoUrls;
    } catch (_) {
      // Error: not cached so the next call retries.
      return {'original': null, 'mirror': null};
    }
  }

  /// Clears the shared directory cache and this provider's derived logo data.
  Future<void> clearRoasterDirectoryCache() async {
    _roasterLogoCache.clear();
    await _roasterDirectoryService.clearCache();
    _roasterDirectoryCacheGeneration = _roasterDirectoryService.cacheGeneration;
  }

  void _syncRoasterDirectoryCacheGeneration() {
    final generation = _roasterDirectoryService.cacheGeneration;
    if (_roasterDirectoryCacheGeneration == generation) return;
    _roasterLogoCache.clear();
    _roasterDirectoryCacheGeneration = generation;
  }

  Map<String, dynamic> _preferencePayload(
    UserRecipePreference pref,
    String userId,
  ) => {
    'user_id': userId,
    'recipe_id': pref.recipeId,
    'last_used': pref.lastUsed?.toUtc().toIso8601String(),
    'is_favorite': pref.isFavorite,
    'sweetness_slider_position': pref.sweetnessSliderPosition,
    'strength_slider_position': pref.strengthSliderPosition,
    'coffee_chronicler_slider_position': pref.coffeeChroniclerSliderPosition,
    'custom_coffee_amount': pref.customCoffeeAmount,
    'custom_water_amount': pref.customWaterAmount,
    'custom_grind_size': pref.customGrindSize,
    'custom_water_temp': pref.customWaterTemp,
  };

  /// Uploads all local preferences to Supabase. Returns true on success (or when
  /// there is nothing to do, e.g. anonymous user), false when the upload failed —
  /// callers use this to decide whether it is safe to pull remote data down.
  Future<bool> uploadUserPreferencesToSupabase() async {
    final user = _currentUser;
    if (user == null || user.isAnonymous) {
      AppLogger.debug('No user logged in or user is anonymous');
      return true;
    }

    final active = _captureSync(user.id);
    final localPreferences = await _db.userRecipePreferencesDao
        .getAllPreferences();
    if (!active()) return false;

    final preferencesData = localPreferences
        .map((p) => _preferencePayload(p, user.id))
        .toList();

    try {
      await _client
          .from('user_recipe_preferences')
          .upsert(preferencesData)
          .timeout(NetworkTimeouts.smallSync);

      AppLogger.debug(
        'Successfully uploaded preferences',
        errorObject: {'count': preferencesData.length},
      );
      return true;
    } catch (e) {
      AppLogger.error('Error uploading preferences', errorObject: e);
      return false;
    }
  }

  /// Runs on every launch, not once: the recipe page no longer saves a
  /// default as an override, so this only finds work when a device on an
  /// older app version synced one down. Marking the recipes pending makes a
  /// signed-in reconcile upload the nulls before it downloads.
  Future<void> _clearDefaultGrindOverrides() async {
    try {
      final recipeIds = await _db.userRecipePreferencesDao
          .clearGrindOverridesMatchingDefaults();
      for (final recipeId in recipeIds) {
        await _markPendingPrefSync(recipeId);
      }
      if (recipeIds.isNotEmpty) {
        AppLogger.debug(
          'Cleared grind overrides matching recipe defaults',
          errorObject: {'count': recipeIds.length},
        );
      }
    } catch (e) {
      AppLogger.error('Error clearing default grind overrides', errorObject: e);
    }
  }

  /// Reconcile individual preferences, including ones created in a verified
  /// guest handoff. An unchanged local favorite must not overwrite a newer
  /// favorite from another device just because this account signed in again.
  Future<void> reconcileUserPreferences() async {
    await _clearDefaultGrindOverrides();
    final user = _currentUser;
    if (user == null || user.isAnonymous) return;
    try {
      await _reconcileAccountPreferences(user.id);
    } catch (error) {
      // Keep local edits for the next attempt. A preferences failure should
      // not stop the sign-in flow from reconciling brews and bags.
      AppLogger.error(
        'Error reconciling recipe preferences',
        errorObject: error,
      );
    }
  }

  Future<void> _reconcileAccountPreferences(String userId) async {
    final active = _captureSync(userId);
    final prefs = await SharedPreferences.getInstance();
    final local = {
      for (final row in await _db.userRecipePreferencesDao.getAllPreferences())
        row.recipeId: row,
    };
    final pending = await _getPendingPrefSyncIds();
    const pageSize = 200;
    for (var offset = 0; ; offset += pageSize) {
      if (!active()) return;
      final rows = await _client
          .from('user_recipe_preferences')
          .select()
          .eq('user_id', userId)
          .order('recipe_id')
          .range(offset, offset + pageSize - 1)
          .timeout(NetworkTimeouts.smallSync);
      for (final row in rows) {
        if (!active()) return;
        final id = row['recipe_id'] as String;
        final before = local.remove(id);
        var remote = UserRecipePreferencesCompanionExtension.fromJson(row);
        final remoteTime = remote.lastUsed.present
            ? remote.lastUsed.value
            : null;
        final timestamp = row['last_used'] as String?;
        final localTime = before?.lastUsed;
        final pendingEdit = pending.contains(id);
        // Drift stores timestamps to seconds. Prefer a known pending edit on
        // a same-second tie; a strictly newer cloud favorite still wins.
        final sameSecond = remoteTime == null
            ? localTime == null
            : localTime?.millisecondsSinceEpoch ==
                  (remoteTime.millisecondsSinceEpoch ~/ 1000) * 1000;
        final preferLocal =
            before != null &&
            ((pendingEdit && sameSecond) ||
                (localTime != null &&
                    (remoteTime == null || localTime.isAfter(remoteTime))));

        // A base-amount edit clears only the two absolute overrides. Its
        // timestamp is independent of the last brew or favorite change.
        final resetKey = _db.accountScope?.amountResetKey(id);
        final stamp = resetKey == null ? null : prefs.getString(resetKey);
        final resetAt = stamp == null ? null : DateTime.tryParse(stamp);
        if (stamp != null || preferLocal) {
          // A reset may have committed while this page was being fetched.
          // Never consume a new intent against the pre-edit local row.
          if (await _db.userRecipePreferencesDao.getPreferencesForRecipe(id) !=
                  before ||
              !active()) {
            continue;
          }
        }
        final reset =
            resetAt != null &&
            before?.customCoffeeAmount == null &&
            before?.customWaterAmount == null &&
            (remote.customCoffeeAmount.value != null ||
                remote.customWaterAmount.value != null) &&
            (remoteTime == null || !remoteTime.isAfter(resetAt));
        if (preferLocal || reset) {
          // Compare-and-set so a concurrent edit to the observed cloud row is
          // reconsidered next time. A null timestamp is possible on old rows.
          final update = _client
              .from('user_recipe_preferences')
              .update({
                if (preferLocal) ..._preferencePayload(before, userId),
                if (reset) ...{
                  'custom_coffee_amount': null,
                  'custom_water_amount': null,
                  if (localTime == null || !localTime.isAfter(resetAt))
                    'last_used': stamp,
                },
              })
              .eq('user_id', userId)
              .eq('recipe_id', id);
          final result =
              await (timestamp == null
                      ? update.isFilter('last_used', null)
                      : update.eq('last_used', timestamp))
                  .select('recipe_id')
                  .timeout(NetworkTimeouts.smallSync);
          if (!active()) return;
          if (result.isEmpty) continue;
          if (reset && !preferLocal) {
            remote = remote.copyWith(
              customCoffeeAmount: const drift.Value(null),
              customWaterAmount: const drift.Value(null),
              lastUsed: drift.Value(resetAt),
            );
          }
        }
        if (resetKey != null &&
            stamp != null &&
            prefs.getString(resetKey) == stamp) {
          await prefs.remove(resetKey);
        }
        if (preferLocal) {
          if (pendingEdit &&
              await _db.userRecipePreferencesDao.getPreferencesForRecipe(id) ==
                  before) {
            await _clearPendingPrefSync(id);
          }
        } else {
          // Drift's DateTime precision is seconds. Unchanged rows need no I/O.
          if (!pendingEdit &&
              before != null &&
              sameSecond &&
              before ==
                  before.copyWithCompanion(
                    remote.copyWith(lastUsed: drift.Value(localTime)),
                  )) {
            continue;
          }
          // A user may edit locally while the page is downloading. Only
          // install the response over the exact local state we read before.
          await _db.transaction(() async {
            final dao = _db.userRecipePreferencesDao;
            if (await dao.getPreferencesForRecipe(id) != before) return;
            final recipe = await (_db.select(
              _db.recipes,
            )..where((t) => t.id.equals(id))).getSingleOrNull();
            if (recipe == null || !active()) return;
            await dao.insertOrUpdateMultiplePreferences([remote]);
            if (!active()) {
              throw StateError('Library changed during preference sync');
            }
            if (pendingEdit) await _clearPendingPrefSync(id);
          });
        }
      }
      if (rows.length < pageSize) break;
    }
    // Insert-only protects a concurrently-created row in the destination.
    final missing = local.values.toList();
    for (var i = 0; i < missing.length; i += 100) {
      if (!active()) return;
      final chunk = missing.skip(i).take(100);
      final result = await _client
          .from('user_recipe_preferences')
          .upsert(
            chunk.map((row) => _preferencePayload(row, userId)).toList(),
            onConflict: 'user_id,recipe_id',
            ignoreDuplicates: true,
          )
          .select('recipe_id')
          .timeout(NetworkTimeouts.smallSync);
      for (final row in result) {
        if (!active()) return;
        final id = row['recipe_id'] as String;
        if (pending.contains(id) &&
            await _db.userRecipePreferencesDao.getPreferencesForRecipe(id) ==
                local[id]) {
          await _clearPendingPrefSync(id);
        }
      }
    }
  }

  Future<void> updateUserPreferenceInSupabase(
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
    final user = _currentUser;
    if (user == null || user.isAnonymous) {
      if (user == null &&
          _db.accountScope?.isLocalLibraryActive == true &&
          _db.accountScope?.userId != null) {
        await _markPendingPrefSync(recipeId);
      }
      return;
    }

    final data = {
      'user_id': user.id,
      'recipe_id': recipeId,
      'last_used': DateTime.now().toUtc().toIso8601String(),
      'is_favorite': ?isFavorite,
      'sweetness_slider_position': ?sweetnessSliderPosition,
      'strength_slider_position': ?strengthSliderPosition,
      'coffee_chronicler_slider_position':
          ?coffeeChroniclerSliderPosition, // Add this line
      'custom_coffee_amount': ?customCoffeeAmount,
      'custom_water_amount': ?customWaterAmount,
      'custom_grind_size': ?customGrindSize,
      'custom_water_temp': ?customWaterTemp,
    };

    // This runs fire-and-forget from the caller's perspective, but the method
    // still observes its own outcome here: on success clear any pending marker,
    // on failure record the recipe id so reconcileUserPreferences() re-uploads it
    // before the next startup download can overwrite the local edit.
    try {
      await _client
          .from('user_recipe_preferences')
          .upsert(data)
          .timeout(NetworkTimeouts.handshake);
      AppLogger.debug('Preference updated successfully');
      await _clearPendingPrefSync(recipeId);
    } on TimeoutException catch (e) {
      AppLogger.warning('Supabase request timed out', errorObject: e);
      await _markPendingPrefSync(recipeId);
    } catch (e) {
      AppLogger.error('Error updating preference', errorObject: e);
      await _markPendingPrefSync(recipeId);
    }
  }

  /// Nulls the grind size override for [recipeId] in Supabase.
  /// [updateUserPreferenceInSupabase] drops null keys, so it cannot do this.
  /// A failed call marks the recipe pending, and the startup reconcile then
  /// uploads the local row, null included, before downloading.
  Future<void> clearCustomGrindSizeInSupabase(String recipeId) async {
    final user = _currentUser;
    if (user == null || user.isAnonymous) {
      if (user == null &&
          _db.accountScope?.isLocalLibraryActive == true &&
          _db.accountScope?.userId != null) {
        await _markPendingPrefSync(recipeId);
      }
      return;
    }

    try {
      await _client
          .from('user_recipe_preferences')
          .update({
            'custom_grind_size': null,
            'last_used': DateTime.now().toUtc().toIso8601String(),
          })
          .eq('user_id', user.id)
          .eq('recipe_id', recipeId)
          .timeout(NetworkTimeouts.handshake);
      AppLogger.debug('Custom grind size cleared successfully');
      await _clearPendingPrefSync(recipeId);
    } on TimeoutException catch (e) {
      AppLogger.warning('Supabase request timed out', errorObject: e);
      await _markPendingPrefSync(recipeId);
    } catch (e) {
      AppLogger.error('Error clearing custom grind size', errorObject: e);
      await _markPendingPrefSync(recipeId);
    }
  }

  // Fetch minimal metadata for a public user recipe
  Future<Map<String, dynamic>?> getPublicUserRecipeMetadata(
    String recipeId,
  ) async {
    AppLogger.debug(
      'getPublicUserRecipeMetadata called',
      errorObject: {
        'recipeId': AppLogger.sanitize(recipeId),
        'currentUser': AppLogger.sanitize(_currentUser?.id ?? "Not logged in"),
      },
    );

    try {
      // Step 1: Fetch basic recipe data (without name)
      AppLogger.debug(
        'Executing Supabase query (Step 1 - Recipe)',
        errorObject: {
          'table': 'user_recipes',
          'select': 'id, last_modified',
          'where':
              'id = ${AppLogger.sanitize(recipeId)} AND ispublic = true AND is_deleted = false',
        },
      );

      final recipeResponse = await _client
          .from('user_recipes')
          .select('id, last_modified') // Fetch only existing columns
          .eq('id', recipeId)
          .eq('ispublic', true)
          .eq('is_deleted', false)
          .maybeSingle()
          .timeout(NetworkTimeouts.handshake);

      if (recipeResponse == null) {
        AppLogger.debug(
          'No public, non-deleted recipe found for id',
          errorObject: {'recipeId': AppLogger.sanitize(recipeId)},
        );
        // Optional: Check if it exists but isn't public/deleted
        AppLogger.debug(
          'Checking if recipe exists at all (ignoring public/deleted flags)...',
        );
        final checkResponse = await _client
            .from('user_recipes')
            .select('id, ispublic, is_deleted')
            .eq('id', recipeId)
            .maybeSingle()
            .timeout(NetworkTimeouts.handshake);
        if (checkResponse != null) {
          AppLogger.debug(
            'Recipe exists but with flags',
            errorObject: {
              'ispublic': checkResponse['ispublic'],
              'is_deleted': checkResponse['is_deleted'],
            },
          );
        } else {
          AppLogger.debug('Recipe does not exist at all');
        }
        return null; // Recipe not found or not accessible
      }

      AppLogger.debug(
        'Basic recipe metadata found',
        errorObject: AppLogger.sanitize(recipeResponse),
      );

      // Step 2: Fetch the name from localizations
      AppLogger.debug(
        'Executing Supabase query (Step 2 - Localization Name)',
        errorObject: {
          'table': 'user_recipe_localizations',
          'select': 'name',
          'where': 'recipe_id = ${AppLogger.sanitize(recipeId)}',
          'limit': 1,
        },
      );

      final localizationResponse = await _client
          .from('user_recipe_localizations')
          .select('name')
          .eq('recipe_id', recipeId)
          .limit(1) // Get just one name
          .maybeSingle()
          .timeout(NetworkTimeouts.handshake);

      String recipeName = "Unnamed Recipe"; // Default name
      if (localizationResponse != null &&
          localizationResponse['name'] != null) {
        recipeName = localizationResponse['name'];
        AppLogger.debug(
          'Found recipe name',
          errorObject: {'recipeName': AppLogger.sanitize(recipeName)},
        );
      } else {
        AppLogger.debug(
          'No localization found for recipe, using default name',
          errorObject: {'recipeId': AppLogger.sanitize(recipeId)},
        );
      }

      // Step 3: Combine results
      final Map<String, dynamic> combinedMetadata = {
        ...recipeResponse, // Spread the basic recipe data (id, last_modified)
        'name': recipeName, // Add the fetched or default name
      };

      AppLogger.debug(
        'Combined metadata',
        errorObject: AppLogger.sanitize(combinedMetadata),
      );
      return combinedMetadata;
    } on TimeoutException {
      AppLogger.warning(
        'TIMEOUT fetching metadata for recipe',
        errorObject: {'recipeId': AppLogger.sanitize(recipeId)},
      );
      return null;
    } catch (e) {
      AppLogger.error('ERROR fetching metadata for recipe', errorObject: e);
      AppLogger.debug(
        'Recipe ID that had error',
        errorObject: {'recipeId': AppLogger.sanitize(recipeId)},
      );
      if (e is PostgrestException) {
        AppLogger.error(
          'Postgrest error details',
          errorObject: {
            'code': e.code,
            'message': e.message,
            'details': e.details,
          },
        );
      }
      return null;
    }
  }

  // Fetch full data for a public user recipe
  Future<Map<String, dynamic>?> fetchFullPublicUserRecipeData(
    String recipeId,
  ) async {
    AppLogger.debug(
      'fetchFullPublicUserRecipeData called',
      errorObject: {
        'recipeId': AppLogger.sanitize(recipeId),
        'currentUser': AppLogger.sanitize(_currentUser?.id ?? "Not logged in"),
      },
    );

    try {
      AppLogger.debug(
        'Executing Supabase query',
        errorObject: {
          'table': 'user_recipes',
          'select': '*, user_recipe_localizations(*), user_steps(*)',
          'where':
              'id = ${AppLogger.sanitize(recipeId)} AND ispublic = true AND is_deleted = false',
        },
      );

      final response = await _client
          .from('user_recipes')
          .select('*, user_recipe_localizations(*), user_steps(*)')
          .eq('id', recipeId)
          .eq('ispublic', true)
          .eq('is_deleted', false)
          .maybeSingle()
          .timeout(NetworkTimeouts.smallSync);

      if (response != null) {
        AppLogger.debug(
          'Recipe found with id',
          errorObject: {
            'recipeId': AppLogger.sanitize(recipeId),
            'dataPreview': AppLogger.sanitize(
              response.toString().substring(
                0,
                math.min(200, response.toString().length),
              ),
            ),
            'localizationsCount':
                (response['user_recipe_localizations'] as List?)?.length ?? 0,
            'stepsCount': (response['user_steps'] as List?)?.length ?? 0,
          },
        );

        // Check if localizations and steps are empty
        if ((response['user_recipe_localizations'] as List?)?.isEmpty ?? true) {
          AppLogger.warning(
            'WARNING - No localizations found for recipe',
            errorObject: {'recipeId': AppLogger.sanitize(recipeId)},
          );
        }
        if ((response['user_steps'] as List?)?.isEmpty ?? true) {
          AppLogger.warning(
            'WARNING - No steps found for recipe',
            errorObject: {'recipeId': AppLogger.sanitize(recipeId)},
          );
        }
      } else {
        AppLogger.debug(
          'No recipe found for id',
          errorObject: {'recipeId': AppLogger.sanitize(recipeId)},
        );
      }

      return response;
    } on TimeoutException {
      AppLogger.warning(
        'TIMEOUT fetching full data for recipe',
        errorObject: {'recipeId': AppLogger.sanitize(recipeId)},
      );
      return null;
    } catch (e) {
      AppLogger.error(
        'ERROR fetching full data for recipe',
        errorObject: {
          'error': e,
          'recipeId': AppLogger.sanitize(recipeId),
          'errorDetails': AppLogger.sanitize(e.toString()),
        },
      );
      return null;
    }
  }

  Future<void> fetchAndInsertUserPreferencesFromSupabase() async {
    final user = _currentUser;
    if (user == null || user.isAnonymous) {
      AppLogger.debug('No user logged in or user is anonymous');
      return;
    }

    final active = _captureSync(user.id);
    try {
      final response = await _client
          .from('user_recipe_preferences')
          .select()
          .eq('user_id', user.id)
          .timeout(NetworkTimeouts.handshake);

      if (!active()) return;
      final preferences = (response as List<dynamic>)
          .map((json) {
            try {
              return UserRecipePreferencesCompanionExtension.fromJson(json);
            } catch (e) {
              AppLogger.error('Error parsing preference', errorObject: e);
              return null;
            }
          })
          .whereType<UserRecipePreferencesCompanion>()
          .toList();

      // Defensive: only insert preferences for recipe_ids that exist locally.
      final fetchedRecipeIds = preferences
          .map((p) => p.recipeId.value)
          .whereType<String>()
          .toSet();

      if (fetchedRecipeIds.isEmpty) {
        AppLogger.debug(
          'No preferences to insert (no recipe ids found in fetched prefs).',
        );
        return;
      }

      // Query local DB for existing recipe ids from the fetched set.
      final existingLocalRecipes = await (_db.select(
        _db.recipes,
      )..where((tbl) => tbl.id.isIn(fetchedRecipeIds.toList()))).get();

      final existingRecipeIds = existingLocalRecipes.map((r) => r.id).toSet();

      // Filter preferences to those whose recipeId exists locally.
      final filteredPreferences = preferences
          .where(
            (p) =>
                p.recipeId.present &&
                existingRecipeIds.contains(p.recipeId.value),
          )
          .toList();

      final skippedCount = preferences.length - filteredPreferences.length;
      if (skippedCount > 0) {
        final skippedIds = preferences
            .where(
              (p) =>
                  p.recipeId.present &&
                  !existingRecipeIds.contains(p.recipeId.value),
            )
            .map((p) => p.recipeId.value)
            .take(10)
            .toList();
        AppLogger.debug(
          'Skipped preferences because referenced recipe_id not present locally',
          errorObject: {
            'skippedCount': skippedCount,
            'sampleSkippedIds': AppLogger.sanitize(skippedIds),
          },
        );
      }

      if (filteredPreferences.isNotEmpty) {
        await _db.transaction(() async {
          if (!active()) return;
          await _db.userRecipePreferencesDao.insertOrUpdateMultiplePreferences(
            filteredPreferences,
          );
          if (!active()) {
            throw StateError('Library changed during preference sync');
          }
        });
        AppLogger.debug(
          'Successfully fetched and inserted preferences (filtered)',
          errorObject: {'count': filteredPreferences.length},
        );
      } else {
        AppLogger.debug(
          'No preferences inserted after filtering - nothing to do.',
        );
      }
    } on TimeoutException catch (e) {
      AppLogger.warning('Supabase request timed out', errorObject: e);
      // Optionally, handle the timeout here
    } catch (e) {
      AppLogger.error(
        'Error fetching and inserting preferences',
        errorObject: e,
      );
    }
  }

  // --- Deferred Moderation Check ---
  Future<void> _performDeferredModerationChecks() async {
    final user = _currentUser;
    if (user == null || user.isAnonymous) {
      AppLogger.debug('Skipping deferred moderation check for anonymous user.');
      return;
    }

    final lastCheckTime = await _getLastDeferredModerationCheckTimestamp();
    final now = DateTime.now().toUtc();
    // Check only once per day (adjust duration as needed)
    if (lastCheckTime != null &&
        now.difference(lastCheckTime) < const Duration(hours: 24)) {
      AppLogger.debug(
        'Skipping deferred moderation check, last check was at ${lastCheckTime.toIso8601String()}',
      );
      return;
    }

    AppLogger.debug('Performing deferred moderation checks...');
    final recipesToCheck = await _db.recipesDao.getRecipesNeedingModeration();
    if (recipesToCheck.isEmpty) {
      AppLogger.debug('No recipes found needing deferred moderation check.');
      await _setLastDeferredModerationCheckTimestamp(
        now,
      ); // Update check time even if none found
      return;
    }

    AppLogger.debug(
      'Found recipes needing moderation check',
      errorObject: {'count': recipesToCheck.length},
    );
    int passedCount = 0;
    int failedCount = 0;

    for (final recipe in recipesToCheck) {
      // Verify ownership again just in case
      if (recipe.vendorId != 'usr-${user.id}') continue;

      bool moderationPassed = false;
      try {
        final result = await publishRecipeRevision(
          recipe.id,
          user.id,
          requirePublic: true,
        );
        moderationPassed = result.published;
      } catch (error) {
        AppLogger.warning(
          'Deferred recipe moderation is pending',
          errorObject: error,
        );
      }

      if (moderationPassed) {
        passedCount++;
      } else {
        failedCount++;
      }
    }

    // Update the last check timestamp after processing all recipes
    await _setLastDeferredModerationCheckTimestamp(now);
    AppLogger.debug(
      'Deferred moderation checks complete',
      errorObject: {
        'passed': passedCount,
        'failed': failedCount,
        'message': 'Updated last check time',
      },
    );
  }
  // --- End Deferred Moderation Check ---

  // Public method to get recipes needing moderation
  Future<List<Recipe>> getRecipesNeedingModeration() async {
    return await _db.recipesDao.getRecipesNeedingModeration();
  }

  // Public method to clear the needs_moderation_review flag for a recipe
  Future<void> clearNeedsModerationReview(String recipeId) async {
    await _db.recipesDao.setNeedsModerationReview(recipeId, false);
  }

  // --- User Profile Management ---

  /// Ensures a profile exists for the given user ID in the public profiles table.
  /// If not, creates a default profile.
  Future<void> ensureUserProfileExists(String userId) async {
    final supabase = _client;
    try {
      // Check if a profile already exists
      final existingProfile = await supabase
          .from('user_public_profiles')
          .select('user_id')
          .eq('user_id', userId)
          .maybeSingle()
          .timeout(NetworkTimeouts.handshake);

      // If no profile exists, create a default one
      if (existingProfile == null) {
        AppLogger.debug(
          'No profile found for user. Creating default profile.',
          errorObject: {'userId': AppLogger.sanitize(userId)},
        );
        const defaultAvatarUrl =
            'https://mprokbemdullwezwwscn.supabase.co/storage/v1/object/public/user-profile-pictures//avatar_default.webp';
        // Format default display name as User-<first 5 chars of ID>
        final defaultDisplayName = 'User-${userId.substring(0, 5)}';
        await supabase
            .from('user_public_profiles')
            .insert({
              'user_id': userId,
              'display_name': defaultDisplayName,
              'profile_picture_url': defaultAvatarUrl,
            })
            .timeout(NetworkTimeouts.handshake);
        AppLogger.debug(
          'Default profile created for user',
          errorObject: {
            'userId': AppLogger.sanitize(userId),
            'displayName': AppLogger.sanitize(defaultDisplayName),
          },
        );
      } else {
        AppLogger.debug(
          'Profile already exists for user.',
          errorObject: {'userId': AppLogger.sanitize(userId)},
        );
      }
    } catch (e) {
      AppLogger.error(
        'Error ensuring user profile exists',
        errorObject: {'error': e, 'userId': AppLogger.sanitize(userId)},
      );
      // Handle error appropriately, maybe rethrow or log
    }
  }

  // --- End User Profile Management ---
}
