import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'edit_repair_page.dart';

class RepairListPage extends StatefulWidget {
  final List? searchResults;
  final String? selectedSite;
  final bool isManager;

  const RepairListPage({
    super.key,
    this.searchResults,
    this.selectedSite,
    this.isManager = true,
  });

  @override
  State<RepairListPage> createState() => _RepairListPageState();
}

class _RepairListPageState extends State<RepairListPage> {
  List repairs = [];

  Future<void> loadRepairs() async {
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
        .from('repairs')
        .select()
        //.neq('operation_type', 'DELETE')
        .order('created_at', ascending: false);

    final filtered = (data as List).map((e) => Map<String, dynamic>.from(e)).where((r) {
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
      repairs = filtered;
    });
  }

  Future<void> _applyFilterToSearchResults(List results) async {
    final supabase = Supabase.instance.client;
    final sitesRes = await supabase
        .from('sites')
        .select('name, is_deleted');
    final sitesData = sitesRes as List;
    final deletedSiteNames = sitesData
        .where((e) => e['is_deleted'] == true)
        .map((e) => e['name'].toString())
        .toSet();

    final filtered = results.map((e) => Map<String, dynamic>.from(e)).where((r) {
      final siteName = r['site']?.toString();
      if (siteName != null && deletedSiteNames.contains(siteName)) {
        return false;
      }
      if (r['operation_type'] == 'DELETE') {
        return false;
      }
      if (widget.selectedSite != null && widget.selectedSite!.isNotEmpty) {
        return siteName == widget.selectedSite;
      }
      return true;
    }).toList();

    setState(() {
      repairs = filtered;
    });
  }

  @override
  void initState() {
    super.initState();
    if (widget.searchResults != null) {
      _applyFilterToSearchResults(widget.searchResults!);
    } else {
      loadRepairs();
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
          ? const Icon(Icons.check, size: 14, color: Colors.white)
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

  Widget _buildStatusDisplayWidget(dynamic statusVal) {
    final int status = statusVal is int ? statusVal : 1;
    final bool isApproved = status == 3;
    final backgroundColor = isApproved ? Colors.yellow : Colors.white;
    final borderColor = isApproved ? Colors.amber.shade800 : Colors.grey.shade500;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: borderColor, width: 1.2),
      ),
      child: Text(
        isApproved ? '手配完了' : '確認中',
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.bold,
          color: Colors.black87,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final String userTypeTitle = widget.isManager ? "管理者画面" : "利用者画面";
    final String pageSubTitle = widget.searchResults != null ? "故障／交換依頼一覧（検索結果）" : "故障／交換依頼一覧";

    return Scaffold(
      backgroundColor: const Color(0xFFFFF3E0),
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(80.0),
        child: AppBar(
          backgroundColor: widget.isManager ? const Color(0xFF009856) : const Color(0xFFEFF5B8),
          foregroundColor: widget.isManager ? Colors.white : Colors.black,
          elevation: 0,
          centerTitle: true,
          toolbarHeight: 80.0,
          title: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(userTypeTitle, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
              Text(pageSubTitle, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            ],
          ),
        ),
      ),
      body: repairs.isEmpty
          ? const Center(child: Text("該当するデータがありません"))
          : ListView.builder(
              // PC版スクロールバー操作用に右側のみ余白を確保
              padding: const EdgeInsets.only(
                left: 12.0,
                top: 12.0,
                right: 48.0,
                bottom: 12.0,
              ),
              itemCount: repairs.length,
              itemBuilder: (context, index) {
                final r = repairs[index];
                final contactDate = r['contact_date']?.toString();
                final prefDateStr = (r['preferred_date'] == null || r['preferred_date'].toString().trim().isEmpty)
                    ? '未設定'
                    : r['preferred_date'].toString();
                final siteName = r['site'] ?? '未設定';
                final seq = r['site_seq'];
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
                                    const SizedBox(width: 70, child: Text('連絡日', style: TextStyle(fontSize: 13))),
                                    Expanded(child: Text('：${contactDate ?? '未設定'}', style: const TextStyle(fontSize: 13), overflow: TextOverflow.ellipsis)),
                                  ],
                                ),
                                const SizedBox(height: 2),
                                Row(
                                  children: [
                                    const SizedBox(width: 70, child: Text('希望日', style: TextStyle(fontSize: 13))),
                                    Expanded(child: Text('：$prefDateStr', style: const TextStyle(fontSize: 13), overflow: TextOverflow.ellipsis)),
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
                                      _buildVerticalCheckItem('交換', r['is_exchange'] == true),
                                      const SizedBox(width: 12),
                                      _buildVerticalCheckItem('現場修理', r['is_repair'] == true),
                                      const SizedBox(width: 12),
                                      _buildVerticalCheckItem('返却', r['is_return'] == true),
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
                                Text(siteDisplay, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis),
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
                                      final supabase = Supabase.instance.client;
                                      final id = r['id'];
                                      if (id != null) {
                                        final latestCheck = await supabase
                                            .from('repairs')
                                            .select('operation_type')
                                            .eq('id', id)
                                            .maybeSingle();

                                        if (latestCheck == null || latestCheck['operation_type'] == 'DELETE') {
                                          if (context.mounted) {
                                            await showDialog(
                                              context: context,
                                              barrierDismissible: false,
                                              builder: (ctx) => AlertDialog(
                                                title: const Text('通知'),
                                                content: const Text('このデータは既にキャンセルされています。'),
                                                actions: [
                                                  TextButton(
                                                    onPressed: () {
                                                      Navigator.pop(ctx);
                                                      loadRepairs();
                                                    },
                                                    child: const Text('ＯＫ'),
                                                  ),
                                                ],
                                              ),
                                            );
                                          }
                                          return;
                                        }
                                      }

                                      if (context.mounted) {
                                        final updated = await Navigator.push(
                                          context,
                                          MaterialPageRoute(
                                            builder: (_) => EditRepairPage(
                                              repairData: r,
                                              isManager: widget.isManager,
                                            ),
                                          ),
                                        );

                                        if (updated == true) {
                                          loadRepairs();
                                        }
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