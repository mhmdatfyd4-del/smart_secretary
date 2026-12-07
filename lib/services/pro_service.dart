import 'package:in_app_purchase/in_app_purchase.dart';

class ProService {
  static const String proSku = 'pro_lifetime_149';
  static final InAppPurchase _iap = InAppPurchase.instance;

  static Future<bool> buyPro() async {
    try {
      final available = await _iap.isAvailable();
      if (!available) return false;

      final response = await _iap.queryProductDetails({proSku});
      if (response.productDetails.isEmpty) return false;

      final purchaseParam = PurchaseParam(
        productDetails: response.productDetails.first,
      );
      return await _iap.buyNonConsumable(purchaseParam: purchaseParam);
    } catch (e) {
      return false;
    }
  }

  static Future<bool> isPro() async {
    try {
      await _iap.restorePurchases();
      return false;
    } catch (e) {
      return false;
    }
  }
}
