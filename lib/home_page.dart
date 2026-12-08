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
  final TextEditingController _manualNameController = TextEditingController();

  List<String> _siteList = [];
  List<String> _siteManagerNames = [];
  String? _selectedSite;
  String? _selectedInputUser;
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
          _siteList = sites;
          _selectedSite = nextSite;
          _isLoading = false;
        });

        if (nextSite != null) {
          await _fetchManagersForSite(nextSite);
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
            names.add(name);
          }
        }
      }

      if (mounted) {
        setState(() {
          _siteManagerNames = names;
          _isLoadingUsers = false;
        });
      }
    } catch (e) {
      debugPrint('現場責任者取得エラー: $e');
      if (mounted) {
        setState(() {
          _siteManagerNames = [];
          _isLoadingUsers = false;
        });
      }
    }
  }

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
      }
    }
  }

  @override
  Widget build(BuildContext context) {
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
                                                    'その他（手入力） メンション通知なし',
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

                            // 発注・返却・故障/交換へ ボタン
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