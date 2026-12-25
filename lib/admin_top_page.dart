import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'order_list_page.dart';
import 'return_list_page.dart';
import 'repair_list_page.dart';
import 'admin_dashboard_page.dart';
import 'message_input_page.dart';
import 'edit_order_page.dart';
import 'edit_return_page.dart';
import 'edit_repair_page.dart';
import 'utils/date_time_format.dart';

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

  static const List<double> _grayscaleMatrix = <double>[
    0.2126, 0.7152, 0.0722, 0, 0,
    0.2126, 0.7152, 0.0722, 0, 0,
    0.2126, 0.7152, 0.0722, 0, 0,
    0,      0,      0,      1, 0,
  ];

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
          .order('created_at', ascending: false)
          .limit(50);

      final returnRes = await _supabase
          .from('returns')
          .select()
          .order('created_at', ascending: false)
          .limit(50);

      final repairRes = await _supabase
          .from('repairs')
          .select()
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
            return siteName == null || !_deletedSiteNames.contains(siteName);
          }).toList();

          _returns = (returnRes as List).where((item) {
            final siteName = item['site']?.toString();
            return siteName == null || !_deletedSiteNames.contains(siteName);
          }).toList();

          _repairs = (repairRes as List).where((item) {
            final siteName = item['site']?.toString();
            return siteName == null || !_deletedSiteNames.contains(siteName);
          }).toList();

          _isLoading = false;
        });
      }
    } catch (e) {
      debugPrint('データ取得エラー: $e');
      if (mounted) setState(() => _isLoading = false);
    }
  }

  int? _parseInt(dynamic val) {
    if (val == null) return null;
    if (val is int) return val;
    return int.tryParse(val.toString());
  }

  String _sourceTypeLabel(String? type) {
    switch (type) {
      case 'order':
        return '受注';
      case 'return':
        return '返却';
      case 'repair':
        return '故障/交換';
      default:
        return '';
    }
  }

  Color _sourceBadgeBackgroundColor(String? type) {
    switch (type) {
      case 'return':
        return const Color(0xFFFFF0F0);
      case 'repair':
        return const Color(0xFFFFFDE7);
      case 'order':
      default:
        return const Color(0xFFE8F0FE);
    }
  }

  Color _sourceBadgeBorderColor(String? type) {
    switch (type) {
      case 'return':
        return const Color(0xFFED6E44);
      case 'repair':
        return const Color(0xFFFFB74D);
      case 'order':
      default:
        return const Color(0xFF4499ED);
    }
  }

  void _openMessageInputWithSource({
    required String sourceType,
    required Map<String, dynamic> sourceRow,
  }) {
    final int? sourceId = _parseInt(sourceRow['id']);
    final int? sourceSeq = _parseInt(sourceRow['site_seq'] ?? sourceRow['return_seq']);
    final String siteName = sourceRow['site']?.toString() ?? '';

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => MessageInputPage(
          initialSiteName: siteName,
          sourceType: sourceType,
          sourceId: sourceId,
          sourceSeq: sourceSeq,
          sourceData: sourceRow,
        ),
      ),
    ).then((_) => _fetchData());
  }

  Future<void> _openMessageSource(Map item) async {
    final sourceType = item['source_type']?.toString().trim();
    final int? sourceId = _parseInt(item['source_id']);
    if (sourceType == null || sourceType.isEmpty || sourceId == null) return;

    try {
      if (sourceType == 'order') {
        await _checkAndNavigate(
          table: 'orders',
          id: sourceId,
          destinationPage: EditOrderPage(orderId: sourceId, isManager: true),
        );
      } else if (sourceType == 'return') {
        final row = await _supabase
            .from('returns')
            .select()
            .eq('id', sourceId)
            .maybeSingle();
        if (row != null && mounted) {
          await _checkAndNavigate(
            table: 'returns',
            id: sourceId,
            destinationPage: EditReturnPage(
              returnData: Map<String, dynamic>.from(row),
              isManager: true,
            ),
          );
        }
      } else if (sourceType == 'repair') {
        final row = await _supabase
            .from('repairs')
            .select()
            .eq('id', sourceId)
            .maybeSingle();
        if (row != null && mounted) {
          await _checkAndNavigate(
            table: 'repairs',
            id: sourceId,
            destinationPage: EditRepairPage(
              repairData: Map<String, dynamic>.from(row),
              isManager: true,
            ),
          );
        }
      }
    } catch (e) {
      debugPrint('メッセージ元情報遷移エラー: $e');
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
    final types = dueTimeType
        .toString()
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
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

  Widget _buildCopyableText(
    String text, {
    TextStyle? style,
    TextAlign? textAlign,
    int? maxLines,
  }) {
    return SelectableText(
      text,
      style: style,
      textAlign: textAlign,
      maxLines: maxLines,
      contextMenuBuilder: (context, editableTextState) {
        return AdaptiveTextSelectionToolbar.buttonItems(
          anchors: editableTextState.contextMenuAnchors,
          buttonItems: editableTextState.contextMenuButtonItems
              .where((item) => item.type == ContextMenuButtonType.copy)
              .toList(),
        );
      },
    );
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
        _buildCopyableText(
          label,
          style: const TextStyle(fontSize: 11, color: Colors.black87),
          maxLines: 1,
        ),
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
        Flexible(
          child: _buildCopyableText(
            label,
            style: const TextStyle(fontSize: 13),
            maxLines: 1,
          ),
        ),
        const SizedBox(width: 4),
        _buildColoredCheckBox(isChecked),
      ],
    );
  }

  Widget _buildMessageActionBadge(VoidCallback onTap) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: CustomPaint(
          painter: _WavyBadgePainter(
            fillColor: const Color(0xFFFFF59D),
            strokeColor: const Color(0xFFFBC02D),
          ),
          child: const Padding(
            padding: EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            child: Text(
              'ﾒｯｾｰｼﾞ',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.bold,
                color: Colors.black87,
              ),
            ),
          ),
        ),
      ),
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

  Widget _buildCancelledBadge(VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: const Color(0xFFF8D2D7),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: const Color(0xFFDD213A), width: 1.5),
        ),
        child: const Text(
          'ｷｬﾝｾﾙ済',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.bold,
            color: Color(0xFFDD213A),
          ),
        ),
      ),
    );
  }

  Widget _wrapCancelledCard({
    required bool isCancelled,
    required Widget child,
    required VoidCallback onBadgeTap,
  }) {
    if (!isCancelled) return child;
    return Stack(
      children: [
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: const Color(0xFFD6D6D6),
            borderRadius: BorderRadius.circular(6),
          ),
          child: ColorFiltered(
            colorFilter: const ColorFilter.matrix(_grayscaleMatrix),
            child: child,
          ),
        ),
        Positioned(
          top: 24,
          right: 8,
          child: _buildCancelledBadge(onBadgeTap),
        ),
      ],
    );
  }

  Widget _buildCardOpenButton({
    required bool isCancelled,
    required VoidCallback onTap,
  }) {
    if (isCancelled) return const SizedBox.shrink();
    return Align(
      alignment: Alignment.centerRight,
      child: TextButton(
        style: TextButton.styleFrom(
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          minimumSize: Size.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        onPressed: onTap,
        child: const Text(
          '詳細・編集 >',
          style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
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
                          child: const Text('ﾒｯｾｰｼﾞ', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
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
                  const Text('ﾒｯｾｰｼﾞ', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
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
                        ? const Center(child: Text('ﾒｯｾｰｼﾞはありません'))
                        : ListView.separated(
                            itemCount: _messages.length,
                            separatorBuilder: (context, index) => const Divider(color: Colors.black),
                            itemBuilder: (context, index) {
                              final item = _messages[index] as Map<String, dynamic>;
                              final dateStr = item['date']?.toString() ?? '';
                              final dateTimeDisplay = formatDateWithCreatedAtTime(
                                baseDateText: dateStr,
                                createdAtRaw: item['created_at']?.toString(),
                              );
                              final siteName = item['site_name']?.toString();
                              final inputSite = item['input_site']?.toString();
                              final isInputSiteMode = (siteName == null || siteName.isEmpty) &&
                                  (inputSite != null && inputSite.isNotEmpty);

                              final sourceType = item['source_type']?.toString().trim();
                              final int? sourceId = _parseInt(item['source_id']);
                              final int? sourceSeq = _parseInt(item['source_seq']);
                              final bool hasSource =
                                  sourceType != null && sourceType.isNotEmpty && sourceId != null;

                              final String effectiveSite =
                                  isInputSiteMode ? (inputSite ?? '') : (siteName ?? '全現場');
                              final String sourceKey = sourceSeq != null
                                  ? '${_sourceTypeLabel(sourceType)}:$effectiveSite-$sourceSeq'
                                  : '${_sourceTypeLabel(sourceType)}:$effectiveSite';

                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    crossAxisAlignment: CrossAxisAlignment.center,
                                    children: [
                                      Flexible(
                                        flex: 4,
                                        child: _buildCopyableText(
                                          '登録日：$dateTimeDisplay',
                                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                                          maxLines: 1,
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        flex: 6,
                                        child: isInputSiteMode
                                            ? Align(
                                                alignment: Alignment.centerRight,
                                                child: Container(
                                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                  decoration: BoxDecoration(
                                                    color: const Color(0xFFFFFDE7),
                                                    border: Border.all(color: Colors.black),
                                                    borderRadius: BorderRadius.circular(4),
                                                  ),
                                                  child: _buildCopyableText(
                                                    '入力現場：$inputSite',
                                                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                                                    maxLines: 1,
                                                  ),
                                                ),
                                              )
                                            : _buildCopyableText(
                                                '現場名：${siteName ?? '全現場'}',
                                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                                                textAlign: TextAlign.right,
                                                maxLines: 1,
                                              ),
                                      ),
                                    ],
                                  ),
                                  if (hasSource) ...[
                                    const SizedBox(height: 4),
                                    Align(
                                      alignment: Alignment.centerRight,
                                      child: MouseRegion(
                                        cursor: SystemMouseCursors.click,
                                        child: InkWell(
                                          onTap: () => _openMessageSource(item),
                                          borderRadius: BorderRadius.circular(4),
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                            decoration: BoxDecoration(
                                              color: _sourceBadgeBackgroundColor(sourceType),
                                              border: Border.all(
                                                color: _sourceBadgeBorderColor(sourceType),
                                                width: 1.4,
                                              ),
                                              borderRadius: BorderRadius.circular(4),
                                            ),
                                            child: _buildCopyableText(
                                              '元情報:$sourceKey',
                                              style: const TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.bold,
                                                color: Colors.black,
                                              ),
                                              maxLines: 1,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                  const SizedBox(height: 2),
                                  _buildCopyableText(
                                    item['content']?.toString() ?? '',
                                    style: const TextStyle(fontSize: 14, height: 1.3),
                                  ),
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
                              final item = Map<String, dynamic>.from(_orders[index] as Map);
                              final bool isCancelled = item['operation_type'] == 'DELETE';
                              final orderDateTimeDisplay = formatDateWithCreatedAtTime(
                                baseDateText: item['date']?.toString() ?? '',
                                createdAtRaw: item['created_at']?.toString(),
                              );
                              final timeTypeStr = item['due_time_type'];
                              final siteName = item['site'] ?? '未設定';
                              final seq = item['site_seq'];
                              final siteDisplay = (seq != null) ? '$siteName -$seq' : siteName;
                              final attachmentName = item['attachment_name']?.toString();
                              final hasAttachment = attachmentName != null && attachmentName.trim().isNotEmpty;
                              final int statusVal = item['status'] is int ? item['status'] : 1;
                              final bool isShipped = statusVal == 5;

                              final String leaseItemStr = item['lease_item']?.toString().trim() ?? '';
                              final bool hasLeaseItem = leaseItemStr.isNotEmpty;
                              final bool isUnsureSale = item['is_unsure_sale'] == true;
                              final bool showUnsureSale = hasLeaseItem || isUnsureSale;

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

                              final Widget rowContent = Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Expanded(
                                        flex: 4,
                                        child: _buildCopyableText(
                                          '受注日：$orderDateTimeDisplay',
                                          style: const TextStyle(fontSize: 13),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        flex: 6,
                                        child: _buildCopyableText(
                                          '現場名：$siteDisplay',
                                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                          textAlign: TextAlign.right,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 2),
                                  _buildCopyableText(
                                    '希望納期：${item['due'] ?? '未設定'}',
                                    style: const TextStyle(fontSize: 13),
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
                                            _buildCopyableText(
                                              '時刻',
                                              style: const TextStyle(fontSize: 11, color: Colors.black87),
                                              maxLines: 1,
                                            ),
                                            const SizedBox(height: 2),
                                            _buildCopyableText(
                                              _formatTime(item['due_time']),
                                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                                              maxLines: 1,
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Expanded(
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            _buildInlineCheckItem('最短希望：', item['fast'] == true),
                                            if (showUnsureSale) ...[
                                              const SizedBox(height: 4),
                                              _buildInlineCheckItem('ﾚﾝﾀﾙ悩み中:', isUnsureSale),
                                            ],
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Column(
                                        mainAxisSize: MainAxisSize.min,
                                        crossAxisAlignment: CrossAxisAlignment.end,
                                        children: [
                                          _buildStatusDisplayWidget(item['status']),
                                          if (!isCancelled) ...[
                                            const SizedBox(height: 6),
                                            _buildMessageActionBadge(
                                              () => _openMessageInputWithSource(
                                                sourceType: 'order',
                                                sourceRow: item,
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  _buildCopyableText(
                                    '品名：${item['item'] ?? ''}',
                                    style: const TextStyle(fontSize: 13),
                                  ),
                                  if (hasLeaseItem) ...[
                                    const SizedBox(height: 4),
                                    _buildCopyableText(
                                      'リース品名：$leaseItemStr',
                                      style: const TextStyle(fontSize: 13),
                                    ),
                                  ],
                                  const SizedBox(height: 4),
                                  Wrap(
                                    spacing: 16,
                                    children: [
                                      _buildInlineCheckItem('取りに行く：', item['pickup'] == true),
                                      _buildInlineCheckItem('配達：', item['delivery'] == 'あり'),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  _buildCopyableText(
                                    '場所：${item['place'] ?? ''}',
                                    style: const TextStyle(fontSize: 13),
                                  ),
                                  if (isShipped) ...[
                                    const SizedBox(height: 4),
                                    Row(
                                      children: [
                                        Expanded(
                                          child: _buildCopyableText(
                                            '運送会社：${carrier.isNotEmpty ? carrier : '未設定'}',
                                            style: const TextStyle(fontSize: 13),
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: _buildCopyableText(
                                            '追跡番号：${trackingNumber.isNotEmpty ? trackingNumber : '未設定'}',
                                            style: const TextStyle(fontSize: 13),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                  if (hasAttachment) ...[
                                    const SizedBox(height: 4),
                                    _buildCopyableText(
                                      '添付：$attachmentName',
                                      style: const TextStyle(fontSize: 13),
                                    ),
                                  ],
                                  _buildCardOpenButton(
                                    isCancelled: isCancelled,
                                    onTap: () => _checkAndNavigate(
                                      table: 'orders',
                                      id: item['id'],
                                      destinationPage: EditOrderPage(orderId: item['id'], isManager: true),
                                    ),
                                  ),
                                ],
                              );

                              return _wrapCancelledCard(
                                isCancelled: isCancelled,
                                child: rowContent,
                                onBadgeTap: () {
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => EditOrderPage(
                                        orderId: item['id'],
                                        isManager: true,
                                        isReadOnly: true,
                                      ),
                                    ),
                                  );
                                },
                              );
                            },
                          ),
                  ),
                  const SizedBox(height: 20),
                  const Text('最近の返却状況', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  Container(
                    height: 260,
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
                              final item = Map<String, dynamic>.from(_returns[index] as Map);
                              final bool isCancelled = item['operation_type'] == 'DELETE';
                              final contactDateTimeDisplay = formatDateWithCreatedAtTime(
                                baseDateText: item['contact_date']?.toString() ?? '',
                                createdAtRaw: item['created_at']?.toString(),
                              );
                              final returnTimeTypeStr = item['due_time_type'];
                              final returnTimeVal = item['specified_time'];
                              final siteName = item['site'] ?? '未設定';
                              final seq = item['site_seq'] ?? item['return_seq'];
                              final siteDisplay = (seq != null) ? '$siteName -$seq' : siteName;
                              final attachmentName = item['attachment_name']?.toString();
                              final hasAttachment = attachmentName != null && attachmentName.trim().isNotEmpty;

                              final Widget rowContent = Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Expanded(
                                        flex: 4,
                                        child: _buildCopyableText(
                                          '連絡日：$contactDateTimeDisplay',
                                          style: const TextStyle(fontSize: 13),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        flex: 6,
                                        child: _buildCopyableText(
                                          '現場名：$siteDisplay',
                                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                          textAlign: TextAlign.right,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 2),
                                  _buildCopyableText(
                                    '返却希望日：${item['end_date'] ?? '未設定'}',
                                    style: const TextStyle(fontSize: 13),
                                  ),
                                  const SizedBox(height: 8),
                                  SingleChildScrollView(
                                    scrollDirection: Axis.horizontal,
                                    child: Row(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        _buildVerticalCheckItem('午前', _hasTimeType(returnTimeTypeStr, '午前')),
                                        const SizedBox(width: 10),
                                        _buildVerticalCheckItem('午後', _hasTimeType(returnTimeTypeStr, '午後')),
                                        const SizedBox(width: 10),
                                        _buildVerticalCheckItem('時刻指定', _hasTimeType(returnTimeTypeStr, '時刻指定')),
                                        const SizedBox(width: 10),
                                        Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            _buildCopyableText(
                                              '時刻',
                                              style: const TextStyle(fontSize: 11, color: Colors.black87),
                                              maxLines: 1,
                                            ),
                                            const SizedBox(height: 2),
                                            _buildCopyableText(
                                              _formatTime(returnTimeVal),
                                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                                              maxLines: 1,
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      _buildInlineCheckItem('最短希望：', item['fast'] == true),
                                      Column(
                                        mainAxisSize: MainAxisSize.min,
                                        crossAxisAlignment: CrossAxisAlignment.end,
                                        children: [
                                          _buildStatusDisplayWidget(item['status']),
                                          if (!isCancelled) ...[
                                            const SizedBox(height: 6),
                                            _buildMessageActionBadge(
                                              () => _openMessageInputWithSource(
                                                sourceType: 'return',
                                                sourceRow: item,
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  _buildCopyableText(
                                    '品名：${item['item'] ?? ''}',
                                    style: const TextStyle(fontSize: 13),
                                  ),
                                  const SizedBox(height: 4),
                                  _buildCopyableText(
                                    '場所：${item['place'] ?? ''}',
                                    style: const TextStyle(fontSize: 13),
                                  ),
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
                                    _buildCopyableText(
                                      '添付：$attachmentName',
                                      style: const TextStyle(fontSize: 13),
                                    ),
                                  ],
                                  _buildCardOpenButton(
                                    isCancelled: isCancelled,
                                    onTap: () => _checkAndNavigate(
                                      table: 'returns',
                                      id: item['id'],
                                      destinationPage: EditReturnPage(returnData: item, isManager: true),
                                    ),
                                  ),
                                ],
                              );

                              return _wrapCancelledCard(
                                isCancelled: isCancelled,
                                child: rowContent,
                                onBadgeTap: () {
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => EditReturnPage(
                                        returnData: item,
                                        isManager: true,
                                        isReadOnly: true,
                                      ),
                                    ),
                                  );
                                },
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
                              final item = Map<String, dynamic>.from(_repairs[index] as Map);
                              final bool isCancelled = item['operation_type'] == 'DELETE';
                              final contactDateTimeDisplay = formatDateWithCreatedAtTime(
                                baseDateText: item['contact_date']?.toString() ?? '',
                                createdAtRaw: item['created_at']?.toString(),
                              );
                              final siteName = item['site'] ?? '未設定';
                              final seq = item['site_seq'];
                              final siteDisplay = (seq != null) ? '$siteName -$seq' : siteName;
                              final attachmentName = item['attachment_name']?.toString();
                              final hasAttachment = attachmentName != null && attachmentName.trim().isNotEmpty;

                              final Widget rowContent = Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Expanded(
                                        flex: 4,
                                        child: _buildCopyableText(
                                          '連絡日：$contactDateTimeDisplay',
                                          style: const TextStyle(fontSize: 13),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        flex: 6,
                                        child: _buildCopyableText(
                                          '現場名：$siteDisplay',
                                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                          textAlign: TextAlign.right,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 2),
                                  _buildCopyableText(
                                    '希望日：${item['preferred_date'] ?? '未設定'}',
                                    style: const TextStyle(fontSize: 13),
                                  ),
                                  const SizedBox(height: 4),
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      _buildInlineCheckItem('最短希望：', item['fast'] == true),
                                      Column(
                                        mainAxisSize: MainAxisSize.min,
                                        crossAxisAlignment: CrossAxisAlignment.end,
                                        children: [
                                          _buildStatusDisplayWidget(item['status']),
                                          if (!isCancelled) ...[
                                            const SizedBox(height: 6),
                                            _buildMessageActionBadge(
                                              () => _openMessageInputWithSource(
                                                sourceType: 'repair',
                                                sourceRow: item,
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  _buildCopyableText(
                                    '品名：${item['item'] ?? ''}',
                                    style: const TextStyle(fontSize: 13),
                                  ),
                                  const SizedBox(height: 4),
                                  _buildCopyableText(
                                    '場所：${item['place'] ?? ''}',
                                    style: const TextStyle(fontSize: 13),
                                  ),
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
                                    _buildCopyableText(
                                      '添付：$attachmentName',
                                      style: const TextStyle(fontSize: 13),
                                    ),
                                  ],
                                  _buildCardOpenButton(
                                    isCancelled: isCancelled,
                                    onTap: () => _checkAndNavigate(
                                      table: 'repairs',
                                      id: item['id'],
                                      destinationPage: EditRepairPage(repairData: item, isManager: true),
                                    ),
                                  ),
                                ],
                              );

                              return _wrapCancelledCard(
                                isCancelled: isCancelled,
                                child: rowContent,
                                onBadgeTap: () {
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => EditRepairPage(
                                        repairData: item,
                                        isManager: true,
                                        isReadOnly: true,
                                      ),
                                    ),
                                  );
                                },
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

class _WavyBadgePainter extends CustomPainter {
  final Color fillColor;
  final Color strokeColor;

  _WavyBadgePainter({
    required this.fillColor,
    required this.strokeColor,
  });

  Path _buildWavyPath(Size size) {
    const double inset = 2.5;
    final double left = inset;
    final double right = math.max(left + 1, size.width - inset);
    final double top = inset;
    final double bottom = math.max(top + 1, size.height - inset);
    const double amp = 1.6;
    const double step = 6.0;

    final path = Path();
    path.moveTo(left, top);

    double x = left;
    bool up = true;
    while (x < right - 0.5) {
      final double nextX = math.min(x + step, right);
      final double midX = (x + nextX) * 0.5;
      path.quadraticBezierTo(midX, up ? top - amp : top + amp, nextX, top);
      x = nextX;
      up = !up;
    }

    double y = top;
    while (y < bottom - 0.5) {
      final double nextY = math.min(y + step, bottom);
      final double midY = (y + nextY) * 0.5;
      path.quadraticBezierTo(up ? right + amp : right - amp, midY, right, nextY);
      y = nextY;
      up = !up;
    }

    x = right;
    while (x > left + 0.5) {
      final double nextX = math.max(x - step, left);
      final double midX = (x + nextX) * 0.5;
      path.quadraticBezierTo(midX, up ? bottom + amp : bottom - amp, nextX, bottom);
      x = nextX;
      up = !up;
    }

    y = bottom;
    while (y > top + 0.5) {
      final double nextY = math.max(y - step, top);
      final double midY = (y + nextY) * 0.5;
      path.quadraticBezierTo(up ? left - amp : left + amp, midY, left, nextY);
      y = nextY;
      up = !up;
    }

    path.close();
    return path;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final path = _buildWavyPath(size);
    final fillPaint = Paint()
      ..color = fillColor
      ..style = PaintingStyle.fill;
    final strokePaint = Paint()
      ..color = strokeColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeJoin = StrokeJoin.round;

    canvas.drawPath(path, fillPaint);
    canvas.drawPath(path, strokePaint);
  }

  @override
  bool shouldRepaint(covariant _WavyBadgePainter oldDelegate) {
    return oldDelegate.fillColor != fillColor || oldDelegate.strokeColor != strokeColor;
  }
}