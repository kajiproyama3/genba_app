import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import 'package:http/http.dart' as http;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:file_picker/file_picker.dart';
import 'dart:convert';
import 'dart:io';

typedef ManagerRow = Map<String, dynamic>;

class AddRepairPage extends StatefulWidget {
  final Map<String, dynamic> siteData;
  final String? inputUserName;

  const AddRepairPage({
    super.key,
    required this.siteData,
    this.inputUserName,
  });

  @override
  State<AddRepairPage> createState() => _AddRepairPageState();
}

class _AddRepairPageState extends State<AddRepairPage> {
  static const int maxFileSizeMB = 100;
  static const int maxAttachmentCount = 10;

  final _supabase = Supabase.instance.client;

  late String _siteName;
  int? _nextSeq;

  DateTime _contactDate = DateTime.now();
  DateTime? _preferredDate;
  bool _isFast = false;

  bool _isExchange = false; // 交換
  bool _isRepair = false; // 現場修理
  bool _isReturn = false; // 返却

  late TextEditingController _itemController;
  late TextEditingController _placeController;

  final List<PlatformFile> _selectedFiles = [];
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    _siteName = widget.siteData['site'] ?? widget.siteData['name'] ?? '';
    _itemController = TextEditingController();
    _placeController = TextEditingController();

    _fetchNextSeq();
  }

  /// Chatworkメンション対象可否判定
  /// 空文字・未登録、または末尾が '999' の場合はメンション対象外
  bool _shouldMentionChatworkId(String cwId) {
    final trimmed = cwId.trim();
    if (trimmed.isEmpty) return false;
    if (trimmed.endsWith('999')) return false;
    return true;
  }

  // 現場ごとの最新連番の取得（sitesテーブルの repair_seq を参照）
  Future<void> _fetchNextSeq() async {
    try {
      final res = await _supabase
          .from('sites')
          .select('repair_seq')
          .eq('name', _siteName)
          .maybeSingle();

      int currentSeq = 0;
      if (res != null && res['repair_seq'] != null) {
        currentSeq = res['repair_seq'] as int;
      }

      setState(() {
        _nextSeq = currentSeq + 1;
      });
    } catch (e) {
      debugPrint('連番取得エラー: $e');
      setState(() {
        _nextSeq = 1;
      });
    }
  }

  @override
  void dispose() {
    _itemController.dispose();
    _placeController.dispose();
    super.dispose();
  }

  // カレンダー選択処理（希望日未入力時の警告対応）
  Future<void> _selectDate(BuildContext context, bool isContactDate) async {
    final DateTime minDate = isContactDate
        ? DateTime(2020)
        : DateTime(_contactDate.year, _contactDate.month, _contactDate.day);

    DateTime initialDate = isContactDate ? _contactDate : (_preferredDate ?? _contactDate);
    if (initialDate.isBefore(minDate)) {
      initialDate = minDate;
    }

    final picked = await showDatePicker(
      context: context,
      locale: const Locale('ja', 'JP'),
      initialDate: initialDate,
      firstDate: minDate,
      lastDate: DateTime(2030),
    );

    if (isContactDate) {
      if (picked != null) {
        setState(() {
          _contactDate = picked;
          if (_preferredDate != null && _preferredDate!.isBefore(DateTime(picked.year, picked.month, picked.day))) {
            _preferredDate = null;
          }
        });
      }
      return;
    }

    if (picked == null) {
      if (_preferredDate != null) return;

      final result = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          content: const Text('希望日に入力がありませんが、よろしいですか'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('いいえ（戻る）'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('はい'),
            ),
          ],
        ),
      );

      if (result == true) {
        setState(() => _preferredDate = null);
      } else {
        if (mounted) _selectDate(context, false);
      }
      return;
    }

    setState(() => _preferredDate = picked);
  }

  Future<String> _getOrCreateClientId() async {
    final prefs = await SharedPreferences.getInstance();
    String? clientId = prefs.getString('device_uuid');

    if (clientId == null) {
      clientId = 'client_${const Uuid().v4()}';
      await prefs.setString('device_uuid', clientId);
    }
    return clientId;
  }

  Future<String> _getIpAddress() async {
    try {
      final response = await http
          .get(Uri.parse('https://api.ipify.org?format=json'))
          .timeout(const Duration(seconds: 3));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return data['ip'] ?? 'Unknown';
      }
    } catch (e) {
      debugPrint('IP取得エラー: $e');
    }
    return 'Unknown';
  }

  String _getUserAgent() {
    if (kIsWeb) return 'Web Browser User';
    return 'Windows/Native App';
  }

  Future<int> _resolveActualFileSize(PlatformFile file) async {
    int actualSize = file.size;
    if (!kIsWeb && actualSize <= 0 && file.path != null) {
      try {
        actualSize = await File(file.path!).length();
      } catch (_) {}
    }
    return actualSize;
  }

  Future<void> _deleteCachedFileIfNeeded(PlatformFile file) async {
    if (!kIsWeb && file.path != null) {
      try {
        final cachedFile = File(file.path!);
        if (await cachedFile.exists()) {
          await cachedFile.delete();
        }
      } catch (_) {}
    }
  }

  Future<void> _pickAttachmentFiles(StateSetter? setDialogState) async {
    if (_selectedFiles.length >= maxAttachmentCount) {
      if (mounted) {
        await showDialog(
          context: context,
          builder: (errCtx) => AlertDialog(
            title: const Text('添付上限'),
            content: const Text('添付ファイルは最大$maxAttachmentCount個までです。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(errCtx),
                child: const Text('OK'),
              ),
            ],
          ),
        );
      }
      return;
    }

    try {
      final result = await FilePicker.platform.pickFiles(
        allowMultiple: true,
        withData: kIsWeb,
      );
      if (result == null || result.files.isEmpty) return;

      final maxBytes = maxFileSizeMB * 1024 * 1024;
      final List<PlatformFile> validFiles = [];
      final List<String> oversizedNames = [];
      bool countExceeded = false;

      for (final file in result.files) {
        final actualSize = await _resolveActualFileSize(file);
        if (actualSize > maxBytes) {
          oversizedNames.add(file.name);
          await _deleteCachedFileIfNeeded(file);
          continue;
        }
        if (_selectedFiles.length + validFiles.length >= maxAttachmentCount) {
          countExceeded = true;
          continue;
        }
        validFiles.add(file);
      }

      if (validFiles.isNotEmpty) {
        setState(() {
          _selectedFiles.addAll(validFiles);
        });
        setDialogState?.call(() {});
      }

      if ((oversizedNames.isNotEmpty || countExceeded) && mounted) {
        final List<String> messages = [];
        if (oversizedNames.isNotEmpty) {
          messages.add('${maxFileSizeMB}MBを超えるファイルは添付出来ません：\n・${oversizedNames.join('\n・')}');
        }
        if (countExceeded) {
          messages.add('添付ファイルは最大$maxAttachmentCount個までのため、超過分は追加されませんでした。');
        }

        await showDialog(
          context: context,
          builder: (errCtx) => AlertDialog(
            title: const Text('エラー'),
            content: Text(messages.join('\n\n')),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(errCtx),
                child: const Text('OK'),
              ),
            ],
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('ファイル選択エラー: $e')),
        );
      }
    }
  }

  Future<void> _showAttachmentDialog() async {
    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('添付ファイルの選択'),
              content: SizedBox(
                width: 420,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_selectedFiles.isEmpty)
                        const Text('添付ファイルはありません。')
                      else
                        ...List.generate(_selectedFiles.length, (index) {
                          final file = _selectedFiles[index];
                          final sizeMb = (file.size / 1024 / 1024).toStringAsFixed(2);
                          return Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                            decoration: BoxDecoration(
                              color: Colors.orange.shade50.withOpacity(0.45),
                              border: Border.all(color: Colors.orange.shade200),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.insert_drive_file, color: Colors.orange, size: 20),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(file.name, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
                                      Text('$sizeMb MB', style: const TextStyle(fontSize: 11, color: Colors.grey)),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.delete, color: Colors.red, size: 20),
                                  tooltip: '削除',
                                  onPressed: () {
                                    setState(() => _selectedFiles.removeAt(index));
                                    setDialogState(() {});
                                  },
                                ),
                              ],
                            ),
                          );
                        }),
                      const SizedBox(height: 12),
                      if (_selectedFiles.length < maxAttachmentCount)
                        Center(
                          child: ElevatedButton.icon(
                            icon: const Icon(Icons.folder_open),
                            label: Text(_selectedFiles.isEmpty ? 'ファイルを選択' : '添付を追加'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFFFF9800),
                              foregroundColor: Colors.white,
                            ),
                            onPressed: () => _pickAttachmentFiles(setDialogState),
                          ),
                        )
                      else
                        const Center(
                          child: Text(
                            '添付上限（$maxAttachmentCount件）に達しています',
                            style: TextStyle(fontSize: 12, color: Colors.black54),
                          ),
                        ),
                      const SizedBox(height: 8),
                      Text(
                        '※上限: 1ファイル${maxFileSizeMB}MB・最大${maxAttachmentCount}個',
                        style: const TextStyle(fontSize: 11, color: Colors.grey),
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('閉じる'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _removeAttachmentAt(int index) {
    setState(() {
      _selectedFiles.removeAt(index);
    });
  }

  Widget _buildAttachmentSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_selectedFiles.isEmpty) ...[
          Row(
            children: [
              ElevatedButton.icon(
                onPressed: _showAttachmentDialog,
                icon: const Icon(Icons.attach_file, size: 18),
                label: const Text('添付'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: Colors.black87,
                  side: const BorderSide(color: Colors.black38),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                ),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Text(
                  '添付ファイルなし',
                  style: TextStyle(fontSize: 13, color: Colors.black87),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ] else ...[
          ...List.generate(_selectedFiles.length, (index) {
            final file = _selectedFiles[index];
            final sizeMb = (file.size / 1024 / 1024).toStringAsFixed(2);
            return Container(
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.orange.shade300),
              ),
              child: Row(
                children: [
                  const Icon(Icons.insert_drive_file, color: Color(0xFFFF9800), size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          file.name,
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          '$sizeMb MB',
                          style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.red, size: 20),
                    tooltip: '削除',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    onPressed: () => _removeAttachmentAt(index),
                  ),
                ],
              ),
            );
          }),
          const SizedBox(height: 4),
          if (_selectedFiles.length < maxAttachmentCount)
            Row(
              children: [
                ElevatedButton.icon(
                  onPressed: _showAttachmentDialog,
                  icon: const Icon(Icons.attach_file, size: 18),
                  label: const Text('添付'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: Colors.black87,
                    side: const BorderSide(color: Colors.black38),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  '${_selectedFiles.length} /$maxAttachmentCount 件選択中',
                  style: const TextStyle(fontSize: 12, color: Colors.black54),
                ),
              ],
            )
          else
            Text(
              '添付上限（$maxAttachmentCount件）に達しています',
              style: const TextStyle(fontSize: 12, color: Colors.black54),
            ),
        ],
      ],
    );
  }

  String _normalizeSiteName(String raw) {
    return raw
        .replaceAll(RegExp(r'[\r\n]+'), ' ')
        .replaceAll('\u3000', ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  Future<void> _sendRepairChatworkNotification({
    required String title,
    required String body,
  }) async {
    final trimmedSiteName = _siteName.trim();
    if (trimmedSiteName.isEmpty) {
      debugPrint('現場名が空のため故障/交換Chatwork通知をスキップしました');
      return;
    }

    // 1. 現場マスタから chatwork_room_id を取得
    String? chatworkRoomId;
    final siteData = await _supabase
        .from('sites')
        .select('name, chatwork_room_id, is_deleted')
        .eq('name', trimmedSiteName)
        .maybeSingle();

    if (siteData != null) {
      final rawRoomId = siteData['chatwork_room_id']?.toString().trim();
      if (rawRoomId != null && rawRoomId.isNotEmpty) {
        chatworkRoomId = rawRoomId;
      }
    }

    if (chatworkRoomId == null) {
      final normalizedTarget = _normalizeSiteName(trimmedSiteName);
      final allSites = await _supabase
          .from('sites')
          .select('name, chatwork_room_id, is_deleted')
          .eq('is_deleted', false);
      for (final row in allSites) {
        final rowName = _normalizeSiteName(row['name']?.toString() ?? '');
        if (rowName == normalizedTarget) {
          final rawRoomId = row['chatwork_room_id']?.toString().trim();
          if (rawRoomId != null && rawRoomId.isNotEmpty) {
            chatworkRoomId = rawRoomId;
          }
          break;
        }
      }
    }

    // room_id が未設定・空欄の場合はエラーにせずスキップ
    if (chatworkRoomId == null || chatworkRoomId.isEmpty) {
      debugPrint('Chatwork roomID未設定のため故障/交換通知をスキップしました（現場: $trimmedSiteName）');
      return;
    }

    // 2. 現場名と現場責任者が合致する担当者を動的取得
    final targetSitesQuery = await _supabase
        .from('manager_target_sites')
        .select('manager_id, site_name');

    final normalizedRepairSite = _normalizeSiteName(trimmedSiteName);
    final Set<int> matchedManagerIds = {};
    for (final row in targetSitesQuery) {
      final rawTargetSite = row['site_name']?.toString() ?? '';
      final normalizedTargetSite = _normalizeSiteName(rawTargetSite);
      if (normalizedTargetSite == '全現場' || normalizedTargetSite == normalizedRepairSite) {
        final mgrId = row['manager_id'];
        if (mgrId is int) {
          matchedManagerIds.add(mgrId);
        } else if (mgrId != null) {
          final parsed = int.tryParse(mgrId.toString());
          if (parsed != null) matchedManagerIds.add(parsed);
        }
      }
    }

    List<ManagerRow> matchedManagers = [];
    if (matchedManagerIds.isNotEmpty) {
      final managersRes = await _supabase
          .from('messaging_managers')
          .select()
          .inFilter('id', matchedManagerIds.toList());
      matchedManagers = (managersRes as List)
          .map((e) => ManagerRow.from(e as Map))
          .toList();
    }

    // 合致する担当者かつ有効ID（空・末尾999以外）のみメンション付与
    final StringBuffer mentionsBuffer = StringBuffer();
    final Set<String> addedChatworkIds = {};
    for (final mgr in matchedManagers) {
      final cwId = mgr['chatwork_id']?.toString().trim() ?? '';
      final mgrName = mgr['manager_name']?.toString().trim() ?? '';
      if (_shouldMentionChatworkId(cwId) && !addedChatworkIds.contains(cwId)) {
        addedChatworkIds.add(cwId);
        mentionsBuffer.writeln('[To:$cwId]故障/交換担当者（$mgrName）');
      }
    }

    final String chatworkMentions = mentionsBuffer.toString();
    final String chatMessage =
        "$chatworkMentions"
        "[info][title]$title[/title]"
        "$body"
        "[/info]";

    await _supabase.functions.invoke(
      'send-chatwork',
      body: {
        'roomId': chatworkRoomId,
        'apiToken': 'c0138617300d4b0765177d802d7fdc1b',
        'message': chatMessage,
      },
    );
  }

  Future<void> _submitData() async {
    if (_preferredDate == null) {
      final confirmPreferredDate = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          content: const Text('「希望日」の入力がありませんがよろしいですか'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('いいえ（戻る）'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('はい'),
            ),
          ],
        ),
      );

      if (confirmPreferredDate != true) return;
    }

    final confirm = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        content: const Text('登録してよろしいですか'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('いいえ（戻る）'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('はい'),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    setState(() => _isLoading = true);

    try {
      final dateFormat = DateFormat('yyyy-MM-dd');

      final String clientId = await _getOrCreateClientId();
      final String ipAddress = await _getIpAddress();
      final String userAgent = _getUserAgent();

      final String rawInputUser =
          (widget.inputUserName != null && widget.inputUserName!.trim().isNotEmpty)
              ? widget.inputUserName!.trim()
              : (widget.siteData['input_user_name']?.toString().trim() ?? '');
      final String? normalizedInputUser =
          rawInputUser.isNotEmpty ? rawInputUser : null;
      final String displayInputUser = normalizedInputUser ?? '未設定';

      final List<String> uploadedUrls = [];
      final List<String> uploadedNames = [];

      for (int i = 0; i < _selectedFiles.length; i++) {
        final file = _selectedFiles[i];

        final extension = file.name.contains('.')
            ? file.name.split('.').last
            : '';
        final safeFileName =
            '${DateTime.now().millisecondsSinceEpoch}_${i}_file${extension.isNotEmpty ? '.$extension' : ''}';
        final path = 'repairs/$safeFileName';

        if (kIsWeb) {
          if (file.bytes == null) continue;
          await _supabase.storage.from('attachments').uploadBinary(path, file.bytes!);
        } else {
          if (file.bytes != null) {
            await _supabase.storage.from('attachments').uploadBinary(path, file.bytes!);
          } else if (file.path != null) {
            await _supabase.storage.from('attachments').upload(path, File(file.path!));
          } else {
            continue;
          }
        }

        final publicUrl = _supabase.storage.from('attachments').getPublicUrl(path);

        uploadedUrls.add(publicUrl);
        uploadedNames.add(file.name);
      }

      final String? attachmentUrl = uploadedUrls.isNotEmpty ? uploadedUrls.join('\n') : null;
      final String? attachmentName = uploadedNames.isNotEmpty ? uploadedNames.join('\n') : null;

      final insertData = {
        'site': _siteName,
        'site_seq': _nextSeq,
        'contact_date': dateFormat.format(_contactDate),
        'preferred_date': _preferredDate != null ? dateFormat.format(_preferredDate!) : null,
        'fast': _isFast,
        'item': _itemController.text.trim(),
        'place': _placeController.text.trim(),
        'is_exchange': _isExchange,
        'is_repair': _isRepair,
        'is_return': _isReturn,
        'status': 1,
        'admin_name': normalizedInputUser,
        'attachment_url': attachmentUrl,
        'attachment_name': attachmentName,
        'client_id': clientId,
        'ip_address': ipAddress,
        'user_agent': userAgent,
        'created_at': DateTime.now().toUtc().toIso8601String(),
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      };

      await _supabase.from('repairs').insert(insertData);

      if (_nextSeq != null) {
        await _supabase
            .from('sites')
            .update({'repair_seq': _nextSeq})
            .eq('name', _siteName);
      }

      final String fastNotice = _isFast ? '最短希望：あり' : '最短希望：なし';
      final List<String> types = [];
      if (_isExchange) types.add('交換');
      if (_isRepair) types.add('現場修理');
      if (_isReturn) types.add('返却');
      final String typeText = types.isNotEmpty ? types.join(', ') : '未指定';

      final String attachmentNotice = uploadedNames.isEmpty
          ? ''
          : (uploadedNames.length == 1
              ? '添付あり: ${uploadedNames.first}'
              : '添付あり（${uploadedNames.length}件）:\n${uploadedNames.join('\n')}');

      final String notificationBody =
          "現場：$_siteName\n"
          "入力者：$displayInputUser\n"
          "連番：${_nextSeq ?? ''}\n"
          "品名・症状：${_itemController.text.trim()}\n"
          "希望日：${_preferredDate != null ? dateFormat.format(_preferredDate!) : '未指定'}\n"
          "区分：$typeText\n"
          "$fastNotice\n"
          "$attachmentNotice";

      await _sendRepairChatworkNotification(
        title: '故障／交換依頼通知',
        body: notificationBody,
      );

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("故障／交換依頼を登録し、Chatwork通知を送信しました")),
        );
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('登録エラー: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dateFormat = DateFormat('yyyy-MM-dd');

    return Scaffold(
      backgroundColor: const Color(0xFFFFF3E0),
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(60.0),
        child: AppBar(
          backgroundColor: const Color(0xFFFFB74D),
          foregroundColor: Colors.black87,
          elevation: 1,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: () => Navigator.pop(context),
          ),
          title: Row(
            children: [
              Expanded(
                child: Text(
                  '故障/交換依頼（$_siteName）',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: Colors.black26),
                ),
                child: Text(
                  '連番: ${_nextSeq ?? '-'}',
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(16.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('連絡日', style: TextStyle(fontSize: 14, color: Colors.black87, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 4),
                  InkWell(
                    onTap: () => _selectDate(context, true),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.9),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: Colors.black26),
                      ),
                      child: Text(
                        '連絡日 : ${dateFormat.format(_contactDate)}',
                        style: const TextStyle(fontSize: 15, color: Colors.purple),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),

                  const Text('希望日', style: TextStyle(fontSize: 14, color: Colors.black87, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 4),
                  InkWell(
                    onTap: () => _selectDate(context, false),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.9),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: Colors.black26),
                      ),
                      child: Text(
                        _preferredDate != null
                            ? '希望日 : ${dateFormat.format(_preferredDate!)}'
                            : '希望日を選択',
                        style: TextStyle(
                          fontSize: 15,
                          color: _preferredDate != null ? Colors.purple : Colors.purple.shade300,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),

                  Row(
                    children: [
                      const Text('最短希望', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                      const SizedBox(width: 8),
                      Checkbox(
                        value: _isFast,
                        onChanged: (v) => setState(() => _isFast = v ?? false),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  const Text('品名・症状', style: TextStyle(fontSize: 14, color: Colors.black87, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 4),
                  TextField(
                    controller: _itemController,
                    maxLines: 3,
                    keyboardType: TextInputType.multiline,
                    decoration: InputDecoration(
                      fillColor: Colors.white,
                      filled: true,
                      hintText: "例：セーバーソーが動かないので交換下さい",
                      suffixIcon: const Icon(Icons.mic, color: Colors.grey),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                  const SizedBox(height: 16),

                  const Text('場所', style: TextStyle(fontSize: 14, color: Colors.black87, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 4),
                  TextField(
                    controller: _placeController,
                    decoration: InputDecoration(
                      fillColor: Colors.white,
                      filled: true,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                      hintText: "例：尼崎",
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                  const SizedBox(height: 20),

                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      _buildOptionCheckbox('交換', _isExchange, (v) => setState(() => _isExchange = v)),
                      _buildOptionCheckbox('現場修理', _isRepair, (v) => setState(() => _isRepair = v)),
                      _buildOptionCheckbox('返却', _isReturn, (v) => setState(() => _isReturn = v)),
                    ],
                  ),
                  const SizedBox(height: 20),

                  _buildAttachmentSection(),
                  const SizedBox(height: 28),

                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFFFE082),
                        foregroundColor: Colors.black87,
                        side: const BorderSide(color: Colors.purple, width: 1.5),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(25),
                        ),
                      ),
                      onPressed: _submitData,
                      child: const Text('登 録', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _buildOptionCheckbox(String label, bool value, ValueChanged<bool> onChanged) {
    return Column(
      children: [
        Text(label, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
        Checkbox(
          value: value,
          onChanged: (v) => onChanged(v ?? false),
        ),
      ],
    );
  }
}