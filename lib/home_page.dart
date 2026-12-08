import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'top_page.dart';
import 'admin_top_page.dart';
import 'admin_auth_page.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  static const String _manualInputOption = '__MANUAL_INPUT__';

  final _supabase = Supabase.instance.client;
<<<<<<< HEAD
  final TextEditingController _manualNameController = TextEditingController();
=======
>>>>>>> stg

  List<String> _siteList = [];
  List<String> _siteManagerNames = [];
  String? _selectedSite;
<<<<<<< HEAD
  String? _selectedInputUser;
=======

  // 選択中の現場に紐づく入力者（現場責任者）リスト
  List<String> _siteManagerNames = [];
  String? _selectedInputUser;
  final TextEditingController _manualNameController = TextEditingController();

>>>>>>> stg
  bool _isLoading = true;
  bool _isLoadingUsers = false;
  bool _isProcessing = false;
  String? _errorMessage;

  bool get isManualMode => _selectedInputUser == _manualInputOption;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _fetchSites();
    });
  }

  @override
  void dispose() {
    _manualNameController.dispose();
    super.dispose();
  }

<<<<<<< HEAD
=======
  String _normalizeText(String raw) {
    return raw
        .replaceAll(RegExp(r'[\r\n]+'), ' ')
        .replaceAll('\u3000', ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

>>>>>>> stg
  Future<void> _fetchSites() async {
    try {
      final response = await _supabase
          .from('sites')
          .select('name')
          .eq('is_deleted', false)
          .order('id', ascending: true);

      final List<dynamic> data = response as List<dynamic>;

      if (mounted) {
        final sites = data.map((e) => e['name'].toString()).toList();
        final nextSite = sites.isNotEmpty
            ? ((_selectedSite == null || !sites.contains(_selectedSite))
                ? sites.first
                : _selectedSite)
            : null;

        setState(() {
<<<<<<< HEAD
          _siteList = sites;
          _selectedSite = nextSite;
          _isLoading = false;
        });

        if (nextSite != null) {
          await _fetchManagersForSite(nextSite);
=======
          _siteList = data.map((e) => e['name'].toString()).toList();

          if (_siteList.isNotEmpty) {
            if (_selectedSite == null || !_siteList.contains(_selectedSite)) {
              _selectedSite = _siteList.first;
            }
          } else {
            _selectedSite = null;
          }
          _isLoading = false;
        });

        if (_selectedSite != null) {
          await _fetchManagersForSite(_selectedSite!);
>>>>>>> stg
        }
      }
    } catch (e) {
      debugPrint('現場名取得エラー: $e');
      if (mounted) {
        setState(() {
          _errorMessage = e.toString();
          _isLoading = false;
        });
      }
    }
  }

<<<<<<< HEAD
  Future<void> _fetchManagersForSite(String siteName) async {
    setState(() {
      _isLoadingUsers = true;
      _selectedInputUser = null;
    });

    try {
      final List<String> names = [];

      final targetRows = await _supabase
          .from('manager_target_sites')
          .select('manager_id')
          .or('site_name.eq.$siteName,site_name.eq.全現場');

      final managerIds = (targetRows as List<dynamic>)
          .map((row) => row['manager_id'])
          .where((id) => id != null)
          .toSet()
          .toList();

      if (managerIds.isNotEmpty) {
        final managerRows = await _supabase
            .from('messaging_managers')
            .select('manager_name')
            .inFilter('id', managerIds)
            .order('id', ascending: true);

        for (final row in (managerRows as List<dynamic>)) {
          final name = row['manager_name']?.toString().trim();
          if (name != null && name.isNotEmpty && !names.contains(name)) {
=======
  /// 選択中の現場名に紐づく現場責任者（入力者候補）を取得（「全現場」は除外）
  Future<void> _fetchManagersForSite(
    String siteName, {
    String? preferredUserName,
  }) async {
    if (mounted) {
      setState(() {
        _isLoadingUsers = true;
      });
    }

    try {
      final targetSitesRes = await _supabase
          .from('manager_target_sites')
          .select('manager_id, site_name');

      final normalizedTarget = _normalizeText(siteName);
      final Set<int> matchedManagerIds = {};

      for (final row in targetSitesRes) {
        final rawSite = row['site_name']?.toString() ?? '';
        final normSite = _normalizeText(rawSite);
        if (normSite == normalizedTarget) {
          final rawId = row['manager_id'];
          if (rawId is int) {
            matchedManagerIds.add(rawId);
          } else if (rawId != null) {
            final parsed = int.tryParse(rawId.toString());
            if (parsed != null) matchedManagerIds.add(parsed);
          }
        }
      }

      List<String> names = [];
      if (matchedManagerIds.isNotEmpty) {
        final managersRes = await _supabase
            .from('messaging_managers')
            .select('id, manager_name')
            .inFilter('id', matchedManagerIds.toList())
            .order('id', ascending: true);

        final Set<String> seen = {};
        for (final row in managersRes) {
          final name = row['manager_name']?.toString().trim() ?? '';
          if (name.isNotEmpty && !seen.contains(name)) {
            seen.add(name);
>>>>>>> stg
            names.add(name);
          }
        }
      }

      if (mounted) {
        setState(() {
          _siteManagerNames = names;
<<<<<<< HEAD
=======

          if (preferredUserName != null && names.contains(preferredUserName)) {
            _selectedInputUser = preferredUserName;
            _manualNameController.clear();
          } else if (_selectedInputUser != null &&
              _selectedInputUser != _manualInputOption &&
              names.contains(_selectedInputUser)) {
            // 既存の選択をそのまま維持
          } else if (names.isNotEmpty) {
            _selectedInputUser = names.first;
            _manualNameController.clear();
          } else {
            // 該当現場に責任者が1人も登録されていない場合は手入力モードにする
            _selectedInputUser = _manualInputOption;
          }
>>>>>>> stg
          _isLoadingUsers = false;
        });
      }
    } catch (e) {
<<<<<<< HEAD
      debugPrint('現場責任者取得エラー: $e');
      if (mounted) {
        setState(() {
          _siteManagerNames = [];
=======
      debugPrint('入力者候補取得エラー: $e');
      if (mounted) {
        setState(() {
          _siteManagerNames = [];
          _selectedInputUser = _manualInputOption;
>>>>>>> stg
          _isLoadingUsers = false;
        });
      }
    }
  }

<<<<<<< HEAD
  Future<void> _onProceedPressed() async {
    if (_selectedSite == null || _isProcessing) return;

    String inputUserName = '';
    if (isManualMode) {
      inputUserName = _manualNameController.text.trim();
      if (inputUserName.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('入力者名を入力してください。')),
        );
        return;
      }
    } else {
      if (_selectedInputUser == null || _selectedInputUser!.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('入力者を選択してください。')),
        );
        return;
      }
      inputUserName = _selectedInputUser!;
    }

    setState(() {
      _isProcessing = true;
    });

    try {
      if (mounted) {
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => TopPage(
              siteName: _selectedSite!,
            ),
          ),
        );
        await _fetchSites();
      }
    } finally {
      if (mounted) {
        setState(() {
          _isProcessing = false;
        });
=======
  /// 手入力された名前が、他の現場（有効な現場）に既に登録されているか検索
  Future<List<String>> _findOtherSitesForUserName(
    String inputName,
    String currentSite,
  ) async {
    final normalizedInput = _normalizeText(inputName);
    final normalizedCurrent = _normalizeText(currentSite);

    final managersRes = await _supabase
        .from('messaging_managers')
        .select('id, manager_name');

    final List<int> matchedIds = [];
    for (final row in managersRes) {
      final dbName = _normalizeText(row['manager_name']?.toString() ?? '');
      if (dbName == normalizedInput) {
        final id = row['id'];
        if (id is int) {
          matchedIds.add(id);
        } else if (id != null) {
          final parsed = int.tryParse(id.toString());
          if (parsed != null) matchedIds.add(parsed);
        }
      }
    }

    if (matchedIds.isEmpty) return [];

    final targetSitesRes = await _supabase
        .from('manager_target_sites')
        .select('site_name')
        .inFilter('manager_id', matchedIds);

    final Set<String> activeSiteSet =
        _siteList.map((s) => _normalizeText(s)).toSet();
    final Map<String, String> normToOriginalSite = {
      for (final s in _siteList) _normalizeText(s): s,
    };

    final Set<String> otherSites = {};
    for (final row in targetSitesRes) {
      final rawSite = row['site_name']?.toString().trim() ?? '';
      final normSite = _normalizeText(rawSite);
      if (normSite.isEmpty || normSite == '全現場' || normSite == normalizedCurrent) {
        continue;
      }
      if (activeSiteSet.contains(normSite)) {
        otherSites.add(normToOriginalSite[normSite] ?? rawSite);
      }
    }

    return otherSites.toList();
  }

  /// 手入力された名前を現場責任者マスタ（chatwork_id空＝一般利用者扱い）＆対象現場へ自動登録
  Future<void> _registerNewInputUserToSite({
    required String userName,
    required String siteName,
  }) async {
    final trimmedName = userName.trim();
    final normalizedInput = _normalizeText(trimmedName);

    // 1. すでに同名のレコードが messaging_managers にあるか確認（あればIDを再利用）
    final managersRes = await _supabase
        .from('messaging_managers')
        .select('id, manager_name');

    int? managerId;
    for (final row in managersRes) {
      final dbName = _normalizeText(row['manager_name']?.toString() ?? '');
      if (dbName == normalizedInput) {
        final id = row['id'];
        managerId = id is int ? id : int.tryParse(id.toString());
        break;
      }
    }

    // 2. 存在しない場合は新規追加（chatwork_id は空文字で一般利用者扱い）
    if (managerId == null) {
      final inserted = await _supabase
          .from('messaging_managers')
          .insert({
            'manager_name': trimmedName,
            'chatwork_id': '',
          })
          .select('id')
          .single();

      final id = inserted['id'];
      managerId = id is int ? id : int.tryParse(id.toString());
    }

    if (managerId == null) {
      throw Exception('入力者の登録ID取得に失敗しました');
    }

    // 3. manager_target_sites に該当現場との紐づけがなければ追加
    final existingLinks = await _supabase
        .from('manager_target_sites')
        .select('id, site_name')
        .eq('manager_id', managerId);

    final normalizedTargetSite = _normalizeText(siteName);
    final bool alreadyLinked = existingLinks.any((row) {
      final s = _normalizeText(row['site_name']?.toString() ?? '');
      return s == normalizedTargetSite || s == '全現場';
    });

    if (!alreadyLinked) {
      await _supabase.from('manager_target_sites').insert({
        'manager_id': managerId,
        'site_name': siteName.trim(),
      });
    }
  }

  Future<void> _showInfoDialog(String title, String message) async {
    if (!mounted) return;
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  /// 「発注_返却_故障/交換へ」押下時の検証・自動登録・画面遷移処理
  Future<void> _onProceedPressed() async {
    if (_selectedSite == null || _isProcessing) return;

    final String currentSite = _selectedSite!;
    final bool isManual = _selectedInputUser == _manualInputOption;
    final String resolvedUserName = isManual
        ? _manualNameController.text.trim()
        : (_selectedInputUser?.trim() ?? '');

    if (resolvedUserName.isEmpty) {
      await _showInfoDialog('入力エラー', '入力者を選択するか、お名前を入力してください。');
      return;
    }

    setState(() => _isProcessing = true);

    try {
      // 手入力モードの場合のチェック＆自動登録
      if (isManual) {
        // 既に現在の現場の一覧に同名がある場合はそのまま次へ
        final normalizedInput = _normalizeText(resolvedUserName);
        final String? existingInCurrentSite = _siteManagerNames.cast<String?>().firstWhere(
              (name) => name != null && _normalizeText(name) == normalizedInput,
              orElse: () => null,
            );

        if (existingInCurrentSite != null) {
          await _navigateToTopPage(currentSite, existingInCurrentSite);
          return;
        }

        // 他現場に同じ名前が登録されていないかチェック
        final otherSites = await _findOtherSitesForUserName(
          resolvedUserName,
          currentSite,
        );

        if (otherSites.isNotEmpty && mounted) {
          final String sitesLabel = otherSites.join('、');
          // 結果: 'switch' = 現場を変更する / 'add' = 現在の現場に追加する / null = キャンセル
          final String? action = await showDialog<String>(
            context: context,
            barrierDismissible: false,
            builder: (ctx) => AlertDialog(
              title: const Text('現場名の確認'),
              content: Text(
                '「$resolvedUserName」さんは別の現場（$sitesLabel）に登録されています。\n'
                '現場名を間違っていませんか？',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, null),
                  child: const Text('戻る'),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(ctx, 'add'),
                  child: Text('「$currentSite」に追加'),
                ),
                ElevatedButton(
                  onPressed: () => Navigator.pop(ctx, 'switch'),
                  child: const Text('現場を変更する'),
                ),
              ],
            ),
          );

          if (action == null) {
            return;
          }

          if (action == 'switch') {
            String targetSwitchSite = otherSites.first;

            // 複数の他現場に登録がある場合はどちらの現場へ切り替えるか選択
            if (otherSites.length > 1 && mounted) {
              final String? chosenSite = await showDialog<String>(
                context: context,
                builder: (ctx) => SimpleDialog(
                  title: const Text('切り替える現場を選択してください'),
                  children: otherSites
                      .map(
                        (s) => SimpleDialogOption(
                          onPressed: () => Navigator.pop(ctx, s),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Text(s, style: const TextStyle(fontSize: 16)),
                          ),
                        ),
                      )
                      .toList(),
                ),
              );
              if (chosenSite == null) return;
              targetSwitchSite = chosenSite;
            }

            setState(() {
              _selectedSite = targetSwitchSite;
            });
            await _fetchManagersForSite(
              targetSwitchSite,
              preferredUserName: resolvedUserName,
            );
            return;
          }
        }

        // 現在の現場へ自動登録（次回からプルダウン表示）
        await _registerNewInputUserToSite(
          userName: resolvedUserName,
          siteName: currentSite,
        );
        await _fetchManagersForSite(
          currentSite,
          preferredUserName: resolvedUserName,
        );
      }

      await _navigateToTopPage(currentSite, resolvedUserName);
    } catch (e) {
      debugPrint('入力者確認・登録エラー: $e');
      await _showInfoDialog('エラー', '入力者の確認・登録中にエラーが発生しました:\n$e');
    } finally {
      if (mounted) {
        setState(() => _isProcessing = false);
>>>>>>> stg
      }
    }
  }

<<<<<<< HEAD
=======
  Future<void> _navigateToTopPage(String siteName, String inputUserName) async {
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => TopPage(
          siteName: siteName,
          inputUserName: inputUserName,
        ),
      ),
    );
    await _fetchSites();
  }

>>>>>>> stg
  @override
  Widget build(BuildContext context) {
    final bool isManualMode = _selectedInputUser == _manualInputOption;

    return Scaffold(
      appBar: AppBar(
        title: const Text('eagle BASE'),
        centerTitle: true,
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : SafeArea(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  return SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: 24.0),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: constraints.maxHeight,
                      ),
                      child: IntrinsicHeight(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Spacer(),

                            if (_errorMessage != null)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 16.0),
                                child: Text(
                                  '取得エラー: $_errorMessage',
                                  style: const TextStyle(
                                    color: Colors.red,
                                    fontSize: 12,
                                  ),
                                ),
                              ),

                            // 現場名 ドロップダウン
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                border: Border.all(color: Colors.grey),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Row(
                                children: [
                                  const Text(
                                    '現場名：',
                                    style: TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: DropdownButtonHideUnderline(
                                      child: DropdownButton<String>(
                                        value: _selectedSite,
                                        isExpanded: true,
                                        hint: Text(
                                          _siteList.isEmpty
                                              ? 'データがありません'
                                              : '選択してください',
                                        ),
                                        items: _siteList.map((String site) {
                                          return DropdownMenuItem<String>(
                                            value: site,
                                            child: Text(
                                              site,
                                              style: const TextStyle(fontSize: 18),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          );
                                        }).toList(),
                                        onChanged: (_siteList.isEmpty || _isProcessing)
                                            ? null
                                            : (String? newValue) async {
                                                if (newValue == null) return;
                                                setState(() {
                                                  _selectedSite = newValue;
                                                  _selectedInputUser = null;
                                                  _manualNameController.clear();
                                                });
                                                await _fetchManagersForSite(newValue);
                                              },
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 16),

                            // 入力者 ドロップダウン（現場責任者一覧 ＋ その他手入力）
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                border: Border.all(color: Colors.grey),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Row(
                                children: [
                                  const Text(
                                    '入力者：',
                                    style: TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: _isLoadingUsers
                                        ? const Padding(
                                            padding: EdgeInsets.symmetric(vertical: 12),
                                            child: Row(
                                              children: [
                                                SizedBox(
                                                  width: 18,
                                                  height: 18,
                                                  child: CircularProgressIndicator(
                                                    strokeWidth: 2,
                                                  ),
                                                ),
                                                SizedBox(width: 10),
                                                Text(
                                                  '読み込み中...',
                                                  style: TextStyle(
                                                    fontSize: 15,
                                                    color: Colors.grey,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          )
                                        : DropdownButtonHideUnderline(
                                            child: DropdownButton<String>(
                                              value: _selectedInputUser,
                                              isExpanded: true,
                                              hint: const Text('選択してください'),
                                              items: [
                                                ..._siteManagerNames.map(
                                                  (String name) => DropdownMenuItem<String>(
                                                    value: name,
                                                    child: Text(
                                                      name,
                                                      style: const TextStyle(fontSize: 18),
                                                      overflow: TextOverflow.ellipsis,
                                                    ),
                                                  ),
                                                ),
                                                const DropdownMenuItem<String>(
                                                  value: _manualInputOption,
                                                  child: Text(
<<<<<<< HEAD
                                                    'その他（手入力） メンション通知なし',
=======
                                                    'その他（手入力）',
>>>>>>> stg
                                                    style: TextStyle(
                                                      fontSize: 17,
                                                      color: Color(0xFF1A73E8),
                                                      fontWeight: FontWeight.w600,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                              onChanged: (_selectedSite == null || _isProcessing)
                                                  ? null
                                                  : (String? newValue) {
                                                      setState(() {
                                                        _selectedInputUser = newValue;
                                                        if (newValue != _manualInputOption) {
                                                          _manualNameController.clear();
                                                        }
                                                      });
                                                    },
                                            ),
                                          ),
                                  ),
                                ],
                              ),
                            ),

                            // 「その他（手入力）」選択時のみ手入力欄を表示
                            if (isManualMode) ...[
                              const SizedBox(height: 12),
                              TextField(
                                controller: _manualNameController,
                                enabled: !_isProcessing,
                                decoration: InputDecoration(
                                  labelText: '入力者名を入力してください',
                                  hintText: '例：山田 太郎',
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  filled: true,
                                  fillColor: Colors.white,
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 12,
                                  ),
                                ),
                              ),
                            ],

                            const SizedBox(height: 28),

<<<<<<< HEAD
                            // 発注・返却・故障/交換へ ボタン
=======
                            // 発注・返却へ ボタン
>>>>>>> stg
                            SizedBox(
                              width: double.infinity,
                              height: 50,
                              child: ElevatedButton(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFFEFF5B8),
                                  foregroundColor: Colors.black,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    side: const BorderSide(
                                      color: Colors.black,
                                      width: 1.5,
                                    ),
                                  ),
                                ),
                                onPressed: (_selectedSite == null ||
                                        _isLoadingUsers ||
                                        _isProcessing)
                                    ? null
                                    : _onProceedPressed,
                                child: _isProcessing
                                    ? const SizedBox(
                                        width: 22,
                                        height: 22,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2.5,
                                          color: Colors.black,
                                        ),
                                      )
                                    : const Text(
                                        '発注_返却_故障/交換へ',
                                        style: TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                              ),
                            ),

                            const Spacer(),

                            // ロゴ画像
                            Image.asset(
                              'assets/logo.jpg',
                              height: 150,
                              errorBuilder: (context, error, stackTrace) {
                                return const Icon(
                                  Icons.image_not_supported,
                                  size: 80,
                                  color: Colors.grey,
                                );
                              },
                            ),

                            const Spacer(),

                            // 管理者画面へ ボタン
                            SizedBox(
                              width: 220,
                              height: 45,
                              child: ElevatedButton(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF009856),
                                  foregroundColor: Colors.white,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(4),
                                    side: const BorderSide(
                                      color: Colors.black,
                                      width: 1.5,
                                    ),
                                  ),
                                ),
                                onPressed: _isProcessing
                                    ? null
                                    : () async {
                                        await Navigator.push(
                                          context,
                                          MaterialPageRoute(
                                            builder: (_) => const AdminAuthPage(),
                                          ),
                                        );
                                        _fetchSites();
                                      },
                                child: const Text(
                                  '管理者画面へ',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 40),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
    );
  }
}