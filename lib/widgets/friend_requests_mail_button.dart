import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/pro_service.dart';

class FriendRequestsMailButton extends StatefulWidget {
  final VoidCallback onPressed;

  const FriendRequestsMailButton({super.key, required this.onPressed});

  @override
  State<FriendRequestsMailButton> createState() => _FriendRequestsMailButtonState();
}

class _FriendRequestsMailButtonState extends State<FriendRequestsMailButton> {
  bool _isPro = false;
  bool _isLoading = true;
  StreamSubscription<bool>? _proSub;

  @override
  void initState() {
    super.initState();
    _checkProStatus();
    _proSub = ProService.onEntitlementChanged.listen((isPro) {
      if (mounted) {
        setState(() {
          _isPro = isPro;
          _isLoading = false;
        });
      }
    });
  }

  @override
  void dispose() {
    _proSub?.cancel();
    super.dispose();
  }

  Future<void> _checkProStatus() async {
    final prefs = await SharedPreferences.getInstance();
    final isAmazonPro = await ProService.isAmazonProOwned();
    if (mounted) {
      setState(() {
        _isPro = isAmazonPro || (prefs.getBool('is_pro_user') ?? false);
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return IconButton(icon: const Icon(Icons.mail_outline), onPressed: widget.onPressed);

    final stream = FirebaseFirestore.instance
        .collection('friend_requests')
        .where('toUid', isEqualTo: uid)
        .where('status', isEqualTo: 'pending')
        .snapshots();

    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: stream,
      builder: (context, snapshot) {
        final count = snapshot.data?.docs.length ?? 0;
        return IconButton(
          onPressed: widget.onPressed,
          icon: Stack(
            clipBehavior: Clip.none,
            children: [
              const Icon(Icons.mail_outline),

              // شارة PRO نصية صغيرة جداً (تظهر فقط لو المستخدم مش برو)
              if (!_isPro && !_isLoading)
                const Positioned(
                  bottom: -7,
                  right: -8,
                  child: Text(
                    'PRO',
                    style: TextStyle(
                      color: Color(0xFFD4AF37),
                      fontSize: 8,
                      fontWeight: FontWeight.w900,
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                ),

              // عداد الإشعارات
              if (count > 0)
                Positioned(
                  right: -4,
                  top: -4,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                    decoration: BoxDecoration(color: Colors.red, borderRadius: BorderRadius.circular(10)),
                    constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
                    child: Text(
                      '$count',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
