import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../purchase_manager.dart';
import '../theme/design_tokens.dart';
import 'base_buttons.dart';

class SupportPaymentDialog extends StatelessWidget {
  const SupportPaymentDialog({super.key, required this.success});

  final bool success;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return AlertDialog(
      scrollable: true,
      title: Text(
        success ? l10n.donationok : l10n.donationerr,
        style: AppTextStyles.title,
      ),
      content: Text(
        success ? l10n.donationtnx : l10n.donationerrmsg,
        style: AppTextStyles.body,
      ),
      actions: [
        AppTextButton(
          label: l10n.ok,
          onPressed: () => Navigator.of(context).pop(),
          isFullWidth: false,
          height: AppButton.heightSmall,
          padding: AppButton.paddingSmall,
        ),
      ],
    );
  }
}

/// One presenter above all pages, so leaving Support while the system sheet
/// is open cannot invalidate the context used to show a purchase result.
class SupportPaymentPresenter extends StatefulWidget {
  const SupportPaymentPresenter({
    super.key,
    required this.navigatorKey,
    required this.child,
  });

  final GlobalKey<NavigatorState> navigatorKey;
  final Widget child;

  @override
  State<SupportPaymentPresenter> createState() =>
      _SupportPaymentPresenterState();
}

class _SupportPaymentPresenterState extends State<SupportPaymentPresenter> {
  final _manager = PurchaseManager();
  bool _presenting = false;

  @override
  void initState() {
    super.initState();
    _manager.addListener(_schedule);
    _schedule();
  }

  @override
  void dispose() {
    _manager.removeListener(_schedule);
    super.dispose();
  }

  void _schedule() {
    if (_presenting || !_manager.hasNotice) return;
    _presenting = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final overlay = widget.navigatorKey.currentState?.overlay;
      if (overlay == null) {
        _presenting = false;
        return;
      }
      final notice = _manager.takeNotice();
      final ctx = overlay.context;
      switch (notice) {
        case PurchaseNotice.thanks:
        case PurchaseNotice.failed:
          await showDialog<void>(
            context: ctx,
            builder: (_) =>
                SupportPaymentDialog(success: notice == PurchaseNotice.thanks),
          );
        default:
          final l10n = AppLocalizations.of(ctx)!;
          final message = switch (notice) {
            PurchaseNotice.restored => l10n.purchasesRestored,
            PurchaseNotice.noSubscription => l10n.noSubscriptionFound,
            _ => l10n.unexpectedErrorOccurred,
          };
          ScaffoldMessenger.of(
            ctx,
          ).showSnackBar(SnackBar(content: Text(message)));
      }
      _presenting = false;
      if (mounted) _schedule();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
