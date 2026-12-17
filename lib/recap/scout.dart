import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../database/database.dart';
import '../l10n/app_localizations.dart';
import '../theme/design_tokens.dart';
import '../widgets/base_buttons.dart';
import 'album.dart';
import 'diary.dart';
import 'print_face.dart';
import 'recap_screen.dart';

/// Discovery is independent of recommendations, consent, and network access.
Future<void> discoverScout(
  BuildContext context,
  bool Function() exploring,
) async {
  final db = context.read<AppDatabase?>();
  if (db == null) return;
  bool visible() =>
      context.mounted &&
      exploring() &&
      context.read<AppDatabase?>() == db &&
      db.accountScope?.isLocalLibraryActive != false &&
      ModalRoute.isCurrentOf(context) != false;
  final Award card;
  try {
    final found = await Album.discoverScout(db, visible: visible);
    if (found == null) return;
    card = found;
  } catch (_) {
    // Switching accounts can dispose the outgoing library during discovery.
    if (context.mounted && visible()) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(AppLocalizations.of(context)!.wbSaveError)),
      );
    }
    return;
  }
  if (!context.mounted || !visible()) return;
  final open = await showModalBottomSheet<bool>(
    context: context,
    useRootNavigator: true,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) {
      final l = AppLocalizations.of(ctx)!;
      return SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.base),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: (MediaQuery.sizeOf(ctx).height * .31).clamp(
                  170.0,
                  300.0,
                ),
                child: PrintFace(card),
              ),
              const SizedBox(height: AppSpacing.base),
              AppElevatedButton(
                label: l.wbAlbum,
                onPressed: () => Navigator.pop(ctx, true),
              ),
              AppTextButton(
                label: l.done,
                onPressed: () => Navigator.pop(ctx, false),
              ),
            ],
          ),
        ),
      );
    },
  );
  if (open == true && context.mounted && visible()) {
    await openRecap(context, album: true);
  }
}
