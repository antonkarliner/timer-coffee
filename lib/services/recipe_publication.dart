import 'dart:async';

import 'package:drift/drift.dart' as drift;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../config/network_timeouts.dart';
import '../database/database.dart';
import '../database/extensions.dart';
import '../utils/app_logger.dart';

bool ownsUserRecipe(String id, String? vendorId, String? userId) =>
    userId != null &&
    vendorId == 'usr-$userId' &&
    id.startsWith('usr-$userId-');

bool canUseLocalRecipe(
  AppDatabase? db,
  String id,
  String? vendor,
  String? owner,
) =>
    ownsUserRecipe(id, vendor, owner) ||
    (owner != null &&
        db?.accountScope?.isShared == true &&
        id.startsWith('usr-'));

String? localRecipeOwner(AppDatabase? db, String? userId) {
  final scope = db?.accountScope;
  if (scope == null) return userId;
  if (!scope.isLocalLibraryActive) return null;
  if (userId != null && scope.userId != userId) return null;
  return scope.userId ?? 'anonymous';
}

String importedRecipeId(String userId, String sourceRecipeId) =>
    'usr-$userId-${const Uuid().v5(Namespace.url.value, sourceRecipeId).replaceAll('-', '')}';

bool isExactImportedRecipe(String recipeId, String userId, String sourceId) {
  final base = importedRecipeId(userId, sourceId);
  return recipeId == base || recipeId.startsWith('$base-');
}

class PendingRecipeWithdrawal implements Exception {
  const PendingRecipeWithdrawal();
}

String pendingRecipeWithdrawalPrefix(String userId) =>
    'pendingRecipeWithdrawal:$userId:';

String pendingRecipeWithdrawalKey(String userId, String recipeId) =>
    '${pendingRecipeWithdrawalPrefix(userId)}$recipeId';

String pendingRecipeDeletionPrefix(String owner) =>
    'pendingRecipeDeletion:$owner:';

String pendingRecipeDeletionKey(String owner, String id) =>
    '${pendingRecipeDeletionPrefix(owner)}$id';

// The provider and background sync can both write the same recipe. Order
// their remote operations without making the local Undo wait for the network.
final _recipeWrites = <String, Future<void>>{};

Future<void> inRecipeDeletionOrder(
  String key,
  Future<void> Function() write,
) async {
  final previous = _recipeWrites[key];
  final done = Completer<void>();
  _recipeWrites[key] = done.future;
  try {
    if (previous != null) await previous;
    await write();
  } finally {
    if (_recipeWrites[key] == done.future) _recipeWrites.remove(key);
    done.complete();
  }
}

/// Record the last local change before committing the recipe transaction.
Future<void> queueRecipeDeletion(
  SharedPreferences prefs,
  String key,
  bool deleted,
) async {
  final previous = prefs.getString(key);
  final intent =
      '${deleted ? 1 : 0}:${DateTime.now().toUtc().toIso8601String()}';
  try {
    if (!await prefs.setString(key, intent)) {
      throw StateError('Could not record pending recipe change');
    }
  } catch (_) {
    // SharedPreferences changes its cache before the platform write succeeds.
    if (prefs.getString(key) == intent) {
      if (previous == null) {
        await prefs.remove(key);
      } else {
        await prefs.setString(key, previous);
      }
    }
    rethrow;
  }
}

Future<void> syncPendingRecipeDeletions(
  AppDatabase db,
  SupabaseClient client,
  String owner,
  SharedPreferences prefs,
) async {
  final prefix = pendingRecipeDeletionPrefix(owner);
  for (final key in prefs.getKeys().where((key) => key.startsWith(prefix))) {
    await syncPendingRecipeDeletion(
      db,
      client,
      owner,
      prefs,
      key.substring(prefix.length),
    );
  }
}

Future<void> syncPendingRecipeDeletion(
  AppDatabase db,
  SupabaseClient client,
  String owner,
  SharedPreferences prefs,
  String id,
) {
  final key = pendingRecipeDeletionKey(owner, id);
  void checkOwner() {
    final scope = db.accountScope;
    final user = scope == null ? client.auth.currentUser : scope.syncUser;
    if (user == null ||
        user.isAnonymous ||
        user.id != owner ||
        scope?.isLocalLibraryActive == false) {
      throw StateError('Recipe owner is no longer active');
    }
  }

  return inRecipeDeletionOrder(key, () async {
    checkOwner();
    final intent = prefs.getString(key);
    if (intent == null) return;
    final deleted = intent.startsWith('1:');
    final modified = intent.substring(2);
    final row = await (db.select(
      db.recipes,
    )..where((r) => r.id.equals(id))).getSingleOrNull();
    if (row != null &&
        ownsUserRecipe(id, row.vendorId, owner) &&
        row.isDeleted == deleted) {
      final remote = await client
          .from('user_recipes')
          .select('is_deleted,deleted_at,last_modified,revision')
          .eq('id', id)
          .eq('vendor_id', 'usr-$owner')
          .maybeSingle()
          .timeout(NetworkTimeouts.handshake);
      checkOwner();
      // A locally created recipe can still be waiting for its first upload.
      // Allow that upload and check again before acknowledging the Undo.
      if (remote == null && !deleted) return;
      if (remote != null &&
          (remote['is_deleted'] == true) != deleted &&
          prefs.getString(key) == intent) {
        // A delayed delete can be received after its Undo. Compare the time
        // of the deletion itself when available, preserving legacy fallback.
        final timestamp =
            (!deleted ? remote['deleted_at'] as String? : null) ??
            remote['last_modified'] as String?;
        final remoteTime = timestamp == null
            ? null
            : parseCloudTimestamp(timestamp);
        if (remoteTime == null ||
            !remoteTime.isAfter(DateTime.parse(modified))) {
          final write = client
              .from('user_recipes')
              .update({
                'is_deleted': deleted,
                if (deleted) 'ispublic': false,
                'deleted_at': deleted ? modified : null,
                'last_modified': modified,
              })
              .eq('id', id)
              .eq('vendor_id', 'usr-$owner');
          final revision = remote['revision'];
          final received =
              await (revision == null
                      ? write.isFilter('revision', null)
                      : write.eq('revision', revision))
                  .select('id')
                  .timeout(NetworkTimeouts.handshake);
          if (received.length != 1 || received.first['id'] != id) {
            throw StateError('Recipe changed while synchronizing deletion');
          }
        } else if (deleted && prefs.getString(key) == intent) {
          // A newer remote restore takes precedence over this offline deletion.
          await db.transaction(() async {
            if (prefs.getString(key) == intent) {
              await db.recipesDao.restoreRecipe(id);
            }
          });
        }
      }
    }
    checkOwner();
    if (prefs.getString(key) != intent) {
      // Stop this sync before it downloads the superseded tombstone.
      throw StateError('Recipe changed while synchronizing deletion');
    }
    await prefs.remove(key);
  });
}

/// Updates the local audience only after the owner's remote row confirms it.
Future<bool> confirmRecipeWithdrawal(
  AppDatabase db,
  SupabaseClient client,
  String userId,
  String recipeId,
) async {
  User? currentUser() => db.accountScope == null
      ? client.auth.currentUser
      : db.accountScope!.syncUser;
  if (currentUser()?.id != userId || !recipeId.startsWith('usr-$userId-')) {
    return false;
  }

  try {
    final row = await client
        .from('user_recipes')
        .update({
          'ispublic': false,
          'last_modified': DateTime.now().toUtc().toIso8601String(),
        })
        .eq('id', recipeId)
        .eq('vendor_id', 'usr-$userId')
        .select('ispublic')
        .maybeSingle()
        .timeout(NetworkTimeouts.handshake);
    if (currentUser()?.id != userId || row?['ispublic'] != false) {
      return false;
    }

    await db.recipesDao.updateRecipe(
      recipeId,
      const RecipesCompanion(isPublic: drift.Value(false)),
    );
    final prefs = await SharedPreferences.getInstance();
    return await prefs.remove(pendingRecipeWithdrawalKey(userId, recipeId));
  } catch (error) {
    AppLogger.warning('Recipe withdrawal is pending', errorObject: error);
    return false;
  }
}
