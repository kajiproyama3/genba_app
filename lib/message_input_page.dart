import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:permission_handler/permission_handler.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

import 'message_edit_page.dart';
import 'helper/web_speech_helper.dart';
import 'admin_session.dart';

class MessageInputPage extends StatefulWidget {
  const MessageInputPage({super.key});

  @override
  State<MessageInputPage> createState() => _MessageInputPageState();
}

class _MessageInputPageState extends State<MessageInputPage> {
  final _supabase = Supabase.instance.client;
  final TextEditingController _messageController = TextEditingController();
  final FocusNode _messageFocusNode = FocusNode();

  List<String> _siteList = [];
  Set<String> _deletedSiteNames = {}; // 削除済み現場名の保持用
  String? _selectedSite;
  bool _isAllSites = false; // 「全現場」ボタンのON/OFF

  DateTime? _selectedDate; // 初期状態は null（全日付表示）
  List<Map<String, dynamic>> _rawMessagesList = []; // 全取得データ
  bool _isLoading = true;

  late stt.SpeechToText _speech;
  bool _isListening = false;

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

  Future<void> _initData() async {
    await _fetchSites();
    await _fetchMessages();
  }

  // 現場名リスト取得（削除済みは除外＆削除済み現場名を別保持）
  Future<void> _fetchSites() async {
    try {
      final res = await _supabase
          .from('sites')
          .select('name, is_deleted')
          .order('id', ascending: true);
      
      final data = res as List<dynamic>;
      if (mounted) {
        setState(() {
          // 有効な現場リスト（プルダウン用）
          _siteList = data
              .where((e) => e['is_deleted'] != true)
              .map((e) => e['name'].toString())
              .toList();

          // 削除済み現場名のセット（全現場選択時の除外フィルタ用）
          _deletedSiteNames = data
              .where((e) => e['is_deleted'] == true)
              .map((e) => e['name'].toString())
              .toSet();

          if (_siteList.isNotEmpty && _selectedSite == null) {
            _selectedSite = _siteList.first;
          }
        });
      }
    } catch (e) {
      debugPrint('現場名取得エラー: $e');
    }
  }

  // メッセージ一覧取得（全件取得し、画面側の条件でフィルタリング）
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
          _rawMessagesList = List<Map<String, dynamic>>.from(res);
          _isLoading = false;
        });
      }
    } catch (e) {
      debugPrint('メッセージ取得エラー: $e');
      if (mounted) setState(() => _isLoading = false);
    }
  }

  // 表示用にフィルタリングしたメッセージリストを取得
  List<Map<String, dynamic>> get _filteredMessages {
    return _rawMessagesList.where((msg) {
      final siteName = msg['site_name']?.toString();
      final inputSite = msg['input_site']?.toString();

      bool matchSite = false;

      if (_isAllSites) {
        // 「全現場」選択時：すべてのメッセージが対象。
        // ただし、site_name または input_site が削除済み現場（is_deleted == true）の場合は除外
        final isSiteDeleted = (siteName != null && _deletedSiteNames.contains(siteName));
        final isInputSiteDeleted = (inputSite != null && _deletedSiteNames.contains(inputSite));

        if (!isSiteDeleted && !isInputSiteDeleted) {
          matchSite = true;
        }
      } else if (_selectedSite != null) {
        // 通常選択時：入力した現場名と messages の site_name または input_site が同一、
        // あるいは site_name が「全現場」を対象とする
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

  // 日付選択カレンダー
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

  // 音声入力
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

  // メッセージ追加（DB保存 & Chatwork通知）
  Future<void> _saveMessage() async {
    final content = _messageController.text.trim();
    if (content.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('メッセージを入力してください')),
      );
      return;
    }

    final siteName = _isAllSites ? '全現場' : (_selectedSite ?? '全現場');
    final targetDate = _selectedDate ?? DateTime.now();
    final dateStr =
        "${targetDate.year}-${targetDate.month.toString().padLeft(2, '0')}-${targetDate.day.toString().padLeft(2, '0')}";
    final adminName = AdminSession().currentAdminName;

    try {
      await _supabase.from('messages').insert({
        'site_name': siteName,
        'date': dateStr,
        'content': content,
        // ★ 管理者名を記録
        'admin_name': adminName,
      });

      // Chatwork通知用メッセージ組み立て
      final String chatMessage =
         //"[To:2289058]メッセージ発信（林田功）\n"
         //"[To:8228213]メッセージ発信 (宗隆行）\n"
         //"[To:11389944]メッセージ発信（梶谷エミ）\n"
          "[To:11546460]メッセージ発信（山本治）\n"
          "[info][title]メッセージ通知（管理者入力）[/title]"
          "送信者：${adminName ?? '管理者'}\n"
          "対象現場：$siteName\n"
          "メッセージ：$content\n"
          "[/info]";

      // Chatwork送信処理呼び出し
      await _supabase.functions.invoke(
        'send-chatwork',
        body: {
           //'roomId': '443889728',
          'roomId': '443486810',
          'apiToken': 'c0138617300d4b0765177d802d7fdc1b',
          'message': chatMessage,
        },
      );

      _messageController.clear();
      FocusScope.of(context).unfocus();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('メッセージを登録しました')),
        );
      }
      _fetchMessages();
    } catch (e) {
      debugPrint('登録エラー: $e');
      if (mounted) {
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
              padding: const EdgeInsets.all(16.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 現場名 選択行
                  Row(
                    children: [
                      const Text('現場名：', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Opacity(
                          opacity: _isAllSites ? 0.4 : 1.0,
                          child: Container(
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
                      ),
                      const SizedBox(width: 12),
                      
                      // 全現場ボタン
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: _isAllSites ? Colors.amber : const Color(0xFFEFF5B8),
                          foregroundColor: Colors.black,
                          side: const BorderSide(color: Colors.black),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                        ),
                        onPressed: () {
                          setState(() {
                            _isAllSites = !_isAllSites;
                          });
                        },
                        child: const Text('全現場', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // 登録日 行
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

                  // メッセージ入力エリア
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
                      onPressed: _saveMessage,
                      child: const Text('入力', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                    ),
                  ),
                  const SizedBox(height: 20),

                  // メッセージ編集エリア（一覧）
                  const Text('メッセージ編集', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  displayMessages.isEmpty
                      ? const Center(child: Padding(
                          padding: EdgeInsets.all(24.0),
                          child: Text('該当するメッセージはありません', style: TextStyle(color: Colors.grey)),
                        ))
                      : ListView.builder(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          itemCount: displayMessages.length,
                          itemBuilder: (context, index) {
                            final msg = displayMessages[index];
                            final siteName = msg['site_name']?.toString();
                            final inputSite = msg['input_site']?.toString();

                            // input_site に値が存在するか判定
                            final hasInputSite = (inputSite != null && inputSite.isNotEmpty);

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
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    crossAxisAlignment: CrossAxisAlignment.center,
                                    children: [
                                      Text('登録日：${msg['date'] ?? ''} ', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                                      const SizedBox(width: 8),
                                      // input_site が存在する場合は Flexible で囲んで画面幅に合わせて収める
                                      if (hasInputSite)
                                        Flexible(
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFFFFDE7),
                                              border: Border.all(color: Colors.black),
                                              borderRadius: BorderRadius.circular(4),
                                            ),
                                            child: Text(
                                              '入力現場：$inputSite',
                                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                        )
                                      else
                                        Expanded(
                                          child: Text(
                                            '現場名：${siteName ?? '全現場'}',
                                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                            textAlign: TextAlign.right,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    msg['content'] ?? '',
                                    style: const TextStyle(fontSize: 14, height: 1.3),
                                  ),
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
              ),
            ),
    );
  }
}