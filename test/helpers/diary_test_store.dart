import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/models/coffee_beans_model.dart';
import 'package:coffee_timer/models/diary_entry.dart';
import 'package:coffee_timer/providers/coffee_beans_provider.dart';
import 'package:coffee_timer/providers/database_provider.dart';
import 'package:coffee_timer/providers/user_stat_provider.dart';
import 'package:coffee_timer/utils/version_vector.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_database.dart';

class TestDiaryStore extends UserStatProvider {
  TestDiaryStore(super.db, super.coffeeBeansProvider);
  Future<void>? deletionGate;
  int deletes = 0;
  int restores = 0;

  @override
  Future<DiaryDeletion> deleteDiaryEntry(String statUuid) async {
    deletes++;
    await deletionGate;
    return super.deleteDiaryEntry(statUuid);
  }

  @override
  Future<void> undoDiaryDeletion(DiaryDeletion deletion) {
    restores++;
    return super.undoDiaryDeletion(deletion);
  }
}

/// Real local writes for the Diary's widget tests, including any linked bag.
Future<TestDiaryStore> openTestDiary(DiaryEntry entry) async {
  final db = openTestDatabase();
  final beans = CoffeeBeansProvider(db, DatabaseProvider(db));
  final stats = TestDiaryStore(db, beans);
  addTearDown(db.close);
  addTearDown(beans.dispose);
  addTearDown(stats.dispose);
  await db
      .into(db.brewingMethods)
      .insert(
        BrewingMethodsCompanion.insert(
          brewingMethodId: entry.brewingMethodId,
          brewingMethod: entry.methodName,
        ),
      );
  await db
      .into(db.recipeLocalizations)
      .insert(
        RecipeLocalizationsCompanion.insert(
          id: 'test-en',
          recipeId: entry.recipeId,
          locale: 'en',
          name: entry.recipeName,
          grindSize: 'Medium',
          shortDescription: '',
        ),
      );
  final uuid = entry.coffeeBeansUuid;
  if (uuid != null) {
    await db.coffeeBeansDao.insertCoffeeBeans(
      CoffeeBeansModel(
        beansUuid: uuid,
        roaster: entry.roaster!,
        name: entry.beanName!,
        origin: 'Kenya',
        packageWeightGrams: 100,
        versionVector: VersionVector.initial('test').toString(),
      ),
    );
    if (entry.entrySource != 1) {
      await beans.updateBeanWeightAfterBrew(uuid, entry.coffeeAmount);
    }
  }
  await stats.insertUserStat(
    statUuid: entry.statUuid,
    recipeId: entry.recipeId,
    coffeeAmount: entry.coffeeAmount,
    waterAmount: entry.waterAmount,
    sweetnessSliderPosition: 1,
    strengthSliderPosition: 1,
    brewingMethodId: entry.brewingMethodId,
    coffeeBeansUuid: uuid,
    entrySource: entry.entrySource,
    createdAt: entry.createdAt,
  );
  return stats;
}
