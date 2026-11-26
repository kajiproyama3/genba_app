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
import 'dart:io';

import 'helper/web_speech_helper.dart';
import 'admin_session.dart';

class _ExistingAttachmentItem {
  String url;
  String name;

  _ExistingAttachmentItem({
    required this.url,
    required this.name,
  });
}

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
  static const int maxFileSizeMB = 100;
  static const int maxAttachmentCount = 10;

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

  // 既存添付（改行区切りから分解）と新規追加添付（複数可）
  final List<_ExistingAttachmentItem> _existingAttachments = [];
  final List<PlatformFile> _newSelectedFiles = [];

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

      _parseExistingAttachments(
        res['attachment_url']?.toString(),
        res['attachment_name']?.toString(),
      );
      _newSelectedFiles.clear();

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

  // 個別の既存ファイルを新しいファイルに変更する（その位置の既存添付を削除し、新規選択リストへ追加）
  Future<void> _replaceExistingAttachmentAt(int index, StateSetter setDialogState) async {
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

  // 個別の新規追加ファイルを別のファイルに変更する
  Future<void> _replaceNewAttachmentAt(int index, StateSetter setDialogState) async {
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

  // 複数ファイル追加（Ctrl押下・スマホ複数チェック対応、最大10個・1ファイル100MB上限）
  Future<void> _addMultipleAttachments(StateSetter setDialogState) async {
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

                      // 既存添付ファイル一覧（1件ずつプレビュー・ダウンロード・変更・削除が可能）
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
                                onPressed: () => _openAttachment(item.url, item.name),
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

                      // 新規追加ファイル一覧（1件ずつ変更・削除が可能）
                      ...List.generate(_newSelectedFiles.length, (index) {
                        final file = _newSelectedFiles[index];
                        final sizeMb = (file.size / 1024 / 1024).toStringAsFixed(2);
                        return Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                          decoration: BoxDecoration(
                            color: Colors.blue.shade50.withOpacity(0.45),
                            border: Border.all(color: Colors.blue.shade200),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.insert_drive_file, color: Colors.blue, size: 20),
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
                              foregroundColor: const Color(0xFF1A73E8),
                              side: const BorderSide(color: Color(0xFF1A73E8)),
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

      final List<String> finalUrls = _existingAttachments.map((e) => e.url).toList();
      final List<String> finalNames = _existingAttachments.map((e) => e.name).toList();

      for (int i = 0; i < _newSelectedFiles.length; i++) {
        final file = _newSelectedFiles[i];

        final extension = file.name.contains('.') ? file.name.split('.').last : '';
        final safeFileName =
            '${DateTime.now().millisecondsSinceEpoch}_${i}_file${extension.isNotEmpty ? '.$extension' : ''}';
        final path = 'orders/$safeFileName';

        if (kIsWeb) {
          if (file.bytes == null) continue;
          await supabase.storage.from('attachments').uploadBinary(path, file.bytes!);
        } else {
          if (file.bytes != null) {
            await supabase.storage.from('attachments').uploadBinary(path, file.bytes!);
          } else if (file.path != null) {
            await supabase.storage.from('attachments').upload(path, File(file.path!));
          } else {
            continue;
          }
        }

        final publicUrl = supabase.storage.from('attachments').getPublicUrl(path);

        finalUrls.add(publicUrl);
        finalNames.add(file.name);
      }

      final String? attachmentUrl = finalUrls.isNotEmpty ? finalUrls.join('\n') : null;
      final String? attachmentName = finalNames.isNotEmpty ? finalNames.join('\n') : null;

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
        final String attachmentNotice = finalNames.isEmpty
            ? ''
            : (finalNames.length == 1
                ? '添付あり: ${finalNames.first}'
                : '添付あり（${finalNames.length}件）:\n${finalNames.join('\n')}');

        final String notificationBody =
            "現場：$siteName\n"
            "連番：$displaySeq\n"
            "品名：$itemName\n"
            "希望納期：$dueStr $dueTimeType $dueTime\n"
            "最短希望：${isFast ? 'あり' : 'なし'}\n"
            "$attachmentNotice";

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
    final displayNames = _allAttachmentDisplayNames;
    final bool hasAnyFile = displayNames.isNotEmpty;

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

                    // 添付ファイルカード（既存＋新規を個別にプレビュー・ダウンロード・変更可能）
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        border: Border.all(color: Colors.grey.shade400),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text(
                                '添付ファイル',
                                style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                              ),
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
                                      onPressed: () => _openAttachment(item.url, item.name),
                                    ),
                                    if (!isMobile)
                                      IconButton(
                                        icon: const Icon(Icons.download, color: Color(0xFF1A73E8), size: 20),
                                        tooltip: 'ダウンロード',
                                        constraints: const BoxConstraints(),
                                        padding: const EdgeInsets.only(left: 4),
                                        onPressed: () => _downloadAttachment(item.url, item.name),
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