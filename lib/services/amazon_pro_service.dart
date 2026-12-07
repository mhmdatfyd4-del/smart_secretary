import 'package:amazon_iap/amazon_iap.dart';

class AmazonProService {
  static const String proSku = 'pro_lifetime_149';

  static Future<bool> buyPro() async {
    try {
      final response = await AmazonIAP.instance.purchase(proSku);
      return response != null;
    } catch (e) {
      return false;
    }
  }
}
