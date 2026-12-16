import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:auto_route/auto_route.dart';
import 'package:coffeico_plus/coffeico_plus.dart';
import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:coffee_timer/theme/design_tokens.dart';

import '../../app_router.gr.dart';
import '../../providers/coffee_beans_provider.dart';
import '../../services/haptics_service.dart';
import '../../providers/database_provider.dart';
import '../../models/coffee_beans_model.dart';
import '../../models/ui_state/coffee_beans_sort_options.dart';
import '../../utils/date_utils.dart' as app_date_utils;
import '../confirm_delete_dialog.dart';
import '../roaster_logo.dart';
import 'private_bean_photo.dart';
import '../delete_button.dart';

/// A stateless widget representing a coffee bean card in list view.
///
/// This widget displays coffee bean information in a horizontal card layout
/// with roaster logo, bean details, and action buttons. It follows the callback
/// pattern for all interactions and maintains the exact same UI/UX as the original.
class CoffeeBeanCard extends StatelessWidget {
  /// The coffee bean model to display
  final CoffeeBeansModel bean;

  /// Whether the card is in edit mode
  final bool isEditMode;

  /// Callback for delete action
  final VoidCallback onDelete;

  /// Callback for favorite toggle action
  final VoidCallback? onFavoriteToggle;

  /// Callback for navigation to detail screen
  final VoidCallback? onTap;

  /// Current sort option, used to contextually swap the subtitle line
  final SortOption sortOption;

  const CoffeeBeanCard({
    super.key,
    required this.bean,
    required this.isEditMode,
    required this.onDelete,
    this.onFavoriteToggle,
    this.onTap,
    this.sortOption = SortOption.dateAdded,
  });

  /// Side of the square photo/logo slot at the card's leading edge. Static
  /// so the stock card (plan 017 phase 5d) reuses the exact same size.
  static const double photoSlotSize = 80.0;

  String _metadataLine(AppLocalizations loc) {
    final base = sortOption == SortOption.roastDate && bean.roastDate != null
        ? '${loc.roastDate}: ${app_date_utils.DateUtils.formatMediumDate(bean.roastDate!)}'
        : bean.origin;
    final roast = bean.roastLevel?.trim();
    if (roast == null || roast.isEmpty) return base;
    return base.trim().isEmpty ? roast : '$base${loc.summarySeparator}$roast';
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final iconColor = colorScheme.onSurface.withAlpha((255 * 0.6).round());

    final coffeeBeansProvider = Provider.of<CoffeeBeansProvider>(
      context,
      listen: false,
    );
    final databaseProvider = Provider.of<DatabaseProvider>(
      context,
      listen: false,
    );
    final loc = AppLocalizations.of(context)!;

    return Semantics(
      identifier: 'coffeeBeanCard_${bean.beansUuid}',
      label: '${bean.name}, ${bean.roaster}, ${bean.origin}',
      child: GestureDetector(
        onTap:
            onTap ??
            () => context.router.push(
              CoffeeBeansDetailRoute(uuid: bean.beansUuid),
            ),
        child: Card(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          clipBehavior: Clip.antiAlias,
          margin: const EdgeInsets.symmetric(vertical: 8.0, horizontal: 16.0),
          child: Stack(
            children: [
              Padding(
                padding: const EdgeInsets.all(AppSpacing.sm),
                child: Row(
                  children: [
                    // ───────── LOGO / PHOTO SLOT ─────────
                    ClipRRect(
                      borderRadius: BorderRadius.circular(AppRadius.small),
                      child: Container(
                        height: photoSlotSize,
                        width: photoSlotSize,
                        decoration: BoxDecoration(
                          color: colorScheme.surfaceContainerHighest,
                        ),
                        child: bean.photoUrl != null
                            ? PrivateBeanPhoto(
                                reference: bean.photoUrl!,
                                beanId: bean.beansUuid,
                                height: photoSlotSize,
                                width: photoSlotSize,
                                fit: BoxFit.cover,
                                fallback: Icon(
                                  Coffeico.bag_with_bean,
                                  size: photoSlotSize,
                                  color: iconColor,
                                ),
                              )
                            : FutureBuilder<Map<String, String?>>(
                                future: databaseProvider
                                    .fetchCachedRoasterLogoUrls(bean.roaster),
                                builder: (context, snapshot) {
                                  if (snapshot.hasData) {
                                    final originalUrl =
                                        snapshot.data!['original'];
                                    final mirrorUrl = snapshot.data!['mirror'];
                                    if (originalUrl != null ||
                                        mirrorUrl != null) {
                                      return FittedBox(
                                        fit: BoxFit.contain,
                                        alignment: Alignment.centerLeft,
                                        child: RoasterLogo(
                                          originalUrl: originalUrl,
                                          mirrorUrl: mirrorUrl,
                                          height: photoSlotSize,
                                          borderRadius: 8.0,
                                          forceFit: BoxFit.contain,
                                        ),
                                      );
                                    }
                                  }
                                  return Icon(
                                    Coffeico.bag_with_bean,
                                    size: photoSlotSize,
                                    color: iconColor,
                                  );
                                },
                              ),
                      ),
                    ),
                    // ───────── TEXT SECTION ─────────
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            bean.name,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: Theme.of(context).colorScheme.onSurface,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            bean.roaster,
                            style: TextStyle(
                              fontSize: 14,
                              color: Theme.of(context).colorScheme.onSurface,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _metadataLine(loc),
                            style: TextStyle(
                              fontSize: 14,
                              color: Theme.of(context).colorScheme.outline,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    // ───────── ACTION BUTTONS ─────────
                    if (isEditMode)
                      DeleteButton(
                        onPressed: () async {
                          final confirmed = await showDialog<bool>(
                            context: context,
                            builder: (context) => ConfirmDeleteDialog(
                              title: loc.beanDeleteTitle,
                              content: loc.beanDeleteMessage,
                              confirmLabel: loc.delete,
                              cancelLabel: loc.cancel,
                            ),
                          );
                          if (confirmed == true) onDelete();
                        },
                      ),
                    IconButton(
                      icon: Icon(
                        bean.isFavorite
                            ? Icons.favorite
                            : Icons.favorite_border,
                        color: bean.isFavorite
                            ? (Theme.of(context).brightness == Brightness.light
                                  ? const Color(0xff8e2e2d)
                                  : const Color(0xffc66564))
                            : null,
                      ),
                      onPressed: () async {
                        if (!bean.isFavorite) {
                          AppHaptics.tap();
                        } else {
                          AppHaptics.tick();
                        }
                        if (onFavoriteToggle != null) {
                          onFavoriteToggle!();
                        } else {
                          await coffeeBeansProvider.toggleFavoriteStatus(
                            bean.beansUuid,
                            !bean.isFavorite,
                          );
                        }
                      },
                    ),
                  ],
                ),
              ),
              // Weight label in top-right corner if available
              if (bean.validatedPackageWeightGrams != null)
                Positioned(
                  top: 8,
                  right: 8,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: Theme.of(
                        context,
                      ).colorScheme.primary.withValues(alpha: 0.7),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      '${bean.validatedPackageWeightGrams!.toInt()}${loc.unitGramsShort}',
                      style: AppTextStyles.badge.copyWith(
                        color: Theme.of(context).colorScheme.onPrimary,
                      ),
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
