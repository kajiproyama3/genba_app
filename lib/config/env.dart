class Env {
  // ★現在は開発・テスト用にSTG環境（genba_app_stg）を設定します
  //static const String supabaseUrl = 'https://fisbcbuikejtsmgueqeg.supabase.co';
  //static const String supabaseAnonKey = 'sb_publishable_oAD_HSUYPdyAuxPC_mjmTA_KZKWZRv-';

  // 本番環境（genba_app）
  static const String supabaseUrl = 'https://bztaqsctcscztskgossz.supabase.co';
  static const String supabaseAnonKey = 'sb_publishable_eyBDSWHz3iXjgRrB8knCRw_wIe80Zmh';

  // ※すべての機能開発・テストが完了した後に、ここを本番用Keyに戻してリリースします
}