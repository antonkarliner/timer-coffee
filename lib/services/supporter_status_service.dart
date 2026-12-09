import 'package:shared_preferences/shared_preferences.dart';

import '../utils/app_logger.dart';

/// Local, one-way marker that this install has completed an in-app support
/// purchase (a tip or a monthly supporter subscription), written from the
/// purchase path. Nothing clears it, and nothing in the UI reads it yet.
class SupporterStatusService {
  SupporterStatusService({SharedPreferences? prefs}) : _injectedPrefs = prefs;

  /// The SharedPreferences key holding the marker.
  static const hasSupportedKey = 'supporter_has_supported';

  final SharedPreferences? _injectedPrefs;
  SharedPreferences? _resolvedPrefs;

  /// Synchronous read of the marker. False until [recordSupported] has
  /// resolved prefs on this instance, or an instance was injected.
  bool get hasSupported =>
      (_injectedPrefs ?? _resolvedPrefs)?.getBool(hasSupportedKey) ?? false;

  /// Marks this install as having supported the app. Idempotent, and it
  /// swallows failures so it can never throw into the purchase stream. Prefs
  /// are obtained lazily here, never in a constructor, because the purchase
  /// manager exists before SharedPreferences may be initialised.
  Future<void> recordSupported() async {
    try {
      final prefs = _injectedPrefs ?? await SharedPreferences.getInstance();
      _resolvedPrefs = prefs;
      if (prefs.getBool(hasSupportedKey) != true) {
        await prefs.setBool(hasSupportedKey, true);
      }
    } catch (e) {
      AppLogger.debug('Failed to record supporter status', errorObject: e);
    }
  }
}
