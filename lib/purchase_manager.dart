import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:in_app_purchase/in_app_purchase.dart';

import 'services/analytics_service.dart';
import 'services/supporter_status_service.dart';
import 'utils/app_logger.dart';

enum PurchaseNotice { thanks, failed, restored, noSubscription, restoreFailed }

class _Request {
  _Request(this.productId, this.entryPoint);
  final String productId;
  final String entryPoint;
  bool ambiguous = false;
}

/// Owns the purchase stream for the lifetime of the app. A route may be
/// replaced while StoreKit is waiting for authorization.
class PurchaseManager extends ChangeNotifier {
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

  static final _singleton = PurchaseManager.forStore(
    !kIsWeb &&
            (defaultTargetPlatform == TargetPlatform.android ||
                defaultTargetPlatform == TargetPlatform.iOS ||
                defaultTargetPlatform == TargetPlatform.macOS)
        ? InAppPurchase.instance
        : null,
  );

  factory PurchaseManager() => _singleton;

  PurchaseManager.forStore(this._store) {
    _subscription = _store?.purchaseStream.listen(
      _handleUpdates,
      onError: _streamError,
    );
  }

  final InAppPurchase? _store;
  StreamSubscription<List<PurchaseDetails>>? _subscription;
  final _supporterStatus = SupporterStatusService();
  final _notices = Queue<PurchaseNotice>();
  final _seenTransactions = <String>{};
  final _requests = <String, List<_Request>>{};
  _Request? _active;
  Timer? _lockTimeout;
  Timer? _restoreGrace;
  bool _restoring = false;
  bool _restoredMonthly = false;
  bool _restoreReturned = false;

  bool get busy => _active != null || _restoring;
  bool get hasNotice => _notices.isNotEmpty;
  PurchaseNotice takeNotice() => _notices.removeFirst();

  Future<void> purchase(
    ProductDetails product, {
    required String entryPoint,
  }) async {
    if (busy || _store == null) return;
    final id = product.id;
    final tip = oneTimeProducts.contains(id);
    if (!tip && !monthlyProducts.contains(id)) {
      throw ArgumentError.value(id, 'product');
    }
    final request = _Request(id, entryPoint);
    final waiting = _requests[id] ??= [];
    // StoreKit does not echo the original tap. After a timeout, two requests
    // for the same product can no longer be distinguished. Count their
    // terminal events in order, without guessing either placement or
    // releasing the newer lock on the first update.
    if (waiting.isNotEmpty) {
      for (final previous in waiting) {
        previous.ambiguous = true;
      }
      request.ambiguous = true;
    }
    waiting.add(request);
    _active = request;
    // A deferred transaction can take hours. Release the controls after a
    // bounded wait but keep the attribution in memory for a late event.
    _lockTimeout = Timer(const Duration(minutes: 2), () {
      _active = null;
      notifyListeners();
    });
    notifyListeners();
    _track('donation_button_tapped', request);
    final param = PurchaseParam(productDetails: product);
    try {
      final started = tip
          ? await _store.buyConsumable(purchaseParam: param)
          : await _store.buyNonConsumable(purchaseParam: param);
      if (started) return; // Only the stream can confirm success.
    } catch (_) {
      // A platform call can fail after its stream event has arrived.
    }
    if (waiting.contains(request)) _finish(request, PurchaseStatus.error);
  }

  void _track(String event, _Request request) {
    AnalyticsService.maybeInstance?.track(
      event,
      properties: {
        'product_id': request.productId,
        'entry_point': request.ambiguous && event != 'donation_button_tapped'
            ? 'unattributed'
            : request.entryPoint,
        if (event == 'donation_button_tapped' || event == 'donation_cancelled')
          'source_screen': 'donation_screen',
      },
    );
  }

  void _finish(_Request request, PurchaseStatus status) {
    final waiting = _requests[request.productId]!;
    waiting.remove(request);
    if (waiting.isEmpty) _requests.remove(request.productId);
    if (request == _active) {
      _lockTimeout?.cancel();
      _active = null;
    }
    switch (status) {
      case PurchaseStatus.purchased:
        _track('donation_completed', request);
        _notices.add(PurchaseNotice.thanks);
      case PurchaseStatus.canceled:
        _track('donation_cancelled', request);
      case PurchaseStatus.error:
        _track('donation_failed', request);
        _notices.add(PurchaseNotice.failed);
      default:
        return;
    }
    notifyListeners();
  }

  Future<void> restore() async {
    if (busy || _store == null) return;
    _restoring = true;
    _restoreReturned = false;
    _restoredMonthly = false;
    final deadline = Timer(
      const Duration(seconds: 45),
      () => _finishRestore(PurchaseNotice.restoreFailed),
    );
    _lockTimeout = deadline;
    notifyListeners();
    try {
      await _store.restorePurchases();
    } catch (_) {
      if (_lockTimeout == deadline) {
        _finishRestore(PurchaseNotice.restoreFailed);
      }
      return;
    }
    if (!_restoring || _lockTimeout != deadline) return;
    _restoreReturned = true;
    if (_restoredMonthly) {
      _finishRestore(PurchaseNotice.restored);
      return;
    }
    // StoreKit 2 posts one callback per entitlement on the main queue.
    // The native method can return first, and an empty set sends no event.
    _restoreGrace = Timer(
      const Duration(seconds: 2),
      () => _finishRestore(PurchaseNotice.noSubscription),
    );
  }

  void _finishRestore(PurchaseNotice result) {
    if (!_restoring) return;
    _lockTimeout?.cancel();
    _restoreGrace?.cancel();
    _restoring = false;
    _notices.add(result);
    notifyListeners();
  }

  void _streamError(Object error) {
    if (_restoring) {
      _finishRestore(PurchaseNotice.restoreFailed);
    } else if (_active case final request?) {
      _finish(request, PurchaseStatus.error);
    }
  }

  // StoreKit 2 includes the transaction reason in localVerificationData.
  // Never send or persist the receipt. Older versions can omit the reason.
  bool _isRenewal(PurchaseDetails purchase) {
    final json = purchase.verificationData.localVerificationData;
    if (!json.startsWith('{')) return false;
    try {
      final data = jsonDecode(json);
      if (data is! Map) return false;
      final reason = data['transactionReason'];
      if (reason != null) return reason == 'RENEWAL';
      final original = data['originalTransactionId'];
      return original != null &&
          purchase.purchaseID != null &&
          original.toString() != purchase.purchaseID;
    } on FormatException {
      return false;
    }
  }

  void _handleUpdates(List<PurchaseDetails> updates) {
    for (final purchase in updates) {
      if (purchase.status == PurchaseStatus.pending) continue;
      try {
        final id = purchase.productID;
        final monthly = monthlyProducts.contains(id);
        if (_restoring && purchase.status == PurchaseStatus.error) {
          _finishRestore(PurchaseNotice.restoreFailed);
          continue;
        }
        if (!monthly && !oneTimeProducts.contains(id)) continue;
        final request = _requests[id]?.first;
        final tx = purchase.purchaseID;
        switch (purchase.status) {
          case PurchaseStatus.restored:
            if (tx != null && tx.isNotEmpty) _seenTransactions.add(tx);
            if (monthly) {
              unawaited(_supporterStatus.recordSupported());
              if (_restoring) _restoredMonthly = true;
            }
            continue;
          case PurchaseStatus.purchased:
            unawaited(_supporterStatus.recordSupported());
            if (tx != null && tx.isNotEmpty && !_seenTransactions.add(tx)) {
              continue;
            }
            if (monthly && _isRenewal(purchase)) continue;
          default:
            break;
        }
        // Unsolicited transactions (including launch replays) still update
        // supporter state and finish, but are never counted as a new tap.
        if (request != null) _finish(request, purchase.status);
      } finally {
        if (purchase.pendingCompletePurchase) {
          unawaited(_complete(purchase));
        }
      }
    }
    if (_restoring && _restoreReturned && _restoredMonthly) {
      _finishRestore(PurchaseNotice.restored);
    }
  }

  Future<void> _complete(PurchaseDetails purchase) async {
    try {
      await _store!.completePurchase(purchase);
    } catch (_) {
      // StoreKit may redeliver the transaction. Retry completion on replay
      // without emitting another thank-you or counting the payment twice.
      AppLogger.warning('Store purchase acknowledgement failed');
    }
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _lockTimeout?.cancel();
    _restoreGrace?.cancel();
    super.dispose();
  }
}
