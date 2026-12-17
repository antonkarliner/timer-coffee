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

/// Explore can advertise the guest card without touching its snapshot.
class ScoutFeather extends StatefulWidget {
  const ScoutFeather({super.key, required this.active});
  final bool active;

  @override
  State<ScoutFeather> createState() => _ScoutFeatherState();
}

class _ScoutFeatherState extends State<ScoutFeather> {
  AppDatabase? library;
  Stream<bool>? available;
  bool opening = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final db = context.watch<AppDatabase?>();
    if (db == library) return;
    library = db;
    available = db == null ? null : Album.scoutAvailable(db);
  }

  Future<void> claim() async {
    if (opening || !widget.active) return;
    opening = true;
    try {
      await discoverScout(context, () => widget.active);
    } finally {
      opening = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active || available == null) return const SizedBox.shrink();
    return StreamBuilder<bool>(
      key: ObjectKey(library),
      stream: available,
      builder: (context, result) => result.data == true
          ? Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.base,
                vertical: AppSpacing.sm,
              ),
              child: AppElevatedButton(
                iconWidget: const BlueFeather(),
                label: AppLocalizations.of(context)!.wbPickFeather,
                foregroundColor: const Color(0xff10354d),
                backgroundColor: const Color(0xffd5efff),
                onPressed: claim,
              ),
            )
          : const SizedBox.shrink(),
    );
  }
}

class BlueFeather extends StatelessWidget {
  const BlueFeather({super.key});
  @override
  Widget build(BuildContext context) => const CustomPaint(
    size: Size.square(AppIconSize.large),
    painter: _FeatherInk(),
  );
}

class _FeatherInk extends CustomPainter {
  const _FeatherInk();

  @override
  void paint(Canvas canvas, Size size) {
    final plume = Path()
      ..moveTo(7, 25)
      ..cubicTo(5, 14, 13, 5, 29, 2)
      ..quadraticBezierTo(28, 11, 22, 15)
      ..lineTo(17, 16)
      ..lineTo(22, 17)
      ..quadraticBezierTo(17, 24, 7, 25);
    canvas.drawPath(plume, Paint()..color = const Color(0xff1a68b7));
    canvas.drawPath(
      Path()
        ..moveTo(7, 25)
        ..quadraticBezierTo(12, 13, 29, 2)
        ..quadraticBezierTo(8, 6, 7, 25),
      Paint()..color = const Color(0xff68c6ff),
    );
    canvas.drawPath(
      Path()
        ..moveTo(3, 30)
        ..quadraticBezierTo(14, 14, 24, 8),
      Paint()
        ..color = const Color(0xff10354d)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_FeatherInk old) => false;
}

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
