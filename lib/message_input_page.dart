import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:permission_handler/permission_handler.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:file_picker/file_picker.dart';
import 'dart:io';

import 'message_edit_page.dart';
import 'edit_order_page.dart';
import 'edit_return_page.dart';
import 'edit_repair_page.dart';
import 'helper/web_speech_helper.dart';
import 'admin_session.dart';
import 'utils/date_time_format.dart';

class MessageInputPage extends StatefulWidget {
  final String? initialSiteName;
  final String? sourceType; // 'order' | 'return' | 'repair'
  final int? sourceId;
  final int? sourceSeq;
  final Map<String, dynamic>? sourceData;

  const MessageInputPage({
    super.key,
    this.initialSiteName,
    this.sourceType,
    this.sourceId,
    this.sourceSeq,
    this.sourceData,
  });

  @override
  State<MessageInputPage> createState() => _MessageInputPageState();
}

class _MessageInputPageState extends State<MessageInputPage> {
  // ★ 既存機能（注文・返却・故障交換）と共通の上限設定
  static const int maxFileSizeMB = 100;
  static const int maxAttachmentCount = 10;

  final _supabase = Supabase.instance.client;
  final TextEditingController _messageController = TextEditingController();
  final FocusNode _messageFocusNode = FocusNode();

  List<String> _siteList = [];
  Set<String> _deletedSiteNames = {};
  String? _selectedSite;
  bool _isAllSites = false;

  DateTime? _selectedDate;
  List _rawMessagesList = [];
  bool _isLoading = true;

  // ★ 複数添付ファイル保持リスト
  final List<PlatformFile> _selectedFiles = [];
  bool _isUploading = false;

  Map<String, dynamic>? _latestSourceData;
  String _resolvedTrackingUrl = '';

  late stt.SpeechToText _speech;
  bool _isListening = false;

  bool get _hasLinkedSource =>
      widget.sourceType != null &&
      widget.sourceType!.trim().isNotEmpty &&
      widget.sourceId != null;

  Map<String, dynamic> get _effectiveSourceData =>
      _latestSourceData ?? widget.sourceData ?? {};

  @override
  void initState() {
    super.initState();
    _messageFocusNode.addListener(_onFocusChange);

    if (!kIsWeb) {
      _speech = stt.SpeechToText();
    }
    _initData();
  }

  void _onFocusChange() {
    if (!_messageFocusNode.hasFocus && _isListening) {
      if (kIsWeb) {
        WebSpeechHelper.stop();
      } else {
        _speech.stop();
      }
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

  Future<void> _pickAttachmentFiles() async {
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
        int actualSize = file.size;
        if (!kIsWeb && actualSize <= 0 && file.path != null) {
          try {
            actualSize = await File(file.path!).length();
          } catch (_) {}
        }

        if (actualSize > maxBytes) {
          oversizedNames.add(file.name);
          if (!kIsWeb && file.path != null) {
            try {
              final cachedFile = File(file.path!);
              if (await cachedFile.exists()) {
                await cachedFile.delete();
              }
            } catch (_) {}
          }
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

  void _removeAttachmentAt(int index) {
    setState(() {
      _selectedFiles.removeAt(index);
    });
  }

  Future<Map<String, String?>> _uploadAllSelectedFiles() async {
    final List<String> uploadedUrls = [];
    final List<String> uploadedNames = [];

    for (int i = 0; i < _selectedFiles.length; i++) {
      final file = _selectedFiles[i];
      final extension = file.name.contains('.') ? file.name.split('.').last : '';
      final safeFileName =
          '${DateTime.now().millisecondsSinceEpoch}_${i}_file${extension.isNotEmpty ? '.$extension' : ''}';
      final storagePath = 'messages/$safeFileName';

      if (kIsWeb) {
        if (file.bytes == null) continue;
        await _supabase.storage.from('attachments').uploadBinary(storagePath, file.bytes!);
      } else {
        if (file.bytes != null) {
          await _supabase.storage.from('attachments').uploadBinary(storagePath, file.bytes!);
        } else if (file.path != null) {
          await _supabase.storage.from('attachments').upload(storagePath, File(file.path!));
        } else {
          continue;
        }
      }

      final publicUrl = _supabase.storage.from('attachments').getPublicUrl(storagePath);
      uploadedUrls.add(publicUrl);
      uploadedNames.add(file.name);
    }

    return {
      'url': uploadedUrls.isNotEmpty ? uploadedUrls.join('\n') : null,
      'name': uploadedNames.isNotEmpty ? uploadedNames.join('\n') : null,
    };
  }

  Widget _buildAttachmentSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_selectedFiles.isNotEmpty)
          ...List.generate(_selectedFiles.length, (index) {
            final file = _selectedFiles[index];
            final sizeMb = (file.size / 1024 / 1024).toStringAsFixed(2);
            return Container(
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.green.shade300),
              ),
              child: Row(
                children: [
                  const Icon(Icons.insert_drive_file, color: Color(0xFF009856), size: 20),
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
        Row(
          children: [
            OutlinedButton.icon(
              onPressed: (_isUploading || _selectedFiles.length >= maxAttachmentCount)
                  ? null
                  : _pickAttachmentFiles,
              icon: const Icon(Icons.attach_file, size: 18),
              label: const Text('添付'),
              style: OutlinedButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: Colors.black,
                side: const BorderSide(color: Colors.black),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                _selectedFiles.isEmpty
                    ? '添付ファイルなし（最大$maxAttachmentCount個・1個${maxFileSizeMB}MB）'
                    : '${_selectedFiles.length} / $maxAttachmentCount 件選択中',
                style: const TextStyle(fontSize: 12, color: Colors.black54),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// 一覧表示用：受注一覧と同様の「添付：ファイル名」テキストのみ
  Widget _buildPlainAttachmentList(Map<String, dynamic> msg) {
    final rawNames = msg['attachment_name']?.toString() ?? '';
    final names = rawNames
        .split('\n')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();

    if (names.isEmpty) {
      final rawUrls = msg['attachment_url']?.toString() ?? '';
      final urlCount = rawUrls
          .split('\n')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .length;
      if (urlCount == 0) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text(
          '添付：$urlCount件',
          style: const TextStyle(fontSize: 13, color: Colors.black87, height: 1.4),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Text(
        '添付：${names.join('\n')}',
        style: const TextStyle(fontSize: 13, color: Colors.black87, height: 1.4),
      ),
    );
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
          _latestSourceData = Map<String, dynamic>.from(row);
        });
      }
    } catch (e) {
      debugPrint('元情報最新データ取得エラー: $e');
    }
  }

  Future<void> _initData() async {
    await _fetchSites();
    if (_hasLinkedSource) {
      await _fetchLatestSourceData();
      if (widget.sourceType == 'order') {
        await _resolveSourceTrackingUrl();
      }
      if (mounted) {
        setState(() => _isLoading = false);
      }
    } else {
      await _fetchMessages();
    }
  }

  String _extractShippingField(Map<String, dynamic> data, List<String> keys) {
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
    if (c.contains('佐川')) {
      return 'https://www.sagawa-exp.co.jp/howto-search/';
    }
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
    final data = _effectiveSourceData;
    final directUrl = _extractShippingField(data, [
      'tracking_url',
      'shipping_url',
      'url',
    ]);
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
    if (carrier.isEmpty) {
      if (mounted) setState(() => _resolvedTrackingUrl = '');
      return;
    }

    try {
      final rows = await _supabase.from('shipping_companies').select();
      for (final rawRow in (rows as List)) {
        final row = Map<String, dynamic>.from(rawRow as Map);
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
    if (mounted) {
      setState(() => _resolvedTrackingUrl = fallback);
    }
  }

  Future<void> _openMessageSourceRecord(Map<String, dynamic> msg) async {
    final sourceType = msg['source_type']?.toString().trim();
    final int? sourceId = _parseInt(msg['source_id']);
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

  Future<void> _fetchSites() async {
    try {
      final res = await _supabase
          .from('sites')
          .select('name, is_deleted')
          .order('id', ascending: true);

      final data = res as List<dynamic>;
      if (mounted) {
        setState(() {
          _siteList = data
              .where((e) => e['is_deleted'] != true)
              .map((e) => e['name'].toString())
              .toList();

          _deletedSiteNames = data
              .where((e) => e['is_deleted'] == true)
              .map((e) => e['name'].toString())
              .toSet();

          final initSite = widget.initialSiteName?.trim();
          if (initSite != null && initSite.isNotEmpty) {
            if (!_siteList.contains(initSite)) {
              _siteList.insert(0, initSite);
            }
            _selectedSite = initSite;
            _isAllSites = false;
          } else if (_siteList.isNotEmpty && _selectedSite == null) {
            _selectedSite = _siteList.first;
          }
        });
      }
    } catch (e) {
      debugPrint('現場名取得エラー: $e');
    }
  }

  Future<void> _fetchMessages() async {
    setState(() => _isLoading = true);
    try {
      final res = await _supabase
          .from('messages')
          .select()
          .order('date', ascending: false)
          .order('created_at', ascending: false);

      if (mounted) {
        setState(() {
          _rawMessagesList = res as List;
          _isLoading = false;
        });
      }
    } catch (e) {
      debugPrint('メッセージ取得エラー: $e');
      if (mounted) setState(() => _isLoading = false);
    }
  }

  List get _filteredMessages {
    return _rawMessagesList.where((rawMsg) {
      final msg = Map<String, dynamic>.from(rawMsg as Map);
      final siteName = msg['site_name']?.toString();
      final inputSite = msg['input_site']?.toString();

      bool matchSite = false;

      if (_isAllSites) {
        final isSiteDeleted = (siteName != null && _deletedSiteNames.contains(siteName));
        final isInputSiteDeleted = (inputSite != null && _deletedSiteNames.contains(inputSite));

        if (!isSiteDeleted && !isInputSiteDeleted) {
          matchSite = true;
        }
      } else if (_selectedSite != null) {
        final isSameSite = (siteName == _selectedSite || inputSite == _selectedSite);
        final isAllSiteMsg = (siteName == '全現場');

        if (isSameSite || isAllSiteMsg) {
          matchSite = true;
        }
      }

      bool matchDate = true;
      if (_selectedDate != null) {
        final msgDateStr = msg['date']?.toString();
        final selectedDateStr =
            "${_selectedDate!.year}-${_selectedDate!.month.toString().padLeft(2, '0')}-${_selectedDate!.day.toString().padLeft(2, '0')}";
        matchDate = (msgDateStr == selectedDateStr);
      }

      return matchSite && matchDate;
    }).toList();
  }

  Future<void> _selectDate(BuildContext context) async {
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate ?? DateTime.now(),
      firstDate: DateTime(2020),
      lastDate: DateTime(2030),
      locale: const Locale('ja', 'JP'),
    );
    if (picked != null) {
      setState(() {
        _selectedDate = picked;
      });
    }
  }

  void _insertTextAtCursor(String insertedText, int start, int end, String baseText) {
    final textBefore = baseText.substring(0, start);
    final textAfter = baseText.substring(end);
    final newText = '$textBefore$insertedText$textAfter';
    final newCursorPos = start + insertedText.length;

    _messageController.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(offset: newCursorPos),
    );
  }

  void _listen() async {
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
            if (mounted) {
              setState(() {
                _insertTextAtCursor(text, start, end, currentText);
              });
            }
          },
          onError: (err) {
            if (mounted) {
              setState(() => _isListening = false);
            }
          },
        );
        return;
      }

      var status = await Permission.microphone.status;
      if (!status.isGranted) {
        status = await Permission.microphone.request();
        if (!status.isGranted) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text("マイクの利用許可が得られませんでした。端末の設定から許可してください。")),
            );
          }
          return;
        }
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
            setState(() {
              _insertTextAtCursor(val.recognizedWords, start, end, currentText);
            });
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

  Future<String> _buildDynamicChatworkMentions(String targetSite) async {
    final targetSitesQuery = await _supabase
        .from('manager_target_sites')
        .select('manager_id, site_name');

    final normalizedTargetSite = _normalizeSiteName(targetSite);
    final Set<int> matchedManagerIds = {};
    for (final row in targetSitesQuery) {
      final rawTargetSite = row['site_name']?.toString() ?? '';
      final normalizedRowSite = _normalizeSiteName(rawTargetSite);
      if (normalizedRowSite == '全現場' ||
          normalizedTargetSite == '全現場' ||
          normalizedRowSite == normalizedTargetSite) {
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
        mentionsBuffer.writeln('[To:$cwId]メッセージ発信（$mgrName）');
      }
    }

    return mentionsBuffer.toString();
  }

  String _sourceTypeLabel(String? type) {
    switch (type) {
      case 'order':
        return '受注';
      case 'return':
        return '返却';
      case 'repair':
        return '故障/交換依頼';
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

  bool _hasTimeType(dynamic dueTimeType, String target) {
    if (dueTimeType == null) return false;
    final types = dueTimeType.toString().split(',').map((e) => e.trim()).toList();
    return types.contains(target);
  }

  String _formatTime(dynamic timeValue) {
    if (timeValue == null) return '--:--';
    final str = timeValue.toString().trim();
    if (str.isEmpty || str == 'EMPTY') return '--:--';
    if (str.length >= 5) return str.substring(0, 5);
    return str;
  }

  Widget _buildCopyableText(
    String text, {
    TextStyle? style,
    TextAlign? textAlign,
    int? maxLines,
  }) {
    return SelectableText(
      text,
      style: style,
      textAlign: textAlign,
      maxLines: maxLines,
      contextMenuBuilder: (context, editableTextState) {
        return AdaptiveTextSelectionToolbar.buttonItems(
          anchors: editableTextState.contextMenuAnchors,
          buttonItems: editableTextState.contextMenuButtonItems
              .where((item) => item.type == ContextMenuButtonType.copy)
              .toList(),
        );
      },
    );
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

  Widget _buildReadOnlyLabeledBox(String label, String value, {Widget? trailingIcon}) {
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
          child: Row(
            children: [
              Expanded(
                child: Text(
                  value,
                  style: const TextStyle(fontSize: 14, color: Colors.black87),
                ),
              ),
              if (trailingIcon != null) ...[
                const SizedBox(width: 8),
                trailingIcon,
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildReadOnlyStatusButton(dynamic statusVal) {
    final int status = statusVal is int ? statusVal : 1;
    String buttonLabel;
    Color bgColor;
    Color textColor;

    if (status == 5 && widget.sourceType == 'order') {
      buttonLabel = '発送完了しました';
      bgColor = const Color(0xFFE1BEE7);
      textColor = Colors.black;
    } else if (status == 3) {
      buttonLabel = '手配完了しました';
      bgColor = widget.sourceType == 'repair' ? Colors.yellow : const Color(0xFFFFB300);
      textColor = Colors.black;
    } else {
      buttonLabel = '確認中';
      bgColor = Colors.white;
      textColor = Colors.black87;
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
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.bold,
            color: textColor,
          ),
        ),
      ),
    );
  }

  Widget _buildRepairSourceContent(Map<String, dynamic> data) {
    final contactDate = (data['contact_date'] == null || data['contact_date'].toString().trim().isEmpty)
        ? '未設定'
        : data['contact_date'].toString();
    final preferredDate = (data['preferred_date'] == null || data['preferred_date'].toString().trim().isEmpty)
        ? '未設定'
        : data['preferred_date'].toString();
    final attachmentName = data['attachment_name']?.toString().trim() ?? '';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildReadOnlyLabeledBox('連絡日', contactDate),
        const SizedBox(height: 12),
        _buildReadOnlyLabeledBox('希望日', preferredDate),
        const SizedBox(height: 12),
        Row(
          children: [
            const Text('最短希望', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
            const SizedBox(width: 8),
            _buildReadOnlyCheckbox(data['fast'] == true),
          ],
        ),
        const SizedBox(height: 12),
        _buildReadOnlyLabeledBox('品名・症状', data['item']?.toString() ?? ''),
        const SizedBox(height: 12),
        _buildReadOnlyLabeledBox('場所', data['place']?.toString() ?? ''),
        const SizedBox(height: 14),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: [
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('交換', style: TextStyle(fontSize: 13)),
                const SizedBox(height: 2),
                _buildReadOnlyCheckbox(data['is_exchange'] == true),
              ],
            ),
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('現場修理', style: TextStyle(fontSize: 13)),
                const SizedBox(height: 2),
                _buildReadOnlyCheckbox(data['is_repair'] == true),
              ],
            ),
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('返却', style: TextStyle(fontSize: 13)),
                const SizedBox(height: 2),
                _buildReadOnlyCheckbox(data['is_return'] == true),
              ],
            ),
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
    );
  }

  Widget _buildReturnSourceContent(Map<String, dynamic> data) {
    final contactDate = (data['contact_date'] == null || data['contact_date'].toString().trim().isEmpty)
        ? '未設定'
        : data['contact_date'].toString();
    final endDate = (data['end_date'] == null || data['end_date'].toString().trim().isEmpty)
        ? '未設定'
        : data['end_date'].toString();
    final attachmentName = data['attachment_name']?.toString().trim() ?? '';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildReadOnlyLabeledBox('連絡日', contactDate),
        const SizedBox(height: 12),
        _buildReadOnlyLabeledBox('返却希望日', endDate),
        const SizedBox(height: 12),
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
            spacing: 16,
            runSpacing: 8,
            children: [
              for (final t in ['午前', '午後', '時刻指定'])
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(t, style: const TextStyle(fontSize: 12, color: Colors.black87)),
                    const SizedBox(height: 2),
                    _buildReadOnlyCheckbox(_hasTimeType(data['due_time_type'], t)),
                  ],
                ),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('時刻', style: TextStyle(fontSize: 12, color: Colors.black87)),
                  const SizedBox(height: 4),
                  Text(
                    _formatTime(data['specified_time']),
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.black87),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            const Text('最短希望', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
            const SizedBox(width: 8),
            _buildReadOnlyCheckbox(data['fast'] == true),
          ],
        ),
        const SizedBox(height: 12),
        _buildReadOnlyLabeledBox('品名', data['item']?.toString() ?? ''),
        const SizedBox(height: 12),
        _buildReadOnlyLabeledBox('場所', data['place']?.toString() ?? ''),
        const SizedBox(height: 14),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: [
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('現場引取', style: TextStyle(fontSize: 13)),
                const SizedBox(height: 2),
                _buildReadOnlyCheckbox(data['site_pickup'] == true || data['pickup'] == true),
              ],
            ),
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('直接返却', style: TextStyle(fontSize: 13)),
                const SizedBox(height: 2),
                _buildReadOnlyCheckbox(data['direct_return'] == true),
              ],
            ),
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('浜町', style: TextStyle(fontSize: 13)),
                const SizedBox(height: 2),
                _buildReadOnlyCheckbox(data['hamacho'] == true),
              ],
            ),
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('大正', style: TextStyle(fontSize: 13)),
                const SizedBox(height: 2),
                _buildReadOnlyCheckbox(data['taisho'] == true),
              ],
            ),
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
    );
  }

  Widget _buildOrderSourceContent(Map<String, dynamic> data) {
    final firstDateVal = data['date']?.toString() ?? '未設定';
    final secondDateVal = (data['due'] == null || data['due'].toString().trim().isEmpty)
        ? '未設定'
        : data['due'].toString();

    final leaseItemText = data['lease_item']?.toString() ?? '';
    final bool isUnsureSale = data['is_unsure_sale'] == true;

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
    final attachmentName = data['attachment_name']?.toString().trim() ?? '';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildReadOnlyLabeledBox('発注日', firstDateVal),
        const SizedBox(height: 12),
        _buildReadOnlyLabeledBox('希望納期', secondDateVal),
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
          '販売品名',
          data['item']?.toString() ?? '',
          trailingIcon: Icon(Icons.mic_none, size: 18, color: Colors.grey.shade600),
        ),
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
        _buildReadOnlyLabeledBox(
          'リース品名',
          leaseItemText,
          trailingIcon: Icon(Icons.mic_none, size: 18, color: Colors.grey.shade600),
        ),
        const SizedBox(height: 12),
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
        const SizedBox(height: 12),
        _buildReadOnlyLabeledBox('場所', data['place']?.toString() ?? ''),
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
    );
  }

  Widget _buildReadOnlySourceCard() {
    final data = _effectiveSourceData;
    final label = _sourceTypeLabel(widget.sourceType);
    final site = data['site']?.toString() ?? widget.initialSiteName ?? '未設定';
    final seq = widget.sourceSeq ?? data['site_seq'] ?? data['return_seq'];
    final keyText = seq != null ? '$site -$seq' : site;

    Widget content;
    if (widget.sourceType == 'repair') {
      content = _buildRepairSourceContent(data);
    } else if (widget.sourceType == 'return') {
      content = _buildReturnSourceContent(data);
    } else {
      content = _buildOrderSourceContent(data);
    }

    return AbsorbPointer(
      absorbing: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: _sourceCardBackgroundColor(widget.sourceType),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: _sourceCardBorderColor(widget.sourceType),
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
            content,
          ],
        ),
      ),
    );
  }

  Future<void> _saveMessage() async {
    final content = _messageController.text.trim();
    if (content.isEmpty && _selectedFiles.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('メッセージまたは添付ファイルを入力してください')),
      );
      return;
    }

    setState(() => _isUploading = true);
    final siteName = _isAllSites ? '全現場' : (_selectedSite ?? '全現場');
    final targetDate = _selectedDate ?? DateTime.now();
    final dateStr =
        "${targetDate.year}-${targetDate.month.toString().padLeft(2, '0')}-${targetDate.day.toString().padLeft(2, '0')}";
    final adminName = AdminSession().currentAdminName;

    try {
      final uploaded = await _uploadAllSelectedFiles();
      final String? attachmentUrl = uploaded['url'];
      final String? attachmentName = uploaded['name'];

      final Map<String, dynamic> insertPayload = {
        'site_name': siteName,
        'date': dateStr,
        'content': content,
        'admin_name': adminName,
        'attachment_url': attachmentUrl,
        'attachment_name': attachmentName,
      };
      if (_hasLinkedSource) {
        insertPayload['source_type'] = widget.sourceType;
        insertPayload['source_id'] = widget.sourceId;
        if (widget.sourceSeq != null) {
          insertPayload['source_seq'] = widget.sourceSeq;
        }
      }

      await _supabase.from('messages').insert(insertPayload);

      final String chatworkMentions = await _buildDynamicChatworkMentions(siteName);
      final String sourceInfoLine = _hasLinkedSource
          ? "元情報：${_sourceTypeLabel(widget.sourceType)}（${widget.sourceSeq != null ? '$siteName-${widget.sourceSeq}' : siteName}）\n"
          : "";
      final String attachmentLine = (attachmentName != null && attachmentName.isNotEmpty)
          ? "添付ファイル：\n$attachmentName\n"
          : "";
      final String chatMessage =
          "$chatworkMentions"
          "[info][title]メッセージ通知（管理者入力）[/title]"
          "送信者：${adminName ?? '管理者'}\n"
          "対象現場：$siteName\n"
          "$sourceInfoLine"
          "メッセージ：$content\n"
          "$attachmentLine"
          "[/info]";

      if (siteName == '全現場') {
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
        final String? chatworkRoomId = await _resolveChatworkRoomId(siteName);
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
          debugPrint('Chatwork roomID未設定のため送信をスキップしました（現場: $siteName）');
        }
      }

      _messageController.clear();
      setState(() {
        _selectedFiles.clear();
        _isUploading = false;
      });
      FocusScope.of(context).unfocus();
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
      debugPrint('登録エラー: $e');
      if (mounted) {
        setState(() => _isUploading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('登録または通知に失敗しました: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final dateFormatted = _selectedDate == null
        ? '全日付'
        : "${_selectedDate!.year}/${_selectedDate!.month.toString().padLeft(2, '0')}/${_selectedDate!.day.toString().padLeft(2, '0')}";
    final displayMessages = _filteredMessages;

    return Scaffold(
      appBar: AppBar(
        title: const Text('管理者画面\nメッセージ編集', textAlign: TextAlign.center, style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
        backgroundColor: const Color(0xFF009856),
        centerTitle: true,
        toolbarHeight: 70,
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.only(
                left: 16.0,
                top: 16.0,
                right: 16.0,
                bottom: 16.0,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 現場名選択セクション（スマホ・大文字でも潰れないレイアウト）
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        '現場名：',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                      ),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: _isAllSites ? Colors.amber : const Color(0xFFEFF5B8),
                          foregroundColor: Colors.black,
                          side: const BorderSide(color: Colors.black),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                        ),
                        onPressed: () {
                          setState(() {
                            _isAllSites = !_isAllSites;
                          });
                        },
                        child: const Text(
                          '全現場',
                          style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Opacity(
                    opacity: _isAllSites ? 0.4 : 1.0,
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        border: Border.all(color: Colors.black),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: _selectedSite,
                          isExpanded: true,
                          onChanged: _isAllSites
                              ? null
                              : (val) {
                                  setState(() {
                                    _selectedSite = val;
                                  });
                                },
                          items: _siteList.map((site) {
                            return DropdownMenuItem(
                              value: site,
                              child: Text(
                                site,
                                overflow: TextOverflow.ellipsis,
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      const Text('登録日：', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                      const SizedBox(width: 8),
                      OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          backgroundColor: const Color(0xFFEFF5B8),
                          foregroundColor: Colors.black,
                          side: const BorderSide(color: Colors.black),
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        onPressed: () => _selectDate(context),
                        child: Text(
                          dateFormatted,
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                        ),
                      ),
                      if (_selectedDate != null) ...[
                        const SizedBox(width: 8),
                        TextButton(
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: () {
                            setState(() {
                              _selectedDate = null;
                            });
                          },
                          child: const Text('クリア', style: TextStyle(color: Colors.red, fontWeight: FontWeight.bold)),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 20),
                  const Text('メッセージ入力', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  Container(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.black),
                    ),
                    padding: const EdgeInsets.all(8.0),
                    child: Stack(
                      children: [
                        TextField(
                          controller: _messageController,
                          focusNode: _messageFocusNode,
                          keyboardType: TextInputType.multiline,
                          maxLines: null,
                          minLines: 4,
                          decoration: const InputDecoration(
                            border: InputBorder.none,
                            hintText: '例：安全帯の点検を毎朝実施してください。',
                          ),
                        ),
                        Positioned(
                          right: 0,
                          bottom: 0,
                          child: IconButton(
                            icon: Icon(_isListening ? Icons.mic : Icons.mic_none, color: _isListening ? Colors.red : Colors.grey[700]),
                            onPressed: _listen,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  _buildAttachmentSection(),
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerRight,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: Colors.black,
                        side: const BorderSide(color: Colors.black),
                        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      onPressed: _isUploading ? null : _saveMessage,
                      child: _isUploading
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('入力', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                    ),
                  ),
                  const SizedBox(height: 20),
                  if (_hasLinkedSource) ...[
                    const Text('元情報', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    _buildReadOnlySourceCard(),
                  ] else ...[
                    const Text('メッセージ編集', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    displayMessages.isEmpty
                        ? const Center(
                            child: Padding(
                              padding: EdgeInsets.all(24.0),
                              child: Text('該当するメッセージはありません', style: TextStyle(color: Colors.grey)),
                            ),
                          )
                        : ListView.builder(
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            itemCount: displayMessages.length,
                            itemBuilder: (context, index) {
                              final msg = Map<String, dynamic>.from(displayMessages[index] as Map);
                              final siteName = msg['site_name']?.toString();
                              final inputSite = msg['input_site']?.toString();
                              final hasInputSite = (inputSite != null && inputSite.isNotEmpty);

                              final dateStr = msg['date']?.toString() ?? '';
                              final createdAtRaw = msg['created_at']?.toString();
                              final dateTimeDisplay = formatDateWithCreatedAtTime(
                                baseDateText: dateStr,
                                createdAtRaw: createdAtRaw,
                              );

                              final sourceType = msg['source_type']?.toString().trim();
                              final int? sourceId = _parseInt(msg['source_id']);
                              final int? sourceSeq = _parseInt(msg['source_seq']);
                              final hasSource = sourceType != null &&
                                  sourceType.isNotEmpty &&
                                  sourceId != null;
                              final effectiveSite = (inputSite != null && inputSite.isNotEmpty)
                                  ? inputSite
                                  : (siteName ?? '');
                              final sourceKeyText = sourceSeq != null
                                  ? '${_sourceTypeLabel(sourceType)}：$effectiveSite-$sourceSeq'
                                  : '${_sourceTypeLabel(sourceType)}：$effectiveSite';

                              return Container(
                                margin: const EdgeInsets.only(bottom: 12),
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: Colors.black),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Wrap(
                                      alignment: WrapAlignment.spaceBetween,
                                      crossAxisAlignment: WrapCrossAlignment.center,
                                      spacing: 8,
                                      runSpacing: 4,
                                      children: [
                                        _buildCopyableText(
                                          '登録日：$dateTimeDisplay',
                                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                          maxLines: 1,
                                        ),
                                        if (hasInputSite)
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFFFFDE7),
                                              border: Border.all(color: Colors.black),
                                              borderRadius: BorderRadius.circular(4),
                                            ),
                                            child: _buildCopyableText(
                                              '入力現場：$inputSite',
                                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                              maxLines: 1,
                                            ),
                                          )
                                        else
                                          _buildCopyableText(
                                            '現場名：${siteName ?? '全現場'}',
                                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                            maxLines: 1,
                                          ),
                                      ],
                                    ),
                                    if (hasSource) ...[
                                      const SizedBox(height: 4),
                                      Align(
                                        alignment: Alignment.centerRight,
                                        child: MouseRegion(
                                          cursor: SystemMouseCursors.click,
                                          child: InkWell(
                                            onTap: () => _openMessageSourceRecord(msg),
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
                                              child: _buildCopyableText(
                                                '元情報：$sourceKeyText',
                                                style: const TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.bold,
                                                  color: Colors.black,
                                                ),
                                                maxLines: 1,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                    const SizedBox(height: 6),
                                    _buildCopyableText(
                                      msg['content']?.toString() ?? '',
                                      style: const TextStyle(fontSize: 14, height: 1.3),
                                    ),
                                    // ★ 一覧表示はプレビュー・ダウンロード無しのテキストのみ
                                    _buildPlainAttachmentList(msg),
                                    const SizedBox(height: 6),
                                    Align(
                                      alignment: Alignment.centerRight,
                                      child: ElevatedButton(
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: Colors.white,
                                          foregroundColor: Colors.purple,
                                          side: const BorderSide(color: Colors.purple),
                                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                                          minimumSize: Size.zero,
                                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                        ),
                                        onPressed: () {
                                          Navigator.push(
                                            context,
                                            MaterialPageRoute(
                                              builder: (_) => MessageEditPage(messageData: msg),
                                            ),
                                          );
                                        },
                                        child: const Text('編集', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                                      ),
                                    ),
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