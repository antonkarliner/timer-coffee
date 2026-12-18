import 'dart:async';
import 'dart:convert';

import 'package:coffee_timer/config/network_timeouts.dart';
import 'package:coffee_timer/models/user_stat_model.dart';
import 'package:coffee_timer/models/diary_entry.dart';
import 'package:coffee_timer/utils/diary_revision.dart';
import 'package:coffee_timer/utils/version_vector.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:drift/drift.dart';
import 'package:flutter/material.dart';
import '../database/database.dart';
import '../database/extensions.dart';
import '../services/recipe_publication.dart' show ownsUserRecipe;
import 'coffee_beans_provider.dart';
import 'package:uuid/uuid.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../utils/app_logger.dart';

export '../utils/diary_revision.dart' show DiaryConflict;

part 'diary_conflicts.dart';

/// Scoped to a single Undo snackbar. A bag with no tracked weight has no
/// refund, even if the user starts tracking it before tapping Undo.
class DiaryDeletion {
  const DiaryDeletion._(this._statUuid, this._version, this.refund);

  final String _statUuid;
  final String _version;
  final ({String uuid, String name, double grams, double newWeight})? refund;
}

class UserStatProvider extends ChangeNotifier {
  final Uuid _uuid = Uuid();
  SupabaseClient get _client =>
      db.accountScope?.client ?? Supabase.instance.client;

  User? get _currentUser {
    final scope = db.accountScope;
    return scope == null
        ? Supabase.instance.client.auth.currentUser
        : scope.currentUser;
  }

  final AppDatabase db;
  final CoffeeBeansProvider coffeeBeansProvider;
  final String deviceId;

  static const int _supabasePageSize = 500;

  UserStatProvider(this.db, this.coffeeBeansProvider) : deviceId = Uuid().v4();

  Future<({String? beans, String? roaster})> _resolveBeanSnapshot(
    String? beansUuid,
  ) async {
    if (beansUuid == null || beansUuid.trim().isEmpty) {
      return (beans: null, roaster: null);
    }

    try {
      final bean = await db.coffeeBeansDao.fetchCoffeeBeansByUuid(beansUuid);
      return (beans: bean?.name, roaster: bean?.roaster);
    } catch (error, stackTrace) {
      AppLogger.warning(
        'Could not resolve coffee bean snapshot',
        errorObject: error,
        stackTrace: stackTrace,
      );
      return (beans: null, roaster: null);
    }
  }

  Future<void> insertUserStat({
    required String recipeId,
    required double coffeeAmount,
    required double waterAmount,
    required int sweetnessSliderPosition,
    required int strengthSliderPosition,
    required String brewingMethodId,
    String? notes,
    String? beans,
    String? roaster,
    double? rating,
    int? coffeeBeansId,
    bool isMarked = false,
    String? coffeeBeansUuid,
    String? grindSize,
    double? waterTemp,
    int? tasteBalance,
    int? entrySource,
    String? tags,
    String? statUuid,
    DateTime? createdAt,
  }) async {
    if (entrySource == 1 &&
        (!coffeeAmount.isFinite ||
            coffeeAmount <= 0 ||
            !waterAmount.isFinite ||
            waterAmount <= 0)) {
      throw ArgumentError('Manual brew amounts must be finite and positive');
    }
    final newStatUuid = statUuid ?? _uuid.v7();
    final versionVector = VersionVector.initial(deviceId).toString();
    final beanSnapshot = await _resolveBeanSnapshot(coffeeBeansUuid);

    final newStat = UserStatsModel(
      statUuid: newStatUuid,
      recipeId: recipeId,
      coffeeAmount: coffeeAmount,
      waterAmount: waterAmount,
      sweetnessSliderPosition: sweetnessSliderPosition,
      strengthSliderPosition: strengthSliderPosition,
      brewingMethodId: brewingMethodId,
      createdAt: createdAt ?? DateTime.now().toUtc(),
      notes: notes,
      beans: beans ?? beanSnapshot.beans,
      roaster: roaster ?? beanSnapshot.roaster,
      rating: rating,
      coffeeBeansId: coffeeBeansId,
      isMarked: isMarked,
      coffeeBeansUuid: coffeeBeansUuid,
      grindSize: grindSize,
      waterTemp: waterTemp,
      tasteBalance: tasteBalance,
      entrySource: entrySource,
      tags: tags,
      versionVector: versionVector,
      isDeleted: false,
    );

    if (entrySource == 1) {
      final change = await db.transaction<DiaryWeightChange?>(() async {
        // The DAO upserts. Retrying the same UUID must never charge it twice
        // or replace a later edit with the initial form values.
        if (await db.userStatsDao.fetchStatByUuidIncludingDeleted(
              newStatUuid,
            ) !=
            null) {
          throw StateError('Manual diary entry already exists');
        }
        await db.userStatsDao.insertUserStat(newStat);
        if (coffeeBeansUuid == null) return null;
        return coffeeBeansProvider.writeDiaryWeightChange(
          coffeeBeansUuid,
          -coffeeAmount,
        );
      });
      _publishDiaryStat(newStat);
      if (change != null) {
        await coffeeBeansProvider.publishDiaryWeightChange(change);
      }
      return;
    }

    await db.userStatsDao.insertUserStat(newStat);

    _publishDiaryStat(newStat);
  }

  Future<void> updateUserStat({
    required String statUuid,
    String? recipeId,
    double? coffeeAmount,
    double? waterAmount,
    int? sweetnessSliderPosition,
    int? strengthSliderPosition,
    String? brewingMethodId,
    String? notes,
    String? beans,
    String? roaster,
    double? rating,
    int? coffeeBeansId,
    bool? isMarked,
    String? coffeeBeansUuid,
    String? grindSize,
    double? tdsPercent,
    double? extractionYieldPercent,
    double? waterTemp,
    int? tasteBalance,
    int? entrySource,
    String? tags,
    bool clearBeans = false,
  }) async {
    AppLogger.debug(
      'updateUserStat called with statUuid: ${AppLogger.sanitize(statUuid)}, coffeeBeansUuid: ${AppLogger.sanitize(coffeeBeansUuid)}',
    );

    final currentStat = await db.userStatsDao.fetchStatByUuid(statUuid);
    if (currentStat == null) {
      AppLogger.error(
        'Stat not found for UUID',
        errorObject: AppLogger.sanitize(statUuid),
      );
      throw Exception('Stat not found');
    }

    final beanSnapshot = await _resolveBeanSnapshot(coffeeBeansUuid);

    var updatedStat = currentStat.copyWith(
      recipeId: recipeId,
      coffeeAmount: coffeeAmount,
      waterAmount: waterAmount,
      sweetnessSliderPosition: sweetnessSliderPosition,
      strengthSliderPosition: strengthSliderPosition,
      brewingMethodId: brewingMethodId,
      notes: notes,
      beans: beans ?? beanSnapshot.beans,
      roaster: roaster ?? beanSnapshot.roaster,
      rating: rating,
      coffeeBeansId: coffeeBeansId,
      isMarked: isMarked,
      coffeeBeansUuid: coffeeBeansUuid,
      grindSize: grindSize,
      tdsPercent: tdsPercent,
      extractionYieldPercent: extractionYieldPercent,
      waterTemp: waterTemp,
      tasteBalance: tasteBalance,
      entrySource: entrySource,
      tags: tags,
      versionVector: _editVersion(currentStat),
    );

    if (clearBeans) {
      AppLogger.debug(
        'Clearing beans for stat ${AppLogger.sanitize(statUuid)}',
      );
      updatedStat = UserStatsModel(
        statUuid: currentStat.statUuid,
        id: currentStat.id,
        recipeId: updatedStat.recipeId,
        coffeeAmount: updatedStat.coffeeAmount,
        waterAmount: updatedStat.waterAmount,
        sweetnessSliderPosition: updatedStat.sweetnessSliderPosition,
        strengthSliderPosition: updatedStat.strengthSliderPosition,
        brewingMethodId: updatedStat.brewingMethodId,
        createdAt: currentStat.createdAt,
        notes: updatedStat.notes,
        beans: null,
        roaster: null,
        rating: updatedStat.rating,
        coffeeBeansId: updatedStat.coffeeBeansId,
        isMarked: updatedStat.isMarked,
        coffeeBeansUuid: null,
        grindSize: updatedStat.grindSize,
        tdsPercent: updatedStat.tdsPercent,
        extractionYieldPercent: updatedStat.extractionYieldPercent,
        waterTemp: updatedStat.waterTemp,
        tasteBalance: updatedStat.tasteBalance,
        entrySource: updatedStat.entrySource,
        tags: updatedStat.tags,
        versionVector: updatedStat.versionVector,
        isDeleted: currentStat.isDeleted,
      );
    }

    await _persistDiaryStat(currentStat, updatedStat);
  }

  Future<void> updateDiaryAmounts({
    required String statUuid,
    required double coffeeAmount,
    required double waterAmount,
  }) async {
    final currentStat = await db.userStatsDao.fetchStatByUuid(statUuid);
    if (currentStat == null) {
      throw Exception('Stat not found');
    }

    final isManualEntry = currentStat.entrySource == 1;
    final updatedCoffeeAmount = isManualEntry
        ? coffeeAmount
        : currentStat.coffeeAmount;
    final updatedWaterAmount = isManualEntry
        ? waterAmount
        : currentStat.waterAmount;
    final amountsChanged =
        updatedCoffeeAmount != currentStat.coffeeAmount ||
        updatedWaterAmount != currentStat.waterAmount;
    final doseDelta = updatedCoffeeAmount - currentStat.coffeeAmount;
    BeanWeightAdjustmentResult? inventoryAdjustment;

    if (isManualEntry &&
        currentStat.coffeeBeansUuid != null &&
        doseDelta != 0) {
      inventoryAdjustment = await coffeeBeansProvider
          .adjustBeanWeightForDoseDelta(
            currentStat.coffeeBeansUuid!,
            doseDelta,
          );
      if (inventoryAdjustment.status == BeanWeightAdjustmentStatus.failed) {
        final error = inventoryAdjustment.error!;
        final stackTrace = inventoryAdjustment.stackTrace;
        if (stackTrace != null) {
          Error.throwWithStackTrace(
            BeanWeightAdjustmentException(error),
            stackTrace,
          );
        }
        throw BeanWeightAdjustmentException(error);
      }
    }

    final updatedStat = _rebuildDiaryStat(
      currentStat,
      coffeeAmount: updatedCoffeeAmount,
      waterAmount: updatedWaterAmount,
      tdsPercent: amountsChanged ? null : _unchangedDiaryField,
      extractionYieldPercent: amountsChanged ? null : _unchangedDiaryField,
    );

    try {
      await _persistDiaryStat(currentStat, updatedStat);
    } catch (statError, statStackTrace) {
      if (inventoryAdjustment?.status == BeanWeightAdjustmentStatus.adjusted &&
          inventoryAdjustment!.appliedDoseDelta != 0) {
        final compensation = await coffeeBeansProvider
            .adjustBeanWeightForDoseDelta(
              currentStat.coffeeBeansUuid!,
              -inventoryAdjustment.appliedDoseDelta,
            );
        if (compensation.status != BeanWeightAdjustmentStatus.adjusted ||
            compensation.appliedDoseDelta !=
                -inventoryAdjustment.appliedDoseDelta) {
          AppLogger.error(
            'Diary stat update failed before inventory compensation',
            errorObject: statError,
            stackTrace: statStackTrace,
          );
          AppLogger.error(
            'Inventory compensation also failed',
            errorObject:
                compensation.error ??
                StateError('Bean inventory is no longer tracked'),
            stackTrace: compensation.stackTrace,
          );
        }
      }
      Error.throwWithStackTrace(statError, statStackTrace);
    }
  }

  Future<void> updateDiaryGrindSize({
    required String statUuid,
    required String grindSize,
  }) async {
    final currentStat = await _fetchDiaryStat(statUuid);
    await _persistDiaryStat(
      currentStat,
      _rebuildDiaryStat(currentStat, grindSize: grindSize),
    );
  }

  Future<void> updateDiaryWaterTemperature({
    required String statUuid,
    required double? waterTemp,
  }) async {
    final currentStat = await _fetchDiaryStat(statUuid);
    await _persistDiaryStat(
      currentStat,
      _rebuildDiaryStat(currentStat, waterTemp: waterTemp),
    );
  }

  Future<void> updateDiaryTasteBalance({
    required String statUuid,
    required int? tasteBalance,
  }) async {
    final currentStat = await _fetchDiaryStat(statUuid);
    await _persistDiaryStat(
      currentStat,
      _rebuildDiaryStat(currentStat, tasteBalance: tasteBalance),
    );
  }

  Future<void> updateDiaryNotes({
    required String statUuid,
    required String notes,
  }) async {
    final currentStat = await _fetchDiaryStat(statUuid);
    await _persistDiaryStat(
      currentStat,
      _rebuildDiaryStat(currentStat, notes: notes),
    );
  }

  Future<void> updateDiaryTags({
    required String statUuid,
    required String? tags,
  }) async {
    final currentStat = await _fetchDiaryStat(statUuid);
    await _persistDiaryStat(
      currentStat,
      _rebuildDiaryStat(currentStat, tags: tags),
    );
  }

  Future<void> updateDiaryRating({
    required String statUuid,
    required double? rating,
  }) async {
    final currentStat = await _fetchDiaryStat(statUuid);
    await _persistDiaryStat(
      currentStat,
      _rebuildDiaryStat(currentStat, rating: rating),
    );
  }

  Future<void> updateDiaryBean({
    required String statUuid,
    required String? nextBeanUuid,
  }) async {
    final currentStat = await _fetchDiaryStat(statUuid);
    String? nextBeans;
    String? nextRoaster;
    if (nextBeanUuid != null) {
      final targetBean = await coffeeBeansProvider.fetchCoffeeBeansByUuid(
        nextBeanUuid,
      );
      if (targetBean == null) {
        throw StateError('Coffee beans not found');
      }
      nextBeans = targetBean.name;
      nextRoaster = targetBean.roaster;
    }

    final oldBeanUuid = currentStat.coffeeBeansUuid;
    if (oldBeanUuid == nextBeanUuid) return;

    final completedAdjustments =
        <({String beanUuid, BeanWeightAdjustmentResult result})>[];

    Future<void> adjust(String beanUuid, double doseDelta) async {
      final result = await coffeeBeansProvider.adjustBeanWeightForDoseDelta(
        beanUuid,
        doseDelta,
      );
      if (result.status == BeanWeightAdjustmentStatus.failed) {
        final error = result.error!;
        final stackTrace = result.stackTrace;
        if (stackTrace != null) {
          Error.throwWithStackTrace(
            BeanWeightAdjustmentException(error),
            stackTrace,
          );
        }
        throw BeanWeightAdjustmentException(error);
      }
      completedAdjustments.add((beanUuid: beanUuid, result: result));
    }

    try {
      if (oldBeanUuid != null) {
        await adjust(oldBeanUuid, -currentStat.coffeeAmount);
      }
      if (nextBeanUuid != null) {
        await adjust(nextBeanUuid, currentStat.coffeeAmount);
      }
      await _persistDiaryStat(
        currentStat,
        _rebuildDiaryStat(
          currentStat,
          beans: nextBeans,
          roaster: nextRoaster,
          coffeeBeansUuid: nextBeanUuid,
        ),
      );
    } catch (error, stackTrace) {
      for (final adjustment in completedAdjustments.reversed) {
        final appliedDoseDelta = adjustment.result.appliedDoseDelta;
        if (adjustment.result.status != BeanWeightAdjustmentStatus.adjusted ||
            appliedDoseDelta == 0) {
          continue;
        }
        final compensation = await coffeeBeansProvider
            .adjustBeanWeightForDoseDelta(
              adjustment.beanUuid,
              -appliedDoseDelta,
            );
        if (compensation.status != BeanWeightAdjustmentStatus.adjusted ||
            compensation.appliedDoseDelta != -appliedDoseDelta) {
          AppLogger.error(
            'Diary bean association failed before inventory compensation',
            errorObject: error,
            stackTrace: stackTrace,
          );
          AppLogger.error(
            'Bean association inventory compensation also failed',
            errorObject:
                compensation.error ??
                StateError('Bean inventory is no longer tracked'),
            stackTrace: compensation.stackTrace,
          );
        }
      }
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  Future<UserStatsModel> _fetchDiaryStat(String statUuid) async {
    final stat = await db.userStatsDao.fetchStatByUuid(statUuid);
    if (stat == null) throw Exception('Stat not found');
    return stat;
  }

  static const Object _unchangedDiaryField = Object();

  UserStatsModel _rebuildDiaryStat(
    UserStatsModel currentStat, {
    double? coffeeAmount,
    double? waterAmount,
    Object? grindSize = _unchangedDiaryField,
    Object? waterTemp = _unchangedDiaryField,
    Object? tasteBalance = _unchangedDiaryField,
    Object? notes = _unchangedDiaryField,
    Object? rating = _unchangedDiaryField,
    Object? beans = _unchangedDiaryField,
    Object? roaster = _unchangedDiaryField,
    Object? coffeeBeansUuid = _unchangedDiaryField,
    Object? tags = _unchangedDiaryField,
    Object? tdsPercent = _unchangedDiaryField,
    Object? extractionYieldPercent = _unchangedDiaryField,
  }) {
    return UserStatsModel(
      statUuid: currentStat.statUuid,
      id: currentStat.id,
      recipeId: currentStat.recipeId,
      coffeeAmount: coffeeAmount ?? currentStat.coffeeAmount,
      waterAmount: waterAmount ?? currentStat.waterAmount,
      sweetnessSliderPosition: currentStat.sweetnessSliderPosition,
      strengthSliderPosition: currentStat.strengthSliderPosition,
      brewingMethodId: currentStat.brewingMethodId,
      createdAt: currentStat.createdAt,
      notes: identical(notes, _unchangedDiaryField)
          ? currentStat.notes
          : notes as String?,
      beans: identical(beans, _unchangedDiaryField)
          ? currentStat.beans
          : beans as String?,
      roaster: identical(roaster, _unchangedDiaryField)
          ? currentStat.roaster
          : roaster as String?,
      rating: identical(rating, _unchangedDiaryField)
          ? currentStat.rating
          : rating as double?,
      coffeeBeansId: currentStat.coffeeBeansId,
      isMarked: currentStat.isMarked,
      coffeeBeansUuid: identical(coffeeBeansUuid, _unchangedDiaryField)
          ? currentStat.coffeeBeansUuid
          : coffeeBeansUuid as String?,
      grindSize: identical(grindSize, _unchangedDiaryField)
          ? currentStat.grindSize
          : grindSize as String?,
      tdsPercent: identical(tdsPercent, _unchangedDiaryField)
          ? currentStat.tdsPercent
          : tdsPercent as double?,
      extractionYieldPercent:
          identical(extractionYieldPercent, _unchangedDiaryField)
          ? currentStat.extractionYieldPercent
          : extractionYieldPercent as double?,
      waterTemp: identical(waterTemp, _unchangedDiaryField)
          ? currentStat.waterTemp
          : waterTemp as double?,
      tasteBalance: identical(tasteBalance, _unchangedDiaryField)
          ? currentStat.tasteBalance
          : tasteBalance as int?,
      entrySource: currentStat.entrySource,
      tags: identical(tags, _unchangedDiaryField)
          ? currentStat.tags
          : tags as String?,
      versionVector: _editVersion(currentStat),
      isDeleted: currentStat.isDeleted,
    );
  }

  Future<void> _persistDiaryStat(
    UserStatsModel previous,
    UserStatsModel updated,
  ) async {
    if (!await db.userStatsDao.replaceUnchangedStat(previous, updated)) {
      throw StateError('Diary entry changed during editing');
    }
    _publishDiaryStat(updated, previous: previous);
  }

  // The legacy stat-only operations do not change inventory. The Diary
  // passes the matching deletion receipt to Undo instead of guessing a dose.
  Future<void> deleteUserStat(String statUuid) async {
    await _deleteStat(statUuid, refundBag: false);
  }

  Future<void> restoreUserStat(String statUuid) => _restoreStat(statUuid);

  Future<DiaryDeletion> deleteDiaryEntry(String statUuid) =>
      _deleteStat(statUuid, refundBag: true);

  Future<void> undoDiaryDeletion(DiaryDeletion deletion) =>
      _restoreStat(deletion._statUuid, deletion: deletion);

  Future<DiaryDeletion> _deleteStat(
    String statUuid, {
    required bool refundBag,
  }) async {
    final (previous, deleted, change) = await db.transaction(() async {
      final current = await db.userStatsDao.fetchStatByUuid(statUuid);
      if (current == null) throw StateError('Diary entry not found');
      final uuid = current.coffeeBeansUuid;
      final dose = current.coffeeAmount;
      final change = refundBag && uuid != null && dose.isFinite && dose > 0
          ? await coffeeBeansProvider.writeDiaryWeightChange(uuid, dose)
          : null;
      final deleted = await _writeDeletionState(current, true);
      return (current, deleted, change);
    });
    _publishDiaryStat(deleted, previous: previous);

    if (change == null) {
      return DiaryDeletion._(statUuid, deleted.versionVector, null);
    }
    await coffeeBeansProvider.publishDiaryWeightChange(change);
    final weight = change.after.packageWeightGrams!;
    return DiaryDeletion._(statUuid, deleted.versionVector, (
      uuid: change.after.beansUuid,
      name: change.after.name,
      grams: weight - change.before.packageWeightGrams!,
      newWeight: weight,
    ));
  }

  Future<void> _restoreStat(String statUuid, {DiaryDeletion? deletion}) async {
    final result = await db.transaction(() async {
      final current = await db.userStatsDao.fetchStatByUuidIncludingDeleted(
        statUuid,
      );
      if (current == null) throw StateError('Diary entry not found');
      // An old snackbar must never deduct twice or undo a newer delete.
      if (!current.isDeleted ||
          (deletion != null &&
              diaryCloudVersion(current.versionVector) !=
                  diaryCloudVersion(deletion._version))) {
        return null;
      }
      final refund = deletion?.refund;
      final change = refund == null
          ? null
          : await coffeeBeansProvider.writeDiaryWeightChange(
              refund.uuid,
              -refund.grams,
            );
      final restored = await _writeDeletionState(current, false);
      return (current, restored, change);
    });
    if (result == null) return;
    final (previous, restored, change) = result;
    _publishDiaryStat(restored, previous: previous);
    if (change != null) {
      await coffeeBeansProvider.publishDiaryWeightChange(change);
    }
  }

  /// A restore must clear deleted_at and outrank the tombstone during sync.
  Future<UserStatsModel> _writeDeletionState(
    UserStatsModel current,
    bool deleted,
  ) async {
    final updated =
        await (db.update(
          db.userStats,
        )..where((row) => row.statUuid.equals(current.statUuid))).write(
          UserStatsCompanion(
            isDeleted: Value(deleted),
            deletedAt: Value(deleted ? DateTime.now().toUtc() : null),
            versionVector: Value(_editVersion(current)),
          ),
        );
    if (updated != 1) throw StateError('Diary entry was not updated');
    return (await db.userStatsDao.fetchStatByUuidIncludingDeleted(
      current.statUuid,
    ))!;
  }

  // Publish only after commit. Serialize a brew's insert, edits, delete and Undo
  // without holding SQLite open or blocking another brew on the network.
  final _pendingDiaryWrites = <String, Future<void>>{};

  void _publishDiaryStat(UserStatsModel stat, {UserStatsModel? previous}) {
    if (stat.isDeleted) _forgetConflict(stat.statUuid);
    final user = _currentUser;
    if (user != null && !user.isAnonymous) {
      final uuid = stat.statUuid;
      final pending = _pendingDiaryWrites[uuid];
      final next = () async {
        try {
          await pending;
          if (_currentUser?.id != user.id) return;
          final table = _client.from('user_stats');
          if (previous == null) {
            final data = _userStatModelToJson(stat)..['user_id'] = user.id;
            await table
                .upsert(
                  data,
                  onConflict: 'user_id,stat_uuid',
                  ignoreDuplicates: true,
                )
                .timeout(NetworkTimeouts.handshake);
          } else if (!stat.isDeleted) {
            // A device can have missed an edit, even at the same counter.
            // Compare against the actual row before sending the edit.
            final remote = await _fetchFullRemoteStats([uuid]);
            if (remote.length == 1) {
              await _compareBrew(stat, remote.single, user.id);
            }
          } else {
            // A timed-out request can still arrive late. Never overwrite
            // another revision. Normal sync reconciles missed writes.
            final version = diaryCloudVersion(stat.versionVector);
            final observed = previous.copyWith(
              versionVector: diaryCloudVersion(previous.versionVector),
            );
            if (await _patchBrew(observed, user.id, {
                  'is_deleted': true,
                  'deleted_at': stat.deletedAt?.toUtc().toIso8601String(),
                  'version_vector': version,
                }) &&
                _currentUser?.id == user.id) {
              await _acknowledgeDeletion(stat, version);
            }
          }
        } catch (_) {
          AppLogger.warning('Diary write deferred until the next sync');
        }
      }();
      _pendingDiaryWrites[uuid] = next;
      unawaited(
        next.whenComplete(() {
          if (identical(_pendingDiaryWrites[uuid], next)) {
            _pendingDiaryWrites.remove(uuid);
          }
        }),
      );
    }
    notifyListeners();
  }

  Future<List<UserStatsModel>> fetchAllUserStats() async {
    return await db.userStatsDao.fetchAllStats();
  }

  Future<List<DiaryEntry>> fetchDiaryEntries(String locale) =>
      db.userStatsDao.fetchDiaryEntries(locale);

  Future<List<({String brewingMethodId, String methodName, int count})>>
  topMethodsLast90Days(String locale) =>
      db.userStatsDao.topMethodsLast90Days(locale);

  Future<UserStatsModel?> fetchUserStatByUuid(String statUuid) async {
    return await db.userStatsDao.fetchStatByUuid(statUuid);
  }

  Future<GrindSuggestionResult?> latestGrindSuggestionForBeanAndMethod(
    String beansUuid,
    String brewingMethodId,
  ) => db.userStatsDao.latestGrindSuggestionForBeanAndMethod(
    beansUuid,
    brewingMethodId,
  );

  Future<List<UserStatsModel>> fetchStatsByBeanUuid(String beansUuid) =>
      db.userStatsDao.fetchStatsByBeanUuid(beansUuid);

  /// Distinct grind sizes recorded across the user's brew history, for
  /// grind-size autocomplete suggestions.
  Future<List<String>> fetchAllDistinctGrindSizes() =>
      db.userStatsDao.fetchAllDistinctGrindSizes();

  /// Distinct grind sizes from brew history, most recently used first.
  Future<List<String>> fetchRecentDistinctGrindSizes({int? limit}) =>
      db.userStatsDao.fetchRecentDistinctGrindSizes(limit: limit);

  /// Deduped, first-seen-order list of tags used across diary entries, for
  /// tag-editor autocomplete.
  Future<List<String>> fetchAllDistinctTags() =>
      db.userStatsDao.fetchAllDistinctTags();

  /// Recent non-deleted brews, newest first, for "prefill from history"
  /// pickers (e.g. the extraction calculator).
  Future<List<UserStatsModel>> fetchRecentStats({int limit = 20}) =>
      db.userStatsDao.fetchRecentStats(limit: limit);

  /// Estimates how many brews remain in a bag based on the user's median dose.
  ///
  /// Prefers the median dose from this specific bean's brews (≥3 samples);
  /// falls back to the user's median dose across all brews in the trailing
  /// 90 days (≥3 samples). Returns null when no reliable median is available
  /// or when [packageWeightGrams] is null/non-positive, or when the rounded
  /// estimate would be 0.
  Future<int?> estimateBrewsLeft({
    required String beansUuid,
    required double? packageWeightGrams,
  }) async {
    if (packageWeightGrams == null || packageWeightGrams <= 0) return null;
    final perBean = await db.userStatsDao.medianCoffeeAmountForBean(
      beansUuid,
      minBrews: 3,
    );
    final dose =
        perBean ??
        await db.userStatsDao.medianCoffeeAmountSince(
          DateTime.now().toUtc().subtract(const Duration(days: 90)),
          minBrews: 3,
        );
    if (dose == null || dose <= 0) return null;
    final estimate = (packageWeightGrams / dose).round();
    return estimate > 0 ? estimate : null;
  }

  // Keep this method for backward compatibility
  Future<UserStatsModel?> fetchUserStatById(int id) async {
    final allStats = await fetchAllUserStats();
    try {
      return allStats.firstWhere((stat) => stat.id == id);
    } catch (e) {
      // If no stat is found with the given id, return null
      return null;
    }
  }

  Future<void> batchUploadUserStats() async {
    final user = _currentUser;
    if (user == null || user.isAnonymous) {
      AppLogger.debug('No user logged in or user is anonymous');
      return;
    }

    final localStats = await fetchAllUserStats();

    final statsData = localStats
        .map((stat) => _userStatModelToJson(stat)..['user_id'] = user.id)
        .toList();

    final batchSize = 50;

    for (var i = 0; i < statsData.length; i += batchSize) {
      final batch = statsData.skip(i).take(batchSize).toList();

      try {
        await _client
            .from('user_stats')
            .upsert(
              batch,
              onConflict: 'user_id,stat_uuid',
              ignoreDuplicates: true,
            )
            .timeout(NetworkTimeouts.smallSync);
        AppLogger.debug('Uploaded batch ${i ~/ batchSize + 1}');
      } on TimeoutException catch (e) {
        AppLogger.error('Supabase batch upload timed out', errorObject: e);
        // Continue gracefully - some stats may sync later
      } catch (e) {
        AppLogger.error(
          'Error uploading batch ${i ~/ batchSize + 1}',
          errorObject: e,
        );
      }
    }

    AppLogger.debug('Successfully uploaded ${statsData.length} stats');
  }

  Future<void> batchDownloadUserStats() async {
    final user = _currentUser;
    if (user == null || user.isAnonymous) {
      AppLogger.debug('No user logged in or user is anonymous');
      return;
    }

    final remoteStats = <UserStatsModel>[];
    var from = 0;

    try {
      final before = {
        for (final stat
            in await db.userStatsDao.fetchAllStatsWithVersionVectors())
          stat.statUuid: stat,
      };
      while (true) {
        final response = await _client
            .from('user_stats')
            .select()
            .eq('user_id', user.id)
            .range(from, from + _supabasePageSize - 1)
            .timeout(NetworkTimeouts.smallSync);

        final batch = (response as List<dynamic>)
            .where(
              (json) => json['user_id'] == null || json['user_id'] == user.id,
            )
            .map((json) => _jsonToUserStatsModel(json))
            .toList();

        remoteStats.addAll(batch);

        if (response.length < _supabasePageSize) {
          break; // last page reached
        }

        from += _supabasePageSize;
      }

      // Initial import only. Existing rows need full conflict handling.
      await _applyRemoteStats(
        remoteStats.where((row) => !before.containsKey(row.statUuid)).toList(),
        user.id,
        before,
      );
    } on TimeoutException catch (e) {
      AppLogger.error('Supabase stats download timed out', errorObject: e);
      // Continue with local data if remote fetch fails
    } catch (e) {
      AppLogger.error('Error downloading user stats', errorObject: e);
    }
  }

  Future<void> syncUserStats() async {
    await syncNewUserStats();
  }

  // Keep this method for backward compatibility
  Future<void> deleteUserStatById(int id) async {
    final stat = await fetchUserStatById(id);
    if (stat != null) {
      await deleteUserStat(stat.statUuid);
    }
  }

  Future<double> fetchBrewedCoffeeAmountForPeriod(
    DateTime start,
    DateTime end,
  ) async {
    return await db.userStatsDao.fetchBrewedCoffeeAmount(start, end);
  }

  Future<List<String>> fetchTopRecipeIdsForPeriod(
    DateTime start,
    DateTime end,
  ) async {
    return await db.userStatsDao.fetchTopRecipes(start, end);
  }

  Future<List<({String recipeId, int count})>>
  fetchTopRecipesWithCountsForPeriod(DateTime start, DateTime end) {
    return db.userStatsDao.fetchTopRecipesWithCounts(start, end);
  }

  DateTime getStartOfToday() {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  DateTime getEndOfToday() {
    return getStartOfToday()
        .add(Duration(days: 1))
        .subtract(Duration(milliseconds: 1));
  }

  DateTime getStartOfWeek() {
    final now = DateTime.now();
    // Adjust to first day of week as Monday
    int weekday = now.weekday;
    DateTime startOfWeek = now.subtract(Duration(days: weekday - 1));
    return DateTime(startOfWeek.year, startOfWeek.month, startOfWeek.day);
  }

  DateTime getStartOfMonth() {
    final now = DateTime.now();
    return DateTime(now.year, now.month);
  }

  Future<void> backfillMissingCoffeeBeansUuids() async {
    final statsToUpdate = await db.userStatsDao.fetchStatsNeedingUuidUpdate();

    if (statsToUpdate.isEmpty) {
      AppLogger.debug('No UserStats records need updating.');
      return;
    }

    List<UserStatsCompanion> updates = [];

    for (final stat in statsToUpdate) {
      if (stat.coffeeBeansId != null) {
        final coffeeBeans = await coffeeBeansProvider.fetchCoffeeBeansById(
          stat.coffeeBeansId!,
        );
        if (coffeeBeans != null) {
          updates.add(
            UserStatsCompanion(
              id: Value(stat.id),
              coffeeBeansUuid: Value(coffeeBeans.beansUuid),
              beans: Value(coffeeBeans.name),
              roaster: Value(coffeeBeans.roaster),
            ),
          );
        } else {
          AppLogger.warning(
            'Coffee beans not found or missing UUID for ID: ${AppLogger.sanitize(stat.coffeeBeansId)}',
          );
        }
      }
    }

    if (updates.isNotEmpty) {
      await db.userStatsDao.batchUpdateCoffeeBeansUuids(updates);
      AppLogger.debug(
        'Updated ${updates.length} UserStats records with coffee beans UUIDs.',
      );
    }

    notifyListeners();
  }

  Future<void> backfillMissingStatUuids() async {
    final statsToUpdate = await db.userStatsDao
        .fetchStatsNeedingStatUuidUpdate();

    if (statsToUpdate.isEmpty) {
      AppLogger.debug('No UserStats records need updating.');
      return;
    }

    Set<String> generatedUuids = {};
    List<UserStatsCompanion> updates = [];

    for (final stat in statsToUpdate) {
      String newUuid;
      do {
        newUuid = _uuid.v7();
      } while (generatedUuids.contains(newUuid));
      generatedUuids.add(newUuid);

      updates.add(
        UserStatsCompanion(id: Value(stat.id), statUuid: Value(newUuid)),
      );
    }

    if (updates.isNotEmpty) {
      await db.userStatsDao.batchUpdateStatUuids(updates);
      AppLogger.debug(
        'Updated ${updates.length} UserStats records with new UUIDv7s.',
      );
    }

    notifyListeners();
  }

  Future<void> syncNewUserStats() async {
    final user = _currentUser;
    if (user == null || user.isAnonymous) {
      AppLogger.debug('No user logged in or user is anonymous');
      return;
    }

    try {
      // Fetch all local stats, including deleted ones
      final localStats = await db.userStatsDao
          .fetchAllStatsWithVersionVectors();

      AppLogger.debug('Local stats present: ${localStats.length}');

      // Prepare a map of statUuid to localStat for quick lookup
      final localStatsMap = {for (var stat in localStats) stat.statUuid: stat};

      final remote = <String, (String, bool)>{};
      for (var from = 0; ; from += _supabasePageSize) {
        final page = await _client
            .from('user_stats')
            .select('stat_uuid, version_vector, is_deleted')
            .eq('user_id', user.id)
            .order('stat_uuid')
            .range(from, from + _supabasePageSize - 1)
            .timeout(NetworkTimeouts.smallSync);
        if (_currentUser?.id != user.id) return;
        for (final row in page) {
          if (row['user_id'] != null && row['user_id'] != user.id) return;
          remote[row['stat_uuid'] as String] = (
            row['version_vector'] as String,
            row['is_deleted'] as bool,
          );
        }
        if (page.length < _supabasePageSize) break;
      }

      final fetch = <String>[];
      for (final entry in remote.entries) {
        final local = localStatsMap[entry.key];
        final (version, deleted) = entry.value;
        if (local == null && deleted) continue;
        // Initial inserts haven't been edited. For edited rows even the same
        // counter and device can mean two different edits, including clears.
        if (local != null &&
            local.versionVector == version &&
            local.isDeleted == deleted &&
            (deleted || local.versionVectorObject.version == 1)) {
          continue;
        }
        fetch.add(entry.key);
      }

      final downloads = <UserStatsModel>[];
      final fullRows = await _fetchFullRemoteStats(fetch);
      for (final row in fullRows) {
        if (_currentUser?.id != user.id) return;
        // An intervening cloud change invalidates this comparison.
        if (remote[row.statUuid] != (row.versionVector, row.isDeleted)) {
          continue;
        }
        final local = localStatsMap[row.statUuid];
        if (local == null ||
            (diaryEditInfo(local.versionVector).isEmpty &&
                row.versionVectorObject.version >
                    local.versionVectorObject.version)) {
          downloads.add(row);
        } else {
          await _compareBrew(local, row, user.id);
        }
      }
      await _applyRemoteStats(downloads, user.id, localStatsMap);

      final missing = localStats.where((s) => !remote.containsKey(s.statUuid));
      if (_currentUser?.id == user.id && missing.isNotEmpty) {
        await _insertRemoteStats(missing.toList(), user.id, localStatsMap);
      }
    } catch (_) {
      AppLogger.warning('Diary sync deferred until the next connection');
    }

    notifyListeners();
  }

  /// Leave missing rows absent and existing rows at their old version. The
  /// next metadata comparison will fetch the current remote row again, or
  /// honor a deletion that happened while its parent was missing.
  Future<void> _applyRemoteStats(
    List<UserStatsModel> stats,
    String owner,
    Map<String, UserStatsModel> before,
  ) async {
    if (stats.isEmpty || _currentUser?.id != owner) return;

    final result = await db.userStatsDao.applyUnchangedDownloads(stats, before);
    if (result.success) return;

    final missing = result.missingRecipeIds
        .where((id) => id.startsWith('usr-$owner-'))
        .toList();
    var deferred = result.failedStats.length;
    if (missing.isNotEmpty) {
      final restored = await _restoreDeletedRecipeParents(missing, owner);
      if (_currentUser?.id != owner) return;
      final retry = result.failedStats
          .where((stat) => restored.contains(stat.recipeId))
          .toList();
      if (retry.isNotEmpty) {
        final retried = await db.userStatsDao.applyUnchangedDownloads(
          retry,
          before,
        );
        deferred -= retry.length - retried.failedStats.length;
      }
    }

    if (deferred > 0) {
      AppLogger.warning(
        'Deferred $deferred of ${stats.length} downloaded '
        'diary entries for the next sync',
      );
    }
  }

  /// Recipe sync only downloads live recipes. On a new device an owner's
  /// surviving diary entries may need the exact deleted parent for their FK.
  Future<Set<String>> _restoreDeletedRecipeParents(
    List<String> ids,
    String owner,
  ) async {
    final restored = <String>{};
    final methods = (await db.brewingMethodsDao.getAllBrewingMethods())
        .map((method) => method.brewingMethodId)
        .toSet();
    const chunkSize = 50;
    for (var i = 0; i < ids.length; i += chunkSize) {
      if (_currentUser?.id != owner) break;
      final chunk = ids.skip(i).take(chunkSize).toList();
      try {
        final rows = await _client
            .from('user_recipes')
            .select('*, user_recipe_localizations(*), user_steps(*)')
            .eq('vendor_id', 'usr-$owner')
            .eq('is_deleted', true)
            .inFilter('id', chunk)
            .timeout(NetworkTimeouts.smallSync);
        if (_currentUser?.id != owner) break;

        final confirmed = <String, Map<String, dynamic>>{};
        for (final row in rows) {
          final id = row['id'];
          final names = row['user_recipe_localizations'];
          final steps = row['user_steps'];
          if (id is String &&
              chunk.contains(id) &&
              ownsUserRecipe(id, row['vendor_id'], owner) &&
              row['is_deleted'] == true &&
              names is List &&
              steps is List &&
              names
                  .followedBy(steps)
                  .every((child) => child is Map && child['recipe_id'] == id) &&
              methods.contains(row['brewing_method_id'])) {
            confirmed[id] = row;
          }
        }
        if (confirmed.isEmpty) continue;
        try {
          await _insertMissingHistoryRecipes(confirmed, owner);
          restored.addAll(confirmed.keys);
        } catch (_) {
          // A malformed child or key collision rolls back the transaction.
          // Isolate that recipe locally without repeating the network call.
          for (final entry in confirmed.entries) {
            if (_currentUser?.id != owner) break;
            try {
              await _insertMissingHistoryRecipes({
                entry.key: entry.value,
              }, owner);
              restored.add(entry.key);
            } catch (_) {
              AppLogger.warning('Could not restore a diary recipe revision');
            }
          }
        }
      } catch (error) {
        AppLogger.warning(
          'Could not restore deleted recipes for diary entries',
          errorObject: error,
        );
      }
    }
    return restored;
  }

  /// Recheck inside the write transaction. A live recipe (and its own
  /// children) may have arrived in flight. Replacing it would also cascade
  /// through its existing brews.
  Future<void> _insertMissingHistoryRecipes(
    Map<String, Map<String, dynamic>> confirmed,
    String owner,
  ) async {
    await db.transaction(() async {
      final existing = await (db.select(
        db.recipes,
      )..where((r) => r.id.isIn(confirmed.keys))).get();
      final present = existing.map((recipe) => recipe.id).toSet();
      if (_currentUser?.id != owner) return;
      await db.batch((batch) {
        for (final entry in confirmed.entries) {
          if (present.contains(entry.key)) continue;
          final row = entry.value;
          final deletedAt = row['deleted_at'] as String?;
          final names = row['user_recipe_localizations'] as List;
          final steps = row['user_steps'] as List;
          batch.insert(
            db.recipes,
            RecipesCompanionExtension.fromUserRecipeJson(row).copyWith(
              isDeleted: const Value(true),
              deletedAt: Value(
                deletedAt == null ? null : parseCloudTimestamp(deletedAt),
              ),
              isPublic: const Value(false),
              needsModerationReview: const Value(false),
            ),
          );
          batch.insertAll(db.recipeLocalizations, [
            for (final name in names)
              RecipeLocalizationsCompanionExtension.fromUserRecipeLocalizationJson(
                name,
              ),
          ]);
          batch.insertAll(db.steps, [
            for (final step in steps)
              StepsCompanionExtension.fromUserStepJson(step),
          ]);
        }
      });
    });
  }

  Future<List<UserStatsModel>> _fetchFullRemoteStats(
    List<String> statUuids,
  ) async {
    try {
      final user = _currentUser;
      if (user == null || user.isAnonymous) {
        AppLogger.debug('No user logged in or user is anonymous');
        return [];
      }

      final results = <UserStatsModel>[];
      const chunkSize = 200;

      for (var i = 0; i < statUuids.length; i += chunkSize) {
        final chunk = statUuids.skip(i).take(chunkSize).toList();

        try {
          final response = await _client
              .from('user_stats')
              .select()
              .eq('user_id', user.id)
              .inFilter('stat_uuid', chunk)
              .timeout(NetworkTimeouts.smallSync);

          for (final row in response) {
            if (!chunk.contains(row['stat_uuid']) ||
                (row['user_id'] != null && row['user_id'] != user.id)) {
              continue;
            }
            results.add(_jsonToUserStatsModel(row));
          }
        } on TimeoutException catch (e) {
          AppLogger.error(
            'Supabase remote stats fetch timed out for chunk',
            errorObject: e,
          );
        } catch (_) {
          AppLogger.warning('Could not fetch a batch of diary entries');
        }
      }

      return results;
    } catch (e) {
      AppLogger.error('Error fetching full remote stats', errorObject: e);
      return [];
    }
  }

  Future<void> _insertRemoteStats(
    List<UserStatsModel> stats,
    String owner,
    Map<String, UserStatsModel> before,
  ) async {
    const chunkSize = 200;

    for (var i = 0; i < stats.length; i += chunkSize) {
      try {
        final chunk = await db.userStatsDao.unchangedStats(
          stats.skip(i).take(chunkSize).toList(),
          before,
        );
        if (_currentUser?.id != owner) return;
        if (chunk.isEmpty) continue;
        final updates = chunk.map((stat) {
          final data = _userStatModelToJson(stat);
          data['user_id'] = owner;
          return data;
        }).toList();

        await _client
            .from('user_stats')
            .upsert(
              updates,
              onConflict: 'user_id,stat_uuid',
              ignoreDuplicates: true,
            )
            .timeout(NetworkTimeouts.smallSync);

        AppLogger.debug(
          'Uploaded ${chunk.length} stats to Supabase (chunk ${(i ~/ chunkSize) + 1})',
        );
      } catch (e) {
        if (e is TimeoutException) {
          AppLogger.error('Supabase operation timed out', errorObject: e);
          // Handle the timeout if needed
        } else {
          AppLogger.error(
            'Error updating user stats in Supabase',
            errorObject: e,
          );
          // Handle other exceptions
        }
      }
    }
  }

  // Helper method to convert UserStatsModel to JSON
  Map<String, dynamic> _userStatModelToJson(UserStatsModel model) {
    return {
      'stat_uuid': model.statUuid,
      'recipe_id': model.recipeId,
      'coffee_amount': model.coffeeAmount,
      'water_amount': model.waterAmount,
      'sweetness_slider_position': model.sweetnessSliderPosition,
      'strength_slider_position': model.strengthSliderPosition,
      'brewing_method_id': model.brewingMethodId,
      'created_at': model.createdAt.toUtc().toIso8601String(),
      'notes': model.notes,
      'beans': model.beans,
      'roaster': model.roaster,
      'rating': model.rating,
      'coffee_beans_id': model.coffeeBeansId,
      'is_marked': model.isMarked,
      'coffee_beans_uuid': model.coffeeBeansUuid,
      'grind_size': model.grindSize,
      'tds_percent': model.tdsPercent,
      'extraction_yield_percent': model.extractionYieldPercent,
      'water_temp': model.waterTemp,
      'taste_balance': model.tasteBalance,
      'entry_source': model.entrySource,
      'tags': model.tags,
      'version_vector': diaryCloudVersion(model.versionVector),
      'is_deleted': model.isDeleted,
      'deleted_at': model.deletedAt?.toIso8601String(),
    };
  }

  @visibleForTesting
  Map<String, dynamic> serializeUserStatForTesting(UserStatsModel model) =>
      _userStatModelToJson(model);

  // Helper method to convert JSON to UserStatsModel
  UserStatsModel _jsonToUserStatsModel(Map<String, dynamic> json) {
    return UserStatsModel(
      statUuid: json['stat_uuid'],
      recipeId: json['recipe_id'],
      coffeeAmount: (json['coffee_amount'] as num).toDouble(),
      waterAmount: (json['water_amount'] as num).toDouble(),
      sweetnessSliderPosition: json['sweetness_slider_position'],
      strengthSliderPosition: json['strength_slider_position'],
      brewingMethodId: json['brewing_method_id'],
      createdAt: DateTime.parse(json['created_at']),
      notes: json['notes'],
      beans: json['beans'],
      roaster: json['roaster'],
      rating: (json['rating'] as num?)?.toDouble(),
      coffeeBeansId: (json['coffee_beans_id'] as num?)?.toInt(),
      grindSize: json['grind_size'],
      tdsPercent: (json['tds_percent'] as num?)?.toDouble(),
      extractionYieldPercent: (json['extraction_yield_percent'] as num?)
          ?.toDouble(),
      waterTemp: (json['water_temp'] as num?)?.toDouble(),
      tasteBalance: (json['taste_balance'] as num?)?.toInt(),
      entrySource: (json['entry_source'] as num?)?.toInt(),
      tags: json['tags'] as String?,
      isMarked: json['is_marked'],
      coffeeBeansUuid: json['coffee_beans_uuid'],
      versionVector: diaryCloudVersion(json['version_vector'] as String),
      isDeleted: json['is_deleted'] ?? false, // Handle isDeleted field
      deletedAt: json['deleted_at'] != null
          ? DateTime.parse(json['deleted_at'] as String)
          : null,
    );
  }
}
