import 'package:coffee_timer/models/bean_recommendation_model.dart';
import 'package:coffee_timer/models/roaster_profile_model.dart';
import 'package:coffee_timer/utils/explore_roasters.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  RoasterProfileModel profile(String slug, String country) =>
      RoasterProfileModel(
        id: slug,
        slug: slug,
        coffeeRoasterId: 1,
        roasterName: slug,
        isActive: true,
        country: country,
      );
  final rows = [
    for (final name in ['Café', 'A', 'A', 'B', 'C']) profile(name, 'France'),
    profile('D', 'Italy'),
    profile('E', 'Spain'),
  ];
  test(
    'two new local roasters and a third from another country, without duplicates',
    () {
      final picks = ExploreRoasters(country: 'France', candidates: rows).select(
        [' CAFE '],
        [
          const BeanRecommendation(
            stockId: '1',
            beanName: 'Bean',
            roasterName: 'Other',
            roasterSlug: 'D',
          ),
        ],
      );
      expect(picks.map((p) => p.slug), ['A', 'B', 'E']);
    },
  );
  test('full lists favor local roasters and backfill from either pool', () {
    for (final local in [1, 10, 15]) {
      final results = ExploreRoasters(
        country: 'France',
        candidates: [
          ...List.generate(
            15,
            (i) => profile('Shop $i', i < local ? 'France' : 'Italy'),
          ),
          profile('Shop 1', 'France'),
        ],
      ).select(['Shop 1'], [], limit: 12);
      expect(results.map((p) => p.slug).toSet(), hasLength(12));
      expect(results.map((p) => p.slug), isNot(contains('Shop 1')));
      expect(
        results.where((p) => p.country == 'France'),
        hasLength(
          local == 1
              ? 1
              : local == 15
              ? 12
              : 8,
        ),
      );
    }
  });

  test('unknown and small markets fall back to other countries', () {
    for (final country in [null, 'Italy']) {
      final picks = ExploreRoasters(
        country: country,
        candidates: rows,
      ).select(['A', 'B', 'C'], []);
      expect(picks.map((p) => p.slug).toSet(), {'Café', 'D', 'E'});
    }
  });
}
