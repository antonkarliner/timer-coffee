import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../database/database.dart';
import '../utils/app_logger.dart';
import 'recipe_publication.dart';
import 'system_discovery.dart';

/// One preference for the whole installation, including offline guests. It
/// stays above the account-specific router and never needs an auth session.
class PersonalRecipeDiscovery extends ChangeNotifier {
  PersonalRecipeDiscovery(this._prefs, {required this.supported})
    : _enabled = _prefs.getBool(_key) ?? true;

  static const _key = 'personalRecipeDiscovery';
  final SharedPreferences _prefs;
  final bool supported;
  bool _enabled;
  bool get enabled => _enabled;
  int _revision = 0;

  static Future<PersonalRecipeDiscovery> load(SharedPreferences prefs) async {
    var supported = false;
    if (!kIsWeb) {
      final device = DeviceInfoPlugin();
      try {
        if (defaultTargetPlatform == TargetPlatform.android) {
          supported = (await device.androidInfo).version.sdkInt >= 31;
        } else if (defaultTargetPlatform == TargetPlatform.iOS) {
          final version = (await device.iosInfo).systemVersion;
          supported = (int.tryParse(version.split('.').first) ?? 0) >= 16;
        }
      } catch (_) {
        // The native bridge guards its own OS availability. Keep the opt-out
        // accessible if the device-info plugin cannot report a version.
        supported =
            defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS;
      }
    }
    final result = PersonalRecipeDiscovery(prefs, supported: supported);
    if (!result.enabled) unawaited(result.clear());
    return result;
  }

  String? ownerFor(AppDatabase db) =>
      supported && enabled ? localRecipeOwner(db, null) : null;

  // A local ID embeds the account UUID and may encode the import source.
  // Stable across edits and cold launches, without a second ID mapping table.
  static String identifier(AppDatabase db, String recipeId) {
    final key = jsonEncode([
      db.accountScope!.isShared ? 'device' : db.accountScope!.partitionId,
      recipeId,
    ]);
    return 'p_${sha256.convert(utf8.encode(key))}';
  }

  /// Invalidate queued snapshots immediately, even during a slow OS write.
  /// Replacing the next full catalog also retries a failed removal.
  Future<bool> clear() async {
    if (!supported) return true;
    try {
      await SystemDiscovery.clearPersonal();
      return true;
    } catch (_) {
      AppLogger.warning('Could not clear personal recipe search results');
      return false;
    }
  }

  Future<bool> setEnabled(bool value) async {
    if (!supported) return false;
    final revision = ++_revision;
    final previous = _enabled;
    // Stop publication and further launches before waiting for storage.
    if (!value) {
      _enabled = false;
      notifyListeners();
    }
    final cleared = value ? Future.value(true) : clear();
    bool saved;
    try {
      saved = await _prefs.setBool(_key, value);
    } catch (_) {
      saved = false;
    }
    if (_revision == revision) {
      final next = saved ? value : previous;
      if (_enabled != next) {
        _enabled = next;
        notifyListeners();
      }
    }
    return await cleared && saved;
  }
}
