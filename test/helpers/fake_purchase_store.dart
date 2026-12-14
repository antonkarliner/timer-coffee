import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';

class FakePurchaseStore extends Fake implements InAppPurchase {
  final updates = StreamController<List<PurchaseDetails>>.broadcast();
  final purchases = <String>[];
  final completed = <PurchaseDetails>[];
  int restores = 0;
  bool completeFails = false;
  Future<bool> Function()? start;
  Future<void> Function()? restore;

  @override
  Stream<List<PurchaseDetails>> get purchaseStream => updates.stream;

  @override
  Future<bool> buyConsumable({
    required PurchaseParam purchaseParam,
    bool autoConsume = true,
  }) async {
    purchases.add(purchaseParam.productDetails.id);
    return start == null ? true : await start!();
  }

  @override
  Future<bool> buyNonConsumable({required PurchaseParam purchaseParam}) =>
      buyConsumable(purchaseParam: purchaseParam);

  @override
  Future<void> restorePurchases({String? applicationUserName}) async {
    restores++;
    await restore?.call();
  }

  @override
  Future<void> completePurchase(PurchaseDetails purchase) async {
    completed.add(purchase);
    if (completeFails) throw StateError('store unavailable');
  }
}

ProductDetails product(String id) => ProductDetails(
  id: id,
  title: id,
  description: '',
  price: '€3',
  rawPrice: 3,
  currencyCode: 'EUR',
);

PurchaseDetails transaction(
  String id,
  PurchaseStatus status, {
  String? reference,
  String data = '',
  bool needsCompletion = false,
}) => PurchaseDetails(
  productID: id,
  purchaseID: reference,
  verificationData: PurchaseVerificationData(
    localVerificationData: data,
    serverVerificationData: '',
    source: 'test',
  ),
  transactionDate: null,
  status: status,
)..pendingCompletePurchase = needsCompletion;
