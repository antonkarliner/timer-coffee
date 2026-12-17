import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/app_localizations.dart';
import '../theme/design_tokens.dart';
import '../widgets/base_buttons.dart';
import 'scene_art.dart';
import 'sound.dart';

/// The café and album share the same opt-in for this visit.
class RecapSoundButton extends StatelessWidget {
  const RecapSoundButton({super.key, this.labelWhenMuted = false});
  final bool labelWhenMuted;

  @override
  Widget build(BuildContext context) {
    final sound = context.watch<RecapSound?>();
    if (sound == null) return const SizedBox.shrink();
    final l = AppLocalizations.of(context)!;
    if (!sound.enabled && labelWhenMuted) {
      return Tooltip(
        message: l.wbSoundOn,
        excludeFromSemantics: true,
        child: AppElevatedButton(
          label: l.wbSoundOn,
          icon: Icons.volume_up_rounded,
          onPressed: sound.toggle,
          isFullWidth: false,
          backgroundColor: brass,
          foregroundColor: pine,
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sm,
            vertical: AppSpacing.xs,
          ),
          height: AppButton.heightSmall,
        ),
      );
    }
    return IconButton.filledTonal(
      color: sound.enabled ? brass : cream,
      style: IconButton.styleFrom(
        backgroundColor: sound.enabled ? pine : cream.withValues(alpha: .12),
      ),
      tooltip: sound.enabled ? l.wbSoundOff : l.wbSoundOn,
      isSelected: sound.enabled,
      icon: Icon(sound.enabled ? Icons.volume_up : Icons.volume_off),
      onPressed: sound.toggle,
    );
  }
}
