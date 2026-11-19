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

import 'helper/web_speech_helper.dart';
import 'admin_session.dart';

class ReturnPage extends StatefulWidget {
  final String siteName;

  const ReturnPage({super.key, required this.siteName});

  @override
  State<ReturnPage> createState() => _ReturnPageState();
}

class _ReturnPageState extends State<ReturnPage> {
  static const int maxFileSizeMB = 20;

  DateTime? contactDate;
  DateTime? endDate;

  bool isFast = false;
  int? displayNextSeq;

  PlatformFile? _selectedFile;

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

  Future<void> _showAttachmentDialog() async {
    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('ファイルの添付'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_selectedFile != null) ...[
                    ListTile(
                      leading: const Icon(Icons.insert_drive_file, color: Colors.red),
                      title: Text(_selectedFile!.name, overflow: TextOverflow.ellipsis),
                      subtitle: Text('${(_selectedFile!.size / 1024 / 1024).toStringAsFixed(2)} MB'),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete, color: Colors.red),
                        onPressed: () {
                          setState(() => _selectedFile = null);
                          setDialogState(() {});
                        },
                      ),
                    ),
                  ] else ...[
                    Text('ファイルが選択されていません。（上限: ${maxFileSizeMB}MB）'),
                  ],
                  const SizedBox(height: 16),
                  ElevatedButton.icon(
                    icon: const Icon(Icons.folder_open),
                    label: Text(_selectedFile == null ? 'ファイルを選択' : '別のファイルを選択'),
                    onPressed: () async {
                      try {
                        final result = await FilePicker.platform.pickFiles(
                          withData: true,
                        );
                        if (result != null && result.files.isNotEmpty) {
                          final file = result.files.first;
                          final maxBytes = maxFileSizeMB * 1024 * 1024;
                          if (file.size > maxBytes) {
                            if (context.mounted) {
                              showDialog(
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

      String? attachmentUrl;
      String? attachmentName;

      if (_selectedFile != null && _selectedFile!.bytes != null) {
        final extension = _selectedFile!.name.contains('.')
            ? _selectedFile!.name.split('.').last
            : '';
        final safeFileName = '${DateTime.now().millisecondsSinceEpoch}_file${extension.isNotEmpty ? '.$extension' : ''}';
        final path = 'returns/$safeFileName';

        await supabase.storage.from('attachments').uploadBinary(path, _selectedFile!.bytes!);
        attachmentUrl = supabase.storage.from('attachments').getPublicUrl(path);
        attachmentName = _selectedFile!.name;
      }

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
        'client_id': clientId,
        'ip_address': ipAddress,
        'user_agent': userAgent,
        'status': 1,
        'operation_type': 'INSERT',
        'updated_at': nowUtcIso,
        'created_at': nowUtcIso,
      });

      final targetSitesQuery = await supabase
          .from('manager_target_sites')
          .select('manager_id, site_name')
          .or('site_name.eq.${widget.siteName},site_name.eq.全現場');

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
          "現場：${widget.siteName}\n"
          "連番：$newSeq\n"
          "品名：${itemController.text.trim()}\n"
          "返却希望日：$formattedEndDate${timeDisplay.isNotEmpty ? ' $timeDisplay' : ''}\n"
          "最短希望：${isFast ? 'あり' : 'なし'}\n"
          "${attachmentUrl != null ? '添付あり: $attachmentName' : ''}";

      final String chatMessage =
          "$chatworkMentions"
          "[info][title]新規返却通知[/title]"
          "$notificationBody"
          "[/info]";

      await supabase.functions.invoke(
        'send-chatwork',
        body: {
          'roomId': '443486810',
          'apiToken': 'c0138617300d4b0765177d802d7fdc1b',
          'message': chatMessage,
        },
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

                    Row(
                      children: [
                        ElevatedButton.icon(
                          onPressed: _showAttachmentDialog,
                          icon: const Icon(Icons.attach_file),
                          label: const Text('添付'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.white,
                            foregroundColor: const Color(0xFFD32F2F),
                            side: const BorderSide(color: Color(0xFFD32F2F)),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            _selectedFile != null ? '選択中: ${_selectedFile!.name}' : '添付ファイルなし',
                            style: const TextStyle(fontSize: 13, color: Colors.black87),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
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