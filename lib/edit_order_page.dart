import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

typedef JsonMap = Map<String, dynamic>;
typedef JsonList = List<JsonMap>;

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
  final String? inputUserName;
  final bool isReadOnly;

  const EditOrderPage({
    super.key,
    required this.orderId,
    required this.isManager,
    this.inputUserName,
    this.isReadOnly = false,
  });

  @override
  State<EditOrderPage> createState() => _EditOrderPageState();
}

class _EditOrderPageState extends State<EditOrderPage> {
  static const int maxFileSizeMB = 100;
  static const int maxAttachmentCount = 10;

  final SupabaseClient supabase = Supabase.instance.client;

  JsonMap? originalOrder;
  bool isLoading = true;
  bool _isSaving = false;

  DateTime? orderDate;
  DateTime? dueDate;

  bool isFast = false;
  bool isPickup = false;
  bool isDelivery = false;
  bool isUnsureSale = false;
  int currentStatus = 1;
  int initialStatus = 1;

  JsonList shippingCompanies = [];
  String? selectedShippingCompany;
  late final TextEditingController trackingNumberController;

  // 既存添付（改行区切りから分解）と新規追加添付（複数可）
  final List<_ExistingAttachmentItem> _existingAttachments = [];
  final List<PlatformFile> _newSelectedFiles = [];

  final Set<String> selectedTimeOptions = {};
  late final TextEditingController itemController;
  late final TextEditingController leaseItemController;
  late final TextEditingController placeController;
  late final TextEditingController timeTextController;

  final FocusNode itemFocusNode = FocusNode();
  final FocusNode leaseItemFocusNode = FocusNode();

  late stt.SpeechToText _speech;
  bool _isListening = false;
  String? _listeningTarget;

  @override
  void initState() {
    super.initState();
    itemController = TextEditingController();
    leaseItemController = TextEditingController();
    placeController = TextEditingController();
    timeTextController = TextEditingController();
    trackingNumberController = TextEditingController()
      ..addListener(() {
        if (mounted) {
          setState(() {});
        }
      });

    itemFocusNode.addListener(_onFocusChange);
    leaseItemFocusNode.addListener(_onFocusChange);

    if (!kIsWeb) {
      _speech = stt.SpeechToText();
    }

    _fetchInitialData();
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

      final Map<String, JsonMap> uniqueByName = {};
      for (final row in (res as List).map((e) => JsonMap.from(e as Map))) {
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

  // ★ 現在選択中の運送業者に紐づく追跡URLを取得
  String? _getSelectedTrackingUrl() {
    final companyName = selectedShippingCompany?.trim();
    if (companyName == null || companyName.isEmpty) return null;

    for (final company in shippingCompanies) {
      if (company['name']?.toString().trim() == companyName) {
        final url = company['tracking_url']?.toString().trim() ?? '';
        return url.isEmpty ? null : url;
      }
    }
    return null;
  }

  // ★ 外部の追跡サイトを開く
  Future<void> _openTrackingUrl(String rawUrl) async {
    if (widget.isReadOnly) return;
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return;

    final normalizedUrl = (trimmed.startsWith('http://') || trimmed.startsWith('https://'))
        ? trimmed
        : 'https://$trimmed';

    try {
      final uri = Uri.parse(normalizedUrl);
      final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!launched && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('追跡サイトを開けませんでした')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('URL起動エラー: $e')),
        );
      }
    }
  }

  // ★ 追跡番号・備考欄の内容をクリップボードへコピー
  Future<void> _copyTrackingNumber() async {
    if (widget.isReadOnly) return;
    final text = trackingNumberController.text.trim();
    if (text.isEmpty) return;

    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('コピーしました: $text')),
      );
    }
  }

  // ★ Chatwork通知用の配送・追跡情報ブロック生成（値がある項目のみ見出し付きで追加）
  String _buildShippingNotificationBlock({
    String? shippingCompany,
    String? trackingUrl,
    String? trackingNumber,
  }) {
    final buffer = StringBuffer();
    final companyTrimmed = shippingCompany?.trim() ?? '';
    final urlTrimmed = trackingUrl?.trim() ?? '';
    final numberTrimmed = trackingNumber?.trim() ?? '';

    if (companyTrimmed.isNotEmpty) {
      buffer.write('\n運送業者：$companyTrimmed');
    }
    if (urlTrimmed.isNotEmpty) {
      buffer.write('\n追跡URL：$urlTrimmed');
    }
    if (numberTrimmed.isNotEmpty) {
      buffer.write('\n追跡番号：\n$numberTrimmed');
    }
    return buffer.toString();
  }

  // ★ リース品名が入っている場合は、悩み中のチェック有無に関わらず「あり／なし」を通知へ含める
  String _buildItemsNotificationBlock({
    required String saleItem,
    required String leaseItem,
    required bool unsureSale,
  }) {
    final buffer = StringBuffer();
    final trimmedLease = leaseItem.trim();
    final hasLease = trimmedLease.isNotEmpty;

    buffer.write('\n販売品名：$saleItem');
    if (hasLease) {
      buffer.write('\nリース品名：$trimmedLease');
    }
    if (hasLease || unsureSale) {
      buffer.write('\nレンタルか販売で悩み中：${unsureSale ? 'あり' : 'なし'}');
    }
    return buffer.toString();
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

      if (!widget.isReadOnly && res['operation_type'] == 'DELETE') {
        if (mounted) {
          await _showAlreadyDeletedDialog('このデータは既に他のユーザーによってキャンセル（削除）されています。');
        }
        return;
      }

      final orderRow = JsonMap.from(res);
      originalOrder = orderRow;
      currentStatus = orderRow['status'] ?? 1;
      initialStatus = currentStatus;

      if (orderRow['date'] != null) {
        orderDate = DateTime.tryParse(orderRow['date'].toString());
      }
      if (orderRow['due'] != null) {
        dueDate = DateTime.tryParse(orderRow['due'].toString());
      }

      isFast = orderRow['fast'] ?? false;
      isPickup = orderRow['pickup'] ?? false;
      final deliveryVal = orderRow['delivery'] ?? '';
      isDelivery = deliveryVal.toString().isNotEmpty;
      isUnsureSale = orderRow['is_unsure_sale'] == true;

      itemController.text = orderRow['item']?.toString() ?? '';
      leaseItemController.text = orderRow['lease_item']?.toString() ?? '';
      placeController.text = orderRow['place']?.toString() ?? '';

      final savedCompany = orderRow['shipping_company']?.toString().trim();
      if (savedCompany != null && savedCompany.isNotEmpty) {
        final exists = shippingCompanies.any((c) => c['name'] == savedCompany);
        if (!exists) {
          shippingCompanies = [
            ...shippingCompanies,
            {'name': savedCompany, 'sort_order': 9999, 'tracking_url': null},
          ];
        }
        selectedShippingCompany = savedCompany;
      } else {
        selectedShippingCompany = null;
      }
      trackingNumberController.text = orderRow['tracking_number']?.toString() ?? '';

      final dueTimeType = orderRow['due_time_type']?.toString() ?? '';
      if (dueTimeType.isNotEmpty) {
        final parts = dueTimeType.split(', ');
        for (var p in parts) {
          selectedTimeOptions.add(p);
        }
      }
      timeTextController.text = orderRow['due_time']?.toString() ?? '';

      _parseExistingAttachments(
        orderRow['attachment_url']?.toString(),
        orderRow['attachment_name']?.toString(),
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

  void _stopSpeechRecognition() {
    if (kIsWeb) {
      WebSpeechHelper.stop();
    } else {
      _speech.stop();
    }
    if (mounted) {
      setState(() {
        _isListening = false;
        _listeningTarget = null;
      });
    }
  }

  void _onFocusChange() {
    final bool hasAnyFocus = itemFocusNode.hasFocus || leaseItemFocusNode.hasFocus;
    if (!hasAnyFocus && _isListening) {
      _stopSpeechRecognition();
    }
  }

  @override
  void dispose() {
    itemFocusNode.removeListener(_onFocusChange);
    leaseItemFocusNode.removeListener(_onFocusChange);
    itemController.dispose();
    leaseItemController.dispose();
    placeController.dispose();
    timeTextController.dispose();
    trackingNumberController.dispose();
    itemFocusNode.dispose();
    leaseItemFocusNode.dispose();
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

  void _insertTextAtCursor(
    TextEditingController targetController,
    String insertedText,
    int start,
    int end,
    String baseText,
  ) {
    final textBefore = baseText.substring(0, start);
    final textAfter = baseText.substring(end);
    final newText = '$textBefore$insertedText$textAfter';
    final newCursorPos = start + insertedText.length;

    targetController.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(offset: newCursorPos),
    );
  }

  void _listenForTarget(String targetKey) async {
    if (widget.isReadOnly) return;
    final bool isLease = targetKey == 'lease';
    final TextEditingController targetController =
        isLease ? leaseItemController : itemController;
    final FocusNode targetFocusNode =
        isLease ? leaseItemFocusNode : itemFocusNode;

    targetFocusNode.requestFocus();
    final currentText = targetController.text;
    final selection = targetController.selection;
    final start = selection.start >= 0 ? selection.start : currentText.length;
    final end = selection.end >= 0 ? selection.end : currentText.length;

    if (!_isListening || _listeningTarget != targetKey) {
      if (_isListening) {
        if (kIsWeb) {
          WebSpeechHelper.stop();
        } else {
          _speech.stop();
        }
      }

      if (kIsWeb) {
        setState(() {
          _isListening = true;
          _listeningTarget = targetKey;
        });
        WebSpeechHelper.start(
          onResult: (text) {
            if (mounted && _isListening && _listeningTarget == targetKey) {
              setState(() => _insertTextAtCursor(targetController, text, start, end, currentText));
            }
          },
          onError: (err) {
            if (mounted) {
              setState(() {
                _isListening = false;
                _listeningTarget = null;
              });
            }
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
          if (mounted) {
            setState(() {
              _isListening = false;
              _listeningTarget = null;
            });
          }
        },
        onStatus: (val) {
          if (val == 'done' || val == 'notListening') {
            if (mounted) {
              setState(() {
                _isListening = false;
                _listeningTarget = null;
              });
            }
          }
        },
      );

      if (available) {
        setState(() {
          _isListening = true;
          _listeningTarget = targetKey;
        });
        _speech.listen(
          localeId: 'ja_JP',
          listenFor: const Duration(seconds: 30),
          pauseFor: const Duration(seconds: 5),
          partialResults: true,
          cancelOnError: true,
          listenMode: stt.ListenMode.dictation,
          onResult: (val) {
            if (mounted && _isListening && _listeningTarget == targetKey) {
              setState(() => _insertTextAtCursor(targetController, val.recognizedWords, start, end, currentText));
            }
          },
        );
      }
    } else {
      _stopSpeechRecognition();
    }
  }

  Future<void> selectDate(BuildContext context, bool isOrderDate) async {
    if (widget.isReadOnly) return;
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
    if (widget.isReadOnly) return;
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

  String _normalizeSiteName(String raw) {
    return raw
        .replaceAll(RegExp(r'[\r\n]+'), ' ')
        .replaceAll('\u3000', ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  Future<void> _sendChatworkNotification({
    required String siteName,
    required String title,
    required String body,
  }) async {
    final trimmedSiteName = siteName.trim();
    if (trimmedSiteName.isEmpty) {
      debugPrint('現場名が空のためChatwork通知をスキップしました');
      return;
    }

    // 1. 現場マスタから chatwork_room_id を取得
    String? chatworkRoomId;
    final siteData = await supabase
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
      final allSites = await supabase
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
      debugPrint('Chatwork roomID未設定のため送信をスキップしました（現場: $trimmedSiteName）');
      return;
    }

    // 2. 現場名と現場責任者が合致する担当者を動的取得
    final targetSitesQuery = await supabase
        .from('manager_target_sites')
        .select('manager_id, site_name');

    final normalizedOrderSite = _normalizeSiteName(trimmedSiteName);
    final Set<int> matchedManagerIds = {};
    for (final row in targetSitesQuery) {
      final rawTargetSite = row['site_name']?.toString() ?? '';
      final normalizedTargetSite = _normalizeSiteName(rawTargetSite);
      if (normalizedTargetSite == '全現場' || normalizedTargetSite == normalizedOrderSite) {
        final mgrId = row['manager_id'];
        if (mgrId is int) {
          matchedManagerIds.add(mgrId);
        } else if (mgrId != null) {
          final parsed = int.tryParse(mgrId.toString());
          if (parsed != null) matchedManagerIds.add(parsed);
        }
      }
    }

    JsonList matchedManagers = [];
    if (matchedManagerIds.isNotEmpty) {
      final managersRes = await supabase
          .from('messaging_managers')
          .select()
          .inFilter('id', matchedManagerIds.toList());
      matchedManagers = (managersRes as List)
          .map((e) => JsonMap.from(e as Map))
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
        mentionsBuffer.writeln('[To:$cwId]発注担当者（$mgrName）');
      }
    }

    final String chatworkMentions = mentionsBuffer.toString();
    final String chatMessage =
        "$chatworkMentions"
        "[info][title]$title[/title]"
        "$body"
        "[/info]";

    await supabase.functions.invoke(
      'send-chatwork',
      body: {
        'roomId': chatworkRoomId,
        'apiToken': 'c0138617300d4b0765177d802d7fdc1b',
        'message': chatMessage,
      },
    );
  }

  Future<void> _onCancelPressed() async {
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

    setState(() => _isSaving = true);
    try {
      final String clientId = await _getOrCreateClientId();
      final String ipAddress = await _getIpAddress();
      final String userAgent = _getUserAgent();
      final String nowUtcIso = DateTime.now().toUtc().toIso8601String();

      final String? adminName = _resolveAdminNameForSave();
      final String displayInputUser = adminName ?? '未設定';

      await supabase.from('orders').update({
        'operation_type': 'DELETE',
        'admin_name': adminName,
        'client_id': clientId,
        'ip_address': ipAddress,
        'user_agent': userAgent,
        'updated_at': nowUtcIso,
      }).eq('id', widget.orderId);

      if (!widget.isManager) {
        final siteName = originalOrder?['site']?.toString() ?? '';
        final seq = originalOrder?['site_seq']?.toString() ?? '';
        final displaySeq = '$seq（キャンセル）';
        final itemName = itemController.text.trim().isNotEmpty
            ? itemController.text.trim()
            : (originalOrder?['item']?.toString() ?? '');
        final leaseName = leaseItemController.text.trim().isNotEmpty
            ? leaseItemController.text.trim()
            : (originalOrder?['lease_item']?.toString().trim() ?? '');
        final bool unsureFlag =
            isUnsureSale || (originalOrder?['is_unsure_sale'] == true);

        final dueStr = dueDate != null
            ? dueDate!.toString().substring(0, 10)
            : (originalOrder?['due']?.toString() ?? '未指定');
        final dueTimeType = _getTimeOptionText();
        final dueTime = selectedTimeOptions.contains('時刻指定')
            ? _formatTimeString(timeTextController.text.trim())
            : '';

        final itemsBlock = _buildItemsNotificationBlock(
          saleItem: itemName,
          leaseItem: leaseName,
          unsureSale: unsureFlag,
        );
        final shippingBlock = _buildShippingNotificationBlock(
          shippingCompany: selectedShippingCompany,
          trackingUrl: _getSelectedTrackingUrl(),
          trackingNumber: trackingNumberController.text,
        );

        final String notificationBody =
            "現場：$siteName\n"
            "入力者：$displayInputUser\n"
            "連番：$displaySeq"
            "$itemsBlock\n"
            "希望納期：$dueStr $dueTimeType $dueTime\n"
            "最短希望：${isFast ? 'あり' : 'なし'}"
            "$shippingBlock\n";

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
    if (widget.isReadOnly) return;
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

      final String? adminName = _resolveAdminNameForSave();
      final String displayInputUser = adminName ?? '未設定';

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

      final String? shippingCompanyToSave = widget.isManager
          ? selectedShippingCompany
          : (originalOrder?['shipping_company']?.toString());
      final String trackingNumberToSave = widget.isManager
          ? trackingNumberController.text.trim()
          : (originalOrder?['tracking_number']?.toString() ?? '');
      final String? trackingUrlToSave = _getSelectedTrackingUrl();

      final String saleItemToSave = itemController.text.trim();
      final String leaseItemToSave = leaseItemController.text.trim();

      await supabase.from('orders').update({
        'date': orderDate?.toIso8601String().substring(0, 10),
        'due': dueDate?.toIso8601String().substring(0, 10),
        'due_time_type': dueTimeType,
        'due_time': dueTime,
        'fast': isFast,
        'item': saleItemToSave,
        'lease_item': leaseItemToSave,
        'is_unsure_sale': isUnsureSale,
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

      final siteName = originalOrder?['site']?.toString() ?? '';
      final seq = originalOrder?['site_seq']?.toString() ?? '';
      final dueStr = dueDate != null ? dueDate!.toString().substring(0, 10) : '未設定';

      final String itemsBlock = _buildItemsNotificationBlock(
        saleItem: saleItemToSave,
        leaseItem: leaseItemToSave,
        unsureSale: isUnsureSale,
      );
      final String shippingBlock = _buildShippingNotificationBlock(
        shippingCompany: shippingCompanyToSave,
        trackingUrl: trackingUrlToSave,
        trackingNumber: trackingNumberToSave,
      );

      if (!widget.isManager) {
        final displaySeq = '$seq（編集）';
        final String attachmentNotice = finalNames.isEmpty
            ? ''
            : (finalNames.length == 1
                ? '\n添付あり: ${finalNames.first}'
                : '\n添付あり（${finalNames.length}件）:\n${finalNames.join('\n')}');

        final String notificationBody =
            "現場：$siteName\n"
            "入力者：$displayInputUser\n"
            "連番：$displaySeq"
            "$itemsBlock\n"
            "希望納期：$dueStr $dueTimeType $dueTime\n"
            "最短希望：${isFast ? 'あり' : 'なし'}"
            "$shippingBlock"
            "$attachmentNotice\n";

        await _sendChatworkNotification(
          siteName: siteName,
          title: '発注編集通知',
          body: notificationBody,
        );
      }

      if (widget.isManager && initialStatus != 5 && currentStatus == 5) {
        final String shippedBody =
            "現場：$siteName\n"
            "入力者：$displayInputUser\n"
            "連番：$seq"
            "$itemsBlock\n"
            "希望納期：$dueStr $dueTimeType $dueTime"
            "$shippingBlock\n";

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
    final bool isReadOnly = widget.isReadOnly;
    final siteName = originalOrder?['site']?.toString() ?? '';
    final seq = originalOrder?['site_seq']?.toString() ?? '--';

    final buttonBgColor = _getStatusButtonColor(currentStatus);
    const buttonTextColor = Colors.black;

    final String dataLabel = widget.isManager ? '（受注データ）' : '（発注データ）';
    final String screenModeTitle = isReadOnly ? 'キャンセル済$dataLabel' : '編集$dataLabel';

    final bool isMobile = _isMobileDevice(context);
    final displayNames = _allAttachmentDisplayNames;
    final bool hasAnyFile = displayNames.isNotEmpty;

    // ★ 選択中の運送業者に紐づく追跡URL（未登録・空欄時は null）
    final String? activeTrackingUrl = _getSelectedTrackingUrl();
    final bool hasTrackingText = trackingNumberController.text.trim().isNotEmpty;

    return Scaffold(
      backgroundColor: const Color(0xFFE8F0FE),
      appBar: AppBar(
        backgroundColor: isReadOnly ? const Color(0xFFE8F5C8) : const Color(0xFFEFF5B8),
        foregroundColor: Colors.black,
        title: Column(
          children: [
            Text(
              widget.isManager ? '管理者画面' : '利用者画面',
              style: const TextStyle(fontSize: 12),
            ),
            Text(
              screenModeTitle,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
          ],
        ),
        centerTitle: true,
      ),
      body: isLoading || _isSaving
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
                                child: Text(seq, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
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
                      enabled: !isReadOnly,
                      controller: TextEditingController(
                        text: orderDate == null ? "" : orderDate!.toString().substring(0, 10),
                      ),
                      onTap: isReadOnly ? null : () => selectDate(context, true),
                      decoration: InputDecoration(
                        border: const OutlineInputBorder(),
                        filled: true,
                        fillColor: isReadOnly ? Colors.grey[200] : Colors.white,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                      ),
                    ),
                    const SizedBox(height: 16),

                    const Text("希望納期", style: TextStyle(fontSize: 13, color: Colors.black87)),
                    const SizedBox(height: 4),
                    TextField(
                      readOnly: true,
                      enabled: !isReadOnly,
                      controller: TextEditingController(
                        text: dueDate == null ? "" : dueDate!.toString().substring(0, 10),
                      ),
                      onTap: isReadOnly ? null : () => selectDate(context, false),
                      decoration: InputDecoration(
                        border: const OutlineInputBorder(),
                        filled: true,
                        fillColor: isReadOnly ? Colors.grey[200] : Colors.white,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                      ),
                    ),
                    const SizedBox(height: 16),

                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          _buildTimeCheckBox("朝一", isReadOnly),
                          _buildTimeCheckBox("午前", isReadOnly),
                          _buildTimeCheckBox("昼一", isReadOnly),
                          _buildTimeCheckBox("午後", isReadOnly),
                          _buildTimeCheckBox("終日可", isReadOnly),
                          _buildTimeCheckBox("時刻指定", isReadOnly),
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
                    const SizedBox(height: 16),

                    Row(
                      children: [
                        const Text("最短希望", style: TextStyle(fontSize: 13)),
                        Checkbox(
                          value: isFast,
                          onChanged: isReadOnly ? null : (v) => setState(() => isFast = v!),
                        ),
                      ],
                    ),

                    const Text("販売品名", style: TextStyle(fontSize: 13, color: Colors.black87)),
                    const SizedBox(height: 4),
                    TextField(
                      controller: itemController,
                      focusNode: itemFocusNode,
                      enabled: !isReadOnly,
                      maxLines: null,
                      keyboardType: TextInputType.multiline,
                      decoration: InputDecoration(
                        border: const OutlineInputBorder(),
                        filled: true,
                        fillColor: isReadOnly ? Colors.grey[200] : Colors.white,
                        suffixIcon: IconButton(
                          icon: Icon(
                            (_isListening && _listeningTarget == 'sale')
                                ? Icons.mic
                                : Icons.mic_none,
                          ),
                          color: (_isListening && _listeningTarget == 'sale')
                              ? Colors.red
                              : Colors.grey,
                          onPressed: isReadOnly ? null : () => _listenForTarget('sale'),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),

                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        const Expanded(
                          child: Text(
                            "リース品名 ：レンタルか販売で、悩んだら右の箱に☑を入れて下さい",
                            style: TextStyle(fontSize: 13, color: Colors.black87),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Checkbox(
                          value: isUnsureSale,
                          onChanged: isReadOnly
                              ? null
                              : (v) => setState(() => isUnsureSale = v ?? false),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    TextField(
                      controller: leaseItemController,
                      focusNode: leaseItemFocusNode,
                      enabled: !isReadOnly,
                      maxLines: null,
                      keyboardType: TextInputType.multiline,
                      decoration: InputDecoration(
                        border: const OutlineInputBorder(),
                        filled: true,
                        fillColor: isReadOnly ? Colors.grey[200] : Colors.white,
                        suffixIcon: IconButton(
                          icon: Icon(
                            (_isListening && _listeningTarget == 'lease')
                                ? Icons.mic
                                : Icons.mic_none,
                          ),
                          color: (_isListening && _listeningTarget == 'lease')
                              ? Colors.red
                              : Colors.grey,
                          onPressed: isReadOnly ? null : () => _listenForTarget('lease'),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),

                    Row(
                      children: [
                        const Text("取りに行く"),
                        Checkbox(
                          value: isPickup,
                          onChanged: isReadOnly
                              ? null
                              : (v) async {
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
                          onChanged: isReadOnly
                              ? null
                              : (v) async {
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
                      enabled: !isReadOnly && isPickup,
                      maxLines: null,
                      decoration: InputDecoration(
                        border: const OutlineInputBorder(),
                        filled: true,
                        fillColor: (!isReadOnly && isPickup) ? Colors.white : Colors.grey[200],
                      ),
                    ),
                    const SizedBox(height: 16),

                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: (!isReadOnly && widget.isManager) ? Colors.white : Colors.grey[100],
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
                                const Flexible(
                                  child: Text(
                                    '※管理者のみ入力・変更可',
                                    style: TextStyle(fontSize: 11, color: Colors.grey),
                                  ),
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
                              fillColor: (!isReadOnly && widget.isManager) ? Colors.white : Colors.grey[200],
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
                            onChanged: (!isReadOnly && widget.isManager)
                                ? (val) => setState(() => selectedShippingCompany = val)
                                : null,
                          ),

                          // ★ 追跡URLがDBに登録されている場合のみ表示（クリックで外部ブラウザ起動）
                          if (activeTrackingUrl != null) ...[
                            const SizedBox(height: 12),
                            const Text('追跡URL', style: TextStyle(fontSize: 12, color: Colors.black87)),
                            const SizedBox(height: 4),
                            InkWell(
                              onTap: isReadOnly ? null : () => _openTrackingUrl(activeTrackingUrl),
                              borderRadius: BorderRadius.circular(4),
                              child: Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                decoration: BoxDecoration(
                                  color: Colors.blue.shade50,
                                  border: Border.all(color: Colors.blue.shade200),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        activeTrackingUrl,
                                        style: const TextStyle(
                                          fontSize: 13,
                                          color: Color(0xFF1A73E8),
                                          decoration: TextDecoration.underline,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    const Icon(
                                      Icons.open_in_new,
                                      size: 16,
                                      color: Color(0xFF1A73E8),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],

                          const SizedBox(height: 12),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text('追跡番号・備考', style: TextStyle(fontSize: 12, color: Colors.black87)),
                              if (hasTrackingText)
                                TextButton.icon(
                                  onPressed: isReadOnly ? null : _copyTrackingNumber,
                                  icon: const Icon(Icons.copy, size: 15),
                                  label: const Text('コピー', style: TextStyle(fontSize: 12)),
                                  style: TextButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                    minimumSize: Size.zero,
                                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          TextField(
                            controller: trackingNumberController,
                            enabled: !isReadOnly && widget.isManager,
                            maxLines: null,
                            keyboardType: TextInputType.multiline,
                            decoration: InputDecoration(
                              border: const OutlineInputBorder(),
                              filled: true,
                              fillColor: (!isReadOnly && widget.isManager) ? Colors.white : Colors.grey[200],
                              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                              hintText: (!isReadOnly && widget.isManager) ? '送り状番号や備考などを入力（改行可能）' : '',
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: isReadOnly ? Colors.grey[100] : Colors.white,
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
                                onPressed: isReadOnly ? null : _showAttachmentDialog,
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
                                      onPressed: isReadOnly ? null : () => _openAttachment(item.url, item.name),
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
                              onPressed: isReadOnly ? null : _onCancelPressed,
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
                              onPressed: isReadOnly ? null : updateOrder,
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
    return Padding(
      padding: const EdgeInsets.only(right: 8.0),
      child: Column(
        children: [
          Text(label, style: const TextStyle(fontSize: 12)),
          Checkbox(
            value: selectedTimeOptions.contains(label),
            onChanged: isReadOnly ? null : (v) => _toggleTimeOption(label),
          ),
        ],
      ),
    );
  }
}