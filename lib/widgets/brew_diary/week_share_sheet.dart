import 'dart:io';
import 'dart:ui' as ui;

import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:coffee_timer/theme/design_tokens.dart';
import 'package:coffee_timer/utils/app_logger.dart';
import 'package:coffee_timer/utils/diary_digest.dart';
import 'package:coffee_timer/widgets/base_buttons.dart';
import 'package:coffee_timer/widgets/brew_diary/week_share_card.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:intl/intl.dart' hide TextDirection;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// The week digest card's share flow (audit S07-20): an `IconButton` on the
/// digest card opens this preview sheet, and its one button renders the
/// preview's `RepaintBoundary` at a pixel ratio of 3 (1080 × 1350 px) and
/// hands the PNG to share_plus the way `brew_export_action.dart` calls it.
/// No "Share as text" for a week.
Future<void> showWeekShareSheet(
  BuildContext context, {
  required DiaryWeekDigest digest,
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    // The card preview is taller than the default 9/16 sheet cap even at
    // three quarters of its size, so the sheet follows its content (the
    // diary filter sheet does the same).
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _WeekShareSheet(digest: digest),
  );
}

class _WeekShareSheet extends StatefulWidget {
  const _WeekShareSheet({required this.digest});

  final DiaryWeekDigest digest;

  @override
  State<_WeekShareSheet> createState() => _WeekShareSheetState();
}

class _WeekShareSheetState extends State<_WeekShareSheet> {
  final GlobalKey _cardBoundaryKey = GlobalKey();
  bool _sharing = false;
  String? _error;

  /// The preview frame: the 288 pt frame with an [AppSpacing.sm] inset that
  /// shows the 360 pt card at 272/360 of its size (share-cards/NOTES.md,
  /// "Frame and look"). An image-only size the notes name, not a token.
  static const double _previewFrameWidth = 288;

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context)!;
    // Scrollable: the content is about 490 pt tall, more than a phone in
    // landscape has (the app allows it), where a fixed column would lay its
    // share button out below the screen edge.
    return SingleChildScrollView(
      child: Padding(
        // `useSafeArea` leaves the bottom edge to the content, so the home
        // indicator's inset is added here: the action ends above it.
        padding: EdgeInsets.fromLTRB(
          AppSpacing.lg,
          0,
          AppSpacing.lg,
          MediaQuery.viewPaddingOf(context).bottom + AppSpacing.lg,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(loc.shareCardWeekTitle, style: AppTextStyles.title),
            const SizedBox(height: AppSpacing.base),
            Center(
              child: Container(
                width: _previewFrameWidth,
                padding: const EdgeInsets.all(AppSpacing.sm),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppRadius.card),
                  border: Border.all(
                    color: Theme.of(context).colorScheme.outlineVariant,
                    width: AppStroke.border,
                  ),
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: RepaintBoundary(
                    key: _cardBoundaryKey,
                    child: WeekShareCard(digest: widget.digest),
                  ),
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.base),
            // Said here, not in a snackbar: the diary's scaffold shows that
            // under this sheet, out of sight.
            if (_error != null) ...[
              Text(
                _error!,
                key: const Key('weekShareError'),
                style: AppTextStyles.caption.copyWith(
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
            ],
            Builder(
              builder: (buttonContext) => AppElevatedButton(
                key: const Key('weekShareImageButton'),
                label: loc.shareCardImageAction,
                onPressed: _sharing ? null : () => _shareImage(buttonContext),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _shareImage(BuildContext buttonContext) async {
    if (_sharing) return;
    final loc = AppLocalizations.of(context)!;
    final route = ModalRoute.of(buttonContext);
    // The preview can be swiped away while the image is still being made,
    // and its state outlives the animation: a sheet that is no longer the
    // top one shares nothing and says nothing.
    bool stillOpen() => mounted && (route == null || route.isCurrent);
    final origin = _shareOrigin(buttonContext);
    setState(() {
      _sharing = true;
      _error = null;
    });
    try {
      final boundary =
          _cardBoundaryKey.currentContext?.findRenderObject()
              as RenderRepaintBoundary?;
      if (boundary == null) {
        throw Exception('Week card share capture failed');
      }
      final image = await boundary.toImage(pixelRatio: 3.0);
      try {
        final byteData = await image.toByteData(
          format: ui.ImageByteFormat.png,
        );
        if (byteData == null) {
          throw Exception('Week card share capture failed');
        }
        final pngBytes = byteData.buffer.asUint8List();
        if (!stillOpen()) return;

        if (kIsWeb) {
          // The web has no file to write: a bytes-backed XFile with an EMPTY
          // path, named through `fileNameOverrides` — the pattern
          // `brew_export_action.dart` documents.
          await SharePlus.instance.share(
            ShareParams(
              files: [XFile.fromData(pngBytes, mimeType: 'image/png')],
              fileNameOverrides: [_weekShareFileName()],
              // The iOS share sheet's headline; without it the image is
              // unnamed there, as `brew_export_action.dart` notes.
              title: loc.shareCardWeekTitle,
              sharePositionOrigin: origin,
            ),
          );
          return;
        }
        // share_plus writes a bytes-backed XFile into a temporary folder of
        // its own only after the platform call begins, so a sheet dismissed
        // during that write would still open the system share sheet. The
        // file is written here, before the last look, so a dismissed sheet
        // shares nothing; a file left behind by such a share is cleaned by
        // the system, as share_plus's own are. Never a share_plus folder:
        // its Android plugin throws for a file there. A folder of its own
        // per capture: the name counts seconds, and a sheet dismissed during
        // a slow write and a second share begun in the same second would
        // otherwise write over one file. The folder is cleaned with the rest.
        final directory = await getTemporaryDirectory();
        final folder = await Directory(
          directory.path,
        ).createTemp('timer_coffee_week_');
        final file = File('${folder.path}/${_weekShareFileName()}');
        await file.writeAsBytes(pngBytes);
        if (!stillOpen()) return;

        await SharePlus.instance.share(
          ShareParams(
            // Path-backed XFile: handed to the platform as it is, no copy,
            // no `fileNameOverrides`.
            files: [XFile(file.path, mimeType: 'image/png')],
            // The iOS share sheet's headline; without it the image is
            // unnamed there, as `brew_export_action.dart` notes.
            title: loc.shareCardWeekTitle,
            sharePositionOrigin: origin,
          ),
        );
      } finally {
        image.dispose();
      }
    } catch (e, stackTrace) {
      AppLogger.error(
        'Week card share error',
        errorObject: e,
        stackTrace: stackTrace,
      );
      if (stillOpen()) setState(() => _error = loc.unexpectedErrorOccurred);
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  /// The shared image's file name, in the temporary directory or as the
  /// web download's name.
  String _weekShareFileName() =>
      'timer_coffee_week_'
      '${DateFormat('yyyyMMdd_HHmmss').format(DateTime.now())}.png';

  /// iPad/Mac-safe share-sheet popover anchor from the sheet's share button,
  /// mirroring `brewShareOrigin` in `brew_export_action.dart`.
  Rect? _shareOrigin(BuildContext buttonContext) {
    final box = buttonContext.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    final mediaQuery = MediaQuery.of(buttonContext);
    if (mediaQuery.size.shortestSide >= 768) {
      final center = Offset(
        mediaQuery.size.width / 2,
        mediaQuery.size.height / 2,
      );
      return Rect.fromCenter(center: center, width: 1, height: 1);
    }
    return box.localToGlobal(Offset.zero) & box.size;
  }
}
