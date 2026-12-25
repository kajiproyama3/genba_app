import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:file_picker/file_picker.dart';
import 'package:url_launcher/url_launcher.dart';
import 'dart:io';

import 'admin_top_page.dart';
import 'admin_session.dart';
import 'edit_order_page.dart';
import 'edit_return_page.dart';
import 'edit_repair_page.dart';

class MessageEditPage extends StatefulWidget {
  final Map<String, dynamic> messageData;

  const MessageEditPage({super.key, required this.messageData});

  @override
  State<MessageEditPage> createState() => _MessageEditPageState();
}

class _MessageEditPageState extends State<MessageEditPage> {
  // ★ 既存機能（注文・返却・故障交換）と共通の上限設定
  static const int maxFileSizeMB = 100;
  static const int maxAttachmentCount = 10;

  final _supabase = Supabase.instance.client;
  late TextEditingController _contentController;
  late DateTime _selectedDate;
  late String _siteName;
  late String _inputSite;
  late bool _isAllSites;
  late bool _isInputSiteMode;

  // ★ 既存添付（URLとファイル名のペア）
  final List<Map<String, String>> _existingAttachments = [];
  // ★ 新規追加添付ファイル保持リスト（未保存）
  final List<PlatformFile> _newSelectedFiles = [];
  bool _isUploading = false;

  int get _totalAttachmentCount =>
      _existingAttachments.length + _newSelectedFiles.length;

  @override
  void initState() {
    super.initState();
    _contentController =
        TextEditingController(text: widget.messageData['content'] ?? '');

    final dateStr = widget.messageData['date']?.toString();
    _selectedDate = dateStr != null
        ? DateTime.tryParse(dateStr) ?? DateTime.now()
        : DateTime.now();

    _siteName = widget.messageData['site_name']?.toString() ?? '';
    _inputSite = widget.messageData['input_site']?.toString() ?? '';

    _isInputSiteMode = _inputSite.isNotEmpty;
    _isAllSites = (_siteName == '全現場');

    _initExistingAttachments();
  }

  void _initExistingAttachments() {
    final rawUrls = widget.messageData['attachment_url']?.toString() ?? '';
    final rawNames = widget.messageData['attachment_name']?.toString() ?? '';

    final urls = rawUrls
        .split('\n')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    final names = rawNames.split('\n').map((e) => e.trim()).toList();

    for (int i = 0; i < urls.length; i++) {
      final name = (i < names.length && names[i].isNotEmpty)
          ? names[i]
          : '添付ファイル ${i + 1}';
      _existingAttachments.add({
        'url': urls[i],
        'name': name,
      });
    }
  }

  @override
  void dispose() {
    _contentController.dispose();
    super.dispose();
  }

  int? _parseInt(dynamic val) {
    if (val == null) return null;
    if (val is int) return val;
    return int.tryParse(val.toString());
  }

  bool _isPreviewableFile(String fileName) {
    final lower = fileName.toLowerCase();
    const previewableExts = [
      '.jpg',
      '.jpeg',
      '.png',
      '.gif',
      '.webp',
      '.bmp',
      '.pdf',
      '.txt',
      '.mp4',
      '.webm',
      '.mov',
    ];
    return previewableExts.any((ext) => lower.endsWith(ext));
  }

  Future<void> _previewAttachment(String url, String fileName) async {
    if (!_isPreviewableFile(fileName)) {
      if (!mounted) return;
      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('プレビュー'),
          content: const Text('この形式はプレビューできません。ダウンロードしてからご利用ください。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }

    final uri = Uri.tryParse(url);
    if (uri != null && await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  Future<void> _downloadAttachment(String url, String fileName) async {
    final separator = url.contains('?') ? '&' : '?';
    final downloadUrl =
        '$url${separator}download=${Uri.encodeComponent(fileName)}';
    final uri = Uri.tryParse(downloadUrl);
    if (uri != null && await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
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

  Future<void> _pickAttachmentFiles([StateSetter? setDialogState]) async {
    if (_totalAttachmentCount >= maxAttachmentCount) {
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
        if (_totalAttachmentCount + validFiles.length >= maxAttachmentCount) {
          countExceeded = true;
          continue;
        }
        validFiles.add(file);
      }

      if (validFiles.isNotEmpty) {
        setState(() {
          _newSelectedFiles.addAll(validFiles);
        });
        setDialogState?.call(() {});
      }

      if ((oversizedNames.isNotEmpty || countExceeded) && mounted) {
        final List<String> messages = [];
        if (oversizedNames.isNotEmpty) {
          messages.add(
              '${maxFileSizeMB}MBを超えるファイルは添付出来ません：\n・${oversizedNames.join('\n・')}');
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

  Future<void> _replaceExistingAttachment(
    int index,
    StateSetter setDialogState,
  ) async {
    try {
      final result = await FilePicker.platform.pickFiles(
        allowMultiple: false,
        withData: kIsWeb,
      );
      if (result == null || result.files.isEmpty) return;

      final file = result.files.first;
      final maxBytes = maxFileSizeMB * 1024 * 1024;
      final actualSize = await _resolveActualFileSize(file);

      if (actualSize > maxBytes) {
        await _deleteCachedFileIfNeeded(file);
        if (mounted) {
          await showDialog(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('エラー'),
              content:
                  Text('${maxFileSizeMB}MBを超えるファイルは添付出来ません：\n・${file.name}'),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('OK'),
                ),
              ],
            ),
          );
        }
        return;
      }

      setState(() {
        _existingAttachments.removeAt(index);
        _newSelectedFiles.add(file);
      });
      setDialogState(() {});
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('ファイル変更エラー: $e')),
        );
      }
    }
  }

  Future<void> _replaceNewFile(
    int index,
    StateSetter setDialogState,
  ) async {
    try {
      final result = await FilePicker.platform.pickFiles(
        allowMultiple: false,
        withData: kIsWeb,
      );
      if (result == null || result.files.isEmpty) return;

      final file = result.files.first;
      final maxBytes = maxFileSizeMB * 1024 * 1024;
      final actualSize = await _resolveActualFileSize(file);

      if (actualSize > maxBytes) {
        await _deleteCachedFileIfNeeded(file);
        if (mounted) {
          await showDialog(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('エラー'),
              content:
                  Text('${maxFileSizeMB}MBを超えるファイルは添付出来ません：\n・${file.name}'),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('OK'),
                ),
              ],
            ),
          );
        }
        return;
      }

      setState(() {
        _newSelectedFiles[index] = file;
      });
      setDialogState(() {});
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('ファイル変更エラー: $e')),
        );
      }
    }
  }

  Future<void> _showAttachmentDialog() async {
    await showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('ファイルの添付'),
              content: SizedBox(
                width: 480,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_existingAttachments.isEmpty &&
                          _newSelectedFiles.isEmpty)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 12),
                          child: Text('添付ファイルはありません。'),
                        ),
                      // 既存の添付ファイル
                      ...List.generate(_existingAttachments.length, (index) {
                        final att = _existingAttachments[index];
                        final url = att['url'] ?? '';
                        final name = att['name'] ?? '添付ファイル';
                        return Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: Colors.grey.shade300),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.insert_drive_file,
                                  color: Color(0xFF4CAF50), size: 22),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  name,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 13),
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.visibility,
                                    color: Colors.blue, size: 20),
                                tooltip: 'プレビュー',
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 4),
                                constraints: const BoxConstraints(),
                                onPressed: () => _previewAttachment(url, name),
                              ),
                              IconButton(
                                icon: const Icon(Icons.download,
                                    color: Colors.blue, size: 20),
                                tooltip: 'ダウンロード',
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 4),
                                constraints: const BoxConstraints(),
                                onPressed: () => _downloadAttachment(url, name),
                              ),
                              TextButton(
                                onPressed: () => _replaceExistingAttachment(
                                    index, setDialogState),
                                style: TextButton.styleFrom(
                                  padding:
                                      const EdgeInsets.symmetric(horizontal: 6),
                                  minimumSize: Size.zero,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                child: const Text(
                                  '変更',
                                  style: TextStyle(
                                      fontSize: 13, color: Colors.blue),
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.delete,
                                    color: Colors.red, size: 20),
                                tooltip: '削除',
                                padding: const EdgeInsets.only(left: 4),
                                constraints: const BoxConstraints(),
                                onPressed: () {
                                  setState(() =>
                                      _existingAttachments.removeAt(index));
                                  setDialogState(() {});
                                },
                              ),
                            ],
                          ),
                        );
                      }),
                      // 新規追加した添付ファイル（未保存）
                      ...List.generate(_newSelectedFiles.length, (index) {
                        final file = _newSelectedFiles[index];
                        return Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF1F8E9),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: Colors.green.shade300),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.insert_drive_file,
                                  color: Color(0xFF4CAF50), size: 22),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '${file.name}（未保存）',
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 13),
                                ),
                              ),
                              TextButton(
                                onPressed: () =>
                                    _replaceNewFile(index, setDialogState),
                                style: TextButton.styleFrom(
                                  padding:
                                      const EdgeInsets.symmetric(horizontal: 6),
                                  minimumSize: Size.zero,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                child: const Text(
                                  '変更',
                                  style: TextStyle(
                                      fontSize: 13, color: Colors.blue),
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.delete,
                                    color: Colors.red, size: 20),
                                tooltip: '削除',
                                padding: const EdgeInsets.only(left: 4),
                                constraints: const BoxConstraints(),
                                onPressed: () {
                                  setState(
                                      () => _newSelectedFiles.removeAt(index));
                                  setDialogState(() {});
                                },
                              ),
                            ],
                          ),
                        );
                      }),
                      const SizedBox(height: 12),
                      if (_totalAttachmentCount < maxAttachmentCount)
                        Center(
                          child: OutlinedButton.icon(
                            icon: const Icon(Icons.attach_file, size: 18),
                            label: const Text('添付を追加'),
                            style: OutlinedButton.styleFrom(
                              backgroundColor: Colors.white,
                              foregroundColor: Colors.blue,
                              side: const BorderSide(color: Colors.blue),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(20),
                              ),
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 20, vertical: 10),
                            ),
                            onPressed: () =>
                                _pickAttachmentFiles(setDialogState),
                          ),
                        )
                      else
                        const Center(
                          child: Text(
                            '添付上限（$maxAttachmentCount件）に達しています',
                            style:
                                TextStyle(fontSize: 12, color: Colors.black54),
                          ),
                        ),
                      const SizedBox(height: 8),
                      const Text(
                        '※上限: 1ファイル$maxFileSizeMB MB・最大$maxAttachmentCount個',
                        style: TextStyle(fontSize: 11, color: Colors.grey),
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

  Future<List<Map<String, String>>> _uploadNewSelectedFiles() async {
    final List<Map<String, String>> uploaded = [];

    for (int i = 0; i < _newSelectedFiles.length; i++) {
      final file = _newSelectedFiles[i];
      final extension =
          file.name.contains('.') ? file.name.split('.').last : '';
      final safeFileName =
          '${DateTime.now().millisecondsSinceEpoch}_${i}_file${extension.isNotEmpty ? '.$extension' : ''}';
      final storagePath = 'messages/$safeFileName';

      if (kIsWeb) {
        if (file.bytes == null) continue;
        await _supabase.storage
            .from('attachments')
            .uploadBinary(storagePath, file.bytes!);
      } else {
        if (file.bytes != null) {
          await _supabase.storage
              .from('attachments')
              .uploadBinary(storagePath, file.bytes!);
        } else if (file.path != null) {
          await _supabase.storage
              .from('attachments')
              .upload(storagePath, File(file.path!));
        } else {
          continue;
        }
      }

      final publicUrl =
          _supabase.storage.from('attachments').getPublicUrl(storagePath);
      uploaded.add({
        'url': publicUrl,
        'name': file.name,
      });
    }

    return uploaded;
  }

  String _sourceTypeLabel(String? type) {
    switch (type) {
      case 'order':
        return '受注';
      case 'return':
        return '返却';
      case 'repair':
        return '故障/交換';
      default:
        return '';
    }
  }

  Future<void> _openSourceRecord() async {
    final sourceType = widget.messageData['source_type']?.toString().trim();
    final int? sourceId = _parseInt(widget.messageData['source_id']);
    if (sourceType == null || sourceType.isEmpty || sourceId == null) return;

    try {
      if (sourceType == 'order') {
        final row = await _supabase
            .from('orders')
            .select()
            .eq('id', sourceId)
            .maybeSingle();
        if (row == null) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('元の受注データが見つかりませんでした')),
            );
          }
          return;
        }
        if (!mounted) return;
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => EditOrderPage(
              orderId: sourceId,
              isManager: true,
              isReadOnly: row['operation_type'] == 'DELETE',
            ),
          ),
        );
      } else if (sourceType == 'return') {
        final row = await _supabase
            .from('returns')
            .select()
            .eq('id', sourceId)
            .maybeSingle();
        if (row == null) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('元の返却データが見つかりませんでした')),
            );
          }
          return;
        }
        if (!mounted) return;
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => EditReturnPage(
              returnData: Map<String, dynamic>.from(row),
              isManager: true,
              isReadOnly: row['operation_type'] == 'DELETE',
            ),
          ),
        );
      } else if (sourceType == 'repair') {
        final row = await _supabase
            .from('repairs')
            .select()
            .eq('id', sourceId)
            .maybeSingle();
        if (row == null) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('元の故障/交換データが見つかりませんでした')),
            );
          }
          return;
        }
        if (!mounted) return;
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => EditRepairPage(
              repairData: Map<String, dynamic>.from(row),
              isManager: true,
              isReadOnly: row['operation_type'] == 'DELETE',
            ),
          ),
        );
      }
    } catch (e) {
      debugPrint('元情報遷移エラー: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('元情報の表示に失敗しました: $e')),
        );
      }
    }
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

  Future<String> _buildDynamicChatworkMentions(
      String targetSite, String roleLabel) async {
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

    List matchedManagers = [];
    if (matchedManagerIds.isNotEmpty) {
      final managersRes = await _supabase
          .from('messaging_managers')
          .select()
          .inFilter('id', matchedManagerIds.toList());
      matchedManagers = managersRes as List;
    }

    final StringBuffer mentionsBuffer = StringBuffer();
    final Set<String> addedChatworkIds = {};
    for (final rawMgr in matchedManagers) {
      final mgr = Map<String, dynamic>.from(rawMgr as Map);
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
    final targetSite = _isInputSiteMode
        ? _inputSite
        : (_isAllSites ? '全現場' : (_siteName.isEmpty ? '全現場' : _siteName));
    final oldContent = widget.messageData['content']?.toString() ?? '';

    try {
      final id = widget.messageData['id'];
      await _supabase.from('messages').delete().eq('id', id);

      final chatworkMentions =
          await _buildDynamicChatworkMentions(targetSite, 'メッセージ発信');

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
    if (content.isEmpty && _totalAttachmentCount == 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('メッセージまたは添付ファイルを入力下さい')),
      );
      return;
    }

    setState(() => _isUploading = true);

    final dateStr =
        "${_selectedDate.year}-${_selectedDate.month.toString().padLeft(2, '0')}-${_selectedDate.day.toString().padLeft(2, '0')}";
    final adminName = AdminSession().currentAdminName;
    final targetSite = _isInputSiteMode
        ? _inputSite
        : (_isAllSites ? '全現場' : (_siteName.isEmpty ? '全現場' : _siteName));

    try {
      final uploadedNewFiles = await _uploadNewSelectedFiles();
      final List<Map<String, String>> finalAttachments = [
        ..._existingAttachments,
        ...uploadedNewFiles,
      ];

      final String? finalUrl = finalAttachments.isNotEmpty
          ? finalAttachments.map((e) => e['url']!).join('\n')
          : null;
      final String? finalName = finalAttachments.isNotEmpty
          ? finalAttachments.map((e) => e['name']!).join('\n')
          : null;

      final id = widget.messageData['id'];
      await _supabase.from('messages').update({
        'date': dateStr,
        'content': content,
        'admin_name': adminName,
        'attachment_url': finalUrl,
        'attachment_name': finalName,
      }).eq('id', id);

      final chatworkMentions =
          await _buildDynamicChatworkMentions(targetSite, 'メッセージ発信');
      final String attachmentLine = (finalName != null && finalName.isNotEmpty)
          ? "添付ファイル：\n$finalName\n"
          : "";

      final String chatMessage =
          "$chatworkMentions"
          "[info][title]メッセージ編集通知[/title]"
          "編集者：${adminName ?? '管理者'}\n"
          "対象現場：$targetSite\n"
          "更新後メッセージ：$content\n"
          "$attachmentLine"
          "[/info]";

      await _sendMessageChatworkNotification(
        targetSite: targetSite,
        chatMessage: chatMessage,
      );

      if (mounted) {
        setState(() => _isUploading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('保存しました')),
        );
        _navigateToAdminTop();
      }
    } catch (e) {
      debugPrint('保存エラー: $e');
      if (mounted) {
        setState(() => _isUploading = false);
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

  /// 編集画面本体：受注編集画面と同様のプレビュー・ダウンロードのみ（削除アイコンなし）
  Widget _buildAttachmentSection() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.grey.shade400),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                '添付ファイル',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
              ),
              OutlinedButton.icon(
                onPressed: _isUploading ? null : _showAttachmentDialog,
                icon: const Icon(Icons.attach_file,
                    size: 18, color: Color(0xFF1A73E8)),
                label: Text(
                  _totalAttachmentCount == 0 ? '添付' : '変更',
                  style: const TextStyle(
                      color: Color(0xFF1A73E8), fontWeight: FontWeight.bold),
                ),
                style: OutlinedButton.styleFrom(
                  backgroundColor: Colors.white,
                  side: const BorderSide(color: Color(0xFF1A73E8)),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(20)),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (_totalAttachmentCount == 0)
            Text(
              '添付ファイルなし（最大$maxAttachmentCount個・1個${maxFileSizeMB}MB）',
              style: const TextStyle(fontSize: 13, color: Colors.black54),
            ),
          if (_existingAttachments.isNotEmpty)
            ...List.generate(_existingAttachments.length, (index) {
              final item = _existingAttachments[index];
              final fileName = item['name']!;
              final fileUrl = item['url']!;
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        fileName,
                        style: const TextStyle(
                            fontSize: 13, color: Colors.black87),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.visibility,
                          color: Color(0xFF1A73E8), size: 20),
                      tooltip: 'プレビュー',
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      constraints: const BoxConstraints(),
                      onPressed: () => _previewAttachment(fileUrl, fileName),
                    ),
                    IconButton(
                      icon: const Icon(Icons.download,
                          color: Color(0xFF1A73E8), size: 20),
                      tooltip: 'ダウンロード',
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      constraints: const BoxConstraints(),
                      onPressed: () => _downloadAttachment(fileUrl, fileName),
                    ),
                  ],
                ),
              );
            }),
          if (_newSelectedFiles.isNotEmpty) ...[
            if (_existingAttachments.isNotEmpty) const Divider(height: 16),
            ...List.generate(_newSelectedFiles.length, (index) {
              final file = _newSelectedFiles[index];
              final sizeMb = (file.size / 1024 / 1024).toStringAsFixed(2);
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  '新規（未保存）: ${file.name} ($sizeMb MB)',
                  style:
                      const TextStyle(fontSize: 13, color: Color(0xFF009856)),
                  overflow: TextOverflow.ellipsis,
                ),
              );
            }),
          ],
          if (_totalAttachmentCount > 0)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                '$_totalAttachmentCount / $maxAttachmentCount 件添付中',
                style: const TextStyle(fontSize: 12, color: Colors.black54),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dateFormatted =
        "${_selectedDate.year}/${_selectedDate.month.toString().padLeft(2, '0')}/${_selectedDate.day.toString().padLeft(2, '0')}";

    final sourceType = widget.messageData['source_type']?.toString().trim();
    final int? sourceId = _parseInt(widget.messageData['source_id']);
    final int? sourceSeq = _parseInt(widget.messageData['source_seq']);
    final bool hasLinkedSource =
        sourceType != null && sourceType.isNotEmpty && sourceId != null;

    final String displaySite = _isInputSiteMode
        ? _inputSite
        : (_isAllSites ? '全現場' : (_siteName.isEmpty ? '全現場' : _siteName));
    final String sourceKeyText = sourceSeq != null
        ? '${_sourceTypeLabel(sourceType)}：$displaySite-$sourceSeq'
        : '${_sourceTypeLabel(sourceType)}：$displaySite';

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          '管理者画面\n編集（メッセージ）',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 18, color: Colors.white),
        ),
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
                  style: const TextStyle(
                      fontSize: 18, fontWeight: FontWeight.bold),
                ),
              ),
            ),
            const SizedBox(height: 16),

            Text(_isInputSiteMode ? '入力現場' : '現場名',
                style: const TextStyle(fontSize: 16)),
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
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.bold),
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
                        _isAllSites
                            ? ''
                            : (_siteName.isEmpty ? '全現場' : _siteName),
                        style: const TextStyle(
                            fontSize: 16, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Container(
                    height: 48,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: _isAllSites
                          ? Colors.amber
                          : const Color(0xFFEFF5B8),
                      border: Border.all(color: Colors.black),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Text('全現場',
                        style: TextStyle(
                            fontSize: 16, fontWeight: FontWeight.bold)),
                  ),
                ],
              ),

            if (hasLinkedSource) ...[
              const SizedBox(height: 16),
              const Text('元情報', style: TextStyle(fontSize: 16)),
              const SizedBox(height: 6),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF1AB),
                  border:
                      Border.all(color: const Color(0xFFFFD505), width: 1.5),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        sourceKeyText,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                          color: Colors.black,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: Colors.black,
                        side: const BorderSide(color: Colors.black87),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 6),
                      ),
                      onPressed: _openSourceRecord,
                      icon: const Icon(Icons.open_in_new, size: 16),
                      label: const Text(
                        '元情報',
                        style: TextStyle(
                            fontSize: 13, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
              ),
            ],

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
            const SizedBox(height: 16),

            _buildAttachmentSection(),
            const SizedBox(height: 30),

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
                  child: const Text('削除',
                      style:
                          TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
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
                onPressed: _isUploading ? null : _saveMessage,
                child: _isUploading
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('保存する',
                        style: TextStyle(
                            fontSize: 16, fontWeight: FontWeight.bold)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}