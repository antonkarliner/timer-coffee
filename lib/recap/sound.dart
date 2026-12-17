import 'dart:async';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/widgets.dart';
import 'package:just_audio/just_audio.dart';

import 'edition.dart';

enum RecapCue {
  bell,
  ticket,
  purr,
  toast,
  lights,
  gift,
  tear,
  turn,
  pin,
  gold,
  foil,
  pour,
  dawn,
  espresso,
  regular,
  grind,
  stamp,
  rustle,
  tick,
  wings;

  String get asset {
    final clip = this == ticket ? 'paper' : name;
    return 'assets/recap26/$clip.wav';
  }

  /// Permanent print numbers, shared with the album and archive.
  static RecapCue ability(int no) => switch (no) {
    1 => dawn,
    7 || 12 || 112 || 137 || 148 => wings,
    2 || 4 || 122 || 141 || 145 || 146 || 147 => foil,
    3 || 111 => bell,
    5 || 114 || 154 => stamp,
    6 || 153 => pour,
    25 => regular,
    8 || 10 || 11 || 24 || 40 || 42 => tick,
    9 || 41 || 134 || 150 => toast,
    14 || 21 || 133 => pin,
    17 || 46 => grind,
    18 => espresso,
    20 || 136 => ticket,
    22 || 43 || 49 || 123 || 149 || 151 || 152 => rustle,
    109 => purr,
    113 => gold,
    110 || 121 || 140 => lights,
    126 || 138 => turn,
    _ => edition[no]?.method != null ? pour : turn,
  };
}

/// One opt-in channel per recap route. An interrupted cue is never replayed.
class RecapSound extends ChangeNotifier with WidgetsBindingObserver {
  RecapSound({
    AudioPlayer Function()? player,
    Future<AudioSession> Function()? session,
  }) : _createPlayer =
           player ?? (() => AudioPlayer(handleInterruptions: false)),
       _session = session ?? (() => AudioSession.instance) {
    final binding = WidgetsBinding.instance;
    binding.addObserver(this);
    _foreground =
        binding.lifecycleState == null ||
        binding.lifecycleState == AppLifecycleState.resumed;
  }

  final AudioPlayer Function() _createPlayer;
  final Future<AudioSession> Function() _session;
  AudioPlayer? _player;
  StreamSubscription<AudioInterruptionEvent>? _interruptions;
  StreamSubscription<void>? _unplug;
  bool _enabled = false, _disposed = false, _interrupted = false;
  late bool _foreground;
  int _revision = 0;
  Future<void> _pending = Future.value();

  bool get enabled => _enabled;
  bool get _audible => enabled && !_disposed && _foreground && !_interrupted;

  void toggle() {
    if (_disposed) return;
    _enabled = !_enabled;
    if (enabled) {
      // A permanent focus loss may never emit an end event. A deliberate
      // opt-in can request audio focus again, but an app resume cannot.
      _interrupted = false;
      play(RecapCue.bell);
    } else {
      stop();
    }
    notifyListeners();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground) stop();
  }

  // Serialise asset changes, never the duration of a sound. In just_audio
  // loading a source while playing can immediately start the new source.
  void play(RecapCue cue) {
    if (!_audible) return;
    final revision = ++_revision;
    _pending = _pending
        .then((_) async {
          if (revision != _revision) return;
          if (_interruptions == null) {
            final session = await _session();
            if (revision != _revision) return;
            _interruptions = session.interruptionEventStream.listen((event) {
              _interrupted = event.begin;
              if (_interrupted) stop();
            });
            _unplug = session.becomingNoisyEventStream.listen((_) => stop());
          }
          final player = _player ??= _createPlayer();
          await player.pause();
          if (revision != _revision) return;
          await player.setAsset(cue.asset);
          if (revision != _revision || !_audible) return;
          unawaited(player.play().catchError(_audioError));
        })
        .catchError(_audioError);
  }

  void stop() {
    if (_disposed) return;
    ++_revision;
    unawaited(_player?.pause().catchError(_audioError));
  }

  // Playback is optional, including on browsers that deny audio activation.
  static void _audioError(Object error) {
    debugPrint('Wild Brews audio unavailable ($error)');
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    ++_revision;
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_interruptions?.cancel());
    unawaited(_unplug?.cancel());
    unawaited(_player?.dispose().catchError(_audioError));
    super.dispose();
  }
}
