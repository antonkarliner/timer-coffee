# A player for short, illustrated stories

Build a list from a single snapshot of the reader’s data before opening the player. Keep one widget per scene and a short list that decides their order. A scene can disappear if the information it needs is missing. Give every scene a stable ID. A new deck, for example a different year, gets a new player key.

```dart
StoryPlayer(
  key: ValueKey(year),
  pauseLabel: pauseLabel,
  playLabel: playLabel,
  onClose: close,
  onFinished: finish,
  paused: sharing,
  scenes: [
    StoryScene(
      id: 'welcome',
      duration: const Duration(seconds: 5),
      builder: (context, progress) => FadeTransition(
        opacity: progress.drive(CurveTween(curve: const Interval(0, .35))),
        child: welcome,
      ),
    ),
    if (hasBeans)
      StoryScene(
        id: 'beans',
        duration: const Duration(seconds: 7),
        builder: (context, progress) => buildBeans(context, progress),
      ),
    StoryScene(
      id: 'postcard',
      duration: const Duration(seconds: 3),
      autoAdvance: false,
      builder: (context, progress) => postcard,
    ),
  ],
)
```

Supply localized labels and a bounded Material parent such as the body of a Scaffold. Both exit callbacks should leave the player. Use the optional scene callback for presentation events. Keep consent checks, analytics, share sheets, navigation and donation actions in the feature that assembles the deck.

The clock runs from zero to one. Use intervals for staggered motion, or pass the animation to a CustomPainter as its repaint argument. With reduced motion or accessible navigation, the player shows completed frames and waits for manual navigation. Make that frame useful on its own. A pause, a held pointer, a covered route or an inactive app freezes the clock. The toolbar remains reachable independently of each scene’s gestures.

The 2024 and 2025 recaps retain their historical implementation. The player has no dependency on either year, a database or any store SDK.
