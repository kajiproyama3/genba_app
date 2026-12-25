import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'order_list_page.dart';
import 'return_list_page.dart';
import 'repair_list_page.dart';

class SearchPage extends StatefulWidget {
  const SearchPage({super.key});

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final supabase = Supabase.instance.client;

  List<String> _siteList = ['全現場'];
  bool _isLoadingSites = true;

  // --- 受注の検索条件 ---
  String _orderSite = '全現場';
  DateTime? _orderDateFrom;
  DateTime? _orderDateTo;
  DateTime? _orderDueDateFrom;
  DateTime? _orderDueDateTo;
  bool _orderAsap = false;
  bool _orderRentalUnsure = false;
  int _orderLikeFilterMode = 0; // 0: 全て, 1: 確認中, 2: 手配完了, 3: 発送完了, 4: キャンセル済
  final TextEditingController _orderItemController = TextEditingController();

  // --- 返却の検索条件 ---
  String _returnSite = '全現場';
  DateTime? _returnDateFrom;
  DateTime? _returnDateTo;
  DateTime? _returnEndDateFrom;
  DateTime? _returnEndDateTo;
  bool _returnAsap = false;
  int _returnLikeFilterMode = 0; // 0: 全て, 1: 確認中, 2: 手配完了, 3: キャンセル済
  final TextEditingController _returnItemController = TextEditingController();

  // --- 故障／交換の検索条件 ---
  String _repairSite = '全現場';
  DateTime? _repairContactDateFrom;
  DateTime? _repairContactDateTo;
  DateTime? _repairPreferredDateFrom;
  DateTime? _repairPreferredDateTo;
  bool _repairAsap = false;
  int _repairLikeFilterMode = 0; // 0: 全て, 1: 確認中, 2: 手配完了, 3: キャンセル済
  final TextEditingController _repairItemController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _resetFields();
    _fetchSites();
  }

  @override
  void dispose() {
    _orderItemController.dispose();
    _returnItemController.dispose();
    _repairItemController.dispose();
    super.dispose();
  }

  void _resetFields() {
    setState(() {
      _orderSite = '全現場';
      _orderDateFrom = null;
      _orderDateTo = null;
      _orderDueDateFrom = null;
      _orderDueDateTo = null;
      _orderAsap = false;
      _orderRentalUnsure = false;
      _orderLikeFilterMode = 0;
      _orderItemController.clear();

      _returnSite = '全現場';
      _returnDateFrom = null;
      _returnDateTo = null;
      _returnEndDateFrom = null;
      _returnEndDateTo = null;
      _returnAsap = false;
      _returnLikeFilterMode = 0;
      _returnItemController.clear();

      _repairSite = '全現場';
      _repairContactDateFrom = null;
      _repairContactDateTo = null;
      _repairPreferredDateFrom = null;
      _repairPreferredDateTo = null;
      _repairAsap = false;
      _repairLikeFilterMode = 0;
      _repairItemController.clear();
    });
  }

  Future<void> _fetchSites() async {
    try {
      final res = await supabase
          .from('sites')
          .select('name')
          .eq('is_deleted', false)
          .order('id', ascending: true);

      final List<String> fetchedSites = (res as List)
          .map((e) => e['name'].toString())
          .where((name) => name.isNotEmpty)
          .toList();

      if (mounted) {
        setState(() {
          _siteList = ['全現場', ...fetchedSites];
          _isLoadingSites = false;
        });
      }
    } catch (e) {
      debugPrint('現場データ取得エラー: $e');
      if (mounted) {
        setState(() => _isLoadingSites = false);
      }
    }
  }

  Future<DateTimeRange?> _selectDateRange(
    BuildContext context,
    DateTime? fromDate,
    DateTime? toDate,
  ) async {
    final DateTime now = DateTime.now();
    final DateTime start = fromDate ?? toDate ?? now;
    DateTime end = toDate ?? fromDate ?? now;
    if (end.isBefore(start)) {
      end = start;
    }

    return showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(2030),
      initialDateRange: DateTimeRange(start: start, end: end),
      locale: const Locale('ja', 'JP'),
    );
  }

  dynamic _applyDateFilter(dynamic query, String columnName, DateTime? from, DateTime? to) {
    final dateFormat = DateFormat('yyyy-MM-dd');

    if (from != null && to != null) {
      final fromStr = dateFormat.format(from);
      final toStr = dateFormat.format(to);
      return query.gte(columnName, fromStr).lte(columnName, toStr);
    } else if (from != null && to == null) {
      final fromStr = dateFormat.format(from);
      return query.eq(columnName, fromStr);
    } else if (from == null && to != null) {
      final toStr = dateFormat.format(to);
      return query.eq(columnName, toStr);
    }
    return query;
  }

  dynamic _applyItemOrFilter(
    dynamic query,
    String inputText, {
    bool includeLeaseItem = false,
  }) {
    final trimmed = inputText.trim();
    if (trimmed.isEmpty) return query;

    final keywords = trimmed.split(RegExp(r'\s+')).where((k) => k.isNotEmpty).toList();
    if (keywords.isEmpty) return query;

    final orConditions = keywords.expand((word) {
      if (includeLeaseItem) {
        return ['item.ilike.%$word%', 'lease_item.ilike.%$word%'];
      }
      return ['item.ilike.%$word%'];
    }).join(',');
    return query.or(orConditions);
  }

  // --- 受注データの検索実行 ---
  Future<void> _searchOrders() async {
    dynamic query = supabase.from('orders').select();

    if (_orderSite != '全現場') {
      query = query.eq('site', _orderSite);
    }

    query = _applyDateFilter(query, 'date', _orderDateFrom, _orderDateTo);
    query = _applyDateFilter(query, 'due', _orderDueDateFrom, _orderDueDateTo);

    if (_orderAsap) {
      query = query.eq('fast', true);
    }

    if (_orderRentalUnsure) {
      query = query.eq('is_unsure_sale', true);
    }

    // 0: 全て, 1: 確認中, 2: 手配完了 (status=3), 3: 発送完了 (status=5), 4: キャンセル済
    if (_orderLikeFilterMode == 1) {
      query = query.neq('status', 3).neq('status', 5);
    } else if (_orderLikeFilterMode == 2) {
      query = query.eq('status', 3);
    } else if (_orderLikeFilterMode == 3) {
      query = query.eq('status', 5);
    } else if (_orderLikeFilterMode == 4) {
      query = query.eq('operation_type', 'DELETE');
    }

    query = _applyItemOrFilter(
      query,
      _orderItemController.text,
      includeLeaseItem: true,
    );

    final response = await query.order('created_at', ascending: false);

    if (!mounted) return;

    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => OrderListPage(
          searchResults: response,
          isManager: true,
        ),
      ),
    );

    _resetFields();
  }

  // --- 返却データの検索実行 ---
  Future<void> _searchReturns() async {
    dynamic query = supabase.from('returns').select();

    if (_returnSite != '全現場') {
      query = query.eq('site', _returnSite);
    }

    query = _applyDateFilter(query, 'contact_date', _returnDateFrom, _returnDateTo);
    query = _applyDateFilter(query, 'end_date', _returnEndDateFrom, _returnEndDateTo);

    if (_returnAsap) {
      query = query.eq('fast', true);
    }

    // 0: 全て, 1: 確認中, 2: 手配完了 (status=3), 3: キャンセル済
    if (_returnLikeFilterMode == 1) {
      query = query.neq('status', 3);
    } else if (_returnLikeFilterMode == 2) {
      query = query.eq('status', 3);
    } else if (_returnLikeFilterMode == 3) {
      query = query.eq('operation_type', 'DELETE');
    }

    query = _applyItemOrFilter(query, _returnItemController.text);

    final response = await query.order('created_at', ascending: false);

    if (!mounted) return;

    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => ReturnListPage(searchResults: response),
      ),
    );

    _resetFields();
  }

  // --- 故障／交換データの検索実行 ---
  Future<void> _searchRepairs() async {
    dynamic query = supabase.from('repairs').select();

    if (_repairSite != '全現場') {
      query = query.eq('site', _repairSite);
    }

    query = _applyDateFilter(query, 'contact_date', _repairContactDateFrom, _repairContactDateTo);
    query = _applyDateFilter(query, 'preferred_date', _repairPreferredDateFrom, _repairPreferredDateTo);

    if (_repairAsap) {
      query = query.eq('fast', true);
    }

    // 0: 全て, 1: 確認中, 2: 手配完了 (status=3), 3: キャンセル済
    if (_repairLikeFilterMode == 1) {
      query = query.neq('status', 3);
    } else if (_repairLikeFilterMode == 2) {
      query = query.eq('status', 3);
    } else if (_repairLikeFilterMode == 3) {
      query = query.eq('operation_type', 'DELETE');
    }

    query = _applyItemOrFilter(query, _repairItemController.text);

    final response = await query.order('created_at', ascending: false);

    if (!mounted) return;

    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => RepairListPage(
          searchResults: response,
          isManager: true,
        ),
      ),
    );

    _resetFields();
  }

  Widget _buildSectionHeader({
    required String title,
    required Color labelBgColor,
    required Color buttonBgColor,
    required VoidCallback onPressed,
  }) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: labelBgColor,
              borderRadius: BorderRadius.circular(4),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                title,
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                softWrap: false,
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        ElevatedButton(
          onPressed: onPressed,
          style: ElevatedButton.styleFrom(
            backgroundColor: buttonBgColor,
            foregroundColor: Colors.black,
            shape: const StadiumBorder(),
            elevation: 1,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          ),
          child: const Text(
            '検索開始',
            style: TextStyle(fontWeight: FontWeight.bold),
            softWrap: false,
          ),
        ),
      ],
    );
  }

  // ★ 受注用 状態切替ボタン（全て → 確認中 → 手配完了 → 発送完了 → キャンセル済）
  Widget _buildOrderLikeFilterButton(int currentMode, VoidCallback onTap, Color borderColor) {
    final labels = [
      '状態: 全て',
      '状態: 確認中',
      '状態: 手配完了',
      '状態: 発送完了',
      'キャンセル済',
    ];
    final colors = [
      Colors.white,
      Colors.grey.shade200,
      Colors.amber.shade100,
      const Color(0xFFE1BEE7),
      const Color(0xFFF8D2D7),
    ];
    final textColors = [
      Colors.black87,
      Colors.black87,
      Colors.black87,
      Colors.black87,
      const Color(0xFFDD213A),
    ];

    return InkWell(
      onTap: onTap,
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: colors[currentMode],
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: currentMode == 4 ? const Color(0xFFDD213A) : borderColor,
            width: 1.5,
          ),
        ),
        alignment: Alignment.center,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            labels[currentMode],
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: textColors[currentMode],
            ),
          ),
        ),
      ),
    );
  }

  // ★ 返却・故障／交換用 状態切替ボタン（全て → 確認中 → 手配完了 → キャンセル済）
  Widget _buildLikeFilterButton(int currentMode, VoidCallback onTap, Color borderColor) {
    final labels = [
      '状態: 全て',
      '状態: 確認中',
      '状態: 手配完了',
      'キャンセル済',
    ];
    final colors = [
      Colors.white,
      Colors.grey.shade200,
      Colors.amber.shade100,
      const Color(0xFFF8D2D7),
    ];
    final textColors = [
      Colors.black87,
      Colors.black87,
      Colors.black87,
      const Color(0xFFDD213A),
    ];

    return InkWell(
      onTap: onTap,
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: colors[currentMode],
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: currentMode == 3 ? const Color(0xFFDD213A) : borderColor,
            width: 1.5,
          ),
        ),
        alignment: Alignment.center,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            labels[currentMode],
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: textColors[currentMode],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildRentalUnsureButton() {
    return InkWell(
      onTap: () => setState(() => _orderRentalUnsure = !_orderRentalUnsure),
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: _orderRentalUnsure ? const Color(0xFF1565C0) : Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: _orderRentalUnsure ? const Color(0xFF0D47A1) : Colors.lightBlue.shade400,
            width: 1.5,
          ),
        ),
        alignment: Alignment.center,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            'レンタル悩み中',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: _orderRentalUnsure ? Colors.white : Colors.black87,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDateRangeSelector({
    required String labelText,
    required DateTime? fromDate,
    required DateTime? toDate,
    required void Function(DateTime? newFrom, DateTime? newTo) onRangeChanged,
    required Color labelColor,
  }) {
    final dateFormat = DateFormat('yyyy/MM/dd');

    Future<void> openRangePicker() async {
      final picked = await _selectDateRange(context, fromDate, toDate);
      if (picked != null) {
        onRangeChanged(picked.start, picked.end);
      }
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4.0),
      child: Row(
        children: [
          SizedBox(
            width: 105,
            child: Text(
              labelText,
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: labelColor),
            ),
          ),
          Expanded(
            child: Row(
              children: [
                Expanded(
                  child: InkWell(
                    onTap: openRangePicker,
                    child: Container(
                      height: 36,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: Colors.black87, width: 1.5),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Expanded(
                            child: Text(
                              fromDate == null ? 'FROM' : dateFormat.format(fromDate),
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: fromDate == null ? FontWeight.bold : FontWeight.normal,
                                color: fromDate == null ? Colors.black87 : Colors.black,
                              ),
                              textAlign: TextAlign.center,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (fromDate != null)
                            GestureDetector(
                              onTap: () => onRangeChanged(null, toDate),
                              child: const Icon(Icons.clear, size: 16, color: Colors.grey),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 6.0),
                  child: Text('～', style: TextStyle(fontWeight: FontWeight.bold)),
                ),
                Expanded(
                  child: InkWell(
                    onTap: openRangePicker,
                    child: Container(
                      height: 36,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: Colors.black87, width: 1.5),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Expanded(
                            child: Text(
                              toDate == null ? 'TO' : dateFormat.format(toDate),
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: toDate == null ? FontWeight.bold : FontWeight.normal,
                                color: toDate == null ? Colors.black87 : Colors.black,
                              ),
                              textAlign: TextAlign.center,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (toDate != null)
                            GestureDetector(
                              onTap: () => onRangeChanged(fromDate, null),
                              child: const Icon(Icons.clear, size: 16, color: Colors.grey),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFFFFDE7),
      appBar: AppBar(
        title: const Text('管理者検索画面', style: TextStyle(fontWeight: FontWeight.bold)),
        centerTitle: true,
        backgroundColor: const Color(0xFF009856),
        foregroundColor: Colors.white,
        elevation: 0,
      ),
      body: _isLoadingSites
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(16.0),
              child: Column(
                children: [
                  // --- 受注データ セクション ---
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFE1F5FE),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.lightBlue.shade200),
                    ),
                    child: Column(
                      children: [
                        _buildSectionHeader(
                          title: '受注データ',
                          labelBgColor: const Color(0xFFB3E5FC),
                          buttonBgColor: const Color(0xFF81D4FA),
                          onPressed: _searchOrders,
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            const Text('現場名：', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                            const SizedBox(width: 8),
                            Expanded(
                              child: DropdownButton<String>(
                                value: _siteList.contains(_orderSite) ? _orderSite : '全現場',
                                isExpanded: true,
                                items: _siteList.map((site) {
                                  return DropdownMenuItem(value: site, child: Text(site));
                                }).toList(),
                                onChanged: (val) {
                                  if (val != null) setState(() => _orderSite = val);
                                },
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        _buildDateRangeSelector(
                          labelText: '受注日を指定',
                          fromDate: _orderDateFrom,
                          toDate: _orderDateTo,
                          onRangeChanged: (from, to) => setState(() {
                            _orderDateFrom = from;
                            _orderDateTo = to;
                          }),
                          labelColor: const Color(0xFF3F51B5),
                        ),
                        _buildDateRangeSelector(
                          labelText: '希望納期を指定',
                          fromDate: _orderDueDateFrom,
                          toDate: _orderDueDateTo,
                          onRangeChanged: (from, to) => setState(() {
                            _orderDueDateFrom = from;
                            _orderDueDateTo = to;
                          }),
                          labelColor: const Color(0xFF3F51B5),
                        ),
                        const SizedBox(height: 8),
                        // ★ 最短希望・レンタル悩み中・状態ボタンを1行で横並びに配置
                        Row(
                          children: [
                            Expanded(
                              flex: 3,
                              child: SizedBox(
                                height: 36,
                                child: FilterChip(
                                  label: const FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      '最短希望',
                                      style: TextStyle(fontSize: 12),
                                    ),
                                  ),
                                  selected: _orderAsap,
                                  selectedColor: Colors.lightBlue.shade300,
                                  backgroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(horizontal: 4),
                                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                  onSelected: (val) => setState(() => _orderAsap = val),
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              flex: 4,
                              child: _buildRentalUnsureButton(),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              flex: 5,
                              child: _buildOrderLikeFilterButton(
                                _orderLikeFilterMode,
                                () => setState(() => _orderLikeFilterMode = (_orderLikeFilterMode + 1) % 5),
                                Colors.lightBlue.shade400,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        const Align(
                          alignment: Alignment.centerLeft,
                          child: Text('品名・リース品名：部分一致（スペース区切りでOR条件）', style: TextStyle(fontSize: 12, color: Colors.black87)),
                        ),
                        const SizedBox(height: 4),
                        TextField(
                          controller: _orderItemController,
                          decoration: const InputDecoration(
                            hintText: '例：シート パイプ',
                            fillColor: Colors.white,
                            filled: true,
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 24),

                  // --- 返却データ セクション ---
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFEBEE),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.red.shade100),
                    ),
                    child: Column(
                      children: [
                        _buildSectionHeader(
                          title: '返却データ',
                          labelBgColor: const Color(0xFFFFCDD2),
                          buttonBgColor: const Color(0xFFEF9A9A),
                          onPressed: _searchReturns,
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            const Text('現場名：', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                            const SizedBox(width: 8),
                            Expanded(
                              child: DropdownButton<String>(
                                value: _siteList.contains(_returnSite) ? _returnSite : '全現場',
                                isExpanded: true,
                                items: _siteList.map((site) {
                                  return DropdownMenuItem(value: site, child: Text(site));
                                }).toList(),
                                onChanged: (val) {
                                  if (val != null) setState(() => _returnSite = val);
                                },
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        _buildDateRangeSelector(
                          labelText: '連絡日を指定',
                          fromDate: _returnDateFrom,
                          toDate: _returnDateTo,
                          onRangeChanged: (from, to) => setState(() {
                            _returnDateFrom = from;
                            _returnDateTo = to;
                          }),
                          labelColor: Colors.red.shade800,
                        ),
                        _buildDateRangeSelector(
                          labelText: '返却希望日を指定',
                          fromDate: _returnEndDateFrom,
                          toDate: _returnEndDateTo,
                          onRangeChanged: (from, to) => setState(() {
                            _returnEndDateFrom = from;
                            _returnEndDateTo = to;
                          }),
                          labelColor: Colors.red.shade800,
                        ),
                        const SizedBox(height: 8),
                        // ★ 最短希望と状態ボタンを横並びに配置
                        Row(
                          children: [
                            Expanded(
                              child: Center(
                                child: FilterChip(
                                  label: const Text('最短希望'),
                                  selected: _returnAsap,
                                  selectedColor: Colors.red.shade200,
                                  backgroundColor: Colors.white,
                                  onSelected: (val) => setState(() => _returnAsap = val),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _buildLikeFilterButton(
                                _returnLikeFilterMode,
                                () => setState(() => _returnLikeFilterMode = (_returnLikeFilterMode + 1) % 4),
                                Colors.red.shade300,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        const Align(
                          alignment: Alignment.centerLeft,
                          child: Text('品名：部分一致（スペース区切りでOR条件）', style: TextStyle(fontSize: 12, color: Colors.black87)),
                        ),
                        const SizedBox(height: 4),
                        TextField(
                          controller: _returnItemController,
                          decoration: const InputDecoration(
                            hintText: '例：シート パイプ',
                            fillColor: Colors.white,
                            filled: true,
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 24),

                  // --- 故障／交換データ セクション ---
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFF3E0),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.orange.shade200),
                    ),
                    child: Column(
                      children: [
                        _buildSectionHeader(
                          title: '故障／交換データ',
                          labelBgColor: const Color(0xFFFFE082),
                          buttonBgColor: const Color(0xFFFFB74D),
                          onPressed: _searchRepairs,
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            const Text('現場名：', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                            const SizedBox(width: 8),
                            Expanded(
                              child: DropdownButton<String>(
                                value: _siteList.contains(_repairSite) ? _repairSite : '全現場',
                                isExpanded: true,
                                items: _siteList.map((site) {
                                  return DropdownMenuItem(value: site, child: Text(site));
                                }).toList(),
                                onChanged: (val) {
                                  if (val != null) setState(() => _repairSite = val);
                                },
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        _buildDateRangeSelector(
                          labelText: '連絡日を指定',
                          fromDate: _repairContactDateFrom,
                          toDate: _repairContactDateTo,
                          onRangeChanged: (from, to) => setState(() {
                            _repairContactDateFrom = from;
                            _repairContactDateTo = to;
                          }),
                          labelColor: Colors.orange.shade900,
                        ),
                        _buildDateRangeSelector(
                          labelText: '希望日を指定',
                          fromDate: _repairPreferredDateFrom,
                          toDate: _repairPreferredDateTo,
                          onRangeChanged: (from, to) => setState(() {
                            _repairPreferredDateFrom = from;
                            _repairPreferredDateTo = to;
                          }),
                          labelColor: Colors.orange.shade900,
                        ),
                        const SizedBox(height: 12),
                        // ★ 最短希望と状態ボタンを横並びに配置
                        Row(
                          children: [
                            Expanded(
                              child: Center(
                                child: FilterChip(
                                  label: const Text('最短希望'),
                                  selected: _repairAsap,
                                  selectedColor: Colors.orange.shade200,
                                  backgroundColor: Colors.white,
                                  onSelected: (val) => setState(() => _repairAsap = val),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _buildLikeFilterButton(
                                _repairLikeFilterMode,
                                () => setState(() => _repairLikeFilterMode = (_repairLikeFilterMode + 1) % 4),
                                Colors.orange.shade700,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        const Align(
                          alignment: Alignment.centerLeft,
                          child: Text('品名・症状：部分一致（スペース区切りでOR条件）', style: TextStyle(fontSize: 12, color: Colors.black87)),
                        ),
                        const SizedBox(height: 4),
                        TextField(
                          controller: _repairItemController,
                          decoration: const InputDecoration(
                            hintText: '例：セーバーソー 動かない',
                            fillColor: Colors.white,
                            filled: true,
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}