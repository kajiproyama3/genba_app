import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'admin_session.dart';
import 'admin_top_page.dart';

const Color kMainGreen = Color(0xFF009856);
const Color kBgGreen = Color(0xFFD5EAD8);
const String _kLastSelectedAdminKey = 'last_selected_admin';

class AdminAuthPage extends StatefulWidget {
  const AdminAuthPage({super.key});

  @override
  State<AdminAuthPage> createState() => _AdminAuthPageState();
}

class _AdminAuthPageState extends State<AdminAuthPage> with RouteAware {
  final TextEditingController _passwordController = TextEditingController();
  final _supabase = Supabase.instance.client;

  List<String> _adminList = [];
  String? _selectedAdmin;
  bool _isLoadingAdmins = true;
  bool _isLoading = false;

  int _pendingOrderCount = 0;
  int _pendingReturnCount = 0;
  int _pendingRepairCount = 0;
  String _periodLabel = '全期間';
  bool _isFetchingCounts = false;
  bool _showDetectingMessage = false;
  Timer? _detectingTimer;
  ModalRoute<dynamic>? _route;
  RouteObserver<PageRoute<dynamic>>? _routeObserver;

  @override
  void initState() {
    super.initState();
    _fetchAdminList();
    _fetchPendingCounts();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    final observer = _findRouteObserver(context);
    if (route is PageRoute && (route != _route || observer != _routeObserver)) {
      if (_route is PageRoute) {
        _routeObserver?.unsubscribe(this);
      }
      _route = route;
      _routeObserver = observer;
      _routeObserver?.subscribe(this, route);
    }
  }

  RouteObserver<PageRoute<dynamic>>? _findRouteObserver(BuildContext ctx) {
    final observer = Navigator.of(ctx)
        .widget
        .observers
        .whereType<RouteObserver<PageRoute<dynamic>>>()
        .firstOrNull;
    return observer;
  }

  @override
  void didPopNext() {
    _fetchPendingCounts();
  }

  String? _normalizeDateOnly(dynamic raw) {
    if (raw == null) return null;
    final s = raw.toString().trim();
    if (s.isEmpty) return null;
    final match = RegExp(r'^(\d{4})[/-](\d{1,2})[/-](\d{1,2})').firstMatch(s);
    if (match == null) return s;
    final yyyy = match.group(1)!;
    final mm = match.group(2)!.padLeft(2, '0');
    final dd = match.group(3)!.padLeft(2, '0');
    return '$yyyy-$mm-$dd';
  }

  String _formatDisplayDate(String? normalizedDate) {
    if (normalizedDate == null || normalizedDate.isEmpty) return '指定なし';
    final match =
        RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(normalizedDate);
    if (match != null) {
      return '${match.group(1)}/${match.group(2)}/${match.group(3)}';
    }
    return normalizedDate.replaceAll('-', '/');
  }

  String _buildPeriodLabel(String? periodFrom, String? periodTo) {
    if (periodFrom == null && periodTo == null) {
      return '全期間';
    }
    return '${_formatDisplayDate(periodFrom)} ～ ${_formatDisplayDate(periodTo)}';
  }

  bool _isWithinPeriod(dynamic rawDate, String? periodFrom, String? periodTo) {
    if (periodFrom == null && periodTo == null) return true;
    final rowDate = _normalizeDateOnly(rawDate);
    if (rowDate == null) return false;
    if (periodFrom != null && rowDate.compareTo(periodFrom) < 0) return false;
    if (periodTo != null && rowDate.compareTo(periodTo) > 0) return false;
    return true;
  }

  bool _isPendingStatus(dynamic statusVal) {
    final int status = statusVal is int
        ? statusVal
        : (int.tryParse(statusVal?.toString().trim() ?? '') ?? 1);
    return status != 3 && status != 5;
  }

  int _countActivePending(
    List<dynamic> rows,
    String dateColumn,
    String? periodFrom,
    String? periodTo,
  ) {
    int count = 0;
    for (final raw in rows) {
      final row = Map<String, dynamic>.from(raw as Map);
      if (row['operation_type'] == 'DELETE') continue;
      if (!_isPendingStatus(row['status'])) continue;
      if (!_isWithinPeriod(row[dateColumn], periodFrom, periodTo)) continue;
      count++;
    }
    return count;
  }

  Future<void> _fetchPendingCounts() async {
    if (!mounted) return;
    _detectingTimer?.cancel();
    setState(() {
      _isFetchingCounts = true;
      _showDetectingMessage = false;
    });

    _detectingTimer = Timer(const Duration(milliseconds: 1500), () {
      if (mounted && _isFetchingCounts) {
        setState(() {
          _showDetectingMessage = true;
        });
      }
    });

    try {
      String? periodFrom;
      String? periodTo;
      try {
        final settingsRow = await _supabase
            .from('notification_settings')
            .select('period_from, period_to')
            .eq('id', 1)
            .maybeSingle();
        if (settingsRow != null) {
          periodFrom = _normalizeDateOnly(settingsRow['period_from']);
          periodTo = _normalizeDateOnly(settingsRow['period_to']);
        }
      } catch (e) {
        debugPrint('通知設定の期間取得エラー（全期間として継続）: $e');
      }

      final results = await Future.wait([
        _supabase.from('orders').select('status, operation_type, date'),
        _supabase.from('returns').select('status, operation_type, contact_date'),
        _supabase.from('repairs').select('status, operation_type, contact_date'),
      ]);

      if (!mounted) return;
      setState(() {
        _periodLabel = _buildPeriodLabel(periodFrom, periodTo);
        _pendingOrderCount =
            _countActivePending(results[0] as List, 'date', periodFrom, periodTo);
        _pendingReturnCount = _countActivePending(
            results[1] as List, 'contact_date', periodFrom, periodTo);
        _pendingRepairCount = _countActivePending(
            results[2] as List, 'contact_date', periodFrom, periodTo);
      });
    } catch (e) {
      debugPrint('確認中件数の取得エラー: $e');
    } finally {
      _detectingTimer?.cancel();
      if (mounted) {
        setState(() {
          _isFetchingCounts = false;
          _showDetectingMessage = false;
        });
      }
    }
  }

  /// Supabase の admins テーブルから有効な（削除されていない）管理者一覧を取得し、
  /// shared_preferences に保存された前回の管理者名を復元する
  Future<void> _fetchAdminList() async {
    try {
      final response = await _supabase
          .from('admins')
          .select('name, is_deleted')
          .order('id', ascending: true);

      // ★ is_deleted が true でない（false または null）管理者のみ抽出
      final names = (response as List)
          .where((item) => item['is_deleted'] != true)
          .map((item) => item['name'] as String)
          .toList();

      final prefs = await SharedPreferences.getInstance();
      final savedAdmin = prefs.getString(_kLastSelectedAdminKey);

      if (mounted) {
        setState(() {
          _adminList = names;
          if (savedAdmin != null && names.contains(savedAdmin)) {
            _selectedAdmin = savedAdmin;
          } else {
            _selectedAdmin = null;
          }
          _isLoadingAdmins = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoadingAdmins = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('管理者一覧の取得に失敗しました: $e')),
        );
      }
    }
  }

  /// パスワード認証 & 管理者選択チェック
  Future<void> _verifyPassword() async {
    // 1. 管理者名の選択チェック（必須）
    if (_selectedAdmin == null || _selectedAdmin!.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('管理者を選択してください')),
      );
      return;
    }

    // 2. パスワードの入力チェック
    final inputPassword = _passwordController.text.trim();
    if (inputPassword.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('パスワードを入力してください')),
      );
      return;
    }

    setState(() => _isLoading = true);

    try {
      final response = await _supabase
          .from('admin_passwords')
          .select('password')
          .limit(1)
          .maybeSingle();

      if (response != null && response['password'] == inputPassword) {
        // 認証成功：選択された管理者名を AdminSession と shared_preferences に保存
        final adminName = _selectedAdmin!;
        AdminSession().currentAdminName = adminName;

        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(_kLastSelectedAdminKey, adminName);
        } catch (e) {
          debugPrint('管理者名の保存エラー: $e');
        }

        if (mounted) {
          // ブラウザにオートフィル完了（保存提案）を通知
          TextInput.finishAutofillContext(shouldSave: true);
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(builder: (context) => const AdminTopPage()),
          );
        }
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('パスワードが正しくありません')),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('認証処理でエラーが発生しました: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  void dispose() {
    _detectingTimer?.cancel();
    if (_route is PageRoute) {
      _routeObserver?.unsubscribe(this);
    }
    _passwordController.dispose();
    super.dispose();
  }

  Widget _buildPendingCountRow(String label, int count) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 84,
            child: Text(
              label,
              style: const TextStyle(fontSize: 16, color: Colors.black87),
            ),
          ),
          const Text(
            '：',
            style: TextStyle(fontSize: 16, color: Colors.black87),
          ),
          SizedBox(
            width: 36,
            child: Text(
              '$count',
              textAlign: TextAlign.right,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: Colors.black87,
              ),
            ),
          ),
          const Text(
            '件',
            style: TextStyle(fontSize: 16, color: Colors.black87),
          ),
        ],
      ),
    );
  }

  Widget _buildPendingSummaryCard() {
    return Container(
      constraints: const BoxConstraints(minWidth: 240),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF9C4),
        border: Border.all(color: Colors.black45),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '【現時点の確認中件数】',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              color: Colors.black87,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '対象期間：$_periodLabel',
            style: const TextStyle(
              fontSize: 14,
              color: Colors.black87,
            ),
          ),
          const SizedBox(height: 6),
          _buildPendingCountRow('発注', _pendingOrderCount),
          _buildPendingCountRow('返却', _pendingReturnCount),
          _buildPendingCountRow('故障/交換', _pendingRepairCount),
          if (_showDetectingMessage) ...[
            const SizedBox(height: 6),
            const Text(
              '件数を検出中です...',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: Colors.black54,
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBgGreen,
      appBar: AppBar(
        backgroundColor: kMainGreen,
        iconTheme: const IconThemeData(color: Colors.white),
        title: const Text('管理者画面',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        centerTitle: true,
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 32.0, vertical: 20.0),
          child: AutofillGroup(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _buildPendingSummaryCard(),
                const SizedBox(height: 24),

                // --- 1. 管理者選択プルダウン ---
                const Text('管理者',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                const SizedBox(height: 12),
                _isLoadingAdmins
                    ? const SizedBox(
                        height: 24,
                        width: 24,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.black38),
                        ),
                        child: DropdownButtonHideUnderline(
                          child: DropdownButton<String>(
                            value: _selectedAdmin,
                            hint: const Text('管理者を選択してください'),
                            isExpanded: true,
                            items: _adminList.map((String name) {
                              return DropdownMenuItem<String>(
                                value: name,
                                child: Text(name,
                                    style: const TextStyle(fontSize: 16)),
                              );
                            }).toList(),
                            onChanged: (String? newValue) {
                              setState(() {
                                _selectedAdmin = newValue;
                              });
                            },
                          ),
                        ),
                      ),

                const SizedBox(height: 24),

                // --- 2. パスワード入力 ---
                const Text('パスワード',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                const SizedBox(height: 12),
                Container(
                  decoration: BoxDecoration(
                    color: const Color(0xFFE5D5E5),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.black38),
                  ),
                  child: TextField(
                    controller: _passwordController,
                    obscureText: true,
                    autofillHints: const [AutofillHints.password],
                    textInputAction: TextInputAction.done,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 20, letterSpacing: 4),
                    decoration: const InputDecoration(
                      border: InputBorder.none,
                      contentPadding: EdgeInsets.symmetric(vertical: 14),
                    ),
                    onSubmitted: (_) => _verifyPassword(),
                  ),
                ),

                const SizedBox(height: 32),

                // --- 3. ログインボタン ---
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: kMainGreen,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 48, vertical: 12),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(24)),
                  ),
                  onPressed: _isLoading ? null : _verifyPassword,
                  child: _isLoading
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                              color: Colors.white, strokeWidth: 2))
                      : const Text('管理者画面へ',
                          style: TextStyle(
                              fontSize: 18, fontWeight: FontWeight.bold)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

extension<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}