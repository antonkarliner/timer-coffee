import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/app_localizations.dart';
import '../theme/design_tokens.dart';
import '../widgets/base_buttons.dart';
import 'ability.dart';
import 'album.dart';
import 'diary.dart';
import 'pack.dart';
import 'print_face.dart';
import 'print_studio.dart';
import 'scene_art.dart';
import 'sound.dart';
import 'sound_button.dart';

class Collection extends StatefulWidget {
  const Collection(
    this.album, {
    super.key,
    required this.onEnd,
    required this.onPicks,
    required this.onReserve,
    required this.onReplay,
    required this.onClose,
    this.pack = false,
  });
  final Album album;
  final VoidCallback onEnd, onReserve, onReplay, onClose;
  final Future<void> Function() onPicks;
  final bool pack;
  @override
  State<Collection> createState() => _CollectionState();
}

class _CollectionState extends State<Collection> {
  Album get a => widget.album;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: () => a.sync(refresh: true));
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  late bool pack = widget.pack;
  late int? current = pack ? 0 : null;
  bool back = false, pinned = false;
  int year = 2026;
  Future<void> openArchive(int selected) async {
    await a.collect(year: selected);
    if (!mounted || !a.active || year != selected || pinned) return;
    // Opening the wrapper already played the tear.
    showCard(0);
  }

  void showCard(int i) => setState(() {
    current = i;
    back = false;
  });
  void grid() => setState(() {
    pack = false;
    current = null;
    back = false;
  });
  Future<void> picks() async {
    context.read<RecapSound?>()?.play(RecapCue.wings);
    await widget.onPicks();
    if (!mounted || !a.cards.containsKey(112)) return;
    setState(() {
      pack = false;
      year = 2026;
      pinned = false;
      back = false;
      current = sorted().indexWhere((c) => c.no == 112);
    });
  }

  List<Award> sorted() =>
      a.cards.values
          .where((c) => pinned ? a.pins.contains(c.no) : c.design.year == year)
          .toList()
        ..sort((x, y) => x.no.compareTo(y.no));
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: a,
    builder: (context, _) {
      final l = AppLocalizations.of(context)!;
      final entries = pack ? highlights(a.cards.values) : sorted();
      final index = current;
      final item = index != null && index >= 0 && index < entries.length
          ? entries[index]
          : null;
      final isPinned = item != null && a.pins.contains(item.no);
      final more = index != null && index < entries.length - 1;
      final sound = context.read<RecapSound?>();
      void choose(int next) {
        final card = entries[next];
        sound?.play(
          card.no == 110
              ? RecapCue.foil
              : card.design.gold
              ? RecapCue.gold
              : RecapCue.turn,
        );
        showCard(next);
      }

      void flip() {
        sound?.play(RecapCue.turn);
        setState(() => back = !back);
      }

      void power(Award card) {
        void play() => sound?.play(RecapCue.ability(card.no));
        if (card.no == 154) {
          // Save the stamp for the moment the postmark is uncovered.
          sound?.play(RecapCue.rustle);
        } else {
          play();
        }
        reveal(context, a, card, onReplay: play);
      }

      void next() => more ? choose(index + 1) : grid();
      final years = [2026, ...a.archives];
      bool wrapped(int y) => y != 2026 && !a.openedArchives.contains(y);
      return PopScope(
        canPop: item == null,
        onPopInvokedWithResult: (popped, result) {
          if (!popped && item != null) grid();
        },
        child: SafeArea(
          child: Column(
            children: [
              Row(
                children: [
                  if (item != null)
                    IconButton(
                      tooltip: l.wbAlbum,
                      icon: const Icon(Icons.grid_view_rounded),
                      onPressed: grid,
                    ),
                  Expanded(
                    child: Text(
                      item == null
                          ? l.wbAlbum
                          : 'Wild Brews  ·  ${index! + 1} / ${entries.length}',
                      style: AppTextStyles.itemTitle,
                      textAlign: TextAlign.center,
                    ),
                  ),
                  const RecapSoundButton(),
                  if (item == null && a.signedIn)
                    IconButton(
                      tooltip: a.confirmed ? l.wbSynced : l.wbPending,
                      onPressed: a.syncing ? null : a.sync,
                      icon: Icon(
                        a.syncing
                            ? Icons.sync
                            : a.confirmed
                            ? Icons.cloud_done_outlined
                            : Icons.cloud_off_outlined,
                      ),
                    ),
                  if (item != null) ...[
                    IconButton(
                      tooltip: isPinned ? l.wbUnpin : l.wbPin,
                      icon: Icon(
                        isPinned ? Icons.push_pin : Icons.push_pin_outlined,
                      ),
                      onPressed: () async {
                        sound?.play(RecapCue.pin);
                        await a.pin(item.no);
                        if (mounted && pinned) grid();
                      },
                    ),
                    IconButton(
                      tooltip: '${l.save} PNG',
                      icon: const Icon(Icons.download),
                      onPressed: () => openStudio(context, a.diary, card: item),
                    ),
                  ],
                  IconButton(
                    tooltip: l.dialogClose,
                    icon: const Icon(Icons.close),
                    onPressed: widget.onClose,
                  ),
                ],
              ),
              Expanded(
                child: SingleChildScrollView(
                  key: ValueKey(item?.no),
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.base,
                  ),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 510),
                      child: item == null
                          ? Column(
                              children: [
                                Wrap(
                                  alignment: WrapAlignment.center,
                                  spacing: AppSpacing.sm,
                                  children: [
                                    for (final v in years)
                                      ChoiceChip(
                                        avatar: wrapped(v)
                                            ? const Icon(
                                                Icons.mail_outline,
                                                size: AppIconSize.small,
                                              )
                                            : null,
                                        label: Text('$v'),
                                        selected: !pinned && year == v,
                                        onSelected: (_) => setState(() {
                                          year = v;
                                          pinned = false;
                                        }),
                                      ),
                                    ChoiceChip(
                                      label: Text(l.favorites),
                                      selected: pinned,
                                      onSelected: (_) =>
                                          setState(() => pinned = !pinned),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: AppSpacing.sm),
                                if (!a.signedIn || (!a.confirmed && !a.syncing))
                                  Padding(
                                    padding: const EdgeInsets.only(
                                      bottom: AppSpacing.base,
                                    ),
                                    child: Text(
                                      a.signedIn ? l.wbPending : l.wbGuest,
                                      textAlign: TextAlign.center,
                                      style: AppTextStyles.caption.copyWith(
                                        color: cream,
                                      ),
                                    ),
                                  ),
                                if (!pinned && wrapped(year))
                                  Pack(
                                    year,
                                    key: ValueKey(year),
                                    onOpen: () => openArchive(year),
                                  )
                                else if (entries.isEmpty)
                                  Text(l.wbPin)
                                else
                                  GridView.builder(
                                    physics:
                                        const NeverScrollableScrollPhysics(),
                                    shrinkWrap: true,
                                    itemCount: entries.length,
                                    gridDelegate:
                                        const SliverGridDelegateWithMaxCrossAxisExtent(
                                          maxCrossAxisExtent: 185,
                                          childAspectRatio: .6,
                                          mainAxisSpacing: AppSpacing.sm,
                                          crossAxisSpacing: AppSpacing.sm,
                                        ),
                                    itemBuilder: (_, i) => InkWell(
                                      onTap: () => choose(i),
                                      child: Stack(
                                        fit: StackFit.expand,
                                        children: [
                                          PrintFace(entries[i], mini: true),
                                          if (a.pins.contains(entries[i].no))
                                            const Align(
                                              alignment: Alignment.topRight,
                                              child: Icon(
                                                Icons.push_pin,
                                                color: cream,
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                                const SizedBox(height: AppSpacing.base),
                                AppTextButton(
                                  label: l.wbFeather,
                                  foregroundColor: const Color(0xff9edcfe),
                                  icon: Icons.flutter_dash,
                                  onPressed: picks,
                                ),
                                if (a.diary.now.isBefore(DateTime(2027, 2)))
                                  AppTextButton(
                                    label: l.wbJanuary,
                                    onPressed: widget.onReserve,
                                    foregroundColor: cream,
                                  ),
                                AppTextButton(
                                  label: l.wbYear,
                                  onPressed: () => openStudio(context, a.diary),
                                  icon: Icons.ios_share,
                                  foregroundColor: brass,
                                ),
                                AppElevatedButton(
                                  label: l.wbBye,
                                  onPressed: widget.onEnd,
                                  backgroundColor: brass,
                                  foregroundColor: pine,
                                ),
                                AppTextButton(
                                  label: l.wbAgain,
                                  onPressed: widget.onReplay,
                                  foregroundColor: cream,
                                ),
                              ],
                            )
                          : Column(
                              children: [
                                GestureDetector(
                                  onTap: flip,
                                  onHorizontalDragEnd: (e) {
                                    if ((e.primaryVelocity ?? 0) < -80) {
                                      next();
                                    } else if (index! > 0 &&
                                        (e.primaryVelocity ?? 0) > 80) {
                                      choose(index - 1);
                                    }
                                  },
                                  child: SizedBox(
                                    width: math.min(
                                      326.0,
                                      MediaQuery.sizeOf(context).height * .372,
                                    ),
                                    child: TweenAnimationBuilder<double>(
                                      key: ValueKey((item.no, back)),
                                      duration:
                                          MediaQuery.disableAnimationsOf(
                                            context,
                                          )
                                          ? Duration.zero
                                          : Duration(
                                              milliseconds:
                                                  item.design.gold ||
                                                      item.no == 110
                                                  ? 940
                                                  : 420,
                                            ),
                                      tween: Tween(begin: 0, end: 1),
                                      builder: (_, t, child) => Transform(
                                        alignment: Alignment.center,
                                        transform: Matrix4.identity()
                                          ..setEntry(3, 2, .001)
                                          ..rotateY(
                                            (1 -
                                                    Curves.easeOut.transform(
                                                      (t * 2).clamp(0, 1),
                                                    )) *
                                                1.4,
                                          ),
                                        child: CustomPaint(
                                          foregroundPainter:
                                              (item.design.gold ||
                                                      item.no == 110) &&
                                                  !back
                                              ? Foil(
                                                  ((t - .2) / .8).clamp(0, 1),
                                                  item.no == 110,
                                                )
                                              : null,
                                          child: child,
                                        ),
                                      ),
                                      child: PrintFace(item, back: back),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: AppSpacing.sm),
                                Text(
                                  item.design.title,
                                  style: AppTextStyles.headline.copyWith(
                                    fontFamily: 'serif',
                                    fontStyle: FontStyle.italic,
                                    color: brass,
                                  ),
                                ),
                                Text(
                                  item.no == 110 && !back
                                      ? (item.refs.contains('shelf')
                                            ? l.wbShelf
                                            : item.trail.isEmpty
                                            ? l.wbSeat
                                            : l.wbSun)
                                      : ruleFor(context, item.design),
                                  textAlign: TextAlign.center,
                                  style: AppTextStyles.body.copyWith(
                                    color: cream,
                                  ),
                                ),
                                Row(
                                  children: [
                                    Expanded(
                                      child: AppTextButton(
                                        label: l.wbTurn,
                                        foregroundColor: cream,
                                        onPressed: flip,
                                      ),
                                    ),
                                    Expanded(
                                      child: AppTextButton(
                                        label: item.no == 112
                                            ? l.forYouTitle
                                            : item.design.power,
                                        foregroundColor: brass,
                                        onPressed: item.no == 112
                                            ? picks
                                            : () => power(item),
                                      ),
                                    ),
                                  ],
                                ),
                                Row(
                                  children: [
                                    if (index! > 0)
                                      IconButton(
                                        tooltip: MaterialLocalizations.of(
                                          context,
                                        ).previousPageTooltip,
                                        onPressed: () => choose(index - 1),
                                        icon: const Icon(Icons.arrow_back),
                                      ),
                                    Expanded(
                                      child: AppElevatedButton(
                                        label: more ? l.next : l.wbAlbum,
                                        onPressed: next,
                                        foregroundColor: pine,
                                        backgroundColor: brass,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: AppSpacing.base),
                              ],
                            ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
