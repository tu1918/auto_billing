import 'package:flutter/material.dart';

import '../../application/capture/capture_runner.dart';
import '../../application/session/ledger_session.dart';
import '../../application/usecases/claim_account.dart';
import '../../application/usecases/merge_accounts.dart';
import '../../core/money.dart';
import '../../domain/model/ledger_view.dart';
import '../../ports/device_bridge.dart';
import '../widgets/accounts_view.dart';
import '../widgets/txns_view.dart';
import 'settings_page.dart';

/// 首页：总资产 + 流水在左边，账户视图在右边，左右滑动切换。
final class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.session,
    required this.claim,
    required this.merge,
    required this.dataDirectory,
    required this.device,
    this.capture,
    this.onImport,
  });

  final LedgerSession session;
  final ClaimAccountUseCase claim;
  final MergeAccountsUseCase merge;
  final String dataDirectory;
  final DeviceBridge device;

  /// 可选的采集轮询器；测试与纯查看场景可以不传。
  final CaptureRunner? capture;
  final VoidCallback? onImport;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this);

  @override
  void initState() {
    super.initState();
    widget.capture?.start();
  }

  @override
  void dispose() {
    widget.capture?.stop();
    _tabs.dispose();
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  Future<void> _openSettings() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SettingsPage(
          capture: widget.capture,
          device: widget.device,
          opCount: widget.session.evidence.seen.length,
          dataDirectory: widget.dataDirectory,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final view = widget.session.view;
    return Scaffold(
      appBar: AppBar(
        title: const Text('流水账本'),
        actions: [
          if (widget.onImport != null)
            IconButton(
              onPressed: widget.onImport,
              tooltip: '导入账单',
              icon: const Icon(Icons.file_download_outlined),
            ),
          IconButton(
            onPressed: _openSettings,
            tooltip: '设置',
            icon: const Icon(Icons.settings_outlined),
          ),
        ],
        bottom: TabBar(
          controller: _tabs,
          tabs: const [
            Tab(text: '流水'),
            Tab(text: '账户'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabs,
        children: [
          TxnsView(
            view: view,
            now: widget.session.now,
            header: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: _AssetsCard(view: view),
            ),
          ),
          AccountsView(
            session: widget.session,
            claim: widget.claim,
            merge: widget.merge,
            onChanged: _refresh,
            onImport: widget.onImport,
          ),
        ],
      ),
    );
  }
}

class _AssetsCard extends StatelessWidget {
  const _AssetsCard({required this.view});

  final LedgerView view;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('总资产', style: theme.textTheme.labelLarge),
            const SizedBox(height: 8),
            Text(
              '¥ ${Money(view.assetsCents)}',
              style: theme.textTheme.headlineMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              '只算校准过的现金、银行卡、理财与小荷包；花呗和信用卡是负债，不计入。',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}
