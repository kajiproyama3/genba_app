import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'admin_page.dart';
import 'search_page.dart';
import 'admin_tasks_page.dart';
import 'edit_order_page.dart';
import 'edit_return_page.dart';
import 'utils/date_time_format.dart';

class AdminDashboardPage extends StatefulWidget {
  const AdminDashboardPage({super.key});

  @override
  State<AdminDashboardPage> createState() => _AdminDashboardPageState();
}

class _AdminDashboardPageState extends State<AdminDashboardPage> {
  final _supabase = Supabase.instance.client;

  String? _selectedSite;
  List<String> _siteList = [];

  List _orders = [];
  List _returns = [];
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
    _fetchSitesAndData();
  }

  Future<void> _fetchSitesAndData() async {
    if (!mounted) return;
    setState(() => _isLoading = true);
    try {
      final sitesRes = await _supabase
          .from('sites')
          .select('name')
          .eq('is_deleted', false)
          .order('id', ascending: true);

      if (!mounted) return;

      final List<String> fetchedSites = (sitesRes as List)
          .map((e) => e['name'].toString())
          .where((name) => name.isNotEmpty)
          .toList();

      setState(() {
        _siteList = fetchedSites;
        if (_siteList.isNotEmpty) {
          if (_selectedSite == null || !_siteList.contains(_selectedSite)) {
            _selectedSite = _siteList.first;
          }
        } else {
          _selectedSite = null;
        }
      });

      if (!mounted) return;

      if (_selectedSite != null) {
        await _fetchOrdersAndReturnsForSite(_selectedSite!);
      } else {
        if (mounted) setState(() => _isLoading = false);
      }
    } catch (e) {
      debugPrint('データ取得エラー: $e');
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _fetchOrdersAndReturnsForSite(String siteName) async {
    try {
      final orderRes = await _supabase
          .from('orders')
          .select()
          .eq('site', siteName)
          .order('created_at', ascending: false)
          .limit(50);

      if (!mounted) return;

      final returnRes = await _supabase
          .from('returns')
          .select()
          .eq('site', siteName)
          .order('created_at', ascending: false)
          .limit(50);

      if (!mounted) return;

      setState(() {
        _orders = orderRes as List;
        _returns = returnRes as List;
        _isLoading = false;
      });
    } catch (e) {
      debugPrint('現場データ取得エラー: $e');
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
                    if (_selectedSite != null) {
                      _fetchOrdersAndReturnsForSite(_selectedSite!);
                    }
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
        ).then((_) {
          if (_selectedSite != null) {
            _fetchOrdersAndReturnsForSite(_selectedSite!);
          }
        });
      }
    } catch (e) {
      debugPrint('データ確認エラー: $e');
    }
  }

  void _onSiteChanged(String? newValue) {
    if (newValue == null || newValue == _selectedSite) return;
    setState(() {
      _selectedSite = newValue;
      _isLoading = true;
    });
    _fetchOrdersAndReturnsForSite(newValue);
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

  Widget _buildStatusDisplayWidget(dynamic statusVal) {
    final int status = statusVal is int ? statusVal : 1;
    final bool isShipped = status == 5;
    final bool isApproved = status == 3;

    final Color backgroundColor = isShipped
        ? const Color(0xFFE1BEE7)
        : (isApproved ? Colors.yellow : Colors.white);
    final Color borderColor = isShipped
        ? Colors.purple.shade400
        : (isApproved ? Colors.amber.shade800 : Colors.grey.shade500);
    final String label = isShipped
        ? '発送完了'
        : (isApproved ? '手配完了' : '確認中');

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
          'キャンセル済',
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
          top: 32,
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
        backgroundColor: const Color(0xFF009856),
        centerTitle: true,
        iconTheme: const IconThemeData(color: Colors.white),
        title: const Text('管理画面', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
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
                      const Text('現場名：', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _siteList.isEmpty
                            ? const Text('現場データがありません')
                            : DropdownButton<String>(
                                isExpanded: true,
                                value: _siteList.contains(_selectedSite) ? _selectedSite : null,
                                items: _siteList.map((String site) {
                                  return DropdownMenuItem<String>(
                                    value: site,
                                    child: Text(site, style: const TextStyle(fontSize: 16)),
                                  );
                                }).toList(),
                                onChanged: _onSiteChanged,
                              ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.white,
                            foregroundColor: Colors.black,
                            side: const BorderSide(color: Colors.black),
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                          ),
                          onPressed: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => AdminPage(selectedSite: _selectedSite),
                              ),
                            );
                          },
                          child: const Text('受注・返却一覧', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 2,
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.grey[300],
                            foregroundColor: Colors.black,
                            side: const BorderSide(color: Colors.black),
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                          ),
                          onPressed: () {
                            Navigator.push(context, MaterialPageRoute(builder: (_) => const SearchPage()));
                          },
                          child: const Text('検索', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 3,
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF009856),
                            foregroundColor: Colors.white,
                            side: const BorderSide(color: Colors.black),
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                          ),
                          onPressed: () {
                            Navigator.push(context, MaterialPageRoute(builder: (_) => const AdminTasksPage())).then((_) => _fetchSitesAndData());
                          },
                          child: const Text('管理者業務', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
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
                        ? const Center(child: Text('該当する受注履歴はありません'))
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
                              final seq = item['site_seq'];
                              final seqDisplay = (seq != null) ? '$seq' : '--';
                              final saleItem = item['item']?.toString() ?? '';
                              final leaseItem = item['lease_item']?.toString().trim() ?? '';
                              final bool hasLeaseItem = leaseItem.isNotEmpty;
                              final bool isUnsureSale = item['is_unsure_sale'] == true;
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

                              final Widget rowContent = Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Expanded(
                                        child: _buildCopyableText(
                                          '受注日：$orderDateTimeDisplay',
                                          style: const TextStyle(fontSize: 13),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          _buildCopyableText(
                                            '連番：$seqDisplay',
                                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                            maxLines: 1,
                                          ),
                                          const SizedBox(width: 8),
                                          _buildStatusDisplayWidget(item['status']),
                                        ],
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
                                  Wrap(
                                    spacing: 16,
                                    runSpacing: 4,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    children: [
                                      _buildInlineCheckItem('最短希望：', item['fast'] == true),
                                      _buildInlineCheckItem('悩み中：', isUnsureSale),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  _buildCopyableText(
                                    '販売品名：$saleItem',
                                    style: const TextStyle(fontSize: 13),
                                  ),
                                  if (hasLeaseItem) ...[
                                    const SizedBox(height: 4),
                                    _buildCopyableText(
                                      'リース品名：$leaseItem',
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
                        ? const Center(child: Text('該当する返却履歴はありません'))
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
                              final seq = item['site_seq'] ?? item['return_seq'];
                              final seqDisplay = (seq != null) ? '$seq' : '--';
                              final attachmentName = item['attachment_name']?.toString();
                              final hasAttachment = attachmentName != null && attachmentName.trim().isNotEmpty;

                              final Widget rowContent = Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Expanded(
                                        child: _buildCopyableText(
                                          '連絡日：$contactDateTimeDisplay',
                                          style: const TextStyle(fontSize: 13),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          _buildCopyableText(
                                            '連番：$seqDisplay',
                                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                            maxLines: 1,
                                          ),
                                          const SizedBox(width: 8),
                                          _buildStatusDisplayWidget(item['status']),
                                        ],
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
                                  _buildInlineCheckItem('最短希望：', item['fast'] == true),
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
                ],
              ),
            ),
    );
  }
}