import '../database/database.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:provider/provider.dart';
import 'package:auto_route/auto_route.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// Models and Controllers
import '../models/recipe_model.dart';
import '../controllers/recipe_detail_controller.dart';

// Services
import '../services/recipe_import_sharing_service.dart';
import '../services/recipe_publication.dart';
import '../widgets/base_buttons.dart';
import '../widgets/recipe_detail/import_update_dialogs.dart';
import '../services/recipe_loading_service.dart';
import '../services/recipe_navigation_service.dart';
import '../services/bean_selection_service.dart';
import '../services/analytics_service.dart';

// Providers
import '../providers/recipe_provider.dart';
import '../providers/user_recipe_provider.dart';
import '../providers/user_stat_provider.dart';

// Widgets
import '../widgets/recipe_detail/loading_error_states.dart';
import '../widgets/recipe_detail/recipe_detail_app_bar.dart';
import '../widgets/recipe_detail/recipe_content_builder.dart';
import '../widgets/recipe_detail/floating_nav_button.dart';
import '../widgets/add_coffee_beans_widget.dart';
import '../widgets/brew_later_link.dart';
import '../widgets/brewing/bottom_action_row.dart';

// Screens
import '../screens/preparation_screen.dart';

// Utils and Localization
import 'package:coffee_timer/l10n/app_localizations.dart';
import '../webhelper/web_helper.dart' as web;
import '../utils/app_logger.dart'; // Import AppLogger
import '../theme/design_tokens.dart';

enum GrindSizeOverrideAction { keep, set, clear }

/// What tapping Next does to the recipe's saved grind override. The field
/// starts as `customGrindSize ?? grindSize`, and `grindSize` is the default
/// in the current app language, so saving an untouched field would freeze
/// that language's text as a personal override. Only a real edit is saved;
/// a field back at the default (or empty) removes the override. A grind
/// taken from the attached bean never touches it (bean > override >
/// default).
@visibleForTesting
({GrindSizeOverrideAction action, String? value}) decideGrindSizeOverride({
  required String fieldText,
  required bool grindSizeFromBean,
  required String defaultGrindSize,
  required String? currentOverride,
}) {
  if (grindSizeFromBean) {
    return (action: GrindSizeOverrideAction.keep, value: null);
  }

  final text = fieldText.trim();
  if (text.isEmpty || text == defaultGrindSize.trim()) {
    return (
      action: currentOverride == null
          ? GrindSizeOverrideAction.keep
          : GrindSizeOverrideAction.clear,
      value: null,
    );
  }
  if (text == currentOverride?.trim()) {
    return (action: GrindSizeOverrideAction.keep, value: null);
  }
  return (action: GrindSizeOverrideAction.set, value: text);
}

@visibleForTesting
RecipeModel buildRuntimeRecipeForBrew({
  required RecipeModel recipe,
  required String id,
  required double coffeeAmount,
  required double waterAmount,
  required String grindSize,
  required double? waterTemperature,
  required int? sweetnessSliderPosition,
  required int? strengthSliderPosition,
  required int? coffeeChroniclerSliderPosition,
}) {
  return recipe.copyWith(
    id: id,
    coffeeAmount: coffeeAmount,
    waterAmount: waterAmount,
    grindSize: grindSize,
    waterTemp: waterTemperature ?? recipe.waterTemp,
    sweetnessSliderPosition: sweetnessSliderPosition,
    strengthSliderPosition: strengthSliderPosition,
    coffeeChroniclerSliderPosition: coffeeChroniclerSliderPosition,
  );
}

@RoutePage(name: 'RecipeDetailRoute')
class RecipeDetailScreen extends StatelessWidget {
  final String brewingMethodId;
  final String
  recipeId; // This is the ID passed in the route (could be usr-...)
  final double? prefillCoffeeAmount;
  final double? prefillWaterAmount;
  final String? prefillGrindSize;
  final double? prefillWaterTemp;
  final String? prefillCoffeeBeansUuid;
  final int? prefillSweetnessSliderPosition;
  final int? prefillStrengthSliderPosition;
  final String? discoverySource;

  /// Non-path route arg: when true, the app bar's favorite heart gets a
  /// highlight treatment (halo + pulse) until first tapped. Set by the
  /// journey card's "favorite a recipe" tile.
  final bool highlightFavorite;

  const RecipeDetailScreen({
    super.key,
    @PathParam('brewingMethodId') required this.brewingMethodId,
    @PathParam('recipeId') required this.recipeId,
    this.prefillCoffeeAmount,
    this.prefillWaterAmount,
    this.prefillGrindSize,
    this.prefillWaterTemp,
    this.prefillCoffeeBeansUuid,
    this.prefillSweetnessSliderPosition,
    this.prefillStrengthSliderPosition,
    this.discoverySource,
    this.highlightFavorite = false,
  });

  @override
  Widget build(BuildContext context) {
    // Pass the potentially prefixed ID to the stateful widget
    return RecipeDetailBase(
      brewingMethodId: brewingMethodId,
      initialRecipeId: recipeId,
      prefillCoffeeAmount: prefillCoffeeAmount,
      prefillWaterAmount: prefillWaterAmount,
      prefillGrindSize: prefillGrindSize,
      prefillWaterTemp: prefillWaterTemp,
      prefillCoffeeBeansUuid: prefillCoffeeBeansUuid,
      prefillSweetnessSliderPosition: prefillSweetnessSliderPosition,
      prefillStrengthSliderPosition: prefillStrengthSliderPosition,
      discoverySource: discoverySource,
      highlightFavorite: highlightFavorite,
    );
  }
}

// The base widget that contains the actual implementation
class RecipeDetailBase extends StatefulWidget {
  final String? brewingMethodId;
  final String initialRecipeId; // The ID passed from the route
  final double? prefillCoffeeAmount;
  final double? prefillWaterAmount;
  final String? prefillGrindSize;
  final double? prefillWaterTemp;
  final String? prefillCoffeeBeansUuid;
  final int? prefillSweetnessSliderPosition;
  final int? prefillStrengthSliderPosition;
  final String? discoverySource;
  final bool highlightFavorite;

  const RecipeDetailBase({
    super.key,
    this.brewingMethodId,
    required this.initialRecipeId,
    this.prefillCoffeeAmount,
    this.prefillWaterAmount,
    this.prefillGrindSize,
    this.prefillWaterTemp,
    this.prefillCoffeeBeansUuid,
    this.prefillSweetnessSliderPosition,
    this.prefillStrengthSliderPosition,
    this.discoverySource,
    this.highlightFavorite = false,
  });

  @override
  State<RecipeDetailBase> createState() => _RecipeDetailBaseState();
}

class _RecipeDetailBaseState extends State<RecipeDetailBase> {
  final RecipeDetailController _controller = RecipeDetailController();

  // Core state variables
  RecipeModel? _updatedRecipe;
  // Grind size of the currently attached bean (if any). Highest priority when
  // resolving the displayed grind size (bean > manual override > recipe default).
  String? _selectedBeanGrindSize;
  int _grindSuggestionRequest = 0;
  bool _brewAgainApplied = false;
  String _brewingMethodName = "";
  String?
  _effectiveRecipeId; // The ID used to load the recipe (might change after import)

  // Loading and error state
  bool _isLoading = true;
  bool _importCheckComplete = false;
  String? _errorMessage;
  bool _isPreviewing = false;
  bool _isImporting = false;
  bool _isSharing = false; // Flag to prevent double taps on share

  // Authentication state change handling
  StreamSubscription<AuthState>? _authStateSubscription;

  @override
  void initState() {
    super.initState();
    _effectiveRecipeId = widget.initialRecipeId; // Start with the initial ID

    // Set up authentication state change listener
    _authStateSubscription = Supabase.instance.client.auth.onAuthStateChange
        .listen((AuthState data) {
          if (mounted) {
            _handleAuthenticationChange(data);
          }
        });

    // Use WidgetsBinding to ensure context is available for AppLocalizations
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        setState(() {
          _brewingMethodName =
              AppLocalizations.of(context)?.unknownBrewingMethod ??
              "Unknown Brewing Method";
        });
        _loadInitialRecipeAndBean();
      }
    });
  }

  @override
  void didUpdateWidget(covariant RecipeDetailBase oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialRecipeId != widget.initialRecipeId) {
      setState(() {
        _effectiveRecipeId = widget.initialRecipeId;
        _isLoading = true;
        _importCheckComplete = false;
        _errorMessage = null;
        _updatedRecipe = null;
        _isPreviewing = false;
        _brewAgainApplied = false;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _loadInitialRecipeAndBean();
        }
      });
    }
  }

  @override
  void dispose() {
    _authStateSubscription?.cancel();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _loadInitialRecipeAndBean() async {
    await _performInitialRecipeCheck();
    if (!mounted) return;
    if (!_isPreviewing && _updatedRecipe != null) {
      try {
        await _loadBeanAndPrefill();
      } catch (_) {
        if (!mounted) return;
        _errorMessage = AppLocalizations.of(context)!.recipeLoadErrorGeneric;
      }
    }
    if (!mounted) return;
    // Keep Next unavailable until both the bag and brew values are resolved.
    setState(() {
      _isLoading = false;
      _importCheckComplete = true;
    });
  }

  Future<void> _loadBeanAndPrefill() async {
    final sourceBeanUuid = widget.prefillCoffeeBeansUuid?.trim();
    final hasSourceBean = sourceBeanUuid != null && sourceBeanUuid.isNotEmpty;
    final hasPrefill =
        hasSourceBean ||
        widget.prefillSweetnessSliderPosition != null ||
        widget.prefillStrengthSliderPosition != null ||
        widget.prefillCoffeeAmount != null ||
        widget.prefillWaterAmount != null ||
        widget.prefillGrindSize != null ||
        widget.prefillWaterTemp != null;
    await _loadSelectedBean(
      sourceUuid: hasSourceBean ? sourceBeanUuid : null,
      clearMissing: !hasPrefill,
    );
    if (!mounted ||
        _updatedRecipe == null ||
        !hasPrefill ||
        _brewAgainApplied) {
      return;
    }

    _controller.applyBrewAgainPrefill(
      recipeId: _effectiveRecipeId,
      sweetnessPosition: widget.prefillSweetnessSliderPosition,
      strengthPosition: widget.prefillStrengthSliderPosition,
      coffeeAmount: widget.prefillCoffeeAmount,
      waterAmount: widget.prefillWaterAmount,
      grindSize: widget.prefillGrindSize,
      waterTemp: widget.prefillWaterTemp,
    );
    _brewAgainApplied = true;
  }

  /// Performs the initial recipe check using RecipeImportSharingService
  Future<void> _performInitialRecipeCheck() async {
    if (!mounted) return;

    setState(() {
      _isLoading = true;
      _importCheckComplete = false;
      _errorMessage = null;
    });

    final result = await RecipeImportSharingService.performInitialRecipeCheck(
      context: context,
      potentialImportId: widget.initialRecipeId,
    );

    if (!mounted) return;

    final preview = result.preview;
    if (preview != null) {
      final provider = context.read<RecipeProvider>();
      final brewingMethodName = await provider.fetchBrewingMethodName(
        preview.brewingMethodId,
      );
      if (!mounted) return;
      RecipeLoadingService.initializeController(_controller, preview);
      setState(() {
        _updatedRecipe = preview;
        _brewingMethodName = brewingMethodName;
        _isPreviewing = true;
      });
    } else if (result.newRecipeId != null) {
      _effectiveRecipeId = result.newRecipeId;
      await _loadRecipeDetails(_effectiveRecipeId!);
    } else {
      setState(() => _errorMessage = result.errorMessage);
    }
  }

  Future<void> _confirmSharedRecipeImport() async {
    final recipe = _updatedRecipe;
    if (!_isPreviewing || _isImporting || recipe == null) return;
    setState(() => _isImporting = true);

    try {
      final confirmed = await ImportUpdateDialogs.showImportDialog(
        context,
        recipe.name,
      );
      if (!mounted || confirmed != true) return;
      final result = await RecipeImportSharingService.importSharedRecipe(
        context,
        recipe.id,
      );
      if (!mounted) return;

      final l10n = AppLocalizations.of(context)!;
      final newId = result.newRecipeId;
      if (newId == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(result.errorMessage ?? l10n.recipeImportFailedSave),
          ),
        );
        return;
      }

      setState(() {
        _isPreviewing = false;
        _effectiveRecipeId = newId;
      });
      await _loadRecipeDetails(newId);
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(l10n.recipeImportSuccess)));
    } finally {
      if (mounted) setState(() => _isImporting = false);
    }
  }

  /// Loads recipe details using RecipeLoadingService
  Future<void> _loadRecipeDetails(String recipeIdToLoad) async {
    if (!mounted) return;

    final result = await RecipeLoadingService.loadRecipeAndInitializeController(
      context,
      recipeIdToLoad,
      _controller,
    );

    if (!mounted) return;

    if (result.isSuccess && result.recipe != null) {
      setState(() {
        _brewingMethodName = result.brewingMethodName ?? _brewingMethodName;
        _updatedRecipe = result.recipe;
        _errorMessage = null;
      });
      // RecipeLoadingService just set the grind field to the recipe's base value
      // (customGrindSize ?? grindSize). Re-apply the bean's grind size on top if
      // a bean with one is attached, so the priority order is respected
      // regardless of whether recipe or bean finished loading first.
      _applyGrindSizePriority();
    } else {
      setState(() {
        _errorMessage = result.errorMessage;
        _updatedRecipe = null;
      });
    }
  }

  void _handleAuthenticationChange(AuthState authState) {
    final recipe = _updatedRecipe;
    if (_isPreviewing || recipe == null || !recipe.id.startsWith('usr-')) {
      return;
    }
    final owner = localRecipeOwner(
      context.read<AppDatabase?>(),
      authState.session?.user.id,
    );
    if (!canUseLocalRecipe(
      context.read<AppDatabase?>(),
      recipe.id,
      recipe.vendorId,
      owner,
    )) {
      setState(() {
        _updatedRecipe = null;
        _errorMessage = AppLocalizations.of(context)?.recipeNotFoundCloud;
      });
    }
  }

  /// Loads selected bean using BeanSelectionService
  Future<void> _loadSelectedBean({
    required String? sourceUuid,
    required bool clearMissing,
  }) async {
    if (!mounted) return;

    const service = BeanSelectionService();
    final result = await service.loadSelectedBean(
      context,
      sourceUuid: sourceUuid,
      clearMissing: clearMissing,
    );

    if (!mounted) return;

    _selectedBeanGrindSize = result.grindSize;
    if (result.uuid == null) {
      _selectedBeanGrindSize = null;
      _controller.clearBeanSelection();
    } else {
      _controller.setBeanSelection(
        uuid: result.uuid,
        name: result.name,
        originalUrl: result.originalLogoUrl,
        mirrorUrl: result.mirrorLogoUrl,
      );
    }
    _applyGrindSizePriority();
  }

  /// Resolves the grind size shown on the recipe screen using the priority:
  /// attached bean's grind size > recipe's saved manual override > recipe default.
  /// Safe to call after either the recipe or the bean finishes loading.
  void _applyGrindSizePriority() {
    final recipe = _updatedRecipe;
    if (recipe == null) {
      _controller.clearGrindSuggestion();
      return;
    }
    final beanGrind = _selectedBeanGrindSize?.trim();
    if (beanGrind != null && beanGrind.isNotEmpty) {
      _controller.applyBeanGrindSize(beanGrind);
    } else {
      _controller.resetGrindSizeToFallback(
        recipe.customGrindSize ?? recipe.grindSize,
      );
    }
    unawaited(_loadGrindSuggestion());
  }

  Future<void> _loadGrindSuggestion() async {
    final request = ++_grindSuggestionRequest;
    final beanUuid = _controller.selectedBeanUuid;
    final brewingMethodId = _updatedRecipe?.brewingMethodId;
    if (beanUuid == null || brewingMethodId == null) {
      _controller.clearGrindSuggestion();
      return;
    }

    final suggestion = await Provider.of<UserStatProvider>(
      context,
      listen: false,
    ).latestGrindSuggestionForBeanAndMethod(beanUuid, brewingMethodId);
    if (!mounted ||
        request != _grindSuggestionRequest ||
        beanUuid != _controller.selectedBeanUuid ||
        brewingMethodId != _updatedRecipe?.brewingMethodId) {
      return;
    }
    if (suggestion == null) {
      _controller.clearGrindSuggestion();
    } else {
      _controller.setGrindSuggestion(
        suggestion.grindSize,
        suggestion.tasteBalance,
      );
    }
  }

  /// Opens the add beans popup
  void _openAddBeansPopup(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (context) {
        return AddCoffeeBeansWidget(
          onSelect: (String selectedBeanUuid) async {
            await _updateSelectedBean(selectedBeanUuid);
            if (context.mounted) Navigator.of(context).pop();
          },
        );
      },
    );
  }

  /// Updates selected bean using BeanSelectionService
  Future<void> _updateSelectedBean(String? uuid) async {
    if (!mounted) return;

    const service = BeanSelectionService();
    if (uuid != null) {
      final result = await service.updateSelectedBean(context, uuid);
      if (!mounted) return;
      _selectedBeanGrindSize = result.grindSize;
      _controller.setBeanSelection(
        uuid: result.uuid,
        name: result.name,
        originalUrl: result.originalLogoUrl,
        mirrorUrl: result.mirrorLogoUrl,
      );
    } else {
      await service.clearSelectedBean(context);
      if (!mounted) return;
      _selectedBeanGrindSize = null;
      _controller.clearBeanSelection();
    }
    _applyGrindSizePriority();
  }

  /// Handles recipe sharing using RecipeImportSharingService
  void _onShare(BuildContext context) async {
    if (_isSharing) return; // Prevent double taps

    final String shareRecipeId = _effectiveRecipeId ?? widget.initialRecipeId;

    if (_updatedRecipe == null) {
      final l10n = AppLocalizations.of(context)!;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(l10n.recipeLoadErrorGeneric)));
      return;
    }

    if (!mounted) return;
    setState(() => _isSharing = true);

    final result = await RecipeImportSharingService.shareRecipe(
      context: context,
      recipe: _updatedRecipe!,
      shareRecipeId: shareRecipeId,
    );
    if (result.success) {
      AnalyticsService.instance.track(
        'recipe_shared',
        properties: {
          'recipe_id': shareRecipeId,
          'brewing_method_id': _updatedRecipe?.brewingMethodId,
        },
      );
      if (mounted && shareRecipeId.startsWith('usr-')) {
        await _loadRecipeDetails(shareRecipeId);
      }
    }

    if (mounted) {
      setState(() => _isSharing = false);
    }

    AppLogger.debug(
      'After sharing, recipe $shareRecipeId isPublic: ${_updatedRecipe?.isPublic}',
    );
  }

  /// Navigates to edit recipe using RecipeNavigationService
  void _navigateToEditRecipe(BuildContext context, RecipeModel recipe) async {
    await RecipeNavigationService.navigateToEditRecipe(
      context: context,
      recipe: recipe,
      effectiveRecipeId: _effectiveRecipeId ?? widget.initialRecipeId,
      onRecipeUpdated: () async {
        if (_effectiveRecipeId != null) {
          await _loadRecipeDetails(_effectiveRecipeId!);
        }
      },
    );
  }

  /// Navigates to copy recipe using RecipeNavigationService
  Future<void> _navigateToCopyRecipe(
    BuildContext context,
    RecipeModel recipeToCopy,
  ) async {
    await RecipeNavigationService.navigateToCopyRecipe(
      context: context,
      recipeToCopy: recipeToCopy,
    );
  }

  /// Handles unpublishing of a user recipe
  void _onUnpublish(BuildContext context) async {
    final recipe = _updatedRecipe;
    if (recipe == null) return;

    final l10n = AppLocalizations.of(context)!;
    final scaffoldMessenger = ScaffoldMessenger.of(context);

    try {
      final userRecipeProvider = Provider.of<UserRecipeProvider>(
        context,
        listen: false,
      );
      await userRecipeProvider.unpublishRecipe(_effectiveRecipeId ?? recipe.id);

      if (!context.mounted) return;
      scaffoldMessenger.showSnackBar(
        SnackBar(content: Text(l10n.recipeUnpublishSuccess)),
      );

      // Refresh the recipe data to reflect the privacy status change
      await _loadRecipeDetails(_effectiveRecipeId ?? recipe.id);
    } on PendingRecipeWithdrawal {
      if (context.mounted) {
        scaffoldMessenger.showSnackBar(
          SnackBar(content: Text(l10n.recipeUnpublishPending)),
        );
      }
    } catch (e) {
      if (context.mounted) {
        scaffoldMessenger.showSnackBar(
          SnackBar(content: Text(l10n.recipeUnpublishError(e.toString()))),
        );
      }
    }
  }

  /// Saves custom amounts and navigates to preparation screen
  Future<void> _saveCustomAmountsAndNavigate(
    BuildContext context,
    RecipeModel recipe,
  ) async {
    // Use _effectiveRecipeId when saving
    final String idToSave = _effectiveRecipeId ?? widget.initialRecipeId;

    // Ensure context is valid before accessing Providers
    if (!context.mounted) return;

    final recipeProvider = Provider.of<RecipeProvider>(context, listen: false);
    final scope = context.read<AppDatabase?>()?.accountScope;
    if (scope?.isLocalLibraryActive == false) return;
    double customCoffeeAmount =
        double.tryParse(
          _controller.coffeeController.text.replaceAll(',', '.'),
        ) ??
        recipe.coffeeAmount;
    double customWaterAmount =
        double.tryParse(
          _controller.waterController.text.replaceAll(',', '.'),
        ) ??
        recipe.waterAmount;

    // Another recipe can change the remembered bag while this brew is open.
    // Keep this recipe's selection, including an explicit no-bag choice.
    final coffeeBeansUuid = _controller.selectedBeanUuid;
    final String controllerGrind = _controller.grindSizeController.text.trim();
    // Value used for the actual brew — the attached bean's grind size takes
    // effect here when present.
    final String? effectiveGrindSize = controllerGrind.isEmpty
        ? null
        : controllerGrind;

    final grindSizeOverride = decideGrindSizeOverride(
      fieldText: controllerGrind,
      grindSizeFromBean: _controller.grindSizeFromBean,
      defaultGrindSize: recipe.grindSize,
      currentOverride: recipe.customGrindSize,
    );
    final double? waterTempToPersist = _controller.waterTemperatureFromRecipe
        ? recipe.customWaterTemp
        : _controller.waterTemperature;

    if (grindSizeOverride.action == GrindSizeOverrideAction.clear) {
      await recipeProvider.clearCustomGrindSize(idToSave);
      if (!context.mounted || scope?.isLocalLibraryActive == false) return;
    }

    await recipeProvider.saveCustomAmounts(
      idToSave,
      customCoffeeAmount,
      customWaterAmount,
      customGrindSize: grindSizeOverride.action == GrindSizeOverrideAction.set
          ? grindSizeOverride.value
          : null,
      customWaterTemp: waterTempToPersist,
    );

    if (!context.mounted || scope?.isLocalLibraryActive == false) return;
    if (_brewAgainApplied) {
      await const BeanSelectionService().persistSelection(coffeeBeansUuid);
      if (!context.mounted || scope?.isLocalLibraryActive == false) return;
    }

    // Use effective ID for slider logic check
    if (idToSave == '106' || idToSave == '1002') {
      await recipeProvider.saveSliderPositions(
        idToSave,
        sweetnessSliderPosition: idToSave == '106'
            ? _controller.sweetnessSliderPosition
            : null,
        strengthSliderPosition: idToSave == '106'
            ? _controller.strengthSliderPosition
            : null,
        coffeeChroniclerSliderPosition: idToSave == '1002'
            ? _controller.coffeeChroniclerSliderPosition
            : null,
      );
      if (!context.mounted || scope?.isLocalLibraryActive == false) return;
    }

    final updatedRecipeForNav = buildRuntimeRecipeForBrew(
      recipe: recipe,
      id: idToSave,
      coffeeAmount: customCoffeeAmount,
      waterAmount: customWaterAmount,
      grindSize: effectiveGrindSize ?? recipe.grindSize,
      waterTemperature: _controller.effectiveWaterTemperature,
      sweetnessSliderPosition: idToSave == '106'
          ? _controller.sweetnessSliderPosition
          : null,
      strengthSliderPosition: idToSave == '106'
          ? _controller.strengthSliderPosition
          : null,
      coffeeChroniclerSliderPosition: idToSave == '1002'
          ? _controller.coffeeChroniclerSliderPosition
          : null,
    );

    final editRecipe = await Navigator.push<bool>(
      context,
      MaterialPageRoute<bool>(
        builder: (context) => PreparationScreen(
          recipe: updatedRecipeForNav,
          coffeeBeansUuid: coffeeBeansUuid,
          discoverySource: widget.discoverySource,
          brewingMethodName: _brewingMethodName,
          coffeeChroniclerSliderPosition:
              updatedRecipeForNav.coffeeChroniclerSliderPosition,
        ),
      ),
    );
    if (editRecipe == true &&
        context.mounted &&
        scope?.isLocalLibraryActive != false &&
        _updatedRecipe?.id == recipe.id) {
      _navigateToEditRecipe(context, recipe);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Show loading indicator until check is complete
    if (_isLoading || !_importCheckComplete) {
      return const RecipeLoadingState();
    }

    // Show error message if something went wrong during the check/import
    if (_errorMessage != null) {
      return RecipeErrorState(errorMessage: _errorMessage);
    }

    // If check is complete but recipe is still null (shouldn't happen if error handling is right, but safety check)
    if (_updatedRecipe == null) {
      return const RecipeNotFoundState();
    }

    // --- Main Content Build ---
    RecipeModel recipe = _updatedRecipe!;
    final l10n = AppLocalizations.of(context)!;

    if (kIsWeb) {
      web.document.title = l10n.recipeDetailWebTitle(recipe.name);
    }

    const fabHeight = AppButton.heightLarge + AppSpacing.xl + AppSpacing.xs;

    return GestureDetector(
      onTap: () => FocusScope.of(context).unfocus(),
      child: Scaffold(
        appBar: RecipeDetailAppBar(
          recipe: recipe,
          brewingMethodName: _brewingMethodName,
          idForActions: _effectiveRecipeId ?? widget.initialRecipeId,
          isSharing: _isSharing,
          isPreview: _isPreviewing,
          highlightFavorite: widget.highlightFavorite,
          onEdit: () => _navigateToEditRecipe(context, recipe),
          onCopy: () => _navigateToCopyRecipe(context, recipe),
          onShare: () => _onShare(context),
          onUnpublish: () => _onUnpublish(context),
        ),
        body: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            return Stack(
              fit: StackFit.expand,
              children: [
                Padding(
                  padding: EdgeInsetsDirectional.fromSTEB(
                    AppSpacing.base,
                    AppSpacing.base,
                    AppSpacing.base,
                    fabHeight + MediaQuery.paddingOf(context).bottom,
                  ),
                  child: SingleChildScrollView(
                    child: RecipeContentBuilder(
                      recipe: recipe,
                      controller: _controller,
                      effectiveRecipeId: _effectiveRecipeId,
                      isPreview: _isPreviewing,
                      onSelectBeans: () => _openAddBeansPopup(context),
                      onClearBeanSelection: () => _updateSelectedBean(null),
                      onCoffeeAmountChanged: () {
                        final id = _effectiveRecipeId;
                        if (id != null) {
                          _controller.updateAmounts(id);
                        }
                      },
                      onWaterAmountChanged: () {
                        final id = _effectiveRecipeId;
                        if (id != null) {
                          _controller.updateAmounts(id);
                        }
                      },
                      onCoffeeFocus: () => _controller.setEditingCoffee(true),
                      onWaterFocus: () => _controller.setEditingCoffee(false),
                    ),
                  ),
                ),
                PositionedDirectional(
                  start: 0,
                  end: 0,
                  bottom: 0,
                  child: _isPreviewing
                      ? SafeArea(
                          child: Padding(
                            padding: const EdgeInsets.all(AppSpacing.base),
                            child: AppElevatedButton(
                              label: l10n.dialogImport,
                              onPressed: _isImporting
                                  ? null
                                  : _confirmSharedRecipeImport,
                            ),
                          ),
                        )
                      : BottomActionRow(
                          leading: BrewLaterLink(
                            recipeId: _effectiveRecipeId ?? recipe.id,
                            methodId: recipe.brewingMethodId,
                            recipeName: recipe.name,
                            source: 'recipe_detail',
                          ),
                          action: FloatingNavButton(
                            onPressed: () =>
                                _saveCustomAmountsAndNavigate(context, recipe),
                          ),
                        ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
