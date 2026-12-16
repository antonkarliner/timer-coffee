import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app_router.gr.dart';
import '../../controllers/coffee_beans_controller.dart';
import '../../l10n/app_localizations.dart';
import '../../models/bean_recommendation_model.dart';
import '../../providers/recommendation_provider.dart';
import '../../providers/roasters_provider.dart';
import '../../services/analytics_service.dart';
import '../../services/feature_flags/feature_flags_repository.dart';
import '../../theme/design_tokens.dart';
import '../../utils/country_names.dart';
import '../../utils/explore_roasters.dart';
import '../../utils/stock_attribute_labels.dart';
import '../base_buttons.dart';
import '../for_you_card.dart';
import '../for_you_sheet.dart';
import '../roasters/roaster_tile.dart';
import 'for_you_bean_tile.dart';

class BeansExplore extends StatefulWidget {
  const BeansExplore({
    super.key,
    required this.active,
    required this.onBagAdded,
  });
  final bool active;
  final VoidCallback onBagAdded;

  @override
  State<BeansExplore> createState() => _BeansExploreState();
}

class _BeansExploreState extends State<BeansExplore> {
  ExploreRoasters? _directory;
  int? _day;
  String? _locale;
  bool _enabled = false;
  bool _shown = false;
  bool _loading = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final enabled =
        const bool.fromEnvironment('FOR_YOU_DEBUG') ||
        (context.watch<Map<String, bool>?>()?[FeatureFlagKeys
                .beanRecommendations] ??
            false);
    final locale = Localizations.localeOf(context).toLanguageTag();
    if (_enabled != enabled || _locale != locale) {
      _enabled = enabled;
      _locale = locale;
      _scheduleLoad();
    }
  }

  @override
  void didUpdateWidget(BeansExplore oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.active && widget.active) _scheduleLoad();
  }

  void _scheduleLoad() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.active) unawaited(_load());
    });
  }

  Future<void> _load({bool refresh = false}) async {
    final day =
        DateTime.now().millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;
    final recommendations = context.read<RecommendationProvider?>();
    if (_enabled && recommendations != null) {
      unawaited(recommendations.ensureLoaded(_locale!));
    }
    if (_loading || (!refresh && day == _day)) return;
    _loading = true;
    try {
      final result = await context.read<RoastersProvider>().loadExplore(day);
      if (!mounted) return;
      if (result.candidates.isEmpty && _directory != null) return;
      if (result.candidates.isNotEmpty) _day = day;
      setState(() => _directory = result);
    } catch (_) {
      if (mounted && _directory == null) {
        setState(() => _directory = const ExploreRoasters(candidates: []));
      }
    } finally {
      _loading = false;
    }
  }

  Future<void> _add(BeanRecommendation item) async {
    final locale = Localizations.localeOf(context);
    final origin = item.originCountryCodes
        .map((code) => localizedCountryName(code, locale))
        .whereType<String>()
        .join(', ');
    final result = await context.router.push(
      NewBeansRoute(
        initialName: item.beanName,
        initialRoaster: item.roasterName,
        initialOrigin: origin,
      ),
    );
    if (mounted && result is String) widget.onBagAdded();
  }

  Future<void> _bookmark(BeanRecommendation item) async {
    final ok = await context.read<RecommendationProvider>().toggleSavedCoffee(
      item,
    );
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppLocalizations.of(context)!.savedCoffeeError)),
      );
    }
  }

  Future<void> _sheet({
    BeanRecommendation? item,
    int index = 0,
    bool saved = false,
  }) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final selected = await showModalBottomSheet<BeanRecommendation>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (sheet) {
        final loc = AppLocalizations.of(sheet)!;
        final provider = sheet.watch<RecommendationProvider>();
        final bookmarks = provider.savedCoffees;
        Widget actions(BeanRecommendation coffee) => Row(
          children: [
            Expanded(
              child: AppTextButton(
                label: loc.addBeans,
                icon: Icons.add,
                onPressed: () => Navigator.pop(sheet, coffee),
              ),
            ),
            _saveButton(loc, coffee, bookmarks),
          ],
        );
        if (!saved && item == null) {
          return ForYouSheetContent(
            maxItems: provider.items.length,
            surface: 'my_beans',
            parentMessenger: messenger,
            itemActions: actions,
          );
        }
        final entries = saved
            ? bookmarks
            : provider.items.where((b) => b.stockId == item?.stockId).toList();
        if (!saved && entries.isEmpty) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (sheet.mounted && ModalRoute.of(sheet)?.isCurrent == true) {
              Navigator.pop(sheet);
            }
          });
          return const SizedBox.shrink();
        }
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(AppSpacing.base),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (saved) Text(loc.savedCoffees, style: AppTextStyles.title),
                if (saved && entries.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(AppSpacing.lg),
                    child: Text(loc.noSavedCoffees),
                  ),
                for (final b in entries) ...[
                  if (saved)
                    ListTile(
                      title: Text(b.beanName, style: AppTextStyles.itemTitle),
                      subtitle: Text(
                        b.roasterName,
                        style: AppTextStyles.caption,
                      ),
                      trailing: b.roasterSlug == null
                          ? null
                          : const Icon(Icons.chevron_right),
                      onTap: b.roasterSlug == null
                          ? null
                          : () => context.router.push(
                              RoasterProfileRoute(
                                slug: b.roasterSlug!,
                                highlightStockId: b.stockId,
                              ),
                            ),
                    )
                  else
                    ForYouPickRow(item: b, index: index, surface: 'my_beans'),
                  actions(b),
                ],
              ],
            ),
          ),
        );
      },
    );
    if (selected != null && mounted) await _add(selected);
  }

  Widget _saveButton(
    AppLocalizations loc,
    BeanRecommendation item,
    List<BeanRecommendation> bookmarks,
  ) {
    final saved = bookmarks.any((b) => b.stockId == item.stockId);
    return IconButton(
      tooltip: saved ? loc.removeSavedCoffee : loc.saveCoffee,
      icon: Icon(saved ? Icons.bookmark : Icons.bookmark_border),
      onPressed: () => _bookmark(item),
    );
  }

  Widget _header(String title, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsetsDirectional.only(
        start: AppSpacing.base,
        end: AppSpacing.xs,
      ),
      child: Row(
        children: [
          Expanded(child: Text(title, style: AppTextStyles.title)),
          Flexible(
            fit: FlexFit.loose,
            child: Align(
              alignment: AlignmentDirectional.centerEnd,
              child: AppTextButton(
                label: AppLocalizations.of(context)!.beansSeeAll,
                isFullWidth: false,
                padding: AppButton.paddingSmall,
                onPressed: onTap,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context)!;
    final provider = context.watch<RecommendationProvider?>();
    final inventory = context.select<CoffeeBeansController, Set<String>>(
      (c) => c.inventoryRoasters,
    );
    final picks = _enabled && provider?.state == RecommendationState.ready
        ? provider!.items.take(3).toList()
        : const <BeanRecommendation>[];
    final saved = provider?.savedCoffees ?? const <BeanRecommendation>[];
    final profiles = (_directory ?? const ExploreRoasters(candidates: []))
        .select(inventory, picks);
    if (!_shown && widget.active && picks.isNotEmpty) {
      _shown = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !widget.active) return;
        AnalyticsService.maybeInstance?.track(
          'for_you_shown',
          properties: {
            'count': picks.length,
            'available': picks.length,
            'surface': 'my_beans',
            'modes':
                (picks.map((p) => p.mode ?? 'unknown').toSet().toList()..sort())
                    .join(','),
          },
        );
      });
    }
    return RefreshIndicator(
      onRefresh: () => _load(refresh: true),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(
          top: AppSpacing.sm,
          bottom: AppSpacing.xxl,
        ),
        children: [
          if (picks.isNotEmpty) ...[
            _header(loc.forYouTeaserTitle, () => _sheet()),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.base - AppSpacing.xs,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final (index, item) in picks.indexed)
                    SizedBox(
                      width: (MediaQuery.sizeOf(context).width * .44)
                          .clamp(152.0, 224.0)
                          .toDouble(),
                      child: Card(
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () => _sheet(item: item, index: index),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Stack(
                                children: [
                                  AspectRatio(
                                    aspectRatio: 1,
                                    child: RecommendationThumbnail(item: item),
                                  ),
                                  PositionedDirectional(
                                    top: AppSpacing.xs,
                                    end: AppSpacing.xs,
                                    child: Material(
                                      color: Theme.of(
                                        context,
                                      ).colorScheme.surface,
                                      shape: const CircleBorder(),
                                      child: _saveButton(loc, item, saved),
                                    ),
                                  ),
                                ],
                              ),
                              Padding(
                                padding: const EdgeInsets.all(AppSpacing.sm),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      item.beanName,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTextStyles.itemTitle,
                                    ),
                                    Text(
                                      item.roasterName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTextStyles.body,
                                    ),
                                    Text(
                                      item.flavorFamilies
                                          .map((f) => stockFlavorLabel(loc, f))
                                          .whereType<String>()
                                          .take(2)
                                          .join(loc.summarySeparator),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTextStyles.caption,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.base),
          ],
          _header(
            loc.roastersCatalogTitle,
            () => context.router.push(const RoastersRoute()),
          ),
          if (_directory == null)
            const LinearProgressIndicator()
          else if (profiles.isEmpty)
            AppTextButton(
              label: loc.hubRoastersSubtitle,
              icon: Icons.storefront_outlined,
              onPressed: () => context.router.push(const RoastersRoute()),
            ),
          for (final profile in profiles)
            RoasterTile(
              roaster: profile,
              onTap: () =>
                  context.router.push(RoasterProfileRoute(slug: profile.slug)),
            ),
          const SizedBox(height: AppSpacing.base),
          if (provider != null)
            Wrap(
              alignment: WrapAlignment.spaceEvenly,
              children: [
                if (saved.isNotEmpty || picks.isNotEmpty)
                  AppTextButton(
                    label: loc.savedCoffees,
                    icon: Icons.bookmark_outline,
                    isFullWidth: false,
                    padding: AppButton.paddingSmall,
                    onPressed: () => _sheet(saved: true),
                  ),
                if (_enabled && provider.preferenceKnown && !provider.optedOut)
                  AppTextButton(
                    label: loc.tasteProfileTitle,
                    icon: Icons.tune,
                    isFullWidth: false,
                    padding: AppButton.paddingSmall,
                    onPressed: () async {
                      await context.router.push(const TasteProfileRoute());
                      if (mounted) await provider.ensureLoaded(_locale!);
                    },
                  ),
              ],
            ),
        ],
      ),
    );
  }
}
