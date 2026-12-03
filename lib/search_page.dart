import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'order_list_page.dart';
import 'return_list_page.dart';
import 'repair_list_page.dart';

class SearchPage extends StatefulWidget {
  const SearchPage({Key? key}) : super(key: key);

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
  int _orderLikeFilterMode = 0; // 0: 全て, 1: 確認中, 2: 手配完了, 3: 発送完了
  final TextEditingController _orderItemController = TextEditingController();

  // --- 返却の検索条件 ---
  String _returnSite = '全現場';
  DateTime? _returnDateFrom;
  DateTime? _returnDateTo;
  DateTime? _returnEndDateFrom;
  DateTime? _returnEndDateTo;
  bool _returnAsap = false;
  int _returnLikeFilterMode = 0; // 0: 全て, 1: 手配完了, 2: 確認中
  final TextEditingController _returnItemController = TextEditingController();

  // --- 故障／交換の検索条件 ---
  String _repairSite = '全現場';
  DateTime? _repairContactDateFrom;
  DateTime? _repairContactDateTo;
  DateTime? _repairPreferredDateFrom;
  DateTime? _repairPreferredDateTo;
  bool _repairAsap = false;
  int _repairLikeFilterMode = 0; // 0: 全て, 1: 手配完了, 2: 確認中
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

  Future<DateTime?> _selectDate(BuildContext context, DateTime? initialDate) async {
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: initialDate ?? DateTime.now(),
      firstDate: DateTime(2020),
      lastDate: DateTime(2030),
      locale: const Locale('ja', 'JP'),
    );
    return picked;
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

  dynamic _applyItemOrFilter(dynamic query, String inputText) {
    final trimmed = inputText.trim();
    if (trimmed.isEmpty) return query;

    final keywords = trimmed.split(RegExp(r'\s+')).where((k) => k.isNotEmpty).toList();
    if (keywords.isEmpty) return query;

    final orConditions = keywords.map((word) => 'item.ilike.%$word%').join(',');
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

    // 0: 全て, 1: 確認中, 2: 手配完了 (status=3), 3: 発送完了 (status=5)
    if (_orderLikeFilterMode == 1) {
      query = query.neq('status', 3).neq('status', 5);
    } else if (_orderLikeFilterMode == 2) {
      query = query.eq('status', 3);
    } else if (_orderLikeFilterMode == 3) {
      query = query.eq('status', 5);
    }

    query = _applyItemOrFilter(query, _orderItemController.text);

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

    if (_returnLikeFilterMode == 1) {
      query = query.eq('status', 3);
    } else if (_returnLikeFilterMode == 2) {
      query = query.neq('status', 3);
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

    if (_repairLikeFilterMode == 1) {
      query = query.eq('status', 3);
    } else if (_repairLikeFilterMode == 2) {
      query = query.neq('status', 3);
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

  // ★ 受注用 状態切替ボタン（全て → 確認中 → 手配完了 → 発送完了）
  Widget _buildOrderLikeFilterButton(int currentMode, VoidCallback onTap, Color borderColor) {
    final labels = ['状態: 全て', '状態: 確認中', '状態: 手配完了', '状態: 発送完了'];
    final colors = [
      Colors.white,
      Colors.grey.shade200,
      Colors.amber.shade100,
      const Color(0xFFE1BEE7),
    ];

    return InkWell(
      onTap: onTap,
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: colors[currentMode],
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: borderColor, width: 1.5),
        ),
        alignment: Alignment.center,
        child: Text(
          labels[currentMode],
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.black87),
        ),
      ),
    );
  }

  // ★ 返却・故障／交換用 状態切替ボタン（従来通り）
  Widget _buildLikeFilterButton(int currentMode, VoidCallback onTap, Color borderColor) {
    final labels = ['状態: 全て', '状態: 手配完了', '状態: 確認中'];
    final colors = [Colors.white, Colors.amber.shade100, Colors.grey.shade200];

    return InkWell(
      onTap: onTap,
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: colors[currentMode],
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: borderColor, width: 1.5),
        ),
        alignment: Alignment.center,
        child: Text(
          labels[currentMode],
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.black87),
        ),
      ),
    );
  }

  Widget _buildDateRangeSelector({
    required String labelText,
    required DateTime? fromDate,
    required DateTime? toDate,
    required Function(DateTime?) onFromChanged,
    required Function(DateTime?) onToChanged,
    required Color labelColor,
  }) {
    final dateFormat = DateFormat('yyyy/MM/dd');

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
                    onTap: () async {
                      final date = await _selectDate(context, fromDate);
                      onFromChanged(date);
                    },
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
                              onTap: () => onFromChanged(null),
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
                    onTap: () async {
                      final date = await _selectDate(context, toDate);
                      onToChanged(date);
                    },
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
                              onTap: () => onToChanged(null),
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
              // PC版スクロールバー操作用に右側のみ余白を確保
              padding: const EdgeInsets.only(
                left: 16.0,
                top: 16.0,
                right: 48.0,
                bottom: 16.0,
              ),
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
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                              decoration: BoxDecoration(
                                color: const Color(0xFFB3E5FC),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: const Text('受注データ', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                            ),
                            ElevatedButton(
                              onPressed: _searchOrders,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF81D4FA),
                                foregroundColor: Colors.black,
                                shape: const StadiumBorder(),
                                elevation: 1,
                              ),
                              child: const Text('検索開始', style: TextStyle(fontWeight: FontWeight.bold)),
                            ),
                          ],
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
                          onFromChanged: (val) => setState(() => _orderDateFrom = val),
                          onToChanged: (val) => setState(() => _orderDateTo = val),
                          labelColor: const Color(0xFF3F51B5),
                        ),
                        _buildDateRangeSelector(
                          labelText: '希望納期を指定',
                          fromDate: _orderDueDateFrom,
                          toDate: _orderDueDateTo,
                          onFromChanged: (val) => setState(() => _orderDueDateFrom = val),
                          onToChanged: (val) => setState(() => _orderDueDateTo = val),
                          labelColor: const Color(0xFF3F51B5),
                        ),
                        const SizedBox(height: 8),
                        // ★ 最短希望と状態ボタンを横並びに配置
                        Row(
                          children: [
                            Expanded(
                              child: Center(
                                child: FilterChip(
                                  label: const Text('最短希望'),
                                  selected: _orderAsap,
                                  selectedColor: Colors.lightBlue.shade300,
                                  backgroundColor: Colors.white,
                                  onSelected: (val) => setState(() => _orderAsap = val),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _buildOrderLikeFilterButton(
                                _orderLikeFilterMode,
                                () => setState(() => _orderLikeFilterMode = (_orderLikeFilterMode + 1) % 4),
                                Colors.lightBlue.shade400,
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
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFFCDD2),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: const Text('返却データ', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                            ),
                            ElevatedButton(
                              onPressed: _searchReturns,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFFEF9A9A),
                                foregroundColor: Colors.black,
                                shape: const StadiumBorder(),
                                elevation: 1,
                              ),
                              child: const Text('検索開始', style: TextStyle(fontWeight: FontWeight.bold)),
                            ),
                          ],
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
                          onFromChanged: (val) => setState(() => _returnDateFrom = val),
                          onToChanged: (val) => setState(() => _returnDateTo = val),
                          labelColor: Colors.red.shade800,
                        ),
                        _buildDateRangeSelector(
                          labelText: '返却希望日を指定',
                          fromDate: _returnEndDateFrom,
                          toDate: _returnEndDateTo,
                          onFromChanged: (val) => setState(() => _returnEndDateFrom = val),
                          onToChanged: (val) => setState(() => _returnEndDateTo = val),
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
                                () => setState(() => _returnLikeFilterMode = (_returnLikeFilterMode + 1) % 3),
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
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFFE082),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: const Text('故障／交換データ', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                            ),
                            ElevatedButton(
                              onPressed: _searchRepairs,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFFFFB74D),
                                foregroundColor: Colors.black,
                                shape: const StadiumBorder(),
                                elevation: 1,
                              ),
                              child: const Text('検索開始', style: TextStyle(fontWeight: FontWeight.bold)),
                            ),
                          ],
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
                          onFromChanged: (val) => setState(() => _repairContactDateFrom = val),
                          onToChanged: (val) => setState(() => _repairContactDateTo = val),
                          labelColor: Colors.orange.shade900,
                        ),
                        _buildDateRangeSelector(
                          labelText: '希望日を指定',
                          fromDate: _repairPreferredDateFrom,
                          toDate: _repairPreferredDateTo,
                          onFromChanged: (val) => setState(() => _repairPreferredDateFrom = val),
                          onToChanged: (val) => setState(() => _repairPreferredDateTo = val),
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
                                () => setState(() => _repairLikeFilterMode = (_repairLikeFilterMode + 1) % 3),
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