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
  final _siteRoomIdController = TextEditingController(); // ★ Chatwork roomID用
  final _adminController = TextEditingController();
  final _pass1Controller = TextEditingController();
  final _pass2Controller = TextEditingController();
  final _managerNameController = TextEditingController();
  final _chatworkIdController = TextEditingController();

  // ★ 運送業者マスタ用コントローラー
  final _shippingCompanyNameController = TextEditingController();
  final _sortOrderController = TextEditingController();
   final _trackingUrlController = TextEditingController(); // ★ 追跡URL用

  String? _selectedSiteId;
   List<Map<String, dynamic>> _siteList = [];

    String? _selectedAdminId;
  List<Map<String, dynamic>> _adminList = [];

   List<Map<String, dynamic>> _messagingManagerList = [];
  String? _selectedManagerId;
  List<String> _selectedTargetSites = [];

   // ★ ⑥ 運送業者マスタ用リスト・選択ID
  String? _selectedShippingCompanyId;
  List<Map<String, dynamic>> _shippingCompanyList = [];

  // ダウンロード用チェックボックスの状態
  bool _chkOrderHistory = false;       // 発注履歴（送信履歴）
  bool _chkReturnHistory = false;      // 返却履歴
  bool _chkRepairHistory = false;      // 故障/交換履歴
  bool _chkMessages = false;           // メッセージ
  bool _chkSites = false;              // 現場名
  bool _chkAdmins = false;             // 管理者
  bool _chkMessagingMatrix = false;    // 送信設定
  bool _chkShippingCompanies = false;  // ★ 運送業者
  bool _chkPasswords = false;          // パスワード

  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    _fetchSites();
    _fetchAdmins();
    _fetchMessagingManagers();
    _fetchShippingCompanies(); // ★ 追加
  }

  @override
  void dispose() {
    _siteController.dispose();
    _siteRoomIdController.dispose(); // ★ 追加
    _adminController.dispose();
    _pass1Controller.dispose();
    _pass2Controller.dispose();
    _managerNameController.dispose();
    _chatworkIdController.dispose();
    _shippingCompanyNameController.dispose(); // ★ 追加
    _sortOrderController.dispose(); // ★ 追加
    _trackingUrlController.dispose(); // ★ 追加
    super.dispose();
  }

  // ★ 全角数字（０〜９）を半角数字（0〜9）に変換する関数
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

  // ★ roomID 入力値の正規化（空文字や空白のみの場合は null を返す）
  String? _normalizeRoomId(String raw) {
    final trimmed = _toHalfWidthDigits(raw).trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  // ★ 追跡URL 入力値の正規化（空文字や空白のみの場合は null を返す）
  String? _normalizeTrackingUrl(String raw) {
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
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

  // ★ 選択中現場の現場名・Chatwork roomID 更新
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
      });
    } catch (e) {
      _showSnackBar('メッセージ送信設定の取得に失敗しました: $e');
    }
  }

  // ★ 空白（全角・半角）を除外した正規化用文字列取得関数
  String _normalizeName(String name) {
    return name.replaceAll(RegExp(r'\s+'), '');
  }

  // 「追加」ボタン処理（新規作成）
  Future<void> _addMessagingManager() async {
    final rawName = _managerNameController.text.trim();
    final chatworkId = _chatworkIdController.text.trim();
    if (rawName.isEmpty) {
      _showSnackBar('現場責任者名を入力してください');
      return;
    }

    // ★ 必須チェック：ChatworkアカウントID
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

    // ★ スペース（全角・半角）の有無に関わらず重複チェック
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
      _fetchMessagingManagers();
    } catch (e) {
      _showSnackBar('追加に失敗しました: $e');
    } finally {
      setState(() => _isLoading = false);
    }
  }

  // 「更新」ボタン処理（既存更新）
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

    // 他のデータとの名前に重複がないかチェック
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
      _fetchMessagingManagers();
    } catch (e) {
      _showSnackBar('更新に失敗しました: $e');
    } finally {
      setState(() => _isLoading = false);
    }
  }

  // 「削除」ボタン処理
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
      _fetchMessagingManagers();
    } catch (e) {
      _showSnackBar('削除に失敗しました: $e');
    } finally {
      setState(() => _isLoading = false);
    }
  }

  // ==========================================
  // ★ ⑤ 運送業者マスタ管理（取得・追加・更新・削除）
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

    // 重複チェック
    final isDuplicate = _shippingCompanyList
        .any((c) => _normalizeName(c['name'] ?? '') == _normalizeName(name));
    if (isDuplicate) {
      _showSnackBar('その運送業者は既に登録されています');
      return;
    }

    // ★ 表示順は必須・数字（半角／全角）チェック（空欄・英字・記号などはエラー）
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

    // ★ 表示順は必須・数字（半角／全角）チェック（空欄・英字・記号などはエラー）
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

  Future<void> _exportToExcel() async {
    if (!_chkOrderHistory &&
        !_chkReturnHistory &&
        !_chkRepairHistory &&
        !_chkMessages &&
        !_chkSites &&
        !_chkAdmins &&
        !_chkMessagingMatrix &&
        !_chkShippingCompanies &&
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
            'item': '品名',
            'is_unsure_sale': '悩み中',
            'lease_item': 'リース品名',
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
        final data = await _supabase.from('returns_history').select();
        _addFormattedSheet(
          excel: excel,
          sheetName: '返却履歴',
          data: List<Map<String, dynamic>>.from(data),
          columnMap: {
            'history_id': 'No',
            'action_type': '種別',
            'original_id': '元No',
            'site': '現場名',
            'site_seq': '連番',
            'contact_date': '連絡日',
            'end_date': '返却希望日',
            'due_time_type': '希望時間帯',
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
          checkFields: ['fast', 'site_pickup', 'direct_return', 'hamacho', 'taisho'],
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

      if (_chkMessages) {
        final data = await _supabase.from('messages').select();
        _addFormattedSheet(
          excel: excel,
          sheetName: 'メッセージ',
          data: List<Map<String, dynamic>>.from(data),
          columnMap: {
            'id': 'No',
            'date': '登録日',
            'site_name': '現場名',
            'input_site': '入力現場',
            'content': 'メッセージ',
            'admin_name': '入力者',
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

      // ★ 運送業者マスタのExcelシート出力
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
        final fileName = 'eagleBASEデータ_$todayStr.xlsx';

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
          _chkShippingCompanies = false;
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

  @override
  Widget build(BuildContext context) {
    const greenHeaderColor = Color(0xFF009955);
    const bgLightGreen = Color(0xFFDDEED9);
    // ★ 薄めの緑色（更新ボタン用）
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
                      _buildCheckOption('運送業者', _chkShippingCompanies, (v) => setState(() => _chkShippingCompanies = v!)),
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

                  // ★ ListTile background color 警告解消のため Material で白背景を指定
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

                  // --- ★ ⑤ 運送業者追加・削除・表示順変更 ---
                  const Text('⑤運送業者追加・削除・表示順変更', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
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
                      // 運送業者名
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
                      // 表示順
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
                  // ★ 追跡URL入力欄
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

                  // --- ⑥ パスワード変更 ---
                  const Text('⑥パスワード変更', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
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
