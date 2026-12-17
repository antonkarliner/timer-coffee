import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_router.gr.dart';
import '../controllers/coffee_beans_controller.dart';
import '../database/database.dart';
import '../recap/scout.dart';
import '../utils/beans_explore_link.dart';
import '../providers/coffee_beans_provider.dart';
import '../models/coffee_beans_model.dart';
import '../models/ui_state/coffee_beans_view_state.dart';
import '../widgets/coffee_beans/index.dart';
import '../widgets/coffee_beans/beans_explore.dart';
import '../l10n/app_localizations.dart';
import '../theme/design_tokens.dart';
import '../widgets/base_buttons.dart';
import '../widgets/undo_snackbar.dart';

@RoutePage()
class CoffeeBeansScreen extends StatefulWidget {
  const CoffeeBeansScreen({super.key});

  @override
  State<CoffeeBeansScreen> createState() => _CoffeeBeansScreenState();
}

class _CoffeeBeansScreenState extends State<CoffeeBeansScreen>
    with SingleTickerProviderStateMixin {
  static const _minimumRefreshIndicatorDuration = Duration(milliseconds: 900);
  final _controller = CoffeeBeansController();
  late final TabController _tabs;
  bool _exploring = false;
  bool _visitedExplore = false;
  bool _beansVisible = false;

  bool get _inExplore => mounted && _exploring && _beansVisible;

  void _checkScout() {
    // Let Explore paint before presenting its one-time discovery.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_inExplore) discoverScout(context, () => _inExplore);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final link = context.watch<BeansExploreLink?>();
    final db = context.watch<AppDatabase?>();
    final tabs = TabsRouterScope.of(context, watch: true)?.controller;
    final visible = tabs == null || tabs.current.name == CoffeeBeansRoute.name;
    final entering = visible && !_beansVisible;
    _beansVisible = visible;
    if (!visible) return;
    final requested = db == null ? null : link?.take(db);
    if (requested != null && requested.index != _tabs.index) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _beansVisible && context.read<AppDatabase?>() == db) {
          _tabs.animateTo(requested.index);
        }
      });
    } else if ((entering || requested == BeansSection.explore) && _exploring) {
      _checkScout();
    }
  }

  void _selectSection() {
    final exploring = _tabs.index == BeansSection.explore.index;
    if (_exploring == exploring) return;
    if (exploring) _controller.searchFocusNode.unfocus();
    setState(() {
      _exploring = exploring;
      _visitedExplore |= exploring;
    });
    if (exploring) _checkScout();
  }

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: BeansSection.values.length, vsync: this)
      ..addListener(_selectSection);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _controller.initialize(context);
    });
  }

  @override
  void dispose() {
    _tabs.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context)!;

    return ChangeNotifierProvider.value(
      value: _controller,
      child: Material(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.base),
              child: TabBar(
                controller: _tabs,
                labelStyle: AppTextStyles.itemTitle,
                unselectedLabelStyle: AppTextStyles.fieldLabel,
                indicatorSize: TabBarIndicatorSize.tab,
                tabs: [
                  Tab(text: loc.myBeans),
                  Tab(text: loc.explore),
                ],
              ),
            ),
            // Home already uses horizontal gestures between Brew, Beans and More.
            // Keep the inventory mounted, and only load Explore after a tap.
            Expanded(
              child: IndexedStack(
                index: _tabs.index,
                sizing: StackFit.expand,
                children: [
                  _buildInventory(loc),
                  if (_visitedExplore)
                    BeansExplore(
                      active: _inExplore,
                      onBagAdded: () {
                        _tabs.animateTo(BeansSection.inventory.index);
                        _controller.clearAllFilters(context);
                      },
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInventory(AppLocalizations loc) {
    return Consumer<CoffeeBeansController>(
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

    return controller.viewState.viewMode == ViewMode.list
        ? CoffeeBeansListView(
            beans: beans,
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
