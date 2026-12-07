import 'package:amazon_in_app_purchase/amazon_in_app_purchase.dart';

class AmazonProService {
  static const String proSku = 'pro_lifetime_149';

  static Future<bool> buyPro() async {
    try {
      final amazon = AmazonInAppPurchase();
      await amazon.purchase(proSku);
      return true;
    } catch (e) {
      return false;
    }
  }
}
