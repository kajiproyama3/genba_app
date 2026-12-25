String formatDateWithCreatedAtTime({
  required String? baseDateText, // 発注日 / 連絡日 / メッセージのdate（例: '2026-10-01'）
  required String? createdAtRaw, // created_at (timestamptz文字列)
}) {
  final DateTime? createdJst = _parseToJst(createdAtRaw);
  final String normalizedBaseDate = _normalizeYmd(baseDateText);

  // 基準日（発注日・連絡日・登録日）が無い場合
  if (normalizedBaseDate.isEmpty) {
    if (createdJst == null) {
      return '**:**';
    }
    final String ymd = _formatYmd(createdJst);
    final String hh = createdJst.hour.toString().padLeft(2, '0');
    final String mm = createdJst.minute.toString().padLeft(2, '0');
    return '$ymd  $hh:$mm';
  }

  // created_at が無い場合
  if (createdJst == null) {
    return '$normalizedBaseDate  **:**';
  }

  final String createdDateYmd = _formatYmd(createdJst);
  final int compare = createdDateYmd.compareTo(normalizedBaseDate);

  // 条件 1)・4)：作成日 == 発注日（連絡日）
  if (compare == 0) {
    final String hh = createdJst.hour.toString().padLeft(2, '0');
    final String mm = createdJst.minute.toString().padLeft(2, '0');
    return '$normalizedBaseDate  $hh:$mm';
  }

  // 条件 2)・5)：作成日 < 発注日（連絡日）
  if (compare < 0) {
    return '$normalizedBaseDate  00:00';
  }

  // 条件 3)・6)：作成日 > 発注日（連絡日）
  return '$normalizedBaseDate  23:59';
}

DateTime? _parseToJst(String? raw) {
  if (raw == null || raw.trim().isEmpty) return null;
  final parsed = DateTime.tryParse(raw.trim());
  if (parsed == null) return null;
  // UTC(+00) で届く timestamptz を JST(+9時間) に変換
  return parsed.toUtc().add(const Duration(hours: 9));
}

String _normalizeYmd(String? raw) {
  if (raw == null) return '';
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return '';

  // '2026/10/01' などの表記揺れも '2026-10-01' に揃えて比較する
  final replaced = trimmed.replaceAll('/', '-');
  final match = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})').firstMatch(replaced);
  if (match == null) return trimmed;

  final y = match.group(1)!;
  final m = match.group(2)!.padLeft(2, '0');
  final d = match.group(3)!.padLeft(2, '0');
  return '$y-$m-$d';
}

String _formatYmd(DateTime dt) {
  final y = dt.year.toString().padLeft(4, '0');
  final m = dt.month.toString().padLeft(2, '0');
  final d = dt.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}