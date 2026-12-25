import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'edit_order_page.dart';
import 'message_input_page.dart';
import 'utils/date_time_format.dart';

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

  static const List<double> _grayscaleMatrix = <double>[
    0.2126, 0.7152, 0.0722, 0, 0,
    0.2126, 0.7152, 0.0722, 0, 0,
    0.2126, 0.7152, 0.0722, 0, 0,
    0,      0,      0,      1, 0,
  ];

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

    // キャンセル（operation_type == 'DELETE'）もグレースケール表示するため除外せず取得
    final data = await supabase
        .from('orders')
        .select()
        .order('created_at', ascending: false);

    final dataList = data as List<dynamic>;
    final filtered = dataList.where((o) {
      final mapO = o as Map<String, dynamic>;
      final siteName = mapO['site']?.toString();
      if (siteName != null && deletedSiteNames.contains(siteName)) {
        return false;
      }
      if (widget.selectedSite != null && widget.selectedSite!.isNotEmpty) {
        return siteName == widget.selectedSite;
      }
      return true;
    }).toList();

    if (mounted) {
      setState(() {
        orders = filtered;
      });
    }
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

    final filtered = results.where((o) {
      final mapO = o as Map<String, dynamic>;
      final siteName = mapO['site']?.toString();
      if (siteName != null && deletedSiteNames.contains(siteName)) {
        return false;
      }
      if (widget.selectedSite != null && widget.selectedSite!.isNotEmpty) {
        return siteName == widget.selectedSite;
      }
      return true;
    }).toList();

    if (mounted) {
      setState(() {
        orders = filtered;
      });
    }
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

  int? _parseInt(dynamic val) {
    if (val == null) return null;
    if (val is int) return val;
    return int.tryParse(val.toString());
  }

  Widget _maybeGrayscale({
    required bool apply,
    required Widget child,
  }) {
    if (!apply) return child;
    return ColorFiltered(
      colorFilter: const ColorFilter.matrix(_grayscaleMatrix),
      child: child,
    );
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

  Widget _buildLabeledValueRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: _buildCopyableText(
        '$label：$value',
        style: const TextStyle(
          fontSize: 13,
          color: Colors.black87,
          height: 1.35,
        ),
      ),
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
        _buildCopyableText(
          label,
          style: const TextStyle(fontSize: 12, color: Colors.black87),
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

  Widget _buildWaveMessageBadge({required VoidCallback onTap}) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: CustomPaint(
          painter: _WaveRibbonPainter(
            fillColor: const Color(0xFFFFF1AB),
            borderColor: const Color(0xFFFFD505),
          ),
          child: const Padding(
            padding: EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            child: Text(
              'メッセージ',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.bold,
                color: Colors.black,
              ),
              softWrap: false,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCancelledBadge(Map<String, dynamic> o) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: () async {
          final int? orderId = _parseInt(o['id']);
          if (orderId == null) return;

          await Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => EditOrderPage(
                orderId: orderId,
                isManager: widget.isManager,
                isReadOnly: true,
              ),
            ),
          );
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: const Color(0xFFF8D2D7),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: const Color(0xFFDD213A), width: 1.5),
          ),
          child: const Text(
            'キャンセル済',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.bold,
              color: Color(0xFFDD213A),
            ),
            softWrap: false,
          ),
        ),
      ),
    );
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
              padding: const EdgeInsets.only(
                left: 12.0,
                top: 12.0,
                right: 12.0,
                bottom: 12.0,
              ),
              itemCount: orders.length,
              itemBuilder: (context, index) {
                final o = Map<String, dynamic>.from(orders[index] as Map);
                final bool isCancelled = o['operation_type'] == 'DELETE';
                final orderDate = o['date']?.toString() ?? '';
                final createdAtRaw = o['created_at']?.toString();
                final dateTimeDisplay = formatDateWithCreatedAtTime(
                  baseDateText: orderDate,
                  createdAtRaw: createdAtRaw,
                );
                final dueStr = (o['due'] == null || o['due'].toString().trim().isEmpty)
                    ? '未設定'
                    : o['due'].toString();
                final timeTypeStr = o['due_time_type'];

                final siteName = o['site']?.toString() ?? '未設定';
                final int? seq = _parseInt(o['site_seq']);
                final siteDisplay = (seq != null) ? '$siteName -$seq' : siteName;

                final saleItem = o['item']?.toString() ?? '';
                final leaseItem = o['lease_item']?.toString().trim() ?? '';
                final bool hasLeaseItem = leaseItem.isNotEmpty;
                final bool isUnsureSale = o['is_unsure_sale'] == true;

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

                final Widget leftColumnContent = Padding(
                  padding: const EdgeInsets.only(right: 8.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildLabeledValueRow(dateLabel, dateTimeDisplay),
                      _buildLabeledValueRow('希望納期', dueStr),
                      const SizedBox(height: 6),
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
                                  style: const TextStyle(fontSize: 12, color: Colors.black87),
                                  maxLines: 1,
                                ),
                                const SizedBox(height: 2),
                                _buildCopyableText(
                                  _formatTime(o['due_time']),
                                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                                  maxLines: 1,
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 12,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          _buildInlineCheckItem('最短希望：', o['fast'] == true),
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
                        spacing: 12,
                        runSpacing: 4,
                        children: [
                          _buildInlineCheckItem('取りに行く：', o['pickup'] == true),
                          _buildInlineCheckItem('配達：', o['delivery'] == 'あり'),
                        ],
                      ),
                      const SizedBox(height: 4),
                      _buildCopyableText(
                        '場所：${o['place'] ?? ''}',
                        style: const TextStyle(fontSize: 13),
                      ),
                      if (isShipped) ...[
                        const SizedBox(height: 4),
                        _buildCopyableText(
                          '運送会社：${carrier.isNotEmpty ? carrier : '未設定'}',
                          style: const TextStyle(fontSize: 13),
                        ),
                        const SizedBox(height: 2),
                        _buildCopyableText(
                          '追跡番号：${trackingNumber.isNotEmpty ? trackingNumber : '未設定'}',
                          style: const TextStyle(fontSize: 13),
                        ),
                      ],
                      if (hasAttachment) ...[
                        const SizedBox(height: 4),
                        _buildCopyableText(
                          '添付：$attachmentName',
                          style: const TextStyle(fontSize: 13),
                        ),
                      ],
                    ],
                  ),
                );

                final Widget cardBody = Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: isCancelled ? const Color(0xFFD6D6D6) : Colors.white,
                    border: Border.all(
                      color: isCancelled ? const Color(0xFFA0A0A0) : Colors.grey,
                    ),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: _maybeGrayscale(
                          apply: isCancelled,
                          child: leftColumnContent,
                        ),
                      ),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 112),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            _maybeGrayscale(
                              apply: isCancelled,
                              child: _buildCopyableText(
                                siteDisplay,
                                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                                textAlign: TextAlign.right,
                              ),
                            ),
                            if (isCancelled) ...[
                              const SizedBox(height: 6),
                              _buildCancelledBadge(o),
                            ] else ...[
                              const SizedBox(height: 6),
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
                                    final int? orderId = _parseInt(o['id']);
                                    if (orderId == null) return;

                                    final updated = await Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (_) => EditOrderPage(
                                          orderId: orderId,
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
                            ],
                            const SizedBox(height: 6),
                            _buildStatusDisplayWidget(o['status']),
                            if (!isCancelled) ...[
                              const SizedBox(height: 6),
                              _buildWaveMessageBadge(
                                onTap: () async {
                                  final int? orderId = _parseInt(o['id']);
                                  if (orderId == null) return;

                                  await Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => MessageInputPage(
                                        initialSiteName: siteName == '未設定' ? null : siteName,
                                        sourceType: 'order',
                                        sourceId: orderId,
                                        sourceSeq: seq,
                                        sourceData: o,
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                );

                return Column(
                  children: [
                    cardBody,
                    const SizedBox(height: 12),
                  ],
                );
              },
            ),
    );
  }
}

class _WaveRibbonPainter extends CustomPainter {
  final Color fillColor;
  final Color borderColor;

  const _WaveRibbonPainter({
    required this.fillColor,
    required this.borderColor,
  });

  Path _createRibbonPath(Size size) {
    final w = size.width;
    final h = size.height;
    final amp = h * 0.12;
    final path = Path();

    path.moveTo(2, amp);
    path.cubicTo(w * 0.25, 0, w * 0.30, amp * 2, w * 0.50, amp);
    path.cubicTo(w * 0.70, 0, w * 0.75, amp * 2, w - 2, amp);

    path.lineTo(w - 2, h - amp);
    path.cubicTo(w * 0.75, h - amp * 2, w * 0.70, h, w * 0.50, h - amp);
    path.cubicTo(w * 0.30, h - amp * 2, w * 0.25, h, 2, h - amp);

    path.close();
    return path;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final path = _createRibbonPath(size);
    final fillPaint = Paint()
      ..color = fillColor
      ..style = PaintingStyle.fill;
    final borderPaint = Paint()
      ..color = borderColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;

    canvas.drawPath(path, fillPaint);
    canvas.drawPath(path, borderPaint);
  }

  @override
  bool shouldRepaint(covariant _WaveRibbonPainter oldDelegate) {
    return fillColor != oldDelegate.fillColor || borderColor != oldDelegate.borderColor;
  }
}