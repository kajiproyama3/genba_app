import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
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
import 'admin_session.dart';

class ReturnPage extends StatefulWidget {
  final String siteName;
  final String? inputUserName;

  const ReturnPage({
    super.key,
    required this.siteName,
    this.inputUserName,
  });

  @override
  State<ReturnPage> createState() => _ReturnPageState();
}

class _ReturnPageState extends State<ReturnPage> {
  // 裏側の上限設定（1ファイル100MBまで、最大10個まで）
  static const int maxFileSizeMB = 100;
  static const int maxAttachmentCount = 10;

  DateTime? contactDate;
  DateTime? endDate;

  bool isFast = false;
  int? displayNextSeq;

  // 複数添付ファイル保持リスト
  final List<PlatformFile> _selectedFiles = [];

  bool isSitePickup = false;
  bool isDirectReturn = false;
  bool isHamacho = false;
  bool isTaisho = false;

  // 返却希望時間帯・時刻指定
  final Set<String> selectedTimeOptions = {};
  late final TextEditingController timeTextController;

  late final TextEditingController itemController;
  late final TextEditingController placeController;

  final FocusNode itemFocusNode = FocusNode();

  late stt.SpeechToText _speech;
  bool _isListening = false;
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    contactDate = DateTime.now();
    itemController = TextEditingController();
    placeController = TextEditingController();
    timeTextController = TextEditingController();

    itemFocusNode.addListener(_onFocusChange);

    if (!kIsWeb) {
      _speech = stt.SpeechToText();
    }

    _fetchCurrentSeq();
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
          .select('return_seq')
          .eq('name', widget.siteName)
          .maybeSingle();

      int currentSeq = 0;
      if (siteData != null && siteData['return_seq'] != null) {
        currentSeq = siteData['return_seq'] as int;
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

  void _onFocusChange() {
    if (!itemFocusNode.hasFocus && _isListening) {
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
    itemFocusNode.removeListener(_onFocusChange);
    itemController.dispose();
    placeController.dispose();
    timeTextController.dispose();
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
    if (kIsWeb) {
      return 'Web Browser User';
    }
    return 'Windows/Native App';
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
      if (selectedTimeOptions.contains(label)) {
        selectedTimeOptions.remove(label);
        if (label == '時刻指定') timeTextController.clear();
      } else {
        selectedTimeOptions.add(label);
      }
    });
  }

  String _getTimeOptionText() => selectedTimeOptions.join(', ');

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

  Future<void> selectDate(BuildContext context, bool isContact) async {
    final now = DateTime.now();

    final DateTime minDate = isContact
        ? DateTime(2020)
        : (contactDate != null
            ? DateTime(contactDate!.year, contactDate!.month, contactDate!.day)
            : DateTime(now.year, now.month, now.day));

    DateTime initialDate = isContact ? (contactDate ?? now) : (endDate ?? contactDate ?? now);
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

    if (isContact) {
      if (picked != null) {
        setState(() {
          contactDate = picked;
          if (endDate != null && endDate!.isBefore(DateTime(picked.year, picked.month, picked.day))) {
            endDate = null;
          }
        });
      }
      return;
    }

    if (picked == null) {
      if (endDate != null) {
        return;
      }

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
        setState(() => endDate = null);
        if (mounted) itemFocusNode.requestFocus();
      } else {
        if (mounted) selectDate(context, false);
      }
      return;
    }

    setState(() => endDate = picked);
  }

  // 複数ファイル選択処理（OOM防止の事前サイズチェック付き）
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
      // スマホ（非Web）では withData: false にしてメモリ上への一括展開（OutOfMemoryError）を防ぐ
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
          // モバイルのキャッシュに大きな一時ファイルが残っている場合は削除して空き容量を確保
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
                  foregroundColor: const Color(0xFFD32F2F),
                  side: const BorderSide(color: Color(0xFFD32F2F)),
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
                border: Border.all(color: Colors.red.shade200),
              ),
              child: Row(
                children: [
                  const Icon(Icons.insert_drive_file, color: Color(0xFFD32F2F), size: 20),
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
                    foregroundColor: const Color(0xFFD32F2F),
                    side: const BorderSide(color: Color(0xFFD32F2F)),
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

  String _normalizeSiteName(String raw) {
    return raw
        .replaceAll(RegExp(r'[\r\n]+'), ' ')
        .replaceAll('\u3000', ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  Future<void> _sendReturnChatworkNotification({
    required String title,
    required String body,
  }) async {
    final supabase = Supabase.instance.client;
    final trimmedSiteName = widget.siteName.trim();
    if (trimmedSiteName.isEmpty) {
      debugPrint('現場名が空のため返却Chatwork通知をスキップしました');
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
      debugPrint('Chatwork roomID未設定のため返却通知をスキップしました（現場: $trimmedSiteName）');
      return;
    }

    // 2. 現場名と現場責任者が合致する担当者を動的取得
    final targetSitesQuery = await supabase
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
      final managersRes = await supabase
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

    await supabase.functions.invoke(
      'send-chatwork',
      body: {
        'roomId': chatworkRoomId,
        'apiToken': 'c0138617300d4b0765177d802d7fdc1b',
        'message': chatMessage,
      },
    );
  }

  Future<void> saveReturn() async {
    String formattedSpecifiedTime = '';

    if (selectedTimeOptions.contains('時刻指定')) {
      final rawTime = timeTextController.text.trim();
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
          return;
        } else {
          setState(() {
            selectedTimeOptions.remove('時刻指定');
            timeTextController.clear();
          });
          return;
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
        return;
      }
      formattedSpecifiedTime = validatedTime;
      timeTextController.text = formattedSpecifiedTime;
    }

    if (endDate == null) {
      final confirmEndDate = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          content: const Text('「返却希望日」の入力がありませんがよろしいですか'),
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

      if (confirmEndDate != true) return;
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

      final String? passedInputUser =
          (widget.inputUserName != null && widget.inputUserName!.trim().isNotEmpty)
              ? widget.inputUserName!.trim()
              : null;
      final String? sessionAdminName =
          (AdminSession().currentAdminName != null &&
                  AdminSession().currentAdminName!.trim().isNotEmpty)
              ? AdminSession().currentAdminName!.trim()
              : null;
      final String? resolvedAdminName = passedInputUser ?? sessionAdminName;
      final String displayInputUser = resolvedAdminName ?? '未設定';

      // 複数ファイルを順番にアップロードし、改行区切りでURLとファイル名を保持
      final List<String> uploadedUrls = [];
      final List<String> uploadedNames = [];

      for (int i = 0; i < _selectedFiles.length; i++) {
        final file = _selectedFiles[i];

        final extension = file.name.contains('.')
            ? file.name.split('.').last
            : '';
        final safeFileName =
            '${DateTime.now().millisecondsSinceEpoch}_${i}_file${extension.isNotEmpty ? '.$extension' : ''}';
        final path = 'returns/$safeFileName';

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
          .select('return_seq')
          .eq('name', widget.siteName)
          .maybeSingle();

      int currentSeq = 0;
      if (siteData != null && siteData['return_seq'] != null) {
        currentSeq = siteData['return_seq'] as int;
      }
      final int newSeq = currentSeq + 1;

      await supabase
          .from('sites')
          .update({'return_seq': newSeq})
          .eq('name', widget.siteName);

      final dateFormat = DateFormat('yyyy-MM-dd');
      final formattedEndDate = endDate != null ? dateFormat.format(endDate!) : '未指定';
      final dueTimeType = _getTimeOptionText();

      await supabase.from('returns').insert({
        'site': widget.siteName,
        'site_seq': newSeq,
        'contact_date': contactDate != null ? dateFormat.format(contactDate!) : null,
        'end_date': endDate != null ? dateFormat.format(endDate!) : null,
        'due_time_type': dueTimeType,
        'specified_time': formattedSpecifiedTime,
        'fast': isFast,
        'item': itemController.text.trim(),
        'place': placeController.text.trim(),
        'site_pickup': isSitePickup,
        'direct_return': isDirectReturn,
        'hamacho': isHamacho,
        'taisho': isTaisho,
        'attachment_url': attachmentUrl,
        'attachment_name': attachmentName,
        'admin_name': resolvedAdminName,
        'client_id': clientId,
        'ip_address': ipAddress,
        'user_agent': userAgent,
        'status': 1,
        'operation_type': 'INSERT',
        'updated_at': nowUtcIso,
        'created_at': nowUtcIso,
      });

      final String timeDisplay = [dueTimeType, formattedSpecifiedTime]
          .where((s) => s.trim().isNotEmpty)
          .join(' ');

      final String attachmentNotice = uploadedNames.isEmpty
          ? ''
          : (uploadedNames.length == 1
              ? '\n添付あり: ${uploadedNames.first}'
              : '\n添付あり（${uploadedNames.length}件）:\n${uploadedNames.join('\n')}');

      final String notificationBody =
          "現場：${widget.siteName}\n"
          "入力者：$displayInputUser\n"
          "連番：$newSeq\n"
          "品名：${itemController.text.trim()}\n"
          "返却希望日：$formattedEndDate${timeDisplay.isNotEmpty ? ' $timeDisplay' : ''}\n"
          "最短希望：${isFast ? 'あり' : 'なし'}"
          "$attachmentNotice\n";

      await _sendReturnChatworkNotification(
        title: '新規返却通知',
        body: notificationBody,
      );

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("返却を登録し、Chatworkへ通知を送信しました")),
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
      backgroundColor: const Color(0xFFFFEBEE),
      appBar: AppBar(
        backgroundColor: const Color(0xFFD32F2F),
        title: Text("返却画面（${widget.siteName}）", style: const TextStyle(color: Colors.white)),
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
                    const Text("連絡日", style: TextStyle(fontSize: 16)),
                    ElevatedButton(
                      onPressed: () => selectDate(context, true),
                      child: Text(
                        contactDate == null
                            ? "連絡日を選択"
                            : "連絡日：${contactDate!.toString().substring(0, 10)}",
                      ),
                    ),
                    const SizedBox(height: 16),

                    const Text("返却希望日", style: TextStyle(fontSize: 16)),
                    ElevatedButton(
                      onPressed: () => selectDate(context, false),
                      child: Text(
                        endDate == null
                            ? "返却希望日を選択"
                            : "返却希望日：${endDate!.toString().substring(0, 10)}",
                      ),
                    ),
                    const SizedBox(height: 12),

                    // スマホ対応：折り返し可能な時間帯・時刻指定レイアウト
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFCE4EC),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: Colors.pink.shade100),
                      ),
                      child: Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 12,
                        runSpacing: 8,
                        children: [
                          _buildTimeCheckBox("午前"),
                          _buildTimeCheckBox("午後"),
                          _buildTimeCheckBox("時刻指定"),
                          if (selectedTimeOptions.contains("時刻指定"))
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Text("時刻 ", style: TextStyle(fontSize: 13)),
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
                      ),
                    ),
                    const SizedBox(height: 12),

                    Row(
                      children: [
                        const Text("最短希望", style: TextStyle(fontSize: 15)),
                        Checkbox(
                          value: isFast,
                          onChanged: (v) => setState(() => isFast = v ?? false),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),

                    const Text("品名"),
                    TextField(
                      controller: itemController,
                      focusNode: itemFocusNode,
                      maxLines: null,
                      keyboardType: TextInputType.multiline,
                      decoration: InputDecoration(
                        fillColor: Colors.white,
                        filled: true,
                        border: const OutlineInputBorder(),
                        hintText: "例：防炎シート 10枚",
                        suffixIcon: IconButton(
                          icon: Icon(_isListening ? Icons.mic : Icons.mic_none),
                          color: _isListening ? Colors.red : Colors.grey,
                          onPressed: _listen,
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),

                    const Text("場所"),
                    const SizedBox(height: 4),
                    TextField(
                      controller: placeController,
                      maxLines: null,
                      keyboardType: TextInputType.multiline,
                      decoration: const InputDecoration(
                        fillColor: Colors.white,
                        filled: true,
                        border: OutlineInputBorder(),
                        hintText: "例：尼崎",
                      ),
                    ),
                    const SizedBox(height: 16),

                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        _buildOptionCheckbox("現場引取", isSitePickup, (v) => setState(() => isSitePickup = v)),
                        _buildOptionCheckbox("直接返却", isDirectReturn, (v) => setState(() => isDirectReturn = v)),
                        _buildOptionCheckbox("浜町", isHamacho, (v) => setState(() => isHamacho = v)),
                        _buildOptionCheckbox("大正", isTaisho, (v) => setState(() => isTaisho = v)),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // 複数添付セクション
                    _buildAttachmentSection(),
                    const SizedBox(height: 24),

                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFD32F2F),
                        foregroundColor: Colors.white,
                        minimumSize: const Size(double.infinity, 50),
                      ),
                      onPressed: saveReturn,
                      child: const Text("登録", style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                    ),
                  ],
                ),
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
          value: selectedTimeOptions.contains(label),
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