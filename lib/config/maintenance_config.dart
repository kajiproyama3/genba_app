import 'package:flutter/material.dart';

const bool kIsMaintenanceMode = false;

const String kMaintenanceTitle = 'ただいまシステム移行（メンテナンス）中です';

const String kMaintenanceMessage =
    '現在、システム移行作業中のためご利用いただけません。\n'
    '完了までしばらくお待ちください。\n'
    'ご不便をおかけいたしますが、よろしくお願いいたします。';

class MaintenanceOverlayScreen extends StatelessWidget {
  const MaintenanceOverlayScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF5F7FA),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Card(
            color: Colors.white,
            elevation: 1,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: const BorderSide(color: Color(0xFFE2E8F0)),
            ),
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: const [
                  Icon(
                    Icons.engineering_outlined,
                    size: 48,
                    color: Color(0xFF475569),
                  ),
                  SizedBox(height: 16),
                  Text(
                    kMaintenanceTitle,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: Color(0xFF1E293B),
                    ),
                  ),
                  SizedBox(height: 12),
                  Text(
                    kMaintenanceMessage,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 14,
                      height: 1.7,
                      color: Color(0xFF475569),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}