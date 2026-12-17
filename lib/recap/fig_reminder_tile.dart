import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_router.gr.dart';
import '../l10n/app_localizations.dart';
import '../widgets/app_switch_list_tile.dart';
import 'fig_mailbox.dart';

class FigReminderTile extends StatefulWidget {
  const FigReminderTile({super.key, this.inAlbum = false});
  final bool inAlbum;
  @override
  State<FigReminderTile> createState() => _FigReminderTileState();
}

class _FigReminderTileState extends State<FigReminderTile> {
  bool busy = false;

  Future<void> change(FigMailbox mail, bool value) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      // Let the person decide separately about the app-wide switch.
      if (value && widget.inAlbum && !await mail.reminders.alerts.master) {
        if (!mounted || !mail.active) return;
        await context.router.root.push(const SettingsNotificationsRoute());
        return;
      }
      final accepted = await mail.toggle(value);
      if (!accepted && mounted && mail.active) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              AppLocalizations.of(context)!.notificationsDisabledDialogContent,
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final mail = context.watch<FigMailbox?>();
    if (mail == null || !mail.offerReminders) return const SizedBox.shrink();
    final l = AppLocalizations.of(context)!;
    final row = AppSwitchListTile(
      title: l.wbLetters,
      subtitle: l.wbLetterAlerts,
      value: mail.reminders.enabled,
      onChanged: busy ? null : (value) => change(mail, value),
    );
    return widget.inAlbum ? Card(child: row) : row;
  }
}
