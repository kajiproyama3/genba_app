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

class OrderPage extends StatefulWidget {
  final String siteName;

  const OrderPage({super.key, required this.siteName});

  @override
  State<OrderPage> createState() => _OrderPageState();
}

class _OrderPageState extends State<OrderPage> {
  static const int maxFileSizeMB = 20;

  DateTime? orderDate;
  DateTime? dueDate;

  bool isFast = false;
  bool isPickup = false;
  bool isDelivery = false;

  int? displayNextSeq;

  PlatformFile? _selectedFile;

  final Set<String> selectedTimeOptions = {};
  TimeOfDay? selectedSpecificTime;

  late final TextEditingController itemController;
  late final TextEditingController placeController;
  late final TextEditingController timeTextController;

  final FocusNode itemFocusNode = FocusNode();

  late stt.SpeechToText _speech;
  bool _isListening = false;
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    orderDate = DateTime.now();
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
                      leading: const Icon(Icons.insert_drive_file, color: Colors.blue),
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

      String? attachmentUrl;
      String? attachmentName;

      if (_selectedFile != null && _selectedFile!.bytes != null) {
        final extension = _selectedFile!.name.contains('.')
            ? _selectedFile!.name.split('.').last
            : '';
        final safeFileName = '${DateTime.now().millisecondsSinceEpoch}_file${extension.isNotEmpty ? '.$extension' : ''}';
        final path = 'orders/$safeFileName';

        await supabase.storage.from('attachments').uploadBinary(path, _selectedFile!.bytes!);
        attachmentUrl = supabase.storage.from('attachments').getPublicUrl(path);
        attachmentName = _selectedFile!.name;
      }

      final siteData = await supabase
          .from('sites')
          .select('site_seq')
          .eq('name', widget.siteName)
          .maybeSingle();

      int currentSeq = 0;
      if (siteData != null && siteData['site_seq'] != null) {
        currentSeq = siteData['site_seq'] as int;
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

      await supabase.from('orders').insert({
        'site': widget.siteName,
        'site_seq': newSeq,
        'date': orderDate!.toIso8601String().substring(0, 10),
        'due': dueDate?.toIso8601String().substring(0, 10),
        'due_time_type': dueTimeType,
        'due_time': dueTime,
        'fast': isFast,
        'item': itemController.text.trim(),
        'pickup': isPickup,
        'delivery': isDelivery ? 'あり' : '',
        'place': placeController.text.trim(),
        'attachment_url': attachmentUrl,
        'attachment_name': attachmentName,
        'client_id': clientId,
        'ip_address': ipAddress,
        'user_agent': userAgent,
        'status': 1,
        'operation_type': 'INSERT',
        'created_at': nowUtcIso,
        'updated_at': nowUtcIso,
      });

      // 共通通知本文の生成（最短希望の表記を「あり/なし」に統一）
      final String formattedDueDate = dueDate?.toIso8601String().substring(0, 10) ?? '未指定';
      final String notificationBody =
          "現場：${widget.siteName}\n"
          "連番：$newSeq\n"
          "品名：${itemController.text.trim()}\n"
          "希望納期：$formattedDueDate $dueTimeType $dueTime\n"
          "最短希望：${isFast ? 'あり' : 'なし'}\n"
          "${attachmentUrl != null ? '添付あり: $attachmentName' : ''}";

      // データベースから対象現場の担当者を動的取得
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

      // Chatworkメンションの動的生成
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
          "[info][title]新規発注通知[/title]"
          "$notificationBody"
          "[/info]";

      // ------------------------------------------------------------
      // 【Chatwork ルームIDの切り替え設定】
      // 本番用 RoomID : '443889728'
      // テスト用 RoomID : '443486810' (山本様用)
      // ------------------------------------------------------------
      await supabase.functions.invoke(
        'send-chatwork',
        body: {
          'roomId': '443486810', // ★テスト時は '443486810'。本番稼働時は '443889728' に書き換え
          'apiToken': 'c0138617300d4b0765177d802d7fdc1b',
          'message': chatMessage,
        },
      );

      // LINE 通知送信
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
          const SnackBar(content: Text("発注を登録し、ChatworkおよびLINEへ通知を送信しました")),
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

                    const Text("品名"),
                    TextField(
                      controller: itemController,
                      focusNode: itemFocusNode,
                      maxLines: null,
                      keyboardType: TextInputType.multiline,
                      decoration: InputDecoration(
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

                    Row(
                      children: [
                        ElevatedButton.icon(
                          onPressed: _showAttachmentDialog,
                          icon: const Icon(Icons.attach_file),
                          label: const Text('添付'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.white,
                            foregroundColor: const Color(0xFF1A73E8),
                            side: const BorderSide(color: Color(0xFF1A73E8)),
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