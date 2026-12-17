import 'package:flutter/material.dart';

import '../../theme/design_tokens.dart';

/// Transport stays outside the scene so buttons, sliders and scrollable
/// content can consume their own gestures. Only the progress row ticks.
class StoryToolbar extends StatelessWidget {
  const StoryToolbar({
    super.key,
    required this.index,
    required this.count,
    required this.progress,
    required this.pauseLabel,
    required this.playLabel,
    required this.paused,
    required this.onToggle,
    required this.onPrevious,
    required this.onNext,
    required this.onClose,
    this.accessory,
  });

  final int index;
  final int count;
  final Animation<double> progress;
  final String pauseLabel;
  final String playLabel;
  final bool paused;
  final VoidCallback? onToggle;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback onClose;
  final Widget? accessory;

  @override
  Widget build(BuildContext context) {
    final loc = MaterialLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
      child: Column(
        children: [
          const SizedBox(height: AppSpacing.sm),
          Semantics(
            liveRegion: true,
            label: loc.tabLabel(tabIndex: index + 1, tabCount: count),
            child: ExcludeSemantics(
              child: Row(
                children: [
                  for (int i = 0; i < count; i++)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.xs / 2,
                        ),
                        child: i == index
                            ? AnimatedBuilder(
                                animation: progress,
                                builder: (context, _) =>
                                    LinearProgressIndicator(
                                      value: progress.value,
                                    ),
                              )
                            : LinearProgressIndicator(value: i < index ? 1 : 0),
                      ),
                    ),
                ],
              ),
            ),
          ),
          Row(
            children: [
              IconButton(
                tooltip: loc.previousPageTooltip,
                icon: const Icon(Icons.chevron_left),
                onPressed: onPrevious,
              ),
              if (onToggle != null)
                IconButton(
                  tooltip: paused ? playLabel : pauseLabel,
                  icon: Icon(paused ? Icons.play_arrow : Icons.pause),
                  onPressed: onToggle,
                ),
              IconButton(
                tooltip: loc.nextPageTooltip,
                icon: const Icon(Icons.chevron_right),
                onPressed: onNext,
              ),
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: accessory,
                ),
              ),
              IconButton(
                tooltip: loc.closeButtonTooltip,
                icon: const Icon(Icons.close),
                onPressed: onClose,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
