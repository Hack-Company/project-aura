/// Aura Plus: the subscription and the paid widgets, through the platform
/// stores (Google Play, App Store). Ready for launch: until the store
/// accounts and products exist, the store reports itself unavailable and
/// everything stays free.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:in_app_purchase/in_app_purchase.dart';

import 'secure_store.dart';

class AuraStore extends ChangeNotifier {
  AuraStore({InAppPurchase? iap}) : _iapOverride = iap;

  static final instance = AuraStore();

  /// Product ids to create in Play Console and App Store Connect.
  static const monthly = 'aura_plus_mensile';
  static const yearly = 'aura_plus_annuale';
  static const widgetPrefix = 'aura_widget_';
  static const _ownedKey = 'aura_store_owned';

  final InAppPurchase? _iapOverride;
  InAppPurchase get _iap => _iapOverride ?? InAppPurchase.instance;

  bool available = false;
  List<ProductDetails> products = const [];
  final Set<String> owned = {};
  String? message;
  StreamSubscription<List<PurchaseDetails>>? _sub;

  /// Windows, Linux and web have no store: Plus comes with the account at
  /// launch there.
  static bool get supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS);

  bool get plus => owned.contains(monthly) || owned.contains(yearly);
  bool ownsWidget(String id) => plus || owned.contains('$widgetPrefix$id');

  Future<void> init({Set<String> widgetIds = const {}}) async {
    final saved = await secureStorage.read(key: _ownedKey);
    if (saved != null && saved.isNotEmpty) owned.addAll(saved.split(','));
    if (!supported) return notifyListeners();
    try {
      available = await _iap.isAvailable();
      if (!available) return notifyListeners();
      _sub ??= _iap.purchaseStream.listen(_onPurchases, onError: (_) {});
      final res = await _iap.queryProductDetails({
        monthly,
        yearly,
        for (final w in widgetIds) '$widgetPrefix$w',
      });
      products = res.productDetails;
      if (products.isEmpty) {
        message = 'Gli abbonamenti arriveranno con il lancio.';
      }
    } catch (_) {
      available = false;
    }
    notifyListeners();
  }

  /// Subscriptions and widgets are both non-consumables for the plugin.
  Future<void> buy(ProductDetails p) =>
      _iap.buyNonConsumable(purchaseParam: PurchaseParam(productDetails: p));

  Future<void> restore() => _iap.restorePurchases();

  Future<void> _onPurchases(List<PurchaseDetails> list) async {
    for (final p in list) {
      switch (p.status) {
        case PurchaseStatus.purchased:
        case PurchaseStatus.restored:
          // Receipts are checked by the EU gateway at launch; until then
          // the store's word is trusted on the device.
          owned.add(p.productID);
          message = 'Grazie! Attivato.';
        case PurchaseStatus.error:
          message = 'Acquisto non riuscito: ${p.error?.message ?? ''}';
        case PurchaseStatus.canceled:
          message = null;
        case PurchaseStatus.pending:
          message = 'In attesa di conferma dallo store…';
      }
      if (p.pendingCompletePurchase) await _iap.completePurchase(p);
    }
    await secureStorage.write(key: _ownedKey, value: owned.join(','));
    notifyListeners();
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}
