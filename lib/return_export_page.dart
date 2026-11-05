import 'package:flutter/material.dart';
import 'package:excel/excel.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'dart:html' as html;

class ReturnExportPage extends StatefulWidget {
  const ReturnExportPage({super.key});

  @override
  State<ReturnExportPage> createState() => _ReturnExportPageState();
}

class _ReturnExportPageState extends State<ReturnExportPage> {
  bool _isLoading = false;

  Future<void> _exportToExcel() async {
    setState(() => _isLoading = true);

    try {
      final supabase = Supabase.instance.client;

      // Supabaseからデータ取得
      final List<dynamic> response = await supabase
          .from('returns')
          .select()
          .order('id', ascending: true);

      final excel = Excel.createExcel();
      final Sheet sheet = excel['Sheet1'];

      // ヘッダー行
      sheet.appendRow([
        TextCellValue('No'),
        TextCellValue('現場名'),
        TextCellValue('連絡日'),
        TextCellValue('使用終了日'),
        TextCellValue('最短希望'),
        TextCellValue('品名'),
        TextCellValue('持っていく'),
        TextCellValue('場所'),
        TextCellValue('現場引取'),
        TextCellValue('直接返却'),
        TextCellValue('作成日時'),
        TextCellValue('IPアドレス'),
        TextCellValue('端末情報'),
        TextCellValue('O/S'),
      ]);

      final dateStyle = DateFormat('yyyy/M/d');
      final dateTimeStyle = DateFormat('yyyy/M/d H:mm:ss.SSS');

      String formatCheck(dynamic val) =>
          (val == true || val.toString().toLowerCase() == 'true') ? '✓' : '';

      // データ行の出力
      for (final row in response) {
        String formatDate(dynamic dateVal, DateFormat fmt) {
          if (dateVal == null) return '';
          final parsed = DateTime.tryParse(dateVal.toString());
          return parsed != null ? fmt.format(parsed) : '';
        }

        sheet.appendRow([
          IntCellValue(row['id'] ?? 0),
          TextCellValue(row['site']?.toString() ?? ''),
          TextCellValue(formatDate(row['contact_date'], dateStyle)),
          TextCellValue(formatDate(row['end_date'], dateStyle)),
          TextCellValue(formatCheck(row['fast'])),
          TextCellValue(row['item']?.toString() ?? ''),
          TextCellValue(formatCheck(row['bring'])),
          TextCellValue(row['place']?.toString() ?? ''),
          TextCellValue(formatCheck(row['pickup'])),
          TextCellValue(formatCheck(row['direct_return'])),
          TextCellValue(formatDate(row['created_at'], dateTimeStyle)),
          TextCellValue(row['ip_address']?.toString() ?? ''),
          TextCellValue(row['client_id']?.toString() ?? ''),
          TextCellValue(row['user_agent']?.toString() ?? ''),
        ]);
      }

      // Webブラウザでダウンロード発火
      final fileBytes = excel.save();
      if (fileBytes != null) {
        final blob = html.Blob([
          fileBytes
        ], 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
        final url = html.Url.createObjectUrlFromBlob(blob);
        final fileName =
            '返却データ_${DateFormat('yyyyMMdd').format(DateTime.now())}.xlsx';

        html.AnchorElement(href: url)
          ..setAttribute('download', fileName)
          ..click();
        html.Url.revokeObjectUrl(url);
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Excelの出力が完了しました')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('エラーが発生しました: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('返却データ出力')),
      body: Center(
        child: _isLoading
            ? const CircularProgressIndicator()
            : ElevatedButton.icon(
                onPressed: _exportToExcel,
                icon: const Icon(Icons.download),
                label: const Text('返却データExcel出力'),
              ),
      ),
    );
  }
}