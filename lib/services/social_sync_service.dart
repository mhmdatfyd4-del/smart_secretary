import 'dart:async';
import 'dart:math';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum AccessPermission { none, read, write }

String accessPermissionToCode(AccessPermission p) {
  switch (p) {
    case AccessPermission.none: return 'none';
    case AccessPermission.read: return 'read';
    case AccessPermission.write: return 'write';
  }
}

AccessPermission accessPermissionFromCode(String? code) {
  switch (code) {
    case 'read': return AccessPermission.read;
    case 'write': return AccessPermission.write;
    default: return AccessPermission.none;
  }
}

String accessPermissionLabelAr(AccessPermission p) {
  switch (p) {
    case AccessPermission.none: return 'بدون';
    case AccessPermission.read: return 'قراءة فقط';
    case AccessPermission.write: return 'قراءة وتعديل';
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

  User? get currentUser => _auth.currentUser;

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
    await _db.collection('share_permissions').doc(me.uid).collection('friends').doc(config.friendUid).set(config.toMap(), SetOptions(merge: true));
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
      for (var doc in permsSnap.docs) {
        if (doc.data()['calendarMode'] != 'none') hasCalendarShare = true;
        if (doc.data()['diaryMode'] != 'none') hasDiaryShare = true;
      }
    } catch (_) {
      return; // لو مفيش نت أو حصل خطأ، منرفعش حاجة
    }

    final baseOwner = _db.collection('shared_data').doc(me.uid);

    // لو مفيش مشاركة متفعلة، بطل رفع وامسح أي داتا قديمة
    if (!hasCalendarShare && !hasDiaryShare) {
      try {
        final oldTasks = await baseOwner.collection('calendar').doc('tasks').collection('items').get();
        for (var d in oldTasks.docs) { d.reference.delete(); }
        final oldDiaries = await baseOwner.collection('diaries').get();
        for (var d in oldDiaries.docs) { d.reference.delete(); }
      } catch (_) {}
      return; 
    }

    final shareAllDiaries = await getShareAllDiaries();
    final selectedIds = await getSelectedDiaryIds();

    // 👇 2. رفع التقويم (مع قراءة الحقول القديمة من main.dart)
    if (hasCalendarShare) {
      final cleanTasks = tasks.map((t) => {
        'id': t['id']?.toString() ?? DateTime.now().millisecondsSinceEpoch.toString(),
        'title': t['task']?.toString() ?? 'مهمة بدون عنوان', 
        'dateMs': t['scheduled'] ?? 0, 
        'done': t['done'] == true,
        'alarmEnabled': t['alarmEnabled'] == true,
        'alarmHour': t['alarmHour'],
        'alarmMinute': t['alarmMinute'],
        'updatedByUid': me.uid,
      }).toList();

      final cleanSchedules = schedules.map((s) => {
        'id': s['id']?.toString() ?? DateTime.now().millisecondsSinceEpoch.toString(),
        'title': s['task']?.toString() ?? 'موعد', 
        'dayIndex': s['dayIndex'] ?? 0,
        'hour': s['hour'] ?? 0,
        'minute': s['minute'] ?? 0,
        'alarmEnabled': s['alarmEnabled'] == true,
        'updatedByUid': me.uid,
      }).toList();

      final cleanOccasions = occasions.map((o) => {
        'id': o['id']?.toString() ?? DateTime.now().millisecondsSinceEpoch.toString(),
        'title': o['task']?.toString() ?? 'مناسبة',
        'dateMs': o['date'] ?? 0,
        'alarmEnabled': o['alarmEnabled'] == true,
        'updatedByUid': me.uid,
      }).toList();

      await _replaceCollection(baseOwner.collection('calendar').doc('tasks').collection('items'), cleanTasks);
      await _replaceCollection(baseOwner.collection('calendar').doc('schedules').collection('items'), cleanSchedules);
      await _replaceCollection(baseOwner.collection('calendar').doc('occasions').collection('items'), cleanOccasions);
    }

    // 👇 3. رفع اليوميات
    if (hasDiaryShare) {
      final filteredDiaries = diaries.where((d) {
        final id = d['id']?.toString() ?? '';
        if (id.isEmpty) return false;
        return shareAllDiaries ? true : selectedIds.contains(id);
      }).toList();
      
      await _replaceCollection(baseOwner.collection('diaries'), filteredDiaries);
    }
  }

  // 👇 4. تعديل دالة الرفع عشان متتعداش حد 500 عملية وتعمل كراش
  Future<void> _replaceCollection(CollectionReference<Map<String, dynamic>> col, List<Map<String, dynamic>> items) async {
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
      final docId = (item['id'] as String).isNotEmpty ? item['id'] as String : 'item_$i';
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

  // 👇 5. تعديل دالة استقبال الإشعارات عشان نمسحها بعد ما نعرضها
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
        final alarmMs = data['alarmTimeMs'] as int?;

        await notificationsPlugin.show(
          change.doc.id.hashCode & 0x7FFFFFFF,
          'تحديث مشترك في سكرتيري',
          summary,
          const NotificationDetails(
            android: AndroidNotificationDetails('shared_changes_channel', 'تحديثات الأصدقاء والمنبهات', importance: Importance.max, priority: Priority.high),
          ),
        );

        if (alarmMs != null && alarmMs > DateTime.now().millisecondsSinceEpoch) {
          await onScheduleLocalAlarm(summary, DateTime.fromMillisecondsSinceEpoch(alarmMs));
        }

        // 👈 مسح الإشعار من الفايرباص عشان ميتكررش
        try {
          await _db.collection('shared_changes').doc(me.uid).collection('events').doc(change.doc.id).delete();
        } catch (_) {}
      }
    });
  }
}
