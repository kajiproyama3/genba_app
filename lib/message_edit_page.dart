import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'admin_top_page.dart';
import 'admin_session.dart';

class MessageEditPage extends StatefulWidget {
  final Map<String, dynamic> messageData;

  const MessageEditPage({super.key, required this.messageData});

  @override
  State<MessageEditPage> createState() => _MessageEditPageState();
}

class _MessageEditPageState extends State<MessageEditPage> {
  final _supabase = Supabase.instance.client;
  late TextEditingController _contentController;
  late DateTime _selectedDate;
  late String _siteName;
  late String _inputSite;
  late bool _isAllSites;
  late bool _isInputSiteMode;

  @override
  void initState() {
    super.initState();
    _contentController = TextEditingController(text: widget.messageData['content'] ?? '');

    final dateStr = widget.messageData['date']?.toString();
    _selectedDate = dateStr != null ? DateTime.tryParse(dateStr) ?? DateTime.now() : DateTime.now();

    _siteName = widget.messageData['site_name']?.toString() ?? '';
    _inputSite = widget.messageData['input_site']?.toString() ?? '';

    _isInputSiteMode = _inputSite.isNotEmpty;
    _isAllSites = (_siteName == '全現場');
  }

  @override
  void dispose() {
    _contentController.dispose();
    super.dispose();
  }

  Future<void> _selectDate(BuildContext context) async {
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2020),
      lastDate: DateTime(2030),
      locale: const Locale('ja', 'JP'),
    );
    if (picked != null && picked != _selectedDate) {
      setState(() {
        _selectedDate = picked;
      });
    }
  }

  String _normalizeSiteName(String raw) {
    return raw
        .replaceAll(RegExp(r'[\r\n]+'), ' ')
        .replaceAll('\u3000', ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  Future<String?> _resolveChatworkRoomId(String targetSite) async {
    final siteData = await _supabase
        .from('sites')
        .select('name, chatwork_room_id, is_deleted')
        .eq('name', targetSite)
        .maybeSingle();

    if (siteData != null) {
      final rawRoomId = siteData['chatwork_room_id']?.toString().trim();
      if (rawRoomId != null && rawRoomId.isNotEmpty) {
        return rawRoomId;
      }
    }

    final normalizedTarget = _normalizeSiteName(targetSite);
    final allSites = await _supabase
        .from('sites')
        .select('name, chatwork_room_id, is_deleted')
        .eq('is_deleted', false);
    for (final row in allSites) {
      final rowName = _normalizeSiteName(row['name']?.toString() ?? '');
      if (rowName == normalizedTarget) {
        final rawRoomId = row['chatwork_room_id']?.toString().trim();
        if (rawRoomId != null && rawRoomId.isNotEmpty) {
          return rawRoomId;
        }
        break;
      }
    }

    return null;
  }

  Future<String> _buildDynamicChatworkMentions(String targetSite, String roleLabel) async {
    final targetSitesQuery = targetSite == '全現場'
        ? await _supabase
            .from('manager_target_sites')
            .select('manager_id, site_name')
        : await _supabase
            .from('manager_target_sites')
            .select('manager_id, site_name')
            .or('site_name.eq.$targetSite,site_name.eq.全現場');

    final normalizedTargetSite = _normalizeSiteName(targetSite);
    final Set<int> matchedManagerIds = {};
    for (final row in targetSitesQuery) {
      final rawTargetSite = row['site_name']?.toString() ?? '';
      final normalizedTargetSiteRow = _normalizeSiteName(rawTargetSite);
      if (targetSite == '全現場' ||
          normalizedTargetSiteRow == '全現場' ||
          normalizedTargetSiteRow == normalizedTargetSite) {
        final mgrId = row['manager_id'];
        if (mgrId is int) {
          matchedManagerIds.add(mgrId);
        } else if (mgrId != null) {
          final parsed = int.tryParse(mgrId.toString());
          if (parsed != null) matchedManagerIds.add(parsed);
        }
      }
    }

    List<Map<String, dynamic>> matchedManagers = [];
    if (matchedManagerIds.isNotEmpty) {
      final managersRes = await _supabase
          .from('messaging_managers')
          .select()
          .inFilter('id', matchedManagerIds.toList());
      matchedManagers = List<Map<String, dynamic>>.from(managersRes);
    }

    final StringBuffer mentionsBuffer = StringBuffer();
    final Set<String> addedChatworkIds = {};
    for (final mgr in matchedManagers) {
      final cwId = mgr['chatwork_id']?.toString().trim() ?? '';
      final mgrName = mgr['manager_name']?.toString().trim() ?? '';
      if (cwId.isNotEmpty && !addedChatworkIds.contains(cwId)) {
        addedChatworkIds.add(cwId);
        mentionsBuffer.writeln('[To:$cwId]$roleLabel（$mgrName）');
      }
    }

    return mentionsBuffer.toString();
  }

  Future<void> _sendMessageChatworkNotification({
    required String targetSite,
    required String chatMessage,
  }) async {
    if (targetSite == '全現場') {
      final allSites = await _supabase
          .from('sites')
          .select('name, chatwork_room_id, is_deleted')
          .eq('is_deleted', false);

      final Set<String> sentRoomIds = {};
      for (final row in allSites) {
        final roomId = row['chatwork_room_id']?.toString().trim() ?? '';
        if (roomId.isNotEmpty && !sentRoomIds.contains(roomId)) {
          sentRoomIds.add(roomId);
          await _supabase.functions.invoke(
            'send-chatwork',
            body: {
              'roomId': roomId,
              'apiToken': 'c0138617300d4b0765177d802d7fdc1b',
              'message': chatMessage,
            },
          );
        }
      }
    } else {
      final String? chatworkRoomId = await _resolveChatworkRoomId(targetSite);
      if (chatworkRoomId != null && chatworkRoomId.isNotEmpty) {
        await _supabase.functions.invoke(
          'send-chatwork',
          body: {
            'roomId': chatworkRoomId,
            'apiToken': 'c0138617300d4b0765177d802d7fdc1b',
            'message': chatMessage,
          },
        );
      } else {
        debugPrint('Chatwork roomID未設定のため送信をスキップしました（現場: $targetSite）');
      }
    }
  }

  Future<void> _deleteMessage() async {
    final bool? confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('確認'),
        content: const Text('このメッセージを削除しますか？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('キャンセル'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('削除', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    final adminName = AdminSession().currentAdminName;
    final targetSite = _isInputSiteMode ? _inputSite : (_isAllSites ? '全現場' : (_siteName.isEmpty ? '全現場' : _siteName));
    final oldContent = widget.messageData['content']?.toString() ?? '';

    try {
      final id = widget.messageData['id'];
      await _supabase.from('messages').delete().eq('id', id);

      final chatworkMentions = await _buildDynamicChatworkMentions(targetSite, 'メッセージ発信');

      final String chatMessage =
          "$chatworkMentions"
          "[info][title]メッセージ削除通知[/title]"
          "削除実行者：${adminName ?? '管理者'}\n"
          "対象現場：$targetSite\n"
          "削除されたメッセージ：$oldContent\n"
          "[/info]";

      await _sendMessageChatworkNotification(
        targetSite: targetSite,
        chatMessage: chatMessage,
      );

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('削除しました')),
        );
        _navigateToAdminTop();
      }
    } catch (e) {
      debugPrint('削除エラー: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('削除に失敗しました: $e')),
        );
      }
    }
  }

  Future<void> _saveMessage() async {
    final content = _contentController.text.trim();
    if (content.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('メッセージを入力下さい')),
      );
      return;
    }

    final dateStr =
        "${_selectedDate.year}-${_selectedDate.month.toString().padLeft(2, '0')}-${_selectedDate.day.toString().padLeft(2, '0')}";
    final adminName = AdminSession().currentAdminName;
    final targetSite = _isInputSiteMode ? _inputSite : (_isAllSites ? '全現場' : (_siteName.isEmpty ? '全現場' : _siteName));

    try {
      final id = widget.messageData['id'];
      await _supabase.from('messages').update({
        'date': dateStr,
        'content': content,
        'admin_name': adminName,
      }).eq('id', id);

      final chatworkMentions = await _buildDynamicChatworkMentions(targetSite, 'メッセージ発信');

      final String chatMessage =
          "$chatworkMentions"
          "[info][title]メッセージ編集通知[/title]"
          "編集者：${adminName ?? '管理者'}\n"
          "対象現場：$targetSite\n"
          "更新後メッセージ：$content\n"
          "[/info]";

      await _sendMessageChatworkNotification(
        targetSite: targetSite,
        chatMessage: chatMessage,
      );

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('保存しました')),
        );
        _navigateToAdminTop();
      }
    } catch (e) {
      debugPrint('保存エラー: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('保存に失敗しました: $e')),
        );
      }
    }
  }

  void _navigateToAdminTop() {
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (_) => const AdminTopPage()),
      (route) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final dateFormatted =
        "${_selectedDate.year}/${_selectedDate.month.toString().padLeft(2, '0')}/${_selectedDate.day.toString().padLeft(2, '0')}";

    return Scaffold(
      appBar: AppBar(
        title: const Text('管理者画面\n編集（メッセージ）', textAlign: TextAlign.center, style: TextStyle(fontSize: 18, color: Colors.white)),
        backgroundColor: const Color(0xFF009856),
        centerTitle: true,
        toolbarHeight: 70,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('登録日', style: TextStyle(fontSize: 16)),
            const SizedBox(height: 6),
            InkWell(
              onTap: () => _selectDate(context),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  border: Border.all(color: Colors.grey),
                ),
                child: Text(
                  dateFormatted,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
              ),
            ),
            const SizedBox(height: 16),

            Text(_isInputSiteMode ? '入力現場' : '現場名', style: const TextStyle(fontSize: 16)),
            const SizedBox(height: 6),
            if (_isInputSiteMode)
              Container(
                width: double.infinity,
                height: 48,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: const Color(0xFFFFFDE7),
                  border: Border.all(color: Colors.black, width: 1.5),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  '入力現場：$_inputSite',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
              )
            else
              Row(
                children: [
                  Expanded(
                    child: Container(
                      height: 48,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        border: Border.all(color: Colors.grey),
                      ),
                      child: Text(
                        _isAllSites ? '' : (_siteName.isEmpty ? '全現場' : _siteName),
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Container(
                    height: 48,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: _isAllSites ? Colors.amber : const Color(0xFFEFF5B8),
                      border: Border.all(color: Colors.black),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Text('全現場', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  ),
                ],
              ),
            const SizedBox(height: 16),

            const Text('メッセージ', style: TextStyle(fontSize: 16)),
            const SizedBox(height: 6),
            Container(
              decoration: BoxDecoration(
                color: Colors.white,
                border: Border.all(color: Colors.grey),
              ),
              padding: const EdgeInsets.all(8.0),
              child: TextField(
                controller: _contentController,
                maxLines: 5,
                decoration: const InputDecoration(
                  border: InputBorder.none,
                ),
                style: const TextStyle(fontSize: 15),
              ),
            ),
            const SizedBox(height: 40),

            Center(
              child: SizedBox(
                width: 160,
                height: 48,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.amber,
                    foregroundColor: Colors.red,
                    side: const BorderSide(color: Colors.black, width: 1.5),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(24),
                    ),
                  ),
                  onPressed: _deleteMessage,
                  child: const Text('削除', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                ),
              ),
            ),
            const SizedBox(height: 30),

            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFF3E8F4),
                  foregroundColor: const Color(0xFF6B4283),
                  side: const BorderSide(color: Colors.grey),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(24),
                  ),
                ),
                onPressed: _saveMessage,
                child: const Text('保存する', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
