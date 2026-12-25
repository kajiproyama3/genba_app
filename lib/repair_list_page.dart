import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'edit_repair_page.dart';
import 'message_input_page.dart';
import 'utils/date_time_format.dart';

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

  static const List<double> _grayscaleMatrix = <double>[
    0.2126, 0.7152, 0.0722, 0, 0,
    0.2126, 0.7152, 0.0722, 0, 0,
    0.2126, 0.7152, 0.0722, 0, 0,
    0,      0,      0,      1, 0,
  ];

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
        .order('created_at', ascending: false);

    final filtered = (data as List).map((e) => Map<String, dynamic>.from(e)).where((r) {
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
        _buildCopyableText(
          label,
          style: const TextStyle(fontSize: 13),
          maxLines: 1,
        ),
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
              builder: (_) => EditRepairPage(
                repairData: r,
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
              padding: const EdgeInsets.only(
                left: 12.0,
                top: 12.0,
                right: 12.0,
                bottom: 12.0,
              ),
              itemCount: repairs.length,
              itemBuilder: (context, index) {
                final r = repairs[index] as Map<String, dynamic>;
                final bool isCancelled = r['operation_type'] == 'DELETE';
                final contactDate = r['contact_date']?.toString() ?? '';
                final createdAtRaw = r['created_at']?.toString();
                final contactDateTimeDisplay = formatDateWithCreatedAtTime(
                  baseDateText: contactDate,
                  createdAtRaw: createdAtRaw,
                );
                final prefDateStr = (r['preferred_date'] == null || r['preferred_date'].toString().trim().isEmpty)
                    ? '未設定'
                    : r['preferred_date'].toString();
                final siteName = r['site']?.toString() ?? '未設定';
                final int? seq = _parseInt(r['site_seq']);
                final siteDisplay = (seq != null) ? '$siteName -$seq' : siteName;
                final attachmentName = r['attachment_name']?.toString();
                final hasAttachment = attachmentName != null && attachmentName.trim().isNotEmpty;

                final Widget leftColumnContent = Padding(
                  padding: const EdgeInsets.only(right: 8.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildCopyableText(
                        '連絡日：$contactDateTimeDisplay',
                        style: const TextStyle(fontSize: 13, height: 1.35),
                      ),
                      const SizedBox(height: 2),
                      _buildCopyableText(
                        '希望日：$prefDateStr',
                        style: const TextStyle(fontSize: 13, height: 1.35),
                      ),
                      const SizedBox(height: 4),
                      _buildInlineCheckItem('最短希望：', r['fast'] == true),
                      const SizedBox(height: 4),
                      _buildCopyableText('品名：${r['item'] ?? ''}', style: const TextStyle(fontSize: 13)),
                      const SizedBox(height: 4),
                      _buildCopyableText('場所：${r['place'] ?? ''}', style: const TextStyle(fontSize: 13)),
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
                        _buildCopyableText('添付：$attachmentName', style: const TextStyle(fontSize: 13)),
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
                            ],
                            const SizedBox(height: 6),
                            _buildStatusDisplayWidget(r['status']),
                            if (!isCancelled) ...[
                              const SizedBox(height: 6),
                              _buildWaveMessageBadge(
                                onTap: () async {
                                  final int? repairId = _parseInt(r['id']);
                                  if (repairId == null) return;

                                  await Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => MessageInputPage(
                                        initialSiteName: siteName == '未設定' ? null : siteName,
                                        sourceType: 'repair',
                                        sourceId: repairId,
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