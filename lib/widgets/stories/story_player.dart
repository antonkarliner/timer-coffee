import 'package:flutter/material.dart';

import 'story_toolbar.dart';

/// One scene owns its artwork. Use [Interval]s on the supplied 0..1 clock for
/// staggered reveals. The final frame must be readable without motion.
class StoryScene {
  StoryScene({
    required this.id,
    required this.duration,
    required this.builder,
    this.autoAdvance = true,
  }) : assert(duration > Duration.zero);

  final String id;
  final Duration duration;
  final Widget Function(BuildContext context, Animation<double> progress)
  builder;

  /// Use false for an interactive scene or a final invitation.
  final bool autoAdvance;
}

/// Pass a ready list of scenes. Fetch data and decide what to omit before
/// mounting the player. A new story starts with a new widget key.
///
/// The owner supplies localized transport labels and decides how to exit.
/// Set [paused] during external actions such as sharing a card.
class StoryPlayer extends StatefulWidget {
  StoryPlayer({
    super.key,
    required List<StoryScene> scenes,
    required this.pauseLabel,
    required this.playLabel,
    required this.onClose,
    required this.onFinished,
    this.onSceneChanged,
    this.onPausedChanged,
    this.accessory,
    this.paused = false,
  }) : scenes = List.unmodifiable(scenes) {
    if (scenes.isEmpty ||
        scenes.map((s) => s.id).toSet().length != scenes.length) {
      throw ArgumentError('Provide at least one scene with unique scene IDs.');
    }
  }

  final List<StoryScene> scenes;
  final String pauseLabel;
  final String playLabel;
  final VoidCallback onClose;
  final VoidCallback onFinished;
  final ValueChanged<String>? onSceneChanged;

  /// Reports explicit pauses and when another route covers the story.
  final ValueChanged<bool>? onPausedChanged;
  final Widget? accessory;

  /// Follow the same ordering as the toolbar and the right-hand tap zone.
  static void advance(BuildContext scene) {
    scene.findAncestorStateOfType<_StoryPlayerState>()?._step(1);
  }

  final bool paused;

  @override
  State<StoryPlayer> createState() => _StoryPlayerState();
}

class _StoryPlayerState extends State<StoryPlayer>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _clock;
  int _index = 0;
  bool _userPaused = false;
  final _pointers = <int>{};
  bool _visible = true;
  bool _foreground = true;
  bool _manual = false;
  bool _finished = false;

  StoryScene get _scene => widget.scenes[_index];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    _foreground = state == null || state == AppLifecycleState.resumed;
    _clock = AnimationController(vsync: this, duration: _scene.duration)
      ..addStatusListener(_onStatus);
    _announceScene();
  }

  void _announceScene() {
    final id = _scene.id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_finished && _scene.id == id) {
        widget.onSceneChanged?.call(id);
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _manual =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.accessibleNavigationOf(context);
    final wasVisible = _visible;
    _visible =
        TickerMode.valuesOf(context).enabled &&
        (ModalRoute.isCurrentOf(context) ?? true);
    if (wasVisible != _visible && !_userPaused) {
      widget.onPausedChanged?.call(!_visible);
    }
    _syncClock();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _syncClock();
  }

  @override
  void didUpdateWidget(StoryPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    final before = oldWidget.scenes[_index];
    final current = widget.scenes.indexWhere((s) => s.id == before.id);
    _index = current < 0 ? 0 : current;
    if (current < 0 || before.duration != _scene.duration) {
      _clock.stop();
      _clock.duration = _scene.duration;
      if (current < 0) {
        _clock.reset();
        _announceScene();
      }
    }
    _syncClock();
  }

  void _syncClock() {
    if (_finished ||
        !_visible ||
        !_foreground ||
        _userPaused ||
        _pointers.isNotEmpty ||
        _manual ||
        widget.paused) {
      _clock.stop();
    } else if (!_clock.isAnimating && !_clock.isCompleted) {
      _clock.forward();
    }
  }

  void _onStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    if (_scene.autoAdvance) {
      _step(1);
    } else {
      // The final frame remains interactive. There is no timer left to pause.
      setState(() {});
    }
  }

  void _step(int delta) {
    if (_finished) return;
    final next = _index + delta;
    if (next == widget.scenes.length) {
      _exit(widget.onFinished);
      return;
    }
    setState(() {
      _index = next < 0 ? 0 : next;
      _clock.duration = _scene.duration;
      _clock.reset();
    });
    if (next >= 0) _announceScene();
    _syncClock();
  }

  void _exit(VoidCallback callback) {
    if (_finished) return;
    _finished = true;
    _clock.stop();
    callback();
  }

  void _release(PointerEvent event) {
    _pointers.remove(event.pointer);
    _syncClock();
  }

  @override
  Widget build(BuildContext context) {
    final progress = _manual
        ? const AlwaysStoppedAnimation<double>(1)
        : _clock.view;
    return SafeArea(
      child: Column(
        children: [
          StoryToolbar(
            accessory: widget.accessory,
            index: _index,
            count: widget.scenes.length,
            progress: progress,
            pauseLabel: widget.pauseLabel,
            playLabel: widget.playLabel,
            paused: _userPaused,
            onToggle:
                _manual ||
                    widget.paused ||
                    _clock.isCompleted ||
                    (!_scene.autoAdvance && !_userPaused)
                ? null
                : () {
                    setState(() => _userPaused = !_userPaused);
                    widget.onPausedChanged?.call(_userPaused);
                    _syncClock();
                  },
            onPrevious: () => _step(-1),
            onNext: () => _step(1),
            onClose: () => _exit(widget.onClose),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, bounds) {
                final rtl = Directionality.of(context) == TextDirection.rtl;
                return Listener(
                  onPointerDown: (event) {
                    _pointers.add(event.pointer);
                    _syncClock();
                  },
                  onPointerUp: _release,
                  onPointerCancel: _release,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    excludeFromSemantics: true,
                    onTapUp: (tap) {
                      final left = tap.localPosition.dx < bounds.maxWidth / 2;
                      _step(left == rtl ? 1 : -1);
                    },
                    // A hold consumes the gesture, so release cannot skip a scene.
                    onLongPress: () {},
                    child: Builder(
                      key: ValueKey(_scene.id),
                      builder: (context) => _scene.builder(context, progress),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _clock.dispose();
    super.dispose();
  }
}
