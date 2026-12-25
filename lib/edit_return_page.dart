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

class EditReturnPage extends StatefulWidget {
  final Map<String, dynamic> returnData;
  final bool isManager;
  final String? inputUserName;
  final bool isReadOnly;

  const EditReturnPage({
    super.key,
    required this.returnData,
    this.isManager = true,
    this.inputUserName,
    this.isReadOnly = false,
  });

  @override
  State<EditReturnPage> createState() => _EditReturnPageState();
}

class _EditReturnPageState extends State<EditReturnPage> {
  static const int maxFileSizeMB = 100;
  static const int maxAttachmentCount = 10;

  final _supabase = Supabase.instance.client;

  late String _siteName;
  int? _siteSeq;

  DateTime? _contactDate;
  DateTime? _endDate;
  bool _isFast = false;

  bool _isSitePickup = false;
  bool _isDirectReturn = false;
  bool _isHamacho = false;
  bool _isTaisho = false;

  // 返却希望時間帯・時刻指定
  final Set<String> _selectedTimeOptions = {};
  late final TextEditingController _timeTextController;

  late int _selectedStatus;

  late TextEditingController _itemController;
  late TextEditingController _placeController;

  // 既存添付（改行区切りから分解）と新規追加添付（複数可）
  final List<_ExistingAttachmentItem> _existingAttachments = [];
  final List<PlatformFile> _newSelectedFiles = [];

  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    final data = widget.returnData;
    _siteName = data['site'] ?? '';
    _siteSeq = data['site_seq'];

    _contactDate = data['contact_date'] != null ? DateTime.tryParse(data['contact_date']) : null;
    _endDate = data['end_date'] != null ? DateTime.tryParse(data['end_date']) : null;
    _isFast = data['fast'] ?? false;

    _isSitePickup = (data['site_pickup'] == true || data['pickup'] == true);
    _isDirectReturn = (data['direct_return'] == true);
    _isHamacho = (data['hamacho'] == true);
    _isTaisho = (data['taisho'] == true);

    final rawTimeType = (data['due_time_type'] ?? '').toString();
    if (rawTimeType.isNotEmpty) {
      for (final part in rawTimeType.split(',')) {
        final trimmed = part.trim();
        if (trimmed.isNotEmpty) {
          _selectedTimeOptions.add(trimmed);
        }
      }
    }

    final rawSpecifiedTime = (data['specified_time'] ?? '').toString().trim();
    _timeTextController = TextEditingController(
      text: rawSpecifiedTime == 'EMPTY' ? '' : rawSpecifiedTime,
    );

    _selectedStatus = data['status'] is int ? data['status'] : 1;

    _itemController = TextEditingController(text: data['item'] ?? '');
    _placeController = TextEditingController(text: data['place'] ?? '');

    _parseExistingAttachments(
      data['attachment_url']?.toString(),
      data['attachment_name']?.toString(),
    );

    _checkInitialData();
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

  Future<void> _checkInitialData() async {
    if (widget.isReadOnly) return;
    final id = widget.returnData['id'];
    if (id != null) {
      try {
        final res = await _supabase
            .from('returns')
            .select()
            .eq('id', id)
            .maybeSingle();

        if (res != null && res['operation_type'] == 'DELETE') {
          if (mounted) {
            await _showAlreadyDeletedDialog('このデータは既に他のユーザーによってキャンセル（削除）されています。');
            return;
          }
        }
      } catch (e) {
        debugPrint('初期チェックエラー: $e');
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
    _timeTextController.dispose();
    super.dispose();
  }

  String _normalizeFullWidthDigits(String input) {
    const fullWidth = '０１２３４５６７８９：';
    const halfWidth = '0123456789:';
    final buffer = StringBuffer();
    for (int i = 0; i < input.length; i++) {
      final ch = input[i];
      final idx = fullWidth.indexOf(ch);
      buffer.write(idx >= 0 ? halfWidth[idx] : ch);
    }
    return buffer.toString();
  }

  /// 時刻（時: 00-23, 分: 00-59）の妥当性を検証する。
  /// 有効な場合は整形済み 'HH:mm' を返し、不正な場合は null を返す。
  String? _validateAndFormatTime(String rawTime) {
    final normalized = _normalizeFullWidthDigits(rawTime.trim());
    if (normalized.isEmpty) return null;

    int? hour;
    int? minute;

    if (normalized.contains(':')) {
      final parts = normalized.split(':');
      if (parts.length != 2) return null;
      if (!RegExp(r'^\d{1,2}$').hasMatch(parts[0]) || !RegExp(r'^\d{2}$').hasMatch(parts[1])) {
        return null;
      }
      hour = int.tryParse(parts[0]);
      minute = int.tryParse(parts[1]);
    } else {
      final digits = normalized.replaceAll(RegExp(r'[^\d]'), '');
      if (digits.length == 3) {
        hour = int.tryParse(digits.substring(0, 1));
        minute = int.tryParse(digits.substring(1, 3));
      } else if (digits.length == 4) {
        hour = int.tryParse(digits.substring(0, 2));
        minute = int.tryParse(digits.substring(2, 4));
      } else {
        return null;
      }
    }

    if (hour == null || minute == null) return null;
    if (hour < 0 || hour > 23 || minute < 0 || minute > 59) return null;

    final hh = hour.toString().padLeft(2, '0');
    final mm = minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  void _toggleTimeOption(String label) {
    if (widget.isReadOnly) return;
    setState(() {
      if (_selectedTimeOptions.contains(label)) {
        _selectedTimeOptions.remove(label);
        if (label == '時刻指定') _timeTextController.clear();
      } else {
        _selectedTimeOptions.add(label);
      }
    });
  }

  String _getTimeOptionText() => _selectedTimeOptions.join(', ');

  Future<String?> _resolveSpecifiedTimeForSave() async {
    if (!_selectedTimeOptions.contains('時刻指定')) {
      return '';
    }

    final rawTime = _timeTextController.text.trim();
    if (rawTime.isEmpty) {
      final bool? shouldReturn = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: const Text('エラー'),
          content: const Text('時刻の入力がありません。時刻を入力して下さい。'),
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

      if (shouldReturn == true) {
        return null;
      } else {
        setState(() {
          _selectedTimeOptions.remove('時刻指定');
          _timeTextController.clear();
        });
        return null;
      }
    }

    final validatedTime = _validateAndFormatTime(rawTime);
    if (validatedTime == null) {
      if (mounted) {
        await showDialog(
          context: context,
          barrierDismissible: false,
          builder: (ctx) => AlertDialog(
            title: const Text('エラー'),
            content: const Text('時刻の入力値が正しくありません（00:00〜23:59の範囲で入力して下さい）。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('OK'),
              ),
            ],
          ),
        );
      }
      return null;
    }

    _timeTextController.text = validatedTime;
    return validatedTime;
  }

  Future<void> _selectDate(BuildContext context, bool isContactDate) async {
    if (widget.isReadOnly) return;
    final now = DateTime.now();

    final DateTime minDate = isContactDate
        ? DateTime(2020)
        : (_contactDate != null
            ? DateTime(_contactDate!.year, _contactDate!.month, _contactDate!.day)
            : DateTime(now.year, now.month, now.day));

    DateTime initialDate = isContactDate ? (_contactDate ?? now) : (_endDate ?? _contactDate ?? now);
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
          if (_endDate != null && _endDate!.isBefore(DateTime(picked.year, picked.month, picked.day))) {
            _endDate = null;
          }
        });
      }
      return;
    }

    if (picked == null) {
      if (_endDate != null) return;

      final result = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          content: const Text('返却希望日に入力がありませんが、よろしいですか'),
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
        setState(() => _endDate = null);
      } else {
        if (mounted) _selectDate(context, false);
      }
      return;
    }

    setState(() => _endDate = picked);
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

  Future<void> _previewAttachment(String url, String fileName) async {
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

                      // 既存添付ファイル一覧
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
                                icon: const Icon(Icons.visibility, color: Color(0xFF1A73E8), size: 20),
                                tooltip: 'プレビュー',
                                constraints: const BoxConstraints(),
                                padding: const EdgeInsets.symmetric(horizontal: 6),
                                onPressed: () => _previewAttachment(item.url, item.name),
                              ),
                              if (!isMobile)
                                IconButton(
                                  icon: const Icon(Icons.download, color: Color(0xFF1A73E8), size: 20),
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
                                child: const Text('変更', style: TextStyle(fontSize: 12, color: Color(0xFF1A73E8))),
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

                      // 新規追加ファイル一覧
                      ...List.generate(_newSelectedFiles.length, (index) {
                        final file = _newSelectedFiles[index];
                        final sizeMb = (file.size / 1024 / 1024).toStringAsFixed(2);
                        return Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                          decoration: BoxDecoration(
                            color: Colors.red.shade50.withOpacity(0.45),
                            border: Border.all(color: Colors.red.shade200),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.insert_drive_file, color: Color(0xFFD32F2F), size: 20),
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
                                child: const Text('変更', style: TextStyle(fontSize: 12, color: Color(0xFF1A73E8))),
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
                              foregroundColor: const Color(0xFFD32F2F),
                              side: const BorderSide(color: Color(0xFFD32F2F)),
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

  Future<void> _sendReturnEditChatworkNotification({
    required String title,
    required String body,
  }) async {
    final trimmedSiteName = _siteName.trim();
    if (trimmedSiteName.isEmpty) {
      debugPrint('現場名が空のため返却編集Chatwork通知をスキップしました');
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
      debugPrint('Chatwork roomID未設定のため返却通知をスキップしました（現場: $trimmedSiteName）');
      return;
    }

    // 2. 現場名と現場責任者が合致する担当者を動的取得
    final targetSitesQuery = await _supabase
        .from('manager_target_sites')
        .select('manager_id, site_name');

    final normalizedReturnSite = _normalizeSiteName(trimmedSiteName);
    final Set<int> matchedManagerIds = {};
    for (final row in targetSitesQuery) {
      final rawTargetSite = row['site_name']?.toString() ?? '';
      final normalizedTargetSite = _normalizeSiteName(rawTargetSite);
      if (normalizedTargetSite == '全現場' || normalizedTargetSite == normalizedReturnSite) {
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

    // 合致する担当者かつ有効ID（空・末尾999以外）のみメンション付与
    final StringBuffer mentionsBuffer = StringBuffer();
    final Set<String> addedChatworkIds = {};
    for (final mgr in matchedManagers) {
      final cwId = mgr['chatwork_id']?.toString().trim() ?? '';
      final mgrName = mgr['manager_name']?.toString().trim() ?? '';
      if (_shouldMentionChatworkId(cwId) && !addedChatworkIds.contains(cwId)) {
        addedChatworkIds.add(cwId);
        mentionsBuffer.writeln('[To:$cwId]返却担当者（$mgrName）');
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

  Future<void> _handleCancel() async {
    if (widget.isReadOnly) return;
    final confirm = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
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
      final id = widget.returnData['id'];
      final String? targetAdminName = _resolveAdminNameForSave();
      final String displayInputUser = targetAdminName ?? '未設定';
      final dueTimeType = _getTimeOptionText();
      final specifiedTime = _selectedTimeOptions.contains('時刻指定')
          ? (_validateAndFormatTime(_timeTextController.text) ?? _timeTextController.text.trim())
          : '';

      await _supabase.from('returns').update({
        'due_time_type': dueTimeType,
        'specified_time': specifiedTime,
        'admin_name': targetAdminName,
        'operation_type': 'DELETE',
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }).eq('id', id);

      if (!widget.isManager) {
        final dateFormat = DateFormat('yyyy-MM-dd');
        final formattedEndDate = _endDate != null ? dateFormat.format(_endDate!) : '未指定';
        final displaySeq = '${_siteSeq ?? ''}（キャンセル）';

        final String timeDisplay = [dueTimeType, specifiedTime]
            .where((s) => s.trim().isNotEmpty)
            .join(' ');

        final String notificationBody =
            "現場：$_siteName\n"
            "入力者：$displayInputUser\n"
            "連番：$displaySeq\n"
            "品名：${_itemController.text.trim()}\n"
            "返却希望日：$formattedEndDate${timeDisplay.isNotEmpty ? ' $timeDisplay' : ''}\n"
            "最短希望：${_isFast ? 'あり' : 'なし'}\n";

        await _sendReturnEditChatworkNotification(
          title: '返却キャンセル通知',
          body: notificationBody,
        );
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('返却をキャンセルしました')),
        );
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('キャンセルエラー: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _saveChanges() async {
    if (widget.isReadOnly) return;
    final String? formattedSpecifiedTime = await _resolveSpecifiedTimeForSave();
    if (formattedSpecifiedTime == null) return;

    final id = widget.returnData['id'];
    if (id != null) {
      final latestCheck = await _supabase
          .from('returns')
          .select('operation_type')
          .eq('id', id)
          .maybeSingle();

      if (latestCheck == null || latestCheck['operation_type'] == 'DELETE') {
        if (mounted) {
          await _showAlreadyDeletedDialog('このデータは既に他のユーザーによってキャンセルされています。');
        }
        return;
      }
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
        final path = 'returns/$safeFileName';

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
      final dueTimeType = _getTimeOptionText();

      await _supabase.from('returns').update({
        'contact_date': _contactDate != null ? dateFormat.format(_contactDate!) : null,
        'end_date': _endDate != null ? dateFormat.format(_endDate!) : null,
        'due_time_type': dueTimeType,
        'specified_time': formattedSpecifiedTime,
        'fast': _isFast,
        'item': _itemController.text.trim(),
        'place': _placeController.text.trim(),
        'site_pickup': _isSitePickup,
        'direct_return': _isDirectReturn,
        'hamacho': _isHamacho,
        'taisho': _isTaisho,
        'status': _selectedStatus,
        'attachment_url': attachmentUrl,
        'attachment_name': attachmentName,
        'admin_name': targetAdminName,
        'client_id': clientId,
        'ip_address': ipAddress,
        'user_agent': userAgent,
        'operation_type': 'UPDATE',
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }).eq('id', id);

      if (!widget.isManager) {
        final formattedEndDate = _endDate != null ? dateFormat.format(_endDate!) : '未指定';
        final displaySeq = '${_siteSeq ?? ''}（編集）';

        final String timeDisplay = [dueTimeType, formattedSpecifiedTime]
            .where((s) => s.trim().isNotEmpty)
            .join(' ');

        final String attachmentNotice = finalNames.isEmpty
            ? ''
            : (finalNames.length == 1
                ? '\n添付あり: ${finalNames.first}'
                : '\n添付あり（${finalNames.length}件）:\n${finalNames.join('\n')}');

        final String notificationBody =
            "現場：$_siteName\n"
            "入力者：$displayInputUser\n"
            "連番：$displaySeq\n"
            "品名：${_itemController.text.trim()}\n"
            "返却希望日：$formattedEndDate${timeDisplay.isNotEmpty ? ' $timeDisplay' : ''}\n"
            "最短希望：${_isFast ? 'あり' : 'なし'}"
            "$attachmentNotice\n";

        await _sendReturnEditChatworkNotification(
          title: '返却編集通知',
          body: notificationBody,
        );
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('返却データを更新しました')),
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

  Widget _buildStatusDisplayWidget() {
    final bool isApproved = _selectedStatus == 3;
    final buttonBgColor = isApproved ? Colors.yellow : Colors.grey[300];
    const buttonTextColor = Colors.black;

    return Center(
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
          onPressed: (!widget.isReadOnly && widget.isManager)
              ? () {
                  setState(() {
                    _selectedStatus = isApproved ? 1 : 3;
                  });
                }
              : null,
          child: Text(
            isApproved ? '手配完了しました' : '確認中',
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool isReadOnly = widget.isReadOnly;
    final dateFormat = DateFormat('yyyy-MM-dd');
    final bool isMobile = _isMobileDevice(context);
    final displayNames = _allAttachmentDisplayNames;
    final bool hasAnyFile = displayNames.isNotEmpty;

    final String screenModeTitle = isReadOnly ? 'キャンセル済（返却データ）' : '編集（返却データ）';

    return Scaffold(
      backgroundColor: const Color(0xFFFFEBEE),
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
                                  color: Colors.white.withOpacity(0.6),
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
                                  color: Colors.white.withOpacity(0.6),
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

                    const Text('返却希望日', style: TextStyle(fontSize: 14, color: Colors.black54)),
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
                          _endDate != null ? dateFormat.format(_endDate!) : '返却希望日を選択',
                          style: const TextStyle(fontSize: 16),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),

                    // スマホ対応：折り返し可能な時間帯・時刻指定レイアウト
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFCE4EC),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.pink.shade100),
                      ),
                      child: Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 12,
                        runSpacing: 8,
                        children: [
                          _buildTimeCheckBox('午前', isReadOnly),
                          _buildTimeCheckBox('午後', isReadOnly),
                          _buildTimeCheckBox('時刻指定', isReadOnly),
                          if (_selectedTimeOptions.contains('時刻指定'))
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Text('時刻 ', style: TextStyle(fontSize: 13)),
                                SizedBox(
                                  width: 100,
                                  child: TextField(
                                    controller: _timeTextController,
                                    enabled: !isReadOnly,
                                    keyboardType: TextInputType.datetime,
                                    decoration: InputDecoration(
                                      border: const OutlineInputBorder(),
                                      contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                                      hintText: "--:--",
                                      filled: true,
                                      fillColor: isReadOnly ? Colors.grey[200] : Colors.white,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                        ],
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

                    const Text('品名', style: TextStyle(fontSize: 14, color: Colors.black54)),
                    const SizedBox(height: 4),
                    TextField(
                      controller: _itemController,
                      enabled: !isReadOnly,
                      maxLines: 4,
                      keyboardType: TextInputType.multiline,
                      decoration: InputDecoration(
                        fillColor: isReadOnly ? Colors.grey[200] : Colors.white,
                        filled: true,
                        hintText: "例：防炎シート 10枚",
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
                        _buildOptionCheckbox('現場引取', _isSitePickup, isReadOnly, (v) => setState(() => _isSitePickup = v)),
                        _buildOptionCheckbox('直接返却', _isDirectReturn, isReadOnly, (v) => setState(() => _isDirectReturn = v)),
                        _buildOptionCheckbox('浜町', _isHamacho, isReadOnly, (v) => setState(() => _isHamacho = v)),
                        _buildOptionCheckbox('大正', _isTaisho, isReadOnly, (v) => setState(() => _isTaisho = v)),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // 添付ファイルカード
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
                                  foregroundColor: const Color(0xFFD32F2F),
                                  side: const BorderSide(color: Color(0xFFD32F2F)),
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
                                      icon: const Icon(Icons.visibility, color: Color(0xFF1A73E8), size: 20),
                                      tooltip: 'プレビュー',
                                      constraints: const BoxConstraints(),
                                      padding: const EdgeInsets.symmetric(horizontal: 6),
                                      onPressed: isReadOnly ? null : () => _previewAttachment(item.url, item.name),
                                    ),
                                    if (!isMobile)
                                      IconButton(
                                        icon: const Icon(Icons.download, color: Color(0xFF1A73E8), size: 20),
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

                    _buildStatusDisplayWidget(),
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

  Widget _buildTimeCheckBox(String label, bool isReadOnly) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: const TextStyle(fontSize: 12)),
        Checkbox(
          value: _selectedTimeOptions.contains(label),
          onChanged: isReadOnly ? null : (v) => _toggleTimeOption(label),
        ),
      ],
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