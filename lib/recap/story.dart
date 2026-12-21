import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show NumberFormat;
import 'package:provider/provider.dart';

import '../l10n/app_localizations.dart';
import '../services/analytics_service.dart';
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
import 'sound.dart';
import 'sound_button.dart';
import 'window_toast.dart';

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
  bool paused = false;
  int? guess;
  int index = 0;
  int turns = 0;
  List<String> places = [];
  EncounterResult? matches;
  bool global = false, started = false;
  bool spun = false;
  double dragOrigin = 0;
  double? litres;
  Diary get diary => widget.album.diary;

  @override
  void initState() {
    super.initState();
    WildBrewsEvent.storyStarted.track();
  }

  void company() {
    if (started) return;
    started = true;
    final album = widget.album;
    encounters(album).then((result) {
      if (!mounted || widget.album != album || !album.active) return;
      final locale = Localizations.localeOf(context);
      setState(() {
        matches = result;
        places = result.countries
            .where((iso) => localizedCountryName(iso, locale) != null)
            .toList();
        if (spun && places.isEmpty) global = true;
      });
    });
    worldwide(context.read<DatabaseProvider?>()).then((value) {
      if (mounted) setState(() => litres = value);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final sound = context.read<RecapSound?>();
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
      onFinished: () {
        WildBrewsEvent.storyFinished.track();
        widget.finish();
      },
      accessory: const RecapSoundButton(labelWhenMuted: true),
      onPausedChanged: (value) {
        paused = value;
        if (paused) sound?.stop();
      },
      onSceneChanged: (id) {
        if (id == 'usual') guess = null;
        if (id == 'usual' || id == 'world') company();
        if (paused) return;
        final cue = switch (id) {
          'usual' when diary.usual != null => RecapCue.pour,
          'ticket' => RecapCue.ticket,
          'world' => RecapCue.globe,
          'pet' => RecapCue.purr,
          'lights' => RecapCue.lights,
          'gift' => RecapCue.gift,
          _ => null,
        };
        if (cue != null) sound?.play(cue);
      },
      scenes: [
        for (final id in ids)
          StoryScene(
            id: id,
            autoAdvance: false,
            duration: Duration(
              milliseconds: switch (id) {
                'street' || 'lights' => 2700,
                'usual' when diary.usual != null => 2400,
                'raised' => 1450,
                'note' => 1350,
                _ => 850,
              },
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
    String title = '', body = '', art = id, caption = '';
    String? code, lead, primary = l.next;
    String recipeName(Cup cup) {
      final label = a.labels[cup.recipe]?.trim();
      if (label != null && label.isNotEmpty) return label;
      return edition[brewerCards[cup.method]]?.instrument ?? cup.method;
    }

    void spin(int direction, {bool? worldwide}) {
      if (!paused) context.read<RecapSound?>()?.play(RecapCue.spin);
      setState(() {
        if (worldwide != null) {
          global = worldwide;
        } else if (!spun) {
          spun = true;
          // A quick spin should still reveal the first match. An explicit
          // choice of worldwide totals stays put when matches arrive.
          global = matches != null && places.isEmpty;
        } else if (global || places.isEmpty) {
          turns += direction;
        } else if (places.length == 1) {
          global = true;
        } else {
          index += direction;
        }
      });
    }

    String? globeNote;
    VoidCallback action = go;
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
          body = recipeName(order.first);
          primary = null;
          extra = _UsualChoices(
            cup: order.first,
            options: d.options(),
            select: (n) {
              guess = n;
              go();
            },
          );
        }
      case 'ticket':
        final order = d.usual!;
        final answer = l.wbUsualResult(recipeName(order.first), order.length);
        // Keep the count in the headline, including its localized ending.
        final split = answer.lastIndexOf('\n');
        if (split >= 0) lead = answer.substring(0, split);
        title = answer.substring(split + 1);
        if (guess case final picked?) {
          body = picked == order.length ? l.wbGotIt : l.wbGuessed(picked);
        }
      case 'world':
        if (!spun) {
          caption = l.regionWorldwide;
          title = places.isEmpty ? l.wbWorld : l.wbCompany;
          body = places.isEmpty ? l.wbSpinHint : l.wbGlobeHint;
          primary = l.wbSpin;
          action = () => spin(1);
          break;
        }
        final result = matches;
        if (result == null && !global) {
          caption = l.regionWorldwide;
          title = l.wbGlobeChecking;
          primary = l.wbSeeWorld;
          action = () => spin(1, worldwide: true);
          break;
        }
        final sample = result?.sample;
        if (sample != null &&
            (!global || (places.isEmpty && sample.failed > 0))) {
          globeNote = l.wbGlobeSample(sample.checked, sample.eligible);
          if (sample.failed > 0) globeNote += '\n${l.wbGlobePartial}';
        } else if (result?.unavailable == true) {
          globeNote = l.wbGlobeUnavailable;
        } else if (!global) {
          globeNote = l.wbGlobeYear;
        }
        if (!global && places.isNotEmpty) {
          code = places[index % places.length];
          caption = localizedCountryName(
            code,
            Localizations.localeOf(context),
          )!;
          title = l.wbCompany;
          // Translations that need a case inflection use the place as a
          // standalone label.
          body = l.wbPeer(caption);
          if (places.length > 1) {
            final nav = MaterialLocalizations.of(context);
            extra = Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  tooltip: nav.previousPageTooltip,
                  icon: const Icon(Icons.chevron_left, color: brass),
                  onPressed: () => spin(-1),
                ),
                Flexible(
                  child: Text(
                    '${index % places.length + 1} / ${places.length}',
                    style: AppTextStyles.itemTitle.copyWith(color: cream),
                  ),
                ),
                IconButton(
                  tooltip: nav.nextPageTooltip,
                  icon: const Icon(Icons.chevron_right, color: brass),
                  onPressed: () => spin(1),
                ),
              ],
            );
          }
          primary = l.wbSeeWorld;
          action = () => spin(1, worldwide: true);
        } else {
          caption = l.regionWorldwide;
          title = l.wbCoffeeBreak;
          final year = NumberFormat('0', l.localeName).format(2026);
          body = l.wbReach(year, knownBrewingRegions2026);
          if (litres != null) {
            body += ' ${l.wbWater(litres!.round())}';
          }
          if (result == null) globeNote = l.wbGlobeChecking;
          if (places.isNotEmpty) {
            secondary(
              l.wbMyGlobe,
              () => spin(-1, worldwide: false),
              icon: Icons.public,
            );
          }
          primary = l.wbCritic;
        }
      case 'critic':
        title = l.wbCritic;
        body = l.wbFigStory;
        caption = l.wbReview;
        primary = l.wbPet;
      case 'pet':
        title = l.wbSix;
        body = '★★★★★★';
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
            ? '${l.wbShelf}\n${l.wbBags} · $count'
            : '${l.wbStarDays}\n${l.wbDays} · $count   ✦   ${l.wbBrew} · ${d.cups.length}';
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
        extra = AppElevatedButton(
          label: l.supportMilestoneGive,
          onPressed: () => SupportEntryPoint.recap2026.open(context.router),
          icon: Icons.favorite_outline,
          backgroundColor: brass,
          foregroundColor: pine,
        );
        primary = l.next;
      case 'gift':
        title = l.wbGift;
        body = 'Wild Brews   ✦   2026';
        primary = l.next;
    }
    return LayoutBuilder(
      builder: (context, bounds) {
        // Leave the actions in view on short phones. The page can still
        // scroll for larger type or unusually long recipe names.
        final controls = switch (id) {
          'usual' when primary == null => 276.0,
          // Keep the globe the same size throughout a turn, including
          // when the sample count or a network warning appears.
          'world' => 312.0,
          'lights' => 288.0,
          'critic' || 'ticket' => 244.0,
          _ => 0.0,
        };
        final maxArt = ((bounds.maxHeight - controls) * SceneArt.aspectRatio)
            .clamp(170.0, 430.0);
        final width = (bounds.maxHeight * (id == 'note' ? .46 : .54)).clamp(
          170.0,
          maxArt,
        );
        final compactNote = id == 'note' && bounds.maxHeight < 640;
        return SingleChildScrollView(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 510),
              child: Column(
                children: [
                  GestureDetector(
                    onHorizontalDragDown: id == 'world'
                        ? (details) => dragOrigin = details.globalPosition.dx
                        : null,
                    onHorizontalDragEnd: id == 'world'
                        ? (details) {
                            final left = details.globalPosition.dx < dragOrigin;
                            final rtl =
                                Directionality.of(context) == TextDirection.rtl;
                            spin(left == rtl ? -1 : 1);
                          }
                        : null,
                    onTap: id == 'world' ? () => spin(1) : go,
                    child: SizedBox(
                      width: compactNote
                          ? (width - AppSpacing.lg).clamp(170.0, 430.0)
                          : width,
                      child: id == 'toast' || id == 'raised'
                          ? WindowToast(
                              progress: progress,
                              raised: id == 'raised',
                              onClink: () {
                                if (!paused) {
                                  context.read<RecapSound?>()?.play(
                                    RecapCue.toast,
                                  );
                                }
                              },
                            )
                          : AnimatedBuilder(
                              animation: progress,
                              builder: (_, child) {
                                final t = Curves.easeOut.transform(
                                  progress.value,
                                );
                                return Transform.translate(
                                  offset: Offset(0, 14 * (1 - t)),
                                  child: Transform.scale(
                                    scale: .96 + .04 * t,
                                    child: SceneArt(
                                      art,
                                      sign: d.sign,
                                      caption: caption,
                                      country: code,
                                      turns: spun ? turns : -1,
                                      stars: d.sky,
                                      progress: art == 'usual' || art == 'note'
                                          ? progress.value
                                          : t,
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
                        SizedBox(
                          height: compactNote ? AppSpacing.xs : AppSpacing.base,
                        ),
                        if (lead != null)
                          Padding(
                            padding: const EdgeInsets.only(
                              bottom: AppSpacing.xs,
                            ),
                            child: Text(
                              lead,
                              style: AppTextStyles.body.copyWith(color: cream),
                              textAlign: TextAlign.center,
                            ),
                          ),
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
                        if (globeNote != null)
                          Text(
                            globeNote,
                            textAlign: TextAlign.center,
                            style: AppTextStyles.caption.copyWith(color: cream),
                          ),
                        ?extra,
                        if (primary != null) ...[
                          const SizedBox(height: AppSpacing.sm),
                          if (id == 'note')
                            AppTextButton(
                              label: primary,
                              onPressed: go,
                              foregroundColor: cream,
                            )
                          else
                            AppElevatedButton(
                              label: primary,
                              onPressed: action,
                              icon: id == 'world' && (!spun || !global)
                                  ? Icons.public
                                  : null,
                              backgroundColor: brass,
                              foregroundColor: pine,
                            ),
                        ],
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

class _UsualChoices extends StatelessWidget {
  const _UsualChoices({
    required this.cup,
    required this.options,
    required this.select,
  });

  final Cup cup;
  final List<int> options;
  final ValueChanged<int> select;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final numbers = NumberFormat.decimalPattern(l.localeName);
    final unit = l.unitGramsShort;
    String weight(double amount) => '${grams(amount)}\u00a0$unit';
    return Column(
      children: [
        Text(
          '${weight(cup.dose)}\u00a0/\u00a0${weight(cup.water)}',
          textAlign: TextAlign.center,
          style: AppTextStyles.itemTitle.copyWith(color: brass),
        ),
        const SizedBox(height: AppSpacing.base),
        Text(
          l.wbGuess,
          textAlign: TextAlign.center,
          style: AppTextStyles.body.copyWith(color: cream),
        ),
        const SizedBox(height: AppSpacing.sm),
        LayoutBuilder(
          builder: (context, bounds) {
            final digit = MediaQuery.textScalerOf(
              context,
            ).scale(AppButton.label.fontSize!);
            final width = (bounds.maxWidth - 2 * AppSpacing.sm) / 3;
            final stacked = options.any(
              (n) =>
                  numbers.format(n).length * digit + 2 * AppSpacing.sm > width,
            );
            return Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                for (final n in options)
                  SizedBox(
                    width: stacked ? bounds.maxWidth : width,
                    child: AppElevatedButton(
                      label: numbers.format(n),
                      onPressed: () => select(n),
                      foregroundColor: pine,
                      backgroundColor: brass,
                      padding: const EdgeInsets.all(AppSpacing.sm),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}
