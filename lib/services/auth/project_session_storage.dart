import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../config/network_timeouts.dart';

enum GuestLibrary { single, direct, proxy }

/// Both transport endpoints lead to the same auth project. The Flutter SDK's
/// default key depends on the hostname, including in browser localStorage.
class ProjectSessionStorage {
  static const explicitSignOutKey = 'accountExplicitSignOut';
  static const previousGuestKey = 'accountPreviousGuestStorage';
  static const _guestLibrariesKey = 'accountGuestLibraries';
  static const ambiguousLegacyDataKey = 'accountLegacyDataAmbiguous';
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
    final departed = prefs.getString(explicitSignOutKey);
    final migrated = prefs.getBool(migrationKey) == true;
    final pending =
        prefs.getBool(selectionKey) == true ||
        (!migrated && prefs.getBool(ambiguousLegacyDataKey) == true);
    // An earlier build could stop after marking a conflict as migrated but
    // before removing the old keys. Salvage surviving guests, never elect one.
    if (!migrated ||
        (pending &&
            !prefs.containsKey(_guestLibrariesKey) &&
            !prefs.containsKey(previousGuestKey))) {
      final oldStores = <String, LocalStorage>{};
      final guestStores = <String, String>{};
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
          // A single UID can have two independently rotated sessions. Prefer
          // the token with the later expiry when both belong to that UID.
          final previous = candidates[identity];
          if (previous == null || _expiry(raw) > _expiry(previous)) {
            candidates[identity] = raw;
            if (identity != departed &&
                jsonDecode(raw)['user']['is_anonymous'] == true) {
              guestStores[identity] = key;
            } else {
              guestStores.remove(identity);
            }
          }
        }
      }
      if (pending || !await stable.hasAccessToken()) {
        final owner = prefs.getString(ownerKey);
        final remembered = owner == departed ? null : candidates[owner];
        if (!pending && (remembered != null || candidates.length == 1)) {
          await stable.persistSession(remembered ?? candidates.values.single);
        } else if (pending || candidates.length > 1) {
          // Keep credentials in the SDK's original storage namespace. The
          // ordered map binds each route to its UID, even after switching.
          // A lone key left by interrupted cleanup may also have been one
          // of two guests. It cannot establish ownership of legacy records.
          if (guestStores.length == 2 ||
              ((pending || candidates.containsKey(departed)) &&
                  !prefs.containsKey(previousGuestKey) &&
                  guestStores.isNotEmpty)) {
            if (!await prefs.setBool(ambiguousLegacyDataKey, true) ||
                !await prefs.setString(
                  _guestLibrariesKey,
                  jsonEncode(guestStores),
                )) {
              throw StateError('Could not preserve the guest libraries');
            }
          } else if (guestStores.length == 1 &&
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
      if (!migrated && !await prefs.setBool(migrationKey, true)) {
        throw StateError('Could not persist auth storage migration');
      }
      final retained = _guestStores(prefs).values;
      for (final old in oldStores.entries) {
        if (old.key != prefs.getString(previousGuestKey) &&
            !retained.contains(old.key)) {
          await old.value.removePersistedSession();
        }
      }
    }

    if (prefs.getBool(selectionKey) != true) {
      // Finish cleanup if the process stopped after a registered sign-in.
      await clearPreviousGuest(prefs);
    }
    if (departed != null) {
      await forgetDepartedGuest(prefs, departed);
      final raw = await stable.accessToken();
      final saved = raw == null ? null : _userId(raw);
      if (saved == departed || _guestStores(prefs).containsKey(saved)) {
        // A crash before the last switch reached stable storage can leave
        // the other guest here. It must remain an explicit choice.
        await stable.removePersistedSession();
      }
      if (prefs.getString(ownerKey) == departed) await prefs.remove(ownerKey);
      await prefs.remove(explicitSignOutKey);
    }
    return stable;
  }

  static Map<String, String> _guestStores(SharedPreferences prefs) {
    final raw = prefs.getString(_guestLibrariesKey);
    if (raw == null) return const {};
    return Map<String, String>.from(jsonDecode(raw) as Map);
  }

  static bool hasGuestLibraries(SharedPreferences prefs) =>
      prefs.containsKey(_guestLibrariesKey);

  static List<GuestLibrary> choices(SharedPreferences prefs, User? current) {
    if (prefs.getBool(selectionKey) != true) return const [];
    final ids = _guestStores(prefs).keys.toList();
    if (ids.length == 2) {
      if (current != null &&
          (!current.isAnonymous || !ids.contains(current.id))) {
        return const [];
      }
      return [
        if (ids.first != current?.id) GuestLibrary.direct,
        if (ids.last != current?.id) GuestLibrary.proxy,
      ];
    }
    return current == null &&
            (ids.length == 1 || prefs.containsKey(previousGuestKey))
        ? const [GuestLibrary.single]
        : const [];
  }

  static Future<String?> readPreviousGuest(
    SharedPreferences prefs, {
    GuestLibrary choice = GuestLibrary.single,
  }) async {
    final pair = _guestStores(prefs);
    final id = switch (choice) {
      GuestLibrary.single => pair.length == 1 ? pair.keys.single : null,
      GuestLibrary.direct => pair.length == 2 ? pair.keys.first : null,
      GuestLibrary.proxy => pair.length == 2 ? pair.keys.last : null,
    };
    final key = pair.isEmpty && choice == GuestLibrary.single
        ? prefs.getString(previousGuestKey)
        : pair[id];
    if (key == null) return null;
    final old = SharedPreferencesLocalStorage(persistSessionKey: key);
    await old.initialize();
    final raw = await old.accessToken();
    if (raw == null) return null;
    final uid = _userId(raw);
    if (uid == null ||
        (id != null && id != uid) ||
        uid == prefs.getString(explicitSignOutKey) ||
        jsonDecode(raw)['user']['is_anonymous'] != true) {
      return null;
    }
    return raw;
  }

  /// Never refresh a candidate on the live auth client. A failed refresh
  /// signs out its current session and a successful one publishes the new
  /// identity before the caller can check it. A second GoTrueClient would
  /// also broadcast those changes to the first client on the web.
  static Future<Session?> verifyGuest(
    String raw, {
    required String supabaseUrl,
    required String supabaseKey,
  }) async {
    final saved = Session.fromJson(jsonDecode(raw))!;
    final authUrl = '$supabaseUrl/auth/v1';
    final refresh = saved.refreshToken;
    final expired = saved.isExpired;
    if (expired && (refresh == null || refresh.isEmpty)) return null;
    final request = expired
        ? http.post(
            Uri.parse('$authUrl/token?grant_type=refresh_token'),
            headers: {
              'apikey': supabaseKey,
              'Authorization': 'Bearer $supabaseKey',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({'refresh_token': refresh}),
          )
        : http.get(
            Uri.parse('$authUrl/user'),
            headers: {
              'apikey': supabaseKey,
              'Authorization': 'Bearer ${saved.accessToken}',
            },
          );
    final response = await request.timeout(NetworkTimeouts.handshake);
    if (response.statusCode != 200) return null;
    final data = jsonDecode(utf8.decode(response.bodyBytes));
    if (data is! Map<String, dynamic>) return null;
    final Session? candidate;
    if (expired) {
      candidate = Session.fromJson(data);
    } else {
      final user = User.fromJson(data);
      if (user == null) return null;
      candidate = saved.copyWith(user: user);
    }
    if (candidate == null ||
        candidate.accessToken.isEmpty ||
        (expired && candidate.refreshToken?.isNotEmpty != true) ||
        candidate.isExpired ||
        !candidate.user.isAnonymous ||
        candidate.user.id != saved.user.id) {
      return null;
    }
    return candidate;
  }

  /// The SDK rotates refresh tokens in the stable store. Save the latest
  /// session before a switch replaces it, so switching back still works.
  static Future<void> saveCurrentGuest(
    SharedPreferences prefs,
    Session session,
  ) async {
    final key = _guestStores(prefs)[session.user.id];
    if (key == null || !session.user.isAnonymous) return;
    final old = SharedPreferencesLocalStorage(persistSessionKey: key);
    await old.initialize();
    await old.persistSession(jsonEncode(session.toJson()));
  }

  static Future<void> forgetDepartedGuest(
    SharedPreferences prefs,
    String departed,
  ) async {
    final pair = _guestStores(prefs);
    if (!pair.containsKey(departed)) return;
    final key = pair.remove(departed)!;
    await _removeSession(key);
    if (!await prefs.setString(_guestLibrariesKey, jsonEncode(pair))) {
      throw StateError('Could not retire the signed-out guest');
    }
  }

  static Future<void> _removeSession(String key) async {
    final old = SharedPreferencesLocalStorage(persistSessionKey: key);
    await old.initialize();
    await old.removePersistedSession();
  }

  static Future<void> clearPreviousGuest(SharedPreferences prefs) async {
    final key = prefs.getString(previousGuestKey);
    if (key != null) {
      await _removeSession(key);
      await prefs.remove(previousGuestKey);
    }
    if (prefs.containsKey(_guestLibrariesKey)) {
      for (final key in _guestStores(prefs).values) {
        await _removeSession(key);
      }
      await prefs.remove(_guestLibrariesKey);
    }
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
