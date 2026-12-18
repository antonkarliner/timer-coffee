import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../providers/database_provider.dart';
import 'album.dart';

typedef EncounterSample = ({int eligible, int checked, int failed});

class EncounterResult {
  const EncounterResult(
    this.countries, {
    this.sample,
    this.unavailable = false,
  });

  final List<String> countries;
  final EncounterSample? sample;
  final bool unavailable;
}

List<String>? _codes(Object? result) {
  if (result case [{'country_codes': final List codes}]) {
    return codes
        .whereType<String>()
        .map((s) => s.trim().toUpperCase())
        .where((v) => RegExp(r'^[A-Z]{2}$').hasMatch(v))
        .toSet()
        .toList()
      ..sort();
  }
  return null;
}

Future<EncounterResult> encounters(Album album) async {
  const empty = EncounterResult([]);
  const unavailable = EncounterResult([], unavailable: true);
  final scope = album.db.accountScope;
  final user = scope?.currentUser;
  if (scope == null || user == null || !scope.isActive || !album.active) {
    return empty;
  }

  // A new installation may still be downloading its local diary. Let the
  // server use the signed-in library even if this device has no cups yet.
  if (!user.isAnonymous) {
    try {
      final result = await scope.client
          .rpc(
            'get_recap_countries_2026',
            params: {
              'p_start_offset_minutes': DateTime(2026).timeZoneOffset.inMinutes,
              'p_end_offset_minutes': DateTime(2027).timeZoneOffset.inMinutes,
            },
          )
          .timeout(const Duration(seconds: 5));
      if (!scope.isActive || !album.active) return empty;
      final countries = _codes(result);
      return countries == null ? unavailable : EncounterResult(countries);
    } on PostgrestException catch (error) {
      // Only a server still missing the annual RPC uses the earlier sample.
      // Never send brew times after an empty result, timeout or auth error.
      if (error.code != 'PGRST202') return unavailable;
    } catch (_) {
      return unavailable;
    }
  }

  // Guests have no synced diary. As on Finish, use only explicit timers.
  // Never send historical entries with an unknown source.
  if (!scope.isActive || !album.active) return empty;
  final timed = album.diary.cups.where((c) => c.timer).toList();
  if (timed.isEmpty) return empty;
  // Preserve the same evenly spaced endpoints across replays and versions.
  const limit = 6;
  final sample = {
    for (var i = 0; i < limit; i++)
      timed[((timed.length - 1) * i / (limit - 1)).round()].at.toUtc(),
  };

  // The six requests share a latency budget. An empty country list is a
  // successful lookup. Malformed, failed and timed-out minutes are unknown.
  Future<List<String>?> lookup(DateTime end) async {
    try {
      final result = await scope.client
          .rpc(
            'get_brew_peers',
            params: {
              'p_window_start': end
                  .subtract(const Duration(minutes: 1))
                  .toIso8601String(),
              'p_window_end': end.toIso8601String(),
            },
          )
          .timeout(const Duration(seconds: 3));
      return _codes(result);
    } catch (_) {
      // Keep the results from the other minutes without retrying.
      return null;
    }
  }

  final results = await Future.wait(sample.map(lookup));
  if (!scope.isActive || !album.active) return empty;
  final checked = results.nonNulls.length;
  return EncounterResult(
    results.nonNulls.expand((c) => c).toSet().toList()..sort(),
    sample: (
      eligible: timed.length,
      checked: checked,
      failed: sample.length - checked,
    ),
  );
}

/// Lower bound for this edition, also available offline. Count distinct
/// upper(trim(country_code)) in global_stats, restricted to countryAlpha3's
/// recognized codes, from 2026-01-01 through 2026-12-16 inclusive (UTC).
/// Country reporting is optional. This is unrelated to personal encounters.
const knownBrewingRegions2026 = 116;

Future<double?> worldwide(DatabaseProvider? provider) async {
  if (provider == null) return null;
  try {
    final value = await provider
        // global_stats_range_sum includes both endpoints.
        .fetchGlobalBrewedCoffeeAmountAggregated(
          DateTime(2026),
          DateTime(2026, 12, 31),
        )
        .timeout(const Duration(seconds: 4));
    return value > 0 && value.isFinite ? value : null;
  } catch (_) {
    return null;
  }
}
