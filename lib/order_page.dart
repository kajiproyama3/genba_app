import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:uuid/uuid.dart';
import 'package:http/http.dart' as http;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:file_picker/file_picker.dart';
import 'dart:convert';
import 'dart:io';

import 'helper/web_speech_helper.dart';

typedef JsonMap = Map<String, dynamic>;
typedef JsonList = List<JsonMap>;

class OrderPage extends StatefulWidget {
  final String siteName;
  final String? inputUserName;

  const OrderPage({
    super.key,
    required this.siteName,
    this.inputUserName,
  });

  @override
  State<OrderPage> createState() => _OrderPageState();
}

class _OrderPageState extends State<OrderPage> {
  // ★ 裏側の上限設定（1ファイル100MBまで、最大10個まで）
  static const int maxFileSizeMB = 100;
  static const int maxAttachmentCount = 10;

  DateTime? orderDate;
  DateTime? dueDate;

  bool isFast = false;
  bool isPickup = false;
  bool isDelivery = false;
  bool isUnsureSale = false;

  int? displayNextSeq;

  // ★ 複数添付ファイル保持リスト
  final List<PlatformFile> _selectedFiles = [];

  final Set<String> selectedTimeOptions = {};
  TimeOfDay? selectedSpecificTime;

  late final TextEditingController itemController;
  late final TextEditingController leaseItemController;
  late final TextEditingController placeController;
  late final TextEditingController timeTextController;

  final FocusNode itemFocusNode = FocusNode();
  final FocusNode leaseItemFocusNode = FocusNode();

  late stt.SpeechToText _speech;
  bool _isListening = false;
  String? _listeningTarget;
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    orderDate = DateTime.now();
    itemController = TextEditingController();
    leaseItemController = TextEditingController();
    placeController = TextEditingController();
    timeTextController = TextEditingController();

    itemFocusNode.addListener(_onFocusChange);
    leaseItemFocusNode.addListener(_onFocusChange);

    if (!kIsWeb) {
      _speech = stt.SpeechToText();
    }

    _fetchCurrentSeq();
  }

  String _normalizeSiteName(String raw) {
    return raw
        .replaceAll(RegExp(r'[\r\n]+'), ' ')
        .replaceAll('\u3000', ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  /// Chatworkメンション対象可否判定
  /// 空文字・未登録、または末尾が '999' の場合はメンション対象外
  bool _shouldMentionChatworkId(String cwId) {
    final trimmed = cwId.trim();
    if (trimmed.isEmpty) return false;
    if (trimmed.endsWith('999')) return false;
    return true;
  }

  Future<void> _fetchCurrentSeq() async {
    try {
      final supabase = Supabase.instance.client;
      final siteData = await supabase
          .from('sites')
          .select('site_seq')
          .eq('name', widget.siteName)
          .maybeSingle();

      int currentSeq = 0;
      if (siteData != null && siteData['site_seq'] != null) {
        currentSeq = siteData['site_seq'] as int;
      }

      if (mounted) {
        setState(() {
          displayNextSeq = currentSeq + 1;
        });
      }
    } catch (e) {
      debugPrint('連番取得エラー: $e');
    }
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
    final bool hasAnyTextFocus =
        itemFocusNode.hasFocus || leaseItemFocusNode.hasFocus;
    if (!hasAnyTextFocus && _isListening) {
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
    if (kIsWeb) {
      return 'Web Browser User';
    }
    return 'Windows/Native App';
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
              setState(() {
                _insertTextAtCursor(targetController, text, start, end, currentText);
              });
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
              setState(() {
                _insertTextAtCursor(
                  targetController,
                  val.recognizedWords,
                  start,
                  end,
                  currentText,
                );
              });
            }
          },
        );
      }
    } else {
      _stopSpeechRecognition();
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

    if (isOrderDate) {
      if (picked != null) {
        setState(() {
          orderDate = picked;
          if (dueDate != null && dueDate!.isBefore(DateTime(picked.year, picked.month, picked.day))) {
            dueDate = null;
          }
        });
      }
      return;
    }

    if (picked == null) {
      if (dueDate != null) {
        return;
      }

      final result = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          content: const Text('希望納期に入力がありませんが、よろしいですか'),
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
        setState(() => dueDate = null);
        if (mounted) itemFocusNode.requestFocus();
      } else {
        if (mounted) selectDate(context, false);
      }
      return;
    }

    setState(() => dueDate = picked);
  }

  bool _parseAndValidateTime() {
    String raw = timeTextController.text.trim();
    if (raw.isEmpty) return true;

    raw = raw.replaceAll('：', ':');

    int? hour;
    int? minute;

    if (raw.contains(':')) {
      final parts = raw.split(':');
      if (parts.length == 2) {
        hour = int.tryParse(parts[0]);
        minute = int.tryParse(parts[1]);
      }
    } else if (RegExp(r'^\d{1,4}$').hasMatch(raw)) {
      if (raw.length == 1 || raw.length == 2) {
        hour = int.tryParse(raw);
        minute = 0;
      } else if (raw.length == 3) {
        hour = int.tryParse(raw.substring(0, 1));
        minute = int.tryParse(raw.substring(1, 3));
      } else if (raw.length == 4) {
        hour = int.tryParse(raw.substring(0, 2));
        minute = int.tryParse(raw.substring(2, 4));
      }
    }

    if (hour == null || minute == null) return false;
    if (hour < 0 || hour > 24) return false;
    if (minute < 0 || minute > 59) return false;

    if (hour == 24 && minute != 0) return false;

    final formattedHour = hour.toString().padLeft(2, '0');
    final formattedMinute = minute.toString().padLeft(2, '0');
    timeTextController.text = '$formattedHour:$formattedMinute';

    return true;
  }

  void _toggleTimeOption(String label) {
    setState(() {
      if (selectedTimeOptions.contains(label)) {
        selectedTimeOptions.remove(label);
        if (label == '時刻指定') {
          selectedSpecificTime = null;
          timeTextController.clear();
        }
      } else {
        selectedTimeOptions.add(label);
      }
    });
  }

  String _getTimeOptionText() {
    return selectedTimeOptions.join(', ');
  }

  Future<void> _pickAttachmentFiles() async {
    if (_selectedFiles.length >= maxAttachmentCount) {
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

  Widget _buildAttachmentSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_selectedFiles.isEmpty) ...[
          Row(
            children: [
              ElevatedButton.icon(
                onPressed: _pickAttachmentFiles,
                icon: const Icon(Icons.attach_file),
                label: const Text('添付'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: const Color(0xFF1A73E8),
                  side: const BorderSide(color: Color(0xFF1A73E8)),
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
                border: Border.all(color: Colors.blue.shade200),
              ),
              child: Row(
                children: [
                  const Icon(Icons.insert_drive_file, color: Color(0xFF1A73E8), size: 20),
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
                  onPressed: _pickAttachmentFiles,
                  icon: const Icon(Icons.attach_file),
                  label: const Text('添付'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: const Color(0xFF1A73E8),
                    side: const BorderSide(color: Color(0xFF1A73E8)),
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  '${_selectedFiles.length} / $maxAttachmentCount 件選択中',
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

  Future<void> saveOrder() async {
    if (orderDate == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("発注日を選択してください")),
      );
      return;
    }

    if (selectedTimeOptions.contains('時刻指定')) {
      if (!_parseAndValidateTime()) {
        await showDialog(
          context: context,
          barrierDismissible: false,
          builder: (ctx) => AlertDialog(
            content: const Text('時刻の入力形式が不正です。\n時は00〜24、分は00〜59で入力してください。（例: 1430, 15, 14:30）'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('ＯＫ'),
              ),
            ],
          ),
        );
        return;
      }
    }

    if (dueDate == null) {
      final confirmDueDate = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          content: const Text('「希望納期」の入力がありませんがよろしいですか'),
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

      if (confirmDueDate != true) return;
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
    final supabase = Supabase.instance.client;

    try {
      final String clientId = await _getOrCreateClientId();
      final String ipAddress = await _getIpAddress();
      final String userAgent = _getUserAgent();
      final String nowUtcIso = DateTime.now().toUtc().toIso8601String();

      final String? normalizedInputUser =
          (widget.inputUserName != null && widget.inputUserName!.trim().isNotEmpty)
              ? widget.inputUserName!.trim()
              : null;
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

        uploadedUrls.add(publicUrl);
        uploadedNames.add(file.name);
      }

      final String? attachmentUrl = uploadedUrls.isNotEmpty ? uploadedUrls.join('\n') : null;
      final String? attachmentName = uploadedNames.isNotEmpty ? uploadedNames.join('\n') : null;

      final siteData = await supabase
          .from('sites')
          .select('name, site_seq, chatwork_room_id, is_deleted')
          .eq('name', widget.siteName)
          .maybeSingle();

      int currentSeq = 0;
      String? chatworkRoomId;
      if (siteData != null) {
        if (siteData['site_seq'] != null) {
          currentSeq = siteData['site_seq'] as int;
        }
        final rawRoomId = siteData['chatwork_room_id']?.toString().trim();
        if (rawRoomId != null && rawRoomId.isNotEmpty) {
          chatworkRoomId = rawRoomId;
        }
      }

      if (chatworkRoomId == null) {
        final normalizedTarget = _normalizeSiteName(widget.siteName);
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

      final int newSeq = currentSeq + 1;

      await supabase
          .from('sites')
          .update({'site_seq': newSeq})
          .eq('name', widget.siteName);

      final String dueTimeType = _getTimeOptionText();
      final String dueTime = selectedTimeOptions.contains('時刻指定')
          ? timeTextController.text.trim()
          : '';

      final String saleItemText = itemController.text.trim();
      final String leaseItemText = leaseItemController.text.trim();

      await supabase.from('orders').insert({
        'site': widget.siteName,
        'site_seq': newSeq,
        'date': orderDate!.toIso8601String().substring(0, 10),
        'due': dueDate?.toIso8601String().substring(0, 10),
        'due_time_type': dueTimeType,
        'due_time': dueTime,
        'fast': isFast,
        'item': saleItemText,
        'lease_item': leaseItemText,
        'is_unsure_sale': isUnsureSale,
        'pickup': isPickup,
        'delivery': isDelivery ? 'あり' : '',
        'place': placeController.text.trim(),
        'attachment_url': attachmentUrl,
        'attachment_name': attachmentName,
        'admin_name': normalizedInputUser,
        'client_id': clientId,
        'ip_address': ipAddress,
        'user_agent': userAgent,
        'status': 1,
        'operation_type': 'INSERT',
        'created_at': nowUtcIso,
        'updated_at': nowUtcIso,
      });

      final String formattedDueDate = dueDate?.toIso8601String().substring(0, 10) ?? '未指定';
      final String attachmentNotice = uploadedNames.isEmpty
          ? ''
          : (uploadedNames.length == 1
              ? '添付あり: ${uploadedNames.first}'
              : '添付あり（${uploadedNames.length}件）:\n${uploadedNames.join('\n')}');

      // ★ リース品名が入っている場合は、悩み中のチェック有無に関わらず「あり／なし」を通知へ含める
      final bool hasLeaseItem = leaseItemText.isNotEmpty;
      final String leaseLine = hasLeaseItem
          ? "リース品名：$leaseItemText\n"
          : "";
      final String unsureLine = (hasLeaseItem || isUnsureSale)
          ? "レンタルか販売で悩み中：${isUnsureSale ? 'あり' : 'なし'}\n"
          : "";

      final String notificationBody =
          "現場：${widget.siteName}\n"
          "入力者：$displayInputUser\n"
          "連番：$newSeq\n"
          "販売品名：$saleItemText\n"
          "$leaseLine"
          "$unsureLine"
          "希望納期：$formattedDueDate $dueTimeType $dueTime\n"
          "最短希望：${isFast ? 'あり' : 'なし'}\n"
          "$attachmentNotice";

      final targetSitesQuery = await supabase
          .from('manager_target_sites')
          .select('manager_id, site_name');

      final normalizedOrderSite = _normalizeSiteName(widget.siteName);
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
          "[info][title]新規発注通知[/title]"
          "$notificationBody"
          "[/info]";

      bool chatworkSent = false;
      if (chatworkRoomId != null && chatworkRoomId.isNotEmpty) {
        await supabase.functions.invoke(
          'send-chatwork',
          body: {
            'roomId': chatworkRoomId,
            'apiToken': 'c0138617300d4b0765177d802d7fdc1b',
            'message': chatMessage,
          },
        );
        chatworkSent = true;
      } else {
        debugPrint('Chatwork roomID未設定のため送信をスキップしました（現場: ${widget.siteName}）');
      }

      final List<String> targetLineUserIds = [];
      for (var mgr in matchedManagers) {
        if (mgr['send_line'] == true && mgr['line_user_id'] != null) {
          final lineId = mgr['line_user_id'].toString().trim();
          if (lineId.isNotEmpty && lineId.toUpperCase() != 'EMPTY') {
            targetLineUserIds.add(lineId);
          }
        }
      }

      final String lineMessage = "【新規発注通知】\n$notificationBody";

      for (final userId in targetLineUserIds) {
        try {
          await supabase.functions.invoke(
            'line-webhook',
            body: {
              'to_line_user_id': userId,
              'message_text': lineMessage,
            },
          );
        } catch (e) {
          debugPrint('LINE送信エラー ($userId): $e');
        }
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              chatworkSent
                  ? "発注を登録し、Chatwork通知を送信しました"
                  : "発注を登録しました（Chatwork roomID未設定のためチャット送信はスキップ）",
            ),
          ),
        );
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("登録エラー: $e")),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFE8F0FE),
      appBar: AppBar(
        backgroundColor: const Color(0xFF1A73E8),
        title: Text('発注画面（${widget.siteName}）', style: const TextStyle(color: Colors.white)),
        centerTitle: true,
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12.0),
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.2),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.white70),
                ),
                child: Text(
                  displayNextSeq != null ? '連番: $displayNextSeq' : '連番: --',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : Padding(
              padding: const EdgeInsets.all(16.0),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text("発注日", style: TextStyle(fontSize: 16)),
                    ElevatedButton(
                      onPressed: () => selectDate(context, true),
                      child: Text(
                        orderDate == null
                            ? "発注日を選択"
                            : "発注日：${orderDate!.toString().substring(0, 10)}",
                      ),
                    ),
                    const SizedBox(height: 16),

                    const Text("希望納期", style: TextStyle(fontSize: 16)),
                    ElevatedButton(
                      onPressed: () => selectDate(context, false),
                      child: Text(
                        dueDate == null
                            ? "希望納期を選択"
                            : "希望納期：${dueDate!.toString().substring(0, 10)}",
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
                              readOnly: false,
                              keyboardType: TextInputType.datetime,
                              decoration: const InputDecoration(
                                border: OutlineInputBorder(),
                                contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                                hintText: "--:--",
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 16),

                    Row(
                      children: [
                        const Text("最短希望"),
                        Checkbox(
                          value: isFast,
                          onChanged: (v) => setState(() => isFast = v!),
                        ),
                      ],
                    ),

                    const Text("販売品名"),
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
                        hintText: "例：防炎シート 10枚",
                        suffixIcon: IconButton(
                          icon: Icon(
                            (_isListening && _listeningTarget == 'sale')
                                ? Icons.mic
                                : Icons.mic_none,
                          ),
                          color: (_isListening && _listeningTarget == 'sale')
                              ? Colors.red
                              : Colors.grey,
                          onPressed: () => _listenForTarget('sale'),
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
                            style: TextStyle(fontSize: 13),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Checkbox(
                          value: isUnsureSale,
                          onChanged: (v) => setState(() => isUnsureSale = v ?? false),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    TextField(
                      controller: leaseItemController,
                      focusNode: leaseItemFocusNode,
                      maxLines: null,
                      keyboardType: TextInputType.multiline,
                      decoration: InputDecoration(
                        border: const OutlineInputBorder(),
                        filled: true,
                        fillColor: Colors.white,
                        hintText: "例：足場材・重機など",
                        suffixIcon: IconButton(
                          icon: Icon(
                            (_isListening && _listeningTarget == 'lease')
                                ? Icons.mic
                                : Icons.mic_none,
                          ),
                          color: (_isListening && _listeningTarget == 'lease')
                              ? Colors.red
                              : Colors.grey,
                          onPressed: () => _listenForTarget('lease'),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),

                    Row(
                      children: [
                        const Text("取りに行く"),
                        Checkbox(
                          value: isPickup,
                          onChanged: (v) {
                            if (v != null) {
                              setState(() {
                                isPickup = v;
                                if (isPickup) {
                                  isDelivery = false;
                                } else {
                                  placeController.clear();
                                }
                              });
                            }
                          },
                        ),
                        const SizedBox(width: 24),
                        const Text("配達"),
                        Checkbox(
                          value: isDelivery,
                          onChanged: (v) {
                            if (v != null) {
                              setState(() {
                                isDelivery = v;
                                if (isDelivery) {
                                  isPickup = false;
                                  placeController.clear();
                                }
                              });
                            }
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    const Text("場所"),
                    const SizedBox(height: 4),
                    TextField(
                      controller: placeController,
                      enabled: isPickup,
                      maxLines: null,
                      keyboardType: TextInputType.multiline,
                      decoration: InputDecoration(
                        border: const OutlineInputBorder(),
                        filled: !isPickup,
                        fillColor: Colors.grey[200],
                        hintText: "例：尼崎",
                      ),
                    ),
                    const SizedBox(height: 16),

                    // ★ 複数添付セクション
                    _buildAttachmentSection(),
                    const SizedBox(height: 24),

                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF1A73E8),
                        foregroundColor: Colors.white,
                        minimumSize: const Size(double.infinity, 50),
                      ),
                      onPressed: saveOrder,
                      child: const Text("登録"),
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