import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_router.gr.dart';
import '../database/database.dart';
import '../l10n/app_localizations.dart';
import '../providers/recommendation_provider.dart';
import '../services/feature_flags/feature_flags_repository.dart';
import '../theme/design_tokens.dart';
import '../widgets/base_buttons.dart';
import '../widgets/for_you_sheet.dart';
import 'album.dart';
import 'collection.dart';
import 'january.dart';
import 'scene_art.dart';
import 'story.dart';

Future<void> openRecap(
  BuildContext context, {
  bool album = false,
  bool reservation = false,
}) => context.router.root.push<void>(
  RecapRoute(album: album, reservation: reservation),
);

enum _Room { cafe, pack, cards, album, january, closing }

@RoutePage()
class RecapScreen extends StatefulWidget {
  const RecapScreen({super.key, this.album = false, this.reservation = false});
  final bool album, reservation;
  @override
  State<RecapScreen> createState() => _RecapScreenState();
}

class _RecapScreenState extends State<RecapScreen> {
  _Room room = _Room.cafe;
  late Future<Album> future;
  AppDatabase? db;
  bool busy = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final active = context.watch<AppDatabase>();
    if (active != db) {
      db?.accountScope?.guestCopyRevision.removeListener(reload);
      db = active;
      db?.accountScope?.guestCopyRevision.addListener(reload);
      future = load(active);
    }
  }

  void reload() {
    if (mounted) setState(() => future = load(db!));
  }

  Future<Album> load(AppDatabase db) async {
    final a = await Album.load(
      db,
      Localizations.localeOf(context).languageCode,
    );
    if (!mounted || db != this.db || !a.active) return a;
    if (a.opened) await a.collect();
    if (mounted && db == this.db) {
      room = widget.reservation && a.booking != null
          ? _Room.january
          : widget.album && a.opened
          ? _Room.album
          : widget.album && a.kept
          ? _Room.pack
          : _Room.cafe;
    }
    return a;
  }

  @override
  void dispose() {
    db?.accountScope?.guestCopyRevision.removeListener(reload);
    super.dispose();
  }

  void move(_Room v) => setState(() => room = v);
  void close() => Navigator.pop(context);
  Future<void> open(Album a, {bool keep = false}) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await a.collect(keep: keep);
      if (mounted && a.active && db == a.db) {
        move(keep ? _Room.closing : _Room.cards);
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AppLocalizations.of(context)!.wbSaveError)),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> picks(Album a) async {
    final provider = context.read<RecommendationProvider?>();
    final enabled =
        context
            .read<Map<String, bool>?>()?[FeatureFlagKeys.beanRecommendations] ??
        false;
    final l = AppLocalizations.of(context)!;
    if (enabled && provider != null && !provider.optedOut) {
      await provider.ensureLoaded(
        Localizations.localeOf(context).toLanguageTag(),
      );
    }
    if (!mounted || !a.active) return;
    final available =
        enabled &&
        provider != null &&
        !provider.optedOut &&
        provider.state == RecommendationState.ready &&
        provider.items.isNotEmpty;
    // The blue feather is free even when recommendations are unavailable.
    final found = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.base),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ClipOval(
                child: Image.asset('assets/recap26/112.webp', width: 185),
              ),
              Text('The Scout', style: AppTextStyles.headline),
              if (available)
                AppTextButton(
                  label: l.forYouTitle,
                  onPressed: () => showForYouSheet(ctx, surface: 'wild_brews'),
                ),
              AppElevatedButton(
                label: a.cards.containsKey(112) ? l.wbAlbum : l.wbOpen,
                onPressed: () => Navigator.pop(ctx, true),
              ),
            ],
          ),
        ),
      ),
    );
    if (mounted && found == true && a.active) await a.collect(scout: true);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final theme = ThemeData.dark(useMaterial3: true);
    return Theme(
      data: theme.copyWith(
        colorScheme: theme.colorScheme.copyWith(
          primary: brass,
          onPrimary: pine,
          onSurface: cream,
          surface: night,
        ),
      ),
      child: Scaffold(
        backgroundColor: room == _Room.album || room == _Room.cards
            ? pine
            : night,
        body: FutureBuilder<Album>(
          future: future,
          builder: (context, state) {
            if (state.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            final a = state.data;
            if (a == null || !a.active || a.db != db) {
              return Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(l.wbSaveError),
                    AppTextButton(label: l.retry, onPressed: reload),
                    AppTextButton(label: l.dialogClose, onPressed: close),
                  ],
                ),
              );
            }
            switch (room) {
              case _Room.cafe:
                return CafeStory(
                  album: a,
                  finish: () => move(_Room.pack),
                  close: close,
                );
              case _Room.cards:
              case _Room.album:
                return Collection(
                  a,
                  key: ValueKey(room),
                  pack: room == _Room.cards,
                  onEnd: () => move(_Room.closing),
                  onPicks: () => picks(a),
                  onReserve: () => move(_Room.january),
                  onReplay: () => move(_Room.cafe),
                  onClose: close,
                );
              case _Room.january:
                return January(a, onExit: () => move(_Room.album));
              case _Room.pack:
              case _Room.closing:
                final sealed = room == _Room.pack;
                final d = a.diary;
                return SafeArea(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 440),
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(AppSpacing.base),
                        child: Column(
                          children: [
                            Align(
                              alignment: AlignmentDirectional.centerEnd,
                              child: IconButton(
                                tooltip: l.dialogClose,
                                onPressed: close,
                                icon: const Icon(Icons.close),
                              ),
                            ),
                            GestureDetector(
                              onHorizontalDragEnd: sealed
                                  ? (e) {
                                      if ((e.primaryVelocity ?? 0).abs() >
                                          100) {
                                        open(a);
                                      }
                                    }
                                  : null,
                              onTap: sealed ? () => open(a) : null,
                              child: SceneArt(
                                sealed ? 'sealed' : 'lights',
                                stars: d.sky,
                                sign: d.sign,
                              ),
                            ),
                            Text(
                              sealed ? 'Wild Brews  ·  2026' : l.wbBye,
                              style: AppTextStyles.headline.copyWith(
                                color: brass,
                                fontFamily: 'serif',
                                fontStyle: FontStyle.italic,
                              ),
                            ),
                            if (!sealed)
                              Padding(
                                padding: const EdgeInsets.all(AppSpacing.base),
                                child: Text(
                                  l.wbWindow,
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            AppElevatedButton(
                              label: sealed || !a.opened ? l.wbOpen : l.wbAlbum,
                              onPressed: busy
                                  ? null
                                  : () => sealed
                                        ? open(a)
                                        : move(
                                            a.opened ? _Room.album : _Room.pack,
                                          ),
                              isLoading: busy,
                            ),
                            if (sealed)
                              AppTextButton(
                                label: a.opened ? l.wbAlbum : l.wbKeep,
                                onPressed: busy
                                    ? null
                                    : () => a.opened
                                          ? move(_Room.album)
                                          : open(a, keep: true),
                              ),
                            if (!sealed) ...[
                              if (a.opened && d.now.isBefore(DateTime(2027, 2)))
                                AppTextButton(
                                  label: l.wbJanuary,
                                  onPressed: () => move(_Room.january),
                                ),
                              AppTextButton(
                                label: l.wbAgain,
                                onPressed: () => move(_Room.cafe),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                );
            }
          },
        ),
      ),
    );
  }
}
