import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../controllers/coffee_beans_controller.dart';
import '../models/bean_recommendation_model.dart';
import '../providers/coffee_beans_provider.dart';
import '../providers/recommendation_provider.dart';
import '../models/coffee_beans_model.dart';
import '../models/ui_state/coffee_beans_view_state.dart';
import '../services/analytics_service.dart';
import '../widgets/coffee_beans/index.dart';
import '../l10n/app_localizations.dart';
import '../theme/design_tokens.dart';
import '../widgets/base_buttons.dart';
import '../widgets/undo_snackbar.dart';
import '../widgets/for_you_sheet.dart';

@visibleForTesting
bool? debugForYouOnMyBeansOverride;

bool get _forYouOnMyBeans =>
    debugForYouOnMyBeansOverride ?? const bool.fromEnvironment('FOR_YOU_DEBUG');

/// Shared eligibility check so tests need not initialize the screen's services.
@visibleForTesting
bool shouldShowForYouOnMyBeans({
  required bool hasBeans,
  required String searchQuery,
  required bool hasActiveFilters,
  required bool isEditMode,
}) =>
    _forYouOnMyBeans &&
    hasBeans &&
    searchQuery.isEmpty &&
    !hasActiveFilters &&
    !isEditMode;

@RoutePage()
class CoffeeBeansScreen extends StatefulWidget {
  const CoffeeBeansScreen({super.key});

  @override
  State<CoffeeBeansScreen> createState() => _CoffeeBeansScreenState();
}

class _CoffeeBeansScreenState extends State<CoffeeBeansScreen> {
  static const _minimumRefreshIndicatorDuration = Duration(milliseconds: 900);
  static const _maxForYouPicks = 3;

  late CoffeeBeansController _controller;
  String? _recommendationLocaleTag;
  bool _forYouShownTracked = false;
  final Set<String> _unavailableStatusesTracked = {};

  RecommendationProvider? _readRecommendations(BuildContext context) {
    if (!_forYouOnMyBeans) return null;
    try {
      return context.read<RecommendationProvider>();
    } on ProviderNotFoundException {
      return null;
    }
  }

  RecommendationProvider? _watchRecommendations(BuildContext context) {
    if (!_forYouOnMyBeans) return null;
    try {
      return context.watch<RecommendationProvider>();
    } on ProviderNotFoundException {
      return null;
    }
  }

  void _scheduleForYouVisibilityAnalytics(
    RecommendationProvider provider,
    List<BeanRecommendation> picks,
  ) {
    final status = provider.state == RecommendationState.hidden
        ? provider.unavailableStatus
        : null;
    final country = provider.lastCountryCode;
    if ((_forYouShownTracked || picks.isEmpty) &&
        (status == null || _unavailableStatusesTracked.contains(status))) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!_forYouShownTracked && picks.isNotEmpty) {
        _forYouShownTracked = true;
        final modes =
            picks.map((item) => item.mode ?? 'unknown').toSet().toList()
              ..sort();
        AnalyticsService.maybeInstance?.track(
          'for_you_shown',
          properties: {
            'count': picks.length,
            'modes': modes.join(','),
            'available': picks.length,
            'surface': 'my_beans',
          },
        );
      }
      if (status != null && _unavailableStatusesTracked.add(status)) {
        AnalyticsService.maybeInstance?.track(
          'for_you_unavailable',
          properties: {
            'status': status,
            'country': ?country,
          },
        );
      }
    });
  }

  @override
  void initState() {
    super.initState();
    _controller = CoffeeBeansController();
    // Initialize controller after the first frame
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _controller.initialize(context);
      final recommendations = _readRecommendations(context);
      if (recommendations != null) {
        final tag = Localizations.localeOf(context).toLanguageTag();
        _recommendationLocaleTag = tag;
        unawaited(recommendations.ensureLoaded(tag));
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_recommendationLocaleTag == null) return;
    final recommendations = _readRecommendations(context);
    if (recommendations == null) return;
    final tag = Localizations.localeOf(context).toLanguageTag();
    if (tag == _recommendationLocaleTag) return;
    _recommendationLocaleTag = tag;
    unawaited(recommendations.ensureLoaded(tag));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context)!;

    return ChangeNotifierProvider.value(
      value: _controller,
      child: Consumer<CoffeeBeansController>(
        builder: (context, controller, child) {
          final showNoBeans =
              !controller.isLoading &&
              controller.error == null &&
              controller.filteredBeans.isEmpty &&
              !controller.hasActiveFilters;
          final showAddButton =
              controller.viewState.isBottomBarVisible && !showNoBeans;

          return Scaffold(
            appBar: CoffeeBeansAppBar(
              viewState: controller.viewState,
              searchController: controller.searchController,
              searchFocusNode: controller.searchFocusNode,
              onSearchChanged: (value) {
                // Search is handled automatically by the controller's listener
              },
              onSearchCleared: controller.clearSearch,
              onViewModeToggled: controller.toggleViewMode,
              onSortPressed: () => controller.showSortDialog(context),
            ),
            body: GestureDetector(
              onTap: () {
                // Unfocus the search field when tapping outside
                controller.searchFocusNode.unfocus();
              },
              child: Column(
                children: [
                  // Inventory total summary (amount of coffee left)
                  BeansTotalSummary(
                    scopedGrams: controller.scopedGramsLeft,
                    grandTotalGrams: controller.grandTotalGramsLeft,
                    hasActiveFilters: controller.hasActiveFilters,
                  ),

                  // Filter Chips
                  CoffeeBeansFilterChips(
                    filterOptions: controller.filterOptions,
                    searchQuery: controller.viewState.searchQuery,
                    onRoasterRemoved: controller.removeRoasterFilter,
                    onOriginRemoved: controller.removeOriginFilter,
                    onFavoriteRemoved: controller.removeFavoriteFilter,
                    onSearchRemoved: controller.clearSearch,
                    onClearAll: () => controller.clearAllFilters(context),
                  ),

                  // Content
                  Expanded(
                    child: RefreshIndicator(
                      onRefresh: () => _forceRefresh(context, controller),
                      child: _buildContent(
                        context,
                        controller,
                        showNoBeans: showNoBeans,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            floatingActionButton: AnimatedScale(
              scale: showAddButton ? 1.0 : 0.0,
              duration: const Duration(milliseconds: 200),
              child: AnimatedOpacity(
                opacity: showAddButton ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 200),
                child: IgnorePointer(
                  ignoring: !showAddButton,
                  child: Semantics(
                    identifier: 'addCoffeeBeansButton',
                    label: loc.addBeans,
                    child: FloatingActionButton(
                      onPressed: () => controller.navigateToNewBeans(context),
                      child: const Icon(Icons.add),
                    ),
                  ),
                ),
              ),
            ),
            floatingActionButtonLocation:
                FloatingActionButtonLocation.centerDocked,
            bottomNavigationBar: CoffeeBeansBottomBar(
              viewState: controller.viewState,
              onFilterPressed: () => controller.showFilterDialog(context),
              onEditModeToggled: controller.toggleEditMode,
              lift: controller.calculateBottomBarLift(context),
            ),
          );
        },
      ),
    );
  }

  Widget _buildContent(
    BuildContext context,
    CoffeeBeansController controller, {
    required bool showNoBeans,
  }) {
    final loc = AppLocalizations.of(context)!;

    if (controller.isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (controller.error != null) {
      return _buildAlwaysScrollableFill(
        Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.error_outline,
                size: AppIconSize.emptyState,
                color: Theme.of(
                  context,
                ).colorScheme.onSurface.withValues(alpha: 0.35),
              ),
              const SizedBox(height: AppSpacing.base),
              Text(
                loc.error(controller.error.toString()),
                style: Theme.of(context).textTheme.titleMedium,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: AppSpacing.sm),
              AppElevatedButton(
                label: loc.retry,
                onPressed: () => controller.refreshData(context),
                isFullWidth: false,
                height: AppButton.heightSmall,
                padding: AppButton.paddingSmall,
              ),
            ],
          ),
        ),
      );
    }

    final beans = controller.filteredBeans;

    if (showNoBeans) {
      return _buildAlwaysScrollableFill(
        CoffeeBeansEmptyState.noBeans(
          onAddBeans: () => controller.navigateToNewBeans(context),
        ),
      );
    }
    if (beans.isEmpty) {
      return _buildAlwaysScrollableFill(
        CoffeeBeansEmptyState.noSearchResults(
          onClearFilters: () => controller.clearAllFilters(context),
        ),
      );
    }

    final eligibleForYou = shouldShowForYouOnMyBeans(
      hasBeans: beans.isNotEmpty,
      searchQuery: controller.viewState.searchQuery,
      hasActiveFilters: controller.hasActiveFilters,
      isEditMode: controller.viewState.isEditMode,
    );
    final recommendations = eligibleForYou
        ? _watchRecommendations(context)
        : null;
    final readyPicks =
        recommendations != null &&
            recommendations.state == RecommendationState.ready
        ? recommendations.items.take(_maxForYouPicks).toList(growable: false)
        : const <BeanRecommendation>[];
    if (recommendations != null) {
      _scheduleForYouVisibilityAnalytics(recommendations, readyPicks);
    }

    // Display content based on view mode:
    // Both list and grid views show the same compact horizontal card above the
    // user's own beans, padded to align flush with the cards underneath.
    return controller.viewState.viewMode == ViewMode.list
        ? CoffeeBeansListView(
            beans: beans,
            header: readyPicks.isNotEmpty
                ? ForYouBeanCard(
                    picks: readyPicks,
                    onTap: () => showForYouSheet(
                      context,
                      maxItems: _maxForYouPicks,
                      surface: 'my_beans',
                    ),
                  )
                : null,
            viewState: controller.viewState,
            scrollController: controller.scrollController,
            onDelete: (bean) => _handleDelete(context, controller, bean),
            onFavoriteToggle: (bean) =>
                _handleFavoriteToggle(context, controller, bean),
            onTap: (bean) =>
                controller.navigateToBeanDetail(context, bean.beansUuid),
            sortOption: controller.sortOptions.sortOption,
          )
        : CoffeeBeansGridView(
            beans: beans,
            header: readyPicks.isNotEmpty
                ? ForYouBeanCard(
                    picks: readyPicks,
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.base + AppSpacing.xs,
                    ),
                    onTap: () => showForYouSheet(
                      context,
                      maxItems: _maxForYouPicks,
                      surface: 'my_beans',
                    ),
                  )
                : null,
            viewState: controller.viewState,
            scrollController: controller.scrollController,
            onDelete: (bean) => _handleDelete(context, controller, bean),
            onFavoriteToggle: (bean) =>
                _handleFavoriteToggle(context, controller, bean),
            onTap: (bean) =>
                controller.navigateToBeanDetail(context, bean.beansUuid),
            sortOption: controller.sortOptions.sortOption,
          );
  }

  Widget _buildAlwaysScrollableFill(Widget child) {
    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [SliverFillRemaining(hasScrollBody: false, child: child)],
    );
  }

  Future<void> _forceRefresh(
    BuildContext context,
    CoffeeBeansController controller,
  ) async {
    await Future.wait([
      controller.forceRefresh(context),
      Future<void>.delayed(_minimumRefreshIndicatorDuration),
    ]);
  }

  Future<void> _handleDelete(
    BuildContext context,
    CoffeeBeansController controller,
    CoffeeBeansModel bean,
  ) async {
    final loc = AppLocalizations.of(context)!;
    // Captured before the awaits so the undo snackbar still shows if the
    // widget tree moves on while the delete is in flight.
    final messenger = ScaffoldMessenger.of(context);
    final coffeeBeansProvider = Provider.of<CoffeeBeansProvider>(
      context,
      listen: false,
    );
    await coffeeBeansProvider.deleteCoffeeBeans(bean.beansUuid);
    showUndoSnackBar(
      messenger,
      message: loc.beanDeleted,
      undoLabel: loc.undo,
      entity: UndoEntityType.bean,
      // Restoring notifies CoffeeBeansProvider, which the list controller
      // listens to — the bean reappears without a manual refresh.
      onUndo: () => coffeeBeansProvider.restoreCoffeeBeans(bean.beansUuid),
    );
    if (!context.mounted) return;
    await controller.refreshData(context);
  }

  Future<void> _handleFavoriteToggle(
    BuildContext context,
    CoffeeBeansController controller,
    CoffeeBeansModel bean,
  ) async {
    final coffeeBeansProvider = Provider.of<CoffeeBeansProvider>(
      context,
      listen: false,
    );
    await coffeeBeansProvider.toggleFavoriteStatus(
      bean.beansUuid,
      !bean.isFavorite,
    );
    if (!context.mounted) return;
    await controller.refreshData(context);
  }
}
