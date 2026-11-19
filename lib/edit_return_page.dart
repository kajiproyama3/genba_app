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
import 'admin_session.dart';

class EditReturnPage extends StatefulWidget {
  final Map<String, dynamic> returnData;
  final bool isManager;

  const EditReturnPage({
    super.key,
    required this.returnData,
    this.isManager = true,
  });

  @override
  State<EditReturnPage> createState() => _EditReturnPageState();
}

class _EditReturnPageState extends State<EditReturnPage> {
  static const int maxFileSizeMB = 20;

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

  String? _existingAttachmentUrl;
  String? _existingAttachmentName;
  bool _removeExistingAttachment = false;
  PlatformFile? _newSelectedFile;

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

    _existingAttachmentUrl = data['attachment_url'];
    _existingAttachmentName = data['attachment_name'];

    _checkInitialData();
  }

  bool _isMobileDevice(BuildContext context) {
    final isMobilePlatform = defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.android;
    final isNarrowScreen = MediaQuery.of(context).size.width < 600;
    return isMobilePlatform || isNarrowScreen;
  }

  bool _isPreviewable(String fileName) {
    final lower = fileName.toLowerCase();
    return lower.endsWith('.pdf') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.png') ||
        lower.endsWith('.gif') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.txt');
  }

  Future<void> _checkInitialData() async {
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

  Future<void> _previewAttachment(String url, String fileName) async {
    if (!_isPreviewable(fileName)) {
      if (mounted) {
        await showDialog(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('プレビュー'),
            content: const Text('プレビュー出来ません。ダウンロードしてからご利用ください'),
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

    try {
      final uri = Uri.parse(url);
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
    } catch (e) {
      debugPrint('プレビュー例外: $e');
    }
  }

  Future<void> _downloadAttachment(String url, String fileName) async {
    try {
      final baseUri = Uri.parse(url);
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

  Future<void> _showAttachmentDialog() async {
    final bool isMobile = _isMobileDevice(context);

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final bool hasExisting = _existingAttachmentUrl != null &&
                _existingAttachmentUrl!.isNotEmpty &&
                !_removeExistingAttachment;
            final bool hasAnyFile = _newSelectedFile != null || hasExisting;

            return AlertDialog(
              title: const Text('ファイルの添付'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_newSelectedFile != null) ...[
                    Row(
                      children: [
                        const Icon(Icons.insert_drive_file, color: Colors.blue),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _newSelectedFile!.name,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete, color: Colors.red),
                          tooltip: '削除',
                          onPressed: () {
                            setState(() => _newSelectedFile = null);
                            setDialogState(() {});
                          },
                        ),
                      ],
                    ),
                    Text(
                      '${(_newSelectedFile!.size / 1024 / 1024).toStringAsFixed(2)} MB',
                      style: const TextStyle(fontSize: 11, color: Colors.grey),
                    ),
                  ] else if (hasExisting) ...[
                    Row(
                      children: [
                        const Icon(Icons.insert_drive_file, color: Colors.green),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _existingAttachmentName ?? '既存の添付ファイル',
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.visibility, color: Color(0xFF1A73E8)),
                          tooltip: 'プレビュー',
                          onPressed: () => _previewAttachment(
                            _existingAttachmentUrl!,
                            _existingAttachmentName ?? 'preview_file',
                          ),
                        ),
                        if (!isMobile)
                          IconButton(
                            icon: const Icon(Icons.download, color: Color(0xFF1A73E8)),
                            tooltip: 'ダウンロード',
                            onPressed: () => _downloadAttachment(
                              _existingAttachmentUrl!,
                              _existingAttachmentName ?? 'download_file',
                            ),
                          ),
                        IconButton(
                          icon: const Icon(Icons.delete, color: Colors.red),
                          tooltip: '削除',
                          onPressed: () {
                            setState(() {
                              _removeExistingAttachment = true;
                              _existingAttachmentUrl = null;
                              _existingAttachmentName = null;
                            });
                            setDialogState(() {});
                          },
                        ),
                      ],
                    ),
                  ] else ...[
                    const Text(
                      'ファイルが選択されていません',
                      style: TextStyle(fontSize: 13, color: Colors.black54),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Center(
                    child: ElevatedButton.icon(
                      icon: const Icon(Icons.attach_file, size: 16),
                      label: Text(hasAnyFile ? '変更' : 'ファイルを選択'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: const Color(0xFF1A73E8),
                        side: const BorderSide(color: Color(0xFF1A73E8)),
                      ),
                      onPressed: () async {
                        try {
                          final result = await FilePicker.platform.pickFiles(withData: true);
                          if (result != null && result.files.isNotEmpty) {
                            final file = result.files.first;
                            final maxBytes = maxFileSizeMB * 1024 * 1024;
                            if (file.size > maxBytes) {
                              if (context.mounted) {
                                await showDialog(
                                  context: context,
                                  builder: (errCtx) => AlertDialog(
                                    title: const Text('エラー'),
                                    content: const Text('20MBを超えるファイルは添付出来ません'),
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

                            setState(() {
                              _newSelectedFile = file;
                              _removeExistingAttachment = false;
                            });
                            setDialogState(() {});
                          }
                        } catch (e) {
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('ファイル選択エラー: $e')),
                            );
                          }
                        }
                      },
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text('※上限: ${maxFileSizeMB}MB', style: const TextStyle(fontSize: 11, color: Colors.grey)),
                ],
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

  Future<void> _handleCancel() async {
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
      final String? targetAdminName = widget.isManager ? AdminSession().currentAdminName : null;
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

        final targetSitesQuery = await _supabase
            .from('manager_target_sites')
            .select('manager_id, site_name')
            .or('site_name.eq.$_siteName,site_name.eq.全現場');

        List matchedManagers = [];
        if (targetSitesQuery.isNotEmpty) {
          final List<int> managerIds = targetSitesQuery
              .map((row) => row['manager_id'] as int)
              .toSet()
              .toList();

          if (managerIds.isNotEmpty) {
            final managersRes = await _supabase
                .from('messaging_managers')
                .select()
                .inFilter('id', managerIds);
            matchedManagers = List.from(managersRes);
          }
        }

        String chatworkMentions = "";
        for (var mgr in matchedManagers) {
          final cwId = mgr['chatwork_id'];
          final mgrName = mgr['manager_name'];
          if (cwId != null && cwId.toString().trim().isNotEmpty) {
            chatworkMentions += "[To:$cwId]返却担当者（$mgrName）\n";
          }
        }

        if (chatworkMentions.isEmpty) {
          chatworkMentions = "[To:11546460]返却担当者（山本治）\n";
        }

        final String timeDisplay = [dueTimeType, specifiedTime]
            .where((s) => s.trim().isNotEmpty)
            .join(' ');

        final String notificationBody =
            "現場：$_siteName\n"
            "連番：$displaySeq\n"
            "品名：${_itemController.text.trim()}\n"
            "返却希望日：$formattedEndDate${timeDisplay.isNotEmpty ? ' $timeDisplay' : ''}\n"
            "最短希望：${_isFast ? 'あり' : 'なし'}\n";

        final String chatMessage =
            "$chatworkMentions"
            "[info][title]返却キャンセル通知[/title]"
            "$notificationBody"
            "[/info]";

        await _supabase.functions.invoke(
          'send-chatwork',
          body: {
            'roomId': '443486810',
            'apiToken': 'c0138617300d4b0765177d802d7fdc1b',
            'message': chatMessage,
          },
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

      String? attachmentUrl = _existingAttachmentUrl;
      String? attachmentName = _existingAttachmentName;

      if (_removeExistingAttachment) {
        attachmentUrl = null;
        attachmentName = null;
      }

      if (_newSelectedFile != null && _newSelectedFile!.bytes != null) {
        final extension = _newSelectedFile!.name.contains('.')
            ? _newSelectedFile!.name.split('.').last
            : '';
        final safeFileName = '${DateTime.now().millisecondsSinceEpoch}_file${extension.isNotEmpty ? '.$extension' : ''}';
        final path = 'returns/$safeFileName';

        await _supabase.storage.from('attachments').uploadBinary(path, _newSelectedFile!.bytes!);
        attachmentUrl = _supabase.storage.from('attachments').getPublicUrl(path);
        attachmentName = _newSelectedFile!.name;
      }

      final String? targetAdminName = widget.isManager ? AdminSession().currentAdminName : null;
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

        final targetSitesQuery = await _supabase
            .from('manager_target_sites')
            .select('manager_id, site_name')
            .or('site_name.eq.$_siteName,site_name.eq.全現場');

        List matchedManagers = [];
        if (targetSitesQuery.isNotEmpty) {
          final List<int> managerIds = targetSitesQuery
              .map((row) => row['manager_id'] as int)
              .toSet()
              .toList();

          if (managerIds.isNotEmpty) {
            final managersRes = await _supabase
                .from('messaging_managers')
                .select()
                .inFilter('id', managerIds);
            matchedManagers = List.from(managersRes);
          }
        }

        String chatworkMentions = "";
        for (var mgr in matchedManagers) {
          final cwId = mgr['chatwork_id'];
          final mgrName = mgr['manager_name'];
          if (cwId != null && cwId.toString().trim().isNotEmpty) {
            chatworkMentions += "[To:$cwId]返却担当者（$mgrName）\n";
          }
        }

        if (chatworkMentions.isEmpty) {
          chatworkMentions = "[To:11546460]返却担当者（山本治）\n";
        }

        final String timeDisplay = [dueTimeType, formattedSpecifiedTime]
            .where((s) => s.trim().isNotEmpty)
            .join(' ');

        final String notificationBody =
            "現場：$_siteName\n"
            "連番：$displaySeq\n"
            "品名：${_itemController.text.trim()}\n"
            "返却希望日：$formattedEndDate${timeDisplay.isNotEmpty ? ' $timeDisplay' : ''}\n"
            "最短希望：${_isFast ? 'あり' : 'なし'}\n"
            "${attachmentUrl != null ? '添付あり: $attachmentName' : ''}";

        final String chatMessage =
            "$chatworkMentions"
            "[info][title]返却編集通知[/title]"
            "$notificationBody"
            "[/info]";

        await _supabase.functions.invoke(
          'send-chatwork',
          body: {
            'roomId': '443486810',
            'apiToken': 'c0138617300d4b0765177d802d7fdc1b',
            'message': chatMessage,
          },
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
          onPressed: widget.isManager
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
    final dateFormat = DateFormat('yyyy-MM-dd');
    final bool isMobile = _isMobileDevice(context);
    final bool hasExisting = _existingAttachmentUrl != null &&
        _existingAttachmentUrl!.isNotEmpty &&
        !_removeExistingAttachment;
    final bool hasAnyFile = _newSelectedFile != null || hasExisting;

    return Scaffold(
      backgroundColor: const Color(0xFFFFEBEE),
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(80.0),
        child: AppBar(
          backgroundColor: widget.isManager ? const Color(0xFF009856) : const Color(0xFFEFF5B8),
          foregroundColor: widget.isManager ? Colors.white : Colors.black,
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
              const Text(
                '編集（返却データ）',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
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
                    onTap: () => _selectDate(context, true),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                      decoration: BoxDecoration(
                        color: Colors.white,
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
                    onTap: () => _selectDate(context, false),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                      decoration: BoxDecoration(
                        color: Colors.white,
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
                        _buildTimeCheckBox('午前'),
                        _buildTimeCheckBox('午後'),
                        _buildTimeCheckBox('時刻指定'),
                        if (_selectedTimeOptions.contains('時刻指定'))
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Text('時刻 ', style: TextStyle(fontSize: 13)),
                              SizedBox(
                                width: 100,
                                child: TextField(
                                  controller: _timeTextController,
                                  keyboardType: TextInputType.datetime,
                                  decoration: const InputDecoration(
                                    border: OutlineInputBorder(),
                                    contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                                    hintText: '--:--',
                                    filled: true,
                                    fillColor: Colors.white,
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
                        onChanged: (v) => setState(() => _isFast = v ?? false),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),

                  const Text('品名', style: TextStyle(fontSize: 14, color: Colors.black54)),
                  const SizedBox(height: 4),
                  TextField(
                    controller: _itemController,
                    maxLines: 4,
                    keyboardType: TextInputType.multiline,
                    decoration: InputDecoration(
                      fillColor: Colors.white,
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
                    keyboardType: TextInputType.multiline,
                    decoration: InputDecoration(
                      fillColor: Colors.white,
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
                      _buildOptionCheckbox('現場引取', _isSitePickup, (v) => setState(() => _isSitePickup = v)),
                      _buildOptionCheckbox('直接返却', _isDirectReturn, (v) => setState(() => _isDirectReturn = v)),
                      _buildOptionCheckbox('浜町', _isHamacho, (v) => setState(() => _isHamacho = v)),
                      _buildOptionCheckbox('大正', _isTaisho, (v) => setState(() => _isTaisho = v)),
                    ],
                  ),
                  const SizedBox(height: 16),

                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.grey.shade400),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('添付ファイル', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                              const SizedBox(height: 4),
                              Text(
                                _newSelectedFile != null
                                    ? '選択中: ${_newSelectedFile!.name}'
                                    : (hasExisting
                                        ? '添付済: ${_existingAttachmentName ?? "ファイル"}'
                                        : '添付ファイルなし'),
                                style: const TextStyle(fontSize: 13, color: Colors.black54),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                        if (hasExisting && _newSelectedFile == null) ...[
                          IconButton(
                            icon: const Icon(Icons.visibility, color: Color(0xFF1A73E8)),
                            tooltip: 'プレビュー',
                            onPressed: () => _previewAttachment(
                              _existingAttachmentUrl!,
                              _existingAttachmentName ?? 'preview_file',
                            ),
                          ),
                          if (!isMobile)
                            IconButton(
                              icon: const Icon(Icons.download, color: Color(0xFF1A73E8)),
                              tooltip: 'ダウンロード',
                              onPressed: () => _downloadAttachment(
                                _existingAttachmentUrl!,
                                _existingAttachmentName ?? 'download_file',
                              ),
                            ),
                        ],
                        const SizedBox(width: 4),
                        ElevatedButton.icon(
                          onPressed: _showAttachmentDialog,
                          icon: const Icon(Icons.attach_file, size: 16),
                          label: Text(hasAnyFile ? '変更' : '添付'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.white,
                            foregroundColor: const Color(0xFF1A73E8),
                            side: const BorderSide(color: Color(0xFF1A73E8)),
                          ),
                        ),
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
                            onPressed: _handleCancel,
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
                            onPressed: _saveChanges,
                            child: const Text('保存する', style: TextStyle(fontWeight: FontWeight.bold)),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
    );
  }

  Widget _buildTimeCheckBox(String label) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: const TextStyle(fontSize: 12)),
        Checkbox(
          value: _selectedTimeOptions.contains(label),
          onChanged: (v) => _toggleTimeOption(label),
        ),
      ],
    );
  }

  Widget _buildOptionCheckbox(String label, bool value, ValueChanged<bool> onChanged) {
    return Column(
      children: [
        Text(label, style: const TextStyle(fontSize: 13)),
        Checkbox(
          value: value,
          onChanged: (v) => onChanged(v ?? false),
        ),
      ],
    );
  }
}