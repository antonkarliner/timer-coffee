import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vibration/vibration.dart';
import 'package:vibration/vibration_presets.dart';

/// Centralized haptic feedback service and user preference store.
///
/// Owns the app-wide haptic feedback toggle (`haptic_feedback_enabled`,
/// default `true`) and routes every tactile cue through a small semantic
/// vocabulary so platform checks and the opt-out live in one place.
///
/// Brew-alert vibration (`NotificationMode.vibrationOnly` in `BrewAlertPreference`)
/// is an explicit step-alert channel separate from subtle UI/ritual haptics,
/// so [brewAlertPreview] checks platform support directly rather than
/// gating on [isEnabled].
class AppHaptics {
  AppHaptics._();

  static final AppHaptics instance = AppHaptics._();

  static const String prefsKey = 'haptic_feedback_enabled';

  final ValueNotifier<bool> _notifier = ValueNotifier<bool>(true);

  /// Live enabled state of app-wide haptic feedback.
  ValueListenable<bool> get enabled => _notifier;

  /// Synchronous snapshot of whether haptic feedback is currently enabled.
  bool get isEnabled => _notifier.value;

  int _setCount = 0;

  /// Test hook to simulate iOS/Android support on desktop test hosts.
  @visibleForTesting
  bool? platformOverrideForTesting;

  bool get _isSupportedPlatform {
    final override = platformOverrideForTesting;
    if (override != null) return override;
    return !kIsWeb && (Platform.isIOS || Platform.isAndroid);
  }

  /// Synchronously applies the stored preference from an already-loaded
  /// [SharedPreferences] instance. Safe to call during startup.
  void loadFromPrefs(SharedPreferences prefs) {
    if (_setCount != 0) return;
    _notifier.value = prefs.getBool(prefsKey) ?? true;
  }

  /// Reads the stored preference into [enabled]. Safe to call more than once.
  Future<void> load() async {
    final setsBefore = _setCount;
    final prefs = await SharedPreferences.getInstance();
    // A toggle changed while this read was in flight wins over the stored one.
    if (_setCount != setsBefore) return;
    _notifier.value = prefs.getBool(prefsKey) ?? true;
  }

  /// Updates [enabled] and persists [value]. No-op when [value] is already
  /// current so re-selecting neither writes nor notifies.
  Future<void> setEnabled(bool value) async {
    if (_notifier.value == value) return;
    _setCount++;
    // Update synchronously before the first await so UI listeners and
    // subsequent haptic calls see the new state immediately.
    _notifier.value = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(prefsKey, value);
  }

  bool get _canFire => _notifier.value && _isSupportedPlatform;

  /// Crisp detent tick for discrete steps: slider notches, segmented switches,
  /// tabs, star increments, taste chips, manual step jumps, countdown ticks.
  static void tick() {
    if (!instance._canFire) return;
    unawaited(HapticFeedback.selectionClick());
  }

  /// Light tactile impact for binary switches, pausing, favoriting, waking an
  /// unrated slider, or a 5-star rating.
  static void tap() {
    if (!instance._canFire) return;
    unawaited(HapticFeedback.lightImpact());
  }

  /// Firm confirmation impact for ritual state changes: starting a brew,
  /// resuming, skipping to finish, or Pour step transitions.
  static void confirm() {
    if (!instance._canFire) return;
    unawaited(HapticFeedback.mediumImpact());
  }

  /// Heavy resonant beat for the end-of-brew accord peak / Pour last drop.
  static void thud() {
    if (!instance._canFire) return;
    unawaited(HapticFeedback.heavyImpact());
  }

  /// Plays the brew-alert vibration preview when choosing Vibration in
  /// Settings -> Brewing. Respects platform support independently of the UI
  /// haptics toggle because brew alerts are a separate alert channel.
  static void brewAlertPreview() {
    if (!instance._isSupportedPlatform) return;
    unawaited(Vibration.vibrate(preset: VibrationPreset.longAlarmBuzz));
  }

  /// Restores the initial state. Tests only.
  @visibleForTesting
  void resetForTesting() {
    _notifier.value = true;
    _setCount = 0;
    platformOverrideForTesting = null;
  }
}
