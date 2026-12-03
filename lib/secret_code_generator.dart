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
      final mmYY = '${now.month.toString().padLeft(2, '0')}${(now.year % 100).toString().padLeft(2, '0')}'; // 1226

      // نجيب اخر رقم اتعمل في نفس الشهر
      final snap = await FirebaseFirestore.instance
          .collection('pro_codes')
          .where('monthTag', isEqualTo: mmYY)
          .orderBy('serial', descending: true)
          .limit(1)
          .get();

      // التعديل هنا: بنبدأ من 011 عشان تكمل بعد الـ 10 القديمة
      int nextSerial = 11;
      if (snap.docs.isNotEmpty) {
        nextSerial = (snap.docs.first.data()['serial'] as int) + 1;
      }

      final code = '${_randomLetters()}-$mmYY-${nextSerial.toString().padLeft(3, '0')}';

      await FirebaseFirestore.instance.collection('pro_codes').doc(code).set({
        'isActive': true,
        'usedCount': 0,
        'maxDevices': 3,
        'serial': nextSerial,
        'monthTag': mmYY,
        'createdAt': FieldValue.serverTimestamp(),
      });

      setState(() => lastCode = code);
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('خطأ: $e')));
    }
    setState(() => loading = false);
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
                onPressed: () => Clipboard.setData(ClipboardData(text: lastCode!)),
                child: const Text('نسخ'),
              ),
              const SizedBox(height: 30),
            ],
            ElevatedButton(
              onPressed: loading ? null : _generate,
              child: Text(loading ? 'جار التوليد...' : 'ولّد كود واحد'),
            ),
          ],
        ),
      ),
    );
  }
}
