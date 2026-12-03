import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'edit_order_page.dart';

class OrderListPage extends StatefulWidget {
  final List<dynamic>? searchResults;
  final String? selectedSite;
  final bool isManager; // 管理者画面（true）か利用者画面（false）かを判定

  const OrderListPage({
    super.key,
    this.searchResults,
    this.selectedSite,
    this.isManager = true, // デフォルトは管理者画面（受注）
  });

  @override
  State<OrderListPage> createState() => _OrderListPageState();
}

class _OrderListPageState extends State<OrderListPage> {
  List<dynamic> orders = [];

  Future<void> loadOrders() async {
    final supabase = Supabase.instance.client;

    final sitesRes = await supabase
        .from('sites')
        .select('name, is_deleted');
    final sitesData = sitesRes as List<dynamic>;
    final deletedSiteNames = sitesData
        .where((e) => e['is_deleted'] == true)
        .map((e) => e['name'].toString())
        .toSet();

    // ★論理削除（operation_type == 'DELETE'）されたレコードを除外して取得
    final data = await supabase
        .from('orders')
        .select()
        //.neq('operation_type', 'DELETE')
        .order('created_at', ascending: false);

    final dataList = data as List<dynamic>;
    final filtered = dataList.where((o) {
      final mapO = o as Map<String, dynamic>;
      if (mapO['operation_type'] == 'DELETE') {
        return false;
      }
      final siteName = mapO['site']?.toString();
      if (siteName != null && deletedSiteNames.contains(siteName)) {
        return false;
      }
      if (widget.selectedSite != null && widget.selectedSite!.isNotEmpty) {
        return siteName == widget.selectedSite;
      }
      return true;
    }).toList();

    setState(() {
      orders = filtered;
    });
  }

  Future<void> _applyFilterToSearchResults(List<dynamic> results) async {
    final supabase = Supabase.instance.client;
    final sitesRes = await supabase
        .from('sites')
        .select('name, is_deleted');
    final sitesData = sitesRes as List<dynamic>;
    final deletedSiteNames = sitesData
        .where((e) => e['is_deleted'] == true)
        .map((e) => e['name'].toString())
        .toSet();

    // 検索結果に対しても念のため operation_type が 'DELETE' のものを除外
    final filtered = results.where((o) {
      final mapO = o as Map<String, dynamic>;
      if (mapO['operation_type'] == 'DELETE') {
        return false;
      }
      final siteName = mapO['site']?.toString();
      if (siteName != null && deletedSiteNames.contains(siteName)) {
        return false;
      }
      if (widget.selectedSite != null && widget.selectedSite!.isNotEmpty) {
        return siteName == widget.selectedSite;
      }
      return true;
    }).toList();

    setState(() {
      orders = filtered;
    });
  }

  @override
  void initState() {
    super.initState();
    if (widget.searchResults != null) {
      _applyFilterToSearchResults(widget.searchResults!);
    } else {
      loadOrders();
    }
  }

  bool _hasTimeType(dynamic dueTimeType, String target) {
    if (dueTimeType == null) return false;
    final str = dueTimeType.toString();
    final types = str.split(',').map((e) => e.trim()).toList();
    return types.contains(target);
  }

  String _formatTime(dynamic timeValue) {
    if (timeValue == null) return '--:--';
    final str = timeValue.toString().trim();
    if (str.isEmpty) return '--:--';
    if (str.length >= 5) {
      return str.substring(0, 5);
    }
    return str;
  }

  String _extractShippingField(Map<String, dynamic> item, List<String> keys) {
    for (final key in keys) {
      final val = item[key];
      if (val != null && val.toString().trim().isNotEmpty) {
        return val.toString().trim();
      }
    }
    return '';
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

  // ステータス表示ウィジェット（「確認中」 ⇄ 「手配完了」 ⇄ 薄紫背景の「発送完了」）
  Widget _buildStatusDisplayWidget(dynamic statusVal) {
    final int status = statusVal is int ? statusVal : 1;
    final bool isShipped = status == 5; // 5: 発送完了
    final bool isApproved = status == 3; // 3: 了解（手配完了）
    const Color activeYellowColor = Color(0xFFFFB300);
    const Color shippedPurpleColor = Color(0xFFE1BEE7);

    if (isShipped) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: shippedPurpleColor,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: Colors.purple.shade400, width: 1),
        ),
        child: const Text(
          '発送完了',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.bold,
            color: Colors.black,
          ),
        ),
      );
    } else if (isApproved) {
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
    final titleLabel = widget.isManager ? "受注" : "発注";
    final dateLabel = widget.isManager ? "受注日" : "発注日";

    return Scaffold(
      backgroundColor: const Color(0xFFE8F0FE),
      appBar: AppBar(
        title: Text(widget.searchResults != null ? "$titleLabel一覧（検索結果）" : "$titleLabel一覧"),
        backgroundColor: const Color(0xFFEFF5B8),
        foregroundColor: Colors.black,
        centerTitle: true,
      ),
      body: orders.isEmpty
          ? const Center(child: Text("該当するデータがありません"))
          : ListView.builder(
              // PC版スクロールバー操作用に右側のみ余白を確保
              padding: const EdgeInsets.only(
                left: 12.0,
                top: 12.0,
                right: 48.0,
                bottom: 12.0,
              ),
              itemCount: orders.length,
              itemBuilder: (context, index) {
                final o = orders[index] as Map<String, dynamic>;
                final orderDate = o['date']?.toString();
                final dueStr = (o['due'] == null || o['due'].toString().trim().isEmpty)
                    ? '未設定'
                    : o['due'].toString();
                final timeTypeStr = o['due_time_type'];

                final siteName = o['site'] ?? '未設定';
                final seq = o['site_seq'];
                // ★ 他の一覧画面と同様に「現場名 - 連番」の形式で表示するよう修正
                final siteDisplay = (seq != null) ? '$siteName -$seq' : siteName;

                final attachmentName = o['attachment_name']?.toString();
                final hasAttachment = attachmentName != null && attachmentName.trim().isNotEmpty;
                final int statusVal = o['status'] is int ? o['status'] : 1;
                final bool isShipped = statusVal == 5;

                final carrier = _extractShippingField(o, [
                  'carrier',
                  'shipping_carrier',
                  'shipping_company',
                  'transport_company',
                  'delivery_company',
                ]);
                final trackingNumber = _extractShippingField(o, [
                  'tracking_number',
                  'tracking_no',
                  'slip_number',
                  'invoice_number',
                ]);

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
                                    SizedBox(
                                      width: 70,
                                      child: Text(dateLabel, style: const TextStyle(fontSize: 13)),
                                    ),
                                    Expanded(
                                      child: Text(
                                        '：${orderDate ?? '未設定'}',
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
                                      child: Text('希望納期', style: const TextStyle(fontSize: 13)),
                                    ),
                                    Expanded(
                                      child: Text(
                                        '：$dueStr',
                                        style: const TextStyle(fontSize: 13),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),

                                SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: Row(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      _buildVerticalCheckItem('朝一', _hasTimeType(timeTypeStr, '朝一')),
                                      const SizedBox(width: 8),
                                      _buildVerticalCheckItem('午前', _hasTimeType(timeTypeStr, '午前')),
                                      const SizedBox(width: 8),
                                      _buildVerticalCheckItem('昼一', _hasTimeType(timeTypeStr, '昼一')),
                                      const SizedBox(width: 8),
                                      _buildVerticalCheckItem('午後', _hasTimeType(timeTypeStr, '午後')),
                                      const SizedBox(width: 8),
                                      _buildVerticalCheckItem('終日可', _hasTimeType(timeTypeStr, '終日可')),
                                      const SizedBox(width: 8),
                                      _buildVerticalCheckItem('時刻指定', _hasTimeType(timeTypeStr, '時刻指定')),
                                      const SizedBox(width: 8),
                                      Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Text('時刻', style: TextStyle(fontSize: 12, color: Colors.black87)),
                                          const SizedBox(height: 2),
                                          Text(_formatTime(o['due_time']), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 8),

                                _buildInlineCheckItem('最短希望：', o['fast'] == true),
                                const SizedBox(height: 4),

                                Text('品名：${o['item'] ?? ''}', style: const TextStyle(fontSize: 13), maxLines: 2, overflow: TextOverflow.ellipsis),
                                const SizedBox(height: 4),

                                Wrap(
                                  spacing: 16,
                                  children: [
                                    _buildInlineCheckItem('取りに行く：', o['pickup'] == true),
                                    _buildInlineCheckItem('配達：', o['delivery'] == 'あり'),
                                  ],
                                ),
                                const SizedBox(height: 4),

                                Text('場所：${o['place'] ?? ''}', style: const TextStyle(fontSize: 13), maxLines: 2, overflow: TextOverflow.ellipsis),
                                if (isShipped) ...[
                                  const SizedBox(height: 4),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          '運送会社：${carrier.isNotEmpty ? carrier : '未設定'}',
                                          style: const TextStyle(fontSize: 13),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Text(
                                          '追跡番号：${trackingNumber.isNotEmpty ? trackingNumber : '未設定'}',
                                          style: const TextStyle(fontSize: 13),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                                if (hasAttachment) ...[
                                  const SizedBox(height: 4),
                                  Text('添付：$attachmentName', style: const TextStyle(fontSize: 13), overflow: TextOverflow.ellipsis),
                                ],
                              ],
                            ),
                          ),
                          // 右上に「現場名-連番」「編集ボタン」「ステータス（確認中/手配完了/発送完了）」を縦並びで配置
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
                                          builder: (_) => EditOrderPage(
                                            orderId: o['id'],
                                            isManager: widget.isManager,
                                          ),
                                        ),
                                      );

                                      if (updated == true) {
                                        loadOrders();
                                      }
                                    },
                                    child: const Text("編集", style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                                  ),
                                ),
                                const SizedBox(height: 6),
                                _buildStatusDisplayWidget(o['status']),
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