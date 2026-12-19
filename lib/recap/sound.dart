import 'dart:async';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/widgets.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'diary.dart';
import 'edition.dart';

enum RecapCue {
  bell,
  ticket,
  globe,
  spin,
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
  stamp,
  rustle,
  shift,
  weigh,
  balance,
  press,
  valve,
  gate,
  flipPot,
  branch,
  lift,
  goodnight,
  singleCup,
  letter,
  grandPrix,
  podium,
  firstShift,
  airMail,
  postmark,
  delivery,
  slide,
  woodpecker,
  commute,
  firstCup,
  fineStream,
  frenchPress,
  moka,
  phin,
  owl,
  bike,
  honey,
  rain,
  afterRain,
  fold,
  crease,
  decant,
  triptych,
  cupSizes,
  spoon,
  curtains,
  cabinet,
  dip,
  lamplight,
  sunCrown,
  forest,
  binding,
  lineup,
  wings;

  String get asset {
    final clip = this == ticket ? 'paper' : name;
    return 'assets/recap26/$clip.wav';
  }

  static RecapCue wrapper(int year) => switch (year) {
    2024 => grandPrix,
    2025 => airMail,
    _ => tear,
  };

  static RecapCue forAward(Award card) =>
      card.singleShift ? singleCup : ability(card.no);

  /// Permanent print numbers, shared with the album and archive.
  static RecapCue ability(int no) => switch (no) {
    1 => dawn,
    2 => owl,
    3 => bell,
    4 || 145 || 146 || 147 => foil,
    141 => lift,
    5 => bike,
    6 => pour,
    7 => curtains,
    8 => shift,
    40 => weigh,
    42 => lineup,
    9 || 134 => toast,
    10 => commute,
    11 => woodpecker,
    12 || 112 || 148 => wings,
    13 => fineStream,
    14 => press,
    21 => valve,
    133 => gate,
    15 => frenchPress,
    16 => decant,
    17 => moka,
    18 => espresso,
    20 => fold,
    22 || 49 || 149 => rustle,
    151 => branch,
    24 => phin,
    25 => regular,
    41 => triptych,
    43 => cupSizes,
    46 => balance,
    109 => purr,
    110 => goodnight,
    140 => lights,
    111 => firstCup,
    113 => podium,
    114 => postmark,
    121 => lamplight,
    122 => sunCrown,
    123 => forest,
    126 => binding,
    136 => crease,
    137 => honey,
    138 => flipPot,
    139 => rain,
    143 => afterRain,
    144 => dip,
    150 => spoon,
    152 => cabinet,
    153 => firstShift,
    154 => stamp,
    _ => edition[no]?.method != null ? pour : turn,
  };
}

/// One opt-in channel per recap route. An interrupted cue is never replayed.
class RecapSound extends ChangeNotifier with WidgetsBindingObserver {
  RecapSound({
    required SharedPreferences prefs,
    AudioPlayer Function()? player,
    Future<AudioSession> Function()? session,
  }) : _prefs = prefs,
       _enabled = prefs.getBool(_soundKey) ?? false,
       _createPlayer =
           player ?? (() => AudioPlayer(handleInterruptions: false)),
       _session = session ?? (() => AudioSession.instance) {
    final binding = WidgetsBinding.instance;
    binding.addObserver(this);
    _foreground =
        binding.lifecycleState == null ||
        binding.lifecycleState == AppLifecycleState.resumed;
  }

  static const _soundKey = 'wildBrews.soundEnabled';
  final SharedPreferences _prefs;
  final AudioPlayer Function() _createPlayer;
  final Future<AudioSession> Function() _session;
  AudioPlayer? _player;
  StreamSubscription<AudioInterruptionEvent>? _interruptions;
  StreamSubscription<void>? _unplug;
  bool _enabled, _disposed = false, _interrupted = false;
  late bool _foreground;
  int _revision = 0;
  Future<void> _pending = Future.value();

  bool get enabled => _enabled;
  bool get _audible => enabled && !_disposed && _foreground && !_interrupted;

  void toggle() {
    if (_disposed) return;
    _enabled = !_enabled;
    unawaited(_savePreference(_enabled));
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

  Future<void> _savePreference(bool enabled) async {
    try {
      await _prefs.setBool(_soundKey, enabled);
    } catch (error) {
      debugPrint('Could not save Wild Brews sound preference ($error)');
    }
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
