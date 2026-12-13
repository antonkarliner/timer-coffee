import 'package:coffee_timer/models/bean_recommendation_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // The exact payload shape documented for RPC `get_my_recommendations`.
  Map<String, dynamic> fullItemJson() => {
    'stock_id': '0f2f9d1e-1c3b-4a2d-9f6e-5a7b8c9d0e1f',
    'roaster_profile_id': 'a1b2c3d4-1111-2222-3333-444455556666',
    'roaster_slug': 'botanica',
    'roaster_name': 'Botanica Coffee Roasters',
    'roaster_logo_url': 'https://cdn.example.com/logo.png',
    'roaster_logo_mirror_url': 'https://mirror.example.com/logo.png',
    'dominant_color_hex': '#A0642F',
    'bean_name': 'Yirgacheffe Washed',
    'image_url': 'https://cdn.example.com/bag.png',
    'origin_country_codes': ['ET'],
    'process_family': 'washed',
    'roast_level': 'light',
    'brew_style': 'filter',
    'flavor_families': ['berry', 'citrus'],
    'price_amount': 14.5,
    'currency': 'EUR',
    'product_url': 'https://shop.example.com/yirgacheffe',
    'reason': 'You brewed washed Ethiopians all month.',
    'mode': 'your_roaster',
  };

  Map<String, dynamic> fullResultJson() => {
    'has_recommendations': true,
    'generated_at': '2026-11-16T10:00:00+00:00',
    'stale': false,
    'items': [fullItemJson()],
  };

  group('BeanRecommendation.fromJson', () {
    test('parses a full item', () {
      final item = BeanRecommendation.fromJson(fullItemJson())!;
      expect(item.stockId, '0f2f9d1e-1c3b-4a2d-9f6e-5a7b8c9d0e1f');
      expect(item.roasterProfileId, 'a1b2c3d4-1111-2222-3333-444455556666');
      expect(item.roasterSlug, 'botanica');
      expect(item.roasterName, 'Botanica Coffee Roasters');
      expect(item.roasterLogoUrl, 'https://cdn.example.com/logo.png');
      expect(item.roasterLogoMirrorUrl, 'https://mirror.example.com/logo.png');
      expect(item.dominantColorHex, '#A0642F');
      expect(item.beanName, 'Yirgacheffe Washed');
      expect(item.imageUrl, 'https://cdn.example.com/bag.png');
      expect(item.originCountryCodes, ['ET']);
      expect(item.processFamily, 'washed');
      expect(item.roastLevel, 'light');
      expect(item.brewStyle, 'filter');
      expect(item.flavorFamilies, ['berry', 'citrus']);
      expect(item.priceAmount, 14.5);
      expect(item.currency, 'EUR');
      expect(item.productUrl, 'https://shop.example.com/yirgacheffe');
      expect(item.reason, 'You brewed washed Ethiopians all month.');
      expect(item.mode, 'your_roaster');
    });

    test('parses nullable and optional fields when missing', () {
      final item = BeanRecommendation.fromJson({
        'stock_id': 'stock-1',
        'bean_name': 'Kirinyaga AA',
        'roaster_name': 'Kompanion',
      })!;
      expect(item.roasterProfileId, isNull);
      expect(item.roasterSlug, isNull);
      expect(item.roasterLogoUrl, isNull);
      expect(item.roasterLogoMirrorUrl, isNull);
      expect(item.dominantColorHex, isNull);
      expect(item.imageUrl, isNull);
      expect(item.originCountryCodes, isEmpty);
      expect(item.processFamily, isNull);
      expect(item.roastLevel, isNull);
      expect(item.brewStyle, isNull);
      expect(item.flavorFamilies, isEmpty);
      expect(item.priceAmount, isNull);
      expect(item.currency, isNull);
      expect(item.productUrl, isNull);
      expect(item.reason, isNull);
      expect(item.mode, isNull);
    });

    test('skips an item without a usable stock_id', () {
      final json = fullItemJson()..remove('stock_id');
      expect(BeanRecommendation.fromJson(json), isNull);
    });

    test('skips an item with a blank bean_name', () {
      final json = fullItemJson()..['bean_name'] = '   ';
      expect(BeanRecommendation.fromJson(json), isNull);
    });

    test('skips an item with a wrong-typed roaster_name', () {
      final json = fullItemJson()..['roaster_name'] = 42;
      expect(BeanRecommendation.fromJson(json), isNull);
    });

    test('returns null for a non-map payload and never throws', () {
      expect(BeanRecommendation.fromJson(null), isNull);
      expect(BeanRecommendation.fromJson('nope'), isNull);
      expect(BeanRecommendation.fromJson(7), isNull);
    });

    test('parses int price and numeric-string price', () {
      expect(
        BeanRecommendation.fromJson(
          fullItemJson()..['price_amount'] = 12,
        )!.priceAmount,
        12.0,
      );
      expect(
        BeanRecommendation.fromJson(
          fullItemJson()..['price_amount'] = '13.25',
        )!.priceAmount,
        13.25,
      );
      expect(
        BeanRecommendation.fromJson(
          fullItemJson()..['price_amount'] = 'cheap',
        )!.priceAmount,
        isNull,
      );
    });

    test('drops non-string entries from list fields', () {
      final item = BeanRecommendation.fromJson(
        fullItemJson()
          ..['flavor_families'] = ['berry', 3, null, 'citrus']
          ..['origin_country_codes'] = 'ET',
      )!;
      expect(item.flavorFamilies, ['berry', 'citrus']);
      expect(item.originCountryCodes, isEmpty);
    });

    test('trims usable string fields', () {
      final item = BeanRecommendation.fromJson(
        fullItemJson()
          ..['stock_id'] = '  stock-9  '
          ..['bean_name'] = ' Bean '
          ..['roaster_name'] = ' Roaster ',
      )!;
      expect(item.stockId, 'stock-9');
      expect(item.beanName, 'Bean');
      expect(item.roasterName, 'Roaster');
    });

    test('parses brew_style defensively for all valid and invalid values', () {
      for (final value in ['filter', 'espresso', 'omni']) {
        expect(
          BeanRecommendation.fromJson(
            fullItemJson()..['brew_style'] = value,
          )!.brewStyle,
          value,
        );
      }
      for (final invalid in [null, 42, true, <String>[]]) {
        expect(
          BeanRecommendation.fromJson(
            fullItemJson()..['brew_style'] = invalid,
          )!.brewStyle,
          isNull,
        );
      }
    });
  });

  group('RecommendationResult.fromJson', () {
    test('parses a full result', () {
      final result = RecommendationResult.fromJson(fullResultJson())!;
      expect(result.hasRecommendations, isTrue);
      expect(result.stale, isFalse);
      expect(result.generatedAt, DateTime.utc(2026, 11, 16, 10));
      expect(result.items, hasLength(1));
      expect(result.items.first.beanName, 'Yirgacheffe Washed');
    });

    test('returns null for null and non-map payloads', () {
      // The RPC returns JSON null when there is no session.
      expect(RecommendationResult.fromJson(null), isNull);
      expect(RecommendationResult.fromJson('[]'), isNull);
      expect(RecommendationResult.fromJson([1, 2]), isNull);
    });

    test('parses the never-generated shape', () {
      final result = RecommendationResult.fromJson({
        'has_recommendations': false,
        'stale': true,
        'items': <dynamic>[],
      })!;
      expect(result.hasRecommendations, isFalse);
      expect(result.stale, isTrue);
      expect(result.items, isEmpty);
    });

    test('defaults missing/invalid scalars defensively', () {
      final result = RecommendationResult.fromJson({
        'stale': 'yes',
        'generated_at': 123,
        'items': 'not-a-list',
      })!;
      expect(result.hasRecommendations, isFalse);
      expect(result.stale, isFalse);
      expect(result.generatedAt, isNull);
      expect(result.items, isEmpty);
    });

    test('parses an invalid generated_at string to null', () {
      final result = RecommendationResult.fromJson(
        fullResultJson()..['generated_at'] = 'not a date',
      )!;
      expect(result.generatedAt, isNull);
    });

    test('skips unusable items but keeps usable ones', () {
      final result = RecommendationResult.fromJson(
        fullResultJson()
          ..['items'] = [
            fullItemJson(),
            {'bean_name': 'no stock id'},
            'not-a-map',
          ],
      )!;
      expect(result.items, hasLength(1));
      expect(result.items.first.roasterSlug, 'botanica');
    });

    test('accepts an empty items list (valid nothing-to-show answer)', () {
      final result = RecommendationResult.fromJson(
        fullResultJson()..['items'] = <dynamic>[],
      )!;
      expect(result.hasRecommendations, isTrue);
      expect(result.items, isEmpty);
    });
  });

  group('BeanRecommendationStatus.fromWire', () {
    test('maps known wire values', () {
      expect(BeanRecommendationStatus.fromWire('ok'),
          BeanRecommendationStatus.ok);
      expect(BeanRecommendationStatus.fromWire('insufficient_history'),
          BeanRecommendationStatus.insufficientHistory);
      expect(BeanRecommendationStatus.fromWire('no_supply'),
          BeanRecommendationStatus.noSupply);
    });

    test('maps anything else to unknown', () {
      expect(BeanRecommendationStatus.fromWire('banana'),
          BeanRecommendationStatus.unknown);
      expect(BeanRecommendationStatus.fromWire(null),
          BeanRecommendationStatus.unknown);
      expect(BeanRecommendationStatus.fromWire(429),
          BeanRecommendationStatus.unknown);
    });
  });

  group('BrewStylePreference.fromWire', () {
    test('maps known wire values', () {
      expect(
        BrewStylePreference.fromWire('filter'),
        BrewStylePreference.filter,
      );
      expect(
        BrewStylePreference.fromWire('espresso'),
        BrewStylePreference.espresso,
      );
      expect(
        BrewStylePreference.fromWire('both'),
        BrewStylePreference.both,
      );
    });

    test('returns null for auto, unknown, null, or non-string', () {
      for (final raw in ['auto', 'omni', 'Filter', '', null, 1, false]) {
        expect(BrewStylePreference.fromWire(raw), isNull, reason: 'raw: $raw');
      }
    });
  });

  // The payload shape documented for RPC `get_roaster_stock` (plan 017
  // phase 5d).
  Map<String, dynamic> fullStockItemJson() => {
    'stock_id': '0f2f9d1e-1c3b-4a2d-9f6e-5a7b8c9d0e1f',
    'bean_name': 'Yirgacheffe Washed',
    'image_url': 'https://cdn.example.com/bag.png',
    'origin_country_codes': ['ET', 'KE'],
    'process_family': 'washed',
    'roast_level': 'light',
    'brew_style': 'filter',
    'flavor_families': ['berry', 'citrus'],
    'is_decaf': true,
    'price_amount': 14.5,
    'currency': 'EUR',
    'product_url': 'https://shop.example.com/yirgacheffe',
    'first_seen_at': '2026-11-16T10:00:00+00:00',
  };

  Map<String, dynamic> fullStockResultJson() => {
    'total': 1,
    'items': [fullStockItemJson()],
  };

  group('RoasterStockItem.fromJson', () {
    test('parses a full item', () {
      final item = RoasterStockItem.fromJson(fullStockItemJson())!;
      expect(item.stockId, '0f2f9d1e-1c3b-4a2d-9f6e-5a7b8c9d0e1f');
      expect(item.beanName, 'Yirgacheffe Washed');
      expect(item.imageUrl, 'https://cdn.example.com/bag.png');
      expect(item.originCountryCodes, ['ET', 'KE']);
      expect(item.processFamily, 'washed');
      expect(item.roastLevel, 'light');
      expect(item.brewStyle, 'filter');
      expect(item.flavorFamilies, ['berry', 'citrus']);
      expect(item.isDecaf, isTrue);
      expect(item.priceAmount, 14.5);
      expect(item.currency, 'EUR');
      expect(item.productUrl, 'https://shop.example.com/yirgacheffe');
      expect(item.firstSeenAt, DateTime.utc(2026, 11, 16, 10));
    });

    test('defaults optionals when missing', () {
      final item = RoasterStockItem.fromJson({
        'stock_id': 'stock-1',
        'bean_name': 'Kirinyaga AA',
      })!;
      expect(item.stockId, 'stock-1');
      expect(item.beanName, 'Kirinyaga AA');
      expect(item.imageUrl, isNull);
      expect(item.originCountryCodes, isEmpty);
      expect(item.processFamily, isNull);
      expect(item.roastLevel, isNull);
      expect(item.brewStyle, isNull);
      expect(item.flavorFamilies, isEmpty);
      expect(item.isDecaf, isFalse);
      expect(item.priceAmount, isNull);
      expect(item.currency, isNull);
      expect(item.productUrl, isNull);
      expect(item.firstSeenAt, isNull);
    });

    test('null when not a map', () {
      expect(RoasterStockItem.fromJson(null), isNull);
      expect(RoasterStockItem.fromJson('nope'), isNull);
      expect(RoasterStockItem.fromJson(42), isNull);
      expect(RoasterStockItem.fromJson(<String>[]), isNull);
    });

    test('null when stock_id is missing or blank', () {
      expect(RoasterStockItem.fromJson(
        fullStockItemJson()..remove('stock_id'),
      ), isNull);
      expect(RoasterStockItem.fromJson(
        fullStockItemJson()..['stock_id'] = '   ',
      ), isNull);
      expect(RoasterStockItem.fromJson(
        fullStockItemJson()..['stock_id'] = 42,
      ), isNull);
    });

    test('null when bean_name is missing or blank', () {
      expect(RoasterStockItem.fromJson(
        fullStockItemJson()..remove('bean_name'),
      ), isNull);
      expect(RoasterStockItem.fromJson(
        fullStockItemJson()..['bean_name'] = '',
      ), isNull);
    });

    test('is_decaf defaults to false on any non-bool value', () {
      for (final value in [null, 'true', 1, <dynamic>[]]) {
        final item = RoasterStockItem.fromJson(
          fullStockItemJson()..['is_decaf'] = value,
        )!;
        expect(item.isDecaf, isFalse, reason: 'is_decaf: $value');
      }
    });

    test('price_amount accepts num and numeric strings, rejects junk',
        () {
      expect(
        RoasterStockItem.fromJson(
          fullStockItemJson()..['price_amount'] = 12,
        )!.priceAmount,
        12.0,
      );
      expect(
        RoasterStockItem.fromJson(
          fullStockItemJson()..['price_amount'] = '13.25',
        )!.priceAmount,
        13.25,
      );
      expect(
        RoasterStockItem.fromJson(
          fullStockItemJson()..['price_amount'] = 'cheap',
        )!.priceAmount,
        isNull,
      );
    });

    test('first_seen_at parses valid strings and nulls junk', () {
      expect(
        RoasterStockItem.fromJson(
          fullStockItemJson()..['first_seen_at'] = 'not a date',
        )!.firstSeenAt,
        isNull,
      );
      expect(
        RoasterStockItem.fromJson(
          fullStockItemJson()..['first_seen_at'] = 123,
        )!.firstSeenAt,
        isNull,
      );
    });

    test('parses brew_style defensively for valid and invalid values', () {
      for (final value in ['filter', 'espresso', 'omni']) {
        expect(
          RoasterStockItem.fromJson(
            fullStockItemJson()..['brew_style'] = value,
          )!.brewStyle,
          value,
        );
      }
      for (final invalid in [null, 42, false, <String>[]]) {
        expect(
          RoasterStockItem.fromJson(
            fullStockItemJson()..['brew_style'] = invalid,
          )!.brewStyle,
          isNull,
        );
      }
    });
  });

  group('RoasterStockResult.fromJson', () {
    test('parses total and items', () {
      final result = RoasterStockResult.fromJson(fullStockResultJson());
      expect(result.total, 1);
      expect(result.items, hasLength(1));
      expect(result.items.first.beanName, 'Yirgacheffe Washed');
    });

    test('empty result on a non-map payload', () {
      for (final payload in [null, 'nope', 42]) {
        final result = RoasterStockResult.fromJson(payload);
        expect(result.total, 0, reason: 'payload: $payload');
        expect(result.items, isEmpty, reason: 'payload: $payload');
      }
    });

    test('empty result when the documented empty shape arrives', () {
      final result = RoasterStockResult.fromJson({
        'items': <dynamic>[],
        'total': 0,
      });
      expect(result.total, 0);
      expect(result.items, isEmpty);
    });

    test('total falls back to 0 on a non-numeric value', () {
      final result = RoasterStockResult.fromJson(
        fullStockResultJson()..['total'] = 'ten',
      );
      expect(result.total, 0);
    });

    test('total accepts any num (int or double)', () {
      expect(
        RoasterStockResult.fromJson(
          fullStockResultJson()..['total'] = 7,
        ).total,
        7,
      );
      expect(
        RoasterStockResult.fromJson(
          fullStockResultJson()..['total'] = 7.0,
        ).total,
        7,
      );
    });

    test('skips unusable items but keeps usable ones', () {
      final result = RoasterStockResult.fromJson(
        fullStockResultJson()
          ..['items'] = [
            fullStockItemJson(),
            {'bean_name': 'no stock id'},
            'not-a-map',
            null,
          ],
      );
      expect(result.items, hasLength(1));
      expect(result.items.first.stockId,
          '0f2f9d1e-1c3b-4a2d-9f6e-5a7b8c9d0e1f');
    });

    test('never throws on a garbage payload', () {
      final result = RoasterStockResult.fromJson({
        'total': true,
        'items': {'0': 'not a list'},
      });
      expect(result.total, 0);
      expect(result.items, isEmpty);
    });
  });
}
