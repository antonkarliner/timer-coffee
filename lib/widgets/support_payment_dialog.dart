import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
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
