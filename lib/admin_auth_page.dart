import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'admin_session.dart';
import 'admin_top_page.dart';

const Color kMainGreen = Color(0xFF009856);
const Color kBgGreen = Color(0xFFD5EAD8);

class AdminAuthPage extends StatefulWidget {
  const AdminAuthPage({super.key});

  @override
  State<AdminAuthPage> createState() => _AdminAuthPageState();
}

class _AdminAuthPageState extends State<AdminAuthPage> {
  final TextEditingController _passwordController = TextEditingController();
  final _supabase = Supabase.instance.client;

  List<String> _adminList = [];
  String? _selectedAdmin;
  bool _isLoadingAdmins = true;
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    _fetchAdminList();
  }

  /// Supabase の admins テーブルから有効な（削除されていない）管理者一覧を取得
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

      if (mounted) {
        setState(() {
          _adminList = names;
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
        // 認証成功：選択された管理者名を AdminSession に保存
        AdminSession().currentAdminName = _selectedAdmin;

        if (mounted) {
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
    _passwordController.dispose();
    super.dispose();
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
          padding: const EdgeInsets.symmetric(horizontal: 32.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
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
                              child: Text(name, style: const TextStyle(fontSize: 16)),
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
                  padding:
                      const EdgeInsets.symmetric(horizontal: 48, vertical: 12),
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
    );
  }
}