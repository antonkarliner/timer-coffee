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

/// Journal a delete or undo performed in a retained library. The local
/// transaction determines the final state; only the matching owner can replay.
Future<void> queueOfflineRecipeDeletion(
  AppDatabase db,
  Recipe? row,
  bool deleted,
) async {
  final scope = db.accountScope;
  if (scope == null ||
      scope.currentUser != null ||
      !scope.isLocalLibraryActive ||
      row == null) {
    return;
  }
  final owner = scope.userId;
  if (owner == null || !ownsUserRecipe(row.id, row.vendorId, owner)) return;
  final prefs = await SharedPreferences.getInstance();
  if (!await prefs.setString(
    '${pendingRecipeDeletionPrefix(owner)}${row.id}',
    '${deleted ? 1 : 0}:${DateTime.now().toUtc().toIso8601String()}',
  )) {
    throw StateError('Could not record offline recipe change');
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
    final intent = prefs.getString(key);
    if (intent == null) continue;
    final id = key.substring(prefix.length);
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
          .select('is_deleted,last_modified,revision')
          .eq('id', id)
          .eq('vendor_id', 'usr-$owner')
          .maybeSingle()
          .timeout(NetworkTimeouts.handshake);
      if (remote != null &&
          (remote['is_deleted'] == true) != deleted &&
          prefs.getString(key) == intent) {
        final timestamp = remote['last_modified'] as String?;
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
          if (received.isEmpty) {
            throw StateError('Recipe changed while synchronizing deletion');
          }
        } else if (deleted && prefs.getString(key) == intent) {
          // A newer remote restore takes precedence over this offline deletion.
          await db.recipesDao.restoreRecipe(id);
        }
      }
    }
    if (prefs.getString(key) == intent) await prefs.remove(key);
  }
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
      : db.accountScope!.currentUser;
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
