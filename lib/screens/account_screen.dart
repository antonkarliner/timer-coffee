import 'package:auto_route/auto_route.dart';
import 'package:coffee_timer/config/moderation_surfaces.dart';
import 'package:coffee_timer/config/supabase_endpoint_resolver.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:coffee_timer/providers/database_provider.dart';
import 'package:flutter/foundation.dart'; // Import for compute
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:coffee_timer/l10n/app_localizations.dart'; // For localization
import 'dart:async';
import 'dart:convert'; // For base64 encoding
import 'package:image_picker/image_picker.dart';
import 'package:image_cropper/image_cropper.dart';
import 'package:image/image.dart' as img; // Use prefix to avoid conflicts
import '../app_router.gr.dart';
import '../database/account_data_store.dart';
import '../database/device_library_removal.dart';
import '../widgets/account/library_status_banner.dart';
import '../widgets/account/sign_out_options.dart';
import '../providers/recommendation_provider.dart';
import '../services/account_identity_service.dart';
import '../services/analytics_service.dart';
import '../services/feature_flags/feature_flags_repository.dart';
import '../services/notification_service.dart';
import '../theme/design_tokens.dart';
import '../widgets/confirm_delete_dialog.dart';
import '../utils/app_logger.dart'; // Import AppLogger
import '../widgets/app_bar_title.dart';
import '../widgets/base_buttons.dart';
import '../widgets/account/sign_in_methods_section.dart';
import '../widgets/account/account_identity.dart';
import '../widgets/fields/labeled_field.dart';
import '../widgets/settings/settings_list.dart';

// --- Top-level function for image processing in isolate ---
Future<Uint8List> _processImageIsolate(Uint8List imageBytes) async {
  img.Image? image = img.decodeImage(imageBytes);
  if (image == null) {
    throw Exception("Failed to decode image");
  }
  // Resize
  img.Image resizedImage = img.copyResize(image, width: 200, height: 200);
  // Encode to JPG instead of WebP
  return Uint8List.fromList(
    img.encodeJpg(resizedImage, quality: 85),
  ); // Use encodeJpg
}
// --- End top-level function ---

enum _ProfileLoadError { userNotFound, cachedData }

/// Reason reported with `account_deletion_failed`: `server` when the deletion
/// edge function itself rejected the request — supabase throws
/// [FunctionException] for non-2xx responses — and `error` for everything
/// else (network, auth, …). Enumerated values only; the event never carries
/// the error text. Pure, so the classification is unit-testable without a
/// live Supabase.
@visibleForTesting
String accountDeletionFailureReason(Object error) =>
    error is FunctionException ? 'server' : 'error';

/// The upload path is derived from the signed-in owner. A retry also succeeds
/// if Storage removed the bytes but the previous profile update failed.
Future<void> removeAccountPicture(SupabaseClient client, String ownerId) async {
  final pictures = client.storage.from('user-profile-pictures');
  await pictures.remove([ownerId]);
  if (await pictures.exists(ownerId)) {
    throw StateError('Profile picture removal was not confirmed');
  }
  await client.from('user_public_profiles').update({'profile_picture_url': null})
      .eq('user_id', ownerId).select('user_id').single();
}

@RoutePage()
class AccountScreen extends StatefulWidget {
  final String userId;
  const AccountScreen({super.key, @PathParam('userId') required this.userId});

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  String? _displayName;
  String? _profilePictureUrl;
  bool _isLoading = true;
  _ProfileLoadError? _profileLoadError;
  bool _isEditMode = false; // State variable for edit mode

  // Default avatar URL
  final String _defaultAvatarUrl =
      'https://mprokbemdullwezwwscn.supabase.co/storage/v1/object/public/user-profile-pictures//avatar_default.webp';

  String? _profileOwner;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final user = context.watch<AccountDataStore?>()?.auth.currentUser;
    if (user == null || user.isAnonymous || user.id != widget.userId) {
      _profileOwner = null;
      _displayName = null;
      _profilePictureUrl = null;
      _isLoading = false;
      _profileLoadError = _ProfileLoadError.userNotFound;
    } else if (_profileOwner != user.id) {
      _profileOwner = user.id;
      _loadUserProfile();
    }
  }

  Future<void> _loadUserProfile() async {
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _profileLoadError = null;
    });

    final supabase = Supabase.instance.client;
    final userId = Supabase.instance.client.auth.currentUser?.id ?? '';

    if (userId.isEmpty) {
      // Should not happen if screen is protected, but handle defensively
      if (mounted) {
        setState(() {
          _isLoading = false;
          _profileLoadError = _ProfileLoadError.userNotFound;
        });
      }
      return;
    }

    final dbProvider = Provider.of<DatabaseProvider>(context, listen: false);
    final prefs = await SharedPreferences.getInstance();

    try {
      // Ensure profile exists or create default (only for current user)
      // If you want to allow editing only for current user, check here
      await dbProvider.ensureUserProfileExists(userId);

      // Attempt to fetch from Supabase
      final response = await supabase
          .from('user_public_profiles')
          .select('display_name, profile_picture_url')
          .eq('user_id', userId)
          .maybeSingle();

      if (supabase.auth.currentUser?.id != userId) return;
      if (response != null) {
        _displayName = response['display_name'] as String?;
        _profilePictureUrl = response['profile_picture_url'] as String?;

        await writeDisplayNameCache(prefs, userId, _displayName);
        if (_profilePictureUrl != null) {
          await prefs.setString('user_profile_picture_url_$userId', _profilePictureUrl!);
        } else {
          await prefs.remove('user_profile_picture_url_$userId');
        }
      } else {
        // Fetch failed, try loading from SharedPreferences (only for current user)
        _displayName = readTrustedDisplayName(prefs, userId);
        _profilePictureUrl = prefs.getString('user_profile_picture_url_$userId');
      }
    } catch (e) {
      if (_profileOwner != userId) return;
      AppLogger.error("Error loading profile", errorObject: e);
      // Load from SharedPreferences on error (only for current user)
      _displayName = readTrustedDisplayName(prefs, userId);
      _profilePictureUrl = prefs.getString('user_profile_picture_url_$userId');
      _profileLoadError = _ProfileLoadError.cachedData;
    } finally {
      if (mounted && _profileOwner == userId) {
        setState(() {
          _displayName ??= 'User-${userId.substring(0, 5)}';
          _profilePictureUrl ??= _defaultAvatarUrl;
          _isLoading = false;
        });
      }
    }
  }

  // --- Edit Display Name ---
  Future<void> _showEditDisplayNameDialog() async {
    final l10n = AppLocalizations.of(context)!;
    final TextEditingController nameController = TextEditingController(
      text: _displayName,
    );
    final formKey = GlobalKey<FormState>(); // For validation

    final String? newName = await showDialog<String>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text(l10n.editDisplayNameTitle), // Use localization
          content: Form(
            key: formKey,
            child: LabeledField(
              label: '',
              hintText: l10n.displayNameHint, // Use localization
              controller: nameController,
              autofocus: true,
              textCapitalization: TextCapitalization.none,
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return l10n.displayNameEmptyError; // Use localization
                }
                if (value.length > 50) {
                  // Example length limit
                  return l10n.displayNameTooLongError; // Use localization
                }
                return null;
              },
            ),
          ),
          actions: [
            AppTextButton(
              label: l10n.cancel,
              onPressed: () => Navigator.pop(context),
              isFullWidth: false,
              height: AppButton.heightSmall,
              padding: AppButton.paddingSmall,
            ),
            AppTextButton(
              label: l10n.save,
              onPressed: () {
                if (formKey.currentState!.validate()) {
                  Navigator.pop(context, nameController.text.trim());
                }
              },
              isFullWidth: false,
              height: AppButton.heightSmall,
              padding: AppButton.paddingSmall,
            ),
          ],
        );
      },
    );

    if (newName != null && newName != _displayName) {
      await _updateDisplayName(newName);
    }
  }

  Future<void> _updateDisplayName(String newName) async {
    if (!mounted) return;
    final l10n = AppLocalizations.of(context)!;
    final scaffoldMessenger = ScaffoldMessenger.of(context);
    final supabase = Supabase.instance.client;
    final userId = Supabase.instance.client.auth.currentUser?.id ?? '';

    if (userId.isEmpty) {
      scaffoldMessenger.showSnackBar(
        SnackBar(content: Text(l10n.errorUserNotLoggedIn)),
      ); // Use localization
      return;
    }

    setState(() => _isLoading = true); // Show loading indicator

    // Set when this attempt already reported its `profile_updated` outcome,
    // so exactly one event is emitted per attempt.
    var reported = false;

    try {
      // 1. Moderation Check
      AppLogger.debug("Calling content moderation for display name...");
      final moderationResponse = await supabase.functions.invoke(
        'content-moderation',
        body: {'text': newName, 'surface': ModerationSurfaces.displayName},
      );

      AppLogger.debug(
        "Moderation response status: ${moderationResponse.status}",
      );
      AppLogger.debug("Moderation response data: ${moderationResponse.data}");

      if (moderationResponse.status != 200 || moderationResponse.data == null) {
        throw Exception(l10n.moderationErrorFunction); // Use localization
      }

      final moderationResult = moderationResponse.data as Map<String, dynamic>;
      if (moderationResult['safe'] != true) {
        final reason =
            moderationResult['reason'] as String? ??
            l10n.moderationReasonDefault;
        setState(() => _isLoading = false);
        AnalyticsService.maybeInstance?.track(
          'profile_updated',
          properties: const {
            'field': 'display_name',
            'action': 'set',
            'result': 'moderation_rejected',
          },
        );
        reported = true;
        if (mounted) {
          await showDialog<void>(
            context: context,
            builder: (dialogContext) => AlertDialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadius.card),
              ),
              title: Text(l10n.moderationDisplayNameFailedTitle),
              content: Text(l10n.moderationDisplayNameFailedBody(reason)),
              actions: [
                AppTextButton(
                  label: l10n.moderationRulesLearnMore,
                  onPressed: () {
                    Navigator.of(dialogContext).pop();
                    context.router.push(InfoRoute(section: 'moderation'));
                  },
                  isFullWidth: false,
                  height: AppButton.heightMedium,
                  padding: AppButton.paddingMedium,
                ),
                AppElevatedButton(
                  label: l10n.ok,
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  isFullWidth: false,
                  height: AppButton.heightMedium,
                  padding: AppButton.paddingMedium,
                ),
              ],
            ),
          );
        }
        return;
      }
      AppLogger.debug("Moderation passed for display name.");

      // 2. Update Supabase
      await supabase
          .from('user_public_profiles')
          .update({'display_name': newName})
          .eq('user_id', userId);

      AnalyticsService.maybeInstance?.track(
        'profile_updated',
        properties: const {
          'field': 'display_name',
          'action': 'set',
          'result': 'ok',
        },
      );
      reported = true;

      // 3. Update SharedPreferences
      final prefs = await SharedPreferences.getInstance();
      await writeDisplayNameCache(prefs, userId, newName);

      // 4. Update local state
      if (mounted) {
        setState(() {
          _displayName = newName;
          _profileLoadError = null; // Clear previous errors
        });
        scaffoldMessenger.showSnackBar(
          SnackBar(content: Text(l10n.displayNameUpdateSuccess)),
        ); // Use localization
      }
    } catch (e) {
      if (!reported) {
        AnalyticsService.maybeInstance?.track(
          'profile_updated',
          properties: const {
            'field': 'display_name',
            'action': 'set',
            'result': 'error',
          },
        );
      }
      AppLogger.error("Error updating display name", errorObject: e);
      if (mounted) {
        scaffoldMessenger.showSnackBar(
          SnackBar(content: Text(l10n.displayNameUpdateError(e.toString()))),
        ); // Use localization
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false); // Hide loading indicator
      }
    }
  }
  // --- End Edit Display Name ---

  // --- Edit Profile Picture ---
  Future<void> _pickAndCropImage() async {
    final l10n = AppLocalizations.of(context)!;
    final scaffoldMessenger = ScaffoldMessenger.of(context);

    try {
      final ImagePicker picker = ImagePicker();
      // Pick an image
      final XFile? pickedFile = await picker.pickImage(
        source: ImageSource.gallery,
      );

      if (pickedFile == null) return; // User cancelled
      if (!mounted) return;

      // Crop the image
      final CroppedFile? croppedFile = await ImageCropper().cropImage(
        sourcePath: pickedFile.path,
        aspectRatio: const CropAspectRatio(ratioX: 1, ratioY: 1), // Square
        uiSettings: [
          AndroidUiSettings(
            toolbarTitle: l10n.edit, // Use localization
            toolbarColor: Theme.of(context).primaryColor,
            toolbarWidgetColor: Colors.white,
            initAspectRatio: CropAspectRatioPreset.square,
            lockAspectRatio: true,
          ),
          IOSUiSettings(
            title: l10n.edit, // Use localization
            aspectRatioLockEnabled: true,
            resetAspectRatioEnabled: false,
            aspectRatioPickerButtonHidden: true,
            rectX: 1.0, // Ensure square aspect ratio
            rectY: 1.0,
          ),
          // Simplify WebUiSettings - remove problematic parameters
          WebUiSettings(context: context),
        ],
      );

      if (croppedFile == null) return; // User cancelled cropping

      // Process and upload
      await _processAndUploadImage(croppedFile);
    } catch (e) {
      AppLogger.error("Error picking/cropping image", errorObject: e);
      if (mounted) {
        scaffoldMessenger.showSnackBar(
          SnackBar(content: Text(l10n.updatePictureError)),
        ); // Use localization
      }
    }
  }

  Future<void> _processAndUploadImage(CroppedFile croppedFile) async {
    if (!mounted) return;
    final l10n = AppLocalizations.of(context)!;
    final scaffoldMessenger = ScaffoldMessenger.of(context);
    final supabase = Supabase.instance.client;
    final userId = Supabase.instance.client.auth.currentUser?.id ?? '';

    if (userId.isEmpty) {
      scaffoldMessenger.showSnackBar(
        SnackBar(content: Text(l10n.errorUserNotLoggedIn)),
      ); // Use localization
      return;
    }

    setState(() => _isLoading = true);

    // Set when this attempt already reported its `profile_updated` outcome,
    // so exactly one event is emitted per attempt (the moderation-unsafe
    // branch below throws into the shared catch).
    var reported = false;

    try {
      // Read bytes
      final imageBytes = await croppedFile.readAsBytes();

      // Decode, Resize, Encode to JPG (using compute for heavy task)
      // Use the top-level function _processImageIsolate with compute
      final Uint8List jpgBytes = await compute(
        _processImageIsolate,
        imageBytes,
      );

      // Encode to Base64 for moderation
      final String base64Image = base64Encode(jpgBytes);

      // Moderation Check
      AppLogger.debug("Calling content moderation for profile picture...");
      final moderationResponse = await supabase.functions.invoke(
        'content-moderation',
        body: {'imageBase64': base64Image}, // Send base64 image
      );

      AppLogger.debug(
        "Moderation response status: ${moderationResponse.status}",
      );
      AppLogger.debug("Moderation response data: ${moderationResponse.data}");

      if (moderationResponse.status != 200 || moderationResponse.data == null) {
        throw Exception(l10n.moderationErrorFunction); // Use localization
      }

      final moderationResult = moderationResponse.data as Map<String, dynamic>;
      if (moderationResult['safe'] != true) {
        AnalyticsService.maybeInstance?.track(
          'profile_updated',
          properties: const {
            'field': 'photo',
            'action': 'set',
            'result': 'moderation_rejected',
          },
        );
        reported = true;
        if (mounted) {
          scaffoldMessenger.showSnackBar(
            SnackBar(content: Text(l10n.profilePhotoRejected)),
          );
        }
        return;
      }
      AppLogger.debug("Moderation passed for profile picture.");

      // Upload JPG bytes to Supabase Storage
      final imagePath = userId; // Use user ID as file name
      await supabase.storage
          .from('user-profile-pictures')
          .uploadBinary(
            imagePath,
            jpgBytes, // Upload JPG bytes
            fileOptions: const FileOptions(
              cacheControl: '3600', // Optional: Cache control
              upsert: true, // Overwrite existing file
              contentType: 'image/jpeg', // Specify content type as JPEG
            ),
          );

      // Get Public URL
      final imageUrlResponse = supabase.storage
          .from('user-profile-pictures')
          .getPublicUrl(imagePath);
      // Canonicalize to the direct Supabase host before persisting, so a
      // proxy-region user never writes an api.timer.coffee URL into shared data.
      final newImageUrl = SupabaseEndpointResolver.canonicalizeStorageUrl(
        imageUrlResponse,
      );

      // Update Supabase DB
      await supabase
          .from('user_public_profiles')
          .update({'profile_picture_url': newImageUrl})
          .eq('user_id', userId);

      // Update SharedPreferences
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('user_profile_picture_url_$userId', newImageUrl);

      AnalyticsService.maybeInstance?.track(
        'profile_updated',
        properties: const {
          'field': 'photo',
          'action': 'set',
          'result': 'ok',
        },
      );
      reported = true;

      // Update local state
      if (mounted) {
        setState(() {
          _profilePictureUrl = newImageUrl;
          _profileLoadError = null;
        });
        scaffoldMessenger.showSnackBar(
          SnackBar(content: Text(l10n.updatePictureSuccess)),
        ); // Use localization
      }
    } catch (e) {
      if (!reported) {
        AnalyticsService.maybeInstance?.track(
          'profile_updated',
          properties: const {
            'field': 'photo',
            'action': 'set',
            'result': 'error',
          },
        );
      }
      AppLogger.error("Error processing/uploading image", errorObject: e);
      if (mounted) {
        scaffoldMessenger.showSnackBar(
          SnackBar(content: Text(l10n.updatePictureError)),
        ); // Use localization
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }
  // --- End Edit Profile Picture ---

  // --- Delete Profile Picture ---
  Future<void> _confirmAndDeletePicture() async {
    final l10n = AppLocalizations.of(context)!;
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.deletePictureConfirmationTitle), // Use localization
        content: Text(l10n.deletePictureConfirmationBody), // Use localization
        actions: [
          AppTextButton(
            label: l10n.cancel,
            onPressed: () => Navigator.pop(context, false),
            isFullWidth: false,
            height: AppButton.heightSmall,
            padding: AppButton.paddingSmall,
          ),
          AppTextButton(
            label: l10n.delete,
            onPressed: () => Navigator.pop(context, true),
            isFullWidth: false,
            height: AppButton.heightSmall,
            padding: AppButton.paddingSmall,
            foregroundColor: Colors.red,
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await _deletePicture();
    }
  }

  Future<void> _showSignOutConfirmation() async {
    final l10n = AppLocalizations.of(context)!;
    if (_isLoading) return;
    final store = context.read<AccountDataStore>();
    final owner = store.localOwnerId;
    if (owner == null || owner != widget.userId) return;
    try {
      final choice = await showDeviceSignOutOptions(
        context,
        countUnconfirmed: () async {
          try {
            return await store.unconfirmedLibraryRecords(owner);
          } finally {
            if (mounted) setState(() => _isLoading = false);
          }
        },
        countRecords: store.currentUserId == owner
            ? () async {
                if (mounted) setState(() => _isLoading = true);
                return store.libraryRemovalSummary(owner);
              }
            : null,
      );
      if (!mounted || choice == null || store.localOwnerId != owner) return;
      await _signOut(store, owner, choice);
    } catch (error) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.errorSigningOut(error.toString()))),
      );
    }
  }

  Future<void> _deletePicture() async {
    if (!mounted) return;
    final l10n = AppLocalizations.of(context)!;
    final scaffoldMessenger = ScaffoldMessenger.of(context);
    final supabase = Supabase.instance.client;
    final userId = Supabase.instance.client.auth.currentUser?.id ?? '';

    if (userId.isEmpty) {
      scaffoldMessenger.showSnackBar(
        SnackBar(content: Text(l10n.errorUserNotLoggedIn)),
      ); // Use localization
      return;
    }

    setState(() => _isLoading = true);

    try {
      await removeAccountPicture(supabase, userId);

      // Update SharedPreferences
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('user_profile_picture_url_$userId');

      AnalyticsService.maybeInstance?.track(
        'profile_updated',
        properties: const {
          'field': 'photo',
          'action': 'removed',
          'result': 'ok',
        },
      );

      // Update local state
      if (mounted) {
        setState(() {
          _profilePictureUrl = _defaultAvatarUrl; // Revert to default
          _profileLoadError = null;
        });
        scaffoldMessenger.showSnackBar(
          SnackBar(content: Text(l10n.deletePictureSuccess)),
        ); // Use localization
      }
    } catch (e) {
      AnalyticsService.maybeInstance?.track(
        'profile_updated',
        properties: const {
          'field': 'photo',
          'action': 'removed',
          'result': 'error',
        },
      );
      AppLogger.error("Error deleting picture", errorObject: e);
      if (mounted) {
        scaffoldMessenger.showSnackBar(
          SnackBar(content: Text(l10n.deletePictureError(e.toString()))),
        ); // Use localization
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }
  // --- End Delete Profile Picture ---

  // --- Sign Out ---
  Future<void> _signOut(
    AccountDataStore store,
    String owner,
    DeviceSignOut choice,
  ) async {
    if (!mounted) return;
    final router = context.router;
    setState(() => _isLoading = true);
    try {
      await store.beginExplicitSignOut();
      if (choice == DeviceSignOut.remove) {
        await store.prepareLibraryRemoval(owner);
      }
      if (store.currentUserId == owner) {
        // Detach the push token while this account is still authenticated.
        await NotificationService.instance.fcm.signOutAfterDetaching(() async {
          if (store.currentUserId != owner) return;
          try {
            await store.auth.signOut();
          } catch (_) {
            // The SDK can clear the local session before remote revocation
            // fails. Finish the confirmed local operation in that case.
            if (store.currentUserId == owner) rethrow;
          }
        });
      } else {
        // An interrupted account already has no remote session. Switch the
        // library immediately, including when guest creation is offline.
        await store.observeAuthState();
      }
    } catch (_) {
      if (store.currentUserId == owner) {
        if (choice == DeviceSignOut.remove) {
          await store.cancelLibraryRemoval(owner);
        }
        await store.cancelExplicitSignOut();
      }
      rethrow;
    }
    if (choice == DeviceSignOut.remove) {
      await store.removeLibraryFromDevice(owner);
    }
    final prefs = store.prefs;
    if (prefs.getString('user_profile_picture_user_id') == owner) {
      await prefs.remove('user_profile_picture_url');
      await prefs.remove('user_profile_picture_user_id');
    }
    AnalyticsService.maybeInstance?.track('signed_out');
    if (store.currentUserId == null) {
      try {
        await store.startAnonymousSession();
      } catch (error) {
        AppLogger.warning(
          'Continuing in the offline guest library',
          errorObject: error,
        );
      }
    }
    if (mounted) router.navigate(const HubHomeRoute());
  }
  // --- End Sign Out ---

  // --- Delete Account ---
  void _showDeleteAccountConfirmation() {
    showDialog<bool>(
      context: context,
      builder: (BuildContext context) {
        return ConfirmDeleteDialog(
          title: AppLocalizations.of(context)!.deleteAccountTitle,
          content: AppLocalizations.of(context)!.deleteAccountWarning,
          confirmLabel: AppLocalizations.of(context)!.deleteAccount,
          cancelLabel: AppLocalizations.of(context)!.cancel,
        );
      },
    ).then((confirmed) {
      if (confirmed == true) {
        _deleteAccount();
      }
    });
  }

  Future<void> _deleteAccount() async {
    if (!mounted) return;
    final l10n = AppLocalizations.of(context)!;
    final userId = Supabase.instance.client.auth.currentUser?.id ?? '';

    final store = context.read<AccountDataStore>();
    if (userId != widget.userId || userId.isEmpty) return;
    bool deleted = false;

    // Set when this attempt already reported its outcome, so exactly one
    // event is emitted per attempt (the non-200 branch below throws into the
    // shared catch).
    var reported = false;

    try {
      await store.beginExplicitSignOut();
      if (store.currentUserId != userId) return;
      // Delete server-side data while the user's JWT is still available.
      final response = await Supabase.instance.client.functions.invoke(
        'clean-before-deletion',
        body: {'user_id': userId},
      );

      if (response.status != 200) {
        AnalyticsService.maybeInstance?.track(
          'account_deletion_failed',
          properties: const {'reason': 'server'},
        );
        reported = true;
        throw Exception('Failed to clean user data: ${response.data}');
      }

      deleted = true;
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove(RecommendationProvider.savedKey(userId));
      } catch (error) {
        AppLogger.warning('Could not clear local coffee bookmarks');
      }
      AnalyticsService.maybeInstance?.track('account_deleted');
      reported = true;

      // The user no longer exists after successful deletion, so a remote
      // sign-out failure must not prevent creation of a new anonymous session.
      try {
        if (store.currentUserId == userId) await store.auth.signOut();
      } catch (e) {
        AppLogger.error(
          'Error signing out after account deletion',
          errorObject: e,
        );
      }

      if (store.currentUserId == null) await store.startAnonymousSession();

      if (!mounted) return;
      // Note: We don't update state here since this screen will be popped

      // Show success message
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(l10n.accountDeleted)));

      // Navigate back to root after successful deletion
      context.router.popUntilRoot();
    } catch (e) {
      if (!deleted && store.currentUserId == userId) {
        await store.cancelExplicitSignOut();
      }
      if (!reported) {
        AnalyticsService.maybeInstance?.track(
          'account_deletion_failed',
          properties: {'reason': accountDeletionFailureReason(e)},
        );
      }
      // Show error
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(l10n.accountDeletionError)));
    }
  }
  // --- End Delete Account ---

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!; // Define l10n here
    final errorMessage = switch (_profileLoadError) {
      _ProfileLoadError.userNotFound => l10n.userNotFound,
      _ProfileLoadError.cachedData => l10n.profileLoadCached,
      null => null,
    };

    final store = context.watch<AccountDataStore?>();
    if (store?.needsSignIn == true || store?.needsAccountSelection == true) {
      return Scaffold(
        appBar: AppBar(
          title: AppBarTitle(text: l10n.account, icon: Icons.person_outline),
        ),
        body: ListView(
          children: [
            const LibraryStatusBanner(),
            if (store!.needsSignIn)
              SettingsSection(
                children: [
                  SettingsActionRow(
                    identifier: 'accountSignOutRow',
                    title: l10n.signOut,
                    onTap: _showSignOutConfirmation,
                  ),
                ],
              ),
          ],
        ),
      );
    }
    // Use loading state
    if (_isLoading) {
      return Scaffold(
        appBar: AppBar(
          title: AppBarTitle(text: l10n.account, icon: Icons.person_outline),
        ),
        body: const Column(
          children: [
            LibraryStatusBanner(),
            Expanded(child: Center(child: CircularProgressIndicator())),
          ],
        ),
      );
    }

    // Show error if any
    if (errorMessage != null && _displayName == null) {
      // Only show full error if no data at all
      return Scaffold(
        appBar: AppBar(
          title: AppBarTitle(text: l10n.account, icon: Icons.person_outline),
        ),
        body: ListView(
          children: [
            const LibraryStatusBanner(),
            Center(child: Text(errorMessage)),
          ],
        ),
      );
    }

    // Main content
    // The taste profile row follows the same availability rule as the
    // suggestions section on the Privacy & data page: the build-time debug
    // switch or the feature flag, and then the provider, only when available.
    final suggestionsAvailable =
        const bool.fromEnvironment('FOR_YOU_DEBUG') ||
        (context.watch<Map<String, bool>?>()?[FeatureFlagKeys
                .beanRecommendations] ??
            false);
    final recommendations = suggestionsAvailable
        ? context.watch<RecommendationProvider>()
        : null;

    return Scaffold(
      appBar: AppBar(
        title: AppBarTitle(text: l10n.account, icon: Icons.person_outline),
        actions: [
          // Add Edit/Done button to AppBar
          IconButton(
            icon: Icon(_isEditMode ? Icons.check : Icons.edit),
            tooltip: _isEditMode ? l10n.save : l10n.edit, // Use localization
            onPressed: () {
              setState(() {
                _isEditMode = !_isEditMode;
              });
            },
          ),
        ],
      ),
      body: AccountScreenBody(
        displayName: _displayName,
        profilePictureUrl: _profilePictureUrl,
        defaultAvatarUrl: _defaultAvatarUrl,
        isEditMode: _isEditMode,
        onEditName: _showEditDisplayNameDialog,
        onEditPicture: _pickAndCropImage,
        onDeletePicture: _confirmAndDeletePicture,
        onSignOut: _showSignOutConfirmation,
        onDeleteAccount: _showDeleteAccountConfirmation,
        onOpenTasteProfile:
            recommendations != null && !recommendations.optedOut
            ? () => unawaited(_openTasteProfile(recommendations))
            : null,
      ),
    );
  }

  Future<void> _openTasteProfile(RecommendationProvider recommendations) async {
    final localeTag = Localizations.localeOf(context).toLanguageTag();
    await context.router.push(const TasteProfileRoute());
    final tag = mounted
        ? Localizations.localeOf(context).toLanguageTag()
        : localeTag;
    unawaited(recommendations.ensureLoaded(tag));
  }
}

/// The signed-in Account page — the centred profile header, the sign-in
/// methods and the sign-out / delete-account rows, on the Settings grammar.
///
/// Extracted from [_AccountScreenState.build] so widget tests can pump the
/// real layout without a live Supabase session; the state class only wires
/// its profile state and handlers into it.
@visibleForTesting
class AccountScreenBody extends StatelessWidget {
  const AccountScreenBody({
    super.key,
    required this.displayName,
    required this.profilePictureUrl,
    required this.defaultAvatarUrl,
    required this.isEditMode,
    required this.onEditName,
    required this.onEditPicture,
    required this.onDeletePicture,
    required this.onSignOut,
    required this.onDeleteAccount,
    this.onOpenTasteProfile,
    this.signInMethodsService,
  });

  final String? displayName;
  final String? profilePictureUrl;
  final String defaultAvatarUrl;
  final bool isEditMode;
  final VoidCallback onEditName;
  final VoidCallback onEditPicture;
  final VoidCallback onDeletePicture;
  final VoidCallback onSignOut;
  final VoidCallback onDeleteAccount;

  /// Opens the taste profile screen; null when bean suggestions are
  /// unavailable or opted out (then the row is an empty slot).
  final VoidCallback? onOpenTasteProfile;

  /// Test seam: forwarded to [SignInMethodsSection], whose default constructs
  /// the real service and needs a live Supabase.
  final AccountIdentityService? signInMethodsService;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colorScheme = Theme.of(context).colorScheme;
    // As in SettingsPageScaffold: the last section must not end under the
    // home indicator.
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return ListView(
      padding: EdgeInsetsDirectional.only(
        bottom: bottomInset + AppSpacing.base,
      ),
      children: [
        const LibraryStatusBanner(),
        // Profile header, centred.
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(
            AppSpacing.base,
            AppSpacing.lg,
            AppSpacing.base,
            0,
          ),
          child: Column(
            children: [
              Stack(
                alignment: Alignment.bottomRight,
                children: [
                  CircleAvatar(
                    radius: 60,
                    backgroundColor: colorScheme.surfaceContainerHighest,
                    child: ClipOval(
                      child: CachedNetworkImage(
                        imageUrl: SupabaseEndpointResolver.localizeStorageUrl(
                          profilePictureUrl ?? defaultAvatarUrl,
                        ),
                        placeholder: (context, url) => const Center(
                          child: CircularProgressIndicator(),
                        ),
                        errorWidget: (context, url, error) => Icon(
                          Icons.person,
                          size: 60,
                          color: colorScheme.onSurfaceVariant,
                        ),
                        fit: BoxFit.cover,
                        width: 120,
                        height: 120,
                      ),
                    ),
                  ),
                  // Edit Avatar Button - Conditionally visible
                  if (isEditMode)
                    Container(
                      margin: const EdgeInsets.all(AppSpacing.xs),
                      decoration: BoxDecoration(
                        color: colorScheme.surfaceContainerHighest,
                        shape: BoxShape.circle,
                      ),
                      child: IconButton(
                        icon: Icon(
                          Icons.edit,
                          size: 20, // Smaller icon
                          color: colorScheme.onSurface,
                        ),
                        padding: EdgeInsets.zero, // Remove default padding
                        constraints:
                            const BoxConstraints(), // Remove default constraints
                        tooltip: l10n.edit, // Use localization
                        onPressed: onEditPicture,
                      ),
                    ),
                  // Delete Avatar Button - Conditionally visible
                  if (isEditMode &&
                      profilePictureUrl != null &&
                      profilePictureUrl != defaultAvatarUrl)
                    Positioned(
                      left: 0,
                      bottom: 0,
                      child: IconButton(
                        icon: CircleAvatar(
                          radius: 20,
                          backgroundColor: colorScheme.error,
                          child: Icon(
                            Icons.delete,
                            size: 20,
                            color: colorScheme.onError,
                          ),
                        ),
                        onPressed: onDeletePicture,
                        tooltip:
                            l10n.deletePictureTooltip, // Use localization
                      ),
                    ),
                ],
              ),
              const SizedBox(height: AppSpacing.base),
              // Display Name
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    // Allow name to wrap if very long
                    child: Text(
                      displayName ?? l10n.loadingEllipsis,
                      style: AppTextStyles.headline,
                      textAlign: TextAlign.center,
                    ),
                  ),
                  // Edit Name Button - Conditionally visible
                  if (isEditMode)
                    IconButton(
                      icon: const Icon(Icons.edit, size: 20),
                      onPressed: onEditName,
                    ),
                ],
              ),
            ],
          ),
        ),
        // No header on purpose (see SignInMethodsSection): the sign-in rows
        // describe themselves.
        SettingsSection(
          children: [SignInMethodsSection(service: signInMethodsService)],
        ),
        // Always occupy this slot, even when bean suggestions are unavailable:
        // dropping the section would shift the rows below it and remount them
        // (the remount trap in CLAUDE.md).
        onOpenTasteProfile == null
            ? const SizedBox.shrink()
            : SettingsSection(
                children: [
                  SettingsNavRow(
                    identifier: 'accountTasteProfileRow',
                    title: l10n.tasteProfileTitle,
                    subtitle: l10n.tasteProfileEntrySubtitle,
                    onTap: onOpenTasteProfile!,
                  ),
                ],
              ),
        SettingsSection(
          children: [
            SettingsActionRow(
              identifier: 'accountSignOutRow',
              title: l10n.signOut,
              onTap: onSignOut,
            ),
          ],
        ),
        SettingsSection(
          children: [
            SettingsActionRow(
              identifier: 'accountDeleteRow',
              title: l10n.deleteAccount,
              destructive: true,
              onTap: onDeleteAccount,
            ),
          ],
        ),
      ],
    );
  }
}
