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

  String _randomLetters() {
    const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ';
    final r = Random();
    return List.generate(6, (_) => chars[r.nextInt(26)]).join();
  }

  Future<void> _generate() async {
    setState(() => loading = true);
    try {
      final now = DateTime.now();
      final mmYY = '${now.month.toString().padLeft(2, '0')}${(now.year % 100).toString().padLeft(2, '0')}';
      final firestore = FirebaseFirestore.instance;

      final code = await firestore.runTransaction<String>((tx) async {
        // 1. نجيب آخر serial اتسجل في نفس الشهر
        final q = firestore
            .collection('activation_codes')
            .where('monthTag', isEqualTo: mmYY)
            .orderBy('serial', descending: true)
            .limit(1);
        
        final snap = await tx.get(q);
        
        // البداية من 1
        final nextSerial = snap.docs.isEmpty
            ? 1
            : (snap.docs.first.data()['serial'] as int) + 1;

        // 2. نولّد الكود
        final generated = '${_randomLetters()}-$mmYY-${nextSerial.toString().padLeft(3, '0')}';
        final docRef = firestore.collection('activation_codes').doc(generated);

        // 3. نتأكد إنه مش موجود بالصدفة
        final existing = await tx.get(docRef);
        if (existing.exists) throw 'COLLISION';

        // 4. نكتب الوثيقة
        tx.set(docRef, {
          'isActive':   true,
          'usedCount':  0,
          'maxDevices': 3,
          'serial':     nextSerial,
          'monthTag':   mmYY,
          'createdAt':  FieldValue.serverTimestamp(),
        });
        return generated;
      });

      if (!mounted) return;
      setState(() => lastCode = code);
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
              SelectableText(lastCode!, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
              const SizedBox(height: 10),
              ElevatedButton(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: lastCode!));
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم النسخ')));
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
