import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'order_list_page.dart';
import 'return_list_page.dart';
import 'repair_list_page.dart';
import 'admin_dashboard_page.dart';
import 'message_input_page.dart';
import 'admin_session.dart';
import 'edit_order_page.dart';
import 'edit_return_page.dart';
import 'edit_repair_page.dart';

class AdminTopPage extends StatefulWidget {
  const AdminTopPage({super.key});

  @override
  State<AdminTopPage> createState() => _AdminTopPageState();
}

class _AdminTopPageState extends State<AdminTopPage> {
  final _supabase = Supabase.instance.client;

  List _messages = [];
  List _orders = [];
  List _returns = [];
  List _repairs = [];
  Set _deletedSiteNames = {};
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _fetchData();
  }

  Future<void> _fetchData() async {
    setState(() => _isLoading = true);
    try {
      final sitesRes = await _supabase
          .from('sites')
          .select('name, is_deleted');
      final sitesData = sitesRes as List;
      _deletedSiteNames = sitesData
          .where((e) => e['is_deleted'] == true)
          .map((e) => e['name'].toString())
          .toSet();

      final msgRes = await _supabase
          .from('messages')
          .select()
          .order('created_at', ascending: false)
          .limit(50);

      final orderRes = await _supabase
          .from('orders')
          .select()
          //.neq('operation_type', 'DELETE')
          .order('created_at', ascending: false)
          .limit(50);

      final returnRes = await _supabase
          .from('returns')
          .select()
          //.neq('operation_type', 'DELETE')
          .order('created_at', ascending: false)
          .limit(50);

      final repairRes = await _supabase
          .from('repairs')
          .select()
          //.neq('operation_type', 'DELETE')
          .order('created_at', ascending: false)
          .limit(50);

      if (mounted) {
        setState(() {
          _messages = (msgRes as List).where((item) {
            final siteName = item['site_name']?.toString();
            final inputSite = item['input_site']?.toString();
            final isSiteDeleted = siteName != null && _deletedSiteNames.contains(siteName);
            final isInputSiteDeleted = inputSite != null && _deletedSiteNames.contains(inputSite);
            return !isSiteDeleted && !isInputSiteDeleted;
          }).toList();

          _orders = (orderRes as List).where((item) {
            final siteName = item['site']?.toString();
            final isSiteValid = siteName == null || !_deletedSiteNames.contains(siteName);
            return isSiteValid && item['operation_type'] != 'DELETE';
          }).toList();

          _returns = (returnRes as List).where((item) {
            final siteName = item['site']?.toString();
            final isSiteValid = siteName == null || !_deletedSiteNames.contains(siteName);
            return isSiteValid && item['operation_type'] != 'DELETE';
          }).toList();

          _repairs = (repairRes as List).where((item) {
            final siteName = item['site']?.toString();
            final isSiteValid = siteName == null || !_deletedSiteNames.contains(siteName);
            return isSiteValid && item['operation_type'] != 'DELETE';
          }).toList();

          _isLoading = false;
        });
      }
    } catch (e) {
      debugPrint('データ取得エラー: $e');
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _checkAndNavigate({
    required String table,
    required int id,
    required Widget destinationPage,
  }) async {
    try {
      final res = await _supabase
          .from(table)
          .select()
          .eq('id', id)
          .maybeSingle();

      if (res == null || res['operation_type'] == 'DELETE') {
        if (mounted) {
          await showDialog(
            context: context,
            barrierDismissible: false,
            builder: (ctx) => AlertDialog(
              title: const Text('通知'),
              content: const Text('このデータは既に他のユーザーによってキャンセル（削除）されています。'),
              actions: [
                TextButton(
                  onPressed: () {
                    Navigator.pop(ctx);
                    _fetchData();
                  },
                  child: const Text('ＯＫ'),
                ),
              ],
            ),
          );
        }
        return;
      }

      if (mounted) {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => destinationPage),
        ).then((_) => _fetchData());
      }
    } catch (e) {
      debugPrint('データ確認エラー: $e');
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

  String _extractShippingField(Map item, List<String> keys) {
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
          ? const Icon(Icons.check, size: 14, color: Colors.white)
          : null,
    );
  }

  Widget _buildVerticalCheckItem(String label, bool isChecked) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(label, style: const TextStyle(fontSize: 11, color: Colors.black87)),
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

    Color backgroundColor;
    Color borderColor;
    String label;

    if (status == 5) {
      backgroundColor = const Color(0xFFE1BEE7);
      borderColor = Colors.purple.shade400;
      label = '発送完了';
    } else if (status == 3) {
      backgroundColor = Colors.yellow;
      borderColor = Colors.amber.shade800;
      label = '手配完了';
    } else {
      backgroundColor = Colors.white;
      borderColor = Colors.grey.shade500;
      label = '確認中';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: borderColor, width: 1.2),
      ),
      child: Text(
        label,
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
    return Scaffold(
      appBar: AppBar(
        title: const Text('管理者画面', style: TextStyle(color: Colors.white)),
        backgroundColor: const Color(0xFF009856),
        centerTitle: true,
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              // PC版スクロールバー操作用に右側のみ余白を確保
              padding: const EdgeInsets.only(
                left: 16.0,
                top: 16.0,
                right: 48.0,
                bottom: 16.0,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF4499ED),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 2),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                              side: const BorderSide(color: Colors.black),
                            ),
                          ),
                          onPressed: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const OrderListPage(isManager: true),
                              ),
                            ).then((_) => _fetchData());
                          },
                          child: const Text('受注', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFFED6E44),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 2),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                              side: const BorderSide(color: Colors.black),
                            ),
                          ),
                          onPressed: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(builder: (_) => const ReturnListPage()),
                            ).then((_) => _fetchData());
                          },
                          child: const Text('返却', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFFFFB74D),
                            foregroundColor: Colors.black87,
                            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 1),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                              side: const BorderSide(color: Colors.black),
                            ),
                          ),
                          onPressed: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(builder: (_) => const RepairListPage(isManager: true)),
                            ).then((_) => _fetchData());
                          },
                          child: const Text('故障/交換', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.white,
                            foregroundColor: Colors.black,
                            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 2),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                              side: const BorderSide(color: Colors.black),
                            ),
                          ),
                          onPressed: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(builder: (_) => const MessageInputPage()),
                            ).then((_) => _fetchData());
                          },
                          child: const Text('メッセージ', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFFC0C0C0),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 2),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                              side: const BorderSide(color: Colors.black),
                            ),
                          ),
                          onPressed: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(builder: (_) => const AdminDashboardPage()),
                            );
                          },
                          child: const Text('管理画面', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  const Text('メッセージ', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  Container(
                    height: 180,
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.black),
                    ),
                    padding: const EdgeInsets.all(12),
                    child: _messages.isEmpty
                        ? const Center(child: Text('メッセージはありません'))
                        : ListView.separated(
                            itemCount: _messages.length,
                            separatorBuilder: (context, index) => const Divider(color: Colors.black),
                            itemBuilder: (context, index) {
                              final item = _messages[index];
                              final dateStr = item['date']?.toString() ?? '';
                              final siteName = item['site_name']?.toString();
                              final inputSite = item['input_site']?.toString();
                              final isInputSiteMode = (siteName == null || siteName.isEmpty) &&
                                  (inputSite != null && inputSite.isNotEmpty);

                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    crossAxisAlignment: CrossAxisAlignment.center,
                                    children: [
                                      Expanded(
                                        child: Text('登録日：$dateStr', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                                      ),
                                      const SizedBox(width: 8),
                                      if (isInputSiteMode)
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFFFFDE7),
                                            border: Border.all(color: Colors.black),
                                            borderRadius: BorderRadius.circular(4),
                                          ),
                                          child: Text(
                                            '入力現場：$inputSite',
                                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                          ),
                                        )
                                      else
                                        Expanded(
                                          child: Text(
                                            '現場名：${siteName ?? '全現場'}',
                                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                            textAlign: TextAlign.right,
                                          ),
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 2),
                                  Text(item['content'] ?? '', style: const TextStyle(fontSize: 14, height: 1.3)),
                                ],
                              );
                            },
                          ),
                  ),
                  const SizedBox(height: 20),
                  const Text('最近の受注状況', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  Container(
                    height: 280,
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: const Color(0xFFEDF5FF),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.black),
                    ),
                    padding: const EdgeInsets.all(12),
                    child: _orders.isEmpty
                        ? const Center(child: Text('受注履歴はありません'))
                        : ListView.separated(
                            itemCount: _orders.length,
                            separatorBuilder: (context, index) => const Divider(color: Colors.black),
                            itemBuilder: (context, index) {
                              final item = _orders[index] as Map;
                              final timeTypeStr = item['due_time_type'];
                              final siteName = item['site'] ?? '未設定';
                              final seq = item['site_seq'];
                              final siteDisplay = (seq != null) ? '$siteName -$seq' : siteName;
                              final attachmentName = item['attachment_name']?.toString();
                              final hasAttachment = attachmentName != null && attachmentName.trim().isNotEmpty;
                              final int statusVal = item['status'] is int ? item['status'] : 1;
                              final bool isShipped = statusVal == 5;

                              final carrier = _extractShippingField(item, [
                                'carrier',
                                'shipping_carrier',
                                'shipping_company',
                                'transport_company',
                                'delivery_company',
                              ]);
                              final trackingNumber = _extractShippingField(item, [
                                'tracking_number',
                                'tracking_no',
                                'slip_number',
                                'invoice_number',
                              ]);

                              return InkWell(
                                onTap: () => _checkAndNavigate(
                                  table: 'orders',
                                  id: item['id'],
                                  destinationPage: EditOrderPage(orderId: item['id'], isManager: true),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        Expanded(
                                          flex: 4,
                                          child: Text('受注日：${item['date'] ?? '未設定'}', style: const TextStyle(fontSize: 13)),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          flex: 6,
                                          child: Text(
                                            '現場名：$siteDisplay',
                                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                            textAlign: TextAlign.right,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 2),
                                    Text('希望納期：${item['due'] ?? '未設定'}', style: const TextStyle(fontSize: 13)),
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
                                              const Text('時刻', style: TextStyle(fontSize: 11, color: Colors.black87)),
                                              const SizedBox(height: 2),
                                              Text(_formatTime(item['due_time']), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        _buildInlineCheckItem('最短希望：', item['fast'] == true),
                                        _buildStatusDisplayWidget(item['status']),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Text('品名：${item['item'] ?? ''}', style: const TextStyle(fontSize: 13), maxLines: 2, overflow: TextOverflow.ellipsis),
                                    const SizedBox(height: 4),
                                    Wrap(
                                      spacing: 16,
                                      children: [
                                        _buildInlineCheckItem('取りに行く：', item['pickup'] == true),
                                        _buildInlineCheckItem('配達：', item['delivery'] == 'あり'),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Text('場所：${item['place'] ?? ''}', style: const TextStyle(fontSize: 13), maxLines: 2, overflow: TextOverflow.ellipsis),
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
                              );
                            },
                          ),
                  ),
                  const SizedBox(height: 20),
                  const Text('最近の返却状況', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  Container(
                    height: 240,
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFF0F0),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.black),
                    ),
                    padding: const EdgeInsets.all(12),
                    child: _returns.isEmpty
                        ? const Center(child: Text('返却履歴はありません'))
                        : ListView.separated(
                            itemCount: _returns.length,
                            separatorBuilder: (context, index) => const Divider(color: Colors.black),
                            itemBuilder: (context, index) {
                              final item = _returns[index];
                              final siteName = item['site'] ?? '未設定';
                              final seq = item['site_seq'] ?? item['return_seq'];
                              final siteDisplay = (seq != null) ? '$siteName -$seq' : siteName;
                              final attachmentName = item['attachment_name']?.toString();
                              final hasAttachment = attachmentName != null && attachmentName.trim().isNotEmpty;

                              return InkWell(
                                onTap: () => _checkAndNavigate(
                                  table: 'returns',
                                  id: item['id'],
                                  destinationPage: EditReturnPage(returnData: item, isManager: true),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        Expanded(
                                          flex: 4,
                                          child: Text('連絡日：${item['contact_date'] ?? '未設定'}', style: const TextStyle(fontSize: 13)),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          flex: 6,
                                          child: Text(
                                            '現場名：$siteDisplay',
                                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                            textAlign: TextAlign.right,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 2),
                                    Text('返却希望日：${item['end_date'] ?? '未設定'}', style: const TextStyle(fontSize: 13)),
                                    const SizedBox(height: 4),
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        _buildInlineCheckItem('最短希望：', item['fast'] == true),
                                        _buildStatusDisplayWidget(item['status']),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Text('品名：${item['item'] ?? ''}', style: const TextStyle(fontSize: 13), maxLines: 2, overflow: TextOverflow.ellipsis),
                                    const SizedBox(height: 4),
                                    Text('場所：${item['place'] ?? ''}', style: const TextStyle(fontSize: 13), maxLines: 2, overflow: TextOverflow.ellipsis),
                                    const SizedBox(height: 8),
                                    SingleChildScrollView(
                                      scrollDirection: Axis.horizontal,
                                      child: Row(
                                        children: [
                                          _buildVerticalCheckItem('現場引取', (item['site_pickup'] ?? item['pickup']) == true),
                                          const SizedBox(width: 12),
                                          _buildVerticalCheckItem('直接返却', item['direct_return'] == true),
                                          const SizedBox(width: 12),
                                          _buildVerticalCheckItem('浜町', item['hamacho'] == true),
                                          const SizedBox(width: 12),
                                          _buildVerticalCheckItem('大正', item['taisho'] == true),
                                        ],
                                      ),
                                    ),
                                    if (hasAttachment) ...[
                                      const SizedBox(height: 4),
                                      Text('添付：$attachmentName', style: const TextStyle(fontSize: 13), overflow: TextOverflow.ellipsis),
                                    ],
                                  ],
                                ),
                              );
                            },
                          ),
                  ),
                  const SizedBox(height: 20),
                  const Text('最近の故障／交換依頼状況', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  Container(
                    height: 240,
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFF3E0),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.black),
                    ),
                    padding: const EdgeInsets.all(12),
                    child: _repairs.isEmpty
                        ? const Center(child: Text('故障／交換依頼履歴はありません'))
                        : ListView.separated(
                            itemCount: _repairs.length,
                            separatorBuilder: (context, index) => const Divider(color: Colors.black),
                            itemBuilder: (context, index) {
                              final item = _repairs[index];
                              final siteName = item['site'] ?? '未設定';
                              final seq = item['site_seq'];
                              final siteDisplay = (seq != null) ? '$siteName -$seq' : siteName;
                              final attachmentName = item['attachment_name']?.toString();
                              final hasAttachment = attachmentName != null && attachmentName.trim().isNotEmpty;

                              return InkWell(
                                onTap: () => _checkAndNavigate(
                                  table: 'repairs',
                                  id: item['id'],
                                  destinationPage: EditRepairPage(repairData: item, isManager: true),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        Expanded(
                                          flex: 4,
                                          child: Text('連絡日：${item['contact_date'] ?? '未設定'}', style: const TextStyle(fontSize: 13)),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          flex: 6,
                                          child: Text(
                                            '現場名：$siteDisplay',
                                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                            textAlign: TextAlign.right,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 2),
                                    Text('希望日：${item['preferred_date'] ?? '未設定'}', style: const TextStyle(fontSize: 13)),
                                    const SizedBox(height: 4),
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        _buildInlineCheckItem('最短希望：', item['fast'] == true),
                                        _buildStatusDisplayWidget(item['status']),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Text('品名：${item['item'] ?? ''}', style: const TextStyle(fontSize: 13), maxLines: 2, overflow: TextOverflow.ellipsis),
                                    const SizedBox(height: 4),
                                    Text('場所：${item['place'] ?? ''}', style: const TextStyle(fontSize: 13), maxLines: 2, overflow: TextOverflow.ellipsis),
                                    const SizedBox(height: 8),
                                    SingleChildScrollView(
                                      scrollDirection: Axis.horizontal,
                                      child: Row(
                                        children: [
                                          _buildVerticalCheckItem('交換', item['is_exchange'] == true),
                                          const SizedBox(width: 12),
                                          _buildVerticalCheckItem('現場修理', item['is_repair'] == true),
                                          const SizedBox(width: 12),
                                          _buildVerticalCheckItem('返却', item['is_return'] == true),
                                        ],
                                      ),
                                    ),
                                    if (hasAttachment) ...[
                                      const SizedBox(height: 4),
                                      Text('添付：$attachmentName', style: const TextStyle(fontSize: 13), overflow: TextOverflow.ellipsis),
                                    ],
                                  ],
                                ),
                              );
                            },
                          ),
                  ),
                  const SizedBox(height: 20),
                ],
              ),
            ),
    );
  }
}