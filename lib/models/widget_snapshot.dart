import 'diary_entry.dart';

/// Schema version of the widget snapshot JSON (audit finding S08-16, phase
/// 1). Bump when the fields the extension decodes change.
const int widgetSnapshotVersion = 1;

/// How many recent brew times the snapshot carries. The extension counts
/// the brews of the device's calendar day from these, so the cap bounds the
/// value the widget reads, not a view the app shows.
const int widgetSnapshotMaxRecentBrewTimes = 64;

/// A diary entry's recipe as the library has it now: the recipe row exists
/// and is not soft-deleted, with the recipe's own brewing method id — the
/// brew's can differ, and a recipe link must use the recipe's own method.
class WidgetSnapshotRecipe {
  final String methodId;

  /// Catalog ID or partition-scoped token. Never expose a local user ID.
  final String linkId;

  /// Personal recipes keep their own saved name across language changes.
  final String? personalName;

  const WidgetSnapshotRecipe({
    required this.methodId,
    required this.linkId,
    this.personalName,
  });
}

/// Resolves a diary entry's recipe id against the library. Null when the
/// recipe is missing or tombstoned: such an entry contributes no
/// `recipeId` to `lastBrew` and is skipped by the `lastRecipe` walk.
typedef WidgetSnapshotRecipeResolver =
    Future<WidgetSnapshotRecipe?> Function(String recipeId);

/// The newest brew (`lastBrew`): a time, the method the brew used, and the
/// recipe id only when the recipe is still in the library — without it the
/// widget's tap falls back to the Brew tab.
class WidgetSnapshotLastBrew {
  final double at;
  final String methodId;
  final String methodName;

  /// Present only when the brew's recipe row exists and is not deleted.
  final String? recipeId;

  const WidgetSnapshotLastBrew({
    required this.at,
    required this.methodId,
    required this.methodName,
    this.recipeId,
  });

  Map<String, Object?> toJson() => {
    'at': at,
    'methodId': methodId,
    'methodName': methodName,
    if (recipeId != null) 'recipeId': recipeId,
  };
}

/// The newest brew whose recipe is still in the library (`lastRecipe`):
/// what the "Last recipe" tile shows and opens.
class WidgetSnapshotLastRecipe {
  final String methodId;
  final String methodName;
  final String recipeId;
  final String recipeName;

  const WidgetSnapshotLastRecipe({
    required this.methodId,
    required this.methodName,
    required this.recipeId,
    required this.recipeName,
  });

  Map<String, Object?> toJson() => {
    'methodId': methodId,
    'methodName': methodName,
    'recipeId': recipeId,
    'recipeName': recipeName,
  };
}

/// The one JSON value the app writes into the app group for the widgets:
/// key `widget.snapshot`, type Data (UTF-8 JSON), written whole so the
/// extension never decodes a half-updated state.
class WidgetSnapshot {
  final int v;
  final double writtenAt;
  final String locale;
  final List<double> recentBrewTimes;
  final WidgetSnapshotLastBrew? lastBrew;
  final WidgetSnapshotLastRecipe? lastRecipe;

  const WidgetSnapshot({
    required this.v,
    required this.writtenAt,
    required this.locale,
    required this.recentBrewTimes,
    this.lastBrew,
    this.lastRecipe,
  });

  /// Absent keys stay absent (`lastBrew` without a history, `recipeId`
  /// with a deleted recipe): the extension decodes presence, not null.
  Map<String, Object?> toJson() => {
    'v': v,
    'writtenAt': writtenAt,
    'locale': locale,
    'recentBrewTimes': recentBrewTimes,
    if (lastBrew != null) 'lastBrew': lastBrew!.toJson(),
    if (lastRecipe != null) 'lastRecipe': lastRecipe!.toJson(),
  };
}

/// Builds the snapshot from the diary's own query. Pure: the clock, the
/// library and the locale all arrive as parameters, so tests run it
/// without a database.
///
/// [entries] is `UserStatsDao.fetchDiaryEntries`'s result — the non-deleted
/// brews, newest first, with names resolved from the library in the passed
/// locale at query time. The service fetches no more than
/// [widgetSnapshotMaxRecentBrewTimes] rows, and `lastRecipe` is searched
/// among exactly those rows: when all of the newest 64 brews point at
/// deleted or missing recipes, the tile is empty — the same trade the
/// home-screen shortcut makes for its single newest brew.
/// [writtenAtEpochSeconds] is the write moment. [resolveRecipe] says whether
/// a brew's recipe still resolves to a live recipe row (and carries the
/// recipe's own method id); lookups are memoised, so the walk touches each
/// recipe once. [methodNameFor] names a method id from the brewing-methods
/// catalog, so [WidgetSnapshotLastRecipe.methodName] follows the recipe's
/// own method even when the brew was logged under a different one.
Future<WidgetSnapshot> buildWidgetSnapshot({
  required List<DiaryEntry> entries,
  required String localeLanguageCode,
  required double writtenAtEpochSeconds,
  required WidgetSnapshotRecipeResolver resolveRecipe,
  String? Function(String methodId)? methodNameFor,
}) async {
  final resolved = <String, Future<WidgetSnapshotRecipe?>>{};
  Future<WidgetSnapshotRecipe?> resolveOnce(String recipeId) =>
      resolved.putIfAbsent(recipeId, () => resolveRecipe(recipeId));

  double epochSeconds(DateTime at) => at.millisecondsSinceEpoch / 1000.0;

  final WidgetSnapshotLastBrew? lastBrew;
  if (entries.isEmpty) {
    lastBrew = null;
  } else {
    final entry = entries.first;
    final recipe = await resolveOnce(entry.recipeId);
    lastBrew = WidgetSnapshotLastBrew(
      at: epochSeconds(entry.createdAt),
      methodId: entry.brewingMethodId,
      methodName: entry.methodName,
      // Left out when the recipe is deleted or missing: the tap falls back
      // to the Brew tab, because a deleted recipe is never advertised.
      recipeId: recipe?.linkId,
    );
  }

  // "Last recipe" skips every brew whose recipe is gone and stops at the
  // first one still in the library — the tile shows a recipe, not a brew.
  WidgetSnapshotLastRecipe? lastRecipe;
  for (final entry in entries) {
    final recipe = await resolveOnce(entry.recipeId);
    if (recipe == null) continue;
    lastRecipe = WidgetSnapshotLastRecipe(
      methodId: recipe.methodId,
      methodName: methodNameFor?.call(recipe.methodId) ?? entry.methodName,
      recipeId: recipe.linkId,
      recipeName: recipe.personalName ?? entry.recipeName,
    );
    break;
  }

  return WidgetSnapshot(
    v: widgetSnapshotVersion,
    writtenAt: writtenAtEpochSeconds,
    locale: localeLanguageCode,
    recentBrewTimes:
        entries
            .take(widgetSnapshotMaxRecentBrewTimes)
            .map((entry) => epochSeconds(entry.createdAt))
            .toList(growable: false),
    lastBrew: lastBrew,
    lastRecipe: lastRecipe,
  );
}
