import 'dart:math';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class SecretCodeGenerator extends StatefulWidget {
  const SecretCodeGenerator({super.key});

  @override
  State<SecretCodeGenerator> createState() => _SecretCodeGeneratorState();
}

class _SecretCodeGeneratorState extends State<SecretCodeGenerator> {
  String? lastCode;
  bool loading = false;

  // دالة توليد 6 حروف عشوائية
  String _randomLetters() {
    const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ';
    final r = Random();
    return List.generate(6, (_) => chars[r.nextInt(26)]).join();
  }

  Future<void> _generate() async {
    setState(() => loading = true);
    try {
      final now = DateTime.now();
      // تكوين الشهر والسنة (مثال: ديسمبر 2026 هيبقى 1226)
      final mmYY = '${now.month.toString().padLeft(2, '0')}${(now.year % 100).toString().padLeft(2, '0')}';
      final firestore = FirebaseFirestore.instance;

      // 1. قراءة آخر serial من بره الـ Transaction (عشان نتجنب مشاكل التايبس والـ Query)
      final snap = await firestore
          .collection('activation_codes')
          .where('monthTag', isEqualTo: mmYY)
          .orderBy('serial', descending: true)
          .limit(1)
          .get();

      // البداية من 1 لو مفيش أكواد في الشهر ده
      int nextSerial = snap.docs.isEmpty
          ? 1
          : (snap.docs.first.data()['serial'] as int) + 1;

      String generatedCode = '';
      bool success = false;
      int attempts = 0;

      // 2. بنحاول نولد الكود (لو حصل تصادم نزود الرقم ونحاول تاني لحد 3 مرات)
      while (!success && attempts < 3) {
        generatedCode = '${_randomLetters()}-$mmYY-${nextSerial.toString().padLeft(3, '0')}';
        final docRef = firestore.collection('activation_codes').doc(generatedCode);

        // Transaction بسيط بيتأكد إن الكود مش موجود وبيكتبه
        final isCreated = await firestore.runTransaction<bool>((tx) async {
          final docSnap = await tx.get(docRef);
          if (docSnap.exists) return false; // لو الكود موجود، نرجع false

          tx.set(docRef, {
            'isActive':   true,
            'usedCount':  0,
            'maxDevices': 3,
            'serial':     nextSerial,
            'monthTag':   mmYY,
            'createdAt':  FieldValue.serverTimestamp(),
          });
          return true;
        });

        if (isCreated) {
          success = true;
          if (!mounted) return;
          setState(() => lastCode = generatedCode);
        } else {
          nextSerial++; // لو الكود موجود صدفة، نزود الرقم ونعيد المحاولة
          attempts++;
        }
      }

      if (!success) throw 'حدث خطأ في التوليد، يرجى المحاولة.';

    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('خطأ: $e'), backgroundColor: Colors.red),
      );
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('توليد كود سري')),
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (lastCode != null) ...[
              SelectableText(
                lastCode!,
                style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 10),
              ElevatedButton(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: lastCode!));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('تم نسخ الكود بنجاح')),
                  );
                },
                child: const Text('نسخ الكود'),
              ),
              const SizedBox(height: 30),
            ],
            ElevatedButton(
              onPressed: loading ? null : _generate,
              child: Text(loading ? 'جار التوليد...' : 'ولّد كود جديد'),
            ),
          ],
        ),
      ),
    );
  }
}
