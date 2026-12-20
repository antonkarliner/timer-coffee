import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../database/account_data_store.dart';
import '../../l10n/app_localizations.dart';
import '../../services/auth/project_session_storage.dart';
import '../../services/authentication_service.dart';
import '../../theme/design_tokens.dart';
import '../../utils/app_logger.dart';
import '../../visual/color_schemes.dart';
import '../base_buttons.dart';

/// A session interruption leaves the library usable. Keep the notice inline
/// so losing a session never presents a modal over an active brew.
class LibraryStatusBanner extends StatelessWidget {
  const LibraryStatusBanner({super.key, this.onHome = false, this.onContinue});

  final bool onHome;

  /// Home can dismiss the notice for this account pair. Account always keeps
  /// the entry available if the user later wants to request a transfer.
  final VoidCallback? onContinue;

  static bool isVisible(AccountDataStore? store, {bool onHome = false}) {
    if (store == null) return false;
    if (store.needsSignIn) return !onHome || store.showInterruptionBanner;
    if (store.sharedLibrary != null) {
      return store.needsAccountSelection || store.needsLibraryTransfer;
    }
    return store.needsAccountSelection ||
        store.canRestorePreviousGuest ||
        (store.interruptedOwnerId != null &&
            store.currentUserId != null &&
            store.currentUserId != store.interruptedOwnerId &&
            store.auth.currentUser?.isAnonymous == false);
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AccountDataStore?>();
    if (store == null || !isVisible(store, onHome: onHome)) {
      return const SizedBox.shrink();
    }
    final l10n = AppLocalizations.of(context)!;
    final transfer = store.needsLibraryTransfer;
    final interrupted = store.needsSignIn;
    final choose = store.needsAccountSelection;
    final title = interrupted
        ? l10n.librarySignInAgain
        : choose
        ? l10n.signInCreate
        : transfer
        ? l10n.librarySyncPaused
        : l10n.libraryOtherAccount;
    final body = interrupted
        ? l10n.librarySavedLocally
        : choose
        ? l10n.libraryChooseAccount
        : l10n.libraryOtherAccountOptions;
    final colors = AppSemanticColors.libraryStatus(
      Theme.of(context).brightness,
    );
    final dismissible = onHome && (interrupted || transfer);
    final guests = store.guestLibraries;
    if (!choose && guests.isNotEmpty) {
      return Material(
        color: colors.background,
        child: _guestButton(context, store, guests.single),
      );
    }
    return Material(
      color: colors.background,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(
                  identifier: 'librarySyncStatus',
                  child: ListTile(
                    textColor: colors.foreground,
                    iconColor: colors.foreground,
                    horizontalTitleGap: AppSpacing.sm,
                    minLeadingWidth: AppIconSize.medium,
                    minVerticalPadding: AppSpacing.xs,
                    leading: Icon(
                      interrupted
                          ? Icons.cloud_off_outlined
                          : Icons.person_outline,
                    ),
                    title: Text(title, style: AppTextStyles.itemTitle),
                    subtitle: transfer
                        ? Text(
                            l10n.librarySyncAction,
                            style: AppTextStyles.caption,
                          )
                        : interrupted || choose
                        ? Text(
                            dismissible ? l10n.librarySavedHere : body,
                            style: AppTextStyles.caption,
                          )
                        : null,
                    trailing: dismissible
                        ? null
                        : const Icon(Icons.chevron_right),
                    onTap: () {
                      if (store.restoringGuest) return;
                      if (interrupted || choose) {
                        AuthenticationService.promptSignIn(
                          context,
                          source: 'library_recovery',
                          title: title,
                          bodyText: body,
                        );
                      } else if (transfer) {
                        _confirmTransfer(context, store);
                      } else {
                        _showPreviousLibraryOptions(context, store);
                      }
                    },
                  ),
                ),
              ),
              if (dismissible)
                IconButton(
                  tooltip: MaterialLocalizations.of(
                    context,
                  ).modalBarrierDismissLabel,
                  color: colors.foreground,
                  constraints: const BoxConstraints.tightFor(
                    width: kMinInteractiveDimension,
                    height: kMinInteractiveDimension,
                  ),
                  visualDensity: VisualDensity.standard,
                  icon: const Icon(Icons.close, size: AppIconSize.small),
                  onPressed: () async {
                    try {
                      if (transfer) {
                        onContinue?.call();
                      } else {
                        await store.dismissInterruptionBanner();
                      }
                    } catch (error) {
                      AppLogger.warning(
                        'Could not dismiss the sync notice',
                        errorObject: error,
                      );
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(l10n.accountEmailGenericError),
                          ),
                        );
                      }
                    }
                  },
                ),
            ],
          ),
          for (final guest in guests) _guestButton(context, store, guest),
        ],
      ),
    );
  }

  Future<void> _confirmTransfer(
    BuildContext context,
    AccountDataStore store,
  ) async {
    final user = store.auth.currentSession?.user;
    if (user == null || user.isAnonymous || store.sharedLibrary!.transferring) {
      return;
    }
    final loc = AppLocalizations.of(context)!;
    final account = user.email?.isNotEmpty == true ? user.email! : user.id;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(loc.librarySyncAction),
        content: SingleChildScrollView(
          child: Text(loc.librarySyncConfirm(account)),
        ),
        actions: [
          AppTextButton(
            label: loc.cancel,
            onPressed: () => Navigator.pop(dialog, false),
          ),
          AppElevatedButton(
            label: loc.librarySyncAction,
            onPressed: () => Navigator.pop(dialog, true),
          ),
        ],
      ),
    );
    if (!context.mounted || confirmed != true || !store.needsLibraryTransfer) {
      return;
    }
    try {
      await store.confirmLibraryTransfer(user.id);
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(loc.accountEmailGenericError)));
      }
    }
  }

  Widget _guestButton(
    BuildContext context,
    AccountDataStore store,
    GuestLibrary choice,
  ) {
    final l10n = AppLocalizations.of(context)!;
    return AppTextButton(
      label: switch (choice) {
        GuestLibrary.single => l10n.libraryOpenGuest,
        GuestLibrary.direct => l10n.libraryOpenDirectGuest,
        GuestLibrary.proxy => l10n.libraryOpenProxyGuest,
      },
      onPressed: store.restoringGuest
          ? null
          : () async {
              try {
                if (await store.restorePreviousGuest(choice: choice)) return;
              } catch (_) {
                // Session errors can contain credentials.
                AppLogger.warning('Could not restore the guest library');
              }
              if (context.mounted && store.canRestorePreviousGuest) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(l10n.accountEmailGenericError)),
                );
              }
            },
    );
  }

  Future<void> _showPreviousLibraryOptions(
    BuildContext context,
    AccountDataStore store,
  ) async {
    final source = store.interruptedOwnerId;
    final destination = store.currentUserId;
    if (source == null || destination == null || source == destination) return;
    final l10n = AppLocalizations.of(context)!;
    final action = await showModalBottomSheet<_PreviousLibraryAction>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (dialog) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.base),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(l10n.libraryOtherAccount, style: AppTextStyles.title),
              const SizedBox(height: AppSpacing.sm),
              Text(l10n.libraryOtherAccountOptions),
              const SizedBox(height: AppSpacing.base),
              AppTextButton(
                label: l10n.libraryRequestTransfer,
                onPressed: () =>
                    Navigator.pop(dialog, _PreviousLibraryAction.transfer),
              ),
              AppTextButton(
                label: l10n.libraryPreviousSignIn,
                onPressed: () =>
                    Navigator.pop(dialog, _PreviousLibraryAction.signIn),
              ),
              AppElevatedButton(
                label: l10n.libraryContinueHere,
                onPressed: () =>
                    Navigator.pop(dialog, _PreviousLibraryAction.stay),
              ),
            ],
          ),
        ),
      ),
    );
    if (!context.mounted ||
        store.currentUserId != destination ||
        store.interruptedOwnerId != source) {
      return;
    }
    switch (action) {
      case _PreviousLibraryAction.signIn:
        await AuthenticationService.promptSignIn(
          context,
          source: 'library_recovery',
          title: l10n.libraryPreviousSignIn,
          bodyText: l10n.librarySavedLocally,
        );
      case _PreviousLibraryAction.transfer:
        final uri = Uri(
          scheme: 'mailto',
          path: 'support@timer.coffee',
          query:
              'subject=${Uri.encodeComponent(l10n.libraryRequestTransfer)}'
              '&body=${Uri.encodeComponent(l10n.libraryTransferRequestBody(source, destination))}',
        );
        try {
          if (await launchUrl(uri, mode: LaunchMode.externalApplication)) {
            return;
          }
        } catch (error) {
          AppLogger.warning('Could not open support email', errorObject: error);
        }
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('${l10n.couldNotOpenLink} · ${uri.path}')),
          );
        }
      case _PreviousLibraryAction.stay:
        onContinue?.call();
      case null:
        return;
    }
  }
}

enum _PreviousLibraryAction { signIn, transfer, stay }
