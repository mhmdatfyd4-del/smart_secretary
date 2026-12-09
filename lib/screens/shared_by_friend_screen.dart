import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import '../services/social_sync_service.dart';

class SharedByFriendViewScreen extends StatefulWidget {
  final String ownerUid;
  final String ownerName;

  const SharedByFriendViewScreen({super.key, required this.ownerUid, required this.ownerName});

  @override
  State<SharedByFriendViewScreen> createState() => _SharedByFriendViewScreenState();
}

class _SharedByFriendViewScreenState extends State<SharedByFriendViewScreen> with SingleTickerProviderStateMixin {
  late final TabController _tab;

  @override
  void initState() {
    super.initState();
    _tab = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    _tab.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final myUid = FirebaseAuth.instance.currentUser?.uid ?? '';
    return Scaffold(
      appBar: AppBar(
        title: Text('ما شاركه ${widget.ownerName}'),
        bottom: TabBar(controller: _tab, tabs: const [Tab(text: 'التقويم'), Tab(text: 'اليوميات')]),
      ),
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: FirebaseFirestore.instance.collection('share_permissions').doc(widget.ownerUid).collection('friends').doc(myUid).snapshots(),
        builder: (context, permSnap) {
          final cfg = FriendShareConfig.fromMap(widget.ownerUid, permSnap.data?.data());
          return TabBarView(controller: _tab, children: [_buildCalendarTab(cfg), _buildDiariesTab(cfg)]);
        },
      ),
    );
  }

  Widget _buildCalendarTab(FriendShareConfig cfg) {
    if (cfg.calendarMode == AccessPermission.none) return const Center(child: Text('لا توجد صلاحية لعرض التقويم'));
    final canWrite = cfg.calendarMode == AccessPermission.write;

    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance.collection('shared_data').doc(widget.ownerUid).collection('calendar').doc('tasks').collection('items').snapshots(),
      builder: (context, snap) {
        if (!snap.hasData) return const Center(child: CircularProgressIndicator());
        final docs = snap.data!.docs;
        return Scaffold(
          floatingActionButton: canWrite ? FloatingActionButton(child: const Icon(Icons.add), onPressed: () => _showAddOrEditTaskDialog(canWrite: true)) : null,
          body: ListView.builder(
            itemCount: docs.length,
            itemBuilder: (context, idx) {
              final doc = docs[idx];
              final data = doc.data();
              return ListTile(
                title: Text(data['title']?.toString() ?? 'مهمة'),
                subtitle: Text(data['done'] == true ? 'مكتملة' : 'قيد التنفيذ'),
                onTap: canWrite ? () => _showAddOrEditTaskDialog(canWrite: true, docId: doc.id, existingData: data) : null,
              );
            },
          ),
        );
      },
    );
  }

  Future<void> _showAddOrEditTaskDialog({required bool canWrite, String? docId, Map<String, dynamic>? existingData}) async {
    if (!canWrite) return;
    final ctrl = TextEditingController(text: existingData?['title']?.toString() ?? '');
    bool alarmEnabled = existingData?['alarmEnabled'] == true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(docId == null ? 'إضافة مهمة مشتركة' : 'تعديل مهمة مشتركة'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: ctrl, decoration: const InputDecoration(labelText: 'عنوان المهمة')),
              SwitchListTile(title: const Text('ضبط منبه بعد دقيقة'), value: alarmEnabled, onChanged: (v) => setLocal(() => alarmEnabled = v)),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ')),
          ],
        ),
      ),
    );
    if (ok != true || ctrl.text.trim().isEmpty) return;

    final id = docId ?? 'task_${DateTime.now().millisecondsSinceEpoch}';
    
    // 👈 التعديل هنا: إضافة try-catch
    try {
      await SocialSyncService.instance.upsertSharedItemFromFriend(
        ownerUid: widget.ownerUid,
        collectionPath: 'calendar/tasks/items',
        itemId: id,
        data: {
          'id': id, 'title': ctrl.text.trim(), 'dateMs': existingData?['dateMs'] ?? DateTime.now().millisecondsSinceEpoch,
          'done': existingData?['done'] ?? false, 'alarmEnabled': alarmEnabled,
        },
        changeSummary: 'تحديث مهمة: ${ctrl.text.trim()}',
        alarmTime: alarmEnabled ? DateTime.now().add(const Duration(minutes: 1)) : null,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم حفظ المهمة بنجاح')));
      }
    } catch (e) {
      if (mounted) {
        if (e.toString().contains('PRO_REQUIRED')) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('عذراً، إضافة المنبهات والمهام للأصدقاء متاحة لنسخة البرو فقط.'), backgroundColor: Colors.red),
          );
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('حدث خطأ أثناء حفظ المهمة.'), backgroundColor: Colors.red),
          );
        }
      }
    }
  }

  Widget _buildDiariesTab(FriendShareConfig cfg) {
    if (cfg.diaryMode == AccessPermission.none) return const Center(child: Text('لا توجد صلاحية لعرض اليوميات'));
    final canWrite = cfg.diaryMode == AccessPermission.write;

    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance.collection('shared_data').doc(widget.ownerUid).collection('diaries').snapshots(),
      builder: (context, snap) {
        if (!snap.hasData) return const Center(child: CircularProgressIndicator());
        final docs = snap.data!.docs;
        return ListView.builder(
          itemCount: docs.length,
          itemBuilder: (context, idx) {
            final doc = docs[idx];
            final data = doc.data();
            final title = data['title']?.toString() ?? 'يومية';
            final content = data['content']?.toString() ?? '';
            return ListTile(
              title: Text(title),
              subtitle: Text(content, maxLines: 2, overflow: TextOverflow.ellipsis),
              onTap: () => showDialog(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: Text(title),
                  content: Text(content),
                  actions: [
                    if (canWrite)
                      TextButton(
                        onPressed: () async {
                          Navigator.pop(ctx);
                          // 👈 التعديل هنا كمان
                          try {
                            await SocialSyncService.instance.upsertSharedItemFromFriend(
                              ownerUid: widget.ownerUid, collectionPath: 'diaries', itemId: doc.id,
                              data: {'title': title, 'content': content}, changeSummary: 'مراجعة يومية: $title',
                            );
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم إرسال التنبيه')));
                            }
                          } catch (e) {
                            if (mounted) {
                              if (e.toString().contains('PRO_REQUIRED')) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(content: Text('عذراً، هذه الميزة متاحة لنسخة البرو فقط.'), backgroundColor: Colors.red),
                                );
                              }
                            }
                          }
                        },
                        child: const Text('إرسال تنبيه تعديل'),
                      ),
                    TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق')),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}
