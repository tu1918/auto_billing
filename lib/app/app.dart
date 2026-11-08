import 'package:flutter/material.dart';

import '../ui/pages/accounts_page.dart';
import '../ui/pages/boot_error_page.dart';
import '../ui/pages/home_page.dart';
import '../ui/pages/import_page.dart';
import 'bootstrap.dart';

final class FlowLedgerApp extends StatefulWidget {
  const FlowLedgerApp({super.key, this.boot});

  /// 测试时注入启动数据；正式运行走 bootstrap。
  final Future<BootData> Function()? boot;

  @override
  State<FlowLedgerApp> createState() => _FlowLedgerAppState();
}

class _FlowLedgerAppState extends State<FlowLedgerApp> {
  late Future<BootData> _boot = _load();

  Future<BootData> _load() => (widget.boot ?? bootstrap)();

  void _retry() {
    setState(() => _boot = _load());
  }

  Future<void> _openImport(BuildContext context, BootData data) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ImportPage(
          settings: data.mailSettings,
          importer: data.mailImport,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _openAccounts(BuildContext context, BootData data) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AccountsPage(
          session: data.session,
          claim: data.claimAccount,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '流水账本',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF2E6E5E)),
      ),
      home: FutureBuilder<BootData>(
        future: _boot,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Scaffold(
              body: Center(child: CircularProgressIndicator()),
            );
          }
          final error = snapshot.error;
          if (error != null) {
            return BootErrorPage(message: '$error', onRetry: _retry);
          }
          final data = snapshot.requireData;
          return HomePage(
            view: data.session.view,
            opCount: data.opCount,
            dataDirectory: data.dataDirectory.path,
            onImport: () => _openImport(context, data),
            onManageAccounts: () => _openAccounts(context, data),
          );
        },
      ),
    );
  }
}
