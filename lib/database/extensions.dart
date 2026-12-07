// lib/database/extensions.dart
import 'package:coffee_timer/database/database.dart';
import 'package:drift/drift.dart';

/// Mobile clients write UTC to Supabase's timestamp-without-time-zone columns.
DateTime parseCloudTimestamp(String timestamp) {
  final parsed = DateTime.parse(timestamp);
  return parsed.isUtc ? parsed : DateTime.parse('${timestamp}Z');
}

extension RecipesCompanionExtension on RecipesCompanion {
  static RecipesCompanion fromJson(Map<String, dynamic> json) {
    return RecipesCompanion(
      id: Value(json['id']),
      brewingMethodId: Value(json['brewing_method_id']),
      coffeeAmount: Value(
        (json['coffee_amount'] as num).toDouble(),
      ), // Cast to double
      waterAmount: Value(
        (json['water_amount'] as num).toDouble(),
      ), // Cast to double
      waterTemp: Value(
        (json['water_temp'] as num).toDouble(),
      ), // Cast to double
      brewTime: Value(json['brew_time']),
      vendorId: Value(json['vendor_id']),
      lastModified: json['last_modified'] != null
          ? Value(parseCloudTimestamp(json['last_modified']))
          : const Value.absent(),
      importId: json['import_id'] != null
          ? Value(json['import_id'])
          : const Value.absent(),
      isImported: Value(json['is_imported'] ?? false),
      originalAuthorId: json['original_author_id'] != null
          ? Value(json['original_author_id'])
          : const Value.absent(),
      isPublic: Value(json['is_public'] ?? false),
      needsModerationReview: Value(json['needs_moderation_review'] ?? false),
    );
  }

  static RecipesCompanion fromUserRecipeJson(Map<String, dynamic> json) {
    return RecipesCompanion(
      id: Value(json['id']),
      brewingMethodId: Value(json['brewing_method_id']),
      coffeeAmount: Value((json['coffee_amount'] as num).toDouble()),
      waterAmount: Value((json['water_amount'] as num).toDouble()),
      waterTemp: Value((json['water_temp'] as num).toDouble()),
      brewTime: Value(json['brew_time']),
      vendorId: Value(json['vendor_id']),
      lastModified: json['last_modified'] != null
          ? Value(parseCloudTimestamp(json['last_modified']))
          : const Value.absent(),
      importId: json['import_id'] != null
          ? Value(json['import_id'])
          : const Value.absent(),
      isImported: Value(json['is_imported'] ?? false),
      originalAuthorId: json['original_author_id'] != null
          ? Value(json['original_author_id'])
          : const Value.absent(),
      isPublic: Value(
        json['ispublic'] ?? false,
      ), // Note: Supabase uses 'ispublic' (lowercase)
      needsModerationReview: Value(json['needs_moderation_review'] ?? false),
    );
  }

  Map<String, dynamic> toUserRecipeJson(String userId) {
    return {
      'id': id.value,
      'brewing_method_id': brewingMethodId.value,
      'coffee_amount': coffeeAmount.value,
      'water_amount': waterAmount.value,
      'water_temp': waterTemp.value,
      'brew_time': brewTime.value,
      'vendor_id': userId,
      'last_modified': lastModified.value?.toUtc().toIso8601String(),
      'import_id': importId.present ? importId.value : null,
      'is_imported': isImported.present ? isImported.value : false,
      'original_author_id': originalAuthorId.present
          ? originalAuthorId.value
          : null,
      'ispublic': isPublic.present
          ? isPublic.value
          : false, // Use actual isPublic value
    };
  }
}

extension RecipeLocalizationsCompanionExtension
    on RecipeLocalizationsCompanion {
  static RecipeLocalizationsCompanion fromJson(Map<String, dynamic> json) {
    return RecipeLocalizationsCompanion(
      id: Value(json['id']),
      recipeId: Value(json['recipe_id']),
      locale: Value(json['locale']),
      name: Value(json['name']),
      grindSize: Value(json['grind_size']),
      shortDescription: Value(json['short_description']),
    );
  }

  static RecipeLocalizationsCompanion fromUserRecipeLocalizationJson(
    Map<String, dynamic> json,
  ) {
    return RecipeLocalizationsCompanion(
      id: Value(json['id']),
      recipeId: Value(json['recipe_id']),
      locale: Value(json['locale']),
      name: Value(json['name']),
      grindSize: Value(json['grind_size']),
      shortDescription: Value(json['short_description']),
    );
  }

  Map<String, dynamic> toUserRecipeLocalizationJson() {
    return {
      'id': id.value,
      'recipe_id': recipeId.value,
      'locale': locale.value,
      'name': name.value,
      'grind_size': grindSize.value,
      'short_description': shortDescription.value,
    };
  }
}

extension StepsCompanionExtension on StepsCompanion {
  static StepsCompanion fromJson(Map<String, dynamic> json) {
    return StepsCompanion(
      id: Value(json['id']),
      recipeId: Value(json['recipe_id']),
      stepOrder: Value(json['step_order']),
      description: Value(json['description']),
      time: Value(json['time']),
      locale: Value(json['locale']), // Ensure handling of 'locale' column
    );
  }

  static StepsCompanion fromUserStepJson(Map<String, dynamic> json) {
    return StepsCompanion(
      id: Value(json['id']),
      recipeId: Value(json['recipe_id']),
      stepOrder: Value(json['step_order']),
      description: Value(json['description']),
      time: Value(json['time']),
      locale: Value(json['locale']),
    );
  }

  Map<String, dynamic> toUserStepJson() {
    return {
      'id': id.value,
      'recipe_id': recipeId.value,
      'step_order': stepOrder.value,
      'description': description.value,
      'time': time.value,
      'locale': locale.value,
    };
  }
}

extension SupportedLocalesCompanionExtension on SupportedLocalesCompanion {
  static SupportedLocalesCompanion fromJson(Map<String, dynamic> json) {
    return SupportedLocalesCompanion(
      locale: Value(json['locale']),
      localeName: Value(json['locale_name']),
    );
  }
}

extension BrewingMethodsCompanionExtension on BrewingMethodsCompanion {
  static BrewingMethodsCompanion fromJson(Map<String, dynamic> json) {
    return BrewingMethodsCompanion(
      brewingMethodId: Value(json['brewing_method_id']),
      brewingMethod: Value(json['brewing_method']),
    );
  }
}

extension CoffeeFactsCompanionExtension on CoffeeFactsCompanion {
  static CoffeeFactsCompanion fromJson(Map<String, dynamic> json) {
    return CoffeeFactsCompanion(
      id: Value(json['id']),
      fact: Value(json['fact']),
      locale: Value(json['locale']),
    );
  }
}

extension HelpCategoriesCompanionExtension on HelpCategoriesCompanion {
  static HelpCategoriesCompanion fromJson(Map<String, dynamic> json) {
    return HelpCategoriesCompanion(
      categorySlug: Value(json['slug']),
      locale: Value(json['locale']),
      title: Value(json['title']),
      icon: json['icon'] != null
          ? Value(json['icon'] as String)
          : const Value.absent(),
      sortOrder: Value(json['sort_order'] ?? 0),
      isTranslated: Value(json['is_translated'] ?? false),
      updatedAt: json['updated_at'] != null
          ? Value(DateTime.parse(json['updated_at']))
          : const Value.absent(),
    );
  }
}

extension HelpArticlesCompanionExtension on HelpArticlesCompanion {
  static HelpArticlesCompanion fromJson(Map<String, dynamic> json) {
    return HelpArticlesCompanion(
      articleSlug: Value(json['slug']),
      locale: Value(json['locale']),
      categorySlug: Value(json['category_slug']),
      title: Value(json['title']),
      body: Value(json['body']),
      sortOrder: Value(json['sort_order'] ?? 0),
      isTranslated: Value(json['is_translated'] ?? false),
      updatedAt: json['updated_at'] != null
          ? Value(DateTime.parse(json['updated_at']))
          : const Value.absent(),
    );
  }
}

extension UserRecipePreferencesCompanionExtension
    on UserRecipePreferencesCompanion {
  static UserRecipePreferencesCompanion fromJson(Map<String, dynamic> json) {
    final timestamp = json['last_used'] as String?;
    final lastUsed = timestamp == null ? null : parseCloudTimestamp(timestamp);
    return UserRecipePreferencesCompanion(
      recipeId: Value(json['recipe_id']),
      lastUsed: json.containsKey('last_used')
          ? Value(lastUsed)
          : const Value.absent(),
      isFavorite: Value(json['is_favorite'] ?? false),
      sweetnessSliderPosition: json['sweetness_slider_position'] != null
          ? Value(json['sweetness_slider_position'] as int)
          : const Value.absent(),
      strengthSliderPosition: json['strength_slider_position'] != null
          ? Value(json['strength_slider_position'] as int)
          : const Value.absent(),
      coffeeChroniclerSliderPosition:
          json['coffee_chronicler_slider_position'] != null
          ? Value(json['coffee_chronicler_slider_position'] as int)
          : const Value.absent(),
      customCoffeeAmount: Value(_parseDouble(json['custom_coffee_amount'])),
      customWaterAmount: Value(_parseDouble(json['custom_water_amount'])),
      customGrindSize: Value(json['custom_grind_size'] as String?),
      customWaterTemp: Value(_parseDouble(json['custom_water_temp'])),
    );
  }

  static double? _parseDouble(dynamic value) {
    if (value == null) return null;
    if (value is int) {
      return value.toDouble();
    } else if (value is double) {
      return value;
    } else if (value is String) {
      return double.parse(value);
    }
    throw FormatException('Unable to parse $value to double');
  }
}

extension UserStatsCompanionExtension on UserStatsCompanion {
  static UserStatsCompanion fromJson(Map<String, dynamic> json) {
    return UserStatsCompanion(
      statUuid: Value(json['stat_uuid']),
      id: json['id'] != null ? Value(json['id'] as int) : const Value.absent(),
      recipeId: Value(json['recipe_id']),
      coffeeAmount: json['coffee_amount'] != null
          ? Value((json['coffee_amount'] as num).toDouble())
          : const Value.absent(),
      waterAmount: json['water_amount'] != null
          ? Value((json['water_amount'] as num).toDouble())
          : const Value.absent(),
      sweetnessSliderPosition: json['sweetness_slider_position'] != null
          ? Value(json['sweetness_slider_position'] as int)
          : const Value.absent(),
      strengthSliderPosition: json['strength_slider_position'] != null
          ? Value(json['strength_slider_position'] as int)
          : const Value.absent(),
      brewingMethodId: Value(json['brewing_method_id']),
      createdAt: json['created_at'] != null
          ? Value(DateTime.parse(json['created_at']))
          : const Value.absent(),
      notes: Value(json['notes']),
      beans: Value(json['beans']),
      roaster: Value(json['roaster']),
      rating: json['rating'] != null
          ? Value((json['rating'] as num).toDouble())
          : const Value.absent(),
      coffeeBeansId: json['coffee_beans_id'] != null
          ? Value(json['coffee_beans_id'] as int)
          : const Value.absent(),
      isMarked: json['is_marked'] != null
          ? Value(json['is_marked'] as bool)
          : const Value.absent(),
      coffeeBeansUuid: Value(json['coffee_beans_uuid']),
      grindSize: Value(json['grind_size']),
      versionVector: Value(json['version_vector']),
      isDeleted: json['is_deleted'] != null
          ? Value(json['is_deleted'] as bool)
          : const Value.absent(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'stat_uuid': statUuid.value,
      'id': id.present ? id.value : null,
      'recipe_id': recipeId.value,
      'coffee_amount': coffeeAmount.value,
      'water_amount': waterAmount.value,
      'sweetness_slider_position': sweetnessSliderPosition.value,
      'strength_slider_position': strengthSliderPosition.value,
      'brewing_method_id': brewingMethodId.value,
      'created_at': createdAt.value.toIso8601String(),
      'notes': notes.value,
      'beans': beans.value,
      'roaster': roaster.value,
      'rating': rating.value,
      'coffee_beans_id': coffeeBeansId.value,
      'is_marked': isMarked.value,
      'coffee_beans_uuid': coffeeBeansUuid.value,
      'grind_size': grindSize.value,
      'version_vector': versionVector.value,
      'is_deleted': isDeleted.value,
    };
  }
}

extension CoffeeBeansCompanionExtension on CoffeeBeansCompanion {
  static CoffeeBeansCompanion fromJson(Map<String, dynamic> json) {
    return CoffeeBeansCompanion(
      beansUuid: Value(json['beans_uuid']),
      id: json['id'] != null ? Value(json['id'] as int) : const Value.absent(),
      roaster: Value(json['roaster']),
      name: Value(json['name']),
      origin: Value(json['origin']),
      variety: Value(json['variety']),
      tastingNotes: Value(json['tasting_notes']),
      processingMethod: Value(json['processing_method']),
      elevation: json['elevation'] != null
          ? Value(json['elevation'] as int)
          : const Value.absent(),
      harvestDate: json['harvest_date'] != null
          ? Value(DateTime.parse(json['harvest_date']))
          : const Value.absent(),
      roastDate: json['roast_date'] != null
          ? Value(DateTime.parse(json['roast_date']))
          : const Value.absent(),
      region: Value(json['region']),
      roastLevel: Value(json['roast_level']),
      grindSize: Value(json['grind_size']),
      cuppingScore: json['cupping_score'] != null
          ? Value((json['cupping_score'] as num).toDouble())
          : const Value.absent(),
      notes: Value(json['notes']),
      farmer: Value(json['farmer']),
      farm: Value(json['farm']),
      isFavorite: json['is_favorite'] != null
          ? Value(json['is_favorite'] as bool)
          : const Value.absent(),
      isDeleted: Value(
        json['is_deleted'] != null && json['is_deleted'] == true,
      ), // Include isDeleted
      packageWeightGrams: json['package_weight_grams'] != null
          ? Value((json['package_weight_grams'] as num).toDouble())
          : const Value.absent(),
      versionVector: Value(json['version_vector']),
      photoUrl: json['photo_url'] != null
          ? Value(json['photo_url'] as String)
          : const Value.absent(),
      reviewNudgeScheduledAt: json['review_nudge_scheduled_at'] != null
          ? Value(DateTime.parse(json['review_nudge_scheduled_at']))
          : const Value.absent(),
      deletedAt: json['deleted_at'] != null
          ? Value(DateTime.parse(json['deleted_at']))
          : const Value.absent(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'beans_uuid': beansUuid.value,
      'id': id.present ? id.value : null,
      'roaster': roaster.value,
      'name': name.value,
      'origin': origin.value,
      'variety': variety.value,
      'tasting_notes': tastingNotes.value,
      'processing_method': processingMethod.value,
      'elevation': elevation.present ? elevation.value : null,
      'harvest_date': harvestDate.present
          ? harvestDate.value?.toIso8601String()
          : null,
      'roast_date': roastDate.present
          ? roastDate.value?.toIso8601String()
          : null,
      'region': region.value,
      'roast_level': roastLevel.value,
      'grind_size': grindSize.value,
      'cupping_score': cuppingScore.present ? cuppingScore.value : null,
      'notes': notes.value,
      'farmer': farmer.value,
      'farm': farm.value,
      'is_favorite': isFavorite.present ? isFavorite.value : null,
      'is_deleted': isDeleted.present ? isDeleted.value : null,
      'package_weight_grams': packageWeightGrams.present
          ? packageWeightGrams.value
          : null,
      'version_vector': versionVector.value,
      'photo_url': photoUrl.present ? photoUrl.value : null,
      'review_nudge_scheduled_at': reviewNudgeScheduledAt.present
          ? reviewNudgeScheduledAt.value?.toIso8601String()
          : null,
      'deleted_at': deletedAt.present
          ? deletedAt.value?.toIso8601String()
          : null,
    };
  }
}
