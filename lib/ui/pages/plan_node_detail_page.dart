// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';

import '../../application/queries/plan_actual_transactions.dart';
import '../../application/session/ledger_session.dart';
import '../account_tracking_scope.dart';
import '../../application/usecases/plan_budget.dart';
import '../../application/usecases/plan_funding.dart';
import '../../application/usecases/plan_saving.dart';
import '../../domain/derive_plan_saving.dart';
import '../../core/money.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/plan_saving.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/plan_funding.dart';
import '../../domain/model/plan_semantics.dart';
import '../../domain/model/planning.dart';
import '../planning/plan_editor_route.dart';
import '../theme/page_themes.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/ledger_form_dialog.dart';
import '../widgets/ledger_page_shell.dart';
import '../widgets/page_toolbar.dart';
import '../widgets/plan_settlement_link.dart';
import '../adapters/plan_lifecycle_adapter.dart';
import '../adapters/plan_tree_adapter.dart';
import '../widgets/plan_tree_dialogs.dart';
import '../widgets/saving_deposit_dialog.dart';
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

  @override
  void initState() {
    super.initState();
    if (_semantics?.savingAuto ?? false) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _runAutoSave());
    }
  }

  Future<void> _runAutoSave() async {
    try {
      final created = await PlanSavingUseCase(session: widget.session)
          .autoSaveDue(goalId: widget.nodeId);
      if (!mounted) return;
      if (created > 0) {
        setState(() {});
        widget.onChanged?.call();
      }
    } catch (_) {
      // 自动攒失败不打断详情页打开。
    }
  }

  Future<void> _depositOne() async {
    final ok = await showSavingDepositDialog(
      context,
      session: widget.session,
      goalId: widget.nodeId,
    );
    if (!ok || !mounted) return;
    setState(() {});
    widget.onChanged?.call();
  }

  /// 攒钱计划：已攒、每月攒、来源与「攒一笔」，下面单独一张卡看攒钱流水详情。
  Widget _savingCard(ThemeData theme, PlanSemantics semantics, bool closed) {
    final saved = widget.session.planSavingLedger.savedCentsOf(widget.nodeId);
    final records = widget.session.planSavingLedger.recordsOf(widget.nodeId);
    final sources = semantics.savingSourceBudgets;
    final titles = {
      for (final item in widget.session.planBudgetView.nodes)
        item.id: item.title,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LedgerGlassCard(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('攒钱进度', style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                Text(
                  '已攒 ¥ ${Money(saved)}',
                  key: const ValueKey('plan-node-saved'),
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (semantics.periodicSaveCents case final monthly?) ...[
                  const SizedBox(height: 4),
                  Text(
                    '每月攒 ¥ ${Money(monthly)}'
                    '${semantics.savingAuto ? ' · 每月自动攒' : ''}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
                if (sources.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    '每月从 ${sources.entries.map((entry) => '「${titles[entry.key] ?? '计划'}」¥ ${Money(entry.value)}').join('、')} 占用',
                    key: const ValueKey('plan-node-saving-sources'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
                if (!closed) ...[
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    key: const ValueKey('plan-save-one'),
                    onPressed: _busy ? null : _depositOne,
                    icon: const Icon(Icons.savings_outlined),
                    label: const Text('攒一笔'),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        LedgerGlassCard(
          key: const ValueKey('plan-node-saving-records'),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text('攒钱流水', style: theme.textTheme.titleMedium),
                    const Spacer(),
                    Text(
                      '${records.length} 笔',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (records.isEmpty)
                  Text(
                    '还没有攒钱流水。攒一笔或每月自动攒后会出现在这里。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  )
                else
                  for (final record in records)
                    Padding(
                      key: ValueKey('plan-saving-record-${record.id}'),
                      padding: const EdgeInsets.only(top: 8),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${_date(record.occurredOn)} · '
                                  '${_savingTriggerLabel(record.trigger)}',
                                  style: theme.textTheme.bodyMedium,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  [
                                    _savingSourceText(titles, record.source),
                                    if (record.note != null &&
                                        record.note!.isNotEmpty)
                                      record.note!,
                                  ].join(' · '),
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '${record.isDeposit ? '+' : '−'}¥ ${Money(record.amountCents)}',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  String _savingTriggerLabel(PlanSavingTrigger trigger) => switch (trigger) {
    PlanSavingTrigger.auto => '自动攒',
    PlanSavingTrigger.opening => '期初留存',
    PlanSavingTrigger.manual => '手动',
  };

  /// 攒钱流水来源：从支出计划预算占用的，带上来源计划名称。
  String _savingSourceText(
    Map<String, String> titles,
    PlanSavingSource source,
  ) {
    if (source.kind == PlanSavingSourceKind.budget) {
      final refId = source.refId;
      final title = refId == null ? null : titles[refId];
      return title == null ? '支出预算（已结束）' : '从「$title」预算占用';
    }
    return planSavingSourceLabel(source);
  }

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

  /// 编辑收在右上角「更多操作 → 编辑」里：攒钱计划走攒钱编辑器，顶层支出
  /// 预算 / 支出目标走支出计划编辑器。
  Future<void> _edit() async {
    final node = _node;
    if (node == null) return;
    final editor = planEditorPageForNode(
      session: widget.session,
      node: node,
      onChanged: widget.onChanged,
    );
    if (editor == null) return;
    await Navigator.of(context)
        .push<bool>(MaterialPageRoute<bool>(builder: (_) => editor));
    if (!mounted) return;
    setState(() {});
    widget.onChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final node = _node;
    if (node == null) {
      return LedgerPageShell(
        title: '计划详情',
        body: (context, contentTopInset) => Center(
          child: Text(
            '这个计划已经不存在。',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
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
    final linkedTxns = PlanActualTxnQuery(session: widget.session)(node.id);
    final canEdit = planNodeHasEditor(widget.session, node);
    return LedgerPageShell(
      key: const ValueKey('plan-node-detail-page'),
      title: node.title,
      toolbar: canEdit
          ? PageToolbar(
              id: 'plan-node-toolbar',
              pinned: const [],
              menuActions: [
                PageToolMenuItem(
                  key: const ValueKey('plan-node-edit'),
                  label: '编辑',
                  icon: Icons.edit_outlined,
                  enabled: !_busy,
                  onTap: _edit,
                ),
              ],
              onAction: (_) {},
            )
          : null,
      body: (context, contentTopInset) => ListView(
        padding: EdgeInsets.fromLTRB(
          20,
          contentTopInset + 12,
          20,
          LedgerPageShell.bottomInsetOf(context),
        ),
        children: [
          LedgerGlassCard(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${semantics?.usage == PlanUsage.budget && node.direction == PlanBudgetDirection.inflow && node.parentId == null
                        ? '收入目标'
                        : node.direction == PlanBudgetDirection.inflow
                        ? '收入计划'
                        : '支出计划'} · '
                    '${_periodLabel(node.period)}',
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
          if (incomePlan && semantics?.usage == PlanUsage.goal) ...[
            const SizedBox(height: 12),
            _savingCard(theme, semantics!, closed),
          ],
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
          if (!incomePlan) ...[
            const SizedBox(height: 12),
            _linkedTransactionsCard(theme, linkedTxns),
          ],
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
                        subtitle: Text(_periodLabel(child.period)),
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
                      ? (semantics?.usage == PlanUsage.budget &&
                                node.parentId == null
                            ? '记一笔收入并归属'
                            : '记一笔到账')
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
              child: const Text('修改名称、金额与时间'),
            ),
            const SizedBox(height: 8),
            TextButton(
              key: const ValueKey('plan-node-seal'),
              onPressed: _busy ? null : _seal,
              child: const Text('封存这个计划'),
            ),
          ] else ...[
            FilledButton(
              key: const ValueKey('plan-node-reopen'),
              onPressed: _busy ? null : _reopen,
              child: const Text('重新启用'),
            ),
          ],
          const SizedBox(height: 8),
          TextButton(
            key: const ValueKey('plan-node-delete'),
            onPressed: _busy ? null : _delete,
            child: const Text('删除这个计划'),
          ),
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

  /// 支出预算 / 支出计划详情直接看关联流水，不必先跳去独立页。
  Widget _linkedTransactionsCard(ThemeData theme, List<Txn> txns) {
    final accountNames = {
      for (final account in widget.session.view.accounts)
        account.id: account.displayName,
    };
    return LedgerGlassCard(
      key: const ValueKey('plan-node-linked-transactions'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text('关联流水', style: theme.textTheme.titleMedium),
                const Spacer(),
                Text(
                  '${txns.length} 笔',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (txns.isEmpty)
              Text(
                '还没有关联流水。记一笔、关联已有流水或导入账单后会出现在这里。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              )
            else
              for (final txn in txns)
                Padding(
                  key: ValueKey('plan-node-linked-txn-${txn.id}'),
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              txn.displayTitle.isEmpty
                                  ? '这笔流水'
                                  : txn.displayTitle,
                              style: theme.textTheme.bodyMedium,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              [
                                _date(txn.occurredAt),
                                if (accountNames[txn.accountId] != null)
                                  accountNames[txn.accountId]!,
                                if (txn.description.isNotEmpty &&
                                    txn.description != txn.displayTitle)
                                  txn.description,
                                if (txn.counterparty.isNotEmpty &&
                                    txn.counterparty != txn.displayTitle)
                                  txn.counterparty,
                              ].join(' · '),
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${txn.direction == Direction.inflow ? '+' : '-'}¥ ${Money(txn.amountCents)}',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
          ],
        ),
      ),
    );
  }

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

  String _periodLabel(PlanBudgetPeriod period) => period.end == null
      ? '${_date(period.start)} 起'
      : '${_date(period.start)} – ${_date(period.end!)}';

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
    final semantics = _semantics;
    final detail = semantics?.usage == PlanUsage.detail;
    final input = await showDialog<_PlanNodeRevision>(
      context: context,
      builder: (_) => _RevisePlanNodeDialog(node: node, detail: detail),
    );
    if (input == null) return;
    await _run(() async {
      if (detail) {
        // 明细是一笔：日期改写走明细自己的修订，逐日投影跟着那一天重排。
        await revisePlanDetail(
          session: widget.session,
          nodeId: node.id,
          title: input.title,
          amountCents: input.amountCents,
          date: input.start,
          categoryId: semantics?.categoryId,
          preferredAccountId: semantics?.preferredAccountId,
        );
        return;
      }
      final period = PlanBudgetPeriod(start: input.start, end: input.end);
      final own = widget.session.planBudgetView.ownAmountAt(node.id);
      await PlanBudgetUseCase(session: widget.session).revise(
        RevisePlanBudget(
          nodeId: node.id,
          title: input.title,
          amountCents: input.amountCents,
          period: period,
          projection: _projectionForPeriod(node.projection, period, own),
        ),
      );
    });
  }

  /// 逐日投影是按旧期间排的：期间改了要跟着重排，否则投影日期会落在期间外。
  /// 单日投影改到另一天就重建那一天的那一条；改成多天或长期就退回平摊。
  PlanBudgetProjection? _projectionForPeriod(
    PlanBudgetProjection? projection,
    PlanBudgetPeriod period,
    int ownCents,
  ) {
    if (projection is! PlanBudgetByDayProjection) return projection;
    final end = period.end;
    if (end == null || period.start != end) {
      return const PlanBudgetStraightLineProjection();
    }
    return PlanBudgetByDayProjection(
      entries: [
        if (ownCents > 0)
          PlanBudgetAmountOnDay(day: period.start, amountCents: ownCents),
      ],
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

  Future<void> _reopen() async {
    await _run(
      () => reopenPlanNode(session: widget.session, nodeId: widget.nodeId),
    );
  }

  Future<void> _delete() async {
    final node = _node;
    if (node == null) return;
    final confirmed = await showLedgerDialog<bool>(
      context: context,
      builder: (dialogContext) => LedgerFormDialog(
        title: const Text('删除这个计划？'),
        confirmLabel: '删除',
        destructive: true,
        onConfirm: () => Navigator.of(dialogContext).pop(true),
        child: const Text('计划连同子计划与明细会从列表移除；已经发生的流水不会变化。'),
      ),
    );
    if (confirmed != true) return;
    await _run(() async {
      await deletePlanNode(session: widget.session, nodeId: node.id);
      if (mounted) Navigator.of(context).pop(true);
    });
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
    final end = node.period.end;
    if (end != null && today.isAfter(end)) return end;
    return today;
  }
}

final class _PlanNodeRevision {
  const _PlanNodeRevision({
    required this.title,
    required this.amountCents,
    required this.start,
    required this.end,
  });

  final String title;
  final int amountCents;
  final DateTime start;
  final DateTime? end;
}

/// 修改计划节点：名称、金额与时间。
///
/// 开始日必须有值，可以往前选；结束日可以留空（不设结束日 = 长期）。
/// 明细本身只有一天，只给一个日期字段。
class _RevisePlanNodeDialog extends StatefulWidget {
  const _RevisePlanNodeDialog({required this.node, required this.detail});

  final PlanBudgetNode node;
  final bool detail;

  @override
  State<_RevisePlanNodeDialog> createState() => _RevisePlanNodeDialogState();
}

class _RevisePlanNodeDialogState extends State<_RevisePlanNodeDialog> {
  late final TextEditingController _titleController = TextEditingController(
    text: widget.node.title,
  );
  late final TextEditingController _amountController = TextEditingController(
    text: (widget.node.amountCents / 100).toStringAsFixed(2),
  );
  late final TextEditingController _dateController = TextEditingController(
    text: _planDayText(widget.node.period.start),
  );
  late DateTime _start = widget.node.period.start;
  late DateTime? _end = widget.node.period.end;

  @override
  void dispose() {
    _titleController.dispose();
    _amountController.dispose();
    _dateController.dispose();
    super.dispose();
  }

  Future<void> _pickStart() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _start,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      helpText: widget.detail ? '选择日期' : '选择开始日',
    );
    if (picked == null) return;
    setState(() {
      _start = _planDayOf(picked);
      _dateController.text = _planDayText(_start);
      final end = _end;
      if (end != null && end.isBefore(_start)) _end = _start;
    });
  }

  Future<void> _pickEnd() async {
    final end = _end;
    final picked = await showDatePicker(
      context: context,
      initialDate: end == null || end.isBefore(_start) ? _start : end,
      firstDate: _start,
      lastDate: DateTime(2100),
      helpText: '选择结束日',
    );
    if (picked == null) return;
    setState(() => _end = _planDayOf(picked));
  }

  void _clearEnd() => setState(() => _end = null);

  void _submit() {
    final title = _titleController.text.trim();
    final cents = (double.tryParse(_amountController.text.trim()) ?? 0) * 100;
    if (title.isEmpty || cents <= 0) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('请填写名称和大于 0 的金额')));
      return;
    }
    Navigator.of(context).pop(
      _PlanNodeRevision(
        title: title,
        amountCents: cents.round(),
        start: _start,
        end: widget.detail ? _start : _end,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LedgerFormDialog(
      title: const Text('修改计划'),
      confirmLabel: '保存',
      confirmKey: const ValueKey('plan-node-revise-confirm'),
      onConfirm: _submit,
      contentWidth: 360,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const ValueKey('plan-node-revise-title'),
            controller: _titleController,
            decoration: const InputDecoration(labelText: '名称'),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('plan-node-revise-amount'),
            controller: _amountController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: '金额（元）'),
          ),
          const SizedBox(height: 12),
          if (widget.detail)
            TextField(
              key: const ValueKey('plan-node-revise-date'),
              controller: _dateController,
              readOnly: true,
              onTap: _pickStart,
              decoration: const InputDecoration(
                labelText: '日期',
                suffixIcon: Icon(Icons.calendar_today_outlined),
              ),
            )
          else
            Row(
              children: [
                Expanded(
                  child: TextButton(
                    key: const ValueKey('plan-node-revise-start'),
                    onPressed: _pickStart,
                    child: Text('开始 ${_planDayText(_start)}'),
                  ),
                ),
                Expanded(
                  child: TextButton(
                    key: const ValueKey('plan-node-revise-end'),
                    onPressed: _pickEnd,
                    child: Text(
                      _end == null ? '不设结束日' : '结束 ${_planDayText(_end!)}',
                    ),
                  ),
                ),
                if (_end != null)
                  IconButton(
                    key: const ValueKey('plan-node-revise-end-clear'),
                    tooltip: '清除结束日',
                    onPressed: _clearEnd,
                    icon: const Icon(Icons.close, size: 18),
                  ),
              ],
            ),
          if (!widget.detail && _end == null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '不设结束日表示长期有效，不按剩余天数计算日均。',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

DateTime _planDayOf(DateTime value) =>
    DateTime(value.year, value.month, value.day);

String _planDayText(DateTime value) =>
    '${value.year}.${value.month.toString().padLeft(2, '0')}.'
    '${value.day.toString().padLeft(2, '0')}';
