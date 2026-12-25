import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import 'package:http/http.dart' as http;
import 'package:flutter/foundation.dart' show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:file_picker/file_picker.dart';
import 'package:url_launcher/url_launcher.dart';
import 'dart:convert';
import 'dart:io';
import 'admin_session.dart';

class _ExistingAttachmentItem {
  String url;
  String name;

  _ExistingAttachmentItem({
    required this.url,
    required this.name,
  });
}

class EditRepairPage extends StatefulWidget {
  final Map<String, dynamic> repairData;
  final bool isManager;
  final String? inputUserName;
  final bool isReadOnly;

  const EditRepairPage({
    super.key,
    required this.repairData,
    this.isManager = true,
    this.inputUserName,
    this.isReadOnly = false,
  });

  @override
  State<EditRepairPage> createState() => _EditRepairPageState();
}

class _EditRepairPageState extends State<EditRepairPage> {
  static const int maxFileSizeMB = 100;
  static const int maxAttachmentCount = 10;

  final _supabase = Supabase.instance.client;

  late String _siteName;
  int? _siteSeq;

  DateTime? _contactDate;
  DateTime? _preferredDate;
  bool _isFast = false;

  bool _isExchange = false;
  bool _isRepair = false;
  bool _isReturn = false;

  int _selectedStatus = 1;

  late TextEditingController _itemController;
  late TextEditingController _placeController;

  final List<_ExistingAttachmentItem> _existingAttachments = [];
  final List<PlatformFile> _newSelectedFiles = [];

  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _siteName = widget.repairData['site'] ?? '';
    _siteSeq = widget.repairData['site_seq'];
    _itemController = TextEditingController(text: widget.repairData['item'] ?? '');
    _placeController = TextEditingController(text: widget.repairData['place'] ?? '');

    _checkAndDeleteGuard();
  }

  /// Chatworkメンション対象可否判定
  /// 空文字・未登録、または末尾が '999' の場合はメンション対象外
  bool _shouldMentionChatworkId(String cwId) {
    final trimmed = cwId.trim();
    if (trimmed.isEmpty) return false;
    if (trimmed.endsWith('999')) return false;
    return true;
  }

  String? _resolveAdminNameForSave() {
    final passedInputUser =
        (widget.inputUserName != null && widget.inputUserName!.trim().isNotEmpty)
            ? widget.inputUserName!.trim()
            : null;
    if (passedInputUser != null) return passedInputUser;

    if (widget.isManager) {
      final sessionAdmin = AdminSession().currentAdminName?.trim();
      if (sessionAdmin != null && sessionAdmin.isNotEmpty) {
        return sessionAdmin;
      }
    }
    return null;
  }

  bool _isMobileDevice(BuildContext context) {
    final isMobilePlatform = defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.android;
    final isNarrowScreen = MediaQuery.of(context).size.width < 600;
    return isMobilePlatform || isNarrowScreen;
  }

  void _parseExistingAttachments(String? rawUrls, String? rawNames) {
    _existingAttachments.clear();
    if (rawUrls == null || rawUrls.trim().isEmpty) return;

    final urlList = rawUrls
        .split('\n')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    final nameList = (rawNames ?? '')
        .split('\n')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();

    for (int i = 0; i < urlList.length; i++) {
      final fallbackName = '添付ファイル_${i + 1}';
      final itemName = (i < nameList.length && nameList[i].isNotEmpty)
          ? nameList[i]
          : fallbackName;
      _existingAttachments.add(
        _ExistingAttachmentItem(url: urlList[i], name: itemName),
      );
    }
  }

  int get _totalAttachmentCount => _existingAttachments.length + _newSelectedFiles.length;

  List<String> get _allAttachmentDisplayNames => [
        ..._existingAttachments.map((e) => e.name),
        ..._newSelectedFiles.map((f) => f.name),
      ];

  bool _isImageFile(String fileName) {
    final lower = fileName.toLowerCase();
    return lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.png') ||
        lower.endsWith('.gif') ||
        lower.endsWith('.webp');
  }

  bool _isPreviewable(String fileName) {
    final lower = fileName.toLowerCase();
    return _isImageFile(lower) ||
        lower.endsWith('.pdf') ||
        lower.endsWith('.txt');
  }

  void _applyRepairFields(Map<String, dynamic> data) {
    _siteName = data['site'] ?? '';
    _siteSeq = data['site_seq'];

    _contactDate = data['contact_date'] != null ? DateTime.tryParse(data['contact_date']) : null;
    _preferredDate = data['preferred_date'] != null ? DateTime.tryParse(data['preferred_date']) : null;
    _isFast = data['fast'] ?? false;

    _isExchange = (data['is_exchange'] == true);
    _isRepair = (data['is_repair'] == true);
    _isReturn = (data['is_return'] == true);

    _selectedStatus = data['status'] is int ? data['status'] : 1;

    _itemController.text = data['item'] ?? '';
    _placeController.text = data['place'] ?? '';

    _parseExistingAttachments(
      data['attachment_url']?.toString(),
      data['attachment_name']?.toString(),
    );
    _newSelectedFiles.clear();
  }

  Future<void> _checkAndDeleteGuard() async {
    try {
      final id = widget.repairData['id'];
      final res = await _supabase
          .from('repairs')
          .select()
          .eq('id', id)
          .maybeSingle();

      if (res == null) {
        if (widget.isReadOnly) {
          _applyRepairFields(widget.repairData);
          if (mounted) setState(() => _isLoading = false);
          return;
        }
        if (mounted) {
          await _showAlreadyDeletedDialog('このデータは既に存在しません。');
        }
        return;
      }

      if (!widget.isReadOnly && res['operation_type'] == 'DELETE') {
        if (mounted) {
          await _showAlreadyDeletedDialog('このデータは既に他のユーザーによってキャンセル（削除）されています。');
        }
        return;
      }

      _applyRepairFields(res);

      if (mounted) setState(() => _isLoading = false);
    } catch (e) {
      debugPrint('データ取得エラー: $e');
      if (mounted) {
        if (widget.isReadOnly) {
          _applyRepairFields(widget.repairData);
        }
        setState(() => _isLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('データ取得に失敗しました: $e')),
        );
      }
    }
  }

  Future<void> _showAlreadyDeletedDialog(String message) async {
    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('通知'),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              Navigator.pop(context, true);
            },
            child: const Text('ＯＫ'),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _itemController.dispose();
    _placeController.dispose();
    super.dispose();
  }

  Future<void> _selectDate(BuildContext context, bool isContactDate) async {
    if (widget.isReadOnly) return;
    final now = DateTime.now();

    final DateTime minDate = isContactDate
        ? DateTime(2020)
        : (_contactDate != null
            ? DateTime(_contactDate!.year, _contactDate!.month, _contactDate!.day)
            : DateTime(now.year, now.month, now.day));

    DateTime initialDate = isContactDate ? (_contactDate ?? now) : (_preferredDate ?? _contactDate ?? now);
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
    if (kIsWeb) {
      return 'Web Browser User';
    }
    return 'Windows/Native App';
  }

  Future<void> _showMessageDialog(String title, String message) async {
    if (!mounted) return;
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  Future<void> _showImagePreviewDialog(String url, String fileName) async {
    if (!mounted) return;
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          fileName,
          style: const TextStyle(fontSize: 14),
          overflow: TextOverflow.ellipsis,
        ),
        content: SizedBox(
          width: double.maxFinite,
          height: 360,
          child: InteractiveViewer(
            child: Center(
              child: Image.network(
                url.trim(),
                fit: BoxFit.contain,
                loadingBuilder: (context, child, loadingProgress) {
                  if (loadingProgress == null) return child;
                  return const Center(child: CircularProgressIndicator());
                },
                errorBuilder: (context, error, stackTrace) {
                  return const Center(
                    child: Text(
                      '画像のプレビューを表示できませんでした。\nダウンロードしてご確認ください。',
                      textAlign: TextAlign.center,
                    ),
                  );
                },
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('閉じる'),
          ),
        ],
      ),
    );
  }

  Future<void> _openAttachment(String url, String fileName) async {
    if (widget.isReadOnly) return;
    if (!_isPreviewable(fileName)) {
      await _showMessageDialog(
        'プレビュー',
        'この形式はプレビューできません。ダウンロードしてからご利用ください。',
      );
      return;
    }

    if (_isImageFile(fileName)) {
      await _showImagePreviewDialog(url, fileName);
      return;
    }

    try {
      final uri = Uri.parse(url.trim());
      final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!launched) {
        await _showMessageDialog(
          'プレビュー',
          'プレビューを開けませんでした。ダウンロードしてからご利用ください。',
        );
      }
    } catch (e) {
      debugPrint('プレビュー例外: $e');
      await _showMessageDialog(
        'プレビュー',
        'プレビュー中にエラーが発生しました。ダウンロードしてご確認ください。',
      );
    }
  }

  Future<void> _downloadAttachment(String url, String fileName) async {
    if (widget.isReadOnly) return;
    try {
      final baseUri = Uri.parse(url.trim());
      final newParams = Map<String, String>.from(baseUri.queryParameters);
      newParams['download'] = fileName;
      final downloadUri = baseUri.replace(queryParameters: newParams);

      await launchUrl(downloadUri, mode: LaunchMode.externalApplication);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('ダウンロードエラー: $e')),
        );
      }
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

  Future<void> _showSizeLimitErrorDialog(List<String> oversizedNames) async {
    if (!context.mounted) return;
    await showDialog(
      context: context,
      builder: (errCtx) => AlertDialog(
        title: const Text('エラー'),
        content: Text('${maxFileSizeMB}MBを超えるファイルは添付出来ません：\n・${oversizedNames.join('\n・')}'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(errCtx),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  Future<void> _replaceExistingAttachmentAt(int index, StateSetter setDialogState) async {
    if (widget.isReadOnly) return;
    try {
      final result = await FilePicker.platform.pickFiles(
        allowMultiple: false,
        withData: kIsWeb,
      );
      if (result == null || result.files.isEmpty) return;

      final file = result.files.first;
      final actualSize = await _resolveActualFileSize(file);
      if (actualSize > maxFileSizeMB * 1024 * 1024) {
        await _deleteCachedFileIfNeeded(file);
        await _showSizeLimitErrorDialog([file.name]);
        return;
      }

      setState(() {
        _existingAttachments.removeAt(index);
        _newSelectedFiles.add(file);
      });
      setDialogState(() {});
    } catch (e) {
      debugPrint('個別変更エラー: $e');
    }
  }

  Future<void> _replaceNewAttachmentAt(int index, StateSetter setDialogState) async {
    if (widget.isReadOnly) return;
    try {
      final result = await FilePicker.platform.pickFiles(
        allowMultiple: false,
        withData: kIsWeb,
      );
      if (result == null || result.files.isEmpty) return;

      final file = result.files.first;
      final actualSize = await _resolveActualFileSize(file);
      if (actualSize > maxFileSizeMB * 1024 * 1024) {
        await _deleteCachedFileIfNeeded(file);
        await _showSizeLimitErrorDialog([file.name]);
        return;
      }

      setState(() {
        _newSelectedFiles[index] = file;
      });
      setDialogState(() {});
    } catch (e) {
      debugPrint('新規ファイル変更エラー: $e');
    }
  }

  Future<void> _addMultipleAttachments(StateSetter setDialogState) async {
    if (widget.isReadOnly) return;
    final remaining = maxAttachmentCount - _totalAttachmentCount;
    if (remaining <= 0) {
      if (context.mounted) {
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
        setDialogState(() {});
      }

      if ((oversizedNames.isNotEmpty || countExceeded) && context.mounted) {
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
      debugPrint('ファイル選択エラー: $e');
    }
  }

  Future<void> _showAttachmentDialog() async {
    if (widget.isReadOnly) return;
    final bool isMobile = _isMobileDevice(context);

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final bool hasAnyFile = _totalAttachmentCount > 0;

            return AlertDialog(
              title: const Text('ファイルの添付'),
              content: SizedBox(
                width: 420,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (!hasAnyFile)
                        const Text(
                          'ファイルが選択されていません',
                          style: TextStyle(fontSize: 13, color: Colors.black54),
                        ),

                      ...List.generate(_existingAttachments.length, (index) {
                        final item = _existingAttachments[index];
                        return Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                          decoration: BoxDecoration(
                            color: Colors.grey[50],
                            border: Border.all(color: Colors.grey.shade300),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.insert_drive_file, color: Colors.green, size: 20),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  item.name,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 13),
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.visibility, color: Color(0xFFFF9800), size: 20),
                                tooltip: 'プレビュー',
                                constraints: const BoxConstraints(),
                                padding: const EdgeInsets.symmetric(horizontal: 6),
                                onPressed: () => _openAttachment(item.url, item.name),
                              ),
                              if (!isMobile)
                                IconButton(
                                  icon: const Icon(Icons.download, color: Color(0xFFFF9800), size: 20),
                                  tooltip: 'ダウンロード',
                                  constraints: const BoxConstraints(),
                                  padding: const EdgeInsets.symmetric(horizontal: 6),
                                  onPressed: () => _downloadAttachment(item.url, item.name),
                                ),
                              TextButton(
                                style: TextButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                                  minimumSize: Size.zero,
                                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                ),
                                onPressed: () => _replaceExistingAttachmentAt(index, setDialogState),
                                child: const Text('変更', style: TextStyle(fontSize: 12, color: Color(0xFFFF9800))),
                              ),
                              IconButton(
                                icon: const Icon(Icons.delete, color: Colors.red, size: 20),
                                tooltip: '削除',
                                constraints: const BoxConstraints(),
                                padding: const EdgeInsets.only(left: 4),
                                onPressed: () {
                                  setState(() {
                                    _existingAttachments.removeAt(index);
                                  });
                                  setDialogState(() {});
                                },
                              ),
                            ],
                          ),
                        );
                      }),

                      ...List.generate(_newSelectedFiles.length, (index) {
                        final file = _newSelectedFiles[index];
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
                              const Icon(Icons.insert_drive_file, color: Color(0xFFFF9800), size: 20),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      file.name,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 13),
                                    ),
                                    Text(
                                      '新規追加 ($sizeMb MB)',
                                      style: const TextStyle(fontSize: 11, color: Colors.grey),
                                    ),
                                  ],
                                ),
                              ),
                              TextButton(
                                style: TextButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                                  minimumSize: Size.zero,
                                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                ),
                                onPressed: () => _replaceNewAttachmentAt(index, setDialogState),
                                child: const Text('変更', style: TextStyle(fontSize: 12, color: Color(0xFFFF9800))),
                              ),
                              IconButton(
                                icon: const Icon(Icons.delete, color: Colors.red, size: 20),
                                tooltip: '削除',
                                constraints: const BoxConstraints(),
                                padding: const EdgeInsets.only(left: 4),
                                onPressed: () {
                                  setState(() {
                                    _newSelectedFiles.removeAt(index);
                                  });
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
                          child: ElevatedButton.icon(
                            icon: const Icon(Icons.attach_file, size: 16),
                            label: Text(hasAnyFile ? '添付を追加' : 'ファイルを選択'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.white,
                              foregroundColor: const Color(0xFFFF9800),
                              side: const BorderSide(color: Color(0xFFFF9800)),
                            ),
                            onPressed: () => _addMultipleAttachments(setDialogState),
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
    final siteData = await _supabase
        .from('sites')
        .select('name, chatwork_room_id, is_deleted')
        .eq('name', _siteName)
        .maybeSingle();

    String? chatworkRoomId;
    if (siteData != null) {
      final rawRoomId = siteData['chatwork_room_id']?.toString().trim();
      if (rawRoomId != null && rawRoomId.isNotEmpty) {
        chatworkRoomId = rawRoomId;
      }
    }

    if (chatworkRoomId == null) {
      final normalizedTarget = _normalizeSiteName(_siteName);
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

    if (chatworkRoomId == null || chatworkRoomId.isEmpty) {
      debugPrint('Chatwork roomID未設定のため送信をスキップしました（現場: $_siteName）');
      return;
    }

    final targetSitesQuery = await _supabase
        .from('manager_target_sites')
        .select('manager_id, site_name');

    final normalizedRepairSite = _normalizeSiteName(_siteName);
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
      if (_shouldMentionChatworkId(cwId) && !addedChatworkIds.contains(cwId)) {
        addedChatworkIds.add(cwId);
        mentionsBuffer.writeln('[To:$cwId]担当者（$mgrName）');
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

  Future<void> _saveChanges() async {
    if (widget.isReadOnly) return;
    final id = widget.repairData['id'];

    final latestCheck = await _supabase.from('repairs').select('operation_type').eq('id', id).maybeSingle();
    if (latestCheck == null || latestCheck['operation_type'] == 'DELETE') {
      if (mounted) {
        await _showAlreadyDeletedDialog('このデータは既に他のユーザーによってキャンセルされています。');
      }
      return;
    }

    final confirm = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        content: const Text('内容を更新してよろしいですか？'),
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

      final List<String> finalUrls = _existingAttachments.map((e) => e.url).toList();
      final List<String> finalNames = _existingAttachments.map((e) => e.name).toList();

      for (int i = 0; i < _newSelectedFiles.length; i++) {
        final file = _newSelectedFiles[i];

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

        finalUrls.add(publicUrl);
        finalNames.add(file.name);
      }

      final String? attachmentUrl = finalUrls.isNotEmpty ? finalUrls.join('\n') : null;
      final String? attachmentName = finalNames.isNotEmpty ? finalNames.join('\n') : null;

      final String? targetAdminName = _resolveAdminNameForSave();
      final String displayInputUser = targetAdminName ?? '未設定';

      await _supabase.from('repairs').update({
        'contact_date': _contactDate != null ? dateFormat.format(_contactDate!) : null,
        'preferred_date': _preferredDate != null ? dateFormat.format(_preferredDate!) : null,
        'fast': _isFast,
        'item': _itemController.text.trim(),
        'place': _placeController.text.trim(),
        'is_exchange': _isExchange,
        'is_repair': _isRepair,
        'is_return': _isReturn,
        'status': _selectedStatus,
        'attachment_url': attachmentUrl,
        'attachment_name': attachmentName,
        'admin_name': targetAdminName,
        'client_id': clientId,
        'ip_address': ipAddress,
        'user_agent': userAgent,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }).eq('id', id);

      if (!widget.isManager) {
        final String fastNotice = _isFast ? '最短希望：あり' : '最短希望：なし';
        final List<String> types = [];
        if (_isExchange) types.add('交換');
        if (_isRepair) types.add('現場修理');
        if (_isReturn) types.add('返却');
        final String typeText = types.isNotEmpty ? types.join(', ') : '未指定';

        final String attachmentNotice = finalNames.isEmpty
            ? ''
            : (finalNames.length == 1
                ? '添付あり: ${finalNames.first}\n'
                : '添付あり（${finalNames.length}件）:\n${finalNames.join('\n')}\n');

        final String body =
            "現場：$_siteName\n"
            "入力者：$displayInputUser\n"
            "連番：${_siteSeq ?? ''} （編集）\n"
            "品名・症状：${_itemController.text.trim()}\n"
            "希望日：${_preferredDate != null ? dateFormat.format(_preferredDate!) : '未指定'}\n"
            "区分：$typeText\n"
            "$fastNotice\n"
            "$attachmentNotice";

        await _sendRepairChatworkNotification(
          title: '故障／交換依頼編集通知',
          body: body,
        );
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('故障／交換依頼データを更新しました')),
        );
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('更新エラー: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _handleCancel() async {
    if (widget.isReadOnly) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('確認'),
        content: const Text('本当に キャンセルしてよろしいですか？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('いいえ'),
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
      final id = widget.repairData['id'];
      final String clientId = await _getOrCreateClientId();
      final String ipAddress = await _getIpAddress();
      final String userAgent = _getUserAgent();

      final String? targetAdminName = _resolveAdminNameForSave();
      final String displayInputUser = targetAdminName ?? '未設定';

      await _supabase.from('repairs').update({
        'operation_type': 'DELETE',
        'admin_name': targetAdminName,
        'client_id': clientId,
        'ip_address': ipAddress,
        'user_agent': userAgent,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }).eq('id', id);

      if (!widget.isManager) {
        final List<String> types = [];
        if (_isExchange) types.add('交換');
        if (_isRepair) types.add('現場修理');
        if (_isReturn) types.add('返却');
        final String typeText = types.isNotEmpty ? types.join(', ') : '未指定';

        final String body =
            "現場：$_siteName\n"
            "入力者：$displayInputUser\n"
            "連番：${_siteSeq ?? ''} （キャンセル）\n"
            "品名・症状：${_itemController.text.trim()}\n"
            "区分：$typeText\n";

        await _sendRepairChatworkNotification(
          title: '故障／交換依頼キャンセル通知',
          body: body,
        );
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('故障／交換依頼をキャンセルしました')),
        );
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('キャンセル処理エラー: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool isReadOnly = widget.isReadOnly;
    final dateFormat = DateFormat('yyyy-MM-dd');
    final buttonBgColor = _selectedStatus == 3 ? Colors.yellow : Colors.grey[300];
    const buttonTextColor = Colors.black;

    final String screenModeTitle = isReadOnly ? 'キャンセル済（故障/交換依頼）' : '編集（故障/交換依頼）';

    final bool isMobile = _isMobileDevice(context);
    final displayNames = _allAttachmentDisplayNames;
    final bool hasAnyFile = displayNames.isNotEmpty;

    return Scaffold(
      backgroundColor: const Color(0xFFFFF3E0),
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(80.0),
        child: AppBar(
          backgroundColor: isReadOnly
              ? const Color(0xFFE8F5C8)
              : (widget.isManager ? const Color(0xFF009856) : const Color(0xFFEFF5B8)),
          foregroundColor: isReadOnly
              ? Colors.black
              : (widget.isManager ? Colors.white : Colors.black),
          elevation: 0,
          centerTitle: true,
          toolbarHeight: 80.0,
          title: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                widget.isManager ? '管理者画面' : '利用者画面',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              Text(
                screenModeTitle,
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
            ],
          ),
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(16.0),
              child: AbsorbPointer(
                absorbing: isReadOnly,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('現場名', style: TextStyle(fontSize: 14, color: Colors.black54)),
                              const SizedBox(height: 4),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                decoration: BoxDecoration(
                                  color: isReadOnly ? Colors.grey[200] : Colors.white,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: Colors.black38),
                                ),
                                child: Text(_siteName, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 1,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('連番', style: TextStyle(fontSize: 14, color: Colors.black54)),
                              const SizedBox(height: 4),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                decoration: BoxDecoration(
                                  color: isReadOnly ? Colors.grey[200] : Colors.white,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: Colors.black38),
                                ),
                                child: Center(
                                  child: Text(
                                    _siteSeq != null ? _siteSeq.toString() : '',
                                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    const Text('連絡日', style: TextStyle(fontSize: 14, color: Colors.black54)),
                    const SizedBox(height: 4),
                    InkWell(
                      onTap: isReadOnly ? null : () => _selectDate(context, true),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                        decoration: BoxDecoration(
                          color: isReadOnly ? Colors.grey[200] : Colors.white,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.black38),
                        ),
                        child: Text(
                          _contactDate != null ? dateFormat.format(_contactDate!) : '日付を選択',
                          style: const TextStyle(fontSize: 16),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),

                    const Text('希望日', style: TextStyle(fontSize: 14, color: Colors.black54)),
                    const SizedBox(height: 4),
                    InkWell(
                      onTap: isReadOnly ? null : () => _selectDate(context, false),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                        decoration: BoxDecoration(
                          color: isReadOnly ? Colors.grey[200] : Colors.white,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.black38),
                        ),
                        child: Text(
                          _preferredDate != null ? dateFormat.format(_preferredDate!) : '希望日を選択',
                          style: const TextStyle(fontSize: 16),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),

                    Row(
                      children: [
                        const Text('最短希望', style: TextStyle(fontSize: 15)),
                        Checkbox(
                          value: _isFast,
                          onChanged: isReadOnly ? null : (v) => setState(() => _isFast = v ?? false),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),

                    const Text('品名・症状', style: TextStyle(fontSize: 14, color: Colors.black54)),
                    const SizedBox(height: 4),
                    TextField(
                      controller: _itemController,
                      enabled: !isReadOnly,
                      maxLines: 4,
                      keyboardType: TextInputType.multiline,
                      decoration: InputDecoration(
                        fillColor: isReadOnly ? Colors.grey[200] : Colors.white,
                        filled: true,
                        hintText: "例：セーバーソーの交換",
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                    ),
                    const SizedBox(height: 12),

                    const Text('場所', style: TextStyle(fontSize: 14, color: Colors.black54)),
                    const SizedBox(height: 4),
                    TextField(
                      controller: _placeController,
                      enabled: !isReadOnly,
                      keyboardType: TextInputType.multiline,
                      decoration: InputDecoration(
                        fillColor: isReadOnly ? Colors.grey[200] : Colors.white,
                        filled: true,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        hintText: "例：尼崎",
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                    ),
                    const SizedBox(height: 16),

                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        _buildOptionCheckbox('交換', _isExchange, isReadOnly, (v) => setState(() => _isExchange = v)),
                        _buildOptionCheckbox('現場修理', _isRepair, isReadOnly, (v) => setState(() => _isRepair = v)),
                        _buildOptionCheckbox('返却', _isReturn, isReadOnly, (v) => setState(() => _isReturn = v)),
                      ],
                    ),
                    const SizedBox(height: 16),

                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: isReadOnly ? Colors.grey[100] : Colors.white,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.grey.shade400),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text('添付ファイル', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                              ElevatedButton.icon(
                                onPressed: isReadOnly ? null : _showAttachmentDialog,
                                icon: const Icon(Icons.attach_file, size: 16),
                                label: Text(hasAnyFile ? '変更' : '添付'),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.white,
                                  foregroundColor: const Color(0xFFFF9800),
                                  side: const BorderSide(color: Color(0xFFFF9800)),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          if (!hasAnyFile)
                            const Text(
                              '添付ファイルなし',
                              style: TextStyle(fontSize: 13, color: Colors.black54),
                            )
                          else ...[
                            ...List.generate(_existingAttachments.length, (index) {
                              final item = _existingAttachments[index];
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        item.name,
                                        style: const TextStyle(fontSize: 13, color: Colors.black87),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    IconButton(
                                      icon: const Icon(Icons.visibility, color: Color(0xFFFF9800), size: 20),
                                      tooltip: 'プレビュー',
                                      constraints: const BoxConstraints(),
                                      padding: const EdgeInsets.symmetric(horizontal: 6),
                                      onPressed: isReadOnly ? null : () => _openAttachment(item.url, item.name),
                                    ),
                                    if (!isMobile)
                                      IconButton(
                                        icon: const Icon(Icons.download, color: Color(0xFFFF9800), size: 20),
                                        tooltip: 'ダウンロード',
                                        constraints: const BoxConstraints(),
                                        padding: const EdgeInsets.only(left: 4),
                                        onPressed: isReadOnly ? null : () => _downloadAttachment(item.url, item.name),
                                      ),
                                  ],
                                ),
                              );
                            }),
                            ..._newSelectedFiles.map((file) {
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: Text(
                                  '${file.name}（新規・未保存）',
                                  style: const TextStyle(fontSize: 13, color: Colors.blue),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              );
                            }),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 24),

                    Center(
                      child: SizedBox(
                        width: 220,
                        height: 45,
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: buttonBgColor,
                            foregroundColor: buttonTextColor,
                            elevation: 2,
                            disabledBackgroundColor: buttonBgColor,
                            disabledForegroundColor: buttonTextColor,
                          ),
                          onPressed: (!isReadOnly && widget.isManager)
                              ? () {
                                  setState(() {
                                    _selectedStatus = _selectedStatus == 3 ? 1 : 3;
                                  });
                                }
                              : null,
                          child: Text(
                            _selectedStatus == 3 ? '手配完了しました' : '確認中',
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),

                    Row(
                      children: [
                        Expanded(
                          child: SizedBox(
                            height: 45,
                            child: ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.amber,
                                foregroundColor: Colors.black,
                              ),
                              onPressed: isReadOnly ? null : _handleCancel,
                              child: const Text('キャンセル', style: TextStyle(fontWeight: FontWeight.bold)),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          flex: 2,
                          child: SizedBox(
                            height: 45,
                            child: ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFFEEDDFF),
                                foregroundColor: Colors.purple[900],
                              ),
                              onPressed: isReadOnly ? null : _saveChanges,
                              child: const Text('保存する', style: TextStyle(fontWeight: FontWeight.bold)),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _buildOptionCheckbox(String label, bool value, bool isReadOnly, ValueChanged<bool> onChanged) {
    return Column(
      children: [
        Text(label, style: const TextStyle(fontSize: 13)),
        Checkbox(
          value: value,
          onChanged: isReadOnly ? null : (v) => onChanged(v ?? false),
        ),
      ],
    );
  }
}