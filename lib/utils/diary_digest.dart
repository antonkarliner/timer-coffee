import 'package:coffee_timer/models/diary_entry.dart';
import 'package:intl/intl.dart';

/// Shared by the weekly diary summary and its exported card.
NumberFormat diaryRatingFormat(String locale) => NumberFormat('0.0', locale);

/// One day of the week digest's strip: the day's total and, per method brewed
/// that day, its brew count keyed by brewing method id (trimmed; an empty id
/// is a method the colour table does not know).
typedef DiaryDayMethods = List<(String methodId, int brews)>;

class DiaryWeekDigest {
  const DiaryWeekDigest({
    required this.weekStart,
    required this.brewCount,
    required this.topMethodName,
    required this.bestCup,
    required this.dialIn,
    this.brewsPerDay = const [0, 0, 0, 0, 0, 0, 0],
    this.methodsPerDay = const [],
    this.brewsPerMethod = const {},
    this.methodNamesById = const {},
  });

  final DateTime weekStart;
  final int brewCount;

  /// The name that heads the week's name count. The card's tie rule reads it
  /// by name through [methodNamesById], as this count does, because two
  /// methods can share a name. Null when no brew names a method.
  final String? topMethodName;

  final ({String label, double rating})? bestCup;
  final DiaryDialInFact? dialIn;

  /// Brews per weekday, Monday to Sunday of [weekStart], on local dates.
  /// Length 7; an empty day is 0.
  final List<int> brewsPerDay;

  /// Per weekday (index 0 = Monday), the day's `(methodId, brews)` pairs in
  /// first-seen order. Length 7; an empty day is an empty list.
  final List<DiaryDayMethods> methodsPerDay;

  /// Brews per method id across the whole week, for the legend's order.
  final Map<String, int> brewsPerMethod;

  /// Display name per method id, the newest brew's label wins. Keyed like
  /// [brewsPerMethod]. The diary's query reads it off `brewing_methods`,
  /// which the schema does not localize, so it is the same in every language.
  final Map<String, String> methodNamesById;
}

class DiaryDialInFact {
  const DiaryDialInFact({required this.beanName, required this.methodName});

  final String beanName;
  final String methodName;
}

/// Monday of the week [date] falls on, at local midnight, counted in calendar
/// days: built from the date itself, so a week is not split where the clocks
/// change in the night (24-hour days back from a midnight that moved land on
/// the Sunday before, at 23:00).
DateTime diaryWeekStart(DateTime date) {
  final local = date.toLocal();
  return DateTime(
    local.year,
    local.month,
    local.day - (local.weekday - DateTime.monday),
  );
}

/// Builds a weekly recap from the diary's already-loaded full history.
///
/// The entries summarized are those of one week — the oldest entry's; an
/// entry of another week is left out, so a list of two weeks summarizes the
/// older one. A week with a single brew gives no digest: the `length < 2`
/// return.
///
/// This deliberately follows the same in-memory approach as diary grouping and
/// the month strip. If the timeline is ever paginated, callers must move this
/// aggregation to the DAO so a week is never summarized from a partial window.
DiaryWeekDigest? buildWeekDigest(List<DiaryEntry> weekEntries) {
  final newestFirst = [...weekEntries]
    ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  if (newestFirst.isEmpty) return null;
  final weekStart = diaryWeekStart(newestFirst.last.createdAt);
  newestFirst.removeWhere(
    (entry) => diaryWeekStart(entry.createdAt) != weekStart,
  );
  if (newestFirst.length < 2) return null;

  final methodCounts = <String, int>{};
  for (final entry in newestFirst) {
    final method = entry.methodName.trim();
    if (method.isNotEmpty) {
      methodCounts.update(method, (count) => count + 1, ifAbsent: () => 1);
    }
  }

  DiaryEntry? topMethodEntry;
  var topMethodCount = 0;
  for (final entry in newestFirst) {
    final method = entry.methodName.trim();
    final count = methodCounts[method] ?? 0;
    if (count > topMethodCount) {
      topMethodEntry = entry;
      topMethodCount = count;
    }
  }

  // Per-method counts by id (trimmed, like _findDialInFact — never by name),
  // per-day totals and per-day per-method brews, all on local dates. These
  // feed the week share card's coloured strip: day cells, tie rules, legend.
  final brewsPerDay = List<int>.filled(7, 0);
  final methodsPerDay = List<DiaryDayMethods>.generate(7, (_) => []);
  final brewsPerMethod = <String, int>{};
  final methodNamesById = <String, String>{};
  for (final entry in newestFirst.reversed) {
    final local = entry.createdAt.toLocal();
    final dayIndex = local.weekday - DateTime.monday;
    if (dayIndex < 0 || dayIndex > 6) continue;
    brewsPerDay[dayIndex] += 1;
    final methodId = entry.brewingMethodId.trim();
    brewsPerMethod.update(methodId, (count) => count + 1, ifAbsent: () => 1);
    // The newest brew's label wins: the list is oldest first here. Trimmed,
    // like the row's name and every other label the digest hands out.
    methodNamesById[methodId] = entry.methodName.trim();
    final dayMethods = methodsPerDay[dayIndex];
    final existing = dayMethods.indexWhere((pair) => pair.$1 == methodId);
    if (existing >= 0) {
      final (id, brews) = dayMethods[existing];
      dayMethods[existing] = (id, brews + 1);
    } else {
      dayMethods.add((methodId, 1));
    }
  }

  DiaryEntry? bestEntry;
  for (final entry in newestFirst) {
    if (entry.rating == null) continue;
    if (bestEntry == null || entry.rating! > bestEntry.rating!) {
      bestEntry = entry;
    }
  }

  return DiaryWeekDigest(
    weekStart: weekStart,
    brewCount: newestFirst.length,
    topMethodName: topMethodEntry?.methodName.trim(),
    brewsPerDay: brewsPerDay,
    methodsPerDay: methodsPerDay,
    brewsPerMethod: brewsPerMethod,
    methodNamesById: methodNamesById,
    bestCup: bestEntry == null
        ? null
        : (
            label: bestEntry.beanName ?? bestEntry.recipeName,
            rating: bestEntry.rating!,
          ),
    dialIn: _findDialInFact(newestFirst),
  );
}

DiaryDialInFact? _findDialInFact(List<DiaryEntry> newestFirst) {
  final series = <(String, String), List<DiaryEntry>>{};
  for (final entry in newestFirst.reversed) {
    final beanUuid = entry.normalizedBagIdentity;
    final methodId = entry.brewingMethodId.trim();
    if (beanUuid == null || methodId.isEmpty) continue;
    series.putIfAbsent((beanUuid, methodId), () => []).add(entry);
  }

  final candidates = <DiaryEntry>[];
  for (final group in series.entries) {
    final attempts = group.value;
    if (attempts.length < 2) continue;
    final latest = attempts.last;
    final latestSucceeded =
        latest.tasteBalance == 0 ||
        (latest.rating != null && latest.rating! >= 4.0);
    if (!latestSucceeded) continue;

    final hasClearPriorAttempt = attempts.take(attempts.length - 1).any((
      prior,
    ) {
      final improvedTaste =
          latest.tasteBalance == 0 &&
          prior.tasteBalance != null &&
          prior.tasteBalance != 0;
      final improvedRating =
          latest.rating != null &&
          prior.rating != null &&
          prior.rating! < latest.rating!;
      return improvedTaste || improvedRating;
    });
    if (hasClearPriorAttempt) {
      final beanLabel = latest.beanName?.trim();
      final methodLabel = latest.methodName.trim();
      if (beanLabel != null && beanLabel.isNotEmpty && methodLabel.isNotEmpty) {
        candidates.add(latest);
      }
    }
  }

  if (candidates.isEmpty) return null;
  candidates.sort((a, b) => b.createdAt.compareTo(a.createdAt));
  final winner = candidates.first;
  return DiaryDialInFact(
    beanName: winner.beanName!.trim(),
    methodName: winner.methodName.trim(),
  );
}

/// Finds previous-year memories from the diary's loaded full history.
///
/// Like the weekly recap, this assumes the complete diary is in memory. If the
/// timeline becomes paginated, this lookup must move to the DAO.
List<DiaryEntry> onThisDay(List<DiaryEntry> all, DateTime today) {
  final localToday = today.toLocal();
  final matches = all.where((entry) {
    final createdAt = entry.createdAt.toLocal();
    return createdAt.year < localToday.year &&
        createdAt.month == localToday.month &&
        createdAt.day == localToday.day;
  }).toList()..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  return matches;
}
