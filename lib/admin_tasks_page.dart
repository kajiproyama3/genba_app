import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:excel/excel.dart' hide Border;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:intl/intl.dart';

class AdminTasksPage extends StatefulWidget {
  const AdminTasksPage({super.key});

  @override
  State<AdminTasksPage> createState() => _AdminTasksPageState();
}

class _AdminTasksPageState extends State<AdminTasksPage> {
  final _supabase = Supabase.instance.client;
  final _siteController = TextEditingController();
  final _siteRoomIdController = TextEditingController();
  final _adminController = TextEditingController();
  final _pass1Controller = TextEditingController();
  final _pass2Controller = TextEditingController();
  final _managerNameController = TextEditingController();
  final _chatworkIdController = TextEditingController();

  // ★ ⑤ メール転送相手先設定用コントローラー
  final _mailVendorNameController = TextEditingController();
  final _mailDomainController = TextEditingController();
  final _mailRoomIdController = TextEditingController();

  // ★ ⑥ 運送業者マスタ用コントローラー
  final _shippingCompanyNameController = TextEditingController();
  final _sortOrderController = TextEditingController();
  final _trackingUrlController = TextEditingController();

  // ★ ⑦ 通知設定用コントローラー・状態
  final List<TextEditingController> _notifyTimeControllers = List.generate(
    5,
    (_) => TextEditingController(),
  );
  final _notifyRoomIdController = TextEditingController();
  final _periodFromController = TextEditingController();
  final _periodToController = TextEditingController();

  int? _selectedMentionManagerId;
  String? _selectedTargetStatus1;
  String? _selectedTargetStatus2;
  String? _selectedTargetStatus3;

  String? _selectedSiteId;
  List<Map<String, dynamic>> _siteList = [];

  String? _selectedAdminId;
  List<Map<String, dynamic>> _adminList = [];

  List<Map<String, dynamic>> _messagingManagerList = [];
  String? _selectedManagerId;
  List<String> _selectedTargetSites = [];

  // ★ ⑤ メール転送相手先リスト・選択ID
  String? _selectedMailWhitelistId;
  List<Map<String, dynamic>> _mailWhitelistList = [];

  // ★ ⑥ 運送業者マスタ用リスト・選択ID
  String? _selectedShippingCompanyId;
  List<Map<String, dynamic>> _shippingCompanyList = [];

  // ダウンロード用チェックボックスの状態
  bool _chkOrderHistory = false;       // 受注履歴
  bool _chkReturnHistory = false;      // 返却履歴
  bool _chkRepairHistory = false;      // 故障/交換履歴
  bool _chkMessages = false;           // メッセージ
  bool _chkSites = false;              // 現場名
  bool _chkAdmins = false;             // 管理者
  bool _chkMessagingMatrix = false;    // 送信設定
  bool _chkMailWhitelist = false;      // ★ メール転送
  bool _chkShippingCompanies = false;  // 運送業者
  bool _chkNotificationSettings = false; // ★ 通知設定
  bool _chkPasswords = false;          // パスワード

  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    _initPageData();
  }

  Future<void> _initPageData() async {
    await _fetchSites();
    await _fetchAdmins();
    await _fetchMessagingManagers();
    await _fetchMailWhitelistDomains();
    await _fetchShippingCompanies();
    await _fetchNotificationSettings();
  }

  @override
  void dispose() {
    _siteController.dispose();
    _siteRoomIdController.dispose();
    _adminController.dispose();
    _pass1Controller.dispose();
    _pass2Controller.dispose();
    _managerNameController.dispose();
    _chatworkIdController.dispose();
    _mailVendorNameController.dispose();
    _mailDomainController.dispose();
    _mailRoomIdController.dispose();
    _shippingCompanyNameController.dispose();
    _sortOrderController.dispose();
    _trackingUrlController.dispose();
    for (final c in _notifyTimeControllers) {
      c.dispose();
    }
    _notifyRoomIdController.dispose();
    _periodFromController.dispose();
    _periodToController.dispose();
    super.dispose();
  }

  String _toHalfWidthDigits(String input) {
    const fullWidth = '０１２３４５６７８９';
    const halfWidth = '0123456789';
    final buffer = StringBuffer();
    for (final ch in input.runes) {
      final charStr = String.fromCharCode(ch);
      final idx = fullWidth.indexOf(charStr);
      buffer.write(idx != -1 ? halfWidth[idx] : charStr);
    }
    return buffer.toString();
  }

  String? _normalizeRoomId(String raw) {
    final trimmed = _toHalfWidthDigits(raw).trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  // ★ ドメイン正規化（先頭の@や空白を除去して小文字化）
  String _normalizeDomain(String raw) {
    return raw
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'^@+'), '')
        .replaceAll(RegExp(r'\s+'), '');
  }

  // ★ メッセージ出力用：email の source_id（Message-ID）から @ 以下のドメインだけを取り出す
  String _formatMessageSourceIdForExcel(Map<String, dynamic> row) {
    final rawId = row['source_id']?.toString().trim() ?? '';
    if (rawId.isEmpty) return '';

    final sourceType = row['source_type']?.toString().trim().toLowerCase() ?? '';
    if (sourceType == 'email') {
      final cleaned = rawId.replaceAll('<', '').replaceAll('>', '').trim();
      final atIndex = cleaned.lastIndexOf('@');
      if (atIndex >= 0 && atIndex < cleaned.length - 1) {
        return cleaned.substring(atIndex + 1).trim();
      }
      return cleaned;
    }
    return rawId;
  }

  String? _normalizeTrackingUrl(String raw) {
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  String? _normalizeNotifyTime(String raw) {
    final normalized = _toHalfWidthDigits(raw)
        .replaceAll('：', ':')
        .trim();
    if (normalized.isEmpty) return null;

    int? hour;
    int? minute;

    final colonMatch = RegExp(r'^(\d{1,2}):(\d{1,2})$').firstMatch(normalized);
    if (colonMatch != null) {
      hour = int.tryParse(colonMatch.group(1)!);
      minute = int.tryParse(colonMatch.group(2)!);
    } else if (RegExp(r'^\d{3,4}$').hasMatch(normalized)) {
      final digits = normalized;
      final splitIndex = digits.length == 3 ? 1 : 2;
      hour = int.tryParse(digits.substring(0, splitIndex));
      minute = int.tryParse(digits.substring(splitIndex));
    }

    if (hour == null || minute == null) return null;
    if (hour < 0 || hour > 23 || minute < 0 || minute > 59) return null;

    final hh = hour.toString().padLeft(2, '0');
    final mm = minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  String? _normalizeAndValidatePeriodDate(String raw) {
    final normalized = _toHalfWidthDigits(raw)
        .replaceAll('－', '-')
        .replaceAll('ー', '-')
        .replaceAll('−', '-')
        .replaceAll('／', '/')
        .trim();

    if (normalized.isEmpty) return null;

    if (!RegExp(r'^[0-9/-]+$').hasMatch(normalized)) {
      return null;
    }

    int? year;
    int? month;
    int? day;

    if (RegExp(r'^\d{8}$').hasMatch(normalized)) {
      year = int.tryParse(normalized.substring(0, 4));
      month = int.tryParse(normalized.substring(4, 6));
      day = int.tryParse(normalized.substring(6, 8));
    } else {
      final sepMatch = RegExp(r'^(\d{4})[/-](\d{1,2})[/-](\d{1,2})$').firstMatch(normalized);
      if (sepMatch == null) return null;
      year = int.tryParse(sepMatch.group(1)!);
      month = int.tryParse(sepMatch.group(2)!);
      day = int.tryParse(sepMatch.group(3)!);
    }

    if (year == null || month == null || day == null) return null;
    if (year < 2026 || year > 2030) return null;
    if (month < 1 || month > 12) return null;
    if (day < 1 || day > 31) return null;

    final yyyy = year.toString().padLeft(4, '0');
    final mm = month.toString().padLeft(2, '0');
    final dd = day.toString().padLeft(2, '0');
    return '$yyyy-$mm-$dd';
  }

  String _formatLoadedPeriodText(dynamic raw) {
    if (raw == null) return '';
    final str = raw.toString().trim();
    if (str.isEmpty) return '';
    return _normalizeAndValidatePeriodDate(str) ?? str.replaceAll('/', '-');
  }

  int? _parseIntNullable(dynamic val) {
    if (val == null) return null;
    if (val is int) return val;
    return int.tryParse(val.toString());
  }

  // ==========================================
  // ★ ⑤ メール転送相手先設定（mail_whitelist_domains）
  // ==========================================
  Future<void> _fetchMailWhitelistDomains({bool clearInputs = true}) async {
    try {
      final response = await _supabase
          .from('mail_whitelist_domains')
          .select()
          .eq('is_active', true).order('id', ascending: true);
      setState(() {
        _mailWhitelistList = List<Map<String, dynamic>>.from(response);
        _selectedMailWhitelistId = null;
        if (clearInputs) {
          _mailVendorNameController.clear();
          _mailDomainController.clear();
          _mailRoomIdController.clear();
        }
      });
    } catch (e) {
      _showSnackBar('メール転送相手先の取得に失敗しました: $e');
    }
  }

  Future<void> _addMailWhitelistDomain() async {
    final vendorName = _mailVendorNameController.text.trim();
    final domain = _normalizeDomain(_mailDomainController.text);
    final roomId = _normalizeRoomId(_mailRoomIdController.text);

    if (vendorName.isEmpty) {
      _showSnackBar('会社名を入力してください');
      return;
    }
    if (domain.isEmpty) {
      _showSnackBar('ドメイン（@を除く）を入力してください');
      return;
    }
    if (roomId == null) {
      _showSnackBar('Chatwork roomID（必須）を入力してください');
      return;
    }

    setState(() => _isLoading = true);
    try {
      final existing = await _supabase
          .from('mail_whitelist_domains')
          .select()
          .eq('domain', domain)
          .maybeSingle();

      if (existing != null) {
        if (existing['is_active'] == true) {
          _showSnackBar('そのドメイン「$domain」は既に登録されています（変更はプルダウン選択後に「更新」を押してください）');
          return;
        }
        final restore = await _showDialog(
          '復元確認',
          '削除済みのドメイン「$domain」を復元して上書きしますか？\n会社名: $vendorName\nChatwork roomID: $roomId',
        );
        if (restore == true) {
          await _supabase.from('mail_whitelist_domains').update({
            'vendor_name': vendorName,
            'chatwork_room_id': roomId,
            'is_active': true,
          }).eq('id', existing['id']);
          _showSnackBar('メール転送相手先「$vendorName」（$domain）を復元しました');
          await _fetchMailWhitelistDomains(clearInputs: true);
        }
        return;
      }

      await _supabase.from('mail_whitelist_domains').insert({
        'vendor_name': vendorName,
        'domain': domain,
        'chatwork_room_id': roomId,
        'is_active': true,
      });
      _showSnackBar('メール転送相手先「$vendorName」（$domain）を追加しました');
      await _fetchMailWhitelistDomains(clearInputs: true);
    } catch (e) {
      _showSnackBar('追加に失敗しました: $e');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _updateMailWhitelistDomain() async {
    if (_selectedMailWhitelistId == null) {
      _showSnackBar('更新する相手先をプルダウンから選択してください');
      return;
    }

    final vendorName = _mailVendorNameController.text.trim();
    final domain = _normalizeDomain(_mailDomainController.text);
    final roomId = _normalizeRoomId(_mailRoomIdController.text);

    if (vendorName.isEmpty) {
      _showSnackBar('会社名を入力してください');
      return;
    }
    if (domain.isEmpty) {
      _showSnackBar('ドメイン（@を除く）を入力してください');
      return;
    }
    if (roomId == null) {
      _showSnackBar('Chatwork roomID（必須）を入力してください');
      return;
    }

    final isDuplicateOther = _mailWhitelistList.any((e) {
      if (e['id'].toString() == _selectedMailWhitelistId) return false;
      return _normalizeDomain(e['domain']?.toString() ?? '') == domain;
    });
    if (isDuplicateOther) {
      _showSnackBar('そのドメイン「$domain」は既に他の行で登録されています');
      return;
    }

    final confirm = await _showDialog(
      '更新確認',
      'メール転送相手先「$vendorName」を更新してもよろしいですか？\nドメイン: $domain\nChatwork roomID: $roomId',
    );
    if (confirm != true) return;

    setState(() => _isLoading = true);
    try {
      await _supabase.from('mail_whitelist_domains').update({
        'vendor_name': vendorName,
        'domain': domain,
        'chatwork_room_id': roomId,
      }).eq('id', _selectedMailWhitelistId!);
      _showSnackBar('メール転送相手先「$vendorName」を更新しました');
      await _fetchMailWhitelistDomains(clearInputs: true);
    } catch (e) {
      _showSnackBar('更新に失敗しました: $e');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _deleteMailWhitelistDomain() async {
    if (_selectedMailWhitelistId == null) {
      _showSnackBar('削除する相手先をプルダウンから選択してください');
      return;
    }

    final item = _mailWhitelistList.firstWhere(
      (e) => e['id'].toString() == _selectedMailWhitelistId,
      orElse: () => {},
    );
    if (item.isEmpty) return;

    final confirm = await _showDialog(
      '削除確認',
      'メール転送相手先「${item['vendor_name']}（${item['domain']}）」を削除してもよろしいですか？',
    );
    if (confirm != true) return;

    setState(() => _isLoading = true);
    try {
      await _supabase
          .from('mail_whitelist_domains').update({'is_active': false}).eq('id', _selectedMailWhitelistId!);
      _showSnackBar('メール転送相手先を削除済にしました');
      await _fetchMailWhitelistDomains(clearInputs: true);
    } catch (e) {
      _showSnackBar('削除に失敗しました: $e');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  // ==========================================
  // ★ ⑦ 通知設定の取得・保存
  // ==========================================
  Future<void> _fetchNotificationSettings() async {
    try {
      final row = await _supabase
          .from('notification_settings')
          .select()
          .eq('id', 1)
          .maybeSingle();

      if (!mounted) return;

      if (row == null) {
        setState(() {
          for (final c in _notifyTimeControllers) {
            c.clear();
          }
          _notifyRoomIdController.clear();
          _selectedMentionManagerId = null;
          _selectedTargetStatus1 = '確認中';
          _selectedTargetStatus2 = null;
          _selectedTargetStatus3 = null;
          _periodFromController.clear();
          _periodToController.clear();
        });
        return;
      }

      final int? rawMgrId = _parseIntNullable(row['mention_manager_id']);
      final bool existsInManagers = rawMgrId != null &&
          _messagingManagerList.any((m) => _parseIntNullable(m['id']) == rawMgrId);

      setState(() {
        for (int i = 0; i < 5; i++) {
          final key = 'notify_time_${i + 1}';
          final rawVal = row[key]?.toString().trim() ?? '';
          _notifyTimeControllers[i].text =
              rawVal.length >= 5 && RegExp(r'^\d{2}:\d{2}').hasMatch(rawVal)
                  ? rawVal.substring(0, 5)
                  : rawVal;
        }
        _notifyRoomIdController.text = row['chatwork_room_id']?.toString() ?? '';
        _selectedMentionManagerId = existsInManagers ? rawMgrId : null;
        _selectedTargetStatus1 = row['target_status_1']?.toString().trim().isNotEmpty == true
            ? row['target_status_1'].toString().trim()
            : null;
        _selectedTargetStatus2 = row['target_status_2']?.toString().trim().isNotEmpty == true
            ? row['target_status_2'].toString().trim()
            : null;
        _selectedTargetStatus3 = row['target_status_3']?.toString().trim().isNotEmpty == true
            ? row['target_status_3'].toString().trim()
            : null;
        _periodFromController.text = _formatLoadedPeriodText(row['period_from']);
        _periodToController.text = _formatLoadedPeriodText(row['period_to']);
      });
    } catch (e) {
      _showSnackBar('通知設定の取得に失敗しました: $e');
    }
  }

  Future<void> _saveNotificationSettings() async {
    final List<String?> normalizedTimes = [];
    for (int i = 0; i < 5; i++) {
      final raw = _notifyTimeControllers[i].text.trim();
      if (raw.isEmpty) {
        normalizedTimes.add(null);
      } else {
        final formatted = _normalizeNotifyTime(raw);
        if (formatted == null) {
          _showSnackBar('通知時刻 ${i + 1}）は「08:00」のような時分形式で入力してください');
          return;
        }
        normalizedTimes.add(formatted);
      }
    }

    final rawFrom = _periodFromController.text.trim();
    final rawTo = _periodToController.text.trim();

    String? validatedFrom;
    String? validatedTo;

    if (rawFrom.isNotEmpty) {
      validatedFrom = _normalizeAndValidatePeriodDate(rawFrom);
      if (validatedFrom == null) {
        _showSnackBar('対象期間（開始日）は 2026-01-01 ～ 2030-12-31 の年月日で入力してください');
        return;
      }
    }

    if (rawTo.isNotEmpty) {
      validatedTo = _normalizeAndValidatePeriodDate(rawTo);
      if (validatedTo == null) {
        _showSnackBar('対象期間（終了日）は 2026-01-01 ～ 2030-12-31 の年月日で入力してください');
        return;
      }
    }

    if (validatedFrom != null && validatedTo == null) {
      validatedTo = '2030-12-31';
    } else if (validatedFrom == null && validatedTo != null) {
      validatedFrom = '2026-01-01';
    }

    if (validatedFrom != null &&
        validatedTo != null &&
        validatedFrom.compareTo(validatedTo) > 0) {
      _showSnackBar('対象期間は開始日 ≦ 終了日となるように入力してください');
      return;
    }

    final roomId = _normalizeRoomId(_notifyRoomIdController.text);

    setState(() => _isLoading = true);
    try {
      await _supabase.from('notification_settings').upsert({
        'id': 1,
        'notify_time_1': normalizedTimes[0],
        'notify_time_2': normalizedTimes[1],
        'notify_time_3': normalizedTimes[2],
        'notify_time_4': normalizedTimes[3],
        'notify_time_5': normalizedTimes[4],
        'chatwork_room_id': roomId,
        'mention_manager_id': _selectedMentionManagerId,
        'target_status_1': _selectedTargetStatus1,
        'target_status_2': _selectedTargetStatus2,
        'target_status_3': _selectedTargetStatus3,
        'period_from': validatedFrom,
        'period_to': validatedTo,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      });

      _showSnackBar('通知設定を保存しました');
      await _fetchNotificationSettings();
    } catch (e) {
      _showSnackBar('通知設定の保存に失敗しました: $e');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _fetchSites({bool clearInputs = true}) async {
    try {
      final response = await _supabase
          .from('sites')
          .select()
          .eq('is_deleted', false)
          .order('name', ascending: true);
      setState(() {
        _siteList = List<Map<String, dynamic>>.from(response);
        _selectedSiteId = null;
        if (clearInputs) {
          _siteController.clear();
          _siteRoomIdController.clear();
        }
      });
    } catch (e) {
      _showSnackBar('現場一覧の取得に失敗しました: $e');
    }
  }

  Future<void> _addSite() async {
    final name = _siteController.text.trim();
    final roomId = _normalizeRoomId(_siteRoomIdController.text);

    if (name.isEmpty) {
      _showSnackBar('現場名を入力してください');
      return;
    }

    setState(() => _isLoading = true);
    try {
      final existing = await _supabase
          .from('sites')
          .select()
          .eq('name', name)
          .maybeSingle();

      if (existing != null) {
        if (existing['is_deleted'] == true) {
          final restore = await _showDialog('復元確認', '削除済みの現場「$name」を復元しますか？');
          if (restore == true) {
            final updatePayload = <String, dynamic>{'is_deleted': false};
            if (roomId != null) {
              updatePayload['chatwork_room_id'] = roomId;
            }
            await _supabase.from('sites').update(updatePayload).eq('id', existing['id']);
            _showSnackBar('現場「$name」を復元しました');
            await _fetchSites(clearInputs: true);
          }
        } else {
          _showSnackBar('その現場名は既に登録されています（roomID変更はプルダウン選択後に「更新」を押してください）');
        }
      } else {
        await _supabase.from('sites').insert({
          'name': name,
          'chatwork_room_id': roomId,
          'is_deleted': false,
        });
        _showSnackBar(
          roomId != null
              ? '現場「$name」（roomID: $roomId）を追加しました'
              : '現場「$name」（roomID未設定）を追加しました',
        );
        await _fetchSites(clearInputs: true);
      }
    } catch (e) {
      _showSnackBar('追加に失敗しました: $e');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _updateSite() async {
    if (_selectedSiteId == null) {
      _showSnackBar('更新する現場をプルダウンから選択してください');
      return;
    }

    final name = _siteController.text.trim();
    final roomId = _normalizeRoomId(_siteRoomIdController.text);

    if (name.isEmpty) {
      _showSnackBar('現場名を入力してください');
      return;
    }

    final confirm = await _showDialog(
      '更新確認',
      '現場「$name」の情報を更新してもよろしいですか？\nChatwork roomID: ${roomId ?? "未設定（通知なし）"}',
    );
    if (confirm != true) return;

    setState(() => _isLoading = true);
    try {
      await _supabase.from('sites').update({
        'name': name,
        'chatwork_room_id': roomId,
      }).eq('id', _selectedSiteId!);

      _showSnackBar('現場「$name」を更新しました');
      await _fetchSites(clearInputs: true);
    } catch (e) {
      _showSnackBar('更新に失敗しました: $e');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _deleteSite() async {
    if (_selectedSiteId == null) {
      _showSnackBar('削除する現場を選択してください');
      return;
    }
    final site = _siteList.firstWhere((e) => e['id'].toString() == _selectedSiteId);
    final confirm = await _showDialog('削除確認', '現場「${site['name']}」を削除してもよろしいですか？');
    if (confirm != true) return;

    setState(() => _isLoading = true);
    try {
      await _supabase.from('sites').update({'is_deleted': true}).eq('id', _selectedSiteId!);
      _showSnackBar('現場「${site['name']}」を削除しました');
      await _fetchSites(clearInputs: true);
    } catch (e) {
      _showSnackBar('削除に失敗しました: $e');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _fetchAdmins() async {
    try {
      final response = await _supabase
          .from('admins')
          .select()
          .eq('is_deleted', false)
          .order('name', ascending: true);
      setState(() {
        _adminList = List<Map<String, dynamic>>.from(response);
        _selectedAdminId = null;
      });
    } catch (e) {
      _showSnackBar('管理者一覧の取得に失敗しました: $e');
    }
  }

  Future<void> _addAdmin() async {
    final name = _adminController.text.trim();
    if (name.isEmpty) {
      _showSnackBar('管理者名を入力してください');
      return;
    }
    setState(() => _isLoading = true);
    try {
      final existing = await _supabase
          .from('admins')
          .select()
          .eq('name', name)
          .maybeSingle();

      if (existing != null) {
        if (existing['is_deleted'] == true) {
          final restore = await _showDialog('復元確認', '削除済みの管理者「$name」を復元しますか？');
          if (restore == true) {
            final existingId = existing['id'];
            await _supabase.from('admins').update({'is_deleted': false}).eq('id', existingId);
            _showSnackBar('管理者「$name」を復元しました');
            _adminController.clear();
            _fetchAdmins();
          }
        } else {
          _showSnackBar('その管理者名は既に登録されています');
        }
      } else {
        await _supabase.from('admins').insert({'name': name, 'is_deleted': false});
        _showSnackBar('管理者「$name」を追加しました');
        _adminController.clear();
        _fetchAdmins();
      }
    } catch (e) {
      _showSnackBar('追加に失敗しました: $e');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _deleteAdmin() async {
    if (_selectedAdminId == null) {
      _showSnackBar('削除する管理者を選択してください');
      return;
    }
    final admin = _adminList.firstWhere(
      (e) => e['id'].toString() == _selectedAdminId,
      orElse: () => {},
    );

    if (admin.isEmpty) {
      _showSnackBar('選択された管理者が見つかりません');
      return;
    }

    final confirm = await _showDialog('削除確認', '管理者「${admin['name']}」を削除してもよろしいですか？');
    if (confirm != true) return;

    setState(() => _isLoading = true);
    try {
      final int adminId = int.parse(_selectedAdminId!);
      final response = await _supabase
          .from('admins')
          .update({'is_deleted': true})
          .eq('id', adminId)
          .select();

      if (response.isNotEmpty) {
        _showSnackBar('管理者「${admin['name']}」を削除しました');
        await _fetchAdmins();
      } else {
        _showSnackBar('更新対象の管理者レコードが見つかりませんでした');
      }
    } catch (e) {
      _showSnackBar('削除に失敗しました: $e');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _fetchMessagingManagers() async {
    try {
      final managersRes = await _supabase
          .from('messaging_managers')
          .select()
          .order('id', ascending: true);
      List<Map<String, dynamic>> combined = [];
      for (var mgr in managersRes) {
        final sitesRes = await _supabase
            .from('manager_target_sites')
            .select('site_name')
            .eq('manager_id', mgr['id']);

        List<String> sites = List<String>.from(sitesRes.map((s) => s['site_name'].toString()));

        combined.add({
          ...mgr,
          'target_sites': sites,
        });
      }

      setState(() {
        _messagingManagerList = combined;
        _selectedManagerId = null;
        _managerNameController.clear();
        _chatworkIdController.clear();
        _selectedTargetSites = [];
        if (_selectedMentionManagerId != null &&
            !_messagingManagerList.any((m) => _parseIntNullable(m['id']) == _selectedMentionManagerId)) {
          _selectedMentionManagerId = null;
        }
      });
    } catch (e) {
      _showSnackBar('メッセージ送信設定の取得に失敗しました: $e');
    }
  }

  String _normalizeName(String name) {
    return name.replaceAll(RegExp(r'\s+'), '');
  }

  Future<void> _addMessagingManager() async {
    final rawName = _managerNameController.text.trim();
    final chatworkId = _chatworkIdController.text.trim();
    if (rawName.isEmpty) {
      _showSnackBar('現場責任者名を入力してください');
      return;
    }

    if (chatworkId.isEmpty) {
      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('入力エラー'),
          content: const Text('ChatworkアカウントIDを入力してください。\nメンション機能に必須の項目です。'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK')),
          ],
        ),
      );
      return;
    }

    final normalizedInput = _normalizeName(rawName);
    final isDuplicate = _messagingManagerList.any((mgr) {
      final existingNormalized = _normalizeName(mgr['manager_name'] ?? '');
      return existingNormalized == normalizedInput;
    });

    if (isDuplicate) {
      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('登録エラー'),
          content: Text('既に「$rawName」さんは登録済みです。'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK')),
          ],
        ),
      );
      return;
    }

    if (_selectedTargetSites.isEmpty) {
      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('確認'),
          content: const Text('担当現場を選択してください。複数選択も可能です。\nもしくは「全現場」を選んで「追加」を押してください'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK')),
          ],
        ),
      );
      return;
    }

    final confirm = await _showDialog('追加確認', '現場責任者「$rawName」を追加してもよろしいですか？');
    if (confirm != true) return;

    setState(() => _isLoading = true);
    try {
      final insertRes = await _supabase.from('messaging_managers').insert({
        'manager_name': rawName,
        'chatwork_id': chatworkId,
        'send_line': false,
        'line_user_id': '',
      }).select().single();

      final int managerId = insertRes['id'];

      if (_selectedTargetSites.isNotEmpty) {
        List<Map<String, dynamic>> siteRows = _selectedTargetSites.map((site) {
          return {
            'manager_id': managerId,
            'site_name': site,
          };
        }).toList();

        await _supabase.from('manager_target_sites').insert(siteRows);
      }

      _showSnackBar('現場責任者「$rawName」を追加しました');
      await _fetchMessagingManagers();
      await _fetchNotificationSettings();
    } catch (e) {
      _showSnackBar('追加に失敗しました: $e');
    } finally {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _updateMessagingManager() async {
    if (_selectedManagerId == null) {
      _showSnackBar('更新する現場責任者をプルダウンから選択してください');
      return;
    }
    final rawName = _managerNameController.text.trim();
    final chatworkId = _chatworkIdController.text.trim();

    if (rawName.isEmpty) {
      _showSnackBar('現場責任者名を入力してください');
      return;
    }

    if (chatworkId.isEmpty) {
      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('入力エラー'),
          content: const Text('ChatworkアカウントIDを入力してください。'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK')),
          ],
        ),
      );
      return;
    }

    final normalizedInput = _normalizeName(rawName);
    final isDuplicateOther = _messagingManagerList.any((mgr) {
      if (mgr['id'].toString() == _selectedManagerId) return false;
      final existingNormalized = _normalizeName(mgr['manager_name'] ?? '');
      return existingNormalized == normalizedInput;
    });

    if (isDuplicateOther) {
      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('登録エラー'),
          content: Text('既に「$rawName」さんは登録済みです。'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK')),
          ],
        ),
      );
      return;
    }

    if (_selectedTargetSites.isEmpty) {
      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('確認'),
          content: const Text('担当現場を選択してください。複数選択も可能です。\nもしくは「全現場」を選んで「更新」を押してください'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK')),
          ],
        ),
      );
      return;
    }

    final confirm = await _showDialog('更新確認', '現場責任者「$rawName」の情報を更新してもよろしいですか？');
    if (confirm != true) return;

    setState(() => _isLoading = true);
    try {
      final int managerId = int.parse(_selectedManagerId!);
      await _supabase.from('messaging_managers').update({
        'manager_name': rawName,
        'chatwork_id': chatworkId,
        'send_line': false,
        'line_user_id': '',
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }).eq('id', managerId);

      await _supabase.from('manager_target_sites').delete().eq('manager_id', managerId);

      if (_selectedTargetSites.isNotEmpty) {
        List<Map<String, dynamic>> siteRows = _selectedTargetSites.map((site) {
          return {
            'manager_id': managerId,
            'site_name': site,
          };
        }).toList();

        await _supabase.from('manager_target_sites').insert(siteRows);
      }

      _showSnackBar('現場責任者「$rawName」を更新しました');
      await _fetchMessagingManagers();
      await _fetchNotificationSettings();
    } catch (e) {
      _showSnackBar('更新に失敗しました: $e');
    } finally {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _deleteMessagingManager() async {
    if (_selectedManagerId == null) {
      _showSnackBar('削除する現場責任者をプルダウンから選択してください');
      return;
    }
    final mgr = _messagingManagerList.firstWhere((e) => e['id'].toString() == _selectedManagerId);
    final confirm = await _showDialog('削除確認', '責任者「${mgr['manager_name']}」の設定を削除してもよろしいですか？');
    if (confirm != true) return;

    setState(() => _isLoading = true);
    try {
      await _supabase.from('messaging_managers').delete().eq('id', _selectedManagerId!);
      _showSnackBar('削除しました');
      await _fetchMessagingManagers();
      await _fetchNotificationSettings();
    } catch (e) {
      _showSnackBar('削除に失敗しました: $e');
    } finally {
      setState(() => _isLoading = false);
    }
  }

  // ==========================================
  // ★ ⑥ 運送業者マスタ管理
  // ==========================================
  Future<void> _fetchShippingCompanies() async {
    try {
      final response = await _supabase
          .from('shipping_companies')
          .select()
          .order('sort_order', ascending: true)
          .order('id', ascending: true);
      setState(() {
        _shippingCompanyList = List<Map<String, dynamic>>.from(response);
        _selectedShippingCompanyId = null;
        _shippingCompanyNameController.clear();
        _sortOrderController.clear();
        _trackingUrlController.clear();
      });
    } catch (e) {
      _showSnackBar('運送業者一覧の取得に失敗しました: $e');
    }
  }

  Future<void> _addShippingCompany() async {
    final name = _shippingCompanyNameController.text.trim();
    final rawSortOrder = _sortOrderController.text.trim();
    final trackingUrl = _normalizeTrackingUrl(_trackingUrlController.text);

    if (name.isEmpty) {
      _showSnackBar('運送業者名を入力してください');
      return;
    }

    final isDuplicate = _shippingCompanyList
        .any((c) => _normalizeName(c['name'] ?? '') == _normalizeName(name));
    if (isDuplicate) {
      _showSnackBar('その運送業者は既に登録されています');
      return;
    }

    final normalizedOrder = _toHalfWidthDigits(rawSortOrder);
    if (normalizedOrder.isEmpty || !RegExp(r'^\d+$').hasMatch(normalizedOrder)) {
      _showSnackBar('表示順は数字（半角・全角）で入力してください');
      return;
    }
    final int sortOrder = int.parse(normalizedOrder);

    setState(() => _isLoading = true);
    try {
      await _supabase.from('shipping_companies').insert({
        'name': name,
        'sort_order': sortOrder,
        'tracking_url': trackingUrl,
      });
      _showSnackBar('運送業者「$name」（表示順: $sortOrder）を追加しました');
      await _fetchShippingCompanies();
    } catch (e) {
      _showSnackBar('追加に失敗しました: $e');
    } finally {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _updateShippingCompany() async {
    if (_selectedShippingCompanyId == null) {
      _showSnackBar('更新する運送業者をプルダウンから選択してください');
      return;
    }

    final name = _shippingCompanyNameController.text.trim();
    final rawSortOrder = _sortOrderController.text.trim();
    final trackingUrl = _normalizeTrackingUrl(_trackingUrlController.text);

    if (name.isEmpty) {
      _showSnackBar('運送業者名を入力してください');
      return;
    }

    final normalizedOrder = _toHalfWidthDigits(rawSortOrder);
    if (normalizedOrder.isEmpty || !RegExp(r'^\d+$').hasMatch(normalizedOrder)) {
      _showSnackBar('表示順は数字（半角・全角）で入力してください');
      return;
    }
    final int sortOrder = int.parse(normalizedOrder);

    final confirm = await _showDialog(
      '更新確認',
      '運送業者「$name」（表示順: $sortOrder）に更新してもよろしいですか？\n追跡URL: ${trackingUrl ?? "未設定"}',
    );
    if (confirm != true) return;

    setState(() => _isLoading = true);
    try {
      await _supabase.from('shipping_companies').update({
        'name': name,
        'sort_order': sortOrder,
        'tracking_url': trackingUrl,
      }).eq('id', _selectedShippingCompanyId!);
      _showSnackBar('運送業者を更新しました');
      await _fetchShippingCompanies();
    } catch (e) {
      _showSnackBar('更新に失敗しました: $e');
    } finally {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _deleteShippingCompany() async {
    if (_selectedShippingCompanyId == null) {
      _showSnackBar('削除する運送業者を選択してください');
      return;
    }

    final company = _shippingCompanyList.firstWhere(
      (e) => e['id'].toString() == _selectedShippingCompanyId,
      orElse: () => {},
    );
    if (company.isEmpty) return;

    final confirm = await _showDialog('削除確認', '運送業者「${company['name']}」を削除してもよろしいですか？');
    if (confirm != true) return;

    setState(() => _isLoading = true);
    try {
      await _supabase
          .from('shipping_companies')
          .delete()
          .eq('id', _selectedShippingCompanyId!);
      _showSnackBar('運送業者「${company['name']}」を削除しました');
      await _fetchShippingCompanies();
    } catch (e) {
      _showSnackBar('削除に失敗しました: $e');
    } finally {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _addMessagingMatrixSheet(Excel excel) async {
    final Sheet sheet = excel['送信設定'];
    final sitesRes = await _supabase
        .from('sites')
        .select('name')
        .eq('is_deleted', false)
        .order('name', ascending: true);

    final List<String> siteNames = List<String>.from(sitesRes.map((s) => s['name'].toString()));

    final List<TextCellValue> headerRow = [
      TextCellValue('現場責任者＼現場名'),
      TextCellValue('Chatwork ID'),
      TextCellValue('全現場'),
      ...siteNames.map((name) => TextCellValue(name)),
      TextCellValue('LINE'),
      TextCellValue('LINE_UserID'),
    ];
    sheet.appendRow(headerRow);

    for (int col = 0; col < headerRow.length; col++) {
      final cell = sheet.cell(CellIndex.indexByColumnRow(columnIndex: col, rowIndex: 0));
      cell.cellStyle = CellStyle(horizontalAlign: HorizontalAlign.Center);
    }

    final managersRes = await _supabase
        .from('messaging_managers')
        .select()
        .order('id', ascending: true);

    int rowIndex = 1;
    for (var mgr in managersRes) {
      final managerId = mgr['id'];
      final sitesForMgrRes = await _supabase
          .from('manager_target_sites')
          .select('site_name')
          .eq('manager_id', managerId);

      final Set<String> assignedSites = Set<String>.from(sitesForMgrRes.map((s) => s['site_name'].toString()));

      final bool isAllSites = assignedSites.contains('全現場');
      final bool sendLine = mgr['send_line'] == true;

      final List<TextCellValue> rowData = [
        TextCellValue(mgr['manager_name']?.toString() ?? ''),
        TextCellValue(mgr['chatwork_id']?.toString() ?? ''),
        TextCellValue(isAllSites ? '〇' : ''),
      ];

      for (var siteName in siteNames) {
        rowData.add(TextCellValue(assignedSites.contains(siteName) ? '〇' : ''));
      }

      rowData.add(TextCellValue(sendLine ? '〇' : ''));
      rowData.add(TextCellValue(mgr['line_user_id']?.toString() ?? ''));

      sheet.appendRow(rowData);

      for (int col = 0; col < rowData.length; col++) {
        final cell = sheet.cell(CellIndex.indexByColumnRow(columnIndex: col, rowIndex: rowIndex));
        cell.cellStyle = CellStyle(horizontalAlign: HorizontalAlign.Center);
      }
      rowIndex++;
    }
  }

  bool _hasDueTimeType(dynamic rawVal, String target) {
    if (rawVal == null) return false;
    final tokens = rawVal
        .toString()
        .split(RegExp(r'[,、\s]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty);
    return tokens.contains(target);
  }

  Future<void> _exportToExcel() async {
    if (!_chkOrderHistory &&
        !_chkReturnHistory &&
        !_chkRepairHistory &&
        !_chkMessages &&
        !_chkSites &&
        !_chkAdmins &&
        !_chkMessagingMatrix &&
        !_chkMailWhitelist &&
        !_chkShippingCompanies &&
        !_chkNotificationSettings &&
        !_chkPasswords) {
      _showSnackBar('ダウンロードするデータ項目を選択してください');
      return;
    }
    if (!kIsWeb) {
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('案内'),
          content: const Text('データのダウンロード機能はパソコン（Webブラウザ）からご利用ください。\n※スマートフォンからはダウンロードできません。'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK')),
          ],
        ),
      );
      return;
    }

    setState(() => _isLoading = true);
    try {
      final excel = Excel.createExcel();

      if (_chkOrderHistory) {
        final data = await _supabase.from('orders_history').select();
        _addFormattedSheet(
          excel: excel,
          sheetName: '受注履歴',
          data: List<Map<String, dynamic>>.from(data),
          columnMap: {
            'history_id': 'No',
            'action_type': '種別',
            'original_id': '元No',
            'site': '現場名',
            'site_seq': '連番',
            'date': '発注日',
            'due': '希望納期',
            'due_time_type': '希望時間帯',
            'due_time': '希望時刻',
            'fast': '最短希望',
            'item': '販売品名',
            'lease_item': 'リース品名',
            'is_unsure_sale': 'レンタル悩み中',
            'pickup': '取りに行く',
            'delivery': '配達',
            'place': '場所',
            'shipping_company': '運送業者',
            'tracking_number': '追跡番号',
            'status': '状態',
            'admin_name': '入力者',
            'attachment_name': '添付',
            'action_at': '作成日時',
            'updated_at': '元更新日時',
            'ip_address': 'IPアドレス',
            'client_id': '端末情報',
            'user_agent': 'O/S',
          },
          dateFields: ['date', 'due'],
          dateTimeFields: ['action_at', 'updated_at'],
          checkFields: ['fast', 'is_unsure_sale', 'pickup'],
          customTextTransform: {
            'action_type': (val) {
              if (val == 'INSERT') return '新規';
              if (val == 'UPDATE') return '編集';
              if (val == 'DELETE') return '削除';
              return val?.toString() ?? '';
            },
            'delivery': (val) {
              if (val == null) return '';
              final str = val.toString().trim();
              if (str.isEmpty || str == 'false') return '';
              return '✓';
            },
          },
        );
      }

      if (_chkReturnHistory) {
        final rawData = await _supabase.from('returns_history').select();
        final formattedData = List<Map<String, dynamic>>.from(rawData).map((row) {
          final dueType = row['due_time_type'];
          return {
            ...row,
            '_due_am': _hasDueTimeType(dueType, '午前'),
            '_due_pm': _hasDueTimeType(dueType, '午後'),
            '_due_specified': _hasDueTimeType(dueType, '時刻指定'),
          };
        }).toList();

        _addFormattedSheet(
          excel: excel,
          sheetName: '返却履歴',
          data: formattedData,
          columnMap: {
            'history_id': 'No',
            'action_type': '種別',
            'original_id': '元No',
            'site': '現場名',
            'site_seq': '連番',
            'contact_date': '連絡日',
            'end_date': '返却希望日',
            '_due_am': '午前',
            '_due_pm': '午後',
            '_due_specified': '時刻指定',
            'specified_time': '希望時刻',
            'fast': '最短希望',
            'item': '品名',
            'place': '場所',
            'site_pickup': '現場引取',
            'direct_return': '直接返却',
            'hamacho': '浜町',
            'taisho': '大正',
            'status': '状態',
            'admin_name': '入力者',
            'attachment_name': '添付',
            'history_created_at': '作成日時',
            'updated_at': '元更新日時',
            'ip_address': 'IPアドレス',
            'client_id': '端末情報',
            'user_agent': 'O/S',
          },
          dateFields: ['contact_date', 'end_date'],
          dateTimeFields: ['history_created_at', 'updated_at'],
          checkFields: [
            '_due_am',
            '_due_pm',
            '_due_specified',
            'fast',
            'site_pickup',
            'direct_return',
            'hamacho',
            'taisho',
          ],
          customTextTransform: {
            'action_type': (val) {
              if (val == 'INSERT') return '新規';
              if (val == 'UPDATE') return '編集';
              if (val == 'DELETE') return '削除';
              return val?.toString() ?? '';
            },
          },
        );
      }

      if (_chkRepairHistory) {
        final data = await _supabase.from('repair_history').select();
        _addFormattedSheet(
          excel: excel,
          sheetName: '故障交換履歴',
          data: List<Map<String, dynamic>>.from(data),
          columnMap: {
            'history_id': 'No',
            'operation_type': '種別',
            'repair_id': '元No',
            'site': '現場名',
            'site_seq': '連番',
            'contact_date': '連絡日',
            'preferred_date': '希望日',
            'fast': '最短希望',
            'item': '品名・症状',
            'place': '場所',
            'is_exchange': '交換',
            'is_repair': '現場修理',
            'is_return': '返却',
            'status': '状態',
            'admin_name': '入力者',
            'attachment_name': '添付',
            'changed_at': '作成日時',
            'updated_at': '元更新日時',
            'ip_address': 'IPアドレス',
            'client_id': '端末情報',
            'user_agent': 'O/S',
          },
          dateFields: ['contact_date', 'preferred_date'],
          dateTimeFields: ['changed_at', 'updated_at'],
          checkFields: ['fast', 'is_exchange', 'is_repair', 'is_return'],
          customTextTransform: {
            'operation_type': (val) {
              if (val == 'INSERT') return '新規';
              if (val == 'UPDATE') return '編集';
              if (val == 'DELETE') return '削除';
              return val?.toString() ?? '';
            },
          },
        );
      }

      // ★ ① メッセージシート（項目追加＋email時は@以下のドメインのみ出力）
      if (_chkMessages) {
        final rawData = await _supabase.from('messages').select();
        final formattedData = List<Map<String, dynamic>>.from(rawData).map((row) {
          return {
            ...row,
            '_formatted_source_id': _formatMessageSourceIdForExcel(row),
          };
        }).toList();

        _addFormattedSheet(
          excel: excel,
          sheetName: 'メッセージ',
          data: formattedData,
          columnMap: {
            'id': 'No',
            'date': '登録日',
            'site_name': '現場名',
            'input_site': '入力現場',
            'content': 'メッセージ',
            'admin_name': '入力者',
            'source_type': '元情報',
            'source_seq': '元連番',
            '_formatted_source_id': 'email情報',
            'attachment_name': '添付',
            'created_at': '作成日時',
          },
          dateFields: ['date'],
          dateTimeFields: ['created_at'],
        );
      }

      if (_chkSites) {
        final data = await _supabase.from('sites').select();
        _addFormattedSheet(
          excel: excel,
          sheetName: '現場名',
          data: List<Map<String, dynamic>>.from(data),
          columnMap: {
            'id': 'No',
            'name': '現場名',
            'chatwork_room_id': 'ChatworkルームID',
            'site_seq': '発注連番',
            'return_seq': '返却連番',
            'repair_seq': '故障/交換連番',
            'is_deleted': 'フラグ',
            'created_at': '作成日時',
          },
          dateTimeFields: ['created_at'],
          customTextTransform: {
            'is_deleted': (val) => (val == true || val.toString().toLowerCase() == 'true') ? '削除済' : '',
          },
        );
      }

      if (_chkAdmins) {
        final data = await _supabase.from('admins').select();
        _addFormattedSheet(
          excel: excel,
          sheetName: '管理者',
          data: List<Map<String, dynamic>>.from(data),
          columnMap: {
            'id': 'No',
            'name': '管理者名',
            'is_deleted': 'フラグ',
            'created_at': '作成日時',
          },
          dateTimeFields: ['created_at'],
          customTextTransform: {
            'is_deleted': (val) => (val == true || val.toString().toLowerCase() == 'true') ? '削除済' : '',
          },
        );
      }

      if (_chkMessagingMatrix) {
        await _addMessagingMatrixSheet(excel);
      }

      // ★ ③ メール転送シートの追加
      if (_chkMailWhitelist) {
        final data = await _supabase
            .from('mail_whitelist_domains')
            .select()
            .order('id', ascending: true);
        _addFormattedSheet(
          excel: excel,
          sheetName: 'メール転送',
          data: List<Map<String, dynamic>>.from(data),
          columnMap: {
            'id': 'No',
            'vendor_name': '相手先名',
            'domain': 'ドメイン',
            'chatwork_room_id': 'ChatworkルームID',
            'is_active': 'フラグ',
            'created_at': '作成日時',
          },
          dateTimeFields: ['created_at'],
          customTextTransform: {'is_active': (val) => (val == false || val?.toString().toLowerCase() == 'false') ? '削除済' : ''},
        );
      }

      if (_chkShippingCompanies) {
        final data = await _supabase
            .from('shipping_companies')
            .select()
            .order('sort_order', ascending: true);
        _addFormattedSheet(
          excel: excel,
          sheetName: '運送業者',
          data: List<Map<String, dynamic>>.from(data),
          columnMap: {
            'id': 'No',
            'name': '運送業者名',
            'sort_order': '表示順',
            'tracking_url': '追跡URL',
            'created_at': '作成日時',
          },
          dateTimeFields: ['created_at'],
        );
      }

      // ★ ② 通知設定シートの追加
      if (_chkNotificationSettings) {
        final data = await _supabase
            .from('notification_settings')
            .select()
            .order('id', ascending: true);
        _addFormattedSheet(
          excel: excel,
          sheetName: '通知設定',
          data: List<Map<String, dynamic>>.from(data),
          columnMap: {
            'id': 'No',
            'notify_time_1': '通知時刻_1',
            'notify_time_2': '通知時刻_2',
            'notify_time_3': '通知時刻_3',
            'notify_time_4': '通知時刻_4',
            'notify_time_5': '通知時刻_5',
            'chatwork_room_id': '送り先_ChatworkルームID',
            'mention_manager_id': 'メンション対象',
            'target_status_1': '通知対象_1',
            'target_status_2': '通知対象_2',
            'target_status_3': '通知対象_3',
            'period_from': '対象期間_From',
            'period_to': '対象期間_To',
            'updated_at': '作成日時',
          },
          dateFields: ['period_from', 'period_to'],
          dateTimeFields: ['updated_at'],
        );
      }

      if (_chkPasswords) {
        final data = await _supabase.from('admin_passwords').select();
        _addFormattedSheet(
          excel: excel,
          sheetName: 'パスワード',
          data: List<Map<String, dynamic>>.from(data),
          columnMap: {
            'id': 'No',
            'password': 'パスワード',
          },
        );
      }

      if (excel.tables.containsKey('Sheet1')) {
        excel.delete('Sheet1');
      }
      if (excel.tables.containsKey('Sheet')) {
        excel.delete('Sheet');
      }

      final fileBytes = excel.encode();
      if (fileBytes != null) {
        final todayStr = DateFormat('yyyyMMdd').format(DateTime.now());
        final fileName = '発注返却システムデータ_$todayStr.xlsx';

        excel.save(fileName: fileName);
        _showSnackBar('ファイルをダウンロードしました');

        setState(() {
          _chkOrderHistory = false;
          _chkReturnHistory = false;
          _chkRepairHistory = false;
          _chkMessages = false;
          _chkSites = false;
          _chkAdmins = false;
          _chkMessagingMatrix = false;
          _chkMailWhitelist = false;
          _chkShippingCompanies = false;
          _chkNotificationSettings = false;
          _chkPasswords = false;
        });
      }
    } catch (e) {
      _showSnackBar('ダウンロードに失敗しました: $e');
    } finally {
      setState(() => _isLoading = false);
    }
  }

  void _addFormattedSheet({
    required Excel excel,
    required String sheetName,
    required List<Map<String, dynamic>> data,
    required Map<String, String> columnMap,
    List<String> dateFields = const [],
    List<String> dateTimeFields = const [],
    List<String> checkFields = const [],
    Map<String, String Function(dynamic)> customTextTransform = const {},
  }) {
    final Sheet sheet = excel[sheetName];
    final headerRow = columnMap.values.map((label) => TextCellValue(label)).toList();
    sheet.appendRow(headerRow);

    for (var row in data) {
      final List<CellValue> rowData = [];
      for (var key in columnMap.keys) {
        var val = row[key];
        String cellText = '';

        if (val != null) {
          if (customTextTransform.containsKey(key)) {
            cellText = customTextTransform[key]!(val);
          } else if (checkFields.contains(key)) {
            cellText = (val == true || val.toString().toLowerCase() == 'true') ? '✓' : '';
          } else if (dateFields.contains(key)) {
            final dt = DateTime.tryParse(val.toString());
            cellText = dt != null ? DateFormat('yyyy/MM/dd').format(dt) : val.toString();
          } else if (dateTimeFields.contains(key)) {
            final strVal = val.toString();
            final parseableStr = (strVal.contains('Z') || strVal.contains('+')) ? strVal : '${strVal}Z';
            final dt = DateTime.tryParse(parseableStr);

            cellText = dt != null ? DateFormat('yyyy/MM/dd HH:mm').format(dt.toLocal()) : strVal;
          } else {
            cellText = val.toString();
          }
        }
        rowData.add(TextCellValue(cellText));
      }
      sheet.appendRow(rowData);
    }
  }

  Future<void> _changePassword() async {
    final pass1 = _pass1Controller.text.trim();
    final pass2 = _pass2Controller.text.trim();
    if (pass1.isEmpty || pass2.isEmpty) {
      _showSnackBar('新しいパスワードを入力してください');
      return;
    }

    if (pass1 != pass2) {
      _showSnackBar('パスワードが一致しません');
      return;
    }

    final confirm = await _showDialog('変更確認', 'パスワードを変更してもよろしいですか？');
    if (confirm != true) return;

    setState(() => _isLoading = true);
    try {
      final existingRecords = await _supabase
          .from('admin_passwords')
          .select('id')
          .limit(1);

      if (existingRecords.isNotEmpty) {
        final firstId = existingRecords.first['id'];
        await _supabase
            .from('admin_passwords')
            .update({'password': pass1})
            .eq('id', firstId);
      } else {
        await _supabase
            .from('admin_passwords')
            .insert({'password': pass1});
      }

      _showSnackBar('パスワードを変更しました');
      _pass1Controller.clear();
      _pass2Controller.clear();
    } catch (e) {
      _showSnackBar('変更に失敗しました: $e');
    } finally {
      setState(() => _isLoading = false);
    }
  }

  void _showSnackBar(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<bool?> _showDialog(String title, String content) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(content),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('キャンセル')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('OK')),
        ],
      ),
    );
  }

  Widget _buildTargetStatusDropdown(String? value, ValueChanged<String?> onChanged) {
    const options = ['確認中'];
    return Expanded(
      child: Container(
        height: 42,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: Colors.black87, width: 1.5),
        ),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<String>(
            isExpanded: true,
            value: (value != null && options.contains(value)) ? value : null,
            hint: const Text('選択', style: TextStyle(fontSize: 13)),
            items: [
              const DropdownMenuItem<String>(
                value: null,
                child: Text('未選択', style: TextStyle(fontSize: 13)),
              ),
              ...options.map(
                (opt) => DropdownMenuItem<String>(
                  value: opt,
                  child: Text(opt, style: const TextStyle(fontSize: 13)),
                ),
              ),
            ],
            onChanged: onChanged,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const greenHeaderColor = Color(0xFF009955);
    const bgLightGreen = Color(0xFFDDEED9);
    const lightGreenColor = Color(0xFF4CAF50);

    return Scaffold(
      backgroundColor: bgLightGreen,
      appBar: AppBar(
        title: const Text('管理者業務', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.white)),
        centerTitle: true,
        backgroundColor: greenHeaderColor,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(12.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // --- ① 現場名追加・更新・削除 ---
                  const Text('①現場名追加・削除（Chatwork roomID）', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 2),
                  const Center(
                    child: Text(
                      '現場名とroomID(任意)を入力して「追加」、またはプルダウンから選んで「更新」・未選択時は「追加」',
                      style: TextStyle(fontSize: 11),
                      textAlign: TextAlign.center,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: Container(
                          height: 42,
                          color: Colors.white,
                          child: TextField(
                            controller: _siteController,
                            decoration: const InputDecoration(
                              labelText: '現場名',
                              border: OutlineInputBorder(),
                              contentPadding: EdgeInsets.symmetric(horizontal: 8),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        flex: 2,
                        child: Container(
                          height: 42,
                          color: Colors.white,
                          child: TextField(
                            controller: _siteRoomIdController,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Chatwork roomID（任意）',
                              border: OutlineInputBorder(),
                              contentPadding: EdgeInsets.symmetric(horizontal: 8),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        height: 38,
                        child: ElevatedButton(
                          onPressed: _addSite,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: greenHeaderColor,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                          ),
                          child: const Text('追加', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: Container(
                          height: 42,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          decoration: BoxDecoration(color: Colors.white, border: Border.all(color: Colors.grey)),
                          child: DropdownButtonHideUnderline(
                            child: DropdownButton<String>(
                              isExpanded: true,
                              value: _selectedSiteId,
                              items: _siteList.map((site) {
                                final rawRoomId = site['chatwork_room_id']?.toString().trim() ?? '';
                                final roomLabel = rawRoomId.isEmpty ? 'roomID: 未設定' : 'roomID: $rawRoomId';
                                return DropdownMenuItem<String>(
                                  value: site['id'].toString(),
                                  child: Text('${site['name']} （$roomLabel）'),
                                );
                              }).toList(),
                              onChanged: (val) {
                                setState(() {
                                  _selectedSiteId = val;
                                  if (val == null) {
                                    _siteController.clear();
                                    _siteRoomIdController.clear();
                                  } else {
                                    final site = _siteList.firstWhere((e) => e['id'].toString() == val);
                                    _siteController.text = site['name']?.toString() ?? '';
                                    _siteRoomIdController.text = site['chatwork_room_id']?.toString() ?? '';
                                  }
                                });
                              },
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      SizedBox(
                        height: 38,
                        child: ElevatedButton(
                          onPressed: _updateSite,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: lightGreenColor,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                          ),
                          child: const Text('更新', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                        ),
                      ),
                      const SizedBox(width: 6),
                      SizedBox(
                        height: 38,
                        child: ElevatedButton(
                          onPressed: _deleteSite,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.purple,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                          ),
                          child: const Text('削除', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 20),

                  // --- ② ダウンロード機能 ---
                  const Text('②ダウンロードするデータを選択下さい', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 2),
                  const Center(child: Text('「ダウンロード開始」を押すとファイルが保存されます。', style: TextStyle(fontSize: 12))),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.spaceAround,
                    children: [
                      _buildCheckOption('受注履歴', _chkOrderHistory, (v) => setState(() => _chkOrderHistory = v!)),
                      _buildCheckOption('返却履歴', _chkReturnHistory, (v) => setState(() => _chkReturnHistory = v!)),
                      _buildCheckOption('故障/交換履歴', _chkRepairHistory, (v) => setState(() => _chkRepairHistory = v!)),
                      _buildCheckOption('メッセージ', _chkMessages, (v) => setState(() => _chkMessages = v!)),
                      _buildCheckOption('現場名', _chkSites, (v) => setState(() => _chkSites = v!)),
                      _buildCheckOption('管理者', _chkAdmins, (v) => setState(() => _chkAdmins = v!)),
                      _buildCheckOption('送信設定', _chkMessagingMatrix, (v) => setState(() => _chkMessagingMatrix = v!)),
                      _buildCheckOption('メール転送', _chkMailWhitelist, (v) => setState(() => _chkMailWhitelist = v!)),
                      _buildCheckOption('運送業者', _chkShippingCompanies, (v) => setState(() => _chkShippingCompanies = v!)),
                      _buildCheckOption('通知設定', _chkNotificationSettings, (v) => setState(() => _chkNotificationSettings = v!)),
                      _buildCheckOption('パスワード', _chkPasswords, (v) => setState(() => _chkPasswords = v!)),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerRight,
                    child: ElevatedButton(
                      onPressed: _exportToExcel,
                      style: ElevatedButton.styleFrom(backgroundColor: greenHeaderColor, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)), padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10)),
                      child: const Text('ダウンロード開始', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16)),
                    ),
                  ),

                  const SizedBox(height: 20),

                  // --- ③ 管理者追加・削除 ---
                  const Text('③管理者追加・削除', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 2),
                  const Center(child: Text('管理者を入力して追加、もしくはプルダウンから選んで削除', style: TextStyle(fontSize: 12))),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: Container(
                          height: 42,
                          color: Colors.white,
                          child: TextField(
                            controller: _adminController,
                            decoration: const InputDecoration(border: OutlineInputBorder(), contentPadding: EdgeInsets.symmetric(horizontal: 8)),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        height: 38,
                        child: ElevatedButton(
                          onPressed: _addAdmin,
                          style: ElevatedButton.styleFrom(backgroundColor: greenHeaderColor, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20))),
                          child: const Text('追加', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: Container(
                          height: 42,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          decoration: BoxDecoration(color: Colors.white, border: Border.all(color: Colors.grey)),
                          child: DropdownButtonHideUnderline(
                            child: DropdownButton<String>(
                              isExpanded: true,
                              value: _selectedAdminId,
                              items: _adminList.map((admin) {
                                return DropdownMenuItem<String>(
                                  value: admin['id'].toString(),
                                  child: Text(admin['name'].toString()),
                                );
                              }).toList(),
                              onChanged: (val) => setState(() => _selectedAdminId = val),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        height: 38,
                        child: ElevatedButton(
                          onPressed: _deleteAdmin,
                          style: ElevatedButton.styleFrom(backgroundColor: Colors.purple, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20))),
                          child: const Text('削除', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 20),

                  // --- ④ メッセージ送信設定（現場責任者管理） ---
                  const Text('④メッセージ送信設定（現場責任者）', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 2),
                  const Center(
                    child: Text(
                      '現場責任者を追記し、担当現場を複数選択して「追加」。\nもしくはプルダウンから選んで担当現場を変更し「更新」、または現場責任者を選び「削除」',
                      style: TextStyle(fontSize: 11),
                      textAlign: TextAlign.center,
                    ),
                  ),
                  const SizedBox(height: 8),

                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          children: [
                            Container(
                              height: 42,
                              color: Colors.white,
                              child: TextField(
                                controller: _managerNameController,
                                decoration: const InputDecoration(
                                  labelText: '現場責任者名',
                                  border: OutlineInputBorder(),
                                  contentPadding: EdgeInsets.symmetric(horizontal: 8),
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Container(
                              height: 42,
                              color: Colors.white,
                              child: TextField(
                                controller: _chatworkIdController,
                                decoration: const InputDecoration(
                                  labelText: 'ChatworkアカウントID',
                                  border: OutlineInputBorder(),
                                  contentPadding: EdgeInsets.symmetric(horizontal: 8),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        height: 90,
                        child: ElevatedButton(
                          onPressed: _addMessagingManager,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: greenHeaderColor,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                          ),
                          child: const Text('追加', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16)),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),

                  Row(
                    children: [
                      Expanded(
                        child: Container(
                          height: 42,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          decoration: BoxDecoration(color: Colors.white, border: Border.all(color: Colors.grey)),
                          child: DropdownButtonHideUnderline(
                            child: DropdownButton<String>(
                              isExpanded: true,
                              value: _selectedManagerId,
                              items: _messagingManagerList.map((mgr) {
                                List sites = mgr['target_sites'] ?? [];
                                String sitesStr = sites.isEmpty ? '' : ' （担当: ${sites.join(', ')}）';
                                return DropdownMenuItem<String>(
                                  value: mgr['id'].toString(),
                                  child: Text('${mgr['manager_name']}$sitesStr'),
                                );
                              }).toList(),
                              onChanged: (val) {
                                setState(() {
                                  _selectedManagerId = val;
                                  if (val == null) {
                                    _managerNameController.clear();
                                    _chatworkIdController.clear();
                                    _selectedTargetSites = [];
                                  } else {
                                    final mgr = _messagingManagerList.firstWhere((e) => e['id'].toString() == val);
                                    _managerNameController.text = mgr['manager_name'] ?? '';
                                    _chatworkIdController.text = mgr['chatwork_id'] ?? '';
                                    _selectedTargetSites = List<String>.from(mgr['target_sites'] ?? []);
                                  }
                                });
                              },
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        height: 42,
                        child: ElevatedButton(
                          onPressed: _deleteMessagingManager,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.purple,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                          ),
                          child: const Text('削除', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14)),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),

                  const Text('【担当現場を選択（複数可）】', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 4),

                  Container(
                    height: 150,
                    decoration: BoxDecoration(border: Border.all(color: Colors.grey)),
                    child: Material(
                      color: Colors.white,
                      child: ListView(
                        padding: const EdgeInsets.all(8),
                        children: [
                          CheckboxListTile(
                            title: const Text('全現場'),
                            value: _selectedTargetSites.contains('全現場'),
                            onChanged: (bool? val) {
                              setState(() {
                                if (val == true) {
                                  _selectedTargetSites = ['全現場'];
                                } else {
                                  _selectedTargetSites.remove('全現場');
                                }
                              });
                            },
                            dense: true,
                            controlAffinity: ListTileControlAffinity.leading,
                            contentPadding: EdgeInsets.zero,
                          ),
                          const Divider(height: 4),
                          ..._siteList.map((site) {
                            final siteName = site['name'].toString();
                            return CheckboxListTile(
                              title: Text(siteName),
                              value: _selectedTargetSites.contains(siteName),
                              onChanged: (bool? val) {
                                setState(() {
                                  if (_selectedTargetSites.contains('全現場')) {
                                    _selectedTargetSites.remove('全現場');
                                  }
                                  if (val == true) {
                                    _selectedTargetSites.add(siteName);
                                  } else {
                                    _selectedTargetSites.remove(siteName);
                                  }
                                });
                              },
                              dense: true,
                              controlAffinity: ListTileControlAffinity.leading,
                              contentPadding: EdgeInsets.zero,
                            );
                          }),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),

                  Align(
                    alignment: Alignment.centerRight,
                    child: SizedBox(
                      height: 38,
                      child: ElevatedButton(
                        onPressed: _updateMessagingManager,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: lightGreenColor,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                        ),
                        child: const Text('更新', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15)),
                      ),
                    ),
                  ),

                  const SizedBox(height: 20),

                  // --- ★ ⑤ メール転送相手先設定 ---
                  const Text('⑤メール転送相手先設定', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 2),
                  const Center(
                    child: Text(
                      '相手先の会社名とメールアドレスのドメイン（@を除くドメイン名）を入力して「追加」、\nもしくはプルダウンから選んで「更新」、または「削除」',
                      style: TextStyle(fontSize: 11),
                      textAlign: TextAlign.center,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: Container(
                          height: 42,
                          color: Colors.white,
                          child: TextField(
                            controller: _mailVendorNameController,
                            decoration: const InputDecoration(
                              labelText: '会社名',
                              border: OutlineInputBorder(),
                              contentPadding: EdgeInsets.symmetric(horizontal: 8),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        flex: 2,
                        child: Container(
                          height: 42,
                          color: Colors.white,
                          child: TextField(
                            controller: _mailRoomIdController,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Chatwork roomID（必須）',
                              border: OutlineInputBorder(),
                              contentPadding: EdgeInsets.symmetric(horizontal: 8),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        height: 38,
                        child: ElevatedButton(
                          onPressed: _addMailWhitelistDomain,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: greenHeaderColor,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                          ),
                          child: const Text('追加', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Container(
                    height: 42,
                    color: Colors.white,
                    child: TextField(
                      controller: _mailDomainController,
                      decoration: const InputDecoration(
                        labelText: 'ドメイン（@を除く）',
                        hintText: '例: kajitani-kogyo.co.jp',
                        border: OutlineInputBorder(),
                        contentPadding: EdgeInsets.symmetric(horizontal: 8),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: Container(
                          height: 42,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          decoration: BoxDecoration(color: Colors.white, border: Border.all(color: Colors.grey)),
                          child: DropdownButtonHideUnderline(
                            child: DropdownButton<String>(
                              isExpanded: true,
                              value: _selectedMailWhitelistId,
                              items: _mailWhitelistList.map((item) {
                                final vendor = item['vendor_name']?.toString() ?? '';
                                final domain = item['domain']?.toString() ?? '';
                                final room = item['chatwork_room_id']?.toString() ?? '';
                                return DropdownMenuItem<String>(
                                  value: item['id'].toString(),
                                  child: Text('$vendor （$domain / roomID: $room）'),
                                );
                              }).toList(),
                              onChanged: (val) {
                                setState(() {
                                  _selectedMailWhitelistId = val;
                                  if (val == null) {
                                    _mailVendorNameController.clear();
                                    _mailDomainController.clear();
                                    _mailRoomIdController.clear();
                                  } else {
                                    final item = _mailWhitelistList.firstWhere((e) => e['id'].toString() == val);
                                    _mailVendorNameController.text = item['vendor_name']?.toString() ?? '';
                                    _mailDomainController.text = item['domain']?.toString() ?? '';
                                    _mailRoomIdController.text = item['chatwork_room_id']?.toString() ?? '';
                                  }
                                });
                              },
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      SizedBox(
                        height: 38,
                        child: ElevatedButton(
                          onPressed: _updateMailWhitelistDomain,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: lightGreenColor,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                          ),
                          child: const Text('更新', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                        ),
                      ),
                      const SizedBox(width: 6),
                      SizedBox(
                        height: 38,
                        child: ElevatedButton(
                          onPressed: _deleteMailWhitelistDomain,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.purple,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                          ),
                          child: const Text('削除', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 20),

                  // --- ★ ⑥ 運送業者追加・削除・表示順変更 ---
                  const Text('⑥運送業者追加・削除・表示順変更', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 2),
                  const Center(
                    child: Text(
                      '運送業者・表示順(数字)・追跡URL(任意)を入力して「追加」、\nもしくはプルダウンから選んで変更し「更新」または「削除」',
                      style: TextStyle(fontSize: 11),
                      textAlign: TextAlign.center,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: Container(
                          height: 42,
                          color: Colors.white,
                          child: TextField(
                            controller: _shippingCompanyNameController,
                            decoration: const InputDecoration(
                              labelText: '運送業者名',
                              border: OutlineInputBorder(),
                              contentPadding: EdgeInsets.symmetric(horizontal: 8),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        flex: 1,
                        child: Container(
                          height: 42,
                          color: Colors.white,
                          child: TextField(
                            controller: _sortOrderController,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: '表示順',
                              border: OutlineInputBorder(),
                              contentPadding: EdgeInsets.symmetric(horizontal: 8),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        height: 38,
                        child: ElevatedButton(
                          onPressed: _addShippingCompany,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: greenHeaderColor,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                          ),
                          child: const Text('追加', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Container(
                    height: 42,
                    color: Colors.white,
                    child: TextField(
                      controller: _trackingUrlController,
                      keyboardType: TextInputType.url,
                      decoration: const InputDecoration(
                        labelText: '追跡URL（任意）',
                        hintText: 'https://...',
                        border: OutlineInputBorder(),
                        contentPadding: EdgeInsets.symmetric(horizontal: 8),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: Container(
                          height: 42,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          decoration: BoxDecoration(color: Colors.white, border: Border.all(color: Colors.grey)),
                          child: DropdownButtonHideUnderline(
                            child: DropdownButton<String>(
                              isExpanded: true,
                              value: _selectedShippingCompanyId,
                              items: _shippingCompanyList.map((company) {
                                final rawUrl = company['tracking_url']?.toString().trim() ?? '';
                                final urlLabel = rawUrl.isEmpty ? 'URL: 未設定' : 'URLあり';
                                return DropdownMenuItem<String>(
                                  value: company['id'].toString(),
                                  child: Text('${company['name']} （表示順: ${company['sort_order']} / $urlLabel）'),
                                );
                              }).toList(),
                              onChanged: (val) {
                                setState(() {
                                  _selectedShippingCompanyId = val;
                                  if (val == null) {
                                    _shippingCompanyNameController.clear();
                                    _sortOrderController.clear();
                                    _trackingUrlController.clear();
                                  } else {
                                    final company = _shippingCompanyList.firstWhere((e) => e['id'].toString() == val);
                                    _shippingCompanyNameController.text = company['name'] ?? '';
                                    _sortOrderController.text = (company['sort_order'] ?? '').toString();
                                    _trackingUrlController.text = company['tracking_url']?.toString() ?? '';
                                  }
                                });
                              },
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      SizedBox(
                        height: 38,
                        child: ElevatedButton(
                          onPressed: _updateShippingCompany,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: lightGreenColor,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                          ),
                          child: const Text('更新', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                        ),
                      ),
                      const SizedBox(width: 6),
                      SizedBox(
                        height: 38,
                        child: ElevatedButton(
                          onPressed: _deleteShippingCompany,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.purple,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                          ),
                          child: const Text('削除', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 20),

                  // --- ★ ⑦ 通知設定 ---
                  const Text('⑦通知設定', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 6),
                  const Text('通知時刻（1件も入力が無ければ通知が送られません）', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: List.generate(5, (index) {
                      return Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('${index + 1}）', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                          const SizedBox(width: 4),
                          SizedBox(
                            width: 72,
                            height: 36,
                            child: TextField(
                              controller: _notifyTimeControllers[index],
                              textAlign: TextAlign.center,
                              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                              decoration: const InputDecoration(
                                hintText: '**:**',
                                fillColor: Colors.white,
                                filled: true,
                                border: OutlineInputBorder(),
                                contentPadding: EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                              ),
                            ),
                          ),
                        ],
                      );
                    }),
                  ),
                  const SizedBox(height: 10),
                  const Text('送り先（Chatwork ルームID）', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 4),
                  SizedBox(
                    height: 40,
                    child: TextField(
                      controller: _notifyRoomIdController,
                      keyboardType: TextInputType.number,
                      style: const TextStyle(fontSize: 14),
                      decoration: const InputDecoration(
                        fillColor: Colors.white,
                        filled: true,
                        border: OutlineInputBorder(borderSide: BorderSide(color: Colors.black87, width: 1.5)),
                        enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.black87, width: 1.5)),
                        contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  const Text('メンション対象者', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 4),
                  Container(
                    height: 42,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      border: Border.all(color: Colors.black87, width: 1.5),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<int?>(
                        isExpanded: true,
                        value: _messagingManagerList.any((m) => _parseIntNullable(m['id']) == _selectedMentionManagerId)
                            ? _selectedMentionManagerId
                            : null,
                        hint: const Text('選択しない（空白）', style: TextStyle(fontSize: 13)),
                        items: [
                          const DropdownMenuItem<int?>(
                            value: null,
                            child: Text('選択しない（空白）', style: TextStyle(fontSize: 13)),
                          ),
                          ..._messagingManagerList.map((mgr) {
                            final int? id = _parseIntNullable(mgr['id']);
                            final name = mgr['manager_name']?.toString() ?? '';
                            return DropdownMenuItem<int?>(
                              value: id,
                              child: Text(name, style: const TextStyle(fontSize: 13)),
                            );
                          }),
                        ],
                        onChanged: (val) => setState(() => _selectedMentionManagerId = val),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  const Text('通知対象', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      _buildTargetStatusDropdown(
                        _selectedTargetStatus1,
                        (val) => setState(() => _selectedTargetStatus1 = val),
                      ),
                      const SizedBox(width: 8),
                      _buildTargetStatusDropdown(
                        _selectedTargetStatus2,
                        (val) => setState(() => _selectedTargetStatus2 = val),
                      ),
                      const SizedBox(width: 8),
                      _buildTargetStatusDropdown(
                        _selectedTargetStatus3,
                        (val) => setState(() => _selectedTargetStatus3 = val),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  const Text('対象期間（入力が無ければ全期間が対象となります）', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: 40,
                          child: TextField(
                            controller: _periodFromController,
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontSize: 13),
                            decoration: const InputDecoration(
                              hintText: '例: 2026-10-01',
                              fillColor: Colors.white,
                              filled: true,
                              border: OutlineInputBorder(borderSide: BorderSide(color: Colors.black87, width: 1.5)),
                              enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.black87, width: 1.5)),
                              contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                            ),
                          ),
                        ),
                      ),
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 10),
                        child: Text('〜', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                      ),
                      Expanded(
                        child: SizedBox(
                          height: 40,
                          child: TextField(
                            controller: _periodToController,
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontSize: 13),
                            decoration: const InputDecoration(
                              hintText: '例: 2026-10-31',
                              fillColor: Colors.white,
                              filled: true,
                              border: OutlineInputBorder(borderSide: BorderSide(color: Colors.black87, width: 1.5)),
                              enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.black87, width: 1.5)),
                              contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerRight,
                    child: SizedBox(
                      height: 38,
                      child: ElevatedButton(
                        onPressed: _saveNotificationSettings,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: greenHeaderColor,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                        ),
                        child: const Text('保存', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                      ),
                    ),
                  ),

                  const SizedBox(height: 20),

                  // --- ⑧ パスワード変更 ---
                  const Text('⑧パスワード変更', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  const Text('・新しいパスワードを入力下さい\n同じものを「2回」入力下さい', style: TextStyle(fontSize: 12, color: Colors.grey)),
                  const SizedBox(height: 6),

                  Container(
                    height: 42,
                    color: Colors.white,
                    child: TextField(
                      controller: _pass1Controller,
                      obscureText: true,
                      decoration: const InputDecoration(border: OutlineInputBorder(), contentPadding: EdgeInsets.symmetric(horizontal: 8)),
                    ),
                  ),
                  const SizedBox(height: 6),

                  Container(
                    height: 42,
                    color: Colors.white,
                    child: TextField(
                      controller: _pass2Controller,
                      obscureText: true,
                      decoration: const InputDecoration(border: OutlineInputBorder(), contentPadding: EdgeInsets.symmetric(horizontal: 8)),
                    ),
                  ),
                  const SizedBox(height: 8),

                  Align(
                    alignment: Alignment.centerRight,
                    child: SizedBox(
                      height: 38,
                      child: ElevatedButton(
                        onPressed: _changePassword,
                        style: ElevatedButton.styleFrom(backgroundColor: greenHeaderColor, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20))),
                        child: const Text('入力', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                      ),
                    ),
                  ),

                  const SizedBox(height: 20),
                ],
              ),
            ),
    );
  }

  Widget _buildCheckOption(String title, bool value, ValueChanged<bool?> onChanged) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(title, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
        Checkbox(
          value: value,
          onChanged: onChanged,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      ],
    );
  }
}