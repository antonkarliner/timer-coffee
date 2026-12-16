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
