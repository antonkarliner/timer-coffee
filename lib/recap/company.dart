import '../providers/database_provider.dart';
import 'album.dart';

/// The finish screen uses one minute immediately before a timed completion.
/// Sample up to six spread-out moments, never send a manual entry, never
/// persist a peer, and avoid presenting the sample as an exhaustive list.
Future<List<String>> encounters(Album album) async {
  final scope = album.db.accountScope;
  final cups = album.diary.cups.where((c) => c.timer).toList();
  if (scope == null || scope.currentUser == null || cups.isEmpty) return [];
  final moments = {
    for (var i = 0; i < 6; i++)
      cups[((cups.length - 1) * i / 5).round()].at.toUtc(),
  };
  final countries = <String>{};
  for (final end in moments.toList().reversed) {
    if (!scope.isActive || !album.active) break;
    try {
      final response = await scope.client
          .rpc(
            'get_brew_peers',
            params: {
              'p_window_start': end
                  .subtract(const Duration(minutes: 1))
                  .toIso8601String(),
              'p_window_end': end.toIso8601String(),
            },
          )
          .timeout(const Duration(seconds: 2));
      if (response is List && response.isNotEmpty && response.first is Map) {
        final codes = response.first['country_codes'];
        if (codes is List) {
          countries.addAll(
            codes
                .whereType<String>()
                .map((s) => s.toUpperCase())
                .where((v) => RegExp(r'^[A-Z]{2}$').hasMatch(v)),
          );
        }
      }
    } catch (_) {
      break;
    }
  }
  return countries.toList()..sort();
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
