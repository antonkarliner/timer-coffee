import 'dart:async';
import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:provider/provider.dart';

import '../l10n/app_localizations.dart';
import '../providers/database_provider.dart';
import '../services/support_entry_point.dart';
import '../theme/design_tokens.dart';
import '../utils/country_names.dart';
import '../widgets/base_buttons.dart';
import '../widgets/stories/story_player.dart';
import 'album.dart';
import 'company.dart';
import 'edition.dart';
import 'diary.dart';
import 'earn.dart';
import 'print_studio.dart';
import 'scene_art.dart';

class CafeStory extends StatefulWidget {
  const CafeStory({
    super.key,
    required this.album,
    required this.finish,
    required this.close,
  });
  final Album album;
  final VoidCallback finish, close;

  @override
  State<CafeStory> createState() => _CafeStoryState();
}

class _CafeStoryState extends State<CafeStory> {
  AudioPlayer? audio;
  bool sound = false;
  int? guess;
  int index = 0;
  int turns = 0;
  List<String> places = [];
  bool global = false, started = false;
  double? litres;
  Diary get diary => widget.album.diary;
  @override
  void dispose() {
    unawaited(audio?.dispose());
    super.dispose();
  }

  Future<void> cue(String id) async {
    if (!sound) return;
    final player = audio ??= AudioPlayer();
    try {
      final effect = switch (id) {
        'pet' => 'purr',
        'gift' || 'ticket' => 'paper',
        'raised' => 'toast',
        _ => 'bell',
      };
      await player.setAsset('assets/recap26/$effect.wav');
      if (mounted && sound) await player.play();
    } catch (_) {
      /* Audio is optional. Do not interrupt a scene. */
    }
  }

  void company() {
    if (started) return;
    started = true;
    final locale = Localizations.localeOf(context);
    encounters(widget.album).then((codes) {
      if (mounted && widget.album.active) {
        setState(
          () => places = codes
              .where((iso) => localizedCountryName(iso, locale) != null)
              .toList(),
        );
      }
    });
    worldwide(context.read<DatabaseProvider?>()).then((value) {
      if (mounted) setState(() => litres = value);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final ids = [
      'street',
      'usual',
      if (diary.usual != null) 'ticket',
      'world',
      'critic',
      'pet',
      'toast',
      'raised',
      'lights',
      'note',
      'gift',
    ];
    return StoryPlayer(
      pauseLabel: l.wbPause,
      playLabel: l.wbPlay,
      onClose: widget.close,
      onFinished: widget.finish,
      accessory: IconButton(
        tooltip: l.settingsBrewAlertsSound,
        isSelected: sound,
        icon: Icon(sound ? Icons.volume_up : Icons.volume_off),
        onPressed: () {
          setState(() => sound = !sound);
          if (sound) {
            unawaited(cue('street'));
          } else {
            unawaited(audio?.stop());
          }
        },
      ),
      onSceneChanged: (id) {
        if (id == 'usual' || id == 'world') company();
        if (['ticket', 'pet', 'raised', 'lights', 'gift'].contains(id)) {
          unawaited(cue(id));
        }
      },
      scenes: [
        for (final id in ids)
          StoryScene(
            id: id,
            autoAdvance: false,
            duration: Duration(
              milliseconds: id == 'street' || id == 'lights' ? 2700 : 850,
            ),
            builder: (scene, progress) => page(scene, id, progress, l),
          ),
      ],
    );
  }

  Widget page(
    BuildContext scene,
    String id,
    Animation<double> progress,
    AppLocalizations l,
  ) {
    void go() => StoryPlayer.advance(scene);
    final a = widget.album, d = diary;
    final count = d.lights;
    String title = '', body = '', primary = l.next, art = id, caption = '';
    String? code;
    VoidCallback action = go;
    void spin(int direction) => setState(() {
      if (places.isEmpty || global) {
        turns += direction;
      } else {
        index += direction;
      }
    });
    Widget? extra;
    void secondary(String label, VoidCallback onTap, {IconData? icon}) {
      extra = AppTextButton(
        label: label,
        foregroundColor: brass,
        onPressed: onTap,
        icon: icon,
      );
    }

    switch (id) {
      case 'street':
        title = l.wbIntro;
        body = d.empty
            ? l.wbSeat
            : '${l.wbDoor}\n${d.shelf ? l.wbBags : l.wbDays} · $count';
        primary = l.wbDoorway;
      case 'usual':
        final order = d.usual;
        if (order == null) {
          art = d.shelf ? 'cupboard' : 'seat';
          title = d.shelf ? l.wbBags : l.wbSeat;
          body = d.empty
              ? d.sign
              : d.shelf
              ? '$count · ${l.roastersCatalogTitle} × ${d.roasters}'
              : '${l.wbBrew} × ${d.cups.length} · ${l.diaryMethods} × ${d.cups.map((c) => c.method).toSet().length}';
          if (d.shelf) caption = body;
        } else {
          title = l.wbUsual;
          final c = order.first;
          final instrument =
              edition[brewerCards[c.method]]?.instrument ?? c.method;
          body =
              '${a.labels[c.recipe] ?? instrument} · ${grams(c.dose)} g / ${grams(c.water)} g\n${l.wbGuess}';
          extra = Row(
            children: [
              for (final n in d.options())
                Expanded(
                  child: AppTextButton(
                    label: '$n',
                    foregroundColor: brass,
                    onPressed: () {
                      guess = n;
                      go();
                    },
                  ),
                ),
            ],
          );
          action = () {
            guess = null;
            go();
          };
        }
      case 'ticket':
        art = 'usual';
        final n = d.usual!.length;
        title = '$n ×';
        body =
            (guess == null
                ? ''
                : guess == n
                ? '✓  '
                : '$guess → $n\n') +
            (a.labels[d.usual!.first.recipe] ?? d.sign);
      case 'world':
        final personal = !global && places.isNotEmpty;
        if (personal) {
          code = places[index % places.length];
          caption = localizedCountryName(
            code,
            Localizations.localeOf(context),
          )!;
          title = l.wbCompany;
          final locale = Localizations.localeOf(context);
          body = l.wbPeer(
            {'ru', 'uk', 'pl', 'hr'}.contains(locale.languageCode)
                ? localizedCountryNameGenitive(code, locale) ?? caption
                : caption,
          );
        } else {
          caption = l.regionWorldwide;
          title = l.wbWorld;
          body = litres == null
              ? 'Timer.Coffee · 2026'
              : '${l.globalStats} · ${litres!.round()} L';
        }
        if (places.isNotEmpty) {
          extra = Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (personal && places.length > 1)
                IconButton(
                  icon: const Icon(Icons.chevron_left),
                  onPressed: () => setState(() => index--),
                ),
              Flexible(
                child: AppTextButton(
                  label: personal ? l.regionWorldwide : l.wbCompany,
                  foregroundColor: brass,
                  onPressed: () => setState(() => global = !global),
                ),
              ),
              if (personal && places.length > 1)
                IconButton(
                  icon: const Icon(Icons.chevron_right),
                  onPressed: () => setState(() => index++),
                ),
            ],
          );
        }
        primary = l.wbCritic;
      case 'critic':
        title = l.wbCritic;
        caption = l.wbReview;
        primary = l.wbPet;
      case 'pet':
        title = l.wbSix;
        body = '★★★★★  ✦';
        primary = l.wbEnter;
      case 'toast':
        title = l.wbToast;
        body = l.wbWorld;
        primary = l.wbRaise;
      case 'raised':
        title = l.wbTogether;
        primary = l.wbKeepLight;
        secondary(
          l.wbInvite,
          () => openStudio(context, d, invite: true),
          icon: Icons.mail_outline,
        );
      case 'lights':
        title = l.wbStars;
        body = d.empty
            ? l.wbSeat
            : d.shelf
            ? l.wbShelf
            : '${l.wbDays} · $count   ✦   ${l.wbBrew} · ${d.cups.length}';
        primary = l.wbNote;
        secondary(
          l.wbYear,
          () => openStudio(context, d),
          icon: Icons.ios_share,
        );
      case 'note':
        title = l.wbNote;
        caption = l.wbKitchen;
        body = a.supported ? l.wbThanks : l.wbSupport;
        if (!a.supported) {
          secondary(
            l.supportMilestoneGive,
            () => SupportEntryPoint.recap2026.open(context.router),
            icon: Icons.favorite_outline,
          );
        }
        primary = l.next;
      case 'gift':
        title = l.wbGift;
        body = 'Wild Brews   ✦   2026';
        primary = l.next;
    }
    return LayoutBuilder(
      builder: (context, bounds) {
        final width = (bounds.maxHeight * .54).clamp(170.0, 430.0);
        return SingleChildScrollView(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 510),
              child: Column(
                children: [
                  GestureDetector(
                    onHorizontalDragEnd: id == 'world'
                        ? (details) =>
                              spin((details.primaryVelocity ?? 0) < 0 ? 1 : -1)
                        : null,
                    onTap: id == 'world' ? () => spin(1) : go,
                    child: SizedBox(
                      width: width,
                      child: AnimatedBuilder(
                        animation: progress,
                        builder: (_, child) {
                          final t = Curves.easeOut.transform(progress.value);
                          return Transform.translate(
                            offset: Offset(0, 14 * (1 - t)),
                            child: Transform.scale(
                              scale: .96 + .04 * t,
                              child: SceneArt(
                                art,
                                sign: d.sign,
                                caption: caption,
                                country: code,
                                turns: turns,
                                stars: d.sky,
                                progress: t,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.lg,
                    ),
                    child: Column(
                      children: [
                        const SizedBox(height: AppSpacing.base),
                        Text(
                          title,
                          textAlign: TextAlign.center,
                          style: AppTextStyles.headline.copyWith(
                            fontFamily: 'serif',
                            fontStyle: FontStyle.italic,
                            color: brass,
                          ),
                        ),
                        if (body.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: AppSpacing.sm,
                            ),
                            child: Text(
                              body,
                              style: AppTextStyles.body.copyWith(color: cream),
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ?extra,
                        const SizedBox(height: AppSpacing.sm),
                        AppElevatedButton(
                          label: primary,
                          onPressed: action,
                          backgroundColor: brass,
                          foregroundColor: pine,
                        ),
                        const SizedBox(height: AppSpacing.base),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
