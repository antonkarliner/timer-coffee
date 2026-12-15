import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_router.gr.dart';
import '../models/bean_recommendation_model.dart';
import '../providers/recommendation_provider.dart';
import '../services/analytics_service.dart';
import '../theme/design_tokens.dart';
import 'base_buttons.dart';
import 'for_you_card.dart';
import 'hub_list_tile.dart';

/// Opens the modal bottom sheet listing all active "For you" bean suggestions,
/// the Taste Profile link, and the Turn off control.
Future<void> showForYouSheet(
  BuildContext context, {
  int maxItems = 3,
  String surface = 'for_you_card',
}) {
  final parentMessenger = ScaffoldMessenger.maybeOf(context);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => ForYouSheetContent(
      maxItems: maxItems,
      surface: surface,
      parentMessenger: parentMessenger,
    ),
  );
}

/// Body of the "For you" modal bottom sheet. Watches [RecommendationProvider]
/// so dismissals update live and dismissing the final pick closes the sheet.
class ForYouSheetContent extends StatefulWidget {
  const ForYouSheetContent({
    super.key,
    this.maxItems = 3,
    this.surface = 'for_you_card',
    this.parentMessenger,
    this.itemActions,
  });

  final int maxItems;
  final String surface;
  final ScaffoldMessengerState? parentMessenger;
  final Widget Function(BeanRecommendation)? itemActions;

  @override
  State<ForYouSheetContent> createState() => _ForYouSheetContentState();
}

class _ForYouSheetContentState extends State<ForYouSheetContent> {
  bool _openedTracked = false;
  bool _closingEmpty = false;

  void _trackOpenedOnce(List<BeanRecommendation> available) {
    if (_openedTracked || available.isEmpty) return;
    _openedTracked = true;
    final modes =
        available.map((item) => item.mode ?? 'unknown').toSet().toList()
          ..sort();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      AnalyticsService.maybeInstance?.track(
        'for_you_sheet_opened',
        properties: {
          'count': available.length,
          'modes': modes.join(','),
          'surface': widget.surface,
        },
      );
    });
  }

  void _scheduleCloseIfEmpty() {
    if (_closingEmpty) return;
    _closingEmpty = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Navigator.of(context).maybePop();
    });
  }

  void _turnOff() {
    final navigator = Navigator.of(context);
    hideForYouRecommendations(
      context,
      source: 'sheet',
      messenger: widget.parentMessenger,
    );
    _closingEmpty = true;
    navigator.pop();
  }

  Future<void> _openTasteProfile() async {
    final router = context.router;
    final provider = context.read<RecommendationProvider>();
    final localeTag = Localizations.localeOf(context).toLanguageTag();
    Navigator.of(context).pop();
    await router.push(const TasteProfileRoute());
    unawaited(provider.ensureLoaded(localeTag));
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<RecommendationProvider>();
    final available = provider.state == RecommendationState.ready
        ? provider.items.take(widget.maxItems).toList(growable: false)
        : const <BeanRecommendation>[];

    if (available.isEmpty) {
      _scheduleCloseIfEmpty();
      return const SizedBox.shrink();
    }

    _trackOpenedOnce(available);

    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context)!;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.85;

    return Semantics(
      identifier: 'forYouSheet',
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(
                  AppSpacing.base,
                  0,
                  AppSpacing.sm,
                  AppSpacing.sm,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(l10n.forYouTitle, style: AppTextStyles.title),
                          const SizedBox(height: AppSpacing.xs),
                          Text(
                            l10n.forYouSubtitle,
                            style: AppTextStyles.caption.copyWith(
                              color: theme.colorScheme.outline,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Semantics(
                      identifier: 'forYouSheetTurnOff',
                      child: AppTextButton(
                        label: l10n.forYouTurnOff,
                        onPressed: _turnOff,
                        isFullWidth: false,
                        height: AppButton.heightSmall,
                        padding: AppButton.paddingSmall,
                        foregroundColor: theme.colorScheme.outline,
                      ),
                    ),
                  ],
                ),
              ),
              Divider(
                height: 1,
                thickness: AppStroke.border,
                color: theme.colorScheme.outlineVariant,
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(
                    top: AppSpacing.base,
                    bottom: AppSpacing.base,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.base,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final (index, item) in available.indexed) ...[
                              if (index > 0)
                                const SizedBox(height: AppSpacing.sm),
                              Semantics(
                                identifier: 'forYouItem_$index',
                                child: ForYouPickRow(
                                  item: item,
                                  index: index,
                                  surface: widget.surface,
                                ),
                              ),
                              if (widget.itemActions != null)
                                widget.itemActions!(item),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      HubListTile(
                        identifier: 'forYouTasteProfile',
                        label: l10n.tasteProfileTitle,
                        icon: Icons.tune,
                        title: l10n.tasteProfileTitle,
                        subtitle: l10n.tasteProfileEntrySubtitle,
                        onTap: () => unawaited(_openTasteProfile()),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
