import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/app_localizations.dart';
import 'sound.dart';

/// The café and album share the same opt-in for this visit.
class RecapSoundButton extends StatelessWidget {
  const RecapSoundButton({super.key});

  @override
  Widget build(BuildContext context) {
    final sound = context.watch<RecapSound?>();
    if (sound == null) return const SizedBox.shrink();
    final l = AppLocalizations.of(context)!;
    return IconButton(
      tooltip: sound.enabled ? l.wbSoundOff : l.wbSoundOn,
      isSelected: sound.enabled,
      icon: Icon(sound.enabled ? Icons.volume_up : Icons.volume_off),
      onPressed: sound.toggle,
    );
  }
}
