// lib/screens/favorite_recipes_screen.dart

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/recipe_provider.dart';
import '../widgets/app_bar_title.dart';
import '../widgets/undo_snackbar.dart';
import '../widgets/smart_back_button.dart';
import 'package:auto_route/auto_route.dart';
import '../app_router.gr.dart';
import 'package:coffee_timer/l10n/app_localizations.dart';
import '../theme/design_tokens.dart';
import '../utils/icon_utils.dart';
import '../utils/app_logger.dart';
import '../widgets/base_buttons.dart';

@RoutePage()
class FavoriteRecipesScreen extends StatefulWidget {
  const FavoriteRecipesScreen({super.key});

  @override
  State<FavoriteRecipesScreen> createState() => _FavoriteRecipesScreenState();
}

class _FavoriteRecipesScreenState extends State<FavoriteRecipesScreen> {
  RecipeProvider? _provider;
  String? _languageCode;
  final _pendingRemovals = <String>{};
  late Stream<List<({String id, String name, String brewingMethodId})>>
  _recipes;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final provider = Provider.of<RecipeProvider>(context);
    final languageCode = Localizations.localeOf(context).languageCode;
    if (provider == _provider && languageCode == _languageCode) return;
    _provider = provider;
    _languageCode = languageCode;
    _recipes = provider.watchFavoriteRecipeRows(languageCode);
  }

  Future<void> _removeFavorite(String recipeId) async {
    final provider = _provider!;
    final messenger = ScaffoldMessenger.of(context);
    final loc = AppLocalizations.of(context)!;
    if (!_pendingRemovals.add(recipeId)) return;
    try {
      await provider.setFavorite(recipeId, false);
      if (!mounted || provider != _provider) return;
      showUndoSnackBar(
        messenger,
        message: loc.favoriteRecipeRemoved,
        undoLabel: loc.undo,
        onUndo: () async {
          if (mounted && provider != context.read<RecipeProvider>()) return;
          await provider.setFavorite(recipeId, true);
        },
      );
    } catch (error, stackTrace) {
      AppLogger.error(
        'Could not remove favorite recipe',
        errorObject: error,
        stackTrace: stackTrace,
      );
    } finally {
      _pendingRemovals.remove(recipeId);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: Semantics(
          identifier: 'favoriteRecipesBackButton',
          child: const SmartBackButton(),
        ),
        title: Semantics(
          identifier: 'favoriteRecipesTitle',
          child: AppBarTitle(
            text: AppLocalizations.of(context)!.favoriterecipes,
            icon: Icons.favorite,
          ),
        ),
      ),
      body: StreamBuilder(
        stream: _recipes,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return Semantics(
              identifier: 'favoriteRecipesLoadingIndicator',
              child: const Center(child: CircularProgressIndicator()),
            );
          } else if (snapshot.hasError) {
            return Semantics(
              identifier: 'favoriteRecipesError',
              child: Center(
                child: Text(
                  AppLocalizations.of(context)!.favoriteRecipesLoadFailed,
                ),
              ),
            );
          } else if ((snapshot.data ?? const []).isEmpty) {
            return Semantics(
              identifier: 'noFavoriteRecipesMessage',
              child: _buildEmptyState(context),
            );
          } else {
            final favoriteRecipes = snapshot.requireData;
            return Semantics(
              identifier: 'favoriteRecipesList',
              child: ListView.builder(
                itemCount: favoriteRecipes.length,
                itemBuilder: (BuildContext context, int index) {
                  final recipe = favoriteRecipes[index];
                  return Semantics(
                    key: ValueKey(recipe.id),
                    identifier: 'favoriteRecipeTile_$index',
                    child: ListTile(
                      leading: Semantics(
                        identifier:
                            'favoriteRecipeIcon_${recipe.brewingMethodId}',
                        child: getIconByBrewingMethod(recipe.brewingMethodId),
                      ),
                      title: Semantics(
                        identifier: 'favoriteRecipeName_${recipe.id}',
                        child: Text(recipe.name),
                      ),
                      onTap: () {
                        context.router.push(
                          RecipeDetailRoute(
                            brewingMethodId: recipe.brewingMethodId,
                            recipeId: recipe.id,
                          ),
                        );
                      },
                      trailing: Semantics(
                        identifier: 'favoriteRecipeButton_${recipe.id}',
                        child: IconButton(
                          tooltip: AppLocalizations.of(context)!.removeFavorite,
                          icon: const Icon(Icons.favorite),
                          color:
                              Theme.of(context).brightness == Brightness.light
                              ? const Color(0xff8e2e2d)
                              : const Color(0xffc66564),
                          onPressed: () => _removeFavorite(recipe.id),
                        ),
                      ),
                    ),
                  );
                },
              ),
            );
          }
        },
      ),
    );
  }

  /// Empty state shown when the user has no favorite recipes yet.
  ///
  /// Follows the app's standard empty-state layout (icon, title, supporting
  /// text, action) using theme-derived colors so it reads in both light and
  /// dark mode.
  Widget _buildEmptyState(BuildContext context) {
    final loc = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.favorite_border_rounded,
              size: AppIconSize.emptyState,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: AppSpacing.base),
            Text(
              loc.noFavoriteRecipesTitle,
              style: theme.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              loc.noFavoriteRecipesMessage,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: AppSpacing.lg),
            AppElevatedButton(
              label: loc.noFavoriteRecipesCta,
              // Mirrors SmartBackButton: pop back to the brewing methods
              // list, or land there directly when opened via a deep link.
              onPressed: () {
                if (context.router.canPop()) {
                  context.router.maybePop();
                } else {
                  context.router.replaceAll([const HomeRoute()]);
                }
              },
              isFullWidth: false,
              height: AppButton.heightMedium,
              padding: AppButton.paddingMedium,
            ),
          ],
        ),
      ),
    );
  }
}
