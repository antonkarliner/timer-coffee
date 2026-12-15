import 'package:cached_network_image/cached_network_image.dart';
import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:flutter/material.dart';

import '../../models/bean_recommendation_model.dart';
import '../../theme/design_tokens.dart';
import '../roaster_logo.dart';
import '../stock_bean_card.dart';
import 'coffee_bean_card.dart';

/// Compact horizontal teaser card rendered above the beans list or 2-column
/// grid (Option B).
///
/// Keeps the owned beans grid/list strictly for user bags while staying
/// visibly scannable at ~96 dp tall. Uses Timer.Coffee's plain monochrome
/// typography and `cardTheme` surface (no promotional corner pill or accent
/// banner) so the product photos and chevron carry the affordance cleanly.
class ForYouBeanCard extends StatelessWidget {
  const ForYouBeanCard({
    super.key,
    required this.picks,
    required this.onTap,
    this.padding = const EdgeInsets.fromLTRB(
      AppSpacing.xl,
      AppSpacing.sm,
      AppSpacing.xl,
      AppSpacing.base,
    ),
  });

  final List<BeanRecommendation> picks;
  final VoidCallback onTap;

  /// Outer inset so the card aligns flush with either [CoffeeBeanCard] in list
  /// view (`AppSpacing.xl`) or [CoffeeBeanGridCard] in grid view
  /// (`AppSpacing.base + AppSpacing.xs`).
  final EdgeInsetsGeometry padding;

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
      identifier: 'forYouBeanCard',
      label: '${l10n.forYouTeaserTitle}, ${first.beanName}, $metaLine',
      button: true,
      child: Padding(
        padding: padding,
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
                        Text(
                          l10n.forYouTeaserTitle,
                          style: AppTextStyles.itemTitle.copyWith(
                            color: colorScheme.onSurface,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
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
                        Text(
                          metaLine,
                          style: AppTextStyles.caption.copyWith(
                            color: colorScheme.outline,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  Icon(
                    Icons.chevron_right,
                    size: AppIconSize.medium,
                    color: colorScheme.outline,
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
          ? RecommendationThumbnail(item: picks[0])
          : count == 2
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: RecommendationThumbnail(item: picks[0])),
                const SizedBox(width: AppSpacing.xs),
                Expanded(child: RecommendationThumbnail(item: picks[1])),
              ],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  flex: 3,
                  child: RecommendationThumbnail(item: picks[0]),
                ),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  flex: 2,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: RecommendationThumbnail(item: picks[1])),
                      const SizedBox(height: AppSpacing.xs),
                      Expanded(child: RecommendationThumbnail(item: picks[2])),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}

class RecommendationThumbnail extends StatelessWidget {
  const RecommendationThumbnail({super.key, required this.item});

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
