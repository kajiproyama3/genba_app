import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:intl/intl.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:permission_handler/permission_handler.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:url_launcher/url_launcher.dart';
import 'helper/web_speech_helper.dart';
import 'helper/web_download_stub.dart'
    if (dart.library.html) 'helper/web_download_web.dart';
import 'edit_order_page.dart';
import 'edit_return_page.dart';
import 'edit_repair_page.dart';
import 'utils/date_time_format.dart';

typedef JsonMap = Map<String, dynamic>;
typedef JsonList = List<JsonMap>;

class _MessageAttachment {
  final String name;
  final String url;

  const _MessageAttachment({
    required this.name,
    required this.url,
  });
}

class MessagePage extends StatefulWidget {
  final String siteName;
  final String? inputUserName;
  final String? sourceType;
  final int? sourceId;
  final int? sourceSeq;
  final JsonMap? sourceData;

  const MessagePage({
    super.key,
    required this.siteName,
    this.inputUserName,
    this.sourceType,
    this.sourceId,
    this.sourceSeq,
    this.sourceData,
  });

  @override
  State<MessagePage> createState() => _MessagePageState();
}

class _MessagePageState extends State<MessagePage> {
  static const Color _attachmentIconColor = Color(0xFF66BB6A);

  final _supabase = Supabase.instance.client;
  final TextEditingController _messageController = TextEditingController();
  final FocusNode _messageFocusNode = FocusNode();
  DateTime _selectedDate = DateTime.now();
  JsonList _messages = [];
  bool _isLoading = false;
  late stt.SpeechToText _speech;
  bool _isListening = false;
  JsonMap? _latestSourceData;
  String _resolvedTrackingUrl = '';

  bool get _hasLinkedSource =>
      widget.sourceType != null &&
      widget.sourceType!.trim().isNotEmpty &&
      widget.sourceId != null;

  JsonMap get _effectiveSourceData =>
      _latestSourceData ?? widget.sourceData ?? {};

  @override
  void initState() {
    super.initState();
    _messageFocusNode.addListener(_onFocusChange);
    if (!kIsWeb) {
      _speech = stt.SpeechToText();
    }
    if (_hasLinkedSource) {
      _initLinkedSource();
    } else {
      _fetchMessages();
    }
  }

  Future<void> _initLinkedSource() async {
    await _fetchLatestSourceData();
    await _resolveSourceTrackingUrl();
  }

  Future<void> _fetchLatestSourceData() async {
    if (!_hasLinkedSource) return;
    final type = widget.sourceType!.trim();
    final int id = widget.sourceId!;

    try {
      String table = 'orders';
      if (type == 'return') {
        table = 'returns';
      } else if (type == 'repair') {
        table = 'repairs';
      }

      final row = await _supabase
          .from(table)
          .select()
          .eq('id', id)
          .maybeSingle();

      if (row != null && mounted) {
        setState(() {
          _latestSourceData = JsonMap.from(row);
        });
      }
    } catch (e) {
      debugPrint('元情報最新データ取得エラー: $e');
    }
  }

  bool _shouldMentionChatworkId(String cwId) {
    final trimmed = cwId.trim();
    if (trimmed.isEmpty) return false;
    if (trimmed.endsWith('999')) return false;
    return true;
  }

  void _onFocusChange() {
    if (!_messageFocusNode.hasFocus && _isListening) {
      _stopListening();
    }
  }

  void _stopListening() {
    if (kIsWeb) {
      WebSpeechHelper.stop();
    } else {
      _speech.stop();
    }
    if (mounted) {
      setState(() {
        _isListening = false;
      });
    }
  }

  @override
  void dispose() {
    _messageFocusNode.removeListener(_onFocusChange);
    _messageController.dispose();
    _messageFocusNode.dispose();
    super.dispose();
  }

  int? _parseInt(dynamic val) {
    if (val == null) return null;
    if (val is int) return val;
    return int.tryParse(val.toString());
  }

  List<String> _splitAttachmentField(dynamic raw) {
    if (raw == null) return const [];
    if (raw is List) {
      return raw
          .map((e) => e?.toString().trim() ?? '')
          .where((e) => e.isNotEmpty)
          .toList();
    }
    final text = raw.toString().trim();
    if (text.isEmpty) return const [];
    if (text.startsWith('[')) {
      try {
        final decoded = jsonDecode(text);
        if (decoded is List) {
          return decoded
              .map((e) => e?.toString().trim() ?? '')
              .where((e) => e.isNotEmpty)
              .toList();
        }
      } catch (_) {}
    }
    return text
        .split(RegExp(r'[\r\n]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
  }

  List<_MessageAttachment> _extractAttachments(JsonMap item) {
    final urls = _splitAttachmentField(item['attachment_url']);
    final names = _splitAttachmentField(item['attachment_name']);
    final count = urls.length > names.length ? urls.length : names.length;
    final list = <_MessageAttachment>[];

    for (int i = 0; i < count; i++) {
      final url = i < urls.length ? urls[i] : '';
      if (url.isEmpty) continue;
      String name = i < names.length ? names[i] : '';
      if (name.isEmpty) {
        final uri = Uri.tryParse(url);
        final lastSeg = uri?.pathSegments.isNotEmpty == true
            ? uri!.pathSegments.last
            : url;
        name = Uri.decodeComponent(lastSeg);
      }
      list.add(_MessageAttachment(name: name, url: url));
    }
    return list;
  }

  String _fileExtension(String name, String url) {
    final target = name.contains('.') ? name : (Uri.tryParse(url)?.path ?? url);
    final dotIndex = target.lastIndexOf('.');
    if (dotIndex < 0) return '';
    return target.substring(dotIndex).toLowerCase();
  }

  bool _canPreviewAttachment(String name, String url) {
    final ext = _fileExtension(name, url);
    const previewable = {
      '.png',
      '.jpg',
      '.jpeg',
      '.gif',
      '.webp',
      '.pdf',
    };
    return previewable.contains(ext);
  }

  bool _isImageAttachment(String name, String url) {
    final ext = _fileExtension(name, url);
    const images = {'.png', '.jpg', '.jpeg', '.gif', '.webp'};
    return images.contains(ext);
  }

  Future<void> _showUnsupportedPreviewDialog() async {
    if (!mounted) return;
    await showDialog<void>(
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
  }

  Future<void> _previewAttachment(_MessageAttachment att) async {
    if (!_canPreviewAttachment(att.name, att.url)) {
      await _showUnsupportedPreviewDialog();
      return;
    }

    if (_isImageAttachment(att.name, att.url)) {
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => Dialog(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        att.name,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: InteractiveViewer(
                  child: Image.network(
                    att.url,
                    fit: BoxFit.contain,
                    errorBuilder: (_, __, ___) => const Padding(
                      padding: EdgeInsets.all(24),
                      child: Text('プレビューを表示できませんでした。ダウンロードしてください。'),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
      return;
    }

    final uri = Uri.tryParse(att.url.trim());
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<void> _downloadAttachment(_MessageAttachment att) async {
    final safeName = att.name.trim().isNotEmpty ? att.name.trim() : 'download';

    if (kIsWeb) {
      final ext = _fileExtension(safeName, att.url);
      final downloaded = await downloadFileOnWeb(
        url: att.url,
        fileName: safeName,
        ext: ext,
      );
      if (downloaded) return;

      final sep = att.url.contains('?') ? '&' : '?';
      final downloadUri = Uri.parse('${att.url}${sep}download=${Uri.encodeComponent(safeName)}');
      await launchUrl(downloadUri, webOnlyWindowName: '_self');
      return;
    }

    final uri = Uri.tryParse(att.url.trim());
    if (uri != null) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  Widget _buildAttachmentTile(_MessageAttachment att) {
    return Container(
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFFF7F9FA),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: Colors.grey.shade300),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.description,
            color: _attachmentIconColor,
            size: 20,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              att.name,
              style: const TextStyle(fontSize: 13, color: Colors.black87),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          IconButton(
            tooltip: 'プレビュー',
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            icon: const Icon(
              Icons.visibility_outlined,
              color: _attachmentIconColor,
              size: 20,
            ),
            onPressed: () => _previewAttachment(att),
          ),
          const SizedBox(width: 4),
          IconButton(
            tooltip: 'ダウンロード',
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            icon: const Icon(
              Icons.download,
              color: _attachmentIconColor,
              size: 20,
            ),
            onPressed: () => _downloadAttachment(att),
          ),
        ],
      ),
    );
  }

  String _sourceTypeLabel(String? type) {
    switch (type) {
      case 'order':
        return '発注';
      case 'return':
        return '返却';
      case 'repair':
        return '故障/交換';
      default:
        return '';
    }
  }

  Color _sourceBadgeBackgroundColor(String? type) {
    switch (type) {
      case 'return':
        return const Color(0xFFFFF0F0);
      case 'repair':
        return const Color(0xFFFFFDE7);
      case 'order':
      default:
        return const Color(0xFFE8F0FE);
    }
  }

  Color _sourceBadgeBorderColor(String? type) {
    switch (type) {
      case 'return':
        return const Color(0xFFED6E44);
      case 'repair':
        return const Color(0xFFFFB74D);
      case 'order':
      default:
        return const Color(0xFF4499ED);
    }
  }

  Color _sourceCardBackgroundColor(String? type) {
    switch (type) {
      case 'return':
        return const Color(0xFFFFF0F0);
      case 'repair':
        return const Color(0xFFFFF3E0);
      case 'order':
      default:
        return const Color(0xFFE8F0FE);
    }
  }

  Color _sourceCardBorderColor(String? type) {
    switch (type) {
      case 'return':
        return const Color(0xFFEF9A9A);
      case 'repair':
        return const Color(0xFFFFCC80);
      case 'order':
      default:
        return const Color(0xFF90CAF9);
    }
  }

  String _extractShippingField(JsonMap data, List keys) {
    for (final key in keys) {
      final val = data[key];
      if (val != null && val.toString().trim().isNotEmpty) {
        return val.toString().trim();
      }
    }
    return '';
  }

  String _fallbackTrackingUrlByCarrier(String carrier) {
    final c = carrier.trim();
    if (c.contains('佐川')) return 'https://www.sagawa-exp.co.jp/howto-search/';
    if (c.contains('ヤマト') || c.contains('クロネコ')) {
      return 'https://toi.kuronekoyamato.co.jp/cgi-bin/tneko';
    }
    if (c.contains('日本郵便') || c.contains('ゆうパック')) {
      return 'https://trackings.post.japanpost.jp/services/srv/search/input';
    }
    if (c.contains('西濃') || c.contains('カンガルー')) {
      return 'https://track.seino.co.jp/kamotsu/GempyoNoInput.do';
    }
    if (c.contains('福山')) {
      return 'https://corp.fukutsu.co.jp/situation/tracking_no.html';
    }
    return '';
  }

  Future<void> _resolveSourceTrackingUrl() async {
    if (widget.sourceType != 'order') return;
    final data = _effectiveSourceData;
    final directUrl = _extractShippingField(data, ['tracking_url', 'shipping_url', 'url']);
    if (directUrl.isNotEmpty) {
      if (mounted) setState(() => _resolvedTrackingUrl = directUrl);
      return;
    }

    final carrier = _extractShippingField(data, [
      'carrier',
      'shipping_carrier',
      'shipping_company',
      'transport_company',
      'delivery_company',
    ]);
    if (carrier.isEmpty) return;

    try {
      final rows = await _supabase.from('shipping_companies').select();
      for (final rawRow in (rows as List)) {
        final row = JsonMap.from(rawRow as Map);
        final name = (row['name'] ?? row['company_name'] ?? row['carrier'] ?? '')
            .toString()
            .trim();
        if (name == carrier || (name.isNotEmpty && carrier.contains(name))) {
          final url = (row['tracking_url'] ?? row['url'] ?? row['search_url'] ?? '')
              .toString()
              .trim();
          if (url.isNotEmpty) {
            if (mounted) setState(() => _resolvedTrackingUrl = url);
            return;
          }
        }
      }
    } catch (e) {
      debugPrint('運送会社URL取得エラー: $e');
    }

    final fallback = _fallbackTrackingUrlByCarrier(carrier);
    if (mounted && fallback.isNotEmpty) {
      setState(() => _resolvedTrackingUrl = fallback);
    }
  }

  Future<void> _openMessageSourceRecord(JsonMap msg) async {
    final sourceType = msg['source_type']?.toString().trim();
    final int? sourceId = _parseInt(msg['source_id']);
    if (sourceType == null || sourceType.isEmpty || sourceId == null) return;

    try {
      if (sourceType == 'order') {
        final row = await _supabase.from('orders').select().eq('id', sourceId).maybeSingle();
        if (row == null || !mounted) return;
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => EditOrderPage(
              orderId: sourceId,
              isManager: false,
              inputUserName: widget.inputUserName,
              isReadOnly: row['operation_type'] == 'DELETE',
            ),
          ),
        );
      } else if (sourceType == 'return') {
        final row = await _supabase.from('returns').select().eq('id', sourceId).maybeSingle();
        if (row == null || !mounted) return;
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => EditReturnPage(
              returnData: JsonMap.from(row),
              isManager: false,
              inputUserName: widget.inputUserName,
              isReadOnly: row['operation_type'] == 'DELETE',
            ),
          ),
        );
      } else if (sourceType == 'repair') {
        final row = await _supabase.from('repairs').select().eq('id', sourceId).maybeSingle();
        if (row == null || !mounted) return;
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => EditRepairPage(
              repairData: JsonMap.from(row),
              isManager: false,
              inputUserName: widget.inputUserName,
              isReadOnly: row['operation_type'] == 'DELETE',
            ),
          ),
        );
      }
    } catch (e) {
      debugPrint('元情報遷移エラー: $e');
    }
  }

  Future<void> _fetchMessages() async {
    try {
      final response = await _supabase
          .from('messages')
          .select()
          .or('input_site.eq.${widget.siteName},site_name.eq.${widget.siteName},site_name.eq.全現場')
          .order('date', ascending: false);
      if (mounted) {
        final parsed = (response as List)
            .map((e) => JsonMap.from(e as Map))
            .toList();
        setState(() {
          _messages = parsed;
        });
      }
    } catch (e) {
      debugPrint('メッセージ取得エラー: $e');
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

  void _updateRecognizedText(String recognizedText, int initialStart, int initialEnd, String baseText) {
    final textBefore = baseText.substring(0, initialStart);
    final textAfter = baseText.substring(initialEnd);
    final newText = '$textBefore$recognizedText$textAfter';
    final newCursorPos = initialStart + recognizedText.length;
    _messageController.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(offset: newCursorPos),
    );
  }

  Future<void> _listen() async {
    _messageFocusNode.requestFocus();
    final currentText = _messageController.text;
    final selection = _messageController.selection;
    final start = selection.start >= 0 ? selection.start : currentText.length;
    final end = selection.end >= 0 ? selection.end : currentText.length;

    if (!_isListening) {
      if (kIsWeb) {
        setState(() => _isListening = true);
        WebSpeechHelper.start(
          onResult: (text) {
            if (mounted && _isListening) {
              setState(() {
                _updateRecognizedText(text, start, end, currentText);
              });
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
        onError: (_) {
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
            if (mounted && _isListening) {
              setState(() {
                _updateRecognizedText(val.recognizedWords, start, end, currentText);
              });
            }
          },
        );
      }
    } else {
      _stopListening();
    }
  }

  String _normalizeSiteName(String raw) {
    return raw
        .replaceAll(RegExp(r'[\r\n]+'), ' ')
        .replaceAll('\u3000', ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  Future<void> _sendMessageChatworkNotification({required String content}) async {
    final trimmedSiteName = widget.siteName.trim();
    if (trimmedSiteName.isEmpty) return;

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

    if (chatworkRoomId == null || chatworkRoomId.isEmpty) return;

    final targetSitesQuery = await _supabase
        .from('manager_target_sites')
        .select('manager_id, site_name');

    final normalizedMessageSite = _normalizeSiteName(trimmedSiteName);
    final matchedManagerIds = <int>{};
    for (final row in targetSitesQuery) {
      final rawTargetSite = row['site_name']?.toString() ?? '';
      final normalizedTargetSite = _normalizeSiteName(rawTargetSite);
      if (normalizedTargetSite == '全現場' || normalizedTargetSite == normalizedMessageSite) {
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
      final managersRes = await _supabase
          .from('messaging_managers')
          .select()
          .inFilter('id', matchedManagerIds.toList());
      matchedManagers = (managersRes as List)
          .map((e) => JsonMap.from(e as Map))
          .toList();
    }

    final mentionsBuffer = StringBuffer();
    final addedChatworkIds = <String>{};
    for (final mgr in matchedManagers) {
      final cwId = mgr['chatwork_id']?.toString().trim() ?? '';
      final mgrName = mgr['manager_name']?.toString().trim() ?? '';
      if (_shouldMentionChatworkId(cwId) && !addedChatworkIds.contains(cwId)) {
        addedChatworkIds.add(cwId);
        mentionsBuffer.writeln('[To:$cwId]メッセージ発信（$mgrName）');
      }
    }

    final String displayInputUser =
        (widget.inputUserName != null && widget.inputUserName!.trim().isNotEmpty)
            ? widget.inputUserName!.trim()
            : '未設定';

    final String sourceInfoLine = _hasLinkedSource
        ? "元情報：${_sourceTypeLabel(widget.sourceType)}（${widget.sourceSeq != null ? '${widget.siteName}-${widget.sourceSeq}' : widget.siteName}）\n"
        : "";

    final String chatMessage =
        "${mentionsBuffer.toString()}"
        "[info][title]メッセージ通知[/title]"
        "入力現場：${widget.siteName}\n"
        "入力者：$displayInputUser\n"
        "$sourceInfoLine"
        "メッセージ：$content\n"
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

  bool _hasTimeType(dynamic dueTimeType, String target) {
    if (dueTimeType == null) return false;
    final types = dueTimeType.toString().split(',').map((e) => e.trim()).toList();
    return types.contains(target);
  }

  String _formatTime(dynamic timeValue) {
    if (timeValue == null) return '--:--';
    final str = timeValue.toString().trim();
    if (str.isEmpty) return '--:--';
    if (str.length >= 5) return str.substring(0, 5);
    return str;
  }

  Widget _buildReadOnlyCheckbox(bool isChecked) {
    return Container(
      width: 20,
      height: 20,
      margin: const EdgeInsets.symmetric(vertical: 2),
      decoration: BoxDecoration(
        color: isChecked ? const Color(0xFF6750A4) : Colors.white,
        borderRadius: BorderRadius.circular(3),
        border: Border.all(
          color: isChecked ? const Color(0xFF6750A4) : Colors.grey.shade600,
          width: 2,
        ),
      ),
      child: isChecked
          ? const Icon(Icons.check, size: 15, color: Colors.white)
          : null,
    );
  }

  Widget _buildReadOnlyLabeledBox(String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.black87)),
        const SizedBox(height: 4),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: Colors.white.withOpacity(0.85),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: Colors.grey.shade500),
          ),
          child: Text(
            value,
            style: const TextStyle(fontSize: 14, color: Colors.black87),
          ),
        ),
      ],
    );
  }

  Widget _buildReadOnlyStatusButton(dynamic statusVal) {
    final int status = statusVal is int ? statusVal : 1;
    String buttonLabel;
    Color bgColor;

    if (status == 5) {
      buttonLabel = '発送完了しました';
      bgColor = const Color(0xFFE1BEE7);
    } else if (status == 3) {
      buttonLabel = '手配完了しました';
      bgColor = const Color(0xFFFFB300);
    } else {
      buttonLabel = '確認中';
      bgColor = Colors.white;
    }

    return Center(
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: Colors.black26),
        ),
        child: Text(
          buttonLabel,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.bold,
            color: Colors.black87,
          ),
        ),
      ),
    );
  }

  Widget _buildReadOnlySourceCard() {
    final data = _effectiveSourceData;
    final type = widget.sourceType;
    final label = _sourceTypeLabel(type);
    final site = data['site']?.toString() ?? widget.siteName;
    final seq = widget.sourceSeq ?? data['site_seq'] ?? data['return_seq'];
    final keyText = seq != null ? '$site -$seq' : site;
    final attachmentName = data['attachment_name']?.toString().trim() ?? '';

    final leaseItemText = data['lease_item']?.toString() ?? '';
    final bool isUnsureSale = data['is_unsure_sale'] == true;

    String firstDateLabel = '発注日';
    String firstDateVal = data['date']?.toString() ?? '未設定';
    String secondDateLabel = '希望納期';
    String secondDateVal = (data['due'] == null || data['due'].toString().trim().isEmpty)
        ? '未設定'
        : data['due'].toString();

    if (type == 'return') {
      firstDateLabel = '連絡日';
      firstDateVal = data['contact_date']?.toString() ?? '未設定';
      secondDateLabel = '返却希望日';
      secondDateVal = (data['end_date'] == null || data['end_date'].toString().trim().isEmpty)
          ? '未設定'
          : data['end_date'].toString();
    } else if (type == 'repair') {
      firstDateLabel = '連絡日';
      firstDateVal = data['contact_date']?.toString() ?? '未設定';
      secondDateLabel = '希望日';
      secondDateVal = (data['preferred_date'] == null || data['preferred_date'].toString().trim().isEmpty)
          ? '未設定'
          : data['preferred_date'].toString();
    }

    final carrier = _extractShippingField(data, [
      'carrier',
      'shipping_carrier',
      'shipping_company',
      'transport_company',
      'delivery_company',
    ]);
    final trackingUrl = _resolvedTrackingUrl.isNotEmpty
        ? _resolvedTrackingUrl
        : _extractShippingField(data, [
            'tracking_url',
            'shipping_url',
            'url',
          ]);
    final trackingNumber = _extractShippingField(data, [
      'tracking_number',
      'tracking_no',
      'slip_number',
      'invoice_number',
      'remarks',
    ]);

    return AbsorbPointer(
      absorbing: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: _sourceCardBackgroundColor(type),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: _sourceCardBorderColor(type),
            width: 1.5,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Flexible(
                  child: Text(
                    '元情報（$label・編集不可）',
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.black87),
                    softWrap: true,
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    keyText,
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.black87),
                    textAlign: TextAlign.right,
                    overflow: TextOverflow.ellipsis,
                    maxLines: 2,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            _buildReadOnlyLabeledBox(firstDateLabel, firstDateVal),
            const SizedBox(height: 12),
            _buildReadOnlyLabeledBox(secondDateLabel, secondDateVal),
            if (type == 'order') ...[
              const SizedBox(height: 12),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final t in ['朝一', '午前', '昼一', '午後', '終日可', '時刻指定']) ...[
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(t, style: const TextStyle(fontSize: 11, color: Colors.black87)),
                          const SizedBox(height: 2),
                          _buildReadOnlyCheckbox(_hasTimeType(data['due_time_type'], t)),
                        ],
                      ),
                      const SizedBox(width: 8),
                    ],
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('時刻', style: TextStyle(fontSize: 11, color: Colors.black87)),
                        const SizedBox(height: 4),
                        Text(
                          _formatTime(data['due_time']),
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.black87),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ] else if (type == 'return') ...[
              const SizedBox(height: 12),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final t in ['午前', '午後', '時刻指定']) ...[
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(t, style: const TextStyle(fontSize: 11, color: Colors.black87)),
                          const SizedBox(height: 2),
                          _buildReadOnlyCheckbox(_hasTimeType(data['due_time_type'], t)),
                        ],
                      ),
                      const SizedBox(width: 12),
                    ],
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('時刻', style: TextStyle(fontSize: 11, color: Colors.black87)),
                        const SizedBox(height: 4),
                        Text(
                          _formatTime(data['specified_time']),
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.black87),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                const Text('最短希望', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                const SizedBox(width: 8),
                _buildReadOnlyCheckbox(data['fast'] == true),
              ],
            ),
            const SizedBox(height: 12),
            _buildReadOnlyLabeledBox(
              type == 'repair' ? '品名・症状' : (type == 'order' ? '販売品名' : '品名'),
              data['item']?.toString() ?? '',
            ),
            if (type == 'order') ...[
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  const Expanded(
                    child: Text(
                      'リース品名 ：レンタルか販売で、悩んだら右の箱に☑を入れて下さい',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.black87),
                    ),
                  ),
                  const SizedBox(width: 8),
                  _buildReadOnlyCheckbox(isUnsureSale),
                ],
              ),
              const SizedBox(height: 4),
              _buildReadOnlyLabeledBox('リース品名', leaseItemText),
            ],
            const SizedBox(height: 12),
            _buildReadOnlyLabeledBox('場所', data['place']?.toString() ?? ''),
            const SizedBox(height: 12),
            if (type == 'order') ...[
              Row(
                children: [
                  const Text('取りに行く', style: TextStyle(fontSize: 13)),
                  const SizedBox(width: 6),
                  _buildReadOnlyCheckbox(data['pickup'] == true),
                  const SizedBox(width: 18),
                  const Text('配達', style: TextStyle(fontSize: 13)),
                  const SizedBox(width: 6),
                  _buildReadOnlyCheckbox(data['delivery'] == 'あり' || data['delivery'] == true),
                ],
              ),
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.9),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.grey.shade400),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('配送・追跡情報', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    _buildReadOnlyLabeledBox('運送会社', carrier.isNotEmpty ? carrier : '未設定'),
                    const SizedBox(height: 8),
                    _buildReadOnlyLabeledBox('追跡URL', trackingUrl.isNotEmpty ? trackingUrl : '未設定'),
                    const SizedBox(height: 8),
                    _buildReadOnlyLabeledBox('追跡番号・備考', trackingNumber.isNotEmpty ? trackingNumber : '未設定'),
                  ],
                ),
              ),
            ] else if (type == 'return') ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  Column(
                    children: [
                      const Text('現場引取', style: TextStyle(fontSize: 12)),
                      _buildReadOnlyCheckbox((data['site_pickup'] ?? data['pickup']) == true),
                    ],
                  ),
                  Column(
                    children: [
                      const Text('直接返却', style: TextStyle(fontSize: 12)),
                      _buildReadOnlyCheckbox(data['direct_return'] == true),
                    ],
                  ),
                  Column(
                    children: [
                      const Text('浜町', style: TextStyle(fontSize: 12)),
                      _buildReadOnlyCheckbox(data['hamacho'] == true),
                    ],
                  ),
                  Column(
                    children: [
                      const Text('大正', style: TextStyle(fontSize: 12)),
                      _buildReadOnlyCheckbox(data['taisho'] == true),
                    ],
                  ),
                ],
              ),
            ] else if (type == 'repair') ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  Column(
                    children: [
                      const Text('交換', style: TextStyle(fontSize: 12)),
                      _buildReadOnlyCheckbox(data['is_exchange'] == true),
                    ],
                  ),
                  Column(
                    children: [
                      const Text('現場修理', style: TextStyle(fontSize: 12)),
                      _buildReadOnlyCheckbox(data['is_repair'] == true),
                    ],
                  ),
                  Column(
                    children: [
                      const Text('返却', style: TextStyle(fontSize: 12)),
                      _buildReadOnlyCheckbox(data['is_return'] == true),
                    ],
                  ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.9),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.grey.shade400),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('添付ファイル', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 4),
                  Text(
                    attachmentName.isNotEmpty ? attachmentName : '添付ファイルなし',
                    style: const TextStyle(fontSize: 13, color: Colors.black54),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            _buildReadOnlyStatusButton(data['status']),
          ],
        ),
      ),
    );
  }

  Future<void> _submitMessage() async {
    if (_isListening) _stopListening();
    final content = _messageController.text.trim();
    if (content.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('メッセージを入力してください')),
      );
      return;
    }

    setState(() => _isLoading = true);
    try {
      final dateStr = DateFormat('yyyy-MM-dd').format(_selectedDate);
      final insertPayload = <String, dynamic>{
        'date': dateStr,
        'site_name': null,
        'input_site': widget.siteName,
        'content': content,
        'created_at': DateTime.now().toIso8601String(),
      };
      if (_hasLinkedSource) {
        insertPayload['source_type'] = widget.sourceType;
        insertPayload['source_id'] = widget.sourceId;
        if (widget.sourceSeq != null) {
          insertPayload['source_seq'] = widget.sourceSeq;
        }
      }

      await _supabase.from('messages').insert(insertPayload);
      await _sendMessageChatworkNotification(content: content);

      _messageController.clear();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('メッセージを登録しました')),
        );
        if (_hasLinkedSource) {
          Navigator.pop(context, true);
          return;
        }
      }
      _fetchMessages();
    } catch (e) {
      debugPrint('送信エラー: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('登録または通知に失敗しました: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dateFormatted = DateFormat('yyyy-MM-dd').format(_selectedDate);

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        title: Text('メッセージ入力（${widget.siteName}）'),
        backgroundColor: const Color(0xFFEFF5B8),
        centerTitle: true,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.black),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text('登録日：', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                const SizedBox(width: 8),
                InkWell(
                  onTap: () => _selectDate(context),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEFF5B8),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: Colors.black54),
                    ),
                    child: Text(
                      dateFormatted,
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            const Text('メッセージ入力', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.black),
              ),
              padding: const EdgeInsets.all(8.0),
              child: Stack(
                children: [
                  TextField(
                    controller: _messageController,
                    focusNode: _messageFocusNode,
                    maxLines: 4,
                    keyboardType: TextInputType.multiline,
                    decoration: const InputDecoration(
                      hintText: '例：急がないですが交換をお願いします。',
                      border: InputBorder.none,
                      contentPadding: EdgeInsets.only(right: 36, bottom: 24),
                    ),
                  ),
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: IconButton(
                      icon: Icon(
                        _isListening ? Icons.mic : Icons.mic_none,
                        color: _isListening ? Colors.red : Colors.grey[700],
                      ),
                      onPressed: _listen,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: SizedBox(
                width: 100,
                height: 38,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: Colors.black,
                    side: const BorderSide(color: Colors.black),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  onPressed: _isLoading ? null : _submitMessage,
                  child: _isLoading
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('入力', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                ),
              ),
            ),
            const SizedBox(height: 20),

            if (_hasLinkedSource) ...[
              const Text('元情報', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              _buildReadOnlySourceCard(),
            ] else ...[
              const Text('メッセージ', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              ListView.separated(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: _messages.length,
                separatorBuilder: (_, __) => const SizedBox(height: 10),
                itemBuilder: (context, index) {
                  final item = _messages[index];
                  final dateStr = item['date']?.toString() ?? '';
                  final createdAtRaw = item['created_at']?.toString();
                  final dateTimeDisplay = formatDateWithCreatedAtTime(
                    baseDateText: dateStr,
                    createdAtRaw: createdAtRaw,
                  );
                  final siteNameStr = item['site_name']?.toString() ?? '';
                  final inputSiteStr = item['input_site']?.toString() ?? '';
                  final adminNameStr = item['admin_name']?.toString().trim() ?? '';
                  final attachments = _extractAttachments(item);

                  final sourceType = item['source_type']?.toString().trim();
                  final int? sourceId = _parseInt(item['source_id']);
                  final int? sourceSeq = _parseInt(item['source_seq']);
                  final bool hasSource =
                      sourceType != null && sourceType.isNotEmpty && sourceId != null;

                  final String effectiveSite = inputSiteStr.isNotEmpty
                      ? inputSiteStr
                      : (siteNameStr.isNotEmpty ? siteNameStr : widget.siteName);
                  final String sourceKey = sourceSeq != null
                      ? '${_sourceTypeLabel(sourceType)}：$effectiveSite-$sourceSeq'
                      : '${_sourceTypeLabel(sourceType)}：$effectiveSite';

                  return Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.black),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Flexible(
                              child: Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                    '登録日：$dateTimeDisplay',
                                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                                  ),
                                  if (adminNameStr.isNotEmpty)
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFEFF5B8),
                                        borderRadius: BorderRadius.circular(4),
                                        border: Border.all(color: Colors.black38),
                                      ),
                                      child: Text(
                                        adminNameStr,
                                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            if (inputSiteStr.isNotEmpty)
                              Flexible(
                                child: Text(
                                  '入力現場：$inputSiteStr',
                                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                                  textAlign: TextAlign.right,
                                ),
                              )
                            else if (siteNameStr.isNotEmpty)
                              Flexible(
                                child: Text(
                                  '現場名：$siteNameStr',
                                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                                  textAlign: TextAlign.right,
                                ),
                              ),
                          ],
                        ),
                        if (hasSource) ...[
                          const SizedBox(height: 4),
                          Align(
                            alignment: Alignment.centerRight,
                            child: InkWell(
                              onTap: () => _openMessageSourceRecord(item),
                              borderRadius: BorderRadius.circular(4),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: _sourceBadgeBackgroundColor(sourceType),
                                  border: Border.all(
                                    color: _sourceBadgeBorderColor(sourceType),
                                    width: 1.4,
                                  ),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  '元情報：$sourceKey',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.black,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 6),
                        Text(
                          item['content'] ?? '',
                          style: const TextStyle(fontSize: 14),
                        ),
                        if (attachments.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          for (final att in attachments) _buildAttachmentTile(att),
                        ],
                      ],
                    ),
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}