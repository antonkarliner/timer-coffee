import 'package:auto_size_text_plus/auto_size_text_plus.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:flutter/material.dart';

import '../../models/bean_recommendation_model.dart';
import '../../theme/design_tokens.dart';
import '../roaster_logo.dart';
import '../stock_bean_card.dart';
import 'coffee_bean_card.dart';

/// Native 2-column grid tile for My Beans (slot #0 of [CoffeeBeansGridView]).
///
/// Matches [CoffeeBeanGridCard]'s geometry and `cardTheme` surface so it sits
/// natively beside owned bags while distinguishing itself with a warm
/// `colorScheme.secondary` "For you" pill, a trailing chevron, and a 1–3 bag
/// photo collage.
class ForYouBeanGridTile extends StatelessWidget {
  const ForYouBeanGridTile({
    super.key,
    required this.picks,
    required this.onTap,
  });

  final List<BeanRecommendation> picks;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    if (picks.isEmpty) return const SizedBox.shrink();

    final l10n = AppLocalizations.of(context)!;
    final colorScheme = Theme.of(context).colorScheme;
    final first = picks.first;
    final metaLine = picks.length > 1
        ? l10n.forYouMoreInStock(picks.length - 1)
        : first.roasterName;

    return Semantics(
      identifier: 'forYouBeanGridTile',
      label: '${l10n.forYouTitle}, ${l10n.forYouTeaserTitle}, ${first.beanName}',
      button: true,
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Matches CoffeeBeanGridCard's 40 dp header row.
              SizedBox(
                height: 40,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Flexible(child: _ForYouPill()),
                      const SizedBox(width: AppSpacing.xs),
                      Icon(
                        Icons.chevron_right,
                        size: AppIconSize.small,
                        color: colorScheme.outline,
                      ),
                    ],
                  ),
                ),
              ),

              // Matches CoffeeBeanGridCard's flex: 3 photo area.
              Expanded(
                flex: 3,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm,
                  ),
                  child: _ForYouPhotoCollage(picks: picks),
                ),
              ),

              // Matches CoffeeBeanGridCard's flex: 2 text area.
              Expanded(
                flex: 2,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(height: AppSpacing.xs),
                      Flexible(
                        child: AutoSizeText(
                          l10n.forYouTeaserTitle,
                          style: AppTextStyles.itemTitle.copyWith(
                            color: colorScheme.onSurface,
                          ),
                          maxLines: 2,
                          minFontSize: 10,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Flexible(
                        child: Text(
                          first.beanName,
                          style: AppTextStyles.body.copyWith(
                            color: colorScheme.onSurface,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Flexible(
                        child: Text(
                          metaLine,
                          style: AppTextStyles.caption.copyWith(
                            color: colorScheme.secondary,
                            fontWeight: FontWeight.w600,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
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

/// Matching horizontal teaser card for My Beans when viewed in list mode.
///
/// Mirrors [CoffeeBeanCard]'s 80×80 leading slot and aligns flush with the
/// horizontal inset (`AppSpacing.xl` = 32 dp) of the owned bean cards below it.
class ForYouBeanListCard extends StatelessWidget {
  const ForYouBeanListCard({
    super.key,
    required this.picks,
    required this.onTap,
  });

  final List<BeanRecommendation> picks;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    if (picks.isEmpty) return const SizedBox.shrink();

    final l10n = AppLocalizations.of(context)!;
    final colorScheme = Theme.of(context).colorScheme;
    final first = picks.first;
    final metaLine = picks.length > 1
        ? l10n.forYouMoreInStock(picks.length - 1)
        : first.roasterName;

    return Semantics(
      identifier: 'forYouBeanListCard',
      label: '${l10n.forYouTitle}, ${l10n.forYouTeaserTitle}, ${first.beanName}',
      button: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.xl,
          AppSpacing.sm,
          AppSpacing.xl,
          AppSpacing.base,
        ),
        child: Card(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.sm),
              child: Row(
                children: [
                  SizedBox(
                    width: CoffeeBeanCard.photoSlotSize,
                    height: CoffeeBeanCard.photoSlotSize,
                    child: _ForYouPhotoCollage(picks: picks),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(
                              flex: 3,
                              child: Text(
                                l10n.forYouTeaserTitle,
                                style: AppTextStyles.itemTitle.copyWith(
                                  color: colorScheme.onSurface,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: AppSpacing.sm),
                            const Flexible(
                              flex: 2,
                              child: _ForYouPill(),
                            ),
                          ],
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        Text(
                          first.beanName,
                          style: AppTextStyles.body.copyWith(
                            color: colorScheme.onSurface,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                metaLine,
                                style: AppTextStyles.caption.copyWith(
                                  color: colorScheme.secondary,
                                  fontWeight: FontWeight.w600,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            Icon(
                              Icons.chevron_right,
                              size: AppIconSize.small,
                              color: colorScheme.outline,
                            ),
                          ],
                        ),
                      ],
                    ),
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

class _ForYouPill extends StatelessWidget {
  const _ForYouPill();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.xs / 2,
      ),
      decoration: BoxDecoration(
        color: colorScheme.secondary,
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.auto_awesome,
            size: AppIconSize.small - AppSpacing.xs,
            color: colorScheme.onSecondary,
          ),
          const SizedBox(width: AppSpacing.xs),
          Flexible(
            child: Text(
              l10n.forYouTitle,
              style: AppTextStyles.badge.copyWith(
                color: colorScheme.onSecondary,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

/// Renders 1 pick as a single rounded photo, 2 picks as a 2-column split, or
/// 3+ picks as a 1-left + 2-stacked-right collage inside `AppRadius.small`.
class _ForYouPhotoCollage extends StatelessWidget {
  const _ForYouPhotoCollage({required this.picks});

  final List<BeanRecommendation> picks;

  @override
  Widget build(BuildContext context) {
    final count = picks.length;
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.small),
      child: count == 1
          ? _PickThumbnail(item: picks[0])
          : count == 2
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _PickThumbnail(item: picks[0])),
                const SizedBox(width: AppSpacing.xs),
                Expanded(child: _PickThumbnail(item: picks[1])),
              ],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(flex: 3, child: _PickThumbnail(item: picks[0])),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  flex: 2,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: _PickThumbnail(item: picks[1])),
                      const SizedBox(height: AppSpacing.xs),
                      Expanded(child: _PickThumbnail(item: picks[2])),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}

class _PickThumbnail extends StatelessWidget {
  const _PickThumbnail({required this.item});

  final BeanRecommendation item;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final hasLogo =
        item.roasterLogoUrl != null || item.roasterLogoMirrorUrl != null;

    if (StockBeanCard.hasHttpImageUrl(item.imageUrl)) {
      return CachedNetworkImage(
        imageUrl: item.imageUrl!,
        fit: BoxFit.cover,
        placeholder: (context, url) =>
            ColoredBox(color: colorScheme.surfaceContainerHighest),
        errorWidget: (context, url, error) =>
            hasLogo ? _logo(colorScheme) : _placeholder(colorScheme),
      );
    }
    return hasLogo ? _logo(colorScheme) : _placeholder(colorScheme);
  }

  Widget _logo(ColorScheme colorScheme) => ColoredBox(
    color: colorScheme.surfaceContainerHighest,
    child: Center(
      child: RoasterLogo(
        originalUrl: item.roasterLogoUrl,
        mirrorUrl: item.roasterLogoMirrorUrl,
        placeholderIcon: Icons.storefront_outlined,
        borderRadius: 0,
        forceFit: BoxFit.contain,
      ),
    ),
  );

  Widget _placeholder(ColorScheme colorScheme) => ColoredBox(
    color: colorScheme.surfaceContainerHighest,
    child: Center(
      child: Icon(
        Icons.storefront_outlined,
        size: AppIconSize.medium,
        color: colorScheme.onSurfaceVariant,
      ),
    ),
  );
}
