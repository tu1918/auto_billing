// lib/ui/pages/plan_detail_page.dart
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/plan.dart';
import '../../application/usecases/plan_lifecycle.dart';
import '../../application/usecases/funding_allocation.dart';
import '../../application/usecases/planning.dart';
import '../../application/usecases/plan_budget.dart';
import '../../application/usecases/plan_semantics.dart';
import '../../core/money.dart';
import '../../domain/model/plan.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/funding_allocation.dart';
import '../../domain/model/planning.dart';
import '../../domain/model/plan_semantics.dart';
import '../account_tracking_scope.dart';
import '../theme/page_themes.dart';
import '../widgets/ledger_app_bar.dart';
import '../widgets/ledger_dropdown.dart';
import '../widgets/ledger_form_dialog.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/planning_entry_dialog.dart';
import '../widgets/funding_allocation_dialog.dart';
import 'plan_actual_transactions_page.dart';
import 'plan_funding_page.dart';

final class PlanDetailPage extends StatefulWidget {
  const PlanDetailPage({
    super.key,
    required this.session,
    required this.planId,
    this.onChanged,
    this.accountTrackingEnabled = true,
  });

  final LedgerSession session;
  final String planId;
  final VoidCallback? onChanged;
  final bool accountTrackingEnabled;

  @override
  State<PlanDetailPage> createState() => _PlanDetailPageState();
}

class _PlanDetailPageState extends State<PlanDetailPage> {
  bool get _accountTrackingEnabled => AccountTrackingScope.enabledOf(
    context,
    fallback:
        widget.accountTrackingEnabled &&
        widget.session.config.accountTrackingEnabled,
  );
  bool _busy = false;

  PlanUseCase get _usecase => PlanUseCase(session: widget.session);

  PlanLifecycleUseCase get _lifecycle =>
      PlanLifecycleUseCase(session: widget.session);

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      if (!mounted) return;
      setState(() {});
      widget.onChanged?.call();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('保存失败：$error')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _adjustSaved() async {
    final delta = await _showSavedDialog(context);
    if (delta == null) return;
    await _run(() {
      if (widget.session.planBudgetView.byId(widget.planId) != null) {
        return PlanSemanticsUseCase(session: widget.session)
            .adjustGoalSaved(nodeId: widget.planId, deltaCents: delta);
      }
      return _usecase.adjustSaved(planId: widget.planId, deltaCents: delta);
    });
  }

  Future<void> _arrangeFunding() async {
    if (!_accountTrackingEnabled) return;
    if (widget.session.planBudgetView.byId(widget.planId) != null) {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => PlanFundingPage(session: widget.session),
        ),
      );
      if (mounted) setState(() {});
      widget.onChanged?.call();
      return;
    }
    final budgets = widget.session.budgetNow.envelopes
        .where((envelope) => envelope.direction == PlanDirection.outflow)
        .toList();
    final input = await showFundingAllocationDialog(
      context,
      budgets: budgets,
      guidance: widget.session.spendingGuidance,
    );
    if (input == null) return;
    final now = widget.session.now;
    final today = DateTime(now.year, now.month, now.day);
    final planEnd = widget.session.planView
        .summaryById(widget.planId)
        ?.plan
        .spec
        .endAt;
    final budget = input.budget;
    await _run(
      () => FundingAllocationUseCase(session: widget.session).allocate(
        demandId: widget.planId,
        source: budget == null
            ? const FreeFundsSource()
            : SpendingAllowanceSource(budget.planId),
        amountCents: input.amountCents,
        startsOn: budget?.periodStart ?? today,
        endsOn:
            budget?.periodEnd ??
            (planEnd == null
                ? DateTime(today.year, today.month, today.day + 90)
                : DateTime(planEnd.year, planEnd.month, planEnd.day + 1)),
      ),
    );
  }

  void _openActualTransactions() {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => PlanActualTransactionsPage(
          session: widget.session,
          planId: widget.planId,
          planTitle:
              widget.session.planView
                  .summaryById(widget.planId)
                  ?.plan
                  .spec
                  .title ??
              '计划',
        ),
      ),
    );
  }

  Future<void> _close() async {
    final confirmed = await showLedgerDialog<bool>(
      context: context,
      builder: (dialogContext) => LedgerFormDialog(
        title: const Text('结束这个计划？'),
        confirmLabel: '结束',
        confirmKey: const ValueKey('plan-close-confirm'),
        onConfirm: () => Navigator.of(dialogContext).pop(true),
        child: const Text('结束后不再为它留存，也不再从日常预算让出；已发生的流水不受影响。'),
      ),
    );
    if (confirmed != true) return;
    await _run(() async {
      try {
        await _lifecycle.close(widget.planId);
      } on ArgumentError catch (error) {
        if (!mounted) return;
        // 还有未结成员：给出移出并结束的选择。
        final moveOut = await showLedgerDialog<bool>(
          context: context,
          builder: (dialogContext) => LedgerFormDialog(
            title: const Text('还有未结成员'),
            confirmLabel: '移出并结束',
            onConfirm: () => Navigator.of(dialogContext).pop(true),
            child: Text('$error\n未结的成员会回到未归组，周期规则照常运行。'),
          ),
        );
        if (moveOut == true) {
          await _lifecycle.close(
            widget.planId,
            mode: PlanCloseMode.moveOpenMembers,
          );
        }
        return;
      }
      if (mounted) Navigator.of(context).pop();
    });
  }

  Future<void> _setPaused(bool paused) => _run(() async {
    if (paused) {
      await _lifecycle.pause(widget.planId);
    } else {
      await _lifecycle.resume(widget.planId);
    }
    if (mounted) setState(() {});
  });

  Future<void> _delete() async {
    final confirmed = await showLedgerDialog<bool>(
      context: context,
      builder: (dialogContext) => LedgerFormDialog(
        title: const Text('删除这个计划？'),
        confirmLabel: '删除',
        confirmKey: const ValueKey('plan-delete-confirm'),
        onConfirm: () => Navigator.of(dialogContext).pop(true),
        child: Text(
          _accountTrackingEnabled
              ? '删除后这个计划不会再出现在列表里；真实流水、账户余额和已经结算的记录都保留。'
              : '删除后这个计划不会再出现在列表里；真实流水和已经结算的记录都保留。',
        ),
      ),
    );
    if (confirmed != true) return;
    await _run(() async {
      await _lifecycle.delete(widget.planId);
    });
    if (mounted && _busy == false) Navigator.of(context).pop();
  }

  Future<void> _skip(FutureFlow flow) => _run(() {
    final node = widget.session.planBudgetView.byId(flow.spec.id);
    if (node != null) {
      return PlanBudgetUseCase(
        session: widget.session,
      ).seal(SealPlanBudget(nodeId: node.id, effectiveOn: node.period.start));
    }
    return PlanningUseCase(session: widget.session)
        .skipFutureFlow(flow.spec.id);
  });

  Future<void> _cancel(FutureFlow flow) => _run(() {
    final node = widget.session.planBudgetView.byId(flow.spec.id);
    if (node != null) {
      return PlanBudgetUseCase(
        session: widget.session,
      ).seal(SealPlanBudget(nodeId: node.id, effectiveOn: widget.session.now));
    }
    return PlanningUseCase(session: widget.session)
        .cancelFutureFlow(flow.spec.id);
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final summary = widget.session.planView.summaryById(widget.planId);
    if (summary == null) {
      return const Scaffold(
        appBar: LedgerAppBar(title: Text('计划')),
        body: Center(child: Text('计划不存在')),
      );
    }
    final spec = summary.plan.spec;
    final funding = summary.funding;
    final members = widget.session.planning.flows
        .where((flow) => flow.planId == widget.planId)
        .toList();
    final allocations = widget.session.fundingAllocationStates
        .where((state) => state.allocation.demandId == widget.planId)
        .toList();

    return Scaffold(
      appBar: LedgerAppBar(title: Text(spec.title)),
      floatingActionButton: summary.plan.closed || summary.plan.paused
          ? null
          : FloatingActionButton.extended(
              key: const ValueKey('plan-member-add'),
              onPressed: _busy ? null : _addMember,
              icon: const Icon(Icons.add),
              label: const Text('添加成员'),
            ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 112),
        children: [
          LedgerGlassCard(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _line(
                    theme,
                    '所需总额',
                    '¥ ${Money(funding?.needCents ?? summary.totalOutCents)}',
                  ),
                  if (funding != null) ...[
                    _line(theme, '外部提供', '¥ ${Money(funding.externalCents)}'),
                    _line(theme, '其中已留存', '¥ ${Money(funding.savedCents)}'),
                    _line(
                      theme,
                      '建议月留（未自动安排）',
                      '¥ ${Money(funding.monthlyContributionCents)}',
                    ),
                    if (funding.expectedDate case final date?)
                      _line(theme, '预计达成', _dateText(date)),
                    if (funding.deadline case final deadline?)
                      _line(theme, '蓄水截止', _dateText(deadline)),
                  ],
                  for (final state in allocations) ...[
                    _line(theme, switch (state.allocation.source) {
                      SpendingAllowanceSource() => '已从消费预算安排',
                      FreeFundsSource() => '已预留资金',
                      ExpectedIncomeSource() => '已指定收入',
                    }, '¥ ${Money(state.allocation.amountCents)}'),
                    if (state.revokedFrom == null)
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          onPressed: _busy
                              ? null
                              : () => _run(
                                  () =>
                                      FundingAllocationUseCase(
                                        session: widget.session,
                                      ).revoke(
                                        state.allocation.id,
                                        effectiveFrom: widget.session.now,
                                      ),
                                ),
                          child: const Text('收回这项安排'),
                        ),
                      ),
                  ],
                  if (summary.netCurve case final curve?) ...[
                    _line(
                      theme,
                      '计划净额最低',
                      '¥ ${Money(curve.minCents)}（${_dateText(curve.minAt)}）',
                    ),
                    _line(theme, '计划期末净额', '¥ ${Money(curve.endingCents)}'),
                  ],
                  if (summary.collectedExpenseCents > 0)
                    _line(
                      theme,
                      '期间内实际支出',
                      '¥ ${Money(summary.actualSpentCents)}',
                    ),
                  if (spec.accumulates &&
                      !summary.plan.closed &&
                      !summary.plan.paused) ...[
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      children: [
                        OutlinedButton.icon(
                          key: const ValueKey('plan-adjust-saved'),
                          onPressed: _busy ? null : _adjustSaved,
                          icon: const Icon(Icons.savings_outlined),
                          label: const Text('记一笔留存'),
                        ),
                      ],
                    ),
                  ],
                  if (_accountTrackingEnabled &&
                      !summary.plan.closed &&
                      !summary.plan.paused) ...[
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      key: const ValueKey('plan-arrange-funding'),
                      onPressed: _busy ? null : _arrangeFunding,
                      icon: const Icon(Icons.account_balance_wallet_outlined),
                      label: const Text('安排资金'),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const ValueKey('plan-actual-transactions'),
            onPressed: _openActualTransactions,
            icon: const Icon(Icons.receipt_long_outlined),
            label: const Text('实际收支明细'),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 20),
            child: Text('成员', style: theme.textTheme.titleSmall),
          ),
          const SizedBox(height: 8),
          if (members.isEmpty)
            Text(
              '还没有成员。点「添加成员」加入预计支出、收入或周期规则。',
              style: theme.textTheme.bodySmall,
            ),
          for (final flow in members)
            _MemberRow(
              flow: flow,
              session: widget.session,
              onSkip: _skip,
              onCancel: _cancel,
              onMoveOut: summary.plan.closed
                  ? null
                  : () => _run(() {
                      if (widget.session.planBudgetView.byId(flow.spec.id) !=
                          null) {
                        return PlanBudgetUseCase(session: widget.session).move(
                          MovePlanBudget(
                            nodeId: flow.spec.id,
                            newParentId: null,
                            effectiveOn: widget.session.now,
                          ),
                        );
                      }
                      return flow.spec.sourceRuleId != null
                          ? _usecase.moveRecurringRule(flow.spec.sourceRuleId!)
                          : _usecase.moveFutureFlow(flow.spec.id);
                    }),
            ),
          const SizedBox(height: 20),
          if (!summary.plan.closed)
            OutlinedButton.icon(
              key: const ValueKey('plan-detail-pause'),
              onPressed: _busy ? null : () => _setPaused(!summary.plan.paused),
              icon: Icon(
                summary.plan.paused
                    ? Icons.play_circle_outline
                    : Icons.pause_circle_outline,
              ),
              label: Text(summary.plan.paused ? '启动计划' : '暂停计划'),
            ),
          if (!summary.plan.closed) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              key: const ValueKey('plan-detail-close'),
              onPressed: _busy ? null : _close,
              icon: const Icon(Icons.flag_outlined),
              label: const Text('结束计划'),
            ),
          ],
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const ValueKey('plan-detail-delete'),
            onPressed: _busy ? null : _delete,
            icon: const Icon(Icons.delete_outline),
            label: const Text('删除计划'),
            style: OutlinedButton.styleFrom(
              foregroundColor: theme.colorScheme.error,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _addMember() async {
    final input = await showPlanningEntryDialog(
      context,
      view: widget.session.view,
      now: widget.session.now,
      accountTrackingEnabled: _accountTrackingEnabled,
    );
    if (input == null) return;
    await _run(() async {
      final parent = widget.session.planBudgetView.byId(widget.planId);
      if (parent != null) {
        if (input.repeat) {
          throw ArgumentError('统一专项目标暂不能把周期规则作为子项');
        }
        final matches = parent.direction == PlanBudgetDirection.outflow
            ? input.kind == PlanKind.expense
            : input.kind == PlanKind.income;
        if (!matches) throw ArgumentError('成员方向必须与专项目标一致');
        final own = widget.session.planBudgetView.ownAmountAt(parent.id);
        final deficit =
            input.amountCents -
            widget.session.planBudgetView.availableAt(parent.id);
        final reduceOwn = deficit <= 0 ? 0 : (deficit < own ? deficit : own);
        if (reduceOwn > 0) {
          await PlanBudgetUseCase(session: widget.session).setOwnShare(
            SetPlanBudgetOwnShare(
              nodeId: parent.id,
              ownAmountCents: own - reduceOwn,
              effectiveOn: widget.session.now,
            ),
          );
        }
        final day = DateTime(
          input.firstDueAt.year,
          input.firstDueAt.month,
          input.firstDueAt.day,
        );
        final end = DateTime(day.year, day.month, day.day + input.windowDays);
        await PlanBudgetUseCase(session: widget.session).create(
          CreatePlanBudget(
            parentId: parent.id,
            title: input.title,
            direction: parent.direction,
            amountCents: input.amountCents,
            period: PlanBudgetPeriod(start: day, end: end),
            projection: input.windowDays == 0
                ? PlanBudgetByDayProjection(
                    entries: [
                      PlanBudgetAmountOnDay(
                        day: day,
                        amountCents: input.amountCents,
                      ),
                    ],
                  )
                : const PlanBudgetStraightLineProjection(),
            fundFromAncestors: true,
          ),
        );
        await PlanSemanticsUseCase(session: widget.session).configure(
          ConfigurePlanSemantics(
            nodeId: widget.session.planBudgetView.childrenOf(parent.id).last.id,
            categoryId: input.categoryId,
            preferredAccountId: input.accountId,
            commitment: input.committed
                ? CommitmentKind.committed
                : CommitmentKind.discretionary,
            usage: PlanUsage.detail,
          ),
        );
        return;
      }
      final usecase = PlanningUseCase(session: widget.session);
      if (input.repeat) {
        await usecase.createRecurring(
          kind: input.kind,
          title: input.title,
          amountCents: input.amountCents,
          firstDueAt: input.firstDueAt,
          recurrence: input.recurrence,
          endDate: input.endDate,
          categoryId: input.categoryId,
          accountId: input.accountId,
          fromAccountId: input.fromAccountId,
          toAccountId: input.toAccountId,
          advanceId: input.advanceId,
          principalCents: input.principalCents,
          planId: widget.planId,
          commitment: input.committed
              ? CommitmentKind.committed
              : CommitmentKind.discretionary,
        );
      } else {
        await usecase.addFutureFlow(
          kind: input.kind,
          title: input.title,
          amountCents: input.amountCents,
          expectedAt: input.firstDueAt,
          windowDays: input.windowDays,
          categoryId: input.categoryId,
          accountId: input.accountId,
          fromAccountId: input.fromAccountId,
          toAccountId: input.toAccountId,
          advanceId: input.advanceId,
          principalCents: input.principalCents,
          planId: widget.planId,
          commitment: input.committed
              ? CommitmentKind.committed
              : CommitmentKind.discretionary,
        );
      }
    });
  }
}

Widget _line(ThemeData theme, String label, String value) => Padding(
  padding: const EdgeInsets.symmetric(vertical: 2),
  child: Row(
    children: [
      Expanded(child: Text(label, style: theme.textTheme.bodyMedium)),
      Text(
        value,
        style: theme.textTheme.bodyMedium?.copyWith(
          fontWeight: FontWeight.w600,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    ],
  ),
);

Future<int?> _showSavedDialog(BuildContext context) => showLedgerDialog<int>(
  context: context,
  builder: (_) => const _SavedDialog(),
);

class _SavedDialog extends StatefulWidget {
  const _SavedDialog();

  @override
  State<_SavedDialog> createState() => _SavedDialogState();
}

class _SavedDialogState extends State<_SavedDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final money = Money.tryParse(_controller.text);
    if (money == null || money.cents == 0) return;
    Navigator.of(context).pop(money.cents);
  }

  @override
  Widget build(BuildContext context) {
    return LedgerFormDialog(
      title: const Text('记一笔留存'),
      confirmLabel: '保存',
      confirmKey: const ValueKey('plan-saved-save'),
      onConfirm: _submit,
      contentWidth: 400,
      child: TextFormField(
        key: const ValueKey('plan-saved-amount'),
        controller: _controller,
        autofocus: true,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: const InputDecoration(
          labelText: '留存金额（调出填负数）',
          prefixText: '¥ ',
        ),
      ),
    );
  }
}

class _MemberRow extends StatelessWidget {
  const _MemberRow({
    required this.flow,
    required this.session,
    required this.onSkip,
    required this.onCancel,
    required this.onMoveOut,
  });

  final FutureFlow flow;
  final LedgerSession session;
  final Future<void> Function(FutureFlow flow) onSkip;
  final Future<void> Function(FutureFlow flow) onCancel;
  final Future<void> Function()? onMoveOut;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final spec = flow.spec;
    final at = spec.expectedAt ?? spec.expectedWindow?.from;
    final open =
        flow.state == FutureFlowState.planned ||
        flow.state == FutureFlowState.due ||
        flow.state == FutureFlowState.overdue ||
        flow.state == FutureFlowState.partiallySettled;
    final neutral = spec.kind == PlanKind.transfer || spec.kind.isAdvance;
    final income = spec.direction == PlanDirection.inflow;
    final color = neutral
        ? theme.colorScheme.onSurface
        : income
        ? theme.colorScheme.primary
        : theme.colorScheme.error;
    return ListTile(
      key: ValueKey('plan-member:${spec.id}'),
      title: Text(spec.title),
      subtitle: Text(
        [at == null ? '日期未定' : _dateText(at), _stateLabel(flow)].join('\n'),
      ),
      isThreeLine: false,
      trailing: Wrap(
        spacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            '¥ ${Money(spec.amount.expectedCents)}',
            style: theme.textTheme.titleSmall?.copyWith(color: color),
          ),
          if (onMoveOut != null)
            LedgerPopupMenu<String>(
              key: ValueKey('plan-member-menu:${spec.id}'),
              enabled: open,
              onSelected: (value) {
                if (value == 'skip') onSkip(flow);
                if (value == 'cancel') onCancel(flow);
                if (value == 'move-out') onMoveOut!();
              },
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'skip', child: Text('跳过')),
                const PopupMenuItem(value: 'cancel', child: Text('取消')),
                PopupMenuItem(
                  value: 'move-out',
                  child: Text(spec.sourceRuleId != null ? '整条规则移出计划' : '移出计划'),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

String _stateLabel(FutureFlow flow) => switch (flow.state) {
  FutureFlowState.planned => '计划中',
  FutureFlowState.due => '到期',
  FutureFlowState.overdue => '待确认',
  FutureFlowState.partiallySettled => '部分结算',
  FutureFlowState.settled => '已结算',
  FutureFlowState.skipped => '已跳过',
  FutureFlowState.cancelled => '已取消',
  FutureFlowState.superseded => '已被新排期替代',
};

String _dateText(DateTime value) =>
    '${value.year}-${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';
