import 'package:flutter/material.dart';
import 'order_list_page.dart';
import 'return_list_page.dart';

class AdminPage extends StatelessWidget {
  final String? selectedSite;

  const AdminPage({super.key, this.selectedSite});

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text("管理者画面"),
          centerTitle: true,
          backgroundColor: const Color(0xFF009856),
          foregroundColor: Colors.white,
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(48.0),
            child: Container(
              color: Colors.white,
              child: const TabBar(
                labelColor: Colors.black,
                unselectedLabelColor: Colors.grey,
                indicatorColor: Color(0xFF009856),
                tabs: [
                  Tab(text: "受注一覧"),
                  Tab(text: "返却一覧"),
                ],
              ),
            ),
          ),
        ),
        body: TabBarView(
          children: [
            OrderListPage(selectedSite: selectedSite, isManager: true),
            ReturnListPage(selectedSite: selectedSite),
          ],
        ),
      ),
    );
  }
}