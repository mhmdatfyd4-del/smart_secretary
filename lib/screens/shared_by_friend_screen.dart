import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../services/social_sync_service.dart';

class SharedByFriendViewScreen extends StatefulWidget {
  final String ownerUid;
  final String ownerName;

  const SharedByFriendViewScreen({super.key, required this.ownerUid, required this.ownerName});

  @override
  State<SharedByFriendViewScreen> createState() => _SharedByFriendViewScreenState();
}

class _SharedByFriendViewScreenState extends State<SharedByFriendViewScreen>
    with SingleTickerProviderStateMixin {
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

  String _formatDateMs(dynamic rawMs) {
    final dt = SocialSyncService.parseDateSafe(rawMs);
    if (dt == null) return '';
    return DateFormat('yyyy/MM/dd hh:mm a', 'ar').format(dt);
  }

  @override
  Widget build(BuildContext context) {
    final myUid = FirebaseAuth.instance.currentUser?.uid ?? '';
    return Scaffold(
      appBar: AppBar(
        title: Text('ما شاركه ${widget.ownerName}'),
        bottom: TabBar(
          controller: _tab,
          tabs: const [Tab(text: 'التقويم'), Tab(text: 'اليوميات')],
        ),
      ),
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: FirebaseFirestore.instance
            .collection('share_permissions')
            .doc(widget.ownerUid)
            .collection('friends')
            .doc(myUid)
            .snapshots(),
        builder: (context, permSnap) {
          final cfg = FriendShareConfig.fromMap(widget.ownerUid, permSnap.data?.data());
          return TabBarView(
            controller: _tab,
            children: [_buildCalendarTab(cfg), _buildDiariesTab(cfg)],
          );
        },
      ),
    );
  }

  Widget _buildCalendarTab(FriendShareConfig cfg) {
    if (cfg.calendarMode == AccessPermission.none) {
      return const Center(child: Text('لا توجد صلاحية لعرض التقويم'));
    }
    final canWrite = cfg.calendarMode == AccessPermission.write;
    final calBase = FirebaseFirestore.instance
        .collection('shared_data')
        .doc(widget.ownerUid)
        .collection('calendar');

    return Scaffold(
      floatingActionButton: canWrite
          ? FloatingActionButton(
              child: const Icon(Icons.add),
              onPressed: () => _showAddOrEditTaskDialog(canWrite: true),
            )
          : null,
      body: ListView(
        padding: const EdgeInsets.only(bottom: 80),
        children: [
          _buildSectionHeader('المهام والمنبهات', Icons.task_alt),
          StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: calBase.doc('tasks').collection('items').snapshots(),
            builder: (context, snap) {
              if (!snap.hasData) {
                return const Padding(
                  padding: EdgeInsets.all(16),
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              final docs = snap.data!.docs;
              if (docs.isEmpty) {
                return const ListTile(
                  title: Text('لا توجد مهام مشتركة', style: TextStyle(color: Colors.grey)),
                );
              }
              return Column(
                children: docs.map((doc) {
                  final data = doc.data();
                  final formattedDate = _formatDateMs(data['dateMs']);
                  final hasAlarm = data['alarmEnabled'] == true;
                  final status = data['done'] == true ? 'مكتملة' : 'قيد التنفيذ';
                  final subtitle = formattedDate.isNotEmpty ? '$status • $formattedDate' : status;
                  return ListTile(
                    leading: Icon(
                      data['done'] == true ? Icons.check_circle : Icons.radio_button_unchecked,
                      color: data['done'] == true ? Colors.green : null,
                    ),
                    title: Text(data['title']?.toString() ?? 'مهمة'),
                    subtitle: Text(subtitle),
                    trailing: hasAlarm ? const Icon(Icons.alarm, color: Colors.amber) : null,
                    onTap: canWrite
                        ? () => _showAddOrEditTaskDialog(
                              canWrite: true,
                              docId: doc.id,
                              existingData: data,
                            )
                        : null,
                  );
                }).toList(),
              );
            },
          ),
          _buildSectionHeader('الجدول الأسبوعي', Icons.calendar_view_week),
          StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: calBase.doc('schedules').collection('items').snapshots(),
            builder: (context, snap) {
              if (!snap.hasData) return const SizedBox.shrink();
              final docs = snap.data!.docs;
              if (docs.isEmpty) {
                return const ListTile(
                  title: Text('لا توجد مواعيد أسبوعية مشتركة', style: TextStyle(color: Colors.grey)),
                );
              }
              return Column(
                children: docs.map((doc) {
                  final data = doc.data();
                  final day = data['day']?.toString() ?? '';
                  final hour = (data['hour'] as num?)?.toInt() ?? 0;
                  final minute = (data['minute'] as num?)?.toInt() ?? 0;
                  final timeText = '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';
                  return ListTile(
                    leading: const Icon(Icons.schedule),
                    title: Text(data['title']?.toString() ?? 'موعد'),
                    subtitle: Text(day.isNotEmpty ? '$day • $timeText' : timeText),
                    trailing: data['alarmEnabled'] == true
                        ? const Icon(Icons.alarm, color: Colors.amber)
                        : null,
                  );
                }).toList(),
              );
            },
          ),
          _buildSectionHeader('المناسبات', Icons.event),
          StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: calBase.doc('occasions').collection('items').snapshots(),
            builder: (context, snap) {
              if (!snap.hasData) return const SizedBox.shrink();
              final docs = snap.data!.docs;
              if (docs.isEmpty) {
                return const ListTile(
                  title: Text('لا توجد مناسبات مشتركة', style: TextStyle(color: Colors.grey)),
                );
              }
              return Column(
                children: docs.map((doc) {
                  final data = doc.data();
                  final dt = SocialSyncService.parseDateSafe(data['dateMs']);
                  final dateText = dt != null ? DateFormat('yyyy/MM/dd', 'ar').format(dt) : '';
                  final repeat = data['repeatType']?.toString() ?? '';
                  final subtitle = [if (dateText.isNotEmpty) dateText, if (repeat.isNotEmpty) repeat].join(' • ');
                  return ListTile(
                    leading: const Icon(Icons.celebration),
                    title: Text(data['title']?.toString() ?? 'مناسبة'),
                    subtitle: subtitle.isNotEmpty ? Text(subtitle) : null,
                  );
                }).toList(),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildSectionHeader(String title, IconData icon) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
      child: Row(
        children: [
          Icon(icon, size: 18, color: const Color(0xFFC5A059)),
          const SizedBox(width: 8),
          Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
        ],
      ),
    );
  }

  Future<void> _showAddOrEditTaskDialog({
    required bool canWrite,
    String? docId,
    Map<String, dynamic>? existingData,
  }) async {
    if (!canWrite) return;
    final ctrl = TextEditingController(text: existingData?['title']?.toString() ?? '');
    bool alarmEnabled = existingData?['alarmEnabled'] == true;
    bool done = existingData?['done'] == true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(docId == null ? 'إضافة مهمة مشتركة' : 'تعديل مهمة مشتركة'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: ctrl, decoration: const InputDecoration(labelText: 'عنوان المهمة')),
              if (docId != null)
                CheckboxListTile(
                  title: const Text('مكتملة'),
                  value: done,
                  onChanged: (v) => setLocal(() => done = v ?? false),
                ),
              SwitchListTile(
                title: const Text('ضبط منبه بعد دقيقة'),
                value: alarmEnabled,
                onChanged: (v) => setLocal(() => alarmEnabled = v),
              ),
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
    final alarmTime = alarmEnabled ? DateTime.now().add(const Duration(minutes: 1)) : null;

    try {
      await SocialSyncService.instance.upsertSharedItemFromFriend(
        ownerUid: widget.ownerUid,
        collectionPath: 'calendar/tasks/items',
        itemId: id,
        data: {
          'id': id,
          'title': ctrl.text.trim(),
          'dateMs': alarmTime?.millisecondsSinceEpoch ??
              existingData?['dateMs'] ??
              DateTime.now().millisecondsSinceEpoch,
          'done': done,
          'alarmEnabled': alarmEnabled,
          if (alarmTime != null) 'alarmHour': alarmTime.hour,
          if (alarmTime != null) 'alarmMinute': alarmTime.minute,
        },
        changeSummary: 'تحديث مهمة: ${ctrl.text.trim()}',
        alarmTime: alarmTime,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم حفظ المهمة بنجاح')));
      }
    } catch (e) {
      if (mounted) {
        if (e.toString().contains('PRO_REQUIRED')) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('عذراً، إضافة المنبهات والمهام للأصدقاء متاحة لنسخة البرو فقط.'),
              backgroundColor: Colors.red,
            ),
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
    if (cfg.diaryMode == AccessPermission.none) {
      return const Center(child: Text('لا توجد صلاحية لعرض اليوميات'));
    }
    final canWrite = cfg.diaryMode == AccessPermission.write;

    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection('shared_data')
          .doc(widget.ownerUid)
          .collection('diaries')
          .snapshots(),
      builder: (context, snap) {
        if (!snap.hasData) return const Center(child: CircularProgressIndicator());
        final docs = snap.data!.docs;
        if (docs.isEmpty) {
          return const Center(child: Text('لا توجد يوميات مشاركة حالياً'));
        }
        return ListView.builder(
          itemCount: docs.length,
          itemBuilder: (context, idx) {
            final doc = docs[idx];
            final data = doc.data();
            final title = (data['title']?.toString().trim().isNotEmpty ?? false)
                ? data['title'].toString()
                : 'يومية ${doc.id}';
            final content = (data['content']?.toString().trim().isNotEmpty ?? false)
                ? data['content'].toString()
                : (data['text']?.toString() ?? '');
            return ListTile(
              leading: const Icon(Icons.menu_book),
              title: Text(title),
              subtitle: Text(
                content.isNotEmpty ? content : '(بدون نص)',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: () => _openDiaryDialog(docId: doc.id, title: title, content: content, canWrite: canWrite),
            );
          },
        );
      },
    );
  }

  Future<void> _openDiaryDialog({
    required String docId,
    required String title,
    required String content,
    required bool canWrite,
  }) async {
    final editCtrl = TextEditingController(text: content);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: canWrite
            ? TextField(
                controller: editCtrl,
                maxLines: 8,
                decoration: const InputDecoration(
                  labelText: 'محتوى اليومية',
                  border: OutlineInputBorder(),
                ),
              )
            : SingleChildScrollView(child: Text(content.isNotEmpty ? content : '(بدون نص)')),
        actions: [
          if (canWrite)
            ElevatedButton(
              onPressed: () async {
                Navigator.pop(ctx);
                try {
                  await SocialSyncService.instance.upsertSharedItemFromFriend(
                    ownerUid: widget.ownerUid,
                    collectionPath: 'diaries',
                    itemId: docId,
                    data: {'id': docId, 'title': title, 'content': editCtrl.text.trim()},
                    changeSummary: 'تعديل يومية: $title',
                  );
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('تم حفظ التعديل وإرسال تنبيه لصاحب اليومية')),
                    );
                  }
                } catch (e) {
                  if (mounted) {
                    final msg = e.toString().contains('PRO_REQUIRED')
                        ? 'عذراً، هذه الميزة متاحة لنسخة البرو فقط.'
                        : 'حدث خطأ أثناء حفظ التعديل.';
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(msg), backgroundColor: Colors.red),
                    );
                  }
                }
              },
              child: const Text('حفظ التعديل'),
            ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق')),
        ],
      ),
    );
    editCtrl.dispose();
  }
}
