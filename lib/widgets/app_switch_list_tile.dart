import 'package:animated_toggle_switch/animated_toggle_switch.dart';
import 'package:flutter/material.dart';
import '../services/haptics_service.dart';
import '../theme/design_tokens.dart';

/// App-standard replacement for [SwitchListTile].
///
/// Uses [AnimatedToggleSwitch.dual] so the thumb and track sizes are
/// fully independent — no oval distortion, full color control per state.
/// Tapping anywhere on the tile toggles the value.
class AppSwitchListTile extends StatelessWidget {
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool enableHaptics;

  const AppSwitchListTile({
    super.key,
    required this.title,
    required this.value,
    this.subtitle,
    this.onChanged,
    this.enableHaptics = true,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return ListTile(
      // Tighter vertical rhythm — sheds ~4 dp vs the default ListTile height.
      visualDensity: const VisualDensity(vertical: -1),
      // Lock horizontal padding to the app baseline (16 dp).
      contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.base),
      title: Text(title, style: textTheme.bodyMedium),
      subtitle: subtitle != null
          ? Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: Text(
                subtitle!,
                style: textTheme.labelSmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                  height: 1.2,
                ),
              ),
            )
          : null,
      trailing: AppToggleSwitch(
        value: value,
        onChanged: onChanged,
        enableHaptics: enableHaptics,
      ),
      onTap: onChanged != null
          ? () {
              if (enableHaptics) AppHaptics.tap();
              onChanged!(!value);
            }
          : null,
    );
  }
}

/// The app's toggle, shared by [AppSwitchListTile] and the Settings switch
/// rows so both look and behave the same.
class AppToggleSwitch extends StatelessWidget {
  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool enableHaptics;

  const AppToggleSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.enableHaptics = true,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    const double trackHeight = 30;
    const indicatorSize = Size(22, 22);

    return AnimatedToggleSwitch<bool>.dual(
      current: value,
      first: false,
      second: true,
      height: trackHeight,
      spacing: 5,
      indicatorSize: indicatorSize,
      borderWidth: 1.5,
      // Horizontal gap between thumb and track edge; vertical kept tight.
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      styleBuilder: (v) => ToggleStyle(
        // Track: transparent + outline when off, primary filled when on
        backgroundColor: v ? colorScheme.primary : Colors.transparent,
        borderColor: v ? colorScheme.primary : colorScheme.outline,
        // Thumb: white when on, muted when off
        indicatorColor: v
            ? colorScheme.onPrimary
            : colorScheme.outlineVariant,
        borderRadius: BorderRadius.circular(trackHeight / 2),
        indicatorBorderRadius: BorderRadius.circular(indicatorSize.height / 2),
      ),
      onChanged: onChanged != null
          ? (v) {
              if (enableHaptics) AppHaptics.tap();
              onChanged!(v);
            }
          : null,
    );
  }
}
