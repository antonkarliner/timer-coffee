import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../theme/design_tokens.dart';
import '../base_buttons.dart';
import '../confirm_delete_dialog.dart';

enum DeviceSignOut { keep, remove }

/// Only the second, destructive confirmation can return [DeviceSignOut.remove].
Future<DeviceSignOut?> showDeviceSignOutOptions(
  BuildContext context, {
  required Future<int> Function()? countRecords,
  bool shared = false,
  Future<int?> Function()? countUnconfirmed,
}) async {
  final l10n = AppLocalizations.of(context)!;
  final choice = await showModalBottomSheet<DeviceSignOut>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.base),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.signOut, style: AppTextStyles.title),
            const SizedBox(height: AppSpacing.sm),
            Text(shared ? l10n.librarySharedNotice : l10n.libraryKeepOnSignOut),
            const SizedBox(height: AppSpacing.base),
            AppElevatedButton(
              label: l10n.signOut,
              onPressed: () => Navigator.pop(sheet, DeviceSignOut.keep),
            ),
            if (countRecords != null)
              AppTextButton(
                label: l10n.libraryRemoveOnSignOut,
                foregroundColor: Theme.of(sheet).colorScheme.error,
                onPressed: () => Navigator.pop(sheet, DeviceSignOut.remove),
              ),
            AppTextButton(
              label: l10n.cancel,
              onPressed: () => Navigator.pop(sheet),
            ),
          ],
        ),
      ),
    ),
  );
  if (!context.mounted) return null;
  if (choice != DeviceSignOut.remove) return choice;
  if (countRecords == null) return null;
  final count = await countRecords();
  if (!context.mounted) return null;
  final unconfirmed = await countUnconfirmed?.call();
  if (!context.mounted) return null;
  final warning = shared
      ? l10n.librarySharedRemoval(count)
      : l10n.libraryRemoveWarning(count);
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (_) => ConfirmDeleteDialog(
      title: l10n.libraryRemoveOnSignOut,
      content: unconfirmed != null && unconfirmed > 0
          ? '$warning\n\n${l10n.libraryCloudUnconfirmed(unconfirmed)}'
          : warning,
      confirmLabel: l10n.libraryRemoveOnSignOut,
      cancelLabel: l10n.cancel,
    ),
  );
  return confirmed == true ? DeviceSignOut.remove : null;
}
