import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import '../services/social_sync_service.dart';

class ShareWithFriendScreen extends StatefulWidget {
  final String friendUid;
  final String friendName;
  final List<Map<String, dynamic>> availableDiaries;
  final Future<void> Function()? onSettingsSaved;
  static Future<void> Function()? defaultOnSaved;

  const ShareWithFriendScreen({
    super.key,
    required this.friendUid,
    required this.friendName,
    required this.availableDiaries,
    this.onSettingsSaved,
  });

  @override
  State<ShareWithFriendScreen> createState() => _ShareWithFriendScreenState();
}

class _ShareWithFriendScreenState extends State<ShareWithFriendScreen> {
  AccessPermission _calMode = AccessPermission.none;
  AccessPermission _diaryMode = AccessPermission.none;
  bool _shareAllDiaries = false;
  Set<String> _selectedDiaryIds = <String>{};
  bool _loading = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final me = FirebaseAuth.instance.currentUser;
      if (me == null) {
        if (mounted) setState(() => _loading = false);
        return;
      }
      final snap = await FirebaseFirestore.instance
          .collection('share_permissions')
          .doc(me.uid)
          .collection('friends')
          .doc(widget.friendUid)
          .get();
      final cfg = FriendShareConfig.fromMap(widget.friendUid, snap.data());
      final shareAll = await SocialSyncService.instance.getShareAllDiaries();
      final selected = await SocialSyncService.instance.getSelectedDiaryIds();
      if (!mounted) return;
      setState(() {
        _calMode = cfg.calendarMode;
        _diaryMode = cfg.diaryMode;
        _shareAllDiaries = shareAll;
        _selectedDiaryIds = selected;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await SocialSyncService.instance.saveShareConfig(
        FriendShareConfig(
          friendUid: widget.friendUid,
          calendarMode: _calMode,
          diaryMode: _diaryMode,
        ),
      );
      await SocialSyncService.instance.setShareAllDiaries(_shareAllDiaries);
      await SocialSyncService.instance.setSelectedDiaryIds(_selectedDiaryIds);
      final onSaved = widget.onSettingsSaved ?? ShareWithFriendScreen.defaultOnSaved;
      if (onSaved != null) {
        await onSaved();
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تم حفظ إعدادات المشاركة ومزامنة البيانات')),
      );
      Navigator.pop(context);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('حدث خطأ أثناء حفظ إعدادات المشاركة'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Scaffold(
        appBar: AppBar(title: Text('مشاركتي مع ${widget.friendName}')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text('مشاركتي مع ${widget.friendName}')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Card(
            color: Color(0xFFFFF8E1),
            child: Padding(
              padding: EdgeInsets.all(12),
              child: Text(
                'تنبيه الخصوصية: لا تُرفع الصور أو التسجيلات الصوتية أو أرقام الهواتف أو نغمات المنبه أو منبهات الصلاة، والنسخة المرفوعة لا تُقفل بالـ PIN.',
              ),
            ),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<AccessPermission>(
            value: _calMode,
            decoration: const InputDecoration(
              labelText: 'صلاحية التقويم (مهام، جدول، مناسبات)',
              border: OutlineInputBorder(),
            ),
            items: AccessPermission.values
                .map((p) => DropdownMenuItem(value: p, child: Text(accessPermissionLabelAr(p))))
                .toList(),
            onChanged: (v) => setState(() => _calMode = v ?? AccessPermission.none),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<AccessPermission>(
            value: _diaryMode,
            decoration: const InputDecoration(
              labelText: 'صلاحية اليوميات',
              border: OutlineInputBorder(),
            ),
            items: AccessPermission.values
                .map((p) => DropdownMenuItem(value: p, child: Text(accessPermissionLabelAr(p))))
                .toList(),
            onChanged: (v) => setState(() => _diaryMode = v ?? AccessPermission.none),
          ),
          const SizedBox(height: 16),
          const Text('نطاق اليوميات المشاركة:', style: TextStyle(fontWeight: FontWeight.bold)),
          RadioListTile<bool>(
            title: const Text('كل اليوميات'),
            value: true,
            groupValue: _shareAllDiaries,
            onChanged: (v) => setState(() => _shareAllDiaries = v ?? false),
          ),
          RadioListTile<bool>(
            title: const Text('يوميات محددة'),
            value: false,
            groupValue: _shareAllDiaries,
            onChanged: (v) => setState(() => _shareAllDiaries = v ?? false),
          ),
          if (!_shareAllDiaries) ...[
            if (widget.availableDiaries.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  'لا توجد يوميات محفوظة حالياً لاختيارها.',
                  style: TextStyle(color: Colors.grey),
                  textAlign: TextAlign.center,
                ),
              )
            else
              for (final d in widget.availableDiaries)
                CheckboxListTile(
                  title: Text(
                    (d['title']?.toString().trim().isNotEmpty ?? false)
                        ? d['title'].toString()
                        : 'يومية ${d['id'] ?? ''}',
                  ),
                  subtitle: (d['content']?.toString().trim().isNotEmpty ?? false)
                      ? Text(
                          d['content'].toString(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        )
                      : null,
                  value: _selectedDiaryIds.contains(d['id']?.toString() ?? ''),
                  onChanged: (checked) {
                    final id = d['id']?.toString() ?? '';
                    if (id.isEmpty) return;
                    setState(() {
                      if (checked == true) {
                        _selectedDiaryIds.add(id);
                      } else {
                        _selectedDiaryIds.remove(id);
                      }
                    });
                  },
                ),
          ],
          const SizedBox(height: 20),
          ElevatedButton(
            onPressed: _saving ? null : _save,
            child: _saving
                ? const SizedBox(
                    height: 20,
                    width: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('حفظ الصلاحيات'),
          ),
        ],
      ),
    );
  }
}
