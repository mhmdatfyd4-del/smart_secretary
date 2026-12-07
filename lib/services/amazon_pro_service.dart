import 'package:flutter_inapp_purchase/flutter_inapp_purchase.dart';

class AmazonProService {
  static const String proSku = 'pro_lifetime_149';

  static Future<bool> buyPro() async {
    try {
      await FlutterInappPurchase.instance.initConnection();
      final products = await FlutterInappPurchase.instance.fetchProducts(
        skus: [proSku],
      );
      if (products.isEmpty) return false;
      await FlutterInappPurchase.instance.requestPurchase(
        request: RequestPurchase(
          skus: [proSku],
          type: PurchaseType.inapp,
        ),
      );
      return true;
    } catch (e) {
      return false;
    }
  }
}
