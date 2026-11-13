import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../application/capture/capture_runner.dart';
import '../../application/session/ledger_session.dart';
import '../../application/usecases/add_txn.dart';
import '../../application/usecases/capture_events.dart';
import '../../application/usecases/claim_account.dart';
import '../../application/usecases/delete_txn.dart';
import '../../application/usecases/edit_txn.dart';
import '../../application/usecases/link_paths.dart';
import '../../application/usecases/merge_accounts.dart';
import '../../application/usecases/merge_txns.dart';
import '../../core/money.dart';
import '../../domain/model/ledger_view.dart';
import '../../ports/device_bridge.dart';
import '../../ports/txn_notifier.dart';
import '../widgets/accounts_view.dart';
import '../widgets/add_account_dialog.dart';
import '../widgets/add_txn_dialog.dart';
import '../widgets/manual_merge_sheet.dart';
import '../widgets/merge_candidate_sheet.dart';
import '../widgets/payment_path_sheet.dart';
import '../widgets/transfer_mark_dialog.dart';
import '../widgets/txn_detail_sheet.dart';
import '../widgets/txns_view.dart';
import 'settings_page.dart';

/// 首页：总资产 + 流水在左边，账户视图在右边，左右滑动切换。
final class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.session,
    required this.claim,
    required this.merge,
    required this.editTxn,
    required this.confirmMerge,
    required this.rejectMerge,
    required this.linkPaths,
    required this.addTxn,
    required this.deleteTxn,
    required this.dataDirectory,
    required this.device,
    this.capture,
    this.notifier,
    this.onImport,
  });

  final LedgerSession session;
  final ClaimAccountUseCase claim;
  final MergeAccountsUseCase merge;
  final EditTxnUseCase editTxn;
  final ConfirmTxnMergeUseCase confirmMerge;
  final RejectTxnMergeUseCase rejectMerge;
  final LinkPathsUseCase linkPaths;
  final AddTxnUseCase addTxn;
  final DeleteTxnUseCase deleteTxn;
  final String dataDirectory;
  final DeviceBridge device;

  /// 可选的采集轮询器；测试与纯查看场景可以不传。
  final CaptureRunner? capture;
  final TxnNotifier? notifier;
  final VoidCallback? onImport;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final TabController _tabs = TabController(length: 2, vsync: this);
  StreamSubscription<CaptureReport>? _captureSub;
  bool _reloading = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _tabs.addListener(_onTabChanged);
    _captureSub = widget.capture?.reports.listen((_) {
      if (mounted) setState(() {});
    });
    widget.capture?.start();
  }

  /// 底部按钮跟着页签走：流水页添加流水，账户页添加账户。
  void _onTabChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _captureSub?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    widget.capture?.stop();
    _tabs.removeListener(_onTabChanged);
    _tabs.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_refreshFromSources());
  }

  /// 回到账本时把后台写过的 op 读回来，并立即 drain 一次采集队列，
  /// 不再等 20 秒轮询，也不要求用户手动点刷新。
  Future<void> _refreshFromSources() async {
    try {
      await widget.session.reload();
    } catch (error) {
      if (mounted) _showMessage('刷新流水失败：$error');
    }
    await widget.capture?.poll();
    if (mounted) setState(() {});
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  Future<void> _openSettings() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SettingsPage(
          capture: widget.capture,
          notifier: widget.notifier,
          device: widget.device,
          opCount: widget.session.evidence.seen.length,
          dataDirectory: widget.dataDirectory,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _setFlow(Txn txn, FlowKind flow) async {
    if (flow == FlowKind.transfer) {
      await _markTransfer(txn);
      return;
    }
    try {
      await widget.editTxn(txnId: txn.id, flow: flow);
      if (!mounted) return;
      _showMessage('已改为${_flowName(flow)}');
      _refresh();
    } catch (error) {
      if (mounted) _showMessage('修改状态失败：$error');
    }
  }

  /// 把已有流水改成资金转移：这条流水本身算一侧，用户补另一侧并决定是否补回。
  Future<void> _markTransfer(Txn txn) async {
    final current = widget.session.view.borrows
        .where((borrow) => borrow.id == 'transferMark:${txn.id}')
        .firstOrNull;
    final input = await showTransferMarkDialog(
      context,
      txn: txn,
      accounts: widget.session.view.accounts,
      current: current,
    );
    if (input == null || !mounted) return;

    try {
      await widget.editTxn(
        txnId: txn.id,
        flow: FlowKind.transfer,
        transferFromAccountId: input.fromAccountId,
        transferToAccountId: input.toAccountId,
        transferNeedsRepay: input.needsRepay,
      );
      if (!mounted) return;
      _showMessage(input.needsRepay ? '已改为资金转移，需要补回' : '已改为资金转移');
      _refresh();
    } catch (error) {
      if (mounted) _showMessage('修改状态失败：$error');
    }
  }

  Future<void> _resolveMerge(List<Txn> candidates) async {
    final accountNames = {
      for (final account in widget.session.view.accounts)
        account.id: account.displayName,
    };
    final choice = await showMergeCandidateSheet(
      context,
      candidates: candidates,
      accountNames: accountNames,
    );
    if (choice == null || !mounted) return;

    final ids = [for (final txn in candidates) txn.id];
    try {
      if (choice.merge) {
        await widget.confirmMerge(ids, keepTxnId: choice.keepTxnId);
        if (!mounted) return;
        _showMessage('已合并为一笔');
      } else {
        await widget.rejectMerge(ids);
        if (!mounted) return;
        _showMessage('已按两笔保留');
      }
      _refresh();
    } catch (error) {
      if (mounted) _showMessage('处理疑似同一笔失败：$error');
    }
  }

  /// 任选另一笔流水，二次确认后合并为一笔，并明确保留哪一笔。
  Future<void> _mergeWith(Txn source) async {
    final view = widget.session.view;
    final candidates = [
      for (final txn in view.txns)
        if (txn.id != source.id) txn,
    ];
    if (candidates.isEmpty) {
      _showMessage('没有可以合并的另一笔流水');
      return;
    }
    final accountNames = {
      for (final account in view.accounts) account.id: account.displayName,
    };

    final target = await showTxnPickerSheet(
      context,
      candidates: candidates,
      accountNames: accountNames,
    );
    if (target == null || !mounted) return;

    final keepId = await showManualMergeConfirm(
      context,
      first: source,
      second: target,
      accountNames: accountNames,
    );
    if (keepId == null || !mounted) return;

    try {
      await widget.confirmMerge([source.id, target.id], keepTxnId: keepId);
      if (!mounted) return;
      _showMessage('已合并为一笔');
      _refresh();
    } catch (error) {
      if (mounted) _showMessage('合并失败：$error');
    }
  }

  Future<void> _openTxnDetail(Txn txn) async {
    await showTxnDetailSheet(
      context,
      txn: txn,
      view: widget.session.view,
      actions: (
        setFlow: (flow) => widget.editTxn(txnId: txn.id, flow: flow),
        setTransfer:
            ({
              String? fromAccountId,
              String? toAccountId,
              required bool needsRepay,
            }) => widget.editTxn(
              txnId: txn.id,
              flow: FlowKind.transfer,
              transferFromAccountId: fromAccountId,
              transferToAccountId: toAccountId,
              transferNeedsRepay: needsRepay,
            ),
        setAccount: (accountId) =>
            widget.editTxn(txnId: txn.id, accountId: accountId),
        setCounterparty: (counterparty) =>
            widget.editTxn(txnId: txn.id, counterparty: counterparty),
        delete: () => widget.deleteTxn(txn.id),
        onChanged: _refresh,
      ),
    );
    if (mounted) _refresh();
  }

  /// 确认或否认一组「订单 / 支付 / 资金腿」属于同一次支付。
  Future<void> _resolvePath(List<List<String>> candidatePaths) async {
    final view = widget.session.view;
    final txnsById = {for (final txn in view.txns) txn.id: txn};
    final accountNames = {
      for (final account in view.accounts) account.id: account.displayName,
    };
    final choice = await showPaymentPathSheet(
      context,
      candidatePaths: candidatePaths,
      txnsById: txnsById,
      accountNames: accountNames,
    );
    if (choice == null || !mounted) return;

    try {
      if (choice.confirm) {
        await widget.linkPaths.confirm(txnIds: choice.txnIds);
        if (!mounted) return;
        _showMessage('已确认支付路径');
      } else {
        await widget.linkPaths.reject(txnIds: choice.txnIds);
        if (!mounted) return;
        _showMessage('已按不同支付保留');
      }
      _refresh();
    } catch (error) {
      if (mounted) _showMessage('处理支付路径失败：$error');
    }
  }

  Future<void> _addTxn() async {
    final input = await showAddTxnDialog(
      context,
      accounts: widget.session.view.accounts,
      now: widget.session.now,
    );
    if (input == null || !mounted) return;

    try {
      await widget.addTxn(
        accountHint: input.accountHint,
        amountCents: input.amountCents,
        flow: input.flow,
        direction: input.direction,
        occurredAt: input.occurredAt,
        description: input.description,
        transferFromAccountHint: input.transfer?.fromAccountHint,
        transferToAccountHint: input.transfer?.toAccountHint,
        transferAmountCents: input.transfer?.amountCents,
        transferNeedsRepay: input.transfer?.needsRepay ?? false,
      );
      if (!mounted) return;
      _showMessage(input.transfer == null ? '已添加流水' : '已添加流水与资金转移');
      _refresh();
    } catch (error) {
      if (mounted) _showMessage('添加流水失败：$error');
    }
  }

  Future<void> _addAccount() async {
    try {
      final name = await addAccountWithDialog(context, claim: widget.claim);
      if (name == null || !mounted) return;
      _showMessage('已添加「$name」');
      _refresh();
    } catch (error) {
      if (mounted) _showMessage('添加账户失败：$error');
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  /// 调试包专用：按当前规则重新 fold + derive 全部历史流水。
  Future<void> _reload() async {
    setState(() => _reloading = true);
    try {
      await widget.session.reload();
      if (!mounted) return;
      _showMessage('已重新处理 ${widget.session.view.txns.length} 笔流水');
      _refresh();
    } catch (error) {
      if (mounted) _showMessage('重新处理失败：$error');
    } finally {
      if (mounted) setState(() => _reloading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final view = widget.session.view;
    return Scaffold(
      appBar: AppBar(
        title: const Text('流水账本'),
        actions: [
          if (kDebugMode)
            IconButton(
              onPressed: _reloading ? null : _reload,
              tooltip: '重新处理流水',
              icon: _reloading
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh),
            ),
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
            onTxnTap: _openTxnDetail,
            onSetFlow: _setFlow,
            onMergeTap: _resolveMerge,
            onMergeWith: _mergeWith,
            onPathTap: _resolvePath,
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
      floatingActionButton: _tabs.index == 1
          ? FloatingActionButton.extended(
              onPressed: _addAccount,
              tooltip: '添加账户',
              icon: const Icon(Icons.add),
              label: const Text('添加账户'),
            )
          : FloatingActionButton(
              onPressed: _addTxn,
              tooltip: '添加流水',
              child: const Icon(Icons.add),
            ),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
    );
  }
}

String _flowName(FlowKind flow) => switch (flow) {
  FlowKind.expense => '支出',
  FlowKind.income => '收入',
  FlowKind.excluded => '不计入',
  FlowKind.transfer => '资金转移',
  _ => flow.name,
};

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
