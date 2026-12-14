import 'package:shared_preferences/shared_preferences.dart';

import 'supporter_status_service.dart';

/// Install-local Finish preferences. A self-declaration silences the ask
/// without ever manufacturing a purchase or an entitlement.
class FinishSupportPrompt {
  FinishSupportPrompt(this._prefs, {DateTime Function() now = DateTime.now})
    : _now = now;

  final SharedPreferences _prefs;
  final DateTime Function() _now;

  static const triggerId = 'milestone_10';
  static const _shownAt = 'support_milestone_10_shown_at';
  static const _dismissedUntil = 'support_dismissed_until';
  static const _selfDeclared = 'support_self_declared';

  bool get alreadyShown => _prefs.containsKey(_shownAt);

  bool get suppressed {
    final now = _now().millisecondsSinceEpoch;
    final shownAt = _prefs.getInt(_shownAt);
    return SupporterStatusService(prefs: _prefs).hasSupported ||
        _prefs.getBool(_selfDeclared) == true ||
        (_prefs.getInt(_dismissedUntil) ?? 0) > now ||
        (shownAt != null &&
            now - shownAt < const Duration(days: 21).inMilliseconds);
  }

  Future<void> markShown() =>
      _prefs.setInt(_shownAt, _now().millisecondsSinceEpoch);

  Future<void> dismiss({required bool alreadySupports}) => alreadySupports
      ? _prefs.setBool(_selfDeclared, true)
      : _prefs.setInt(
          _dismissedUntil,
          _now().add(const Duration(days: 90)).millisecondsSinceEpoch,
        );
}
