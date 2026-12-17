import '../models/bean_recommendation_model.dart';
import '../models/roaster_profile_model.dart';
import 'roaster_matching.dart';

/// Public candidates only. Inventory matching stays on the device.
class ExploreRoasters {
  const ExploreRoasters({this.country, required this.candidates});

  final String? country;
  final List<RoasterProfileModel> candidates;

  List<RoasterProfileModel> select(
    Iterable<String> inventory,
    Iterable<BeanRecommendation> picks, {
    int limit = 3,
  }) {
    final names = {
      ...inventory.map(normalizeRoasterName),
      for (final item in picks) normalizeRoasterName(item.roasterName),
    };
    final slugs = {for (final item in picks) item.roasterSlug};
    final result = <RoasterProfileModel>[];
    void take(Iterable<RoasterProfileModel> rows, int limit) {
      for (final row in rows) {
        if (result.length >= limit) break;
        if (!row.isActive ||
            row.slug.isEmpty ||
            row.roasterName.trim().isEmpty ||
            slugs.contains(row.slug) ||
            row.matchableRoasterNames.any(names.contains)) {
          continue;
        }
        result.add(row);
        names.addAll(row.matchableRoasterNames);
        slugs.add(row.slug);
      }
    }

    if (country != null) {
      // Keep about two thirds local, whether showing a preview or a full list.
      take(
        candidates.where((row) => row.country == country),
        (limit * 2 / 3).ceil(),
      );
      take(candidates.where((row) => row.country != country), limit);
    }
    // A small market or an unknown region shouldn't leave blank slots.
    take(candidates, limit);
    return result;
  }
}
