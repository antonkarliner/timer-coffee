import '../models/brew_step_model.dart';

/// Matches the maximum active schedule accepted by the Live Activity backend.
/// The app also carries a zero-duration preparation step in some recipes.
const maxRecipeDurationSeconds = 7 * 24 * 60 * 60;

/// Custom recipes store whole seconds. A preparation step can stay at zero.
bool hasTimedRecipeStep(Iterable<BrewStepModel> steps) =>
    steps.any((step) => step.time.inSeconds > 0);

void validateRecipeSchedule(Iterable<int> durations) {
  var total = 0;
  var stepCount = 0;
  var timedSteps = 0;
  for (final seconds in durations) {
    stepCount++;
    if (seconds > 0) timedSteps++;
    if (stepCount > 129 ||
        timedSteps > 128 ||
        seconds < 0 ||
        seconds > maxRecipeDurationSeconds - total) {
      throw const FormatException('Invalid recipe duration');
    }
    total += seconds;
  }
  if (timedSteps == 0) throw const FormatException('No timed recipe step');
}

void validateImportedRecipeSchedule(Map<String, dynamic> data) {
  final byLocale = <String, List<int>>{};
  for (final row in data['user_steps'] as List? ?? const []) {
    final seconds = int.tryParse(row['time'].toString());
    if (seconds == null) throw const FormatException('Invalid step duration');
    (byLocale[row['locale'] as String? ?? 'en'] ??= []).add(seconds);
  }
  if (byLocale.isEmpty) throw const FormatException('No recipe steps');
  for (final durations in byLocale.values) {
    validateRecipeSchedule(durations);
  }
  // The displayed total is independent of the actual timer schedule.
  final total = data['brew_time'];
  if (total is int && (total < 0 || total > maxRecipeDurationSeconds)) {
    throw const FormatException('Invalid recipe duration');
  }
}
