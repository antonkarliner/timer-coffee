import 'package:auto_route/auto_route.dart';
import 'package:drift/drift.dart';

import '../app_router.gr.dart';
import '../database/database.dart';
import 'personal_recipe_discovery.dart';
import 'recipe_publication.dart';
import 'system_discovery.dart';

/// Resolve the current route from the local library. A shortcut may outlive
/// many catalog revisions, or even a change of signed-in account.
class DiscoveryDestinations {
  DiscoveryDestinations(this.db, {this.personal});
  final PersonalRecipeDiscovery? personal;
  final AppDatabase db;

  Future<PageRouteInfo?> resolve(
    DiscoveryLaunch launch, {
    required Set<String> hiddenMethods,
  }) async {
    if (db.accountScope?.isLocalLibraryActive == false) return null;
    switch (launch.action) {
      case DiscoveryAction.diary:
        return BrewDiaryRoute();
      case DiscoveryAction.favorites:
        return const FavoriteRecipesRoute();
      case DiscoveryAction.beans:
        return const HomeRoute(children: [CoffeeBeansRoute()]);
      case DiscoveryAction.again:
        return lastBrew(discoverySource: launch.source);
      case DiscoveryAction.method:
      case DiscoveryAction.recipe:
        final method = launch.action == DiscoveryAction.method;
        final id = launch.id!;
        final isPersonal = !method && SystemDiscovery.isPersonalId(id);
        final owner = personal?.ownerFor(db);
        if (isPersonal && owner == null) return null;
        final rows =
            await (db.select(db.recipes)..where((r) {
                  final catalog =
                      r.vendorId.equals('timercoffee') &
                      r.isImported.equals(false) &
                      r.importId.isNull() &
                      r.originalAuthorId.isNull();
                  final library = db.accountScope?.isShared == true
                      ? r.id.like('usr-%')
                      : r.vendorId.equals('usr-$owner');
                  final live = r.isDeleted.equals(false);
                  if (method) {
                    return live &
                        r.brewingMethodId.equals(id) &
                        (owner == null ? catalog : catalog | library);
                  }
                  // No reverse ID table to maintain. Check the current library on
                  // cold and warm opens, even if the native index is out of date.
                  return live &
                      (isPersonal ? library : catalog & r.id.equals(id));
                }))
                .get();
        if (db.accountScope?.isLocalLibraryActive == false) return null;
        for (final recipe in rows) {
          if (hiddenMethods.contains(recipe.brewingMethodId)) continue;
          if (recipe.vendorId == 'timercoffee') {
            if (!SystemDiscovery.validCatalogIds(
              recipe.id,
              recipe.brewingMethodId,
            )) {
              continue;
            }
          } else {
            if (owner == null ||
                personal?.ownerFor(db) != owner ||
                !canUseLocalRecipe(db, recipe.id, recipe.vendorId, owner) ||
                !SystemDiscovery.validMethod(recipe.brewingMethodId) ||
                (!method &&
                    PersonalRecipeDiscovery.identifier(db, recipe.id) != id)) {
              continue;
            }
          }
          if (method) {
            return RecipeListRoute(
              brewingMethodId: recipe.brewingMethodId,
              discoverySource: launch.source,
            );
          }
          final dose = launch.coffee;
          double? water;
          if (dose != null) {
            // Like RecipeDetailController, use the unrounded catalog ratio.
            // Personal overrides must not change an automation's calculation.
            final scaled = dose * (recipe.waterAmount / recipe.coffeeAmount);
            if (!scaled.isFinite || scaled < 0.1) return null;
            water = (scaled * 10).round() / 10;
          }
          return RecipeDetailRoute(
            brewingMethodId: recipe.brewingMethodId,
            recipeId: recipe.id,
            discoverySource: launch.source,
            prefillCoffeeAmount: dose,
            prefillWaterAmount: water,
          );
        }
        return null;
    }
  }

  /// WidgetKit shows the user's recent history independently of search.
  /// Resolve the snapshot against the live library, since a tile can outlive
  /// a recipe edit, deletion, or change of library. Only the recipe ID is
  /// authoritative. A previous brew can have a different method.
  Future<RecipeDetailRoute?> widgetRecipe(String id) async {
    if (id.isEmpty || id.startsWith('usr-')) return null;
    final opaque = SystemDiscovery.isPersonalId(id);
    final owner = localRecipeOwner(db, null);
    if (opaque && owner == null) return null;
    final rows =
        await (db.select(db.recipes)..where(
              (r) =>
                  r.isDeleted.equals(false) &
                  (opaque
                      ? (db.accountScope?.isShared == true
                            ? r.id.like('usr-%')
                            : r.vendorId.equals('usr-$owner'))
                      : r.id.equals(id)),
            ))
            .get();
    if (db.accountScope?.isLocalLibraryActive == false) return null;
    for (final recipe in rows) {
      if (opaque) {
        if (!canUseLocalRecipe(db, recipe.id, recipe.vendorId, owner) ||
            PersonalRecipeDiscovery.identifier(db, recipe.id) != id) {
          continue;
        }
      } else if (recipe.vendorId?.startsWith('usr-') == true) {
        return null;
      }
      return RecipeDetailRoute(
        brewingMethodId: recipe.brewingMethodId,
        recipeId: recipe.id,
      );
    }
    return null;
  }

  /// Keep brew history and bag IDs entirely in Dart. The OS only knows the
  /// generic action. Ignore deleted entries and recipes in the same query.
  Future<RecipeDetailRoute?> lastBrew({String? discoverySource}) async {
    final stats = db.userStats;
    final recipes = db.recipes;
    final owner = localRecipeOwner(db, null);
    // A diary can retain an older personal row with a numeric ID. Use
    // both fields before LIMIT so the next live brew remains available.
    final nonPersonal =
        recipes.id.like('usr-%').not() &
        (recipes.vendorId.isNull() | recipes.vendorId.like('usr-%').not());
    final eligible = owner == null
        ? nonPersonal
        : db.accountScope?.isShared == true
        ? nonPersonal | recipes.id.like('usr-%')
        : nonPersonal |
              (recipes.vendorId.equals('usr-$owner') &
                  recipes.id.like('usr-$owner-%'));
    final query =
        db.select(stats).join([
            innerJoin(recipes, recipes.id.equalsExp(stats.recipeId)),
          ])
          ..where(
            stats.isDeleted.equals(false) &
                recipes.isDeleted.equals(false) &
                eligible,
          )
          ..orderBy([
            OrderingTerm.desc(stats.createdAt),
            OrderingTerm.desc(stats.statUuid),
          ])
          ..limit(1);
    final row = await query.getSingleOrNull();
    if (row == null || db.accountScope?.isLocalLibraryActive == false) {
      return null;
    }
    final brew = row.readTable(stats);
    final recipe = row.readTable(recipes);
    if (recipe.id.startsWith('usr-') &&
        !canUseLocalRecipe(db, recipe.id, recipe.vendorId, owner)) {
      return null;
    }
    int? validPosition(int position) =>
        recipe.id == '106' && position >= 0 && position <= 2 ? position : null;
    return RecipeDetailRoute(
      discoverySource: discoverySource,
      prefillSweetnessSliderPosition: validPosition(
        brew.sweetnessSliderPosition,
      ),
      prefillStrengthSliderPosition: validPosition(brew.strengthSliderPosition),
      brewingMethodId: recipe.brewingMethodId,
      recipeId: recipe.id,
      prefillCoffeeAmount: brew.coffeeAmount,
      prefillWaterAmount: brew.waterAmount,
      prefillWaterTemp: brew.waterTemp,
      prefillGrindSize: brew.grindSize,
      prefillCoffeeBeansUuid: brew.coffeeBeansUuid,
    );
  }
}
