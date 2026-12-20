// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../account_tracking_scope.dart';
import '../../application/usecases/plan_budget.dart';
import '../../application/usecases/plan_funding.dart';
import '../../core/money.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/plan_funding.dart';
import '../../domain/model/plan_semantics.dart';
import '../../domain/model/planning.dart';
import '../widgets/ledger_app_bar.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/plan_settlement_link.dart';
import '../adapters/plan_tree_adapter.dart';
import '../widgets/plan_tree_dialogs.dart';
import 'plan_actual_transactions_page.dart';

/// 统一计划节点的详情：收支计划、周期期次与待收待还的伴生计划都走这里。
///
/// 节点只表达「预计有一笔外部流入 / 流出」：不绑账户，结算时才决定落到哪个账户。
final class PlanNodeDetailPage extends StatefulWidget {
  const PlanNodeDetailPage({
    super.key,
    required this.session,
    required this.nodeId,
    this.onChanged,
  });

  final LedgerSession session;
  final String nodeId;
  final VoidCallback? onChanged;

  @override
  State<PlanNodeDetailPage> createState() => _PlanNodeDetailPageState();
}

class _PlanNodeDetailPageState extends State<PlanNodeDetailPage> {
  bool get _accountTrackingEnabled => AccountTrackingScope.enabledOf(
    context,
    fallback: widget.session.config.accountTrackingEnabled,
  );
  bool _busy = false;

  PlanBudgetNode? get _node =>
      widget.session.planBudgetView.byId(widget.nodeId);

  PlanSemantics? get _semantics =>
      widget.session.planSemantics.of(widget.nodeId);

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
      if (!mounted) return;
      setState(() {});
      widget.onChanged?.call();
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('操作失败：$error')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final node = _node;
    if (node == null) {
      return Scaffold(
        appBar: const LedgerAppBar(title: Text('计划详情')),
        body: const Center(child: Text('这个计划已经不存在。')),
      );
    }
    final semantics = _semantics;
    final received = widget.session.projectionQueries.effectiveReceivedCentsOf(
      node.id,
    );
    final paid = widget.session.projectionQueries.effectivePaidCentsOf(node.id);
    final incomePlan = node.direction == PlanBudgetDirection.inflow;
    final net = received - paid;
    final effectiveAmount = incomePlan
        ? node.amountCents - (net < 0 ? net : 0)
        : node.amountCents + received;
    final settled = incomePlan ? (net > 0 ? net : 0) : paid;
    final remaining = incomePlan
        ? node.amountCents - net
        : node.amountCents + received - paid;
    final closed = widget.session
        .planBudgetLifecycleOn(widget.session.now)
        .closedNodeIds
        .contains(node.id);
    final children = widget.session.planBudgetView.childrenOf(node.id).toList();
    // 子计划与明细是两种东西：子计划还可以再拆，明细是一笔待收或待支出。
    final subPlans = [
      for (final child in children)
        if (widget.session.planSemantics.of(child.id)?.usage ==
            PlanUsage.subPlan)
          child,
    ];
    final details = [
      for (final child in children)
        if (widget.session.planSemantics.of(child.id)?.usage ==
            PlanUsage.detail)
          child,
    ];
    return Scaffold(
      appBar: LedgerAppBar(title: Text(node.title)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 40),
        children: [
          LedgerGlassCard(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${node.direction == PlanBudgetDirection.inflow ? '收入' : '支出'}计划 · '
                    '${_date(node.period.start)} – ${_date(node.period.end)}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '¥ ${Money(effectiveAmount)}',
                    style: theme.textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    remaining > 0
                        ? '已结 ¥ ${Money(settled)} · 还差 ¥ ${Money(remaining)}'
                        : '已结清 ¥ ${Money(settled)}',
                    style: theme.textTheme.bodyMedium,
                  ),
                  if (incomePlan && paid > 0) ...[
                    const SizedBox(height: 4),
                    Text(
                      '已收到 ¥ ${Money(received)} · 支出占用 ¥ ${Money(paid)}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  if (!incomePlan && received > 0) ...[
                    const SizedBox(height: 4),
                    Text(
                      '收入已扩充预算 ¥ ${Money(received)}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  if (closed) ...[
                    const SizedBox(height: 8),
                    Text(
                      '已封存：不再形成计划。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const ValueKey('plan-actual-transactions'),
            onPressed: _busy
                ? null
                : () => Navigator.of(context).push<void>(
                    MaterialPageRoute<void>(
                      builder: (_) => PlanActualTransactionsPage(
                        session: widget.session,
                        planId: node.id,
                        planTitle: node.title,
                      ),
                    ),
                  ),
            icon: const Icon(Icons.receipt_long_outlined),
            label: const Text('实际收支明细'),
          ),
          const SizedBox(height: 12),
          LedgerGlassCard(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _line(theme, '用途', _usageLabel(semantics?.usage)),
                  _line(
                    theme,
                    '承诺',
                    semantics?.commitment == CommitmentKind.committed
                        ? '已承诺'
                        : '可自由支配',
                  ),
                  if (_accountTrackingEnabled)
                    _line(
                      theme,
                      '预计落点账户',
                      _accountName(semantics?.preferredAccountId) ?? '结算时再定',
                    ),
                  if (semantics?.counterpartyId != null)
                    _line(
                      theme,
                      '往来对象',
                      widget.session.view.parties
                              .byId(semantics!.counterpartyId)
                              ?.name ??
                          '—',
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          LedgerGlassCard(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text('子计划', style: theme.textTheme.titleMedium),
                      ),
                      if (!closed)
                        TextButton.icon(
                          key: const ValueKey('plan-node-add-child'),
                          onPressed: _busy ? null : _addChild,
                          icon: const Icon(Icons.add, size: 18),
                          label: const Text('新增子计划'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (subPlans.isEmpty)
                    Text(
                      '还没有子计划。可以把这笔计划拆成几部分，各自结算。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    )
                  else
                    for (final (index, child) in subPlans.indexed) ...[
                      if (index > 0) const Divider(height: 1),
                      ListTile(
                        key: ValueKey('plan-node-child-${child.id}'),
                        contentPadding: EdgeInsets.zero,
                        title: Text(child.title),
                        subtitle: Text(
                          '${_date(child.period.start)} – ${_date(child.period.end)}',
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text('¥ ${Money(child.amountCents)}'),
                            const SizedBox(width: 4),
                            const Icon(Icons.chevron_right, size: 18),
                          ],
                        ),
                        onTap: () => _openChild(child.id),
                      ),
                    ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          LedgerGlassCard(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text('明细', style: theme.textTheme.titleMedium),
                      ),
                      if (!closed)
                        TextButton.icon(
                          key: const ValueKey('plan-node-add-detail'),
                          onPressed: _busy ? null : _addDetail,
                          icon: const Icon(Icons.add, size: 18),
                          label: const Text('添加明细'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (details.isEmpty)
                    Text(
                      '还没有明细。明细是一笔待收或待支出，周期收支的每一期也算一笔。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    )
                  else
                    for (final (index, detail) in details.indexed) ...[
                      if (index > 0) const Divider(height: 1),
                      ListTile(
                        key: ValueKey('plan-node-detail-${detail.id}'),
                        contentPadding: EdgeInsets.zero,
                        title: Text(detail.title),
                        subtitle: Text(
                          '${_date(detail.period.start)} · '
                          '待${detail.direction == PlanBudgetDirection.inflow ? '收' : '付'}',
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text('¥ ${Money(detail.amountCents)}'),
                            const SizedBox(width: 4),
                            PopupMenuButton<String>(
                              key: ValueKey(
                                'plan-node-detail-menu-${detail.id}',
                              ),
                              onSelected: (action) => switch (action) {
                                'edit' => _editDetail(detail),
                                _ => _deleteDetail(detail),
                              },
                              itemBuilder: (_) => const [
                                PopupMenuItem(value: 'edit', child: Text('修改')),
                                PopupMenuItem(
                                  value: 'delete',
                                  child: Text('删除'),
                                ),
                              ],
                            ),
                          ],
                        ),
                        onTap: () => _openChild(detail.id),
                      ),
                    ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          if (!closed) ...[
            if (_accountTrackingEnabled) ...[
              FilledButton(
                key: const ValueKey('plan-node-settle'),
                onPressed: _busy ? null : _settle,
                child: Text(
                  node.direction == PlanBudgetDirection.inflow
                      ? '记一笔到账'
                      : '记一笔付款',
                ),
              ),
              const SizedBox(height: 8),
            ],
            OutlinedButton(
              key: const ValueKey('plan-node-link'),
              onPressed: _busy ? null : _linkExisting,
              child: const Text('关联已有流水'),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              key: const ValueKey('plan-node-revise'),
              onPressed: _busy ? null : _revise,
              child: const Text('修改名称与金额'),
            ),
            const SizedBox(height: 8),
            TextButton(
              key: const ValueKey('plan-node-seal'),
              onPressed: _busy ? null : _seal,
              child: const Text('封存这个计划'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _line(ThemeData theme, String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      children: [
        SizedBox(
          width: 96,
          child: Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        Expanded(child: Text(value, style: theme.textTheme.bodyMedium)),
      ],
    ),
  );

  String? _accountName(String? accountId) {
    if (accountId == null) return null;
    for (final account in widget.session.view.accounts) {
      if (account.id == accountId) return account.displayName;
    }
    return null;
  }

  String _usageLabel(PlanUsage? usage) => switch (usage) {
    PlanUsage.budget => '日常预算',
    PlanUsage.detail => '明细',
    PlanUsage.subPlan => '子计划',
    PlanUsage.goal => '专项目标',
    PlanUsage.due => '待收待还',
    null => '收支计划',
  };

  String _date(DateTime value) =>
      '${value.year}.${value.month.toString().padLeft(2, '0')}.${value.day.toString().padLeft(2, '0')}';

  Future<void> _settle() async {
    final node = _node;
    if (node == null) return;
    final accounts = widget.session.view.accounts
        .where((account) => !account.deleted)
        .toList();
    if (accounts.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('还没有账户可以落账')));
      return;
    }
    var accountId = accounts.first.id;
    final net = widget.session.planFunding.netSettledByNode(node.id);
    final remaining = node.direction == PlanBudgetDirection.inflow
        ? node.amountCents - net
        : node.amountCents + net;
    final amountController = TextEditingController(
      text: ((remaining > 0 ? remaining : 0) / 100).toStringAsFixed(2),
    );
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          node.direction == PlanBudgetDirection.inflow ? '记一笔到账' : '记一笔付款',
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const ValueKey('plan-node-settle-amount'),
              controller: amountController,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(labelText: '金额（元）'),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              key: const ValueKey('plan-node-settle-account'),
              initialValue: accountId,
              items: [
                for (final account in accounts)
                  DropdownMenuItem(
                    value: account.id,
                    child: Text(account.displayName),
                  ),
              ],
              onChanged: (value) {
                if (value != null) accountId = value;
              },
              decoration: const InputDecoration(labelText: '落到哪个账户'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            key: const ValueKey('plan-node-settle-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('记一笔'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final cents = (double.tryParse(amountController.text.trim()) ?? 0) * 100;
    await _run(() async {
      final funding = PlanFundingUseCase(session: widget.session);
      final now = widget.session.now;
      if (node.direction == PlanBudgetDirection.inflow) {
        await funding.confirmIncomeReceived(
          ConfirmPlanIncomeReceived(
            nodeId: node.id,
            accountId: accountId,
            amountCents: cents.round(),
            occurredOn: now,
          ),
        );
      } else {
        await funding.confirmExpensePaid(
          ConfirmPlanExpensePaid(
            nodeId: node.id,
            accountId: accountId,
            amountCents: cents.round(),
            occurredOn: now,
          ),
        );
      }
    });
  }

  Future<void> _revise() async {
    final node = _node;
    if (node == null) return;
    final titleController = TextEditingController(text: node.title);
    final amountController = TextEditingController(
      text: (node.amountCents / 100).toStringAsFixed(2),
    );
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('修改名称与金额'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const ValueKey('plan-node-revise-title'),
              controller: titleController,
              decoration: const InputDecoration(labelText: '名称'),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('plan-node-revise-amount'),
              controller: amountController,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(labelText: '金额（元）'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            key: const ValueKey('plan-node-revise-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final cents = (double.tryParse(amountController.text.trim()) ?? 0) * 100;
    await _run(
      () => PlanBudgetUseCase(session: widget.session).revise(
        RevisePlanBudget(
          nodeId: node.id,
          title: titleController.text,
          amountCents: cents.round(),
          period: node.period,
          projection: node.projection,
        ),
      ),
    );
  }

  Future<void> _linkExisting() async {
    final node = _node;
    if (node == null) return;
    await _run(
      () => linkExistingTxnToNode(
        context: context,
        session: widget.session,
        node: node,
      ),
    );
  }

  Future<void> _seal() async {
    final node = _node;
    if (node == null) return;
    await _run(
      () => PlanBudgetUseCase(session: widget.session).seal(
        SealPlanBudget(
          nodeId: node.id,
          effectiveOn: DateTime(
            widget.session.now.year,
            widget.session.now.month,
            widget.session.now.day,
          ),
        ),
      ),
    );
  }

  Future<void> _openChild(String nodeId) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => PlanNodeDetailPage(
          session: widget.session,
          nodeId: nodeId,
          onChanged: widget.onChanged,
        ),
      ),
    );
    if (!mounted) return;
    setState(() {});
    widget.onChanged?.call();
  }

  Future<void> _addChild() async {
    final node = _node;
    if (node == null) return;
    final input = await showSubPlanDialog(
      context,
      parentTitle: node.title,
      minDate: node.period.start,
      maxDate: node.period.end,
      accounts: _accounts,
      initialAccountId: widget.session.planSemantics
          .of(node.id)
          ?.preferredAccountId,
      availableCents: widget.session.planBudgetView.availableAt(node.id),
      today: planTreeDay(widget.session.now),
    );
    if (input == null) return;
    await _run(
      () => addSubPlan(
        session: widget.session,
        parentId: node.id,
        title: input.title,
        amountCents: input.amountCents,
        start: input.start,
        end: input.end,
        preferredAccountId: input.accountId,
      ),
    );
  }

  /// 新增明细：一笔待收或待支出，额度从自己负责的部分让出。
  Future<void> _addDetail() async {
    final node = _node;
    if (node == null) return;
    final input = await showPlanDetailDialog(
      context,
      minDate: node.period.start,
      maxDate: node.period.end,
      accounts: _accounts,
      initialDate: _todayIn(node),
      initialAccountId: widget.session.planSemantics
          .of(node.id)
          ?.preferredAccountId,
    );
    if (input == null) return;
    await _run(
      () => addPlanDetail(
        session: widget.session,
        parentId: node.id,
        title: input.title,
        amountCents: input.amountCents,
        date: input.date,
        preferredAccountId: input.accountId,
      ),
    );
  }

  Future<void> _editDetail(PlanBudgetNode detail) async {
    final node = _node;
    if (node == null) return;
    final input = await showPlanDetailDialog(
      context,
      minDate: node.period.start,
      maxDate: node.period.end,
      accounts: _accounts,
      initialDate: detail.period.start,
      initialAccountId: widget.session.planSemantics
          .of(detail.id)
          ?.preferredAccountId,
      initialTitle: detail.title,
      initialAmountCents: detail.amountCents,
      title: '修改明细',
    );
    if (input == null) return;
    await _run(
      () => revisePlanDetail(
        session: widget.session,
        nodeId: detail.id,
        title: input.title,
        amountCents: input.amountCents,
        date: input.date,
        preferredAccountId: input.accountId,
      ),
    );
  }

  Future<void> _deleteDetail(PlanBudgetNode detail) async {
    await _run(
      () => deletePlanDetail(session: widget.session, nodeId: detail.id),
    );
  }

  List<Account> get _accounts => _accountTrackingEnabled
      ? widget.session.view.accounts
            .where((account) => !account.deleted)
            .toList()
      : const [];

  /// 明细的日期默认落在今天与父计划期间之间的那一天。
  DateTime _todayIn(PlanBudgetNode node) {
    final today = planTreeDay(widget.session.now);
    if (today.isBefore(node.period.start)) return node.period.start;
    if (today.isAfter(node.period.end)) return node.period.end;
    return today;
  }
}
