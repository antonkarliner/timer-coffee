import '../widgets/coffee_beans/private_bean_photo.dart';
import 'dart:async';
import 'dart:io';
import 'package:auto_route/auto_route.dart';
import 'package:coffee_timer/utils/version_vector.dart';
import 'package:coffeico_plus/coffeico_plus.dart';
import 'package:calendar_date_picker2/calendar_date_picker2.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:coffee_timer/widgets/new_beans/loading_overlay.dart';
import 'package:coffee_timer/widgets/containers/sticky_action_bar.dart';
import 'package:coffee_timer/widgets/unsaved_changes_dialog.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/coffee_beans_model.dart';
import '../providers/coffee_beans_provider.dart';
import '../providers/user_stat_provider.dart';
import '../utils/grind_suggestions.dart';
import '../widgets/app_bar_title.dart';
import '../widgets/fields/chip_input.dart';
import 'package:coffee_timer/widgets/new_beans/optional_details/optional_details_card.dart';
import 'package:coffee_timer/widgets/new_beans/required_info_card.dart';
import 'package:coffee_timer/widgets/new_beans/dates_card.dart';
import 'package:coffee_timer/widgets/new_beans/additional_notes_card.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:flutter/foundation.dart'
    show kIsWeb, kReleaseMode, visibleForTesting;
import 'package:uuid/uuid.dart';
import 'package:coffee_timer/theme/design_tokens.dart';
import 'package:coffee_timer/widgets/base_buttons.dart';
import '../utils/app_logger.dart'; // Import AppLogger
import '../services/onboarding_service.dart';
import '../services/bean_photo_service.dart';
import '../services/analytics_service.dart';
import '../services/authentication_service.dart';
import '../services/photo_library_service.dart';

// Image flow controller and widgets
import 'package:coffee_timer/controllers/new_beans_image_controller.dart';
import 'package:coffee_timer/widgets/new_beans/image_flow/image_picker_sheet.dart';
import 'package:coffee_timer/widgets/new_beans/image_flow/selected_images_sheet.dart';
import 'package:coffee_timer/widgets/new_beans/image_flow/error_dialog.dart';
import 'package:coffee_timer/widgets/new_beans/scan_review_section.dart';

@RoutePage()
class NewBeansScreen extends StatefulWidget {
  final String? uuid;
  @visibleForTesting
  final NewBeansImageController? imageController;

  const NewBeansScreen({super.key, this.uuid, this.imageController});

  @override
  State<NewBeansScreen> createState() => _NewBeansScreenState();
}

class _NewBeansScreenState extends State<NewBeansScreen> {
  static const String _saveAiScanPhotosPreferenceKey =
      'saveAiScanPhotosToLibrary';

  final TextEditingController _roasterController = TextEditingController();
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _originController = TextEditingController();
  final TextEditingController _elevationController = TextEditingController();
  final TextEditingController _cuppingScoreController = TextEditingController();
  final TextEditingController _notesController = TextEditingController();
  double? packageWeightGrams;
  final TextEditingController _farmerController = TextEditingController();
  final TextEditingController _farmController = TextEditingController();
  final TextEditingController _grindSizeController = TextEditingController();
  // Typed-but-unsubmitted tasting note text must survive a direct Save tap,
  // so the input controller lives on the screen and is folded in at save
  // time (see chipsWithPending).
  final TextEditingController _tastingNotesPendingController =
      TextEditingController();
  final Uuid _uuid = Uuid();

  // Store listener functions to properly remove them later
  late VoidCallback _roasterListener;
  late VoidCallback _nameListener;
  late VoidCallback _originListener;
  late VoidCallback _elevationListener;
  late VoidCallback _cuppingScoreListener;
  late VoidCallback _notesListener;
  late VoidCallback _farmerListener;
  late VoidCallback _farmListener;
  late VoidCallback _grindSizeListener;
  late VoidCallback _tastingNotesPendingListener;

  List<String> _tastingNotes = [];
  String? variety;
  String? processingMethod;
  String? roastLevel;
  String? region;
  DateTime? harvestDate;
  DateTime? roastDate;
  String? _roastDateRawText;
  bool _roastDateNeedsConfirmation = false;
  bool _missingRoastDateQuestionPending = false;
  bool isEditMode = false;
  bool isLoading = false;
  Map<String, dynamic>? collectedData;
  bool hasCompletedFirstImageRecognition = false;

  // Real, work-driven stage of the current AI label scan (null when no
  // scan is running or before the first stage boundary fires). Drives the
  // loading overlay's secondary text — never a fabricated progress value.
  BeanScanStage? _scanStage;

  /// Whether the scan's loading overlay should currently be visible.
  bool get _showScanOverlay => isLoading;

  /// Whether the inline scan review section has content to show.
  bool get _scanReviewVisible => collectedData != null;

  /// Whether the inline cover choice should be offered for the current
  /// scan's photos. Mirrors the old cover dialog's gating exactly: never
  /// while a cover is already selected, never after an explicit decline,
  /// never on web (cover picking/uploading are native-only).
  bool get _showScanCoverChooser =>
      !kIsWeb &&
      collectedData != null &&
      !_coverPromptDismissed &&
      _pendingPhotoFile == null &&
      _photoUrl == null &&
      _lastOcrImages != null &&
      _lastOcrImages!.isNotEmpty;

  // New: image flow controller
  late final NewBeansImageController _imageController;

  // Auth state listener — refreshes cover photo card when user signs in
  StreamSubscription<AuthState>? _authStateSubscription;

  // Photo cover state
  File? _pendingPhotoFile; // local file awaiting upload on save
  String? _photoUrl; // owned cover reference, or a legacy storage URL
  List<XFile>?
  _lastOcrImages; // images from the last OCR scan (for the inline cover chooser)
  bool _isSaving =
      false; // true while bean save + optional photo upload is in progress

  // Set when the user explicitly declines the inline cover choice for the
  // current scan; re-armed when a new scan delivers data.
  bool _coverPromptDismissed = false;

  // Marks the DatesCard so the scan review's roast-date attention can
  // scroll to the field-level confirmation.
  final GlobalKey _datesCardKey = GlobalKey();

  // Validation state
  bool _isFormValid = false;
  Map<String, String?> _fieldErrors = {};

  // Form change detection state
  bool _hasUnsavedChanges = false;

  // Initial values for change detection (used in edit mode)
  String? _initialRoaster;
  String? _initialName;
  String? _initialOrigin;
  String? _initialElevation;
  String? _initialCuppingScore;
  String? _initialNotes;
  String? _initialFarmer;
  String? _initialFarm;
  String? _initialGrindSize;
  List<String> _initialTastingNotes = [];
  String? _initialVariety;
  String? _initialProcessingMethod;
  String? _initialRoastLevel;
  String? _initialRegion;
  DateTime? _initialHarvestDate;
  DateTime? _initialRoastDate;
  double? _initialPackageWeightGrams;

  // The bean as loaded from the database in edit mode (null for new beans).
  // Carries fields the form does not edit (isFavorite,
  // reviewNudgeScheduledAt) into the saved model so an edit cannot reset them.
  CoffeeBeansModel? _loadedBean;

  /// Updates the unsaved changes state without performing validation
  void _updateUnsavedChanges() {
    final bool hadUnsavedChanges = _hasUnsavedChanges;
    _hasUnsavedChanges = _checkForUnsavedChanges();

    // Only update state if unsaved changes status changed
    if (hadUnsavedChanges != _hasUnsavedChanges) {
      setState(() {});
    }
  }

  /// Dismisses the roast date confirmation hint. Wrapped in an explicit
  /// setState because the callers that mutate `roastDate` directly
  /// (`_updateUnsavedChanges`/`_validateForm`) don't reliably trigger a
  /// rebuild on their own.
  void _clearRoastDateConfirmation() {
    if (!_roastDateNeedsConfirmation) return;
    setState(() => _roastDateNeedsConfirmation = false);
  }

  /// Validates the form and updates the validation state
  void _validateForm() {
    final bool wasValid = _isFormValid;

    // Clear previous errors
    final Map<String, String?> newErrors = {};

    // Validate required fields
    if (_roasterController.text.trim().isEmpty) {
      newErrors['roaster'] = 'Roaster is required';
    }

    if (_nameController.text.trim().isEmpty) {
      newErrors['name'] = 'Name is required';
    }

    if (_originController.text.trim().isEmpty) {
      newErrors['origin'] = 'Origin is required';
    }

    // Form is valid if there are no errors
    _isFormValid = newErrors.isEmpty;
    _fieldErrors = newErrors;

    // Check for unsaved changes
    _hasUnsavedChanges = _checkForUnsavedChanges();

    // Only update state if validity or unsaved changes status changed
    if (wasValid != _isFormValid) {
      setState(() {});
    }
  }

  /// Checks if the form has unsaved changes
  bool _checkForUnsavedChanges() {
    // For new beans, consider any non-empty field as a change
    if (!isEditMode) {
      return _roasterController.text.trim().isNotEmpty ||
          _nameController.text.trim().isNotEmpty ||
          _originController.text.trim().isNotEmpty ||
          _elevationController.text.trim().isNotEmpty ||
          _cuppingScoreController.text.trim().isNotEmpty ||
          _notesController.text.trim().isNotEmpty ||
          _farmerController.text.trim().isNotEmpty ||
          _farmController.text.trim().isNotEmpty ||
          _grindSizeController.text.trim().isNotEmpty ||
          _tastingNotes.isNotEmpty ||
          _tastingNotesPendingController.text.trim().isNotEmpty ||
          variety != null ||
          processingMethod != null ||
          roastLevel != null ||
          region != null ||
          harvestDate != null ||
          roastDate != null ||
          packageWeightGrams != null;
    }

    // For editing beans, compare with initial values
    return _roasterController.text.trim() != (_initialRoaster ?? '') ||
        _nameController.text.trim() != (_initialName ?? '') ||
        _originController.text.trim() != (_initialOrigin ?? '') ||
        _elevationController.text.trim() != (_initialElevation ?? '') ||
        _cuppingScoreController.text.trim() != (_initialCuppingScore ?? '') ||
        _notesController.text.trim() != (_initialNotes ?? '') ||
        _farmerController.text.trim() != (_initialFarmer ?? '') ||
        _farmController.text.trim() != (_initialFarm ?? '') ||
        _grindSizeController.text.trim() != (_initialGrindSize ?? '') ||
        !_listsEqual(_tastingNotes, _initialTastingNotes) ||
        _tastingNotesPendingController.text.trim().isNotEmpty ||
        variety != _initialVariety ||
        processingMethod != _initialProcessingMethod ||
        roastLevel != _initialRoastLevel ||
        region != _initialRegion ||
        !(_datesEqual(harvestDate, _initialHarvestDate)) ||
        !(_datesEqual(roastDate, _initialRoastDate)) ||
        packageWeightGrams != _initialPackageWeightGrams;
  }

  /// Helper method to compare two lists for equality
  bool _listsEqual<T>(List<T> a, List<T> b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// Helper method to compare two DateTime objects for equality
  bool _datesEqual(DateTime? a, DateTime? b) {
    if (a == null && b == null) return true;
    if (a == null || b == null) return false;
    return a.isAtSameMomentAs(b);
  }

  /// Getter to expose the unsaved changes state
  bool get hasUnsavedChanges => _hasUnsavedChanges;

  /// Shows error message for a specific field
  void _showFieldError(String fieldName) {
    if (_fieldErrors.containsKey(fieldName) &&
        _fieldErrors[fieldName] != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(_fieldErrors[fieldName]!)));
    }
  }

  @override
  void initState() {
    super.initState();
    if (widget.uuid != null) {
      isEditMode = true;
      _loadBeanDetails(widget.uuid!);
    }

    // Init image controller. The photo-review sheet owns the optional second
    // camera capture so the entire decision stays in one surface.
    _imageController =
        widget.imageController ??
        NewBeansImageController(supabaseClient: Supabase.instance.client);

    _checkFirstTimePopup();

    // Initialize listener functions
    _roasterListener = () {
      _updateUnsavedChanges();
      _validateForm();
    };
    _nameListener = () {
      _updateUnsavedChanges();
      _validateForm();
    };
    _originListener = () {
      _updateUnsavedChanges();
      _validateForm();
    };
    _elevationListener = () {
      _updateUnsavedChanges();
      _validateForm();
    };
    _cuppingScoreListener = () {
      _updateUnsavedChanges();
      _validateForm();
    };
    _notesListener = () {
      _updateUnsavedChanges();
      _validateForm();
    };
    _farmerListener = () {
      _updateUnsavedChanges();
      _validateForm();
    };
    _farmListener = () {
      _updateUnsavedChanges();
      _validateForm();
    };
    _grindSizeListener = () {
      _updateUnsavedChanges();
      _validateForm();
    };
    _tastingNotesPendingListener = () {
      _updateUnsavedChanges();
      _validateForm();
    };

    // Add listeners to all text controllers for validation and change detection
    _roasterController.addListener(_roasterListener);
    _nameController.addListener(_nameListener);
    _originController.addListener(_originListener);
    _elevationController.addListener(_elevationListener);
    _cuppingScoreController.addListener(_cuppingScoreListener);
    _notesController.addListener(_notesListener);
    _farmerController.addListener(_farmerListener);
    _farmController.addListener(_farmListener);
    _grindSizeController.addListener(_grindSizeListener);
    _tastingNotesPendingController.addListener(_tastingNotesPendingListener);

    // Initial validation
    _validateForm();

    // Refresh cover photo card when auth state changes (e.g. after sign-in)
    _authStateSubscription = Supabase.instance.client.auth.onAuthStateChange
        .listen((_) {
          if (mounted) setState(() {});
        });
  }

  @override
  void dispose() {
    // Remove listeners to prevent memory leaks
    _roasterController.removeListener(_roasterListener);
    _nameController.removeListener(_nameListener);
    _originController.removeListener(_originListener);
    _elevationController.removeListener(_elevationListener);
    _cuppingScoreController.removeListener(_cuppingScoreListener);
    _notesController.removeListener(_notesListener);
    _farmerController.removeListener(_farmerListener);
    _farmController.removeListener(_farmListener);
    _grindSizeController.removeListener(_grindSizeListener);
    _tastingNotesPendingController.removeListener(_tastingNotesPendingListener);

    // Dispose controllers
    _roasterController.dispose();
    _nameController.dispose();
    _originController.dispose();
    _elevationController.dispose();
    _cuppingScoreController.dispose();
    _notesController.dispose();
    _farmerController.dispose();
    _farmController.dispose();
    _grindSizeController.dispose();
    _tastingNotesPendingController.dispose();
    _authStateSubscription?.cancel();

    super.dispose();
  }

  Future<void> _loadBeanDetails(String uuid) async {
    final coffeeBeansProvider = Provider.of<CoffeeBeansProvider>(
      context,
      listen: false,
    );
    final bean = await coffeeBeansProvider.fetchCoffeeBeansByUuid(uuid);
    if (!mounted) return;

    if (bean != null) {
      setState(() {
        _roasterController.text = bean.roaster;
        _nameController.text = bean.name;
        _originController.text = bean.origin;
        _elevationController.text = bean.elevation?.toString() ?? '';
        _cuppingScoreController.text = bean.cuppingScore?.toString() ?? '';
        _notesController.text = bean.notes ?? '';
        _farmerController.text = bean.farmer ?? '';
        _farmController.text = bean.farm ?? '';
        _grindSizeController.text = bean.grindSize ?? '';
        _tastingNotes = bean.tastingNotes?.split(', ') ?? [];
        variety = bean.variety;
        processingMethod = bean.processingMethod;
        roastLevel = bean.roastLevel;
        region = bean.region;
        harvestDate = bean.harvestDate;
        roastDate = bean.roastDate;
        packageWeightGrams = bean.packageWeightGrams;

        // Store initial values for change detection
        _initialRoaster = bean.roaster;
        _initialName = bean.name;
        _initialOrigin = bean.origin;
        _initialElevation = bean.elevation?.toString() ?? '';
        _initialCuppingScore = bean.cuppingScore?.toString() ?? '';
        _initialNotes = bean.notes ?? '';
        _initialFarmer = bean.farmer ?? '';
        _initialFarm = bean.farm ?? '';
        _initialGrindSize = bean.grindSize ?? '';
        _initialTastingNotes = bean.tastingNotes?.split(', ') ?? [];
        _initialVariety = bean.variety;
        _initialProcessingMethod = bean.processingMethod;
        _initialRoastLevel = bean.roastLevel;
        _initialRegion = bean.region;
        _initialHarvestDate = bean.harvestDate;
        _initialRoastDate = bean.roastDate;
        _initialPackageWeightGrams = bean.packageWeightGrams;
        _loadedBean = bean;
        _photoUrl = bean.photoUrl;

        // Trigger validation after loading bean details
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _validateForm();
        });
      });
    }
  }

  /// Saves the coffee beans data
  Future<void> _saveCoffeeBeans() async {
    final coffeeBeansProvider = Provider.of<CoffeeBeansProvider>(
      context,
      listen: false,
    );

    try {
      // Generate (or reuse) the bean UUID once — used for both photo path and bean record
      final beansUuid = widget.uuid ?? _uuid.v7();

      // If user selected a new photo, upload it now (before saving the bean)
      String? resolvedPhotoUrl = _photoUrl;
      if (_pendingPhotoFile != null) {
        final photoService = BeanPhotoService.forDatabase(
          coffeeBeansProvider.db,
        );
        final uploaded = await photoService.uploadPhoto(
          _pendingPhotoFile!,
          beansUuid,
        );
        if (uploaded == null) {
          throw StateError('Cover photo upload failed');
        }
        resolvedPhotoUrl = uploaded;
      }

      final tastingNotes = chipsWithPending(
        _tastingNotes,
        _tastingNotesPendingController.text,
      );

      final bean = CoffeeBeansModel(
        id: 0, // This will be ignored for new beans
        beansUuid: beansUuid,
        roaster: _roasterController.text.trim(),
        name: _nameController.text.trim(),
        origin: _originController.text.trim(),
        variety: variety,
        tastingNotes: tastingNotes.isNotEmpty ? tastingNotes.join(', ') : null,
        processingMethod: processingMethod,
        elevation: _elevationController.text.isNotEmpty
            ? int.tryParse(_elevationController.text)
            : null,
        harvestDate: harvestDate,
        roastDate: roastDate,
        region: region,
        roastLevel: roastLevel,
        cuppingScore: _cuppingScoreController.text.isNotEmpty
            ? double.tryParse(_cuppingScoreController.text)
            : null,
        notes: _notesController.text.isNotEmpty
            ? _notesController.text.trim()
            : null,
        farmer: _farmerController.text.isNotEmpty
            ? _farmerController.text.trim()
            : null,
        farm: _farmController.text.isNotEmpty
            ? _farmController.text.trim()
            : null,
        grindSize: _grindSizeController.text.trim().isNotEmpty
            ? _grindSizeController.text.trim()
            : null,
        packageWeightGrams: packageWeightGrams,
        isFavorite: _loadedBean?.isFavorite ?? false,
        versionVector: isEditMode
            ? (await coffeeBeansProvider.fetchCoffeeBeansByUuid(
                    widget.uuid!,
                  ))?.versionVector ??
                  VersionVector.initial(coffeeBeansProvider.deviceId).toString()
            : VersionVector.initial(coffeeBeansProvider.deviceId).toString(),
        photoUrl: resolvedPhotoUrl,
        reviewNudgeScheduledAt: _loadedBean?.reviewNudgeScheduledAt,
      );

      String resultUuid;
      if (isEditMode) {
        await coffeeBeansProvider.updateCoffeeBeans(bean);
        resultUuid = widget.uuid!; // Use the existing UUID for edit mode

        // Update initial values after successful save in edit mode
        if (mounted) {
          setState(() {
            _initialRoaster = bean.roaster;
            _initialName = bean.name;
            _initialOrigin = bean.origin;
            _initialElevation = bean.elevation?.toString() ?? '';
            _initialCuppingScore = bean.cuppingScore?.toString() ?? '';
            _initialNotes = bean.notes;
            _initialFarmer = bean.farmer;
            _initialFarm = bean.farm;
            _initialGrindSize = bean.grindSize ?? '';
            _initialTastingNotes = bean.tastingNotes?.split(', ') ?? [];
            _initialVariety = bean.variety;
            _initialProcessingMethod = bean.processingMethod;
            _initialRoastLevel = bean.roastLevel;
            _initialRegion = bean.region;
            _initialHarvestDate = bean.harvestDate;
            _initialRoastDate = bean.roastDate;
            _initialPackageWeightGrams = bean.packageWeightGrams;
            _hasUnsavedChanges = false;
          });
        }
      } else {
        resultUuid = await coffeeBeansProvider.addCoffeeBeans(bean);
        await _insertBeansDataToSupabase(bean);
        AnalyticsService.instance.track(
          'beans_added',
          properties: {
            'has_roaster': _roasterController.text.trim().isNotEmpty,
            'has_origin': _originController.text.trim().isNotEmpty,
            'used_ocr': _lastOcrImages != null,
          },
        );
        if (mounted) {
          Provider.of<OnboardingService>(
            context,
            listen: false,
          ).completeMilestoneAddBeans();
        }
      }

      if (mounted) {
        context.router.pop(resultUuid); // Return the UUID of the beans record
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppLocalizations.of(context)!.coffeeBeansSaveFailed),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  Future<void> _showImagePickerOptions() async {
    final owner = Supabase.instance.client.auth.currentUser?.id;
    final prefs = await SharedPreferences.getInstance();
    if (!mounted || owner != Supabase.instance.client.auth.currentUser?.id) {
      return;
    }
    if (owner == null || prefs.getBool('bean_label_notice_v1_$owner') != true) {
      final accepted = await _showFirstTimePopup();
      if (!accepted || !mounted || owner != Supabase.instance.client.auth.currentUser?.id) {
        return;
      }
      if (owner != null) {
        await prefs.setBool('bean_label_notice_v1_$owner', true);
      }
    }
    if (mounted && owner == Supabase.instance.client.auth.currentUser?.id) {
      await _startImageFlow();
    }
  }

  /// Human-readable text for the real stage the scan is currently in.
  /// Returns null when no stage boundary has fired yet.
  String? _scanStageDetail(AppLocalizations loc) {
    switch (_scanStage) {
      case BeanScanStage.savingPhotos:
        return loc.aiScanSavingPhotos;
      case BeanScanStage.preparingImages:
        return loc.aiScanPreparingImages;
      case BeanScanStage.readingLabel:
        return loc.aiScanReadingLabel;
      case null:
        return null;
    }
  }

  Future<void> _checkFirstTimePopup() async {
    SharedPreferences prefs = await SharedPreferences.getInstance();
    hasCompletedFirstImageRecognition =
        prefs.getBool('hasCompletedFirstImageRecognition') ?? false;
  }

  // Entry point to start the controller-driven image flow
  Future<void> _startImageFlow() async {
    final locale = Localizations.localeOf(context).toString();
    final user = Supabase.instance.client.auth.currentUser;

    // Determine if this is first-time image recognition
    final bool isFirstTime = !hasCompletedFirstImageRecognition;

    // Fresh state for this attempt — any earlier cancellation must not
    // suppress results from a scan the user is starting now.
    setState(() {
      _scanStage = null;
    });

    await _imageController.start(
      context: context,
      locale: locale,
      userId: user?.id,
      isFirstTime: isFirstTime,
      onLoading: (v) {
        if (!mounted) return;
        setState(() => isLoading = v);
      },
      onStage: (stage) {
        if (!mounted) return;
        setState(() => _scanStage = stage);
      },
      onData: (data) async {
        if (!mounted) return;

        // If server accidentally returns a wrapped payload like { "0": { ... } }, unwrap it.
        Map<String, dynamic> normalized = data;
        if (data.length == 1 && data.values.first is Map) {
          final onlyKey = data.keys.first;
          if (onlyKey == '0' || onlyKey == 'data' || onlyKey == 'result') {
            normalized = Map<String, dynamic>.from(data.values.first as Map);
          }
        }

        // Remove meta from the data used to fill fields
        normalized.remove('meta');

        _fillFields(normalized);

        // The populated form itself is the review surface now — no success
        // dialogs between the scan and the user's edits. Marking the result
        // visible swaps the compact inline review section in above the form
        // (and re-arms the optional cover choice for this scan's photos).
        setState(() {
          collectedData = normalized;
          _coverPromptDismissed = false;
        });

        // Mark first-time image recognition as completed
        if (isFirstTime) {
          SharedPreferences prefs = await SharedPreferences.getInstance();
          await prefs.setBool('hasCompletedFirstImageRecognition', true);
          if (!mounted) return;
          setState(() {
            hasCompletedFirstImageRecognition = true;
          });
        }
      },
      onError: (msg) {
        if (!mounted) return;
        final loc = AppLocalizations.of(context)!;
        String errorMessage;
        if (msg.contains('Invocation limit reached')) {
          errorMessage = loc.tokenLimitReached;
        } else if (msg.contains('No coffee labels detected')) {
          errorMessage = loc.noCoffeeLabelsDetected;
        } else {
          errorMessage = '${loc.unexpectedErrorOccurred}: $msg';
        }
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          showDialog(
            context: context,
            builder: (_) => ErrorDialog(message: errorMessage),
          );
        });
      },
      onChooseSource: () async {
        if (!mounted) return null;
        return await showModalBottomSheet<ImageSource>(
          context: context,
          showDragHandle: true,
          builder: (_) =>
              ImagePickerSheet(onPick: (src) => Navigator.pop(context, src)),
        );
      },
      onPhotoSaveResult: (result) {
        if (!mounted) return;
        final loc = AppLocalizations.of(context)!;
        final message = switch (result.status) {
          PhotoLibrarySaveStatus.saved => loc.aiScanPhotosSaved(
            result.savedCount,
          ),
          PhotoLibrarySaveStatus.partial => loc.aiScanPhotosPartiallySaved(
            result.savedCount,
            result.savedCount + result.failedCount,
          ),
          PhotoLibrarySaveStatus.denied => loc.aiScanPhotosSaveDenied,
          PhotoLibrarySaveStatus.failed ||
          PhotoLibrarySaveStatus.unsupported => loc.aiScanPhotosSaveFailed,
        };
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
      },
      onShowPreview:
          (images, source, onConfirm, onBackToSelection, onAddPhoto) async {
            if (!mounted) return;
            final showSaveToLibraryOption =
                !kIsWeb && source == ImageSource.camera;
            final preferences = showSaveToLibraryOption
                ? await SharedPreferences.getInstance()
                : null;
            if (!mounted) return;
            var saveToLibrary =
                preferences?.getBool(_saveAiScanPhotosPreferenceKey) ?? false;
            await showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              showDragHandle: true,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.vertical(
                  top: Radius.circular(AppRadius.card),
                ),
              ),
              builder: (_) => SelectedImagesSheet(
                initialImages: images,
                showSaveToLibraryOption: showSaveToLibraryOption,
                initialSaveToLibrary: saveToLibrary,
                onSaveToLibraryChanged: (value) {
                  saveToLibrary = value;
                  if (preferences != null) {
                    unawaited(
                      preferences.setBool(
                        _saveAiScanPhotosPreferenceKey,
                        value,
                      ),
                    );
                  }
                },
                onConfirm: (confirmed) async {
                  // Retain exactly the reviewed images for the inline cover
                  // chooser and analytics, including additions and removals.
                  _lastOcrImages = List<XFile>.from(confirmed);
                  await onConfirm(confirmed, saveToLibrary);
                },
                onBackToSelection: onBackToSelection,
                onAddPhoto: onAddPhoto,
              ),
            );
          },
    );
  }

  /// Chooses one of the reviewed scan photos as the bean's cover. Explicit
  /// user action only — nothing is chosen or uploaded automatically, and an
  /// existing cover is never replaced here (the chooser isn't shown while
  /// one is set).
  void _selectCoverFromScan(XFile image) {
    setState(() {
      _pendingPhotoFile = File(image.path);
      _photoUrl = null; // clear any existing stored URL
    });
  }

  /// Declines the inline cover choice for the current scan without
  /// selecting a cover.
  void _dismissScanCoverChooser() {
    setState(() => _coverPromptDismissed = true);
  }

  void _dismissMissingRoastDateQuestion() {
    setState(() => _missingRoastDateQuestionPending = false);
  }

  /// Opens the same calendar picker used by the roast-date field. Cancelling
  /// leaves the scan question pending; choosing a date resolves it.
  Future<void> _addMissingRoastDate() async {
    final results = await showCalendarDatePicker2Dialog(
      context: context,
      config: CalendarDatePicker2WithActionButtonsConfig(
        currentDate: roastDate,
      ),
      dialogSize: const Size(325, 400),
      value: roastDate == null ? const <DateTime>[] : <DateTime>[roastDate!],
      borderRadius: BorderRadius.circular(AppRadius.card),
    );

    if (!mounted || results == null || results.isEmpty) return;
    final selectedDate = results.first;
    if (selectedDate == null) return;

    setState(() {
      roastDate = selectedDate;
      _missingRoastDateQuestionPending = false;
      _roastDateNeedsConfirmation = false;
      _roastDateRawText = null;
    });
    _updateUnsavedChanges();
    _validateForm();
  }

  /// Scrolls to the DatesCard so the field-level roast-date confirmation
  /// — which the scan review's top attention links to — is on screen.
  void _scrollToDatesCard() {
    final datesContext = _datesCardKey.currentContext;
    if (datesContext == null) return;
    Scrollable.ensureVisible(
      datesContext,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeInOut,
    );
  }

  /// Picks a single photo from camera or gallery for the bean cover.
  Future<void> _pickCoverPhoto() async {
    if (kIsWeb) return;
    final loc = AppLocalizations.of(context)!;
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.camera_alt),
              title: Text(loc.takePhoto),
              onTap: () => Navigator.pop(context, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library),
              title: Text(loc.selectFromPhotos),
              onTap: () => Navigator.pop(context, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (source == null) return;

    final picker = ImagePicker();
    final picked = await picker.pickImage(source: source);
    if (picked != null && mounted) {
      setState(() {
        _pendingPhotoFile = File(picked.path);
        _photoUrl = null;
      });
    }
  }

  void _removeCoverPhoto() {
    setState(() {
      _pendingPhotoFile = null;
      _photoUrl = null;
    });
  }

  Future<bool> _showFirstTimePopup() async {
    final loc = AppLocalizations.of(context)!;

    return await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text(loc.pleaseNote),
          content: Text(loc.firstTimePopupMessage),
          actions: [
            SizedBox(
              width: double.infinity,
              height: 56,
              child: AppElevatedButton(
                label: loc.ok,
                onPressed: () => Navigator.pop(context, true),
                height: 56,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                elevation: 0,
              ),
            ),
          ],
        );
      },
    ) ?? false;
  }

  void _fillFields(Map<String, dynamic> data) {
    // Normalize any wrapped shape again just in case
    Map<String, dynamic> d = data;
    if (d.length == 1 && d.values.first is Map) {
      final onlyKey = d.keys.first;
      if (onlyKey == '0' || onlyKey == 'data' || onlyKey == 'result') {
        d = Map<String, dynamic>.from(d.values.first as Map);
      }
    }
    d.remove('meta');

    // Sanitize Unknown -> null/empty handling, and coerce types
    String stringValue(dynamic v) =>
        (v == null || v == 'Unknown') ? '' : (v is String ? v : v.toString());
    String? nullableString(dynamic v) =>
        (v == null || v == 'Unknown') ? null : (v is String ? v : v.toString());
    int? toInt(dynamic v) {
      if (v == null || v == 'Unknown') return null;
      if (v is int) return v;
      if (v is double) return v.toInt();
      if (v is String) return int.tryParse(v.replaceAll(RegExp(r'[^0-9]'), ''));
      return null;
    }

    double? toDouble(dynamic v) {
      if (v == null || v == 'Unknown') return null;
      if (v is double) return v;
      if (v is int) return v.toDouble();
      if (v is String) return double.tryParse(v.replaceAll(',', '.'));
      return null;
    }

    DateTime? toDate(dynamic v) {
      if (v == null || v == 'Unknown') return null;
      if (v is DateTime) return v;
      if (v is String) return DateTime.tryParse(v);
      return null;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() {
        _roasterController.text = stringValue(d['roaster']);
        _nameController.text = stringValue(d['name']);
        _originController.text = stringValue(d['origin']);

        final elev = toInt(d['elevation']);
        _elevationController.text = elev?.toString() ?? '';

        final cup = toDouble(d['cuppingScore']);
        _cuppingScoreController.text = cup?.toString() ?? '';

        _notesController.text = stringValue(d['notes']);
        _farmerController.text = stringValue(d['farmer']);
        _farmController.text = stringValue(d['farm']);

        final tn = nullableString(d['tastingNotes']);
        _tastingNotes = (tn == null || tn.trim().isEmpty)
            ? []
            : tn
                  .split(',')
                  .map((e) => e.trim())
                  .where((e) => e.isNotEmpty && e != 'Unknown')
                  .toList();

        variety = nullableString(d['variety']);
        processingMethod = nullableString(d['processingMethod']);
        roastLevel = nullableString(d['roastLevel']);
        region = nullableString(d['region']);

        harvestDate = toDate(d['harvestDate']);
        final scannedRoastDate = toDate(d['roastDate']);
        final rawRoastText = nullableString(d['roastDateRawText']);
        final normalizedRawRoastText =
            (rawRoastText == null || rawRoastText.trim().isEmpty)
            ? null
            : rawRoastText.trim();
        final scanNeedsConfirmation = d['roastDateNeedsConfirmation'] == true;

        if (scannedRoastDate != null) {
          roastDate = scannedRoastDate;
          _roastDateRawText = normalizedRawRoastText;
          _roastDateNeedsConfirmation = scanNeedsConfirmation;
          _missingRoastDateQuestionPending = false;
        } else if (scanNeedsConfirmation && normalizedRawRoastText != null) {
          // A real but ambiguous printed date keeps the existing Edit /
          // Confirm flow even when the parser could not safely normalize it.
          _roastDateRawText = normalizedRawRoastText;
          _roastDateNeedsConfirmation = true;
          _missingRoastDateQuestionPending = false;
        } else if (roastDate == null) {
          // Missing-date review is scan-only. A re-scan re-arms it while the
          // field is still empty, but never clears a date already entered.
          _roastDateRawText = null;
          _roastDateNeedsConfirmation = false;
          _missingRoastDateQuestionPending = true;
        } else {
          _missingRoastDateQuestionPending = false;
        }
        packageWeightGrams = toDouble(d['packageWeightGrams']);

        // Trigger validation after filling fields from image flow
        // Note: The listeners will automatically trigger validation
        // when the text controllers are updated
      });
    });
  }

  Future<void> _insertBeansDataToSupabase(CoffeeBeansModel bean) async {
    final user = Supabase.instance.client.auth.currentUser;
    if (user != null) {
      final data = {
        'roaster': bean.roaster,
        'name': bean.name,
        'origin': bean.origin,
        'variety': bean.variety,
        'tasting_notes': bean.tastingNotes,
        'processing_method': bean.processingMethod,
        'region': bean.region,
        'cupping_score': bean.cuppingScore,
      };

      try {
        await Supabase.instance.client
            .from('global_coffee_beans')
            .insert(data)
            .timeout(const Duration(seconds: 3));
      } on TimeoutException catch (e) {
        AppLogger.error('Supabase request timed out', errorObject: e);
        // Optionally, handle the timeout, e.g., by retrying or queuing the request
      } catch (e) {
        AppLogger.error(
          'Error inserting beans data to Supabase',
          errorObject: e,
        );
        // Handle other exceptions as needed
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final coffeeBeansProvider = Provider.of<CoffeeBeansProvider>(context);
    final locale = Localizations.localeOf(context).toString();
    final loc = AppLocalizations.of(context)!;

    AppLogger.debug('🏗️ BUILDING NewBeansScreen with locale: $locale');

    // Print cache stats for debugging (only in debug mode)
    if (!kReleaseMode) {
      coffeeBeansProvider.printCacheStats();
    }

    final bool workInFlight = _showScanOverlay || _isSaving;

    return PopScope(
      // Back is blocked outright while a scan or save is in flight: the
      // overlay covers the whole screen precisely so nothing underneath —
      // including the app bar — can be driven mid-operation.
      canPop: !_hasUnsavedChanges && !workInFlight,
      onPopInvoked: (didPop) async {
        if (didPop) return;
        if (workInFlight) return;

        if (_hasUnsavedChanges) {
          final shouldDiscard = await showDialog<bool>(
            context: context,
            builder: (_) => const UnsavedChangesDialog(),
          );

          if (shouldDiscard == true) {
            if (context.mounted) {
              context.router.pop();
            }
          }
        } else {
          // When there are no unsaved changes, allow navigation
          if (context.mounted) {
            context.router.pop();
          }
        }
      },
      child: Stack(
        children: [
          Scaffold(
            appBar: AppBar(
              title: Semantics(
                identifier: 'newBeansAppBar',
                label: isEditMode ? loc.editCoffeeBeans : loc.addCoffeeBeans,
                child: AppBarTitle(
                  text: isEditMode ? loc.editCoffeeBeans : loc.addCoffeeBeans,
                  icon: Coffeico.bean,
                ),
              ),
              actions: const [],
            ),
            body: Stack(
              children: [
                // Tap outside to dismiss keyboard and any autocomplete overlays.
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (details) {
                    // Only unfocus if tap is outside the currently focused render box.
                    final currentFocus = FocusManager.instance.primaryFocus;
                    if (currentFocus == null) return;
                    final renderObject = currentFocus.context
                        ?.findRenderObject();
                    if (renderObject is RenderBox) {
                      final tapPos = details.globalPosition;
                      final boxRect = renderObject.paintBounds.shift(
                        renderObject.localToGlobal(Offset.zero),
                      );
                      final tappedInsideFocused = boxRect.contains(tapPos);
                      if (!tappedInsideFocused) {
                        currentFocus.unfocus();
                      }
                    } else {
                      // Fallback to safe unfocus check
                      final scope = FocusScope.of(context);
                      if (!scope.hasPrimaryFocus &&
                          scope.focusedChild != null) {
                        scope.unfocus();
                      }
                    }
                  },
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      // Use responsive layout for wider screens
                      final isWideScreen = constraints.maxWidth > 800;
                      final cardSpacing = isWideScreen ? 24.0 : 16.0;

                      return SingleChildScrollView(
                        padding: EdgeInsets.all(isWideScreen ? 24.0 : 16.0),
                        child: isWideScreen
                            ? _buildWideLayout(
                                coffeeBeansProvider,
                                locale,
                                loc,
                                cardSpacing,
                              )
                            : _buildNarrowLayout(
                                coffeeBeansProvider,
                                locale,
                                loc,
                                cardSpacing,
                              ),
                      );
                    },
                  ),
                ),
              ],
            ),
            bottomNavigationBar: KeyboardAwareStickyActionBar(
              child: StickyActionBar(
                primaryLabel: isEditMode ? loc.save : loc.addCoffeeBeans,
                primaryDisabled: !_isFormValid,
                isLoading: isLoading || _isSaving,
                onPrimaryPressed: _isFormValid
                    ? () {
                        // Double-check validation before saving
                        if (!_isFormValid) {
                          // Show specific error for the first invalid field
                          if (_fieldErrors.containsKey('roaster')) {
                            _showFieldError('roaster');
                          } else if (_fieldErrors.containsKey('name')) {
                            _showFieldError('name');
                          } else if (_fieldErrors.containsKey('origin')) {
                            _showFieldError('origin');
                          }
                          return;
                        }

                        setState(() => _isSaving = true);
                        _saveCoffeeBeans();
                      }
                    : null,
                semanticIdentifier: 'saveButton',
              ),
            ),
          ),
          // Both overlays sit ABOVE the Scaffold, not inside its body, so the
          // scrim covers the app bar and the sticky action bar too. Nothing
          // underneath stays tappable while work is in flight.
          if (_showScanOverlay)
            Positioned.fill(
              child: Semantics(
                identifier: 'analyzingOverlay',
                // liveRegion + the current stage in the label so the change
                // from one stage to the next is actually announced.
                liveRegion: true,
                label: [
                  loc.analyzing,
                  _scanStageDetail(loc),
                ].whereType<String>().join('. '),
                child: LoadingOverlay(
                  label: loc.analyzing,
                  detail: _scanStageDetail(loc),
                  reassurance: loc.aiScanSlowConnectionHint,
                ),
              ),
            ),
          if (_isSaving)
            Positioned.fill(
              child: Semantics(
                identifier: 'savingOverlay',
                liveRegion: true,
                label: loc.saving,
                child: LoadingOverlay(label: loc.saving),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildAiScanButton(AppLocalizations loc) {
    return Semantics(
      identifier: 'showImagePickerButton',
      label: loc.showImagePicker,
      child: AppElevatedButton(
        label: loc.aiScanLabel,
        onPressed: _showImagePickerOptions,
        iconWidget: SizedBox(
          width: 30,
          height: 22,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(
                bottom: 0,
                right: 0,
                child: Icon(
                  Icons.camera_alt,
                  size: 22,
                  color: Theme.of(context).colorScheme.onPrimary,
                ),
              ),
              Positioned(
                top: -4,
                left: 2,
                child: Icon(
                  Icons.auto_awesome,
                  size: 12,
                  color: Theme.of(context).colorScheme.onPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCoverPhotoCard(AppLocalizations loc) {
    final user = Supabase.instance.client.auth.currentUser;
    final isSignedIn = user != null && !user.isAnonymous;
    final hasPhoto = _pendingPhotoFile != null || _photoUrl != null;
    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.base),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (hasPhoto)
              Stack(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(AppRadius.card),
                    child: _pendingPhotoFile != null
                        ? Image.file(
                            _pendingPhotoFile!,
                            height: 160,
                            width: double.infinity,
                            fit: BoxFit.cover,
                          )
                        : PrivateBeanPhoto(
                            reference: _photoUrl!,
                            beanId: widget.uuid!,
                            height: 160,
                            width: double.infinity,
                            fit: BoxFit.cover,
                            fallback: const SizedBox(
                              height: 160,
                              child: Center(child: Icon(Icons.broken_image)),
                            ),
                          ),
                  ),
                  Positioned(
                    top: AppSpacing.xs,
                    right: AppSpacing.xs,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _photoActionChip(
                          icon: Icons.edit,
                          label: loc.beanCoverPhotoChange,
                          onTap: _pickCoverPhoto,
                        ),
                        const SizedBox(width: AppSpacing.xs),
                        _photoActionChip(
                          icon: Icons.delete_outline,
                          label: loc.beanCoverPhotoRemove,
                          onTap: _removeCoverPhoto,
                        ),
                      ],
                    ),
                  ),
                ],
              )
            else if (isSignedIn)
              GestureDetector(
                onTap: _pickCoverPhoto,
                child: Container(
                  height: 80,
                  width: double.infinity,
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: Theme.of(context).colorScheme.outlineVariant,
                    ),
                    borderRadius: BorderRadius.circular(AppRadius.card),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.add_photo_alternate_outlined,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Text(
                        loc.beanCoverPhotoAdd,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              )
            else
              GestureDetector(
                onTap: () => AuthenticationService.promptSignIn(
                  context,
                  source: 'new_beans',
                  bodyText: loc.beanCoverPhotoSignInPrompt,
                ),
                child: Container(
                  height: 80,
                  width: double.infinity,
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: Theme.of(context).colorScheme.outlineVariant,
                    ),
                    borderRadius: BorderRadius.circular(AppRadius.card),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.lock_outline,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Text(
                        loc.beanCoverPhotoSignInPrompt,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _photoActionChip({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: AppSpacing.xs,
        ),
        decoration: BoxDecoration(
          color: Colors.black54,
          borderRadius: BorderRadius.circular(AppRadius.chip),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: AppIconSize.small, color: Colors.white),
            const SizedBox(width: 4),
            Text(
              label,
              style: const TextStyle(color: Colors.white, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }

  // Build layout for narrow screens (single column)
  Widget _buildNarrowLayout(
    CoffeeBeansProvider coffeeBeansProvider,
    String locale,
    AppLocalizations loc,
    double spacing,
  ) {
    final userStatProvider = Provider.of<UserStatProvider>(
      context,
      listen: false,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!kIsWeb) ...[_buildAiScanButton(loc), SizedBox(height: spacing)],
        // Inline scan review (post-scan notice + roast-date attention +
        // optional cover choice). Always present in the tree so its
        // appearance after a scan never shifts the form cards below it —
        // a child-index change would remount them and re-run initState.
        ScanReviewSection(
          visible: _scanReviewVisible,
          roastDateRawText: _roastDateRawText,
          roastDateNeedsConfirmation: _roastDateNeedsConfirmation,
          onReviewRoastDate: _scrollToDatesCard,
          missingRoastDateQuestionPending: _missingRoastDateQuestionPending,
          onAddMissingRoastDate: _addMissingRoastDate,
          onMissingRoastDateDismissed: _dismissMissingRoastDateQuestion,
          coverCandidates: _showScanCoverChooser ? _lastOcrImages : null,
          onCoverSelected: _selectCoverFromScan,
          onCoverChoiceDismissed: _dismissScanCoverChooser,
          trailingSpacing: spacing,
        ),
        // Required Fields Card
        RequiredInfoCard(
          roaster: _roasterController.text,
          name: _nameController.text,
          origin: _originController.text,
          roasterOptions: coffeeBeansProvider.fetchCombinedRoasters(locale),
          nameOptions: coffeeBeansProvider.fetchAllDistinctNames(),
          originOptions: coffeeBeansProvider.fetchCombinedOrigins(locale),
          onRoasterChanged: (v) {
            if (_roasterController.text != v) {
              _roasterController.value = _roasterController.value.copyWith(
                text: v,
                selection: TextSelection.collapsed(offset: v.length),
                composing: TextRange.empty,
              );
              // Validation is automatically triggered by the listener
            }
          },
          onNameChanged: (v) {
            if (_nameController.text != v) {
              _nameController.value = _nameController.value.copyWith(
                text: v,
                selection: TextSelection.collapsed(offset: v.length),
                composing: TextRange.empty,
              );
              // Validation is automatically triggered by the listener
            }
          },
          onOriginChanged: (v) {
            if (_originController.text != v) {
              _originController.value = _originController.value.copyWith(
                text: v,
                selection: TextSelection.collapsed(offset: v.length),
                composing: TextRange.empty,
              );
              // Validation is automatically triggered by the listener
            }
          },
        ),
        SizedBox(height: spacing),

        // Cover photo card (hidden on web)
        if (!kIsWeb) _buildCoverPhotoCard(loc),
        if (!kIsWeb) SizedBox(height: spacing),

        // Optional Details Card
        Semantics(
          identifier: 'optionalSectionTitle',
          label: loc.optional,
          child: OptionalDetailsCard(
            // initial values
            variety: variety,
            region: region,
            farmer: _farmerController.text,
            farm: _farmController.text,
            processingMethod: processingMethod,
            roastLevel: roastLevel,
            tastingNotes: _tastingNotes,
            elevation: _elevationController.text.isNotEmpty
                ? int.tryParse(_elevationController.text)
                : null,
            cuppingScore: _cuppingScoreController.text.isNotEmpty
                ? double.tryParse(_cuppingScoreController.text)
                : null,
            tastingNotesPendingController: _tastingNotesPendingController,
            // options (as Futures)
            varietyOptions: coffeeBeansProvider.fetchAllDistinctVarieties(),
            regionOptions: coffeeBeansProvider.fetchAllDistinctRegions(),
            farmerOptions: coffeeBeansProvider.fetchAllDistinctFarmers(),
            farmOptions: coffeeBeansProvider.fetchAllDistinctFarms(),
            processingMethodOptions: coffeeBeansProvider
                .fetchCombinedProcessingMethods(locale),
            roastLevelOptions: coffeeBeansProvider
                .fetchAllDistinctRoastLevels(),
            tastingNotesOptions: coffeeBeansProvider.fetchCombinedTastingNotes(
              locale,
            ),
            // callbacks
            onVarietyChanged: (v) {
              variety = v;
              _updateUnsavedChanges();
              _validateForm();
            },
            onRegionChanged: (v) {
              region = v;
              _updateUnsavedChanges();
              _validateForm();
            },
            onFarmerChanged: (v) {
              final newText = v ?? '';
              if (_farmerController.text != newText) {
                _farmerController.value = _farmerController.value.copyWith(
                  text: newText,
                  selection: TextSelection.collapsed(offset: newText.length),
                  composing: TextRange.empty,
                );
              }
            },
            onFarmChanged: (v) {
              final newText = v ?? '';
              if (_farmController.text != newText) {
                _farmController.value = _farmController.value.copyWith(
                  text: newText,
                  selection: TextSelection.collapsed(offset: newText.length),
                  composing: TextRange.empty,
                );
              }
            },
            onProcessingMethodChanged: (v) {
              processingMethod = v;
              _updateUnsavedChanges();
              _validateForm();
            },
            onRoastLevelChanged: (v) {
              roastLevel = v;
              _updateUnsavedChanges();
              _validateForm();
            },
            onTastingNotesChanged: (tags) {
              _tastingNotes = tags;
              _updateUnsavedChanges();
              _validateForm();
            },
            onElevationChanged: (val) {
              final newText = val != null ? val.toString() : '';
              if (_elevationController.text != newText) {
                _elevationController.value = _elevationController.value
                    .copyWith(
                      text: newText,
                      selection: TextSelection.collapsed(
                        offset: newText.length,
                      ),
                      composing: TextRange.empty,
                    );
              }
            },
            onCuppingScoreChanged: (val) {
              final newText = val != null ? val.toString() : '';
              if (_cuppingScoreController.text != newText) {
                _cuppingScoreController.value = _cuppingScoreController.value
                    .copyWith(
                      text: newText,
                      selection: TextSelection.collapsed(
                        offset: newText.length,
                      ),
                      composing: TextRange.empty,
                    );
              }
            },
            packageWeightGrams: packageWeightGrams,
            onPackageWeightGramsChanged: (value) {
              packageWeightGrams = value;
              _updateUnsavedChanges();
              _validateForm();
            },
          ),
        ),
        SizedBox(height: spacing),

        // Dates Card
        DatesCard(
          key: _datesCardKey,
          harvestDate: harvestDate,
          roastDate: roastDate,
          roastDateRawText: _roastDateRawText,
          needsConfirmation: _roastDateNeedsConfirmation,
          onRoastDateConfirmed: _clearRoastDateConfirmation,
          onHarvestDateChanged: (d) {
            harvestDate = d;
            _updateUnsavedChanges();
            _validateForm();
          },
          onRoastDateChanged: (d) {
            roastDate = d;
            if (d != null) {
              _missingRoastDateQuestionPending = false;
            }
            _clearRoastDateConfirmation();
            _updateUnsavedChanges();
            _validateForm();
          },
        ),
        SizedBox(height: spacing),

        // Additional Notes Card
        AdditionalNotesCard(
          notes: _notesController.text,
          onNotesChanged: (v) {
            if (_notesController.text != v) {
              _notesController.value = _notesController.value.copyWith(
                text: v,
                selection: TextSelection.collapsed(offset: v.length),
                composing: TextRange.empty,
              );
            }
          },
          grindSize: _grindSizeController.text,
          grindSizeOptions: mergedGrindSizeSuggestions(
            brewHistoryGrinds: userStatProvider.fetchAllDistinctGrindSizes(),
            beanGrinds: coffeeBeansProvider.fetchAllDistinctGrindSizes(),
          ),
          onGrindSizeChanged: (v) {
            final newText = v ?? '';
            if (_grindSizeController.text != newText) {
              _grindSizeController.value = _grindSizeController.value.copyWith(
                text: newText,
                selection: TextSelection.collapsed(offset: newText.length),
                composing: TextRange.empty,
              );
            }
          },
        ),
        // Add extra padding at bottom to account for sticky action bar
        const SizedBox(height: 100),
      ],
    );
  }

  // Build layout for wide screens (two columns where appropriate)
  Widget _buildWideLayout(
    CoffeeBeansProvider coffeeBeansProvider,
    String locale,
    AppLocalizations loc,
    double spacing,
  ) {
    final userStatProvider = Provider.of<UserStatProvider>(
      context,
      listen: false,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!kIsWeb) ...[_buildAiScanButton(loc), SizedBox(height: spacing)],
        // Inline scan review (post-scan notice + roast-date attention +
        // optional cover choice). Always present in the tree so its
        // appearance after a scan never shifts the form cards below it —
        // a child-index change would remount them and re-run initState.
        ScanReviewSection(
          visible: _scanReviewVisible,
          roastDateRawText: _roastDateRawText,
          roastDateNeedsConfirmation: _roastDateNeedsConfirmation,
          onReviewRoastDate: _scrollToDatesCard,
          missingRoastDateQuestionPending: _missingRoastDateQuestionPending,
          onAddMissingRoastDate: _addMissingRoastDate,
          onMissingRoastDateDismissed: _dismissMissingRoastDateQuestion,
          coverCandidates: _showScanCoverChooser ? _lastOcrImages : null,
          onCoverSelected: _selectCoverFromScan,
          onCoverChoiceDismissed: _dismissScanCoverChooser,
          trailingSpacing: spacing,
        ),
        // Required Fields Card - always full width
        RequiredInfoCard(
          roaster: _roasterController.text,
          name: _nameController.text,
          origin: _originController.text,
          roasterOptions: coffeeBeansProvider.fetchCombinedRoasters(locale),
          nameOptions: coffeeBeansProvider.fetchAllDistinctNames(),
          originOptions: coffeeBeansProvider.fetchCombinedOrigins(locale),
          onRoasterChanged: (v) {
            if (_roasterController.text != v) {
              _roasterController.value = _roasterController.value.copyWith(
                text: v,
                selection: TextSelection.collapsed(offset: v.length),
                composing: TextRange.empty,
              );
              // Validation is automatically triggered by the listener
            }
          },
          onNameChanged: (v) {
            if (_nameController.text != v) {
              _nameController.value = _nameController.value.copyWith(
                text: v,
                selection: TextSelection.collapsed(offset: v.length),
                composing: TextRange.empty,
              );
              // Validation is automatically triggered by the listener
            }
          },
          onOriginChanged: (v) {
            if (_originController.text != v) {
              _originController.value = _originController.value.copyWith(
                text: v,
                selection: TextSelection.collapsed(offset: v.length),
                composing: TextRange.empty,
              );
              // Validation is automatically triggered by the listener
            }
          },
        ),
        SizedBox(height: spacing),

        // Cover photo card (hidden on web)
        if (!kIsWeb) _buildCoverPhotoCard(loc),
        if (!kIsWeb) SizedBox(height: spacing),

        // Two column layout for remaining cards
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Left column
            Expanded(
              child: Column(
                children: [
                  // Optional Details Card
                  Semantics(
                    identifier: 'optionalSectionTitle',
                    label: loc.optional,
                    child: OptionalDetailsCard(
                      // initial values
                      variety: variety,
                      region: region,
                      farmer: _farmerController.text,
                      farm: _farmController.text,
                      processingMethod: processingMethod,
                      roastLevel: roastLevel,
                      tastingNotes: _tastingNotes,
                      elevation: _elevationController.text.isNotEmpty
                          ? int.tryParse(_elevationController.text)
                          : null,
                      cuppingScore: _cuppingScoreController.text.isNotEmpty
                          ? double.tryParse(_cuppingScoreController.text)
                          : null,
                      tastingNotesPendingController:
                          _tastingNotesPendingController,
                      // options (as Futures)
                      varietyOptions: coffeeBeansProvider
                          .fetchAllDistinctVarieties(),
                      regionOptions: coffeeBeansProvider
                          .fetchAllDistinctRegions(),
                      farmerOptions: coffeeBeansProvider
                          .fetchAllDistinctFarmers(),
                      farmOptions: coffeeBeansProvider.fetchAllDistinctFarms(),
                      processingMethodOptions: coffeeBeansProvider
                          .fetchCombinedProcessingMethods(locale),
                      roastLevelOptions: coffeeBeansProvider
                          .fetchAllDistinctRoastLevels(),
                      tastingNotesOptions: coffeeBeansProvider
                          .fetchCombinedTastingNotes(locale),
                      // callbacks
                      onVarietyChanged: (v) {
                        variety = v;
                        _updateUnsavedChanges();
                        _validateForm();
                      },
                      onRegionChanged: (v) {
                        region = v;
                        _updateUnsavedChanges();
                        _validateForm();
                      },
                      onFarmerChanged: (v) {
                        final newText = v ?? '';
                        if (_farmerController.text != newText) {
                          _farmerController.value = _farmerController.value
                              .copyWith(
                                text: newText,
                                selection: TextSelection.collapsed(
                                  offset: newText.length,
                                ),
                                composing: TextRange.empty,
                              );
                        }
                      },
                      onFarmChanged: (v) {
                        final newText = v ?? '';
                        if (_farmController.text != newText) {
                          _farmController.value = _farmController.value
                              .copyWith(
                                text: newText,
                                selection: TextSelection.collapsed(
                                  offset: newText.length,
                                ),
                                composing: TextRange.empty,
                              );
                        }
                      },
                      onProcessingMethodChanged: (v) {
                        processingMethod = v;
                        _updateUnsavedChanges();
                        _validateForm();
                      },
                      onRoastLevelChanged: (v) {
                        roastLevel = v;
                        _updateUnsavedChanges();
                        _validateForm();
                      },
                      onTastingNotesChanged: (tags) {
                        _tastingNotes = tags;
                        _updateUnsavedChanges();
                        _validateForm();
                      },
                      onElevationChanged: (val) {
                        final newText = val != null ? val.toString() : '';
                        if (_elevationController.text != newText) {
                          _elevationController.value = _elevationController
                              .value
                              .copyWith(
                                text: newText,
                                selection: TextSelection.collapsed(
                                  offset: newText.length,
                                ),
                                composing: TextRange.empty,
                              );
                        }
                      },
                      onCuppingScoreChanged: (val) {
                        final newText = val != null ? val.toString() : '';
                        if (_cuppingScoreController.text != newText) {
                          _cuppingScoreController.value =
                              _cuppingScoreController.value.copyWith(
                                text: newText,
                                selection: TextSelection.collapsed(
                                  offset: newText.length,
                                ),
                                composing: TextRange.empty,
                              );
                        }
                      },
                      packageWeightGrams: packageWeightGrams,
                      onPackageWeightGramsChanged: (value) {
                        packageWeightGrams = value;
                        _updateUnsavedChanges();
                        _validateForm();
                      },
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(width: spacing),
            // Right column
            Expanded(
              child: Column(
                children: [
                  // Dates Card
                  DatesCard(
                    key: _datesCardKey,
                    harvestDate: harvestDate,
                    roastDate: roastDate,
                    roastDateRawText: _roastDateRawText,
                    needsConfirmation: _roastDateNeedsConfirmation,
                    onRoastDateConfirmed: _clearRoastDateConfirmation,
                    onHarvestDateChanged: (d) {
                      harvestDate = d;
                      _updateUnsavedChanges();
                      _validateForm();
                    },
                    onRoastDateChanged: (d) {
                      roastDate = d;
                      if (d != null) {
                        _missingRoastDateQuestionPending = false;
                      }
                      _clearRoastDateConfirmation();
                      _updateUnsavedChanges();
                      _validateForm();
                    },
                  ),
                  SizedBox(height: spacing),
                  // Additional Notes Card
                  AdditionalNotesCard(
                    notes: _notesController.text,
                    onNotesChanged: (v) {
                      if (_notesController.text != v) {
                        _notesController.value = _notesController.value
                            .copyWith(
                              text: v,
                              selection: TextSelection.collapsed(
                                offset: v.length,
                              ),
                              composing: TextRange.empty,
                            );
                      }
                    },
                    grindSize: _grindSizeController.text,
                    grindSizeOptions: mergedGrindSizeSuggestions(
                      brewHistoryGrinds: userStatProvider
                          .fetchAllDistinctGrindSizes(),
                      beanGrinds: coffeeBeansProvider
                          .fetchAllDistinctGrindSizes(),
                    ),
                    onGrindSizeChanged: (v) {
                      final newText = v ?? '';
                      if (_grindSizeController.text != newText) {
                        _grindSizeController.value = _grindSizeController.value
                            .copyWith(
                              text: newText,
                              selection: TextSelection.collapsed(
                                offset: newText.length,
                              ),
                              composing: TextRange.empty,
                            );
                      }
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
        // Add extra padding at bottom to account for sticky action bar
        const SizedBox(height: 100),
      ],
    );
  }
}
