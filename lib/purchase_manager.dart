// purchase_manager.dart
import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:in_app_purchase/in_app_purchase.dart';

import 'services/supporter_status_service.dart';

typedef DeliverProductCallback = void Function(PurchaseDetails details);
typedef PurchaseErrorCallback = void Function(IAPError error);
typedef PurchaseCancelledCallback = void Function(PurchaseDetails details);

class PurchaseManager {
  static const monthlyProducts = {
    'support_aeropress_monthly',
    'support_pourover_monthly',
    'support_carafe_monthly',
  };
  static const oneTimeProducts = {
    'tip_small_coffee',
    'tip_medium_coffee',
    'tip_large_coffee',
  };
  String? _requestedSubscription;
  final SupporterStatusService _supporterStatus = SupporterStatusService();

  static final PurchaseManager _singleton = PurchaseManager._internal();
  StreamSubscription<List<PurchaseDetails>>? _purchaseSubscription;
  DeliverProductCallback? onProductDelivered;
  PurchaseErrorCallback? onPurchaseError;
  PurchaseCancelledCallback? onPurchaseCancelled;

  factory PurchaseManager() {
    return _singleton;
  }

  PurchaseManager._internal() {
    _initialize();
  }

  static bool get _isSupportedPlatform {
    if (kIsWeb) {
      return false;
    }
    final platform = defaultTargetPlatform;
    return platform == TargetPlatform.android ||
        platform == TargetPlatform.iOS ||
        platform == TargetPlatform.macOS;
  }

  bool get isSupported => _isSupportedPlatform;

  void _initialize() {
    if (!_isSupportedPlatform) {
      return;
    }

    final Stream<List<PurchaseDetails>> purchaseUpdates =
        InAppPurchase.instance.purchaseStream;
    _purchaseSubscription = purchaseUpdates.listen(_listenToPurchaseUpdated);
  }

  Future<bool> purchase(ProductDetails product) async {
    final param = PurchaseParam(productDetails: product);
    if (oneTimeProducts.contains(product.id)) {
      return InAppPurchase.instance.buyConsumable(purchaseParam: param);
    }
    if (!monthlyProducts.contains(product.id)) {
      throw ArgumentError.value(product.id, 'product');
    }
    _requestedSubscription = product.id;
    try {
      final started = await InAppPurchase.instance.buyNonConsumable(
        purchaseParam: param,
      );
      if (!started) _requestedSubscription = null;
      return started;
    } catch (_) {
      _requestedSubscription = null;
      rethrow;
    }
  }

  void _listenToPurchaseUpdated(List<PurchaseDetails> purchaseDetailsList) {
    for (var purchaseDetails in purchaseDetailsList) {
      final requestedSubscription =
          _requestedSubscription == purchaseDetails.productID;
      if (requestedSubscription &&
          purchaseDetails.status != PurchaseStatus.pending) {
        _requestedSubscription = null;
      }
      // A completed or restored purchase marks this install as having
      // supported the app. Written before delivery, fire-and-forget, so it
      // does not depend on a screen being registered or delay purchase
      // handling. A restored purchase sets the flag and nothing else: it
      // still fires no screen callback.
      if (purchaseDetails.status == PurchaseStatus.purchased ||
          purchaseDetails.status == PurchaseStatus.restored) {
        unawaited(_supporterStatus.recordSupported());
      }
      if (purchaseDetails.status == PurchaseStatus.purchased) {
        // Renewals can arrive on launch. Only thank the user for a subscription
        // they just requested; restore and renewal events are not new tips.
        if (!monthlyProducts.contains(purchaseDetails.productID) ||
            requestedSubscription) {
          onProductDelivered?.call(purchaseDetails);
        }
      } else if (purchaseDetails.status == PurchaseStatus.error) {
        onPurchaseError?.call(
          purchaseDetails.error ??
              IAPError(
                source: 'unknown',
                code: 'unknown_error',
                message: 'An unknown purchase error occurred.',
              ),
        );
      } else if (purchaseDetails.status == PurchaseStatus.canceled) {
        onPurchaseCancelled?.call(purchaseDetails);
      }

      // Call completePurchase for every purchase
      if (purchaseDetails.pendingCompletePurchase) {
        InAppPurchase.instance.completePurchase(purchaseDetails);
      }
    }
  }

  void setDeliverProductCallback(DeliverProductCallback? callback) {
    onProductDelivered = callback;
  }

  void setPurchaseErrorCallback(PurchaseErrorCallback? callback) {
    onPurchaseError = callback;
  }

  void setPurchaseCancelledCallback(PurchaseCancelledCallback? callback) {
    onPurchaseCancelled = callback;
  }

  @visibleForTesting
  void processPurchaseUpdatesForTesting(List<PurchaseDetails> details) {
    _listenToPurchaseUpdated(details);
  }

  void dispose() {
    _purchaseSubscription?.cancel();
  }
}
