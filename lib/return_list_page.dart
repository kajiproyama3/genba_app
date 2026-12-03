import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'edit_return_page.dart';

class ReturnListPage extends StatefulWidget {
  final dynamic searchResults;
  final String? selectedSite;

  const ReturnListPage({super.key, this.searchResults, this.selectedSite});

  @override
  State<ReturnListPage> createState() => _ReturnListPageState();
}

class _ReturnListPageState extends State<ReturnListPage> {
  var returns = [];

  Future<void> loadReturns() async {
    final supabase = Supabase.instance.client;
    final sitesRes = await supabase
        .from('sites')
        .select('name, is_deleted');
    final sitesData = sitesRes as List;
    final deletedSiteNames = sitesData
        .where((e) => e['is_deleted'] == true)
        .map((e) => e['name'].toString())
        .toSet();

    final data = await supabase
        .from('returns')
        .select()
        //.neq('operation_type', 'DELETE')
        .order('created_at', ascending: false);

    final filtered = (data as List).where((r) {
      if (r['operation_type'] == 'DELETE') {
        return false;
      }
      final siteName = r['site']?.toString();
      if (siteName != null && deletedSiteNames.contains(siteName)) {
        return false;
      }
      if (widget.selectedSite != null && widget.selectedSite!.isNotEmpty) {
        return siteName == widget.selectedSite;
      }
      return true;
    }).toList();

    setState(() {
      returns = filtered;
    });
  }

  Future<void> _applyFilterToSearchResults(dynamic results) async {
    final supabase = Supabase.instance.client;
    final sitesRes = await supabase
        .from('sites')
        .select('name, is_deleted');
    final sitesData = sitesRes as List;
    final deletedSiteNames = sitesData
        .where((e) => e['is_deleted'] == true)
        .map((e) => e['name'].toString())
        .toSet();

    final filtered = (results as List).where((r) {
      if (r['operation_type'] == 'DELETE') {
        return false;
      }
      final siteName = r['site']?.toString();
      if (siteName != null && deletedSiteNames.contains(siteName)) {
        return false;
      }
      if (widget.selectedSite != null && widget.selectedSite!.isNotEmpty) {
        return siteName == widget.selectedSite;
      }
      return true;
    }).toList();

    setState(() {
      returns = filtered;
    });
  }

  @override
  void initState() {
    super.initState();
    if (widget.searchResults != null) {
      _applyFilterToSearchResults(widget.searchResults);
    } else {
      loadReturns();
    }
  }

  Widget _buildColoredCheckBox(bool isChecked) {
    return Container(
      width: 18,
      height: 18,
      margin: const EdgeInsets.symmetric(vertical: 2),
      decoration: BoxDecoration(
        color: isChecked ? const Color(0xFF6750A4) : Colors.transparent,
        borderRadius: BorderRadius.circular(2),
        border: Border.all(
          color: isChecked ? const Color(0xFF6750A4) : Colors.grey.shade600,
          width: 2,
        ),
      ),
      child: isChecked
          ? const Icon(
              Icons.check,
              size: 14,
              color: Colors.white,
            )
          : null,
    );
  }

  Widget _buildVerticalCheckItem(String label, bool isChecked) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(label, style: const TextStyle(fontSize: 12, color: Colors.black87)),
        const SizedBox(height: 2),
        _buildColoredCheckBox(isChecked),
      ],
    );
  }

  Widget _buildInlineCheckItem(String label, bool isChecked) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(label, style: const TextStyle(fontSize: 13)),
        const SizedBox(width: 4),
        _buildColoredCheckBox(isChecked),
      ],
    );
  }

  // ★ 一覧表のステータス表示（「確認中」 ⇄ 黄色背景の「手配完了」）
  Widget _buildStatusDisplayWidget(dynamic statusVal) {
    final int status = statusVal is int ? statusVal : 1;
    final bool isApproved = status == 3;
    const Color activeYellowColor = Color(0xFFFFB300);

    if (isApproved) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: activeYellowColor,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: Colors.black54, width: 1),
        ),
        child: const Text(
          '手配完了',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.bold,
            color: Colors.black,
          ),
        ),
      );
    } else {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: Colors.grey.shade500, width: 1.2),
        ),
        child: const Text(
          '確認中',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.bold,
            color: Colors.black87,
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFFFEBEE),
      appBar: AppBar(
        title: Text(widget.searchResults != null ? "返却一覧（検索結果）" : "返却一覧"),
        backgroundColor: const Color(0xFFEFF5B8),
        foregroundColor: Colors.black,
        centerTitle: true,
      ),
      body: returns.isEmpty
          ? const Center(child: Text("該当するデータがありません"))
          : ListView.builder(
              // PC版スクロールバー操作用に右側のみ余白を確保
              padding: const EdgeInsets.only(
                left: 12.0,
                top: 12.0,
                right: 48.0,
                bottom: 12.0,
              ),
              itemCount: returns.length,
              itemBuilder: (context, index) {
                final r = returns[index];
                final contactDate = r['contact_date']?.toString();
                final endDateStr = (r['end_date'] == null || r['end_date'].toString().trim().isEmpty)
                    ? '未設定'
                    : r['end_date'].toString();
                final siteName = r['site'] ?? '未設定';
                final seq = r['site_seq'] ?? r['return_seq'];
                final siteDisplay = (seq != null) ? '$siteName -$seq' : siteName;

                final attachmentName = r['attachment_name']?.toString();
                final hasAttachment = attachmentName != null && attachmentName.trim().isNotEmpty;

                return Column(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        border: Border.all(color: Colors.grey),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Stack(
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(right: 80.0),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const SizedBox(
                                      width: 70,
                                      child: Text('連絡日', style: TextStyle(fontSize: 13)),
                                    ),
                                    Expanded(
                                      child: Text(
                                        '：${contactDate ?? '未設定'}',
                                        style: const TextStyle(fontSize: 13),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 2),

                                Row(
                                  children: [
                                    const SizedBox(
                                      width: 70,
                                      child: Text('返却希望日', style: TextStyle(fontSize: 13)),
                                    ),
                                    Expanded(
                                      child: Text(
                                        '：$endDateStr',
                                        style: const TextStyle(fontSize: 13),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),

                                _buildInlineCheckItem('最短希望：', r['fast'] == true),
                                const SizedBox(height: 4),

                                Text('品名：${r['item'] ?? ''}', style: const TextStyle(fontSize: 13), maxLines: 2, overflow: TextOverflow.ellipsis),
                                const SizedBox(height: 4),

                                Text('場所：${r['place'] ?? ''}', style: const TextStyle(fontSize: 13), maxLines: 2, overflow: TextOverflow.ellipsis),
                                const SizedBox(height: 8),

                                SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: Row(
                                    children: [
                                      _buildVerticalCheckItem('現場引取', (r['site_pickup'] ?? r['pickup']) == true),
                                      const SizedBox(width: 12),
                                      _buildVerticalCheckItem('直接返却', r['direct_return'] == true),
                                      const SizedBox(width: 12),
                                      _buildVerticalCheckItem('浜町', r['hamacho'] == true),
                                      const SizedBox(width: 12),
                                      _buildVerticalCheckItem('大正', r['taisho'] == true),
                                    ],
                                  ),
                                ),
                                if (hasAttachment) ...[
                                  const SizedBox(height: 4),
                                  Text('添付：$attachmentName', style: const TextStyle(fontSize: 13), overflow: TextOverflow.ellipsis),
                                ],
                              ],
                            ),
                          ),
                          Positioned(
                            top: 0,
                            right: 0,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  siteDisplay,
                                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 4),
                                SizedBox(
                                  height: 30,
                                  child: ElevatedButton(
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: Colors.white,
                                      foregroundColor: Colors.black,
                                      side: const BorderSide(color: Colors.black54),
                                      padding: const EdgeInsets.symmetric(horizontal: 10),
                                    ),
                                    onPressed: () async {
                                      final updated = await Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder: (_) => EditReturnPage(returnData: r),
                                        ),
                                      );

                                      if (updated == true) {
                                        loadReturns();
                                      }
                                    },
                                    child: const Text("編集", style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                                  ),
                                ),
                                const SizedBox(height: 6),
                                _buildStatusDisplayWidget(r['status']),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                );
              },
            ),
    );
  }
}