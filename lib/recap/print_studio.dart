import 'dart:ui' as ui;
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:intl/intl.dart' show NumberFormat;
import 'package:share_plus/share_plus.dart';

import '../l10n/app_localizations.dart';
import '../theme/design_tokens.dart';
import '../widgets/base_buttons.dart';
import '../widgets/fields/labeled_field.dart';
import '../widgets/app_switch_list_tile.dart';
import 'diary.dart';
import 'print_face.dart';
import 'scene_art.dart';

Future<void> openStudio(
  BuildContext context,
  Diary diary, {
  Award? card,
  bool invite = false,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (_) => _Studio(diary, card, invite),
);

class _Studio extends StatefulWidget {
  const _Studio(this.diary, this.card, this.invite);
  final Diary diary;
  final Award? card;
  final bool invite;
  @override
  State<_Studio> createState() => _StudioState();
}

class _StudioState extends State<_Studio> {
  final frame = GlobalKey();
  String initials = '', note = '';
  bool stats = false, story = false, busy = false;
  Future<void> save() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      FocusScope.of(context).unfocus();
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      final boundary =
          frame.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final box = context.findRenderObject()! as RenderBox;
      final origin = box.localToGlobal(Offset.zero) & box.size;
      final image = await boundary.toImage(
        pixelRatio: 1080 / boundary.size.width,
      );
      late final ByteData? bytes;
      try {
        bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      } finally {
        image.dispose();
      }
      if (!mounted || bytes == null) return;
      final code =
          widget.card?.design.number ?? (widget.invite ? 'invitation' : 'year');
      await SharePlus.instance.share(
        ShareParams(
          files: [
            XFile.fromData(bytes.buffer.asUint8List(), mimeType: 'image/png'),
          ],
          fileNameOverrides: ['Timer-Coffee-$code.png'],
          sharePositionOrigin: origin,
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AppLocalizations.of(context)!.wbExportError)),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!, card = widget.card;
    final d = widget.diary;
    final seal = initials.trim().toUpperCase();
    final invite = widget.invite;
    final art = invite ? 'raised' : 'lights';
    // Keep the preview and controls together. Export remains 1080 px wide.
    final available =
        MediaQuery.sizeOf(context).height -
        MediaQuery.paddingOf(context).vertical;
    final maxPreview = story
        ? ((available - 288) * 9 / 16).clamp(160.0, 300.0)
        : 300.0;
    final publicStats = [
      if (d.cups.isNotEmpty) (l.wbBrew, d.cups.length),
      if (d.days.isNotEmpty) (l.wbDays, d.days.length),
      if (d.bags.isNotEmpty) (l.wbBags, d.bags.length),
    ];
    final message = invite
        ? (note.trim().isEmpty ? l.wbToast : note.trim())
        : publicStats.isEmpty
        ? l.wbSeat
        : d.shelf
        ? l.wbShelf
        : l.wbStarDays;
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom + AppSpacing.base,
          left: AppSpacing.base,
          right: AppSpacing.base,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxPreview),
                child: card != null
                    ? RepaintBoundary(
                        key: frame,
                        child: PrintFace(card, stats: stats, seal: seal),
                      )
                    : AspectRatio(
                        aspectRatio: story ? 9 / 16 : 4 / 5,
                        child: FittedBox(
                          // Capture the exact 360 px canvas. Scaling a fractional
                          // preview width to 1080 can round its height up a pixel.
                          child: RepaintBoundary(
                            key: frame,
                            child: MediaQuery.withNoTextScaling(
                              child: Container(
                                width: 360,
                                height: story ? 640 : 450,
                                color: night,
                                child: Column(
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.only(
                                        top: AppSpacing.base,
                                      ),
                                      child: Text(
                                        'Timer.Coffee   ✦   2026',
                                        style: AppTextStyles.caption.copyWith(
                                          color: brass,
                                        ),
                                      ),
                                    ),
                                    if (!invite)
                                      SizedBox(
                                        height: 42,
                                        child: FittedBox(
                                          child: Text(
                                            l.wbYear,
                                            style: AppTextStyles.headline
                                                .copyWith(
                                                  color: cream,
                                                  fontStyle: FontStyle.italic,
                                                  fontFamily: 'serif',
                                                ),
                                          ),
                                        ),
                                      ),
                                    Expanded(
                                      child: Center(
                                        child: SceneArt(
                                          art,
                                          sign: d.sign,
                                          stars: d.sky,
                                        ),
                                      ),
                                    ),
                                    Container(
                                      width: 360,
                                      height: invite ? 157 : 115,
                                      color: cream,
                                      padding: const EdgeInsets.all(
                                        AppSpacing.base,
                                      ),
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: FittedBox(
                                              fit: BoxFit.scaleDown,
                                              child: _PrintCaption(
                                                message,
                                                invite ? const [] : publicStats,
                                              ),
                                            ),
                                          ),
                                          if (seal.isNotEmpty)
                                            CollectorSeal(seal),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            if (invite)
              LabeledField(
                label: l.wbMessage,
                hintText: l.wbToast,
                maxLength: 108,
                isMultiline: true,
                maxLines: 3,
                onChanged: (v) => setState(() => note = v),
              ),
            if (card != null)
              AppSwitchListTile(
                title: l.wbPersonal,
                value: stats,
                onChanged: (v) => setState(() => stats = v),
              ),
            if (!invite && card == null) ...[
              SegmentedButton<bool>(
                expandedInsets: EdgeInsets.zero,
                style: SegmentedButton.styleFrom(
                  selectedBackgroundColor: Theme.of(
                    context,
                  ).colorScheme.primary,
                  selectedForegroundColor: Theme.of(
                    context,
                  ).colorScheme.onPrimary,
                ),
                segments: const [
                  ButtonSegment(
                    value: false,
                    label: Text('4 ∶ 5', textDirection: TextDirection.ltr),
                  ),
                  ButtonSegment(
                    value: true,
                    label: Text('9 ∶ 16', textDirection: TextDirection.ltr),
                  ),
                ],
                selected: {story},
                onSelectionChanged: (v) => setState(() => story = v.single),
              ),
              const SizedBox(height: AppSpacing.sm),
            ],
            LabeledField(
              label: l.wbSeal,
              maxLength: 3,
              onChanged: (v) => setState(() => initials = v),
            ),
            AppElevatedButton(
              label: '${l.save} PNG',
              icon: Icons.download_outlined,
              isLoading: busy,
              onPressed: busy ? null : save,
            ),
          ],
        ),
      ),
    );
  }
}

class _PrintCaption extends StatelessWidget {
  const _PrintCaption(this.message, this.stats);
  final String message;
  final List<(String, int)> stats;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: stats.isEmpty ? 300 : 328,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          message,
          style: (stats.isEmpty ? AppTextStyles.title : AppTextStyles.body)
              .copyWith(color: pine, fontFamily: 'serif'),
          textAlign: TextAlign.center,
        ),
        if (stats.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.sm),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (label, value) in stats)
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        NumberFormat.decimalPattern(
                          AppLocalizations.of(context)!.localeName,
                        ).format(value),
                        style: AppTextStyles.headline.copyWith(color: pine),
                      ),
                      Text(
                        label,
                        textAlign: TextAlign.center,
                        style: AppTextStyles.caption.copyWith(color: pine),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ],
    ),
  );
}
