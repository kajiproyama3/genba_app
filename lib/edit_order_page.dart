import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:uuid/uuid.dart';
import 'package:http/http.dart' as http;
import 'package:flutter/foundation.dart' show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:file_picker/file_picker.dart';
import 'package:url_launcher/url_launcher.dart';
import 'dart:convert';

import 'helper/web_speech_helper.dart';
import 'admin_session.dart';

class EditOrderPage extends StatefulWidget {
  final int orderId;
  final bool isManager;

  const EditOrderPage({
    super.key,
    required this.orderId,
    required this.isManager,
  });

  @override
  State<EditOrderPage> createState() => _EditOrderPageState();
}

class _EditOrderPageState extends State<EditOrderPage> {
  static const int maxFileSizeMB = 20;

  final SupabaseClient supabase = Supabase.instance.client;

  Map<String, dynamic>? originalOrder;
  bool isLoading = true;
  bool _isSaving = false;

  DateTime? orderDate;
  DateTime? dueDate;

  bool isFast = false;
  bool isPickup = false;
  bool isDelivery = false;
  int currentStatus = 1;
  int initialStatus = 1;

  List<Map<String, dynamic>> shippingCompanies = [];
  String? selectedShippingCompany;
  late final TextEditingController trackingNumberController;

  PlatformFile? _selectedFile;
  String? existingAttachmentUrl;
  String? existingAttachmentName;
  bool removeExistingAttachment = false;

  final Set<String> selectedTimeOptions = {};
  late final TextEditingController itemController;
  late final TextEditingController placeController;
  late final TextEditingController timeTextController;

  final FocusNode itemFocusNode = FocusNode();

  late stt.SpeechToText _speech;
  bool _isListening = false;

  @override
  void initState() {
    super.initState();
    itemController = TextEditingController();
    placeController = TextEditingController();
    timeTextController = TextEditingController();
    trackingNumberController = TextEditingController();

    itemFocusNode.addListener(_onFocusChange);

    if (!kIsWeb) {
      _speech = stt.SpeechToText();
    }

    _fetchInitialData();
  }

  Future<void> _fetchInitialData() async {
    await _fetchShippingCompanies();
    await _fetchOrderData();
  }

  Future<void> _fetchShippingCompanies() async {
    try {
      final res = await supabase
          .from('shipping_companies')
          .select()
          .order('sort_order', ascending: true)
          .order('id', ascending: true);

      final Map<String, Map<String, dynamic>> uniqueByName = {};
      for (final row in List<Map<String, dynamic>>.from(res)) {
        final name = row['name']?.toString().trim() ?? '';
        if (name.isNotEmpty && !uniqueByName.containsKey(name)) {
          uniqueByName[name] = {
            ...row,
            'name': name,
          };
        }
      }

      if (mounted) {
        setState(() {
          shippingCompanies = uniqueByName.values.toList();
        });
      }
    } catch (e) {
      debugPrint('運送業者取得エラー: $e');
    }
  }

  bool _isMobileDevice(BuildContext context) {
    final isMobilePlatform = defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.android;
    final isNarrowScreen = MediaQuery.of(context).size.width < 600;
    return isMobilePlatform || isNarrowScreen;
  }

  Future<void> _fetchOrderData() async {
    setState(() => isLoading = true);
    try {
      final res = await supabase
          .from('orders')
          .select()
          .eq('id', widget.orderId)
          .maybeSingle();

      if (res == null) {
        if (mounted) {
          await _showAlreadyDeletedDialog('このデータは既に存在しません。');
        }
        return;
      }

      if (res['operation_type'] == 'DELETE') {
        if (mounted) {
          await _showAlreadyDeletedDialog('このデータは既に他のユーザーによってキャンセル（削除）されています。');
        }
        return;
      }

      originalOrder = res;
      currentStatus = res['status'] ?? 1;
      initialStatus = currentStatus;

      if (res['date'] != null) {
        orderDate = DateTime.tryParse(res['date']);
      }
      if (res['due'] != null) {
        dueDate = DateTime.tryParse(res['due']);
      }

      isFast = res['fast'] ?? false;
      isPickup = res['pickup'] ?? false;
      final deliveryVal = res['delivery'] ?? '';
      isDelivery = deliveryVal.toString().isNotEmpty;

      itemController.text = res['item'] ?? '';
      placeController.text = res['place'] ?? '';

      final savedCompany = res['shipping_company']?.toString().trim();
      if (savedCompany != null && savedCompany.isNotEmpty) {
        final exists = shippingCompanies.any((c) => c['name'] == savedCompany);
        if (!exists) {
          shippingCompanies = [
            ...shippingCompanies,
            {'name': savedCompany, 'sort_order': 9999},
          ];
        }
        selectedShippingCompany = savedCompany;
      } else {
        selectedShippingCompany = null;
      }
      trackingNumberController.text = res['tracking_number'] ?? '';

      final dueTimeType = res['due_time_type'] ?? '';
      if (dueTimeType.isNotEmpty) {
        final parts = dueTimeType.split(', ');
        for (var p in parts) {
          selectedTimeOptions.add(p);
        }
      }
      timeTextController.text = res['due_time'] ?? '';

      existingAttachmentUrl = res['attachment_url'];
      existingAttachmentName = res['attachment_name'];

      if (mounted) setState(() => isLoading = false);
    } catch (e) {
      debugPrint('データ取得エラー: $e');
      if (mounted) {
        setState(() => isLoading = false);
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

  void _onFocusChange() {
    if (!itemFocusNode.hasFocus && _isListening) {
      if (kIsWeb) {
        WebSpeechHelper.stop();
      } else {
        _speech.stop();
      }
      setState(() => _isListening = false);
    }
  }

  @override
  void dispose() {
    itemFocusNode.removeListener(_onFocusChange);
    itemController.dispose();
    placeController.dispose();
    timeTextController.dispose();
    trackingNumberController.dispose();
    itemFocusNode.dispose();
    super.dispose();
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

  String _formatTimeString(String rawTime) {
    final clean = rawTime.replaceAll(RegExp(r'[^\d]'), '');
    if (clean.length == 4) {
      return '${clean.substring(0, 2)}:${clean.substring(2, 4)}';
    } else if (clean.length == 3) {
      return '0${clean.substring(0, 1)}:${clean.substring(1, 3)}';
    }
    return rawTime;
  }

  void _insertTextAtCursor(String insertedText, int start, int end, String baseText) {
    final textBefore = baseText.substring(0, start);
    final textAfter = baseText.substring(end);
    final newText = '$textBefore$insertedText$textAfter';
    final newCursorPos = start + insertedText.length;

    itemController.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(offset: newCursorPos),
    );
  }

  void _listen() async {
    itemFocusNode.requestFocus();
    final currentText = itemController.text;
    final selection = itemController.selection;
    final start = selection.start >= 0 ? selection.start : currentText.length;
    final end = selection.end >= 0 ? selection.end : currentText.length;

    if (!_isListening) {
      if (kIsWeb) {
        setState(() => _isListening = true);
        WebSpeechHelper.start(
          onResult: (text) {
            if (mounted) {
              setState(() => _insertTextAtCursor(text, start, end, currentText));
            }
          },
          onError: (err) {
            if (mounted) setState(() => _isListening = false);
          },
        );
        return;
      }

      var status = await Permission.microphone.status;
      if (!status.isGranted) {
        status = await Permission.microphone.request();
        if (!status.isGranted) return;
      }

      bool available = await _speech.initialize(
        onError: (val) {
          if (mounted) setState(() => _isListening = false);
        },
        onStatus: (val) {
          if (val == 'done' || val == 'notListening') {
            if (mounted) setState(() => _isListening = false);
          }
        },
      );

      if (available) {
        setState(() => _isListening = true);
        _speech.listen(
          localeId: 'ja_JP',
          listenFor: const Duration(seconds: 30),
          pauseFor: const Duration(seconds: 5),
          partialResults: true,
          cancelOnError: true,
          listenMode: stt.ListenMode.dictation,
          onResult: (val) {
            setState(() => _insertTextAtCursor(val.recognizedWords, start, end, currentText));
          },
        );
      }
    } else {
      if (kIsWeb) {
        WebSpeechHelper.stop();
      } else {
        _speech.stop();
      }
      setState(() => _isListening = false);
    }
  }

  Future<void> selectDate(BuildContext context, bool isOrderDate) async {
    final now = DateTime.now();
    final DateTime minDate = isOrderDate
        ? DateTime(2020)
        : (orderDate != null
            ? DateTime(orderDate!.year, orderDate!.month, orderDate!.day)
            : DateTime(now.year, now.month, now.day));

    DateTime initialDate = isOrderDate ? (orderDate ?? now) : (dueDate ?? orderDate ?? now);
    if (initialDate.isBefore(minDate)) initialDate = minDate;

    final picked = await showDatePicker(
      context: context,
      locale: const Locale('ja', 'JP'),
      initialDate: initialDate,
      firstDate: minDate,
      lastDate: DateTime(2030),
    );

    if (picked != null) {
      setState(() {
        if (isOrderDate) {
          orderDate = picked;
        } else {
          dueDate = picked;
        }
      });
    }
  }

  void _toggleTimeOption(String label) {
    setState(() {
      if (selectedTimeOptions.contains(label)) {
        selectedTimeOptions.remove(label);
        if (label == '時刻指定') timeTextController.clear();
      } else {
        selectedTimeOptions.add(label);
      }
    });
  }

  String _getTimeOptionText() => selectedTimeOptions.join(', ');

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

  Future<void> _openAttachment(String url, String fileName) async {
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
            final bool hasExisting = existingAttachmentUrl != null &&
                existingAttachmentUrl!.isNotEmpty &&
                !removeExistingAttachment;
            final bool hasAnyFile = _selectedFile != null || hasExisting;

            return AlertDialog(
              title: const Text('ファイルの添付'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_selectedFile != null) ...[
                    Row(
                      children: [
                        const Icon(Icons.insert_drive_file, color: Colors.blue),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _selectedFile!.name,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete, color: Colors.red),
                          tooltip: '削除',
                          onPressed: () {
                            setState(() => _selectedFile = null);
                            setDialogState(() {});
                          },
                        ),
                      ],
                    ),
                    Text('${(_selectedFile!.size / 1024 / 1024).toStringAsFixed(2)} MB',
                        style: const TextStyle(fontSize: 11, color: Colors.grey)),
                  ] else if (hasExisting) ...[
                    Row(
                      children: [
                        const Icon(Icons.insert_drive_file, color: Colors.green),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            existingAttachmentName ?? '既存の添付ファイル',
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.visibility, color: Color(0xFF1A73E8)),
                          tooltip: 'プレビュー',
                          onPressed: () => _openAttachment(
                            existingAttachmentUrl!,
                            existingAttachmentName ?? 'preview_file',
                          ),
                        ),
                        if (!isMobile)
                          IconButton(
                            icon: const Icon(Icons.download, color: Color(0xFF1A73E8)),
                            tooltip: 'ダウンロード',
                            onPressed: () => _downloadAttachment(
                              existingAttachmentUrl!,
                              existingAttachmentName ?? 'download_file',
                            ),
                          ),
                        IconButton(
                          icon: const Icon(Icons.delete, color: Colors.red),
                          tooltip: '削除',
                          onPressed: () {
                            setState(() {
                              removeExistingAttachment = true;
                              existingAttachmentUrl = null;
                              existingAttachmentName = null;
                            });
                            setDialogState(() {});
                          },
                        ),
                      ],
                    ),
                  ] else ...[
                    const Text('ファイルが選択されていません', style: TextStyle(fontSize: 13, color: Colors.black54)),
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
                            if (file.size > maxFileSizeMB * 1024 * 1024) {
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
                              _selectedFile = file;
                              removeExistingAttachment = false;
                            });
                            setDialogState(() {});
                          }
                        } catch (e) {
                          debugPrint('ファイル選択エラー: $e');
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

  Future<void> _sendChatworkNotification({
    required String siteName,
    required String title,
    required String body,
  }) async {
    final targetSitesQuery = await supabase
        .from('manager_target_sites')
        .select('manager_id, site_name')
        .or('site_name.eq.$siteName,site_name.eq.全現場');

    List matchedManagers = [];
    if (targetSitesQuery.isNotEmpty) {
      final List<int> managerIds = targetSitesQuery
          .map((row) => row['manager_id'] as int)
          .toSet()
          .toList();

      if (managerIds.isNotEmpty) {
        final managersRes = await supabase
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
        chatworkMentions += "[To:$cwId]発注担当者（$mgrName）\n";
      }
    }

    if (chatworkMentions.isEmpty) {
      chatworkMentions = "[To:11546460]発注担当者（山本治）\n";
    }

    final String chatMessage =
        "$chatworkMentions"
        "[info][title]$title[/title]"
        "$body"
        "[/info]";

    await supabase.functions.invoke(
      'send-chatwork',
      body: {
        'roomId': '443486810',
        'apiToken': 'c0138617300d4b0765177d802d7fdc1b',
        'message': chatMessage,
      },
    );
  }

  Future<void> _onCancelPressed() async {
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

    setState(() => _isSaving = true);
    try {
      final String clientId = await _getOrCreateClientId();
      final String ipAddress = await _getIpAddress();
      final String userAgent = _getUserAgent();
      final String nowUtcIso = DateTime.now().toUtc().toIso8601String();

      final String? adminName = widget.isManager ? AdminSession().currentAdminName : null;

      await supabase.from('orders').update({
        'operation_type': 'DELETE',
        'admin_name': adminName,
        'client_id': clientId,
        'ip_address': ipAddress,
        'user_agent': userAgent,
        'updated_at': nowUtcIso,
      }).eq('id', widget.orderId);

      if (!widget.isManager) {
        final siteName = originalOrder?['site'] ?? '';
        final seq = originalOrder?['site_seq'] ?? '';
        final displaySeq = '$seq（キャンセル）';
        final itemName = itemController.text.trim().isNotEmpty
            ? itemController.text.trim()
            : (originalOrder?['item'] ?? '');
        final dueStr = dueDate != null
            ? dueDate!.toString().substring(0, 10)
            : (originalOrder?['due'] ?? '未指定');
        final dueTimeType = _getTimeOptionText();
        final dueTime = selectedTimeOptions.contains('時刻指定') ? _formatTimeString(timeTextController.text.trim()) : '';

        final String notificationBody =
            "現場：$siteName\n"
            "連番：$displaySeq\n"
            "品名：$itemName\n"
            "希望納期：$dueStr $dueTimeType $dueTime\n"
            "最短希望：${isFast ? 'あり' : 'なし'}\n";

        await _sendChatworkNotification(
          siteName: siteName,
          title: '発注キャンセル通知',
          body: notificationBody,
        );
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('発注をキャンセルしました')),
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
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> updateOrder() async {
    if (selectedTimeOptions.contains('時刻指定') && timeTextController.text.trim().isEmpty) {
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
        return;
      } else {
        setState(() {
          selectedTimeOptions.remove('時刻指定');
          timeTextController.clear();
        });
        return;
      }
    }

    final latestCheck = await supabase
        .from('orders')
        .select('operation_type')
        .eq('id', widget.orderId)
        .maybeSingle();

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

    setState(() => _isSaving = true);
    try {
      final String clientId = await _getOrCreateClientId();
      final String ipAddress = await _getIpAddress();
      final String userAgent = _getUserAgent();
      final String nowUtcIso = DateTime.now().toUtc().toIso8601String();

      String? attachmentUrl = existingAttachmentUrl;
      String? attachmentName = existingAttachmentName;

      if (removeExistingAttachment) {
        attachmentUrl = null;
        attachmentName = null;
      }

      if (_selectedFile != null && _selectedFile!.bytes != null) {
        final extension = _selectedFile!.name.contains('.') ? _selectedFile!.name.split('.').last : '';
        final safeFileName = '${DateTime.now().millisecondsSinceEpoch}_file${extension.isNotEmpty ? '.$extension' : ''}';
        final path = 'orders/$safeFileName';

        await supabase.storage.from('attachments').uploadBinary(path, _selectedFile!.bytes!);
        attachmentUrl = supabase.storage.from('attachments').getPublicUrl(path);
        attachmentName = _selectedFile!.name;
      }

      final dueTimeType = _getTimeOptionText();
      final dueTime = selectedTimeOptions.contains('時刻指定')
          ? _formatTimeString(timeTextController.text.trim())
          : '';

      final String? adminName = widget.isManager ? AdminSession().currentAdminName : null;

      final String? shippingCompanyToSave = widget.isManager
          ? selectedShippingCompany
          : (originalOrder?['shipping_company']?.toString());
      final String trackingNumberToSave = widget.isManager
          ? trackingNumberController.text.trim()
          : (originalOrder?['tracking_number']?.toString() ?? '');

      await supabase.from('orders').update({
        'date': orderDate?.toIso8601String().substring(0, 10),
        'due': dueDate?.toIso8601String().substring(0, 10),
        'due_time_type': dueTimeType,
        'due_time': dueTime,
        'fast': isFast,
        'item': itemController.text.trim(),
        'pickup': isPickup,
        'delivery': isDelivery ? 'あり' : '',
        'place': placeController.text.trim(),
        'shipping_company': shippingCompanyToSave,
        'tracking_number': trackingNumberToSave,
        'status': currentStatus,
        'operation_type': 'UPDATE',
        'admin_name': adminName,
        'attachment_url': attachmentUrl,
        'attachment_name': attachmentName,
        'client_id': clientId,
        'ip_address': ipAddress,
        'user_agent': userAgent,
        'updated_at': nowUtcIso,
      }).eq('id', widget.orderId);

      final siteName = originalOrder?['site'] ?? '';
      final seq = originalOrder?['site_seq'] ?? '';
      final itemName = itemController.text.trim();
      final dueStr = dueDate != null ? dueDate!.toString().substring(0, 10) : '未設定';

      if (!widget.isManager) {
        final displaySeq = '$seq（編集）';
        final String notificationBody =
            "現場：$siteName\n"
            "連番：$displaySeq\n"
            "品名：$itemName\n"
            "希望納期：$dueStr $dueTimeType $dueTime\n"
            "最短希望：${isFast ? 'あり' : 'なし'}\n"
            "${attachmentUrl != null ? '添付あり: $attachmentName' : ''}";

        await _sendChatworkNotification(
          siteName: siteName,
          title: '発注編集通知',
          body: notificationBody,
        );
      }

      if (widget.isManager && initialStatus != 5 && currentStatus == 5) {
        final String shippingInfo = (shippingCompanyToSave != null && shippingCompanyToSave.isNotEmpty)
            ? "\n運送業者：$shippingCompanyToSave"
            : "";
        final String trackingInfo = trackingNumberToSave.isNotEmpty
            ? "\n追跡番号：\n$trackingNumberToSave"
            : "";

        final String shippedBody =
            "現場：$siteName\n"
            "連番：$seq\n"
            "品名：$itemName\n"
            "希望納期：$dueStr $dueTimeType $dueTime"
            "$shippingInfo"
            "$trackingInfo\n";

        await _sendChatworkNotification(
          siteName: siteName,
          title: '発送完了通知',
          body: shippedBody,
        );
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('発注内容を更新しました')),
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
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Color _getStatusButtonColor(int status) {
    if (status == 3) return Colors.yellow;
    if (status == 5) return const Color(0xFFE1BEE7);
    return Colors.grey[300]!;
  }

  String _getStatusButtonLabel(int status) {
    if (status == 3) return '手配完了しました';
    if (status == 5) return '発送完了しました';
    return '確認中';
  }

  @override
  Widget build(BuildContext context) {
    final siteName = originalOrder?['site'] ?? '';
    final seq = originalOrder?['site_seq'] ?? '--';

    final buttonBgColor = _getStatusButtonColor(currentStatus);
    const buttonTextColor = Colors.black;

    final String dataLabel = widget.isManager ? '（受注データ）' : '（発注データ）';

    final bool isMobile = _isMobileDevice(context);
    final bool hasExisting = existingAttachmentUrl != null &&
        existingAttachmentUrl!.isNotEmpty &&
        !removeExistingAttachment;
    final bool hasAnyFile = _selectedFile != null || hasExisting;

    return Scaffold(
      backgroundColor: const Color(0xFFE8F0FE),
      appBar: AppBar(
        backgroundColor: const Color(0xFFEFF5B8),
        foregroundColor: Colors.black,
        title: Column(
          children: [
            Text(
              widget.isManager ? '管理者画面' : '利用者画面',
              style: const TextStyle(fontSize: 12),
            ),
            Text(
              '編集$dataLabel',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
          ],
        ),
        centerTitle: true,
      ),
      body: isLoading || _isSaving
          ? const Center(child: CircularProgressIndicator())
          : Padding(
              padding: const EdgeInsets.all(16.0),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          flex: 2,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('現場名', style: TextStyle(fontSize: 12, color: Colors.grey)),
                              const SizedBox(height: 4),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: Colors.grey[200],
                                  border: Border.all(color: Colors.grey.shade400),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(siteName, style: const TextStyle(fontSize: 15)),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          flex: 1,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('連番', style: TextStyle(fontSize: 12, color: Colors.grey)),
                              const SizedBox(height: 4),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: Colors.grey[200],
                                  border: Border.all(color: Colors.grey.shade400),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text('$seq', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    const Text("発注日", style: TextStyle(fontSize: 13, color: Colors.black87)),
                    const SizedBox(height: 4),
                    TextField(
                      readOnly: true,
                      controller: TextEditingController(
                        text: orderDate == null ? "" : orderDate!.toString().substring(0, 10),
                      ),
                      onTap: () => selectDate(context, true),
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                        filled: true,
                        fillColor: Colors.white,
                        contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                      ),
                    ),
                    const SizedBox(height: 16),

                    const Text("希望納期", style: TextStyle(fontSize: 13, color: Colors.black87)),
                    const SizedBox(height: 4),
                    TextField(
                      readOnly: true,
                      controller: TextEditingController(
                        text: dueDate == null ? "" : dueDate!.toString().substring(0, 10),
                      ),
                      onTap: () => selectDate(context, false),
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                        filled: true,
                        fillColor: Colors.white,
                        contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                      ),
                    ),
                    const SizedBox(height: 16),

                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          _buildTimeCheckBox("朝一"),
                          _buildTimeCheckBox("午前"),
                          _buildTimeCheckBox("昼一"),
                          _buildTimeCheckBox("午後"),
                          _buildTimeCheckBox("終日可"),
                          _buildTimeCheckBox("時刻指定"),
                        ],
                      ),
                    ),

                    if (selectedTimeOptions.contains("時刻指定")) ...[
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          const Text("時刻 "),
                          SizedBox(
                            width: 100,
                            child: TextField(
                              controller: timeTextController,
                              keyboardType: TextInputType.datetime,
                              decoration: const InputDecoration(
                                border: OutlineInputBorder(),
                                contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                                hintText: "--:--",
                                filled: true,
                                fillColor: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 16),

                    Row(
                      children: [
                        const Text("最短希望", style: TextStyle(fontSize: 13)),
                        Checkbox(
                          value: isFast,
                          onChanged: (v) => setState(() => isFast = v!),
                        ),
                      ],
                    ),

                    const Text("品名", style: TextStyle(fontSize: 13, color: Colors.black87)),
                    const SizedBox(height: 4),
                    TextField(
                      controller: itemController,
                      focusNode: itemFocusNode,
                      maxLines: null,
                      keyboardType: TextInputType.multiline,
                      decoration: InputDecoration(
                        border: const OutlineInputBorder(),
                        filled: true,
                        fillColor: Colors.white,
                        suffixIcon: IconButton(
                          icon: Icon(_isListening ? Icons.mic : Icons.mic_none),
                          color: _isListening ? Colors.red : Colors.grey,
                          onPressed: _listen,
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),

                    Row(
                      children: [
                        const Text("取りに行く"),
                        Checkbox(
                          value: isPickup,
                          onChanged: (v) async {
                            if (v != null) {
                              if (isPickup && !v && placeController.text.trim().isNotEmpty) {
                                final confirmClear = await showDialog<bool>(
                                  context: context,
                                  builder: (ctx) => AlertDialog(
                                    title: const Text('確認'),
                                    content: const Text('場所の内容が残っています。削除してよろしいですか'),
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

                                if (confirmClear == true) {
                                  setState(() {
                                    placeController.clear();
                                    isPickup = false;
                                    isDelivery = true;
                                  });
                                } else {
                                  return;
                                }
                              } else {
                                setState(() {
                                  isPickup = v;
                                  if (isPickup) isDelivery = false;
                                });
                              }
                            }
                          },
                        ),
                        const SizedBox(width: 24),
                        const Text("配達"),
                        Checkbox(
                          value: isDelivery,
                          onChanged: (v) async {
                            if (v != null) {
                              if (isPickup && placeController.text.trim().isNotEmpty && v) {
                                final confirmClear = await showDialog<bool>(
                                  context: context,
                                  builder: (ctx) => AlertDialog(
                                    title: const Text('確認'),
                                    content: const Text('場所の内容が残っています。削除してよろしいですか'),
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

                                if (confirmClear == true) {
                                  setState(() {
                                    placeController.clear();
                                    isPickup = false;
                                    isDelivery = true;
                                  });
                                } else {
                                  return;
                                }
                              } else {
                                setState(() {
                                  isDelivery = v;
                                  if (isDelivery) {
                                    isPickup = false;
                                    placeController.clear();
                                  }
                                });
                              }
                            }
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    const Text("場所", style: TextStyle(fontSize: 13, color: Colors.black87)),
                    const SizedBox(height: 4),
                    TextField(
                      controller: placeController,
                      enabled: isPickup,
                      maxLines: null,
                      decoration: InputDecoration(
                        border: const OutlineInputBorder(),
                        filled: true,
                        fillColor: isPickup ? Colors.white : Colors.grey[200],
                      ),
                    ),
                    const SizedBox(height: 16),

                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: widget.isManager ? Colors.white : Colors.grey[100],
                        border: Border.all(color: Colors.grey.shade400),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Text(
                                '配送・追跡情報',
                                style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                              ),
                              if (!widget.isManager) ...[
                                const SizedBox(width: 8),
                                const Text(
                                  '※管理者のみ入力・変更可',
                                  style: TextStyle(fontSize: 11, color: Colors.grey),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 10),
                          const Text('運送業者', style: TextStyle(fontSize: 12, color: Colors.black87)),
                          const SizedBox(height: 4),
                          DropdownButtonFormField<String>(
                            value: selectedShippingCompany,
                            isExpanded: true,
                            decoration: InputDecoration(
                              border: const OutlineInputBorder(),
                              filled: true,
                              fillColor: widget.isManager ? Colors.white : Colors.grey[200],
                              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            ),
                            hint: const Text('未選択'),
                            items: [
                              const DropdownMenuItem<String>(
                                value: null,
                                child: Text('（未選択）', style: TextStyle(color: Colors.grey)),
                              ),
                              ...shippingCompanies.map((company) {
                                final name = company['name'].toString();
                                return DropdownMenuItem<String>(
                                  value: name,
                                  child: Text(name),
                                );
                              }),
                            ],
                            onChanged: widget.isManager
                                ? (val) => setState(() => selectedShippingCompany = val)
                                : null,
                          ),
                          const SizedBox(height: 12),
                          const Text('追跡番号・備考', style: TextStyle(fontSize: 12, color: Colors.black87)),
                          const SizedBox(height: 4),
                          TextField(
                            controller: trackingNumberController,
                            enabled: widget.isManager,
                            maxLines: null,
                            keyboardType: TextInputType.multiline,
                            decoration: InputDecoration(
                              border: const OutlineInputBorder(),
                              filled: true,
                              fillColor: widget.isManager ? Colors.white : Colors.grey[200],
                              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                              hintText: widget.isManager ? '送り状番号や備考などを入力（改行可能）' : '',
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        border: Border.all(color: Colors.grey.shade400),
                        borderRadius: BorderRadius.circular(8),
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
                                  _selectedFile != null
                                      ? '選択中: ${_selectedFile!.name}'
                                      : (hasExisting
                                          ? '添付済: ${existingAttachmentName ?? "ファイル"}'
                                          : '添付ファイルなし'),
                                  style: const TextStyle(fontSize: 13, color: Colors.black54),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                          if (hasExisting && _selectedFile == null) ...[
                            IconButton(
                              icon: const Icon(Icons.visibility, color: Color(0xFF1A73E8)),
                              tooltip: 'プレビュー',
                              onPressed: () => _openAttachment(
                                existingAttachmentUrl!,
                                existingAttachmentName ?? 'preview_file',
                              ),
                            ),
                            if (!isMobile)
                              IconButton(
                                icon: const Icon(Icons.download, color: Color(0xFF1A73E8)),
                                tooltip: 'ダウンロード',
                                onPressed: () => _downloadAttachment(
                                  existingAttachmentUrl!,
                                  existingAttachmentName ?? 'download_file',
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
                          onPressed: widget.isManager
                              ? () {
                                  setState(() {
                                    if (currentStatus == 1) {
                                      currentStatus = 3;
                                    } else if (currentStatus == 3) {
                                      currentStatus = 5;
                                    } else {
                                      currentStatus = 1;
                                    }
                                  });
                                }
                              : null,
                          child: Text(
                            _getStatusButtonLabel(currentStatus),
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
                              onPressed: _onCancelPressed,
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
                              onPressed: updateOrder,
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

  Widget _buildTimeCheckBox(String label) {
    return Padding(
      padding: const EdgeInsets.only(right: 8.0),
      child: Column(
        children: [
          Text(label, style: const TextStyle(fontSize: 12)),
          Checkbox(
            value: selectedTimeOptions.contains(label),
            onChanged: (v) => _toggleTimeOption(label),
          ),
        ],
      ),
    );
  }
}