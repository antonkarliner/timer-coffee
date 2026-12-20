import 'package:coffeico_plus/coffeico_plus.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:auto_route/auto_route.dart';
import '../models/brewing_method_model.dart';
import '../providers/recipe_provider.dart';
import '../models/recipe_model.dart';
import '../providers/user_stat_provider.dart';
import '../app_router.gr.dart';
import '../services/analytics_service.dart';
import '../services/discovery_destinations.dart';
import '../services/moments_service.dart';
import '../services/recipe_publication.dart';
import '../services/onboarding_service.dart';
import '../services/settings_analytics.dart';
import '../theme/design_tokens.dart';
import '../utils/icon_utils.dart';
import 'package:coffee_timer/l10n/app_localizations.dart';
import '../utils/text_wrapping.dart';
import '../widgets/coffee_journey_card.dart';
import '../widgets/collections_carousel.dart';

@RoutePage()
class BrewingMethodsScreen extends StatefulWidget {
  const BrewingMethodsScreen({super.key});

  @override
  State<BrewingMethodsScreen> createState() => _BrewingMethodsScreenState();
}

class _BrewingMethodsScreenState extends State<BrewingMethodsScreen> {
  static const double _actionRowHeight = AppButton.heightLarge;

  late Future<_RecipeShortcut?> _shortcut;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Refresh on diary edits and after a brew even if the recipe didn't change.
    context.watch<UserStatProvider?>();
    _shortcut = _RecipeShortcut.resolve(context.watch<RecipeProvider>());
  }

  @override
  Widget build(BuildContext context) {
    final recipeProvider = context.watch<RecipeProvider>();
    return FutureBuilder<_RecipeShortcut?>(
      // Retain the previous cup during refresh, never across account changes.
      key: ObjectKey(recipeProvider.db),
      future: _shortcut,
      builder: (context, snapshot) =>
          _buildMethods(context, recipeProvider, snapshot.data),
    );
  }

  Widget _buildMethods(
    BuildContext context,
    RecipeProvider recipeProvider,
    _RecipeShortcut? shortcut,
  ) {
    final allBrewingMethods = Provider.of<List<BrewingMethodModel>>(context);

    // Determine which brewing methods have recipes
    final methodsWithRecipes = <String>{};
    for (var recipe in recipeProvider.recipes) {
      methodsWithRecipes.add(recipe.brewingMethodId);
    }

    // Get user preferences
    final shownIds = recipeProvider.shownBrewingMethodIds.value;
    final hiddenIds = recipeProvider.hiddenBrewingMethodIds.value;

    final filteredBrewingMethods = allBrewingMethods.where((method) {
      bool hasRecipes = methodsWithRecipes.contains(method.brewingMethodId);
      bool isShownByUser = shownIds.contains(method.brewingMethodId);
      bool isHiddenByUser = hiddenIds.contains(method.brewingMethodId);

      if (isShownByUser) return true;
      if (isHiddenByUser) return false;
      return hasRecipes;
    }).toList();

    // Calculate the bottom padding
    final bottomPadding =
        MediaQuery.of(context).padding.bottom + kBottomNavigationBarHeight;

    final onboarding = context.watch<OnboardingService>();
    final showCollections =
        onboarding.firstBrewDone &&
        !(onboarding.shouldShowJourneyCard && !onboarding.journeyCollapsed);

    return SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final tile = shortcut == null
              ? null
              : _BrewAgainTile(shortcut: shortcut, width: constraints.maxWidth);
          return CustomScrollView(
            slivers: [
              // Big header extras — these scroll away naturally as the user
              // scrolls down (no layout jump, since they live in the scroll).
              SliverToBoxAdapter(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const _CoffeeDayBanner(),
                    const CoffeeJourneyCard(),
                    if (showCollections) const CollectionsCarousel(),
                  ],
                ),
              ),
              // Quick actions — a pinned header that collapses in lockstep with
              // the scroll: full ListTiles when expanded, a compact icon row
              // once collapsed. Because it lives inside the scroll, collapsing
              // "drags" the list up with it and nothing gets hidden until it is
              // fully compact, after which the list scrolls beneath it.
              SliverPersistentHeader(
                pinned: true,
                delegate: _QuickActionsHeaderDelegate(
                  maxExtentValue:
                      2 * _actionRowHeight +
                      (tile?.extent(context) ?? 0) +
                      _QuickActionsHeaderDelegate.dividerZoneHeight,
                  minExtentValue:
                      _actionRowHeight +
                      _QuickActionsHeaderDelegate.dividerZoneHeight,
                  background: Theme.of(context).scaffoldBackgroundColor,
                  fullChild: _buildFullActions(context, tile),
                  compactChild: _buildCompactActions(context, shortcut),
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.only(bottom: bottomPadding),
                sliver: SliverList(
                  delegate: SliverChildBuilderDelegate((context, index) {
                    // One extra trailing row after the methods: "Show or hide
                    // methods", the in-context shortcut into Settings → Home
                    // screen. It lives inside this same padded sliver so it
                    // stays above the nav bar.
                    if (index == filteredBrewingMethods.length) {
                      // Before recipes load no method passes the filter, so
                      // the row would render alone on a cold start.
                      if (recipeProvider.recipes.isEmpty) {
                        return const SizedBox.shrink();
                      }
                      final l10n = AppLocalizations.of(context)!;
                      return Semantics(
                        identifier: 'brewMethodsShowOrHideRow',
                        child: ListTile(
                          leading: const Icon(Icons.tune),
                          title: Text(
                            l10n.brewMethodsShowOrHide,
                            // The default weight keeps it secondary to the
                            // w600 method rows. No colour override:
                            // onSurfaceVariant is as dark as onSurface in
                            // this app's schemes.
                          ),
                          onTap: () {
                            SettingsAnalytics.shortcutTapped(
                              source: ShortcutSource.brewMethodList,
                              target: SettingsTarget.homeScreen,
                            );
                            context.router.push(const SettingsHomeTabRoute());
                          },
                        ),
                      );
                    }
                    final brewingMethod = filteredBrewingMethods[index];
                    return Semantics(
                      identifier:
                          'brewingMethod_${brewingMethod.brewingMethodId}',
                      label: brewingMethod.brewingMethod,
                      child: ListTile(
                        leading: getIconByBrewingMethod(
                          brewingMethod.brewingMethodId,
                        ),
                        title: Text(
                          brewingMethod.brewingMethod,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        onTap: () {
                          context.router.push(
                            RecipeListRoute(
                              brewingMethodId: brewingMethod.brewingMethodId,
                            ),
                          );
                        },
                      ),
                    );
                  }, childCount: filteredBrewingMethods.length + 1),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildFullActions(BuildContext context, _BrewAgainTile? tile) {
    final l10n = AppLocalizations.of(context)!;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: _actionRowHeight,
          child: Semantics(
            identifier: 'favoriteRecipes',
            label: l10n.favoriterecipes,
            child: ListTile(
              leading: const Icon(Icons.favorite),
              title: Text(l10n.favoriterecipes),
              onTap: () => context.router.push(const FavoriteRecipesRoute()),
            ),
          ),
        ),
        SizedBox(
          height: _actionRowHeight,
          child: Semantics(
            identifier: 'createRecipe',
            label: l10n.createRecipe,
            child: ListTile(
              leading: const Icon(Icons.add),
              title: Text(l10n.createRecipe),
              onTap: () => context.router.push(RecipeCreationRoute()),
            ),
          ),
        ),
        ?tile,
      ],
    );
  }

  /// Compact quick actions: a single icon-only row shown once the header has
  /// collapsed.
  Widget _buildCompactActions(BuildContext context, _RecipeShortcut? shortcut) {
    final l10n = AppLocalizations.of(context)!;
    return SizedBox(
      height: _actionRowHeight,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          Semantics(
            identifier: 'favoriteRecipesCompact',
            label: l10n.favoriterecipes,
            button: true,
            child: IconButton(
              icon: const Icon(Icons.favorite),
              iconSize: AppIconSize.medium,
              tooltip: l10n.favoriterecipes,
              onPressed: () =>
                  context.router.push(const FavoriteRecipesRoute()),
            ),
          ),
          Semantics(
            identifier: 'createRecipeCompact',
            label: l10n.createRecipe,
            button: true,
            child: IconButton(
              icon: const Icon(Icons.add),
              iconSize: AppIconSize.medium,
              tooltip: l10n.createRecipe,
              onPressed: () => context.router.push(RecipeCreationRoute()),
            ),
          ),
          if (shortcut != null)
            Semantics(
              identifier: 'lastRecipeCompact_${shortcut.recipe.id}',
              child: IconButton(
                icon: getIconByBrewingMethod(shortcut.recipe.brewingMethodId),
                iconSize: AppIconSize.medium,
                tooltip: shortcut.label(context),
                onPressed: () => shortcut.open(context),
              ),
            ),
        ],
      ),
    );
  }
}

/// Both presentations open the same review screen. A favorite or an edited
/// preference alone doesn't mean the user has brewed the recipe.
class _RecipeShortcut {
  const _RecipeShortcut(this.recipe, this.brew);

  final RecipeModel recipe;
  final RecipeDetailRoute? brew;

  String caption(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return brew == null ? l10n.shortcutLastRecipe : l10n.brewAgain;
  }

  String name(BuildContext context) => isolateName(context, recipe.name);
  String label(BuildContext context) => '${caption(context)}, ${name(context)}';

  static Future<_RecipeShortcut?> resolve(RecipeProvider provider) async {
    final db = provider.db;
    if (provider.recipes.isEmpty ||
        db.accountScope?.isLocalLibraryActive == false) {
      return null;
    }
    // Use the same ownership, deletion and prefill rules as the OS shortcut.
    final brew = await DiscoveryDestinations(db).lastBrew();
    // Favoriting can advance lastUsed in storage before the models reload.
    final preference = brew == null
        ? await db.userRecipePreferencesDao.getLastUsedRecipe()
        : null;
    if (db.accountScope?.isLocalLibraryActive == false) return null;
    final owner = localRecipeOwner(db, null);
    RecipeModel? recent;
    for (final recipe in provider.recipes) {
      final isLastPreference =
          preference?.lastUsed != null && preference?.recipeId == recipe.id;
      if ((recipe.id.startsWith('usr-') ||
              recipe.vendorId?.startsWith('usr-') == true) &&
          !canUseLocalRecipe(db, recipe.id, recipe.vendorId, owner)) {
        // A migrated library can retain a link to another author's recipe.
        // Only usr- links go through the public snapshot check on open.
        // Keep that Last recipe link, without any diary prefill.
        if (isLastPreference && recipe.id.startsWith('usr-')) {
          return _RecipeShortcut(recipe, null);
        }
        continue;
      }
      if (recipe.id == brew?.args?.recipeId) {
        return _RecipeShortcut(recipe, brew);
      }
      if (isLastPreference) {
        return _RecipeShortcut(recipe, null);
      }
      // A newer preference may belong to a removed recipe.
      final used = recipe.lastUsed;
      if (used != null && (recent == null || used.isAfter(recent.lastUsed!))) {
        recent = recipe;
      }
    }
    return recent == null ? null : _RecipeShortcut(recent, null);
  }

  void open(BuildContext context) {
    context.router.push(
      brew ??
          RecipeDetailRoute(
            brewingMethodId: recipe.brewingMethodId,
            recipeId: recipe.id,
          ),
    );
  }
}

class _BrewAgainTile extends StatelessWidget {
  const _BrewAgainTile({required this.shortcut, required this.width});

  final _RecipeShortcut shortcut;
  final double width;

  static const _minHeight = AppButton.heightLarge + 2 * AppSpacing.sm;
  static const _gap = AppSpacing.sm + AppSpacing.xs;
  static const _lineGap = AppSpacing.xs / 2;
  static const _captionLines = 2;
  static const _nameLines = 3;
  double get _inset => width < 360 ? _gap : AppSpacing.base;

  // The pinned header needs its expanded height before layout. Measure using
  // the same text width, theme and accessibility settings as the visible row.
  double extent(BuildContext context) {
    final textWidth =
        width -
        2 * (AppSpacing.base + _inset + _gap) -
        AppIconSize.large -
        AppIconSize.medium;
    double height(String text, TextStyle style, int lines) {
      final base = Theme.of(context).textTheme.bodyMedium!;
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: base
              .merge(style)
              .copyWith(
                fontWeight: MediaQuery.boldTextOf(context)
                    ? FontWeight.bold
                    : null,
                height: MediaQuery.maybeLineHeightScaleFactorOverrideOf(
                  context,
                ),
                letterSpacing: MediaQuery.maybeLetterSpacingOverrideOf(context),
                wordSpacing: MediaQuery.maybeWordSpacingOverrideOf(context),
              ),
        ),
        maxLines: lines,
        ellipsis: '…',
        locale: Localizations.localeOf(context),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout(maxWidth: textWidth.clamp(0.0, double.infinity));
      final result = painter.height;
      painter.dispose();
      return result;
    }

    final content =
        height(
          shortcut.caption(context),
          AppTextStyles.caption,
          _captionLines,
        ) +
        _lineGap +
        height(shortcut.name(context), AppTextStyles.title, _nameLines) +
        2 * AppSpacing.sm;
    return (content < _minHeight ? _minHeight : content) + 2 * AppSpacing.sm;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final foreground = scheme.onPrimary;
    void open() => shortcut.open(context);
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.base,
        vertical: AppSpacing.sm,
      ),
      child: Semantics(
        identifier: 'lastRecipe_${shortcut.recipe.id}',
        label: shortcut.label(context),
        button: true,
        onTap: open,
        excludeSemantics: true,
        child: Material(
          color: scheme.primary,
          borderRadius: BorderRadius.circular(AppRadius.card),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: open,
            overlayColor: WidgetStateProperty.resolveWith(
              (states) =>
                  states.isEmpty ? null : foreground.withValues(alpha: 0.12),
            ),
            child: Container(
              constraints: const BoxConstraints(minHeight: _minHeight),
              padding: EdgeInsets.symmetric(
                horizontal: _inset,
                vertical: AppSpacing.sm,
              ),
              child: Row(
                children: [
                  IconTheme(
                    data: IconThemeData(
                      size: AppIconSize.large,
                      color: foreground,
                    ),
                    child: getIconByBrewingMethod(
                      shortcut.recipe.brewingMethodId,
                    ),
                  ),
                  const SizedBox(width: _gap),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          shortcut.caption(context),
                          style: AppTextStyles.caption.copyWith(
                            color: foreground,
                          ),
                          maxLines: _captionLines,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: _lineGap),
                        Text(
                          shortcut.name(context),
                          style: AppTextStyles.title.copyWith(
                            color: foreground,
                          ),
                          maxLines: _nameLines,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: _gap),
                  Icon(
                    Icons.arrow_forward,
                    size: AppIconSize.medium,
                    color: foreground,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Pinned, scroll-linked header for the quick-action row. It cross-fades the
/// full [ListTile] actions into a compact icon row as the user scrolls,
/// collapsing from [maxExtentValue] down to [minExtentValue]. Living inside the
/// scroll view means the collapse consumes scroll delta — the list is "dragged"
/// up with the header (no jump) and only scrolls beneath it once fully compact.
class _QuickActionsHeaderDelegate extends SliverPersistentHeaderDelegate {
  _QuickActionsHeaderDelegate({
    required this.maxExtentValue,
    required this.minExtentValue,
    required this.background,
    required this.fullChild,
    required this.compactChild,
  });

  /// Height reserved at the bottom of the band for the separator. The [Divider]
  /// draws its hairline centred within this height, giving equal padding above
  /// and below the line.
  static const double dividerZoneHeight = 17.0;

  final double maxExtentValue;
  final double minExtentValue;
  final Color background;
  final Widget fullChild;
  final Widget compactChild;

  @override
  double get maxExtent => maxExtentValue;

  @override
  double get minExtent => minExtentValue;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    final range = maxExtentValue - minExtentValue;
    // 0.0 = fully expanded, 1.0 = fully collapsed.
    final t = range <= 0 ? 1.0 : (shrinkOffset / range).clamp(0.0, 1.0);
    final theme = Theme.of(context);

    return Material(
      // Opaque so the list scrolls invisibly beneath the pinned header.
      // The Material also gives the rows' ink a surface.
      color: background,
      child: Column(
        children: [
          // Action area — cross-fades full ListTiles into the compact icon
          // row. Clipped so the full actions clip cleanly while the band
          // shrinks during the scroll-linked collapse.
          Expanded(
            child: ClipRect(
              child: Stack(
                children: [
                  // Full actions: fade out in the first half of the collapse.
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: IgnorePointer(
                      ignoring: t > 0.5,
                      child: Opacity(
                        opacity: (1.0 - t / 0.5).clamp(0.0, 1.0),
                        child: fullChild,
                      ),
                    ),
                  ),
                  // Compact actions: fade in during the second half.
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: IgnorePointer(
                      ignoring: t <= 0.5,
                      child: Opacity(
                        opacity: ((t - 0.5) / 0.5).clamp(0.0, 1.0),
                        child: compactChild,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          // Separator from the list below, with equal padding above and below
          // (the hairline is centred within [dividerZoneHeight]).
          Divider(
            height: dividerZoneHeight,
            thickness: 0.7,
            indent: 16.0,
            endIndent: 16.0,
            color: theme.dividerColor.withAlpha((255 * 0.3).round()),
          ),
        ],
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _QuickActionsHeaderDelegate oldDelegate) {
    return maxExtentValue != oldDelegate.maxExtentValue ||
        minExtentValue != oldDelegate.minExtentValue ||
        background != oldDelegate.background ||
        fullChild != oldDelegate.fullChild ||
        compactChild != oldDelegate.compactChild;
  }
}

/// Dismissible banner shown at the top of the Brewing Methods tab on
/// October 1st (International Coffee Day). Renders nothing on every other
/// day, or when the user has dismissed it for the current calendar year.
class _CoffeeDayBanner extends StatelessWidget {
  const _CoffeeDayBanner();

  /// Session-scoped guard so the coffee-day impression is logged once, not on
  /// every rebuild of the (frequently rebuilt) banner.
  static bool _coffeeDayImpressionLogged = false;

  @override
  Widget build(BuildContext context) {
    return Consumer<MomentsService>(
      builder: (context, moments, _) {
        if (!moments.isInternationalCoffeeDay) return const SizedBox.shrink();
        if (moments.isCoffeeDayDismissedThisYear()) {
          return const SizedBox.shrink();
        }

        // Mark discovery once per year, after the frame so we don't setState
        // during build.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          moments.markDiscovered('coffee_day');
          // Impression: guard against the banner's frequent rebuilds so we
          // log once per session, not per frame.
          if (!_coffeeDayImpressionLogged) {
            _coffeeDayImpressionLogged = true;
            AnalyticsService.maybeInstance?.track(
              'moment_shown',
              properties: {'moment_id': 'coffee_day'},
            );
          }
        });

        final l10n = AppLocalizations.of(context)!;
        final theme = Theme.of(context);
        return Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.base,
            AppSpacing.sm,
            AppSpacing.base,
            0,
          ),
          child: Material(
            color: theme.colorScheme.primaryContainer,
            borderRadius: BorderRadius.circular(AppRadius.card),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.base,
                AppSpacing.sm,
                AppSpacing.sm,
                AppSpacing.sm,
              ),
              child: Row(
                children: [
                  Icon(
                    Coffeico.coffee_maker,
                    color: theme.colorScheme.onPrimaryContainer,
                    size: AppIconSize.medium,
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  // FittedBox lets the title shrink-to-fit on narrow screens
                  // before any line-wrap happens; maxLines: 1 + ellipsis is
                  // the safety net if even the smallest scale would overflow.
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        l10n.mts_coffeeDayBanner,
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onPrimaryContainer,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: l10n.mts_coffeeDayBannerDismiss,
                    icon: Icon(
                      Icons.close,
                      color: theme.colorScheme.onPrimaryContainer,
                      size: AppIconSize.medium,
                    ),
                    onPressed: () {
                      AnalyticsService.maybeInstance?.track(
                        'moment_interacted',
                        properties: {
                          'moment_id': 'coffee_day',
                          'action': 'dismiss',
                        },
                      );
                      moments.dismissCoffeeDayThisYear();
                    },
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
