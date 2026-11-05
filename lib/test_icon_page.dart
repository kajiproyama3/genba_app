import 'package:flutter/material.dart';

class TestIconPage extends StatefulWidget {
  const TestIconPage({super.key});

  @override
  State<TestIconPage> createState() => _TestIconPageState();
}

class _TestIconPageState extends State<TestIconPage> {
  // テスト用ステータス（1: 未受付 / 3: 了解）
  int _statusPatternA = 1; // 案A（受注確認ボタン ⇄ 黄色👍）
  int _statusPatternB = 1; // 案B（空の四角枠 ⇄ 黄色👍）
  int _statusPatternC = 1; // 案C（点線/実線枠👍 ⇄ 黄色👍）

  static const Color activeYellow = Color(0xFFFFB300);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('【テスト用】ステータスUI比較画面'),
        backgroundColor: const Color(0xFF009856),
        foregroundColor: Colors.white,
      ),
      backgroundColor: const Color(0xFFEBF3FE),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '※アイコン部分をタップすると「未受付(1)」と「了解(3)」が切り替わります。',
              style: TextStyle(fontSize: 13, color: Colors.black87),
            ),
            const SizedBox(height: 20),

            // -----------------------------------------------------------------
            // 案A: 「受注確認」枠付きボタン ⇄ 黄色👍
            // -----------------------------------------------------------------
            _buildTestCase(
              title: '案A: 【おすすめ】「受注確認」テキスト枠 ⇄ 黄色👍',
              description: '未受付時は押せることが明確な枠付きボタン。「グレーで選択不可」と勘違いされません。',
              statusValue: _statusPatternA,
              onTap: () => setState(() => _statusPatternA = (_statusPatternA == 1 ? 3 : 1)),
              iconWidget: _statusPatternA == 3
                  ? const Padding(
                      padding: EdgeInsets.all(8.0),
                      child: Icon(Icons.thumb_up, size: 34, color: activeYellow),
                    )
                  : Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.blueGrey, width: 1.5),
                      ),
                      child: const Text(
                        '受注確認中',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.blueGrey),
                      ),
                    ),
            ),

            const SizedBox(height: 24),

            // -----------------------------------------------------------------
            // 案B: 空の四角枠 ⇄ 黄色👍
            // -----------------------------------------------------------------
            _buildTestCase(
              title: '案B: 空の四角枠 ⇄ 黄色👍',
              description: '「スタンプを押す場所（チェック欄）」として表現。枠があるのでタップ領域と認識できます。',
              statusValue: _statusPatternB,
              onTap: () => setState(() => _statusPatternB = (_statusPatternB == 1 ? 3 : 1)),
              iconWidget: _statusPatternB == 3
                  ? const Padding(
                      padding: EdgeInsets.all(8.0),
                      child: Icon(Icons.thumb_up, size: 34, color: activeYellow),
                    )
                  : Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: Colors.grey.shade400, width: 2),
                      ),
                      child: const Icon(Icons.add, size: 20, color: Colors.grey),
                    ),
            ),

            const SizedBox(height: 24),

            // -----------------------------------------------------------------
            // 案C: クッキリした立体枠線＋薄い👍 ⇄ 鮮やかな黄色👍
            // -----------------------------------------------------------------
            _buildTestCase(
              title: '案C: ボタン枠付き👍 ⇄ 黄色👍',
              description: 'ボタンとしての枠線をはっきり付け、未押下（未受付）のボタン状態をアピールします。',
              statusValue: _statusPatternC,
              onTap: () => setState(() => _statusPatternC = (_statusPatternC == 1 ? 3 : 1)),
              iconWidget: Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: _statusPatternC == 3 ? activeYellow.withOpacity(0.15) : Colors.white,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: _statusPatternC == 3 ? activeYellow : Colors.grey.shade600,
                    width: 1.5,
                  ),
                ),
                child: Icon(
                  _statusPatternC == 3 ? Icons.thumb_up : Icons.thumb_up_outlined,
                  size: 28,
                  color: _statusPatternC == 3 ? activeYellow : Colors.grey.shade700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // テストケース表示用共通カード
  Widget _buildTestCase({
    required String title,
    required String description,
    required int statusValue,
    required VoidCallback onTap,
    required Widget iconWidget,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.black12),
        boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 4, offset: Offset(0, 2))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
          const SizedBox(height: 4),
          Text(description, style: const TextStyle(fontSize: 12, color: Colors.black54)),
          const SizedBox(height: 12),
          Row(
            children: [
              Text(
                '現在: ${statusValue == 1 ? "1: 未受付" : "3: 了解"}',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  color: statusValue == 1 ? Colors.grey.shade700 : activeYellow,
                ),
              ),
              const Spacer(),
              // 保存ボタンと横並びの実際の配置イメージ
              InkWell(
                onTap: onTap,
                borderRadius: BorderRadius.circular(8),
                child: iconWidget,
              ),
              const SizedBox(width: 8),
              SizedBox(
                height: 40,
                width: 120,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFF3E5F5),
                    foregroundColor: const Color(0xFF4A148C),
                  ),
                  onPressed: () {},
                  child: const Text('保存する', style: TextStyle(fontSize: 13)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}