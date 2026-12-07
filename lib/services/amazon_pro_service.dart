import 'package:flutter_inapp_purchase/flutter_inapp_purchase.dart';

class AmazonProService {
  static const String proSku = 'pro_lifetime_149';

  static Future<bool> buyPro() async {
    try {
      await FlutterInappPurchase.instance.initConnection();
      await FlutterInappPurchase.instance.requestPurchase(proSku);
      return true;
    } catch (e) {
      return false;
    }
  }
}
