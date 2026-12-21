import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show NumberFormat;
import 'package:provider/provider.dart';

import '../l10n/app_localizations.dart';
import '../services/analytics_service.dart';
import '../theme/design_tokens.dart';
import '../widgets/base_buttons.dart';
import 'ability.dart';
import 'album.dart';
import 'archive_pocket.dart';
import 'card_pager.dart';
import 'diary.dart';
import 'fig_letter.dart';
import 'fig_mailbox.dart';
import 'fig_reminder_tile.dart';
import 'preview.dart';
import 'print_face.dart';
import 'print_studio.dart';
import 'scene_art.dart';
import 'scout.dart';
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
    if (!widget.pack) {
      WildBrewsEvent.albumViewed.track();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !a.active) return;
        final letter = a.envelope;
        if (letter != null &&
            context.read<FigMailbox?>()?.takeRequest(letter) == true) {
          readLetter(letter.index);
        }
      });
    }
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
  List<int>? delivery;
  bool opening = false;
  Future<void> readLetter(int index) async {
    final letter = a.envelope;
    if (opening || letter == null || letter.index != index) return;
    setState(() => opening = true);
    context.read<RecapSound?>()?.play(RecapCue.slide);
    try {
      final torn = await unwrapLetter(
        context,
        gold: letter.ids.any((n) => a.cards[n]?.design.gold == true),
      );
      if (!torn || !mounted || !a.active || a.envelope?.key != letter.key) {
        return;
      }
      final cards = await a.openLetter(index);
      if (!mounted || !a.active || cards.isEmpty) return;
      WildBrewsEvent.mailOpened.track();
      if (a.cards[cards.first]?.design.gold == true) {
        context.read<RecapSound?>()?.play(RecapCue.gold);
      }
      setState(() {
        delivery = cards;
        current = 0;
        back = false;
        pinned = false;
        year = 2026;
      });
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AppLocalizations.of(context)!.wbSaveError)),
        );
      }
    } finally {
      if (mounted) setState(() => opening = false);
    }
  }

  final pocket = GlobalKey();

  void lookUnder() {
    final target = pocket.currentContext;
    if (target == null) return;
    final still =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.accessibleNavigationOf(context);
    Scrollable.ensureVisible(
      target,
      alignment: .46,
      curve: Curves.easeInOut,
      duration: still ? Duration.zero : const Duration(milliseconds: 620),
    );
  }

  Future<void> findPack(int selected) async {
    final opened = await unwrapArchive(
      context,
      selected,
      () => a.collect(year: selected),
    );
    if (!opened ||
        !mounted ||
        !a.active ||
        !a.openedArchives.contains(selected)) {
      return;
    }
    WildBrewsEvent.archiveOpened.track();
    setState(() {
      year = selected;
      pinned = false;
      current = 0;
      back = false;
    });
  }

  void showCard(int i) => setState(() {
    current = i;
    back = false;
  });
  void grid() {
    if (current != null) WildBrewsEvent.albumViewed.track();
    setState(() {
      pack = false;
      delivery = null;
      current = null;
      back = false;
    });
  }
  Future<void> picks() async {
    context.read<RecapSound?>()?.play(RecapCue.wings);
    // Release the card's back-button handler before switching Home tabs.
    if (current != null) {
      grid();
      await WidgetsBinding.instance.endOfFrame;
    }
    if (mounted && a.active) await widget.onPicks();
  }

  List<Award> sorted() =>
      a.visible
          .where((c) => pinned ? a.pins.contains(c.no) : c.design.year == year)
          .toList()
        ..sort((x, y) => x.no.compareTo(y.no));
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: a,
    builder: (context, _) {
      final l = AppLocalizations.of(context)!;
      final number = NumberFormat.decimalPattern(l.localeName);
      final entries = pack
          ? a.opening
          : delivery == null
          ? sorted()
          : [for (final n in delivery!) ?a.cards[n]];
      final letter = a.nextLetter;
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
              : index == null
              ? RecapCue.turn
              : RecapCue.slide,
        );
        (index == null ? WildBrewsEvent.cardSelected : WildBrewsEvent.cardBrowsed)
            .track();
        showCard(next);
      }

      void flip() {
        WildBrewsEvent.cardFlipped.track();
        sound?.play(RecapCue.turn);
        setState(() => back = !back);
      }

      void power(Award card) {
        WildBrewsEvent.cardPower.track();
        void play() => sound?.play(RecapCue.forAward(card));
        if (card.no == 154) {
          // Save the stamp for the moment the postmark is uncovered.
          sound?.play(RecapCue.delivery);
        } else {
          play();
        }
        reveal(
          context,
          a,
          card,
          onReplay: play,
          onCover: () => sound?.play(RecapCue.delivery),
        );
      }

      void next() => more ? choose(index + 1) : grid();
      final years = [2026, ...a.archives.where(a.openedArchives.contains)];
      final hidden = a.archives
          .where((y) => !a.openedArchives.contains(y))
          .firstOrNull;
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
                          : 'Wild Brews · ${number.format(index! + 1)}⁠/⁠${number.format(entries.length)}',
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
                    onPressed: item == null ? widget.onClose : grid,
                  ),
                ],
              ),
              Expanded(
                child: SingleChildScrollView(
                  key: item == null
                      ? PageStorageKey((year, pinned))
                      : const ValueKey('card'),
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
                                if (!pinned && year != 2026) ArchiveStory(year),
                                if (!a.signedIn || (!a.confirmed && !a.syncing))
                                  Padding(
                                    padding: const EdgeInsets.only(
                                      bottom: AppSpacing.base,
                                    ),
                                    child: Text(
                                      previewWildBrews
                                          ? l.wbPreview
                                          : a.signedIn
                                          ? l.wbPending
                                          : l.wbGuest,
                                      textAlign: TextAlign.center,
                                      style: AppTextStyles.caption.copyWith(
                                        color: cream,
                                      ),
                                    ),
                                  ),
                                if (!pinned && year == 2026 && letter != null)
                                  FigLetter(
                                    index: letter,
                                    total: a.letterCount,
                                    ids: a.contents(letter),
                                    ready: a.ready(letter),
                                    onOpen: opening
                                        ? null
                                        : () {
                                            WildBrewsEvent.mailAlbum.track();
                                            readLetter(letter);
                                          },
                                  ),
                                if (!pinned && year == 2026 && letter != null)
                                  const SizedBox(height: AppSpacing.sm),
                                if (!pinned && year == 2026 && a.showFinalNote)
                                  const FigFinalNote(),
                                if (!pinned && year == 2026)
                                  const FigReminderTile(inAlbum: true),
                                if (!pinned && hidden != null)
                                  AppTextButton(
                                    label: a.openedArchives.isEmpty
                                        ? l.wbLookUnder
                                        : l.wbOneMore,
                                    foregroundColor: brass,
                                    icon: Icons.south_rounded,
                                    onPressed: lookUnder,
                                  ),
                                if (entries.isEmpty)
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
                                          if (a.stamps[entries[i].no]
                                              case final dates?)
                                            Align(
                                              alignment: AlignmentDirectional
                                                  .centerStart,
                                              child: YearMark(
                                                dates.last.at.year,
                                              ),
                                            ),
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
                                if (!pinned && hidden != null)
                                  ArchivePocket(
                                    key: pocket,
                                    year: hidden,
                                    onPull: () => findPack(hidden),
                                  ),
                                const SizedBox(height: AppSpacing.base),
                                AppElevatedButton(
                                  label: a.cards.containsKey(112)
                                      ? l.explore
                                      : l.wbFeather,
                                  backgroundColor: const Color(0xffd5efff),
                                  foregroundColor: pine,
                                  iconWidget: const BlueFeather(),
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
                                CardPager(
                                  cards: entries,
                                  index: index!,
                                  back: back,
                                  onFlip: flip,
                                  onChange: choose,
                                  onFinish: grid,
                                  onAbility: item.no == 112
                                      ? picks
                                      : () => power(item),
                                ),
                                const SizedBox(height: AppSpacing.sm),
                                if (!back)
                                  AppElevatedButton(
                                    label: abilityAction(l, item.design),
                                    icon: item.no == 112
                                        ? Icons.explore_outlined
                                        : Icons.play_arrow_rounded,
                                    foregroundColor: pine,
                                    backgroundColor: brass,
                                    onPressed: item.no == 112
                                        ? picks
                                        : () => power(item),
                                  ),
                                Row(
                                  children: [
                                    if (index > 0)
                                      IconButton(
                                        tooltip: MaterialLocalizations.of(
                                          context,
                                        ).previousPageTooltip,
                                        onPressed: () => choose(index - 1),
                                        icon: const Icon(Icons.arrow_back),
                                      ),
                                    Expanded(
                                      child: AppTextButton(
                                        label: l.wbTurn,
                                        icon: Icons.flip_rounded,
                                        foregroundColor: cream,
                                        onPressed: flip,
                                      ),
                                    ),
                                    Expanded(
                                      child: AppTextButton(
                                        label: more ? l.next : l.wbAlbum,
                                        icon: more
                                            ? Icons.arrow_forward
                                            : Icons.grid_view_rounded,
                                        onPressed: next,
                                        foregroundColor: brass,
                                      ),
                                    ),
                                  ],
                                ),
                                if (a.stamps[item.no] case final dates?)
                                  YearStamps([item, ...dates]),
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
