import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/social_sync_service.dart';
import 'share_with_friend_screen.dart';
import 'shared_by_friend_screen.dart';

class FriendsHubScreen extends StatefulWidget {
  final List<Map<String, dynamic>> availableDiaries;
  const FriendsHubScreen({super.key, this.availableDiaries = const []});

  @override
  State<FriendsHubScreen> createState() => _FriendsHubScreenState();
}

class _FriendsHubScreenState extends State<FriendsHubScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final TextEditingController _searchController = TextEditingController();
  String? _myShortId;
  bool _loadingId = true;
  bool _searching = false;
  String? _searchError;
  Map<String, dynamic>? _foundUser;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _initId();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _initId() async {
    try {
      final id = await SocialSyncService.instance.ensureUserShortId();
      if (!mounted) return;
      setState(() { _myShortId = id; _loadingId = false; });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingId = false);
    }
  }

  Future<void> _performSearch() async {
    final q = _searchController.text.trim();
    if (q.isEmpty) return;
    setState(() { _searching = true; _searchError = null; _foundUser = null; });
    try {
      final res = await SocialSyncService.instance.findUserByExactQuery(q);
      if (!mounted) return;
      if (res == null) {
        setState(() { _searching = false; _searchError = 'لم يتم العثور على مستخدم بهذا الـ ID أو البريد الإلكتروني'; });
      } else {
        setState(() { _searching = false; _foundUser = res; });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() { _searching = false; _searchError = 'حدث خطأ أثناء البحث، يرجى المحاولة لاحقاً.'; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return Scaffold(appBar: AppBar(title: const Text('الأصدقاء')), body: const Center(child: Text('يرجى تسجيل الدخول أولًا.')));

    return Scaffold(
      appBar: AppBar(
        title: const Text('الأصدقاء'),
        bottom: TabBar(controller: _tabController, tabs: const [Tab(text: 'الأصدقاء'), Tab(text: 'الطلبات'), Tab(text: 'إضافة')]),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [_buildFriendsTab(user.uid), _buildRequestsTab(user.uid), _buildAddTab(user.uid)],
      ),
    );
  }

  Widget _buildFriendsTab(String myUid) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      // 👇 تعديل الاستعلام ليقبل من الفايرباص
      stream: FirebaseFirestore.instance.collection('friend_requests')
          .where('status', isEqualTo: 'accepted')
          .where(Filter.or(
            Filter('fromUid', isEqualTo: myUid),
            Filter('toUid', isEqualTo: myUid)
          ))
          .snapshots(),
      builder: (context, snap) {
        if (snap.hasError) return const Center(child: Text('حدث خطأ في تحميل الأصدقاء'));
        if (!snap.hasData) return const Center(child: CircularProgressIndicator());

        final docs = snap.data!.docs;
        // 👇 تعديل الرسالة لتكون ودودة
        if (docs.isEmpty) return const Center(child: Text('لا يوجد أصدقاء حالياً'));

        return ListView.builder(
          itemCount: docs.length,
          itemBuilder: (context, idx) {
            final doc = docs[idx];
            final data = doc.data();
            final friendUid = data['fromUid'] == myUid ? data['toUid'] as String : data['fromUid'] as String;

            return FutureBuilder<DocumentSnapshot<Map<String, dynamic>>>(
              future: FirebaseFirestore.instance.collection('users').doc(friendUid).get(),
              builder: (context, uSnap) {
                final uData = uSnap.data?.data() ?? const <String, dynamic>{};
                final name = uData['displayName'] as String? ?? friendUid;
                final shortId = uData['shortId'] as String? ?? '';

                return ListTile(
                  leading: const CircleAvatar(child: Icon(Icons.person)),
                  title: Text(name),
                  subtitle: Text(shortId),
                  trailing: IconButton(icon: const Icon(Icons.person_remove_outlined), onPressed: () => SocialSyncService.instance.removeRequestOrFriend(doc.id)),
                  onTap: () => _openFriendShareSheet(friendUid: friendUid, friendName: name),
                );
              },
            );
          },
        );
      },
    );
  }

  void _openFriendShareSheet({required String friendUid, required String friendName}) {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(title: Text(friendName, style: const TextStyle(fontWeight: FontWeight.bold)), subtitle: const Text('اختر نوع المشاركة')),
            ListTile(
              leading: const Icon(Icons.share_outlined), title: const Text('مشاركتي معه'),
              onTap: () {
                Navigator.pop(ctx);
                Navigator.push(context, MaterialPageRoute(builder: (_) => ShareWithFriendScreen(friendUid: friendUid, friendName: friendName, availableDiaries: widget.availableDiaries)));
              },
            ),
            ListTile(
              leading: const Icon(Icons.visibility_outlined), title: const Text('اللي شاركه معايا'),
              onTap: () {
                Navigator.pop(ctx);
                Navigator.push(context, MaterialPageRoute(builder: (_) => SharedByFriendViewScreen(ownerUid: friendUid, ownerName: friendName)));
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRequestsTab(String myUid) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      // 👇 تعديل الاستعلام ليقبل من الفايرباص
      stream: FirebaseFirestore.instance.collection('friend_requests')
          .where(Filter.or(
            Filter('fromUid', isEqualTo: myUid),
            Filter('toUid', isEqualTo: myUid)
          ))
          .snapshots(),
      builder: (context, snap) {
        if (snap.hasError) return const Center(child: Text('حدث خطأ في تحميل الطلبات'));
        if (!snap.hasData) return const Center(child: CircularProgressIndicator());

        final incoming = <QueryDocumentSnapshot<Map<String, dynamic>>>[];
        final outgoing = <QueryDocumentSnapshot<Map<String, dynamic>>>[];
        final blockedByMe = <QueryDocumentSnapshot<Map<String, dynamic>>>[];

        for (final doc in snap.data!.docs) {
          final d = doc.data();
          final status = d['status'] as String? ?? '';
          if (d['toUid'] == myUid && status == 'pending') incoming.add(doc);
          else if (d['fromUid'] == myUid && status == 'pending') outgoing.add(doc);
          else if (d['toUid'] == myUid && status == 'blocked') blockedByMe.add(doc);
        }

        if (incoming.isEmpty && outgoing.isEmpty && blockedByMe.isEmpty) {
          return const Center(child: Text('لا توجد طلبات أو حظر حالياً'));
        }

        return ListView(
          padding: const EdgeInsets.all(12),
          children: [
            if (incoming.isNotEmpty) ...[
              const Text('طلبات وصلتلك', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              ...incoming.map((doc) => Card(
                child: ListTile(
                  title: Text('طلب من: ${doc.data()['fromUid']}'),
                  trailing: Wrap(
                    spacing: 4,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.check, color: Colors.green), 
                        onPressed: () async {
                          try {
                            await SocialSyncService.instance.acceptFriendRequest(doc.id);
                          } catch (e) {
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('عذراً، قبول طلبات الصداقة متاح للبرو فقط.'), backgroundColor: Colors.red),
                              );
                            }
                          }
                        }
                      ),
                      IconButton(icon: const Icon(Icons.close, color: Colors.orange), onPressed: () => SocialSyncService.instance.removeRequestOrFriend(doc.id)),
                      IconButton(icon: const Icon(Icons.block, color: Colors.red), onPressed: () => SocialSyncService.instance.blockUserFromRequest(doc.id)),
                    ],
                  ),
                ),
              )),
              const SizedBox(height: 12),
            ],
            if (outgoing.isNotEmpty) ...[
              const Text('طلبات إنت بعتها', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              ...outgoing.map((doc) => Card(
                child: ListTile(
                  title: Text('إلى: ${doc.data()['toUid']}'),
                  trailing: TextButton(onPressed: () => SocialSyncService.instance.removeRequestOrFriend(doc.id), child: const Text('إلغاء')),
                ),
              )),
              const SizedBox(height: 12),
            ],
            if (blockedByMe.isNotEmpty) ...[
              const Text('المحظورين', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              ...blockedByMe.map((doc) => Card(
                child: ListTile(
                  title: Text(doc.data()['fromUid'] as String),
                  trailing: TextButton(onPressed: () => SocialSyncService.instance.removeRequestOrFriend(doc.id), child: const Text('شيل الحظر')),
                ),
              )),
            ],
          ],
        );
      },
    );
  }

  Widget _buildAddTab(String myUid) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('الـ ID الخاص بك', style: TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                if (_loadingId) const LinearProgressIndicator()
                else Row(
                  children: [
                    Expanded(child: Text(_myShortId ?? 'غير متاح', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold))),
                    IconButton(
                      icon: const Icon(Icons.copy),
                      onPressed: _myShortId == null ? null : () async {
                        await Clipboard.setData(ClipboardData(text: _myShortId!));
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم نسخ الـ ID')));
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _searchController,
          decoration: const InputDecoration(labelText: 'ابحث بالإيميل الكامل أو الـ ID', border: OutlineInputBorder()),
        ),
        const SizedBox(height: 10),
        ElevatedButton.icon(onPressed: _searching ? null : _performSearch, icon: const Icon(Icons.search), label: Text(_searching ? 'جاري البحث...' : 'بحث')),
        if (_searchError != null) ...[const SizedBox(height: 10), Text(_searchError!, style: const TextStyle(color: Colors.red))],
        if (_foundUser != null) ...[
          const SizedBox(height: 12),
          Card(
            child: ListTile(
              title: Text(_foundUser!['displayName'] as String? ?? 'مستخدم'),
              subtitle: Text(_foundUser!['shortId'] as String? ?? ''),
              trailing: _foundUser!['uid'] == myUid
                  ? const Text('أنت')
                  : ElevatedButton(
                      onPressed: () async {
                        try {
                          await SocialSyncService.instance.sendFriendRequest(_foundUser!['uid'] as String);
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم إرسال طلب الصداقة')));
                        } catch (e) {
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('عذراً، إرسال طلبات الصداقة متاح للبرو فقط.'), backgroundColor: Colors.red),
                            );
                          }
                        }
                      },
                      child: const Text('إرسال طلب'),
                    ),
            ),
          ),
        ],
      ],
    );
  }
}
