import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'edit_return_page.dart';
import 'message_input_page.dart';
import 'utils/date_time_format.dart';

class ReturnListPage extends StatefulWidget {
  final dynamic searchResults;
  final String? selectedSite;
  final bool isManager;

  const ReturnListPage({
    super.key,
    this.searchResults,
    this.selectedSite,
    this.isManager = true,
  });

  @override
  State<ReturnListPage> createState() => _ReturnListPageState();
}

class _ReturnListPageState extends State<ReturnListPage> {
  List<dynamic> returns = [];

  static const List<double> _grayscaleMatrix = <double>[
    0.2126, 0.7152, 0.0722, 0, 0,
    0.2126, 0.7152, 0.0722, 0, 0,
    0.2126, 0.7152, 0.0722, 0, 0,
    0,      0,      0,      1, 0,
  ];

  Future<void> loadReturns() async {
    final supabase = Supabase.instance.client;
    final sitesRes = await supabase
        .from('sites')
        .select('name, is_deleted');
    final sitesData = sitesRes as List<dynamic>;
    final deletedSiteNames = sitesData
        .where((e) => e['is_deleted'] == true)
        .map((e) => e['name'].toString())
        .toSet();

    final data = await supabase
        .from('returns')
        .select()
        .order('created_at', ascending: false);

    final dataList = data as List<dynamic>;
    final filtered = dataList.where((r) {
      final mapR = r as Map<String, dynamic>;
      final siteName = mapR['site']?.toString();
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
    final sitesData = sitesRes as List<dynamic>;
    final deletedSiteNames = sitesData
        .where((e) => e['is_deleted'] == true)
        .map((e) => e['name'].toString())
        .toSet();

    final resultsList = results as List<dynamic>;
    final filtered = resultsList.where((r) {
      final mapR = r as Map<String, dynamic>;
      final siteName = mapR['site']?.toString();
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

  int? _parseInt(dynamic val) {
    if (val == null) return null;
    if (val is int) return val;
    return int.tryParse(val.toString());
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

  dynamic _extractReturnTimeType(Map<String, dynamic> item) {
    for (final key in [
      'due_time_type',
      'end_time_type',
      'return_time_type',
      'time_type',
    ]) {
      final val = item[key];
      if (val != null && val.toString().trim().isNotEmpty) {
        return val;
      }
    }
    return null;
  }

  dynamic _extractReturnTime(Map<String, dynamic> item) {
    for (final key in [
      'specified_time',
      'due_time',
      'end_time',
      'return_time',
      'time',
    ]) {
      final val = item[key];
      if (val != null && val.toString().trim().isNotEmpty) {
        return val;
      }
    }
    return null;
  }

  String _formatTime(dynamic timeValue) {
    if (timeValue == null) return '--:--';
    final str = timeValue.toString().trim();
    if (str.isEmpty || str.toLowerCase() == 'null') return '--:--';
    final match = RegExp(r'(\d{1,2}:\d{2})').firstMatch(str);
    if (match != null) {
      final parts = match.group(1)!.split(':');
      final hh = parts[0].padLeft(2, '0');
      final mm = parts[1];
      return '$hh:$mm';
    }
    if (str.length >= 5) {
      return str.substring(0, 5);
    }
    return str;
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

  // 一覧表のステータス表示（「確認中」 ⇄ 黄色背景の「手配完了」）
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

  Widget _buildCancelledBadge(Map<String, dynamic> r) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: () async {
          await Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => EditReturnPage(
                returnData: r,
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
              padding: const EdgeInsets.only(
                left: 12.0,
                top: 12.0,
                right: 12.0,
                bottom: 12.0,
              ),
              itemCount: returns.length,
              itemBuilder: (context, index) {
                final r = Map<String, dynamic>.from(returns[index] as Map);
                final bool isCancelled = r['operation_type'] == 'DELETE';
                final contactDate = r['contact_date']?.toString() ?? '';
                final createdAtRaw = r['created_at']?.toString();
                final contactDateTimeDisplay = formatDateWithCreatedAtTime(
                  baseDateText: contactDate,
                  createdAtRaw: createdAtRaw,
                );
                final endDateStr = (r['end_date'] == null || r['end_date'].toString().trim().isEmpty)
                    ? '未設定'
                    : r['end_date'].toString();
                final returnTimeTypeStr = _extractReturnTimeType(r);
                final returnTimeVal = _extractReturnTime(r);
                final siteName = r['site']?.toString() ?? '未設定';
                final int? seq = _parseInt(r['site_seq'] ?? r['return_seq']);
                final siteDisplay = (seq != null) ? '$siteName -$seq' : siteName;

                final attachmentName = r['attachment_name']?.toString();
                final hasAttachment = attachmentName != null && attachmentName.trim().isNotEmpty;

                final Widget leftColumnContent = Padding(
                  padding: const EdgeInsets.only(right: 8.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildLabeledValueRow('連絡日', contactDateTimeDisplay),
                      _buildLabeledValueRow('返却希望日', endDateStr),
                      const SizedBox(height: 6),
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
                                  style: const TextStyle(fontSize: 12, color: Colors.black87),
                                  maxLines: 1,
                                ),
                                const SizedBox(height: 2),
                                _buildCopyableText(
                                  _formatTime(returnTimeVal),
                                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                                  maxLines: 1,
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      _buildInlineCheckItem('最短希望：', r['fast'] == true),
                      const SizedBox(height: 4),
                      _buildCopyableText(
                        '品名：${r['item'] ?? ''}',
                        style: const TextStyle(fontSize: 13),
                      ),
                      const SizedBox(height: 4),
                      _buildCopyableText(
                        '場所：${r['place'] ?? ''}',
                        style: const TextStyle(fontSize: 13),
                      ),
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
                              _buildCancelledBadge(r),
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
                                    final updated = await Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (_) => EditReturnPage(
                                          returnData: r,
                                          isManager: widget.isManager,
                                        ),
                                      ),
                                    );

                                    if (updated == true) {
                                      loadReturns();
                                    }
                                  },
                                  child: const Text("編集", style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                                ),
                              ),
                            ],
                            const SizedBox(height: 6),
                            _buildStatusDisplayWidget(r['status']),
                            if (!isCancelled) ...[
                              const SizedBox(height: 6),
                              _buildWaveMessageBadge(
                                onTap: () async {
                                  final int? returnId = _parseInt(r['id']);
                                  if (returnId == null) return;

                                  await Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => MessageInputPage(
                                        initialSiteName: siteName == '未設定' ? null : siteName,
                                        sourceType: 'return',
                                        sourceId: returnId,
                                        sourceSeq: seq,
                                        sourceData: r,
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