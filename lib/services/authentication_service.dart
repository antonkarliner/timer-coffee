import 'dart:async';
import 'dart:io';

import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:coffee_timer/recap/album_sync.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../database/account_data_store.dart';
import '../database/database.dart';
import '../providers/coffee_beans_provider.dart';
import '../providers/database_provider.dart';
import '../providers/recipe_provider.dart';
import '../providers/user_stat_provider.dart';
import '../utils/app_logger.dart';
import '../utils/input_validator.dart';
import '../widgets/auth/sign_in_sheet.dart';
import '../widgets/recipe_detail/authentication_dialogs.dart';
import 'analytics_service.dart';
import 'auth/native_auth_credentials.dart';
import 'auth/pending_web_sign_in.dart';
import 'notification_service.dart';
import 'onboarding_service.dart';

@visibleForTesting
class PostSignInSteps {
  const PostSignInSteps({
    required this.transferLocalData,
    required this.migrate,
    required this.syncData,
    required this.registerFcmToken,
    required this.reconcileMilestones,
    this.onDataSyncError,
  });

  final Future<void> Function(String oldUserId, String newUserId)
  transferLocalData;
  final Future<void> Function(String oldUserId, String newUserId) migrate;
  final Future<void> Function() syncData;
  final Future<void> Function() registerFcmToken;
  final Future<void> Function() reconcileMilestones;
  final void Function(Object error)? onDataSyncError;
}

/// A redirect is consumed once, but its guest proof may be needed again.
/// Keep it separate so a later OAuth attempt cannot replace a failed transfer.
class WebGuestTransfer {
  WebGuestTransfer._(this._prefs, this.pending, this.ownerId, this.isRetry);

  static const _prefix = 'auth_web_guest_transfer_v1.';
  final SharedPreferences _prefs;
  final PendingWebSignIn pending;
  final String ownerId;
  final bool isRetry;
  bool _completed = false;
  bool get completed => _completed;
  bool get showSignInSuccess => completed && !isRetry;
  String get _key => '$_prefix$ownerId.${pending.oldUserId}';

  static Future<void> _retireRedirect(
    SharedPreferences prefs,
    String proof,
  ) async {
    final redirect = prefs.getString(PendingWebSignIn.storageKey);
    if (PendingWebSignIn.fromJson(redirect)?.toJson() == proof &&
        !await prefs.remove(PendingWebSignIn.storageKey)) {
      throw StateError('Could not retire the web sign-in redirect');
    }
  }

  /// Bind before clearing the redirect or doing any work that can be interrupted.
  static Future<WebGuestTransfer> claim(
    SharedPreferences prefs,
    PendingWebSignIn pending,
    String ownerId,
  ) async {
    final transfer = WebGuestTransfer._(prefs, pending, ownerId, false);
    final redirect = prefs.getString(PendingWebSignIn.storageKey);
    final proof = pending.toJson();
    if (pending.oldUserId == null ||
        pending.oldUserId == ownerId ||
        (pending.previousSessionUserId ?? pending.oldUserId) !=
            pending.oldUserId ||
        PendingWebSignIn.fromJson(redirect)?.toJson() != proof) {
      throw StateError('The web sign-in changed');
    }
    if (!await prefs.setString(transfer._key, proof)) {
      throw StateError('Could not save the web guest transfer');
    }
    await _retireRedirect(prefs, proof);
    return transfer;
  }

  static Future<WebGuestTransfer?> retryFor(
    SharedPreferences prefs,
    String? ownerId,
    DateTime now,
  ) async {
    WebGuestTransfer? retry;
    for (final key in prefs.getKeys().where((k) => k.startsWith(_prefix))) {
      final raw = prefs.getString(key);
      final pending = PendingWebSignIn.fromJson(raw);
      if (pending == null ||
          pending.oldUserId == null ||
          now.millisecondsSinceEpoch - pending.createdAtMs >
              PendingWebSignIn.ttl.inMilliseconds) {
        await prefs.remove(key);
        continue;
      }
      // A reload between the two writes in claim() must never make this
      // redirect available to a second account.
      await _retireRedirect(prefs, pending.toJson());
      if (ownerId == null) continue;
      final transfer = WebGuestTransfer._(prefs, pending, ownerId, true);
      if (key == transfer._key) retry = transfer;
    }
    return retry;
  }

  Future<void> _complete() async {
    _completed = true;
    if (_prefs.getString(_key) == pending.toJson()) {
      await _prefs.remove(_key);
    }
  }
}

class _SignInSession {
  _SignInSession({
    required this.oldUserId,
    required this.oldAccessToken,
    required this.source,
    required this.l10n,
    required this.scaffoldMessenger,
    required this.navigator,
    required this.databaseProvider,
    required this.accountDataStore,
    required this.recipeProvider,
    required this.userStatProvider,
    required this.coffeeBeansProvider,
    required this.onboardingService,
    required this.database,
  });

  final String? oldUserId;
  final String? oldAccessToken;
  final String source;
  final AppLocalizations l10n;
  final ScaffoldMessengerState? scaffoldMessenger;
  final NavigatorState navigator;
  final DatabaseProvider? databaseProvider;
  final AccountDataStore? accountDataStore;
  final RecipeProvider? recipeProvider;
  final UserStatProvider? userStatProvider;
  final CoffeeBeansProvider? coffeeBeansProvider;
  final OnboardingService? onboardingService;
  final AppDatabase? database;

  bool _preparedOfflineSource = false;
  Future<void> prepareOfflineSignIn() async {
    await accountDataStore?.prepareOfflineSignIn(
      database?.accountScope?.partitionId,
    );
    _preparedOfflineSource = true;
  }

  Future<void> beginNativeExchange() async {
    beginSignInHandoff();
    await prepareOfflineSignIn();
  }

  void Function()? _release;
  void beginSignInHandoff() =>
      _release ??= accountDataStore?.beginSignInHandoff();
  void endSignInHandoff() {
    _release?.call();
    _release = null;
  }

  /// Each caller is a sign-in that did not complete, so the handoff ends with
  /// the offline marker.
  Future<void> cancelOfflineSignIn() async {
    endSignInHandoff();
    if (!_preparedOfflineSource) return;
    await accountDataStore?.cancelOfflineSignIn(
      database?.accountScope?.partitionId,
    );
  }
}

class _SignInContext {
  const _SignInContext({
    required this.l10n,
    required this.scaffoldMessenger,
    required this.navigator,
    required this.databaseProvider,
    required this.accountDataStore,
    required this.recipeProvider,
    required this.userStatProvider,
    required this.coffeeBeansProvider,
    required this.onboardingService,
    required this.database,
  });

  final AppLocalizations l10n;
  final ScaffoldMessengerState? scaffoldMessenger;
  final NavigatorState navigator;
  final DatabaseProvider? databaseProvider;
  final AccountDataStore? accountDataStore;
  final RecipeProvider? recipeProvider;
  final UserStatProvider? userStatProvider;
  final CoffeeBeansProvider? coffeeBeansProvider;
  final OnboardingService? onboardingService;
  final AppDatabase? database;
}

/// Authentication service that handles all sign-in operations.
class AuthenticationService {
  static const _nativeRedirect = 'timercoffee://';
  static const _productionWebUrl = 'https://app.timer.coffee/';
  static bool _webResumeInFlight = false;

  /// The web app's own origin, so a local or staging build returns to itself
  /// (the origin must be in Supabase's allowed redirect URLs, otherwise the
  /// project Site URL is used). `Uri.base.origin` throws off the web.
  static String get _webRedirect =>
      kIsWeb ? '${Uri.base.origin}/' : _productionWebUrl;

  /// Prompts the user to sign in with a modal bottom sheet.
  ///
  /// Returns the same immediate result as the previous flow. In particular,
  /// choosing email can return `true` while the email-code flow is still open.
  static Future<bool> promptSignIn(
    BuildContext context, {
    String? title,
    required String bodyText,
    required String source,
  }) async {
    AppLogger.debug('AuthenticationService.promptSignIn() called');

    // Capture every context-bound dependency before the first await. Email
    // verification can finish after the screen that opened this flow is gone.
    final signInContext = _captureSignInContext(context);
    final l10n = signInContext.l10n;

    final migrationSession = await captureAnonymousMigrationSession();
    if (!context.mounted) return false;

    final session = _buildSignInSession(
      signInContext: signInContext,
      oldUserId: migrationSession.userId,
      oldAccessToken: migrationSession.accessToken,
      source: source,
    );

    _track('sign_in_prompt_shown', {'source': source});
    final chosenMethod = await showSignInSheet(
      context,
      title: title ?? l10n.signInRequiredTitle,
      bodyText: bodyText,
      showApple: !kIsWeb && (Platform.isIOS || Platform.isMacOS),
    );

    AppLogger.debug('Sign-in modal closed with method: $chosenMethod');
    if (chosenMethod == null || chosenMethod == SignInMethod.cancel) {
      return false;
    }

    final method = chosenMethod.name;
    _track('sign_in_method_chosen', {'source': source, 'method': method});

    switch (chosenMethod) {
      case SignInMethod.apple:
        try {
          if (kIsWeb || !(Platform.isIOS || Platform.isMacOS)) {
            await session.prepareOfflineSignIn();
          }
          if (kIsWeb) {
            await PendingWebSignIn(
              oldUserId: session.oldUserId,
              oldAccessToken: session.oldAccessToken,
              previousSessionUserId:
                  Supabase.instance.client.auth.currentUser?.id,
              source: source,
              method: method,
              createdAtMs: DateTime.now().millisecondsSinceEpoch,
            ).save();
          }
          await signInWithApple(onSessionExchange: session.beginNativeExchange);
        } catch (error) {
          await session.cancelOfflineSignIn();
          if (kIsWeb) await PendingWebSignIn.clear();
          final cancelled =
              error is SignInWithAppleAuthorizationException &&
              error.code == AuthorizationErrorCode.canceled;
          _trackSignInFailed(
            session,
            method: method,
            stage: 'provider',
            reason: cancelled ? 'cancelled' : 'error',
          );
          AppLogger.error('Error signing in with Apple', errorObject: error);
          if (!cancelled) {
            _showSnackBar(session, l10n.signInError);
          }
          return false;
        }
        break;
      case SignInMethod.google:
        try {
          if (kIsWeb) await session.prepareOfflineSignIn();
          if (kIsWeb) {
            await PendingWebSignIn(
              oldUserId: session.oldUserId,
              oldAccessToken: session.oldAccessToken,
              previousSessionUserId:
                  Supabase.instance.client.auth.currentUser?.id,
              source: source,
              method: method,
              createdAtMs: DateTime.now().millisecondsSinceEpoch,
            ).save();
          }
          final didSignIn = await signInWithGoogle(
            onSessionExchange: session.beginNativeExchange,
          );
          if (!didSignIn) {
            await session.cancelOfflineSignIn();
            _trackSignInFailed(
              session,
              method: method,
              stage: 'provider',
              reason: 'cancelled',
            );
            return false;
          }
        } catch (error) {
          await session.cancelOfflineSignIn();
          if (kIsWeb) await PendingWebSignIn.clear();
          _trackSignInFailed(
            session,
            method: method,
            stage: 'provider',
            reason: 'error',
          );
          AppLogger.error('Error signing in with Google', errorObject: error);
          _showSnackBar(session, l10n.signInErrorGoogle);
          return false;
        }
        break;
      case SignInMethod.email:
        if (!session.navigator.mounted) return false;
        AuthenticationDialogs.showEmailSignInDialog(
          session.navigator.context,
          (email) => unawaited(_signInWithEmail(session, email)),
          onCancel: () => _trackSignInFailed(
            session,
            method: method,
            stage: 'code_send',
            reason: 'cancelled',
          ),
        );
        break;
      case SignInMethod.cancel:
        return false;
    }

    final newUser = Supabase.instance.client.auth.currentUser;
    if (chosenMethod != SignInMethod.email &&
        !kIsWeb &&
        newUser != null &&
        newUser.id != session.oldUserId) {
      await _completeSignIn(session, method, newUser.id);
      return true;
    }
    // A native sign-in that did not change the account is not followed by
    // _completeSignIn, so nothing else ends its handoff.
    if (chosenMethod != SignInMethod.email && !kIsWeb) {
      session.endSignInHandoff();
    }

    return newUser != null;
  }

  /// Finishes a web Apple/Google sign-in after its full-page redirect: the
  /// page reload loses the in-memory session, so [promptSignIn] saved a
  /// [PendingWebSignIn] before leaving. Only a [finalCheck] (after the first
  /// frame) may conclude the user cancelled; an auth-event call only resumes.
  static Future<void> resumePendingWebSignIn(
    BuildContext context, {
    bool finalCheck = true,
  }) async {
    if (!kIsWeb || _webResumeInFlight || !context.mounted) return;

    final signInContext = _captureSignInContext(context);
    _webResumeInFlight = true;
    String? transferOwner;
    try {
      final prefs = await SharedPreferences.getInstance();
      final currentUser = Supabase.instance.client.auth.currentUser;
      final now = DateTime.now();
      final retry = await WebGuestTransfer.retryFor(
        prefs,
        currentUser == null || currentUser.isAnonymous ? null : currentUser.id,
        now,
      );
      final redirect = await PendingWebSignIn.load();
      final pending = redirect ?? retry?.pending;
      final action = decidePendingWebSignIn(
        pending: pending,
        currentUserId: currentUser?.id,
        currentUserIsAnonymous: currentUser?.isAnonymous ?? false,
        now: now,
      );

      if (!finalCheck && action != PendingWebSignInAction.resume) return;

      switch (action) {
        case PendingWebSignInAction.none:
          return;
        case PendingWebSignInAction.expired:
          await PendingWebSignIn.clear();
          await signInContext.accountDataStore?.cancelOfflineSignIn(
            signInContext.database?.accountScope?.partitionId,
          );
          return;
        case PendingWebSignInAction.cancelled:
          // Still anonymous with an OAuth code in the URL: the exchange has
          // not finished (Supabase init can time out before it does). Leave
          // the record for the signedIn event; the TTL clears it otherwise.
          if (Uri.base.queryParameters.containsKey('code')) return;
          await PendingWebSignIn.clear();
          await signInContext.accountDataStore?.cancelOfflineSignIn(
            signInContext.database?.accountScope?.partitionId,
          );
          _track('sign_in_failed', {
            'source': pending!.source,
            'method': pending.method,
            'stage': 'provider',
            'reason': 'cancelled',
          });
          return;
        case PendingWebSignInAction.resume:
          final owner = currentUser!.id;
          if (pending!.oldUserId != null) transferOwner = owner;
          WebGuestTransfer? transfer;
          if (redirect == null) {
            transfer = retry;
          } else if (redirect.oldUserId != null) {
            transfer = await WebGuestTransfer.claim(prefs, redirect, owner);
          } else {
            await PendingWebSignIn.clear();
          }
          if (!context.mounted) return;
          final session = _buildSignInSession(
            signInContext: signInContext,
            oldUserId: pending.oldUserId,
            oldAccessToken: pending.oldAccessToken,
            source: pending.source,
          );
          await _completeSignIn(
            session,
            pending.method,
            owner,
            webGuestTransfer: transfer,
          );
      }
    } catch (_) {
      // Storage or account setup failed before the migration steps could run.
      if (transferOwner == null) rethrow;
      final store = signInContext.accountDataStore;
      if (store != null && store.currentUserId == transferOwner) {
        store.postLibraryNotice(
          transferOwner,
          signInContext.l10n.webGuestTransferIncomplete,
        );
      }
    } finally {
      _webResumeInFlight = false;
    }
  }

  /// Captures the anonymous user and access token used for data migration.
  static Future<({String? userId, String? accessToken})>
  captureAnonymousMigrationSession() async {
    final auth = Supabase.instance.client.auth;
    final user = auth.currentUser;
    if (user == null || !user.isAnonymous) {
      return (userId: null, accessToken: null);
    }

    var authSession = auth.currentSession;
    final expiresAt = authSession?.expiresAt;
    final nowInSeconds = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    if (expiresAt != null && expiresAt <= nowInSeconds + 600) {
      try {
        final response = await auth.refreshSession();
        authSession = response.session ?? auth.currentSession;
      } catch (error) {
        AppLogger.error(
          'Failed to refresh anonymous session before sign-in',
          errorObject: error,
        );
      }
    }

    final currentUser = auth.currentUser;
    if (currentUser == null ||
        !currentUser.isAnonymous ||
        currentUser.id != user.id) {
      return (userId: null, accessToken: null);
    }

    return (
      userId: user.id,
      accessToken: authSession?.user.id == user.id
          ? authSession?.accessToken
          : null,
    );
  }

  /// [onSessionExchange] opens the handoff: the account's tree must not mount
  /// before the sign-in has handed the guest library over.
  static Future<void> signInWithApple({
    Future<void> Function()? onSessionExchange,
  }) async {
    if (!kIsWeb && (Platform.isIOS || Platform.isMacOS)) {
      final tokens = await const NativeAuthCredentials().apple();
      await onSessionExchange?.call();
      await Supabase.instance.client.auth.signInWithIdToken(
        provider: OAuthProvider.apple,
        idToken: tokens.idToken,
        nonce: tokens.rawNonce,
      );
      return;
    }

    await Supabase.instance.client.auth.signInWithOAuth(
      OAuthProvider.apple,
      redirectTo: kIsWeb ? _webRedirect : _nativeRedirect,
    );
  }

  /// [onSessionExchange] opens the handoff; see [signInWithApple].
  static Future<bool> signInWithGoogle({
    Future<void> Function()? onSessionExchange,
  }) async {
    if (kIsWeb) {
      await Supabase.instance.client.auth.signInWithOAuth(
        OAuthProvider.google,
        redirectTo: _webRedirect,
      );
      return true;
    }

    final tokens = await const NativeAuthCredentials().google();
    if (tokens == null) return false;
    await onSessionExchange?.call();
    await Supabase.instance.client.auth.signInWithIdToken(
      provider: OAuthProvider.google,
      idToken: tokens.idToken,
      accessToken: tokens.accessToken,
    );
    return true;
  }

  /// Starts the email-code flow directly for legacy callers.
  static Future<void> signInWithEmail(
    BuildContext context,
    String email,
  ) async {
    final signInContext = _captureSignInContext(context);
    final l10n = signInContext.l10n;
    final scaffoldMessenger = signInContext.scaffoldMessenger;
    final validatedEmail = InputValidator.validateAndSanitizeEmail(email);
    if (validatedEmail == null) {
      if (scaffoldMessenger != null && scaffoldMessenger.mounted) {
        scaffoldMessenger.showSnackBar(
          SnackBar(content: Text(l10n.invalidEmailFormat)),
        );
      }
      _track('sign_in_failed', {
        'source': 'unknown',
        'method': 'email',
        'stage': 'code_send',
        'reason': 'invalid_email',
      });
      return;
    }

    final migrationSession = await captureAnonymousMigrationSession();
    if (!context.mounted) return;

    final session = _buildSignInSession(
      signInContext: signInContext,
      oldUserId: migrationSession.userId,
      oldAccessToken: migrationSession.accessToken,
      source: 'unknown',
    );
    await _signInWithEmail(session, validatedEmail);
  }

  static Future<void> _signInWithEmail(
    _SignInSession session,
    String email,
  ) async {
    final validatedEmail = InputValidator.validateAndSanitizeEmail(email);
    if (validatedEmail == null) {
      _showSnackBar(session, session.l10n.invalidEmailFormat);
      _trackSignInFailed(
        session,
        method: 'email',
        stage: 'code_send',
        reason: 'invalid_email',
      );
      return;
    }

    if (!session.navigator.mounted) return;
    AuthenticationDialogs.showOTPVerificationDialog(
      session.navigator.context,
      validatedEmail,
      (submittedEmail, token) => _verifyOtp(session, submittedEmail, token),
      onCancel: () => _trackSignInFailed(
        session,
        method: 'email',
        stage: 'code_verify',
        reason: 'cancelled',
      ),
    );

    try {
      await Supabase.instance.client.auth.signInWithOtp(
        email: validatedEmail,
        emailRedirectTo: _webRedirect,
      );
    } catch (error) {
      AppLogger.error('Error sending OTP', errorObject: error);
      if (session.navigator.mounted && session.navigator.canPop()) {
        session.navigator.pop();
      }
      _showSnackBar(session, session.l10n.otpSendError);
      _trackSignInFailed(
        session,
        method: 'email',
        stage: 'code_send',
        reason: 'error',
      );
    }
  }

  static Future<String?> _verifyOtp(
    _SignInSession session,
    String email,
    String token,
  ) async {
    final sanitizedEmail = InputValidator.sanitizeInput(email);
    try {
      await session.beginNativeExchange();
      final response = await Supabase.instance.client.auth.verifyOTP(
        email: sanitizedEmail,
        token: token,
        type: OtpType.email,
      );
      if (response.session == null) {
        await session.cancelOfflineSignIn();
        _trackSignInFailed(
          session,
          method: 'email',
          stage: 'code_verify',
          reason: 'invalid_code',
        );
        return session.l10n.invalidOTP;
      }

      unawaited(_completeSignIn(session, 'email', response.session!.user.id));
      return null;
    } on AuthException catch (error) {
      await session.cancelOfflineSignIn();
      AppLogger.error('Error verifying OTP', errorObject: error);
      final invalidCode = _isInvalidOrExpiredOtp(error);
      _trackSignInFailed(
        session,
        method: 'email',
        stage: 'code_verify',
        reason: invalidCode ? 'invalid_code' : 'error',
      );
      return invalidCode
          ? session.l10n.invalidOTP
          : session.l10n.otpVerificationError;
    } catch (error) {
      await session.cancelOfflineSignIn();
      AppLogger.error('Error verifying OTP', errorObject: error);
      _trackSignInFailed(
        session,
        method: 'email',
        stage: 'code_verify',
        reason: 'error',
      );
      return session.l10n.otpVerificationError;
    }
  }

  static bool _isInvalidOrExpiredOtp(AuthException error) {
    final code = error.code?.toLowerCase() ?? '';
    final message = error.message.toLowerCase();
    return code.contains('invalid') ||
        code.contains('expired') ||
        message.contains('invalid') ||
        message.contains('expired');
  }

  static Future<void> _completeSignIn(
    _SignInSession session,
    String method,
    String newUserId, {
    WebGuestTransfer? webGuestTransfer,
  }) async {
    final user = Supabase.instance.client.auth.currentUser;
    final store = session.accountDataStore;
    if (user == null || user.id != newUserId || store == null) {
      session.endSignInHandoff();
      return;
    }
    try {
      if (webGuestTransfer?.isRetry != true) {
        await store.completeOfflineSignIn(newUserId);
      }
    } catch (_) {
      // Nothing follows this sign-in, so the account's tree must not wait.
      session.endSignInHandoff();
      rethrow;
    }
    if (store.currentUserId != newUserId) {
      session.endSignInHandoff();
      return;
    }
    final database = store.openAccount(newUserId);
    final samePartition = identical(session.database, database);
    final databaseProvider = samePartition && session.databaseProvider != null
        ? session.databaseProvider!
        : DatabaseProvider(database);
    final coffeeBeansProvider =
        samePartition && session.coffeeBeansProvider != null
        ? session.coffeeBeansProvider!
        : CoffeeBeansProvider(database, databaseProvider);
    final userStatProvider = samePartition && session.userStatProvider != null
        ? session.userStatProvider!
        : UserStatProvider(database, coffeeBeansProvider);

    var syncFailed = false;
    final steps = PostSignInSteps(
      transferLocalData: store.migrateVerifiedGuest,
      migrate: (oldUserId, migratedUserId) async {
        final oldAccessToken = session.oldAccessToken;
        if (oldAccessToken == null || oldAccessToken.isEmpty) {
          throw StateError('Missing proof of the guest account');
        }
        final response = await database.accountScope!.client.functions.invoke(
          'update-id-after-signin',
          body: {
            'oldUserId': oldUserId,
            'newUserId': migratedUserId,
            'oldAccessToken': oldAccessToken,
          },
        );
        if (response.status != 200 ||
            !isVerifiedGuestMigration(response.data)) {
          throw StateError('Failed to verify the guest account migration');
        }
        if (webGuestTransfer != null && store.currentUserId != newUserId) {
          throw StateError('The web sign-in account changed');
        }
      },
      syncData: () async {
        // The migration call and the local copy have settled, whichever way
        // they went: the account's tree can mount on its final library.
        session.endSignInHandoff();
        if (store.currentUserId != newUserId) return;
        if (webGuestTransfer != null && !webGuestTransfer.completed) {
          // Don't wait for the rest of the sync on a failing connection or
          // use the callback's messenger, which may belong to the guest.
          store.postLibraryNotice(
            newUserId,
            session.l10n.webGuestTransferIncomplete,
          );
        }
        // The auth listener can still be opening the shared file. Wait for
        // local recipe IDs to be ready before starting the sign-in sync.
        if (store.sharedLibrary != null) {
          await store.openCurrent();
          if (database.accountScope?.syncUser?.id != newUserId) return;
        }
        unawaited(AlbumSync.run(database));
        await databaseProvider.syncUserRecipes(newUserId);
        await databaseProvider.syncImportedRecipes(newUserId);
        await databaseProvider.reconcileUserPreferences();
        if (samePartition && session.navigator.mounted) {
          await session.recipeProvider?.fetchAllRecipes();
        }
        await coffeeBeansProvider.syncCoffeeBeans();
        await userStatProvider.syncUserStats();
      },
      registerFcmToken: () async {
        if (store.currentUserId == newUserId) {
          await registerFcmTokenForCurrentUser();
        }
      },
      reconcileMilestones: () async {
        if (samePartition && store.currentUserId == newUserId) {
          await _reconcileMilestonesAfterSync(session);
        }
      },
      onDataSyncError: (error) {
        if (webGuestTransfer != null) {
          syncFailed = true;
          if (webGuestTransfer.completed && store.currentUserId == newUserId) {
            store.postLibraryNotice(
              newUserId,
              session.l10n.errorSyncingData(error.toString()),
            );
          }
          return;
        }
        _showSnackBar(
          session,
          session.l10n.errorSyncingData(error.toString()),
          ownerId: newUserId,
        );
      },
    );

    try {
      await runPostSignIn(
        steps: steps,
        oldUserId: session.oldUserId,
        newUserId: newUserId,
        source: session.source,
        method: method,
        userCreatedAt: DateTime.tryParse(user.createdAt),
        webGuestTransfer: webGuestTransfer,
      );
    } catch (error) {
      // Migration, data sync, and FCM failures are handled by the seam. The
      // only remaining production step is milestone reconciliation.
      AppLogger.error(
        'Failed to reconcile milestones after sign-in',
        errorObject: error,
      );
    }

    if (store.currentUserId != newUserId) return;
    if (syncFailed || webGuestTransfer?.showSignInSuccess == false) return;
    final successMessage = switch (method) {
      'google' => session.l10n.signInSuccessfulGoogle,
      'email' => session.l10n.signInSuccessfulEmail,
      _ => session.l10n.signInSuccessful,
    };
    if (webGuestTransfer != null) {
      store.postLibraryNotice(newUserId, successMessage);
    } else {
      _showSnackBar(session, successMessage, ownerId: newUserId);
    }
  }

  @visibleForTesting
  static bool isVerifiedGuestMigration(Object? data) {
    if (data is! Map) return false;
    return data['oldUserDeleted'] == true ||
        data['skipped'] == 'already_migrated';
  }

  @visibleForTesting
  static Future<void> runPostSignIn({
    required PostSignInSteps steps,
    required String? oldUserId,
    required String newUserId,
    required String source,
    required String method,
    required DateTime? userCreatedAt,
    DateTime? now,
    WebGuestTransfer? webGuestTransfer,
  }) async {
    if (webGuestTransfer != null &&
        (webGuestTransfer.ownerId != newUserId ||
            webGuestTransfer.pending.oldUserId != oldUserId)) {
      throw StateError('Web guest transfer does not match the sign-in');
    }
    var migrated = false;
    if (oldUserId != null && oldUserId != newUserId) {
      try {
        await steps.migrate(oldUserId, newUserId);
        migrated = true;
      } catch (error) {
        AppLogger.error(
          'Failed to verify anonymous user data migration after sign-in',
          errorObject: error,
        );
        _track('sign_in_sync_failed', {'source': source, 'step': 'migration'});
      }
      if (migrated) {
        try {
          await steps.transferLocalData(oldUserId, newUserId);
          if (webGuestTransfer != null) await webGuestTransfer._complete();
        } catch (error) {
          AppLogger.error(
            'Failed to transfer local anonymous user data after sign-in',
            errorObject: error,
          );
          _track('sign_in_sync_failed', {
            'source': source,
            'step': 'recipe_ids',
          });
        }
      }
    }

    final referenceTime = now ?? DateTime.now();
    final accountAge = userCreatedAt == null
        ? null
        : referenceTime.difference(userCreatedAt).abs();
    if (webGuestTransfer?.isRetry != true) {
      _track('sign_in_completed', {
        'source': source,
        'method': method,
        'is_new_account':
            accountAge != null && accountAge <= const Duration(minutes: 5),
        'migrated': migrated,
      });
    }

    try {
      await steps.syncData();
    } catch (error) {
      AppLogger.error('Error syncing user data', errorObject: error);
      _track('sign_in_sync_failed', {'source': source, 'step': 'data_sync'});
      steps.onDataSyncError?.call(error);
    }

    try {
      await steps.registerFcmToken();
    } catch (error) {
      AppLogger.error(
        'Failed to update FCM token after sign-in',
        errorObject: error,
      );
    }

    await steps.reconcileMilestones();
  }

  /// Registers the current user's FCM token without affecting sign-in sync.
  static Future<void> registerFcmTokenForCurrentUser() async {
    try {
      final user = Supabase.instance.client.auth.currentUser;
      if (user == null || kIsWeb) return;

      await NotificationService.instance.fcm.ensureActiveToken();
    } catch (error) {
      AppLogger.error(
        'Failed to register FCM token for current user',
        errorObject: error,
      );
    }
  }

  static Future<void> _reconcileMilestonesAfterSync(
    _SignInSession session,
  ) async {
    final database = session.database;
    final onboardingService = session.onboardingService;
    if (database == null || onboardingService == null) {
      throw StateError('Milestone reconciliation providers are unavailable');
    }
    final prefs = await SharedPreferences.getInstance();
    final snapshot = await OnboardingReconciliationSnapshot.fromPersistence(
      database: database,
      prefs: prefs,
      isFirstLaunch: false,
      previousAppVersion: prefs.getString('previous_app_version'),
    );
    await onboardingService.reconcileState(snapshot);
    AppLogger.debug(
      'Returning user milestones reconciled: '
      '${onboardingService.completedMilestoneCount}/'
      '${onboardingService.totalMilestones}',
    );
  }

  static T? _maybeProvider<T>(BuildContext context) {
    try {
      return Provider.of<T>(context, listen: false);
    } on ProviderNotFoundException {
      return null;
    }
  }

  static _SignInContext _captureSignInContext(BuildContext context) {
    return _SignInContext(
      l10n: AppLocalizations.of(context)!,
      scaffoldMessenger: ScaffoldMessenger.maybeOf(context),
      navigator: Navigator.of(context),
      databaseProvider: _maybeProvider<DatabaseProvider>(context),
      accountDataStore: _maybeProvider<AccountDataStore>(context),
      recipeProvider: _maybeProvider<RecipeProvider>(context),
      userStatProvider: _maybeProvider<UserStatProvider>(context),
      coffeeBeansProvider: _maybeProvider<CoffeeBeansProvider>(context),
      onboardingService: _maybeProvider<OnboardingService>(context),
      database: _maybeProvider<AppDatabase>(context),
    );
  }

  static _SignInSession _buildSignInSession({
    required _SignInContext signInContext,
    required String? oldUserId,
    required String? oldAccessToken,
    required String source,
  }) {
    return _SignInSession(
      oldUserId: oldUserId,
      oldAccessToken: oldAccessToken,
      source: source,
      l10n: signInContext.l10n,
      scaffoldMessenger: signInContext.scaffoldMessenger,
      navigator: signInContext.navigator,
      databaseProvider: signInContext.databaseProvider,
      accountDataStore: signInContext.accountDataStore,
      recipeProvider: signInContext.recipeProvider,
      userStatProvider: signInContext.userStatProvider,
      coffeeBeansProvider: signInContext.coffeeBeansProvider,
      onboardingService: signInContext.onboardingService,
      database: signInContext.database,
    );
  }

  /// Shows [message] on the messenger the sign-in started on. A sign-in that
  /// swapped accounts has no messenger left; with [ownerId] the message is
  /// then kept for that account's tree, which shows it when it mounts or, if
  /// mounted, now.
  static void _showSnackBar(
    _SignInSession session,
    String message, {
    String? ownerId,
  }) {
    final messenger = session.scaffoldMessenger;
    if (messenger != null && messenger.mounted) {
      messenger.showSnackBar(SnackBar(content: Text(message)));
      return;
    }
    final store = session.accountDataStore;
    // Kept only while this is still the signed-in account: never shown on a
    // later, unrelated visit to that account.
    if (ownerId == null || store == null || store.currentUserId != ownerId) {
      return;
    }
    store.postLibraryNotice(ownerId, message);
  }

  static void _trackSignInFailed(
    _SignInSession session, {
    required String method,
    required String stage,
    required String reason,
  }) {
    _track('sign_in_failed', {
      'source': session.source,
      'method': method,
      'stage': stage,
      'reason': reason,
    });
  }

  static void _track(String name, Map<String, dynamic> properties) {
    AnalyticsService.maybeInstance?.track(name, properties: properties);
  }
}
