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
  final _supabase = Supabase.instance.client;
  List<String> _siteList = [];
  String? _selectedSite;
  bool _isLoading = true;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _fetchSites();
    });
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
        setState(() {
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('eagle BASE'),
        centerTitle: true,
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24.0),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Spacer(),
                  
                  if (_errorMessage != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 16.0),
                      child: Text(
                        '取得エラー: $_errorMessage',
                        style: const TextStyle(color: Colors.red, fontSize: 12),
                      ),
                    ),

                  // 現場名 ドロップダウン
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                    decoration: BoxDecoration(
                      border: Border.all(color: Colors.grey),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      children: [
                        const Text(
                          '現場名：',
                          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: DropdownButtonHideUnderline(
                            child: DropdownButton<String>(
                              value: _selectedSite,
                              isExpanded: true,
                              hint: Text(
                                _siteList.isEmpty ? 'データがありません' : '選択してください',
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
                              onChanged: _siteList.isEmpty
                                  ? null
                                  : (String? newValue) {
                                      setState(() {
                                        _selectedSite = newValue;
                                      });
                                    },
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 32),

                  // ★ 発注・返却へ ボタン（幅の制限をなくし、画面幅いっぱいにして1行で表示）
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFEFF5B8),
                        foregroundColor: Colors.black,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: const BorderSide(color: Colors.black, width: 1.5),
                        ),
                      ),
                      onPressed: () async {
                        if (_selectedSite != null) {
                          await Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (context) => TopPage(siteName: _selectedSite!),
                            ),
                          );
                          _fetchSites();
                        }
                      },
                      child: const Text('発注_返却_故障/交換へ', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                    ),
                  ),

                  const Spacer(),

                  // ロゴ画像
                  Image.asset(
                    'assets/logo.jpg',
                    height: 150,
                    errorBuilder: (context, error, stackTrace) {
                      return const Icon(Icons.image_not_supported, size: 80, color: Colors.grey);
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
                          side: const BorderSide(color: Colors.black, width: 1.5),
                        ),
                      ),
                      onPressed: () async {
                        await Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => const AdminAuthPage()),
                        );
                        _fetchSites();
                      },
                      child: const Text('管理者画面へ', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                    ),
                  ),
                  const SizedBox(height: 40),
                ],
              ),
            ),
    );
  }
}