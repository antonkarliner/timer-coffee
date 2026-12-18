import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:coffee_timer/database/account_database_scope.dart';
import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/providers/database_provider.dart';
import 'package:coffee_timer/providers/user_recipe_provider.dart';
import 'package:coffee_timer/services/recipe_publication.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'interrupted_library_data_test.dart'
    show addRecipe, owner, recipeId, session;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final key = pendingRecipeDeletionKey(owner, recipeId);
  late Session? current;
  late File file;
  late AppDatabase db;
  late UserRecipeProvider recipes;
  late DatabaseProvider sync;
  late SharedPreferences prefs;
  late bool remoteDeleted;
  String? deletedAt;
  late String modified;
  late int revision;
  final attempts = <bool>[];
  final writes = <bool>[];
  final requests = <http.Request>[];
  bool? failBeforeWrite;
  bool? failAfterWrite;
  bool conflict = false;
  Future<void> Function(bool)? delayResponse;

  Future<http.Response> respond(http.Request request) async {
    requests.add(request);
    final query = request.url.queryParameters;
    Object result = [];
    if (request.method == 'PATCH') {
      final body = jsonDecode(request.body) as Map;
      final deleted = body['is_deleted'] as bool;
      attempts.add(deleted);
      if (failBeforeWrite == deleted) throw http.ClientException('Offline');
      if (!conflict &&
          (query['revision'] == null || query['revision'] == 'eq.r$revision')) {
        remoteDeleted = deleted;
        deletedAt = body['deleted_at'] as String?;
        modified = body['last_modified'] as String;
        revision++;
        writes.add(deleted);
        await delayResponse?.call(deleted);
        if (failAfterWrite == deleted) throw http.ClientException('Lost reply');
        result = [
          {'id': recipeId},
        ];
      }
    } else if (query['id'] == 'eq.$recipeId') {
      result = [
        {
          'id': recipeId,
          'is_deleted': remoteDeleted,
          'deleted_at': deletedAt,
          'ispublic': false,
          'last_modified': modified,
          'revision': 'r$revision',
        },
      ];
    } else if (query['is_deleted'] == 'eq.true' && remoteDeleted) {
      result = [
        {'id': recipeId},
      ];
    }
    return http.Response(
      jsonEncode(result),
      200,
      request: request,
      headers: {'content-type': 'application/json'},
    );
  }

  Future<void> open() async {
    final scope = AccountDatabaseScope(
      userId: owner,
      partitionId: 'user:$owner',
      currentSession: () => current,
      localPartitionIsActive: () =>
          current == null || current?.user.id == owner,
      supabaseUrl: 'https://test.invalid',
      supabaseKey: 'key',
      httpClient: MockClient(respond),
    );
    addTearDown(scope.client.dispose);
    db = AppDatabase(NativeDatabase(file), accountScope: scope);
    recipes = UserRecipeProvider(db);
    sync = DatabaseProvider(db);
    prefs = await SharedPreferences.getInstance();
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    current = session(owner);
    remoteDeleted = false;
    deletedAt = null;
    modified = '2020-01-01T00:00:00Z';
    revision = 1;
    attempts.clear();
    writes.clear();
    requests.clear();
    failBeforeWrite = failAfterWrite = null;
    conflict = false;
    delayResponse = null;
    final dir = await Directory.systemTemp.createTemp('recipe-undo');
    addTearDown(() => dir.delete(recursive: true));
    file = File('${dir.path}/library.sqlite');
    await open();
    addTearDown(() => db.close());
    await addRecipe(db);
    await prefs.setString(
      'lastUserRecipeSyncTimestamp.user:$owner',
      DateTime.now().toUtc().toIso8601String(),
    );
  });

  Future<void> expectLocal(bool deleted) async {
    final row = await db.select(db.recipes).getSingle();
    expect(row.isDeleted, deleted);
    expect(row.deletedAt != null, deleted);
    expect(row.isPublic, isFalse);
    expect((await db.select(db.steps).getSingle()).description, 'Pour');
  }

  test(
    'signed-in Undo survives failed sync, offline restart and an account change',
    () async {
      await recipes.deleteUserRecipe(recipeId);
      await expectLocal(true);
      failBeforeWrite = false;
      await recipes.restoreUserRecipe(recipeId);
      await sync.syncUserRecipes(owner);
      await expectLocal(false);
      expect(attempts, [true, false, false]);
      expect(remoteDeleted, isTrue);
      await prefs.reload();
      final intent = prefs.getString(key);
      expect(intent, startsWith('0:'));

      await db.close();
      current = null;
      await open();
      await expectLocal(false);
      final count = requests.length;
      await sync.syncUserRecipes(owner);
      current = session('other');
      await sync.syncUserRecipes('other');
      await expectLater(recipes.restoreUserRecipe(recipeId), throwsStateError);
      expect(requests, hasLength(count));
      expect(prefs.getString(key), intent);

      current = session(owner);
      failBeforeWrite = null;
      await sync.syncUserRecipes(owner);
      await sync.syncUserRecipes(owner);
      await expectLocal(false);
      expect(writes, [true, false]);
      expect(remoteDeleted, isFalse);
      expect(prefs.containsKey(key), isFalse);
      for (final request in requests.where((r) => r.method == 'PATCH')) {
        expect(request.url.queryParameters['vendor_id'], 'eq.usr-$owner');
        expect(request.url.queryParameters['id'], 'eq.$recipeId');
        final body = jsonDecode(request.body) as Map;
        expect(body['ispublic'], isNot(true));
        if (body['is_deleted'] == false) {
          expect(request.url.queryParameters['revision'], 'eq.r2');
          expect(body['deleted_at'], isNull);
        }
      }

      // A later deletion from another device must still be applied.
      remoteDeleted = true;
      await sync.syncUserRecipes(owner);
      await expectLocal(true);
    },
  );

  for (final replay in [false, true]) {
    test(
      'Undo wins while the ${replay ? 'replayed' : 'signed-in'} delete reply is delayed',
      () async {
        final received = Completer<void>();
        final release = Completer<void>();
        delayResponse = (deleted) async {
          if (deleted) {
            received.complete();
            await release.future;
            // The server received the delete after the local Undo.
            modified = DateTime.now()
                .toUtc()
                .add(const Duration(minutes: 1))
                .toIso8601String();
          }
        };
        if (replay) {
          current = null;
          await recipes.deleteUserRecipe(recipeId);
          current = session(owner);
        }
        final deleting = replay
            ? sync.syncUserRecipes(owner)
            : recipes.deleteUserRecipe(recipeId);
        await received.future;
        try {
          await recipes.restoreUserRecipe(recipeId);
          await expectLocal(false);
          expect(prefs.getString(key), startsWith('0:'));
        } finally {
          release.complete();
        }
        await deleting;
        await sync.syncUserRecipes(owner);
        await expectLocal(false);
        expect(writes, [true, false]);
        expect(remoteDeleted, isFalse);
        expect(prefs.containsKey(key), isFalse);
      },
    );
  }

  test(
    'a lost Undo reply and concurrent retries do not duplicate the write',
    () async {
      await recipes.deleteUserRecipe(recipeId);
      failAfterWrite = false;
      await recipes.restoreUserRecipe(recipeId);
      await Future.wait([
        sync.syncUserRecipes(owner),
        sync.syncUserRecipes(owner),
      ]);
      await expectLocal(false);
      expect(attempts, [true, false]);
      expect(remoteDeleted, isFalse);
      expect(prefs.containsKey(key), isFalse);
    },
  );

  test(
    'an unconfirmed signed-in delete leaves the local recipe live',
    () async {
      conflict = true;
      await expectLater(recipes.deleteUserRecipe(recipeId), throwsStateError);
      await expectLocal(false);
      expect(writes, isEmpty);
      expect(prefs.containsKey(key), isFalse);
    },
  );

  test(
    'a failed second delete preserves Undo until a revision check succeeds',
    () async {
      await recipes.deleteUserRecipe(recipeId);
      conflict = true;
      await recipes.restoreUserRecipe(recipeId);
      await sync.syncUserRecipes(owner);
      await expectLocal(false);
      final intent = prefs.getString(key);
      expect(intent, startsWith('0:'));
      conflict = false;
      failBeforeWrite = true;
      await expectLater(
        recipes.deleteUserRecipe(recipeId),
        throwsA(isA<http.ClientException>()),
      );
      await expectLocal(false);
      expect(prefs.getString(key), intent);
      await sync.syncUserRecipes(owner);
      expect(writes, [true, false]);
      expect(prefs.containsKey(key), isFalse);
      await expectLocal(false);
    },
  );

  test('a newer successful delete retires a failed Undo', () async {
    await recipes.deleteUserRecipe(recipeId);
    failBeforeWrite = false;
    await recipes.restoreUserRecipe(recipeId);
    await recipes.deleteUserRecipe(recipeId);
    failBeforeWrite = null;
    await sync.syncUserRecipes(owner);
    expect(writes, [true, true]);
    expect(prefs.containsKey(key), isFalse);
    await expectLocal(true);
  });

  test('a late Undo response cannot clear a newer retained delete', () async {
    await recipes.deleteUserRecipe(recipeId);
    final received = Completer<void>();
    final release = Completer<void>();
    delayResponse = (deleted) async {
      if (!deleted) {
        received.complete();
        await release.future;
      }
    };
    await recipes.restoreUserRecipe(recipeId);
    await received.future;
    try {
      current = null;
      await recipes.deleteUserRecipe(recipeId);
      expect(prefs.getString(key), startsWith('1:'));
    } finally {
      release.complete();
    }
    current = session(owner);
    await sync.syncUserRecipes(owner);
    expect(writes, [true, false, true]);
    expect(remoteDeleted, isTrue);
    expect(prefs.containsKey(key), isFalse);
    await expectLocal(true);
  });

  test(
    'failed local Undo preserves a retained deletion, and rejects a mismatched vendor',
    () async {
      current = null;
      await recipes.deleteUserRecipe(recipeId);
      final intent = prefs.getString(key);
      expect(intent, startsWith('1:'));
      await db.customStatement('''
      CREATE TRIGGER reject_restore BEFORE UPDATE ON recipes WHEN NEW.is_deleted = 0
      BEGIN SELECT RAISE(ABORT, 'restore failed'); END
    ''');
      await expectLater(
        recipes.restoreUserRecipe(recipeId),
        throwsA(
          predicate((error) => error.toString().contains('restore failed')),
        ),
      );
      await expectLocal(true);
      expect(prefs.getString(key), intent);

      current = session(owner);
      await db.recipesDao.updateRecipe(
        recipeId,
        const RecipesCompanion(vendorId: Value('usr-other')),
      );
      await expectLater(recipes.deleteUserRecipe(recipeId), throwsStateError);
      await expectLater(recipes.restoreUserRecipe(recipeId), throwsStateError);
      expect(requests, isEmpty);
      expect(prefs.getString(key), intent);
    },
  );
}
