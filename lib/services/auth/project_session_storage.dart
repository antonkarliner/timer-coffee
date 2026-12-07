import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Both transport endpoints lead to the same auth project. The Flutter SDK's
/// default key depends on the hostname, including in browser localStorage.
class ProjectSessionStorage {
  static const explicitSignOutKey = 'accountExplicitSignOut';
  static const previousGuestKey = 'accountPreviousGuestStorage';
  static const selectionKey = 'accountSessionSelectionRequired';
  static const ownerKey = 'accountLocalLibraryOwner';

  static Future<LocalStorage> prepare({
    required String directUrl,
    required String proxyUrl,
    required SharedPreferences prefs,
  }) async {
    final project = Uri.parse(directUrl).host;
    final stable = _ProjectLocalStorage(
      persistSessionKey: 'timercoffee-$project-auth',
    );
    await stable.initialize();
    final migrationKey = 'accountSessionStorageMigrated.$project';
    final oldStores = <String, LocalStorage>{};
    final guestStores = <String, String>{};
    if (prefs.getBool(migrationKey) != true) {
      final candidates = <String, String>{};
      for (final url in {directUrl, proxyUrl}) {
        final host = Uri.parse(url).host.split('.').first;
        final key = 'sb-$host-auth-token';
        final old = SharedPreferencesLocalStorage(persistSessionKey: key);
        await old.initialize();
        oldStores[key] = old;
        final raw = await old.accessToken();
        if (raw == null) continue;
        final identity = _userId(raw);
        if (identity != null) {
          if (jsonDecode(raw)['user']['is_anonymous'] == true) {
            guestStores[identity] = key;
          }
          // A single UID can have two independently rotated sessions. Prefer
          // the token with the later expiry when both belong to that UID.
          final previous = candidates[identity];
          if (previous == null || _expiry(raw) > _expiry(previous)) {
            candidates[identity] = raw;
          }
        }
      }
      if (!await stable.hasAccessToken()) {
        final remembered = candidates[prefs.getString(ownerKey)];
        if (remembered != null || candidates.length == 1) {
          await stable.persistSession(remembered ?? candidates.values.single);
        } else if (candidates.length > 1) {
          // Keep the original guest credential in SDK storage until the user
          // chooses that library or signs into an account themselves.
          if (guestStores.length == 1 &&
              !await prefs.setString(
                previousGuestKey,
                guestStores.values.single,
              )) {
            throw StateError('Could not preserve the guest library');
          }
          if (!await prefs.setBool(selectionKey, true)) {
            throw StateError('Could not persist account selection');
          }
        }
      }
      // Mark the decision before cleanup. A partial cleanup must never turn a
      // conflict into an apparently unambiguous credential on the next boot.
      if (!await prefs.setBool(migrationKey, true)) {
        throw StateError('Could not persist auth storage migration');
      }
    }

    for (final old in oldStores.entries) {
      if (old.key != prefs.getString(previousGuestKey)) {
        await old.value.removePersistedSession();
      }
    }
    final departed = prefs.getString(explicitSignOutKey);
    if (departed != null) {
      final raw = await stable.accessToken();
      if (raw != null && _userId(raw) == departed) {
        await stable.removePersistedSession();
      }
      if (prefs.getString(ownerKey) == departed) await prefs.remove(ownerKey);
      await prefs.remove(explicitSignOutKey);
    }
    return stable;
  }

  static Future<String?> readPreviousGuest(SharedPreferences prefs) async {
    final key = prefs.getString(previousGuestKey);
    if (key == null) return null;
    final old = SharedPreferencesLocalStorage(persistSessionKey: key);
    await old.initialize();
    final raw = await old.accessToken();
    if (raw == null ||
        _userId(raw) == null ||
        jsonDecode(raw)['user']['is_anonymous'] != true) {
      return null;
    }
    return raw;
  }

  static Future<void> clearPreviousGuest(SharedPreferences prefs) async {
    final key = prefs.getString(previousGuestKey);
    if (key == null) return;
    final old = SharedPreferencesLocalStorage(persistSessionKey: key);
    await old.initialize();
    await old.removePersistedSession();
    await prefs.remove(previousGuestKey);
  }

  static String? _userId(String raw) {
    try {
      final value = jsonDecode(raw);
      if (value is! Map<String, dynamic>) return null;
      final session = Session.fromJson(value);
      if (session != null &&
          session.user.id.isNotEmpty &&
          session.accessToken.isNotEmpty) {
        return session.user.id;
      }
    } on FormatException {
      // The old value isn't JSON.
    } on TypeError {
      // A partial or incompatible old value cannot be restored by the SDK.
    }
    return null;
  }

  static int _expiry(String raw) {
    final value = jsonDecode(raw)['expires_at'];
    return value is int ? value : 0;
  }
}

/// Migration needs to read the stable store before Supabase initializes it.
/// The SDK implementation assigns a late-final preferences instance on native.
class _ProjectLocalStorage extends SharedPreferencesLocalStorage {
  _ProjectLocalStorage({required super.persistSessionKey});

  Future<void>? _initialization;

  @override
  Future<void> initialize() => _initialization ??= super.initialize();
}
