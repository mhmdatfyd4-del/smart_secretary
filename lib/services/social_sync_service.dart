import 'dart:async';
import 'dart:math';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum AccessPermission { none, read, write }

String accessPermissionToCode(AccessPermission p) {
  switch (p) {
    case AccessPermission.none:
      return 'none';
    case AccessPermission.read:
      return 'read';
    case AccessPermission.write:
      return 'write';
  }
}

AccessPermission accessPermissionFromCode(String? code) {
  switch (code) {
    case 'read':
      return AccessPermission.read;
    case 'write':
      return AccessPermission.write;
    default:
      return AccessPermission.none;
  }
}

String accessPermissionLabelAr(AccessPermission p) {
  switch (p) {
    case AccessPermission.none:
      return 'بدون';
    case AccessPermission.read:
      return 'قراءة فقط';
    case AccessPermission.write:
      return 'قراءة وتعديل';
  }
}

class FriendShareConfig {
  final String friendUid;
  final AccessPermission calendarMode;
  final AccessPermission diaryMode;

  const FriendShareConfig({
    required this.friendUid,
    this.calendarMode = AccessPermission.none,
    this.diaryMode = AccessPermission.none,
  });

  Map<String, dynamic> toMap() => {
        'friendUid': friendUid,
        'calendarMode': accessPermissionToCode(calendarMode),
        'diaryMode': accessPermissionToCode(diaryMode),
        'updatedAt': FieldValue.serverTimestamp(),
      };

  factory FriendShareConfig.fromMap(String friendUid, Map<String, dynamic>? data) {
    final map = data ?? const <String, dynamic>{};
    return FriendShareConfig(
      friendUid: friendUid,
      calendarMode: accessPermissionFromCode(map['calendarMode'] as String?),
      diaryMode: accessPermissionFromCode(map['diaryMode'] as String?),
    );
  }
}

class SocialSyncService {
  SocialSyncService._();
  static final SocialSyncService instance = SocialSyncService._();

  final FirebaseFirestore _db = FirebaseFirestore.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;

  static const String _prefShareAllDiaries = 'share_all_diaries_enabled';
  static const String _prefSelectedDiaryIds = 'shared_selected_diary_ids';
  static const List<String> _arabicWeekDays = [
    'السبت',
    'الأحد',
    'الاثنين',
    'الثلاثاء',
    'الأربعاء',
    'الخميس',
    'الجمعة',
  ];

  User? get currentUser => _auth.currentUser;

  /// تحويل أي قيمة تاريخ (int أو ISO String) إلى DateTime بأمان
  static DateTime? parseDateSafe(dynamic value) {
    if (value == null) return null;
    if (value is int) {
      if (value <= 0) return null;
      return DateTime.fromMillisecondsSinceEpoch(value);
    }
    if (value is num) {
      final ms = value.toInt();
      if (ms <= 0) return null;
      return DateTime.fromMillisecondsSinceEpoch(ms);
    }
    if (value is String && value.trim().isNotEmpty) {
      return DateTime.tryParse(value.trim());
    }
    return null;
  }

  /// تنظيف اليومية قبل الرفع لحماية الخصوصية (إزالة الصور والتسجيلات الصوتية المحلية)
  static Map<String, dynamic> sanitizeDiaryForShare(String id, Map<String, dynamic> raw) {
    final buffer = StringBuffer();
    final mainText = raw['text']?.toString().trim() ?? '';
    if (mainText.isNotEmpty) {
      buffer.writeln(mainText);
    }

    final rawEntries = raw['entries'];
    if (rawEntries is List) {
      for (final e in rawEntries) {
        if (e is! Map) continue;
        final type = e['type']?.toString() ?? '';
        final content = e['content']?.toString().trim() ?? '';
        if (type == 'text' && content.isNotEmpty) {
          buffer.writeln(content);
        } else if (type == 'todo' && content.isNotEmpty) {
          final mark = e['done'] == true ? '✓' : '○';
          buffer.writeln('$mark $content');
        }
        // يتم تجاهل image و audio لحماية الخصوصية ولأن المسارات محلية
      }
    }

    final rawTodos = raw['todos'];
    if (rawTodos is List) {
      for (final t in rawTodos) {
        if (t is! Map) continue;
        final text = (t['text'] ?? t['content'] ?? t['title'])?.toString().trim() ?? '';
        if (text.isNotEmpty) {
          final mark = t['done'] == true ? '✓' : '○';
          buffer.writeln('$mark $text');
        }
      }
    }

    final rawTitle = raw['title']?.toString().trim() ?? '';
    final title = rawTitle.isNotEmpty ? rawTitle : 'يومية $id';

    return {
      'id': id,
      'title': title,
      'content': buffer.toString().trim(),
      'updatedByUid': raw['updatedByUid']?.toString() ?? '',
    };
  }

  Future<String?> ensureUserShortId() async {
    final user = _auth.currentUser;
    if (user == null) return null;

    final userRef = _db.collection('users').doc(user.uid);
    final snap = await userRef.get();
    final existingId = snap.data()?['shortId'] as String?;
    if (existingId != null && RegExp(r'^SEC-[A-Z2-9]{6}$').hasMatch(existingId)) {
      await _syncLookupDocs(user, existingId);
      return existingId;
    }

    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final rng = Random.secure();
    String candidate = '';

    for (var attempt = 0; attempt < 15; attempt++) {
      final code = List.generate(6, (_) => chars[rng.nextInt(chars.length)]).join();
      candidate = 'SEC-$code';
      final lookupSnap = await _db.collection('lookup_id').doc(candidate).get();
      if (!lookupSnap.exists) break;
    }

    await userRef.set({
      'uid': user.uid,
      'email': (user.email ?? '').toLowerCase(),
      'displayName': user.displayName ?? (user.email?.split('@').first ?? 'مستخدم'),
      'shortId': candidate,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));

    await _syncLookupDocs(user, candidate);
    return candidate;
  }

  Future<void> _syncLookupDocs(User user, String shortId) async {
    await _db.collection('lookup_id').doc(shortId).set({
      'uid': user.uid,
      'shortId': shortId,
      'displayName': user.displayName ?? (user.email?.split('@').first ?? 'مستخدم'),
    }, SetOptions(merge: true));

    final email = (user.email ?? '').trim().toLowerCase();
    if (email.isNotEmpty) {
      await _db.collection('lookup_email').doc(email).set({
        'uid': user.uid,
        'email': email,
        'shortId': shortId,
      }, SetOptions(merge: true));
    }
  }

  Future<Map<String, dynamic>?> findUserByExactQuery(String rawQuery) async {
    final q = rawQuery.trim();
    if (q.isEmpty) return null;

    String? targetUid;
    final upper = q.toUpperCase();
    if (RegExp(r'^SEC-[A-Z2-9]{6}$').hasMatch(upper)) {
      final doc = await _db.collection('lookup_id').doc(upper).get();
      if (doc.exists) targetUid = doc.data()?['uid'] as String?;
    } else if (q.contains('@')) {
      final doc = await _db.collection('lookup_email').doc(q.toLowerCase()).get();
      if (doc.exists) targetUid = doc.data()?['uid'] as String?;
    }

    if (targetUid == null || targetUid.isEmpty) return null;
    final userDoc = await _db.collection('users').doc(targetUid).get();
    if (!userDoc.exists) return null;
    return {'uid': targetUid, ...?userDoc.data()};
  }

  Future<void> sendFriendRequest(String toUid) async {
    final me = _auth.currentUser;
    if (me == null || me.uid == toUid) return;

    final prefs = await SharedPreferences.getInstance();
    final isPro = prefs.getBool('is_pro_user') ?? false;
    if (!isPro) throw Exception('PRO_REQUIRED');

    final docId = '${me.uid}_$toUid';
    await _db.collection('friend_requests').doc(docId).set({
      'fromUid': me.uid,
      'toUid': toUid,
      'status': 'pending',
      'createdAt': FieldValue.serverTimestamp(),
    });
  }

  Future<void> acceptFriendRequest(String docId) async {
    final prefs = await SharedPreferences.getInstance();
    final isPro = prefs.getBool('is_pro_user') ?? false;
    if (!isPro) throw Exception('PRO_REQUIRED');

    await _db.collection('friend_requests').doc(docId).update({'status': 'accepted'});
  }

  Future<void> blockUserFromRequest(String docId) async {
    await _db.collection('friend_requests').doc(docId).update({'status': 'blocked'});
  }

  Future<void> removeRequestOrFriend(String docId) async {
    await _db.collection('friend_requests').doc(docId).delete();
  }

  Future<bool> getShareAllDiaries() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_prefShareAllDiaries) ?? false;
  }

  Future<void> setShareAllDiaries(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefShareAllDiaries, value);
  }

  Future<Set<String>> getSelectedDiaryIds() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getStringList(_prefSelectedDiaryIds) ?? const <String>[]).toSet();
  }

  Future<void> setSelectedDiaryIds(Set<String> ids) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_prefSelectedDiaryIds, ids.toList());
  }

  Future<void> saveShareConfig(FriendShareConfig config) async {
    final me = _auth.currentUser;
    if (me == null) return;
    await _db
        .collection('share_permissions')
        .doc(me.uid)
        .collection('friends')
        .doc(config.friendUid)
        .set(config.toMap(), SetOptions(merge: true));
  }

  Future<void> _deleteCollection(CollectionReference<Map<String, dynamic>> col) async {
    try {
      await _replaceCollection(col, const []);
    } catch (e) {
      debugPrint('Error deleting shared collection: $e');
    }
  }

  Future<void> syncSharedSnapshot({
    required List<Map<String, dynamic>> tasks,
    required List<Map<String, dynamic>> schedules,
    required List<Map<String, dynamic>> occasions,
    required List<Map<String, dynamic>> diaries,
  }) async {
    final me = _auth.currentUser;
    if (me == null) return;

    // 👇 1. البوابة: التأكد من وجود صلاحية مشاركة قبل الرفع (حماية الخصوصية)
    bool hasCalendarShare = false;
    bool hasDiaryShare = false;

    try {
      final permsSnap = await _db.collection('share_permissions').doc(me.uid).collection('friends').get();
      for (final doc in permsSnap.docs) {
        final data = doc.data();
        final cal = data['calendarMode'] as String? ?? 'none';
        final dry = data['diaryMode'] as String? ?? 'none';
        if (cal != 'none') hasCalendarShare = true;
        if (dry != 'none') hasDiaryShare = true;
      }
    } catch (_) {
      return; // لو مفيش نت أو حصل خطأ، منرفعش حاجة
    }

    final baseOwner = _db.collection('shared_data').doc(me.uid);
    final tasksCol = baseOwner.collection('calendar').doc('tasks').collection('items');
    final schedulesCol = baseOwner.collection('calendar').doc('schedules').collection('items');
    final occasionsCol = baseOwner.collection('calendar').doc('occasions').collection('items');
    final diariesCol = baseOwner.collection('diaries');

    // لو التقويم مش متشارك، امسح كل مجموعاته القديمة (مهام + جدول + مناسبات)
    if (!hasCalendarShare) {
      await _deleteCollection(tasksCol);
      await _deleteCollection(schedulesCol);
      await _deleteCollection(occasionsCol);
    }

    // لو اليوميات مش متشاركة، امسح اليوميات القديمة
    if (!hasDiaryShare) {
      await _deleteCollection(diariesCol);
    }

    if (!hasCalendarShare && !hasDiaryShare) return;

    final shareAllDiaries = await getShareAllDiaries();
    final selectedIds = await getSelectedDiaryIds();

    // 👇 2. رفع التقويم (مطابق لأسماء الحقول الحقيقية في main.dart)
    if (hasCalendarShare) {
      final cleanTasks = <Map<String, dynamic>>[];
      for (var i = 0; i < tasks.length; i++) {
        final t = tasks[i];
        final dt = parseDateSafe(t['scheduled']);
        final id = (t['id']?.toString().isNotEmpty ?? false)
            ? t['id'].toString()
            : 'task_${i}_${dt?.millisecondsSinceEpoch ?? 0}';
        cleanTasks.add({
          'id': id,
          'title': (t['task'] ?? t['title'])?.toString() ?? 'مهمة بدون عنوان',
          'dateMs': dt?.millisecondsSinceEpoch ?? 0,
          'done': t['done'] == true,
          'alarmEnabled': t['alarm'] == true || t['alarmEnabled'] == true,
          'alarmHour': dt?.hour ?? t['alarmHour'],
          'alarmMinute': dt?.minute ?? t['alarmMinute'],
          'updatedByUid': me.uid,
        });
      }

      final cleanSchedules = <Map<String, dynamic>>[];
      for (var i = 0; i < schedules.length; i++) {
        final s = schedules[i];
        final dt = parseDateSafe(s['scheduled']);
        final dayName = s['day']?.toString() ?? '';
        final dayIndex = _arabicWeekDays.indexOf(dayName);
        final id = (s['id']?.toString().isNotEmpty ?? false)
            ? s['id'].toString()
            : 'schedule_${i}_${dayIndex}_${dt?.hour ?? 0}_${dt?.minute ?? 0}';
        final interval = s['repeatInterval']?.toString() ?? 'بدون تنبيه';
        cleanSchedules.add({
          'id': id,
          'title': (s['task'] ?? s['title'])?.toString() ?? 'موعد',
          'day': dayName,
          'dayIndex': dayIndex >= 0 ? dayIndex : (s['dayIndex'] ?? 0),
          'hour': dt?.hour ?? s['hour'] ?? 0,
          'minute': dt?.minute ?? s['minute'] ?? 0,
          'dateMs': dt?.millisecondsSinceEpoch ?? 0,
          'alarmEnabled': interval != 'بدون تنبيه' || s['alarmEnabled'] == true,
          'updatedByUid': me.uid,
        });
      }

      final cleanOccasions = <Map<String, dynamic>>[];
      for (var i = 0; i < occasions.length; i++) {
        final o = occasions[i];
        final dt = parseDateSafe(o['eventDate'] ?? o['date']);
        final id = (o['id']?.toString().isNotEmpty ?? false)
            ? o['id'].toString()
            : 'occasion_${i}_${dt?.millisecondsSinceEpoch ?? 0}';
        cleanOccasions.add({
          'id': id,
          'title': (o['title'] ?? o['task'])?.toString() ?? 'مناسبة',
          'dateMs': dt?.millisecondsSinceEpoch ?? 0,
          'reminderHour': o['reminderHour'],
          'reminderMinute': o['reminderMinute'],
          'repeatType': o['repeatType']?.toString() ?? 'سنوي',
          'advanceReminder': o['advanceReminder']?.toString() ?? '',
          'alarmEnabled': o['alarmEnabled'] != false,
          'updatedByUid': me.uid,
        });
      }

      await _replaceCollection(tasksCol, cleanTasks);
      await _replaceCollection(schedulesCol, cleanSchedules);
      await _replaceCollection(occasionsCol, cleanOccasions);
    }

    // 👇 3. رفع اليوميات (بعد تنظيف الصور والصوتيات المحلية وتوحيد title/content)
    if (hasDiaryShare) {
      final filteredDiaries = <Map<String, dynamic>>[];
      for (final d in diaries) {
        final id = d['id']?.toString() ?? '';
        if (id.isEmpty) continue;
        final shouldShare = shareAllDiaries || selectedIds.contains(id);
        if (!shouldShare) continue;
        final sanitized = sanitizeDiaryForShare(id, d);
        sanitized['updatedByUid'] = me.uid;
        filteredDiaries.add(sanitized);
      }

      await _replaceCollection(diariesCol, filteredDiaries);
    }
  }

  // 👇 4. دالة الرفع الآمن (أقل من 500 عملية في الـ batch الواحد)
  Future<void> _replaceCollection(
    CollectionReference<Map<String, dynamic>> col,
    List<Map<String, dynamic>> items,
  ) async {
    final existing = await col.get();

    var batch = _db.batch();
    int operationCount = 0;

    Future<void> commitBatchIfNeeded() async {
      if (operationCount >= 450) {
        await batch.commit();
        batch = _db.batch();
        operationCount = 0;
      }
    }

    for (final doc in existing.docs) {
      batch.delete(doc.reference);
      operationCount++;
      await commitBatchIfNeeded();
    }

    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      final rawId = item['id']?.toString() ?? '';
      final docId = rawId.isNotEmpty ? rawId : 'item_$i';
      batch.set(col.doc(docId), item);
      operationCount++;
      await commitBatchIfNeeded();
    }

    if (operationCount > 0) {
      await batch.commit();
    }
  }

  Future<void> upsertSharedItemFromFriend({
    required String ownerUid,
    required String collectionPath,
    required String itemId,
    required Map<String, dynamic> data,
    required String changeSummary,
    DateTime? alarmTime,
  }) async {
    final me = _auth.currentUser;
    if (me == null) return;

    final prefs = await SharedPreferences.getInstance();
    final isPro = prefs.getBool('is_pro_user') ?? false;
    if (!isPro) throw Exception('PRO_REQUIRED');

    await _db.collection('shared_data').doc(ownerUid).collection(collectionPath).doc(itemId).set({
      ...data,
      'updatedByUid': me.uid,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));

    await _db.collection('shared_changes').doc(ownerUid).collection('events').add({
      'actorUid': me.uid,
      'summary': changeSummary,
      'alarmTimeMs': alarmTime?.millisecondsSinceEpoch,
      'createdAt': FieldValue.serverTimestamp(),
    });
  }

  // 👇 5. استقبال الإشعارات وجدولة المنبه ثم مسح الحدث عشان ميتكررش
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? listenIncomingSharedChanges({
    required FlutterLocalNotificationsPlugin notificationsPlugin,
    required Future<void> Function(String title, DateTime triggerAt) onScheduleLocalAlarm,
  }) {
    final me = _auth.currentUser;
    if (me == null) return null;

    return _db.collection('shared_changes').doc(me.uid).collection('events').snapshots().listen((snapshot) async {
      for (final change in snapshot.docChanges) {
        if (change.type != DocumentChangeType.added) continue;
        final data = change.doc.data();
        if (data == null) continue;
        final actorUid = data['actorUid'] as String? ?? '';
        if (actorUid == me.uid) continue;

        final summary = data['summary'] as String? ?? 'تحديث جديد من صديق';
        final alarmMs = (data['alarmTimeMs'] as num?)?.toInt();

        try {
          await notificationsPlugin.show(
            change.doc.id.hashCode & 0x7FFFFFFF,
            'تحديث مشترك في سكرتيري',
            summary,
            const NotificationDetails(
              android: AndroidNotificationDetails(
                'shared_changes_channel',
                'تحديثات الأصدقاء والمنبهات',
                importance: Importance.max,
                priority: Priority.high,
              ),
            ),
          );
        } catch (e) {
          debugPrint('Error showing shared notification: $e');
        }

        if (alarmMs != null && alarmMs > DateTime.now().millisecondsSinceEpoch) {
          try {
            await onScheduleLocalAlarm(summary, DateTime.fromMillisecondsSinceEpoch(alarmMs));
          } catch (e) {
            debugPrint('Error scheduling shared alarm: $e');
          }
        }

        // مسح الإشعار من Firestore عشان ميتكررش
        try {
          await _db.collection('shared_changes').doc(me.uid).collection('events').doc(change.doc.id).delete();
        } catch (_) {}
      }
    });
  }
}
