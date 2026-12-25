import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:in_app_purchase/in_app_purchase.dart' as google_iap;
import 'package:amazon_iap/amazon_iap.dart' as amazon_iap;
import 'package:shared_preferences/shared_preferences.dart';

// 👇 تعريف المتغير محلياً (أو استورده من ملف الإعدادات إن وجد)
const bool kIsAmazon = true;

class ProPurchaseResult {
  final bool isSuccess;
  final String? message;
  const ProPurchaseResult(this.isSuccess, [this.message]);
}

class ProService {
  static const String proSku = 'pro_lifetime_149';
  static const String _prefKey = 'is_pro_user';

  // getters علشان مكتبة جوجل متتشغلش في نسخة أمازون
  static google_iap.InAppPurchase get _googleIap => google_iap.InAppPurchase.instance;
  static amazon_iap.AmazonIAP get _amazonIap => amazon_iap.AmazonIAP.instance;

  static Future<void>? _initFuture;
  static bool _buying = false; // في عملية شراء مستنية رد
  static final _purchaseController = StreamController<bool>.broadcast();

  static Stream<bool> get onPurchaseResult => _purchaseController.stream;

  static final _detailedController =
      StreamController<ProPurchaseResult>.broadcast();
  static final _entitlementController = StreamController<bool>.broadcast();
  static final ValueNotifier<String?> priceNotifier = ValueNotifier(null);

  static Stream<ProPurchaseResult> get onDetailedPurchaseResult =>
      _detailedController.stream;
  static Stream<bool> get onEntitlementChanged => _entitlementController.stream;

  static Future<bool> isAmazonProOwned() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool('iap_owned') ?? false;
  }

  static Future<void> refreshProductData() async {
    await init();
    if (!kIsAmazon) return;
    try {
      await _amazonIap.getProductData([proSku]);
    } catch (e) {
      debugPrint('Amazon product error: $e');
    }
  }

  /// يكتب البرو في Firestore علشان ميزات الأصدقاء تشتغل
  static Future<void> _syncToFirestore() async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null || !await isAmazonProOwned()) return;
      await FirebaseFirestore.instance.collection('users').doc(user.uid).set({
        'isPro': true,
        'proSource': 'amazon_iap',
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    } catch (e) {
      debugPrint('Pro sync error: $e');
    }
  }

  /// نادِها في main() أول ما التطبيق يفتح
  static Future<void> init() => _initFuture ??= _init();

  static Future<void> _init() async {
    try {
      if (!kIsAmazon) {
        _googleIap.purchaseStream.listen(_onGooglePurchases);
        return;
      }
      // لو سجل دخول بعد الشراء
      FirebaseAuth.instance.authStateChanges().listen((_) => _syncToFirestore());

      // الـ streams دي بتقبل listener واحد بس
      _amazonIap.onPurchaseResponse.listen(_onPurchase);
      _amazonIap.onPurchaseUpdatesResponse.listen(_onUpdates);
      _amazonIap.onProductDataResponse.listen((r) {
        debugPrint('Amazon products: ${r.requestStatus}, '
            'unavailable: ${r.unavailableSkus}');
        final price = r.productData[proSku]?.price;
        if (price != null) priceNotifier.value = price;
      });
      _amazonIap.onUserDataResponse.listen((r) {
        debugPrint('Amazon user: ${r.requestStatus}');
      });

      await _amazonIap.setup();
      await _amazonIap.getUserData();
      await _amazonIap.getProductData([proSku]);
      await _amazonIap.getPurchaseUpdates(true); // استرجاع المشتريات
    } catch (e) {
      debugPrint('IAP init error: $e');
    }
  }

  /// true معناها إن طلب الشراء اتبعت، والنتيجة بتيجي على onPurchaseResult
  static Future<bool> buyPro() async {
    await init();
    return kIsAmazon ? _buyAmazon() : _buyGoogle();
  }

  /// لزرار "استرجاع المشتريات"
  static Future<void> restorePurchases({bool reset = true}) async {
    await init();
    if (kIsAmazon) {
      await _amazonIap.getPurchaseUpdates(reset);
    } else {
      await _googleIap.restorePurchases();
    }
  }

  static Future<bool> _buyAmazon() async {
    try {
      _buying = true;
      await _amazonIap.purchase(proSku);
      return true;
    } catch (e) {
      _buying = false;
      debugPrint('Amazon buy error: $e');
      return false;
    }
  }

  static Future<void> _onPurchase(amazon_iap.PurchaseResponse r) async {
    debugPrint('Amazon purchase: ${r.requestStatus}');
    switch (r.requestStatus) {
      case amazon_iap.PurchaseRequestStatus.successful:
        final receipt = r.receipt;
        if (receipt != null && receipt.sku == proSku) {
          await _grant(receipt.receiptId);
        }
        break;
      case amazon_iap.PurchaseRequestStatus.alreadyPurchased:
        // مشتري قبل كده: استرجع الإيصال بدل ما تظهر خطأ
        await _amazonIap.getPurchaseUpdates(true);
        break;
      default:
        _finish(false);
    }
  }

  static Future<void> _onUpdates(amazon_iap.PurchaseUpdatesResponse r) async {
    if (r.requestStatus != amazon_iap.RequestStatus.successful) {
      if (_buying) _finish(false);
      _entitlementController.add(false);
      return;
    }
    final mine = r.receipts
        .whereType<amazon_iap.Receipt>()
        .where((x) => x.sku == proSku)
        .toList();
    final valid = mine.where((x) => !x.isCanceled && !x.isDeferred);

    if (valid.isNotEmpty) {
      await _grant(valid.first.receiptId);
    } else if (mine.any((x) => x.isCanceled)) {
      await _setPro(false); // تم استرداد الفلوس
    }

    if (r.hasMore) {
      await _amazonIap.getPurchaseUpdates(false);
    } else {
      final owned = await isAmazonProOwned();
      if (_buying && !owned) _finish(false);
      _entitlementController.add(owned);
    }
  }

  static Future<void> _grant(String receiptId) async {
    await _setPro(true);
    _finish(true);
    _entitlementController.add(true);
    _syncToFirestore(); // من غير await علشان النت البطيء
    await _amazonIap.notifyFulfillment(
        receiptId, amazon_iap.FulfillmentResult.fulfilled);
  }

  static void _finish(bool success) {
    _buying = false;
    _purchaseController.add(success);
    _detailedController.add(ProPurchaseResult(success));
  }

  static Future<bool> _buyGoogle() async {
    try {
      if (!await _googleIap.isAvailable()) return false;
      final response = await _googleIap.queryProductDetails({proSku});
      if (response.productDetails.isEmpty) return false;

      final param = google_iap.PurchaseParam(
          productDetails: response.productDetails.first);
      return await _googleIap.buyNonConsumable(purchaseParam: param);
    } catch (e) {
      debugPrint('Google buy error: $e');
      return false;
    }
  }

  static Future<void> _onGooglePurchases(
      List<google_iap.PurchaseDetails> list) async {
    for (final p in list) {
      if (p.productID == proSku &&
          (p.status == google_iap.PurchaseStatus.purchased ||
              p.status == google_iap.PurchaseStatus.restored)) {
        await _setPro(true);
        _finish(true);
      } else if (p.status == google_iap.PurchaseStatus.error ||
          p.status == google_iap.PurchaseStatus.canceled) {
        _finish(false);
      }
      if (p.pendingCompletePurchase) await _googleIap.completePurchase(p);
    }
  }

  static Future<void> _setPro(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    // مانلغيش برو جاي من كود تفعيل لو مفيش شراء أصلاً
    if (!value && !(prefs.getBool('iap_owned') ?? false)) return;
    await prefs.setBool('iap_owned', value);
    await prefs.setBool(_prefKey, value);
  }

  static Future<bool> isPro() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_prefKey) ?? false;
  }
}
