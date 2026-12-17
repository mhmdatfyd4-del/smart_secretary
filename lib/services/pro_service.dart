import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:in_app_purchase/in_app_purchase.dart' as google_iap;
import 'package:amazon_iap/amazon_iap.dart' as amazon_iap;
import 'package:shared_preferences/shared_preferences.dart';

class ProService {
  static const String proSku = 'pro_lifetime_149';
  static const String _prefKey = 'is_pro_user';

  static final google_iap.InAppPurchase _googleIap = google_iap.InAppPurchase.instance;
  static final amazon_iap.AmazonIAP _amazonIap = amazon_iap.AmazonIAP.instance;

  static bool _amazonInitialized = false;
  static final _purchaseController = StreamController<bool>.broadcast();

  // هذا هو الـ Stream الذي ينتظره main.dart
  static Stream<bool> get onPurchaseResult => _purchaseController.stream;

  // هذه هي الدالة التي يستدعيها main.dart
  static Future<void> init() async {
    if (kIsAmazon && !_amazonInitialized) {
      try {
        await _amazonIap.setup(); // التهيئة الصحيحة حسب وثائق الحزمة
        _amazonInitialized = true;

        // الاستماع لردود أمازون (onPurchaseResponse هو الاسم الصحيح)
        _amazonIap.onPurchaseResponse.listen((event) {
          if (event.requestStatus == amazon_iap.RequestStatus.successful) {
            _markPro().then((_) => _purchaseController.add(true));
          } else if (event.requestStatus == amazon_iap.RequestStatus.failed) {
            _purchaseController.add(false);
          }
        });
      } catch (e) {
        debugPrint('Amazon IAP init error: $e');
      }
    }
  }

  static Future<bool> buyPro() async {
    return kIsAmazon ? await _buyAmazon() : await _buyGoogle();
  }

  static Future<bool> _buyAmazon() async {
    try {
      if (!_amazonInitialized) await init();
      await _amazonIap.getProductData({proSku});
      await _amazonIap.purchase(proSku);
      return true;
    } catch (e) {
      debugPrint('Amazon buy error: $e');
      return false;
    }
  }

  static Future<bool> _buyGoogle() async {
    try {
      final available = await _googleIap.isAvailable();
      if (!available) return false;
      final response = await _googleIap.queryProductDetails({proSku});
      if (response.productDetails.isEmpty) return false;

      final param = google_iap.PurchaseParam(productDetails: response.productDetails.first);
      final result = await _googleIap.buyNonConsumable(purchaseParam: param);
      if (result) await _markPro();
      return result;
    } catch (e) {
      debugPrint('Google buy error: $e');
      return false;
    }
  }

  static Future<void> _markPro() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefKey, true);
  }

  static Future<bool> isPro() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_prefKey) ?? false;
  }
}
