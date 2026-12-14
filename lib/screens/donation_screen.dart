import 'package:coffee_timer/widgets/support_payment_dialog.dart';
import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/material.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:auto_route/auto_route.dart';
import 'package:url_launcher/url_launcher.dart';
import 'dart:async';
import '../purchase_manager.dart';
import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:coffeico_plus/coffeico_plus.dart';
import '../theme/design_tokens.dart';
import '../widgets/app_bar_title.dart';
import '../widgets/base_buttons.dart';
import '../services/analytics_service.dart';
import '../services/support_entry_point.dart';

enum _SupportAction { manage, restore }

@RoutePage()
class DonationScreen extends StatefulWidget {
  @override
  State<DonationScreen> createState() => _DonationScreenState();
}

class _DonationScreenState extends State<DonationScreen> {
  static const String _buyMeACoffeeUrl =
      'https://www.buymeacoffee.com/timercoffee';
  static String _externalDonationUrl(bool monthly) =>
      monthly ? '$_buyMeACoffeeUrl/membership' : _buyMeACoffeeUrl;

  String? _openingExternalLink;

  bool get _usesStoreKit =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
  Map<String, ProductDetails> _products = {};
  bool _monthly = true;
  bool _loading = true;
  bool _busy = false;
  final PurchaseManager _purchaseManager = PurchaseManager();
  String? _lastPurchaseProductId;
  late final String _entryPoint;

  @override
  void initState() {
    super.initState();
    final route = context.findAncestorWidgetOfExactType<RouteDataScope>();
    _entryPoint = SupportEntryPoint.fromRoute(
      route?.routeData.queryParams.get('from'),
    );
    AnalyticsService.maybeInstance?.track(
      'donation_screen_viewed',
      properties: {
        'entry_point': _entryPoint,
        'platform': kIsWeb ? 'web' : (_usesStoreKit ? 'ios' : 'android'),
      },
    );
    if (_usesStoreKit) {
      _loadProducts();
    }
    _purchaseManager.setDeliverProductCallback(_deliverProduct);
    _purchaseManager.setPurchaseErrorCallback(_handleError);
    _purchaseManager.setPurchaseCancelledCallback(_handleCancellation);
  }

  Future<void> _loadProducts() async {
    setState(() => _loading = true);
    try {
      final response = await InAppPurchase.instance.queryProductDetails({
        ...PurchaseManager.monthlyProducts,
        ...PurchaseManager.oneTimeProducts,
      });
      if (!mounted) return;
      setState(() {
        _products = {for (final p in response.productDetails) p.id: p};
        if (!PurchaseManager.monthlyProducts.any(_products.containsKey) &&
            PurchaseManager.oneTimeProducts.any(_products.containsKey)) {
          _monthly = false;
        }
      });
    } catch (_) {
      // Leave the existing catalog usable and let the user retry the lookup.
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _makePurchase(ProductDetails productDetails) async {
    if (_busy) return;
    setState(() => _busy = true);
    _lastPurchaseProductId = productDetails.id;
    AnalyticsService.maybeInstance?.track(
      'donation_button_tapped',
      properties: {
        'product_id': productDetails.id,
        'entry_point': _entryPoint,
        'source_screen': 'donation_screen',
      },
    );
    try {
      if (!await _purchaseManager.purchase(productDetails) && mounted) {
        _showPurchaseError();
      }
    } catch (_) {
      if (mounted) _showPurchaseError();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showPurchaseError() =>
      _handleError(IAPError(source: 'storekit', code: 'purchase', message: ''));

  Future<void> _restore() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await InAppPurchase.instance.restorePurchases();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppLocalizations.of(context)!.purchasesRestored),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              AppLocalizations.of(context)!.unexpectedErrorOccurred,
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _deliverProduct(PurchaseDetails purchaseDetails) {
    AnalyticsService.maybeInstance?.track(
      'donation_completed',
      properties: {
        'product_id': purchaseDetails.productID,
        'entry_point': _lastPurchaseProductId == purchaseDetails.productID
            ? _entryPoint
            : 'unattributed',
      },
    );
    _lastPurchaseProductId = null;
    Future.microtask(() {
      if (!mounted) return;
      showDialog(
        context: context,
        builder: (_) => const SupportPaymentDialog(success: true),
      );
    });
  }

  void _handleError(IAPError error) {
    AnalyticsService.maybeInstance?.track(
      'donation_failed',
      properties: {
        'product_id': _lastPurchaseProductId ?? 'unknown',
        'entry_point': _lastPurchaseProductId == null ? 'unattributed' : _entryPoint,
      },
    );
    _lastPurchaseProductId = null;
    Future.microtask(() {
      if (!mounted) return;
      showDialog(
        context: context,
        builder: (_) => const SupportPaymentDialog(success: false),
      );
    });
  }

  void _handleCancellation(PurchaseDetails purchaseDetails) {
    AnalyticsService.maybeInstance?.track(
      'donation_cancelled',
      properties: {
        'product_id': purchaseDetails.productID,
        'entry_point': _lastPurchaseProductId == purchaseDetails.productID
            ? _entryPoint
            : 'unattributed',
        'source_screen': 'donation_screen',
      },
    );
    _lastPurchaseProductId = null;
  }

  Map<String, String> getProductTitles(BuildContext context) {
    return {
      'tip_small_coffee': AppLocalizations.of(context)!.tipsmall,
      'tip_medium_coffee': AppLocalizations.of(context)!.tipmedium,
      'tip_large_coffee': AppLocalizations.of(context)!.tiplarge,
    };
  }

  @override
  void dispose() {
    PurchaseManager().setDeliverProductCallback(null);
    PurchaseManager().setPurchaseErrorCallback(null);
    PurchaseManager().setPurchaseCancelledCallback(null);
    super.dispose();
  }

  Future<void> _launchURL(
    String url, {
    LaunchMode mode = LaunchMode.externalApplication,
  }) async {
    try {
      if (await launchUrl(Uri.parse(url), mode: mode)) {
        return;
      }
    } catch (_) {
      // A missing handler and a rejected launch have the same recovery.
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(AppLocalizations.of(context)!.unexpectedErrorOccurred),
        ),
      );
    }
  }

  Future<void> _openExternalDonationLink({required bool monthly}) async {
    if (_openingExternalLink != null) return;
    final url = _externalDonationUrl(monthly);
    setState(() => _openingExternalLink = url);
    try {
      // Keep the browser launch in the original click, before any async work.
      final launch = _launchURL(url);
      final analytics = AnalyticsService.maybeInstance;
      analytics?.track(
        'donation_button_tapped',
        properties: {
          'product_id': monthly
              ? 'buymeacoffee_membership'
              : 'buymeacoffee_external',
          'entry_point': _entryPoint,
          'source_screen': 'donation_screen',
        },
      );
      unawaited(analytics?.flushNow());

      // Web can report success before the second tap of a double tap.
      await Future.wait([launch, Future<void>.delayed(kDoubleTapTimeout)]);
    } finally {
      if (mounted) setState(() => _openingExternalLink = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final productTitles = getProductTitles(context);
    final l10n = AppLocalizations.of(context)!;

    return Scaffold(
      appBar: AppBar(
        title: Semantics(
          identifier: 'supportDevelopmentTitle',
          child: AppBarTitle(
            text: l10n.supportdevtnx,
            icon: Icons.volunteer_activism_outlined,
          ),
        ),
        actions: [
          if (_usesStoreKit)
            PopupMenuButton<_SupportAction>(
              onSelected: (action) {
                switch (action) {
                  case _SupportAction.manage:
                    _launchURL('https://apps.apple.com/account/subscriptions');
                  case _SupportAction.restore:
                    _restore();
                }
              },
              itemBuilder: (context) {
                final l10n = AppLocalizations.of(context)!;
                return [
                  PopupMenuItem(
                    value: _SupportAction.manage,
                    child: Text(l10n.manageSubscriptions),
                  ),
                  PopupMenuItem(
                    value: _SupportAction.restore,
                    enabled: !_busy,
                    child: Text(l10n.restorePurchases),
                  ),
                ];
              },
            ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Semantics(
                identifier: 'supportDevelopmentMessage',
                child: Text(l10n.supportdevmsg),
              ),
              const SizedBox(height: 32),
              if (_usesStoreKit)
                _storeOptions(productTitles)
              else ...[
                for (final monthly in [true, false])
                  Padding(
                    padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                    child: Semantics(
                      identifier: monthly
                          ? 'monthlySupportButton'
                          : 'buyMeACoffeeButton',
                      child: AppElevatedButton(
                        label: monthly
                            ? l10n.monthlySupport
                            : l10n.oneTimeCoffee,
                        icon: monthly ? Icons.repeat : Icons.local_cafe,
                        isLoading:
                            _openingExternalLink ==
                            _externalDonationUrl(monthly),
                        onPressed: _openingExternalLink != null
                            ? null
                            : () => _openExternalDonationLink(monthly: monthly),
                        backgroundColor: Theme.of(context).colorScheme.surface,
                        foregroundColor: Theme.of(context).colorScheme.primary,
                      ),
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _storeOptions(Map<String, String> productTitles) {
    final l10n = AppLocalizations.of(context)!;
    final scheme = Theme.of(context).colorScheme;
    final ids = _monthly
        ? PurchaseManager.monthlyProducts
        : PurchaseManager.oneTimeProducts;
    return Column(
      children: [
        SegmentedButton<bool>(
          showSelectedIcon: false,
          expandedInsets: EdgeInsets.zero,
          style: SegmentedButton.styleFrom(
            selectedBackgroundColor: scheme.primary,
            selectedForegroundColor: scheme.onPrimary,
            backgroundColor: scheme.surfaceContainerHighest,
            foregroundColor: scheme.onSurfaceVariant,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadius.field),
            ),
          ),
          segments: [
            ButtonSegment(value: true, label: Text(l10n.monthlySupport)),
            ButtonSegment(value: false, label: Text(l10n.oneTimeCoffee)),
          ],
          selected: {_monthly},
          onSelectionChanged: (v) => setState(() => _monthly = v.single),
        ),
        const SizedBox(height: AppSpacing.base),
        if (_loading)
          const CircularProgressIndicator()
        else ...[
          for (final id in ids)
            if (_products[id] case final product?)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                child: _buildProductButton(product, productTitles),
              ),
          if (!ids.every(_products.containsKey)) ...[
            Text(l10n.supportStoreUnavailable),
            AppTextButton(label: l10n.retry, onPressed: _loadProducts),
          ],
        ],
        if (_monthly)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
            child: Text(
              l10n.monthlySupportDisclosure,
              style: AppTextStyles.caption,
              textAlign: TextAlign.center,
            ),
          ),
        Wrap(
          alignment: WrapAlignment.center,
          children: [
            AppTextButton(
              label: l10n.termsOfUse,
              textStyle: AppTextStyles.caption,
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
              isFullWidth: false,
              onPressed: () => _launchURL(
                'https://www.apple.com/legal/internet-services/itunes/dev/stdeula/',
                mode: LaunchMode.inAppBrowserView,
              ),
            ),
            AppTextButton(
              label: l10n.privacyPolicyTitle,
              textStyle: AppTextStyles.caption,
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
              isFullWidth: false,
              onPressed: () => _launchURL(
                'https://www.timer.coffee/app-privacy/',
                mode: LaunchMode.inAppBrowserView,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildProductButton(
    ProductDetails product,
    Map<String, String> productTitles,
  ) {
    Widget button = Semantics(
      identifier: 'productButton_${product.id}',
      child: AppElevatedButton(
        label: _monthly ? product.title : productTitles[product.id]!,
        detail: _monthly
            ? AppLocalizations.of(context)!.monthlySupportPrice(product.price)
            : product.price,
        icon: switch (product.id) {
          'support_aeropress_monthly' ||
          'tip_small_coffee' => Coffeico.aeropress,
          'support_pourover_monthly' ||
          'tip_medium_coffee' => Coffeico.hario_v60,
          'support_carafe_monthly' || 'tip_large_coffee' => Coffeico.chemex,
          _ => null,
        },
        onPressed: _busy ? null : () => _makePurchase(product),
        height: AppButton.heightLarge,
        backgroundColor: Theme.of(context).colorScheme.surface,
        foregroundColor: Theme.of(context).colorScheme.primary,
        padding: AppButton.paddingMedium,
      ),
    );

    if (product.id == 'tip_medium_coffee') {
      button = Semantics(
        identifier: 'featuredProductButton_${product.id}',
        child: Stack(
          alignment: Alignment.center,
          children: [
            button,
            Positioned(
              top: 0,
              right: 0,
              child: Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.secondary,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.star,
                  size: 10,
                  color: Theme.of(context).colorScheme.onSecondary,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return button;
  }
}
