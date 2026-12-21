import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

enum LegacyImportStatus { unknown, failed, completed }

/// Cloud credentials stay bound to one identity even with shared local storage.
/// A pending request from an old partition cannot acquire a new user's token.
class AccountDatabaseScope {
  AccountDatabaseScope({
    required this.userId,
    required this.partitionId,
    required String supabaseUrl,
    required String supabaseKey,
    required Session? Function() currentSession,
    bool Function()? localPartitionIsActive,
    this.librarySyncAllowed,
    this.legacyImportStatus,
    http.Client? httpClient,
  }) : _currentSession = currentSession,
       _localPartitionIsActive = localPartitionIsActive {
    client = SupabaseClient(
      supabaseUrl,
      supabaseKey,
      httpClient: httpClient,
      accessToken: () async {
        if (userId == null) return null;
        final session = _currentSession();
        if (session == null || session.user.id != userId) {
          throw StateError('The local account partition is no longer active');
        }
        return session.accessToken;
      },
    );
  }

  final String? userId;
  final String partitionId;
  final Session? Function() _currentSession;
  final bool Function()? _localPartitionIsActive;
  late final SupabaseClient client;

  // Startup can stop waiting before the initial diary and bag downloads finish.
  // Keep the original operation scoped to this library for first-time readers.
  Future<void>? initialHistorySync;

  final _guestCopyRevision = ValueNotifier<int>(0);
  ValueListenable<int> get guestCopyRevision => _guestCopyRevision;
  void recordGuestCopy() => _guestCopyRevision.value++;

  static String userPartition(String userId) => 'user:$userId';

  static const sharedName = 'device-library.sqlite';
  final bool Function()? librarySyncAllowed;
  final LegacyImportStatus Function()? legacyImportStatus;
  bool get isShared => librarySyncAllowed != null;
  bool get canRestoreLegacy =>
      !isShared || legacyImportStatus?.call() == LegacyImportStatus.failed;
  User? get syncUser =>
      librarySyncAllowed?.call() == false ? null : currentUser;

  // A scope is reused when the same member returns. A matching user ID
  // alone cannot authorize a download started before sign-out or removal.
  int _syncGeneration = 0;
  void invalidateSync() => _syncGeneration++;

  bool Function() captureSync(String owner) {
    final generation = _syncGeneration;
    return () =>
        generation == _syncGeneration &&
        isLocalLibraryActive &&
        syncUser?.id == owner;
  }

  String get databaseName =>
      isShared ? sharedName : databaseNameFor(partitionId);

  static String databaseNameFor(String partition) {
    final encodedId = base64Url.encode(utf8.encode(partition));
    return 'account-$encodedId.sqlite';
  }

  bool get isLocalLibraryActive => _localPartitionIsActive?.call() ?? isActive;

  bool get isActive => _currentSession()?.user.id == userId;

  String amountResetKey(String recipeId) =>
      'pendingRecipeAmountReset:$recipeId.$partitionId';

  /// Keep the edit instant even if this device has no preferences yet.
  Future<void> recordAmountReset(String recipeId, DateTime editedAt) async {
    if (userId == null ||
        currentUser?.isAnonymous == true ||
        !recipeId.startsWith('usr-$userId-')) {
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(
      amountResetKey(recipeId),
      editedAt.toUtc().toIso8601String(),
    )) {
      throw StateError('Could not record the recipe amount reset');
    }
  }

  User? get currentUser {
    final user = _currentSession()?.user;
    return user?.id == userId ? user : null;
  }
}
