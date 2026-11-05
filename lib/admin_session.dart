// lib/admin_session.dart

/// ログイン中の管理者情報を保持するシングルトンクラス
class AdminSession {
  static final AdminSession _instance = AdminSession._internal();
  factory AdminSession() => _instance;
  AdminSession._internal();

  /// ログイン中の管理者名（利用者の場合は null または空文字）
  String? currentAdminName;

  /// セッションのクリア（ログアウト時など）
  void clear() {
    currentAdminName = null;
  }
}