// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/advances.dart';
import '../../application/usecases/plan.dart';
import '../../application/usecases/planning.dart';
import '../../core/money.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/planning.dart';
import '../../domain/rules/plan_match.dart';
import '../theme/page_themes.dart';
import '../widgets/ledger_app_bar.dart';
import '../widgets/settle_open_item_dialog.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/move_to_plan_sheet.dart';
import '../widgets/planning_entry_dialog.dart';
import '../widgets/ledger_dropdown.dart';
import '../widgets/ledger_form_dialog.dart';

final class PlanningPage extends StatefulWidget {
  const PlanningPage({
    super.key,
    required this.session,
    this.onChanged,
    this.accountTrackingEnabled = true,
  });

  final LedgerSession session;
  final VoidCallback? onChanged;
  final bool accountTrackingEnabled;

  @override
  State<PlanningPage> createState() => _PlanningPageState();
}

class _PlanningPageState extends State<PlanningPage> {
  bool _busy = false;

  PlanningUseCase get _usecase => PlanningUseCase(session: widget.session);

  Future<void> _add() async {
    final input = await showPlanningEntryDialog(
      context,
      view: widget.session.view,
      now: widget.session.now,
      accountTrackingEnabled: widget.accountTrackingEnabled,
    );
    if (input == null) return;
    await _run(() async {
      if (input.repeat) {
        await _usecase.createRecurring(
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
        );
      } else {
        await _usecase.addFutureFlow(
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
          commitment: input.committed
              ? CommitmentKind.committed
              : CommitmentKind.discretionary,
        );
      }
    });
  }

  Future<void> _skip(FutureFlow flow) =>
      _run(() => _usecase.skipFutureFlow(flow.spec.id));

  Future<void> _cancel(FutureFlow flow) =>
      _run(() => _usecase.cancelFutureFlow(flow.spec.id));

  /// 未排期往来的记收回 / 记还款：与待收页同一个对话框与用例。
  Future<void> _settleBorrow(Borrow borrow) async {
    final amount = await showSettleOpenItemDialog(context, borrow: borrow);
    if (amount == null) return;
    await _run(
      () =>
          AdvanceUseCase(session: widget.session)
              .settle(borrowId: borrow.id, amountCents: amount),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(borrow.isPayable ? '已记还款' : '已记收回')));
  }

  Future<void> _cancelBorrow(Borrow borrow) =>
      _run(() => AdvanceUseCase(session: widget.session).cancel(borrow.id));

  Future<void> _chooseSettlement(FutureFlow flow) async {
    final candidates = settlementCandidates(
      flow: flow,
      txns: widget.session.view.txns,
      groups: widget.session.view.groups,
    );
    if (candidates.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('没有匹配的真实流水')));
      return;
    }
    final choice = await showLedgerModalBottomSheet<_SettlementChoice>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (_) => _SettlementSheet(
        flow: flow,
        candidates: candidates,
        session: widget.session,
      ),
    );
    if (choice == null) return;
    if (!mounted) return;
    // 往来归还的关联等于一次还款，写了 BorrowRepaid 后不能撤销：
    // 确认框里写明欠条未结金额会从多少变成多少。
    final advanceId = flow.spec.advanceId;
    if (advanceId != null) {
      final borrow = widget.session.view.borrows
          .where((item) => item.id == advanceId)
          .firstOrNull;
      if (borrow != null) {
        final principal = flow.spec.principalOf(flow.spec.amount.expectedCents);
        final confirmed = await showLedgerDialog<bool>(
          context: context,
          builder: (dialogContext) => LedgerFormDialog(
            title: const Text('确认归还关联'),
            confirmLabel: '确认关联',
            onConfirm: () => Navigator.of(dialogContext).pop(true),
            child: Text(
              '将同时记一笔还款 ¥ ${Money(principal)}，'
              '欠条未结金额从 ¥ ${Money(borrow.outstandingCents)} '
              '变为 ¥ ${Money((borrow.outstandingCents - principal) < 0 ? 0 : borrow.outstandingCents - principal)}，'
              '关联后不能撤销。',
            ),
          ),
        );
        if (confirmed != true) return;
      }
    }
    await _run(
      () => _usecase.linkSettlement(
        futureFlowId: flow.spec.id,
        txnId: choice.txnId,
        amountCents: advanceId != null
            ? flow.spec.amount.expectedCents
            : choice.amountCents,
      ),
    );
  }

  Future<void> _moveToPlan(FutureFlow flow) async {
    final openPlans = [
      for (final plan in widget.session.planning.plans)
        if (!plan.closed) plan,
    ];
    if (openPlans.isEmpty) return;
    final targetId = await showMoveToPlanSheet(context, openPlans: openPlans);
    if (targetId == null) return;
    final plans = PlanUseCase(session: widget.session);
    await _run(
      () => flow.spec.sourceRuleId != null
          ? plans.moveRecurringRule(flow.spec.sourceRuleId!, planId: targetId)
          : plans.moveFutureFlow(flow.spec.id, planId: targetId),
    );
  }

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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final now = widget.session.now;
    final end = DateTime(now.year, now.month, now.day + 30);
    final forecast = widget.session.forecast(now, end);
    final planning = widget.session.planning;
    final upcoming = planning.flows
        .where(
          (flow) =>
              flow.planId == null &&
              _openStates.contains(flow.state) &&
              flow.state != FutureFlowState.overdue &&
              _scheduledAt(flow.spec) != null,
        )
        .toList();
    // 到了该确认的时候：首日已过、末日也过了仍未结清。
    final overdue = planning.flows
        .where((flow) => flow.state == FutureFlowState.overdue)
        .toList();
    final unknown = planning.flows
        .where(
          (flow) =>
              _openStates.contains(flow.state) &&
              flow.state != FutureFlowState.overdue &&
              _scheduledAt(flow.spec) == null,
        )
        .toList();
    final closed = planning.flows
        .where(
          (flow) => flow.planId == null && !_openStates.contains(flow.state),
        )
        .toList();
    // 没挂期次、也没填到期日的未结往来：进不了时间窗，单独成桶，
    // 显示为没有具体的结清时间。
    final unscheduled = planning.unscheduledBorrows(
      widget.session.view.borrows,
    );
    final minimum = !widget.accountTrackingEnabled || forecast.accounts.isEmpty
        ? null
        : forecast.accounts.reduce(
            (a, b) => a.minimumBalanceCents <= b.minimumBalanceCents ? a : b,
          );
    final minimumName = minimum == null
        ? '暂无账户'
        : widget.session.view.accounts
                  .where((account) => account.id == minimum.accountId)
                  .firstOrNull
                  ?.displayName ??
              minimum.accountId.replaceFirst('acct:', '');

    return Scaffold(
      appBar: LedgerAppBar(
        title: const Text('规划'),
        actions: [
          IconButton(
            key: const ValueKey('planning-add'),
            tooltip: '添加规划',
            onPressed: _busy ? null : _add,
            icon: const Icon(Icons.add),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: [
          LedgerGlassCard(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('未来 30 天', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: _SummaryValue(
                          label: '预计收入',
                          value: '¥ ${Money(forecast.expectedIncomeCents)}',
                          color: theme.colorScheme.primary,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _SummaryValue(
                          label: '预计支出',
                          value: '¥ ${Money(forecast.expectedExpenseCents)}',
                          color: theme.colorScheme.error,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: _SummaryValue(
                          label: '资金转移',
                          value: '¥ ${Money(forecast.expectedTransferCents)}',
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _SummaryValue(
                          label: '归还本金',
                          value: '¥ ${Money(forecast.expectedRepaymentCents)}',
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '日期未定：${unknown.length} 笔'
                    ' · 收入 ¥ ${Money(forecast.unplacedIncomeCents)}'
                    ' / 支出 ¥ ${Money(forecast.unplacedExpenseCents)}',
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 6),
                  if (widget.accountTrackingEnabled)
                    Text(
                      minimum == null
                          ? '暂无账户预测'
                          : '最低余额：$minimumName '
                                '¥ ${Money(minimum.minimumBalanceCents)}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color:
                            minimum != null && minimum.minimumBalanceCents < 0
                            ? theme.colorScheme.error
                            : theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
          ),
          _FlowSection(
            title: '即将发生',
            empty: '暂无有日期的未来收支',
            flows: upcoming,
            session: widget.session,
            onSkip: _skip,
            onCancel: _cancel,
            onLink: _chooseSettlement,
            onMove: _moveToPlan,
          ),
          _FlowSection(
            title: '待确认',
            empty: '暂无待确认项目',
            flows: overdue,
            session: widget.session,
            onSkip: _skip,
            onCancel: _cancel,
            onLink: _chooseSettlement,
            onMove: _moveToPlan,
          ),
          _FlowSection(
            title: '日期未定',
            empty: '暂无日期未定的项目',
            flows: unknown,
            session: widget.session,
            onSkip: _skip,
            onCancel: _cancel,
            onLink: _chooseSettlement,
            onMove: _moveToPlan,
          ),
          _BorrowSection(
            title: '未排期往来',
            empty: '暂无未排期的往来',
            borrows: unscheduled,
            onSettle: _settleBorrow,
            onCancel: _cancelBorrow,
          ),
          _FlowSection(
            title: '已结算 / 已跳过',
            empty: '暂无已结束项目',
            flows: closed,
            session: widget.session,
            onSkip: _skip,
            onCancel: _cancel,
            onLink: _chooseSettlement,
            onMove: _moveToPlan,
          ),
        ],
      ),
    );
  }
}

const _openStates = {
  FutureFlowState.planned,
  FutureFlowState.due,
  FutureFlowState.overdue,
  FutureFlowState.partiallySettled,
};

DateTime? _scheduledAt(PlannedFlowSpec spec) =>
    spec.expectedAt ?? spec.expectedWindow?.from;

class _FlowSection extends StatelessWidget {
  const _FlowSection({
    required this.title,
    required this.empty,
    required this.flows,
    required this.session,
    required this.onSkip,
    required this.onCancel,
    required this.onLink,
    required this.onMove,
  });

  final String title;
  final String empty;
  final List<FutureFlow> flows;
  final LedgerSession session;
  final Future<void> Function(FutureFlow flow) onSkip;
  final Future<void> Function(FutureFlow flow) onCancel;
  final Future<void> Function(FutureFlow flow) onLink;
  final Future<void> Function(FutureFlow flow) onMove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          if (flows.isEmpty)
            LedgerGlassCard(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  empty,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            )
          else
            LedgerGlassCard(
              child: Column(
                children: [
                  for (var index = 0; index < flows.length; index++) ...[
                    _FlowRow(
                      flow: flows[index],
                      session: session,
                      onSkip: onSkip,
                      onCancel: onCancel,
                      onLink: onLink,
                      onMove: onMove,
                    ),
                    if (index != flows.length - 1)
                      Divider(
                        height: 1,
                        color: theme.colorScheme.outlineVariant.withValues(
                          alpha: 0.5,
                        ),
                      ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _FlowRow extends StatelessWidget {
  const _FlowRow({
    required this.flow,
    required this.session,
    required this.onSkip,
    required this.onCancel,
    required this.onLink,
    required this.onMove,
  });

  final FutureFlow flow;
  final LedgerSession session;
  final Future<void> Function(FutureFlow flow) onSkip;
  final Future<void> Function(FutureFlow flow) onCancel;
  final Future<void> Function(FutureFlow flow) onLink;
  final Future<void> Function(FutureFlow flow) onMove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final spec = flow.spec;
    final scheduledAt = _scheduledAt(spec);
    final accountNames = {
      for (final account in session.view.accounts)
        account.id: account.displayName,
    };
    final metaParts = <String>[];
    switch (spec.kind) {
      case PlanKind.transfer:
        // 转移显示「转出 → 转入」。
        metaParts.add(
          [?spec.fromAccountId, ?spec.toAccountId]
              .map((id) => accountNames[id] ?? id.replaceFirst('acct:', ''))
              .join(' → '),
        );
      case PlanKind.expense ||
          PlanKind.income ||
          PlanKind.receivable ||
          PlanKind.payable:
        if (spec.accountId != null) {
          metaParts.add(
            accountNames[spec.accountId] ??
                spec.accountId!.replaceFirst('acct:', ''),
          );
        }
        final categoryName = spec.categoryId == null
            ? null
            : session.view.categories.pathOf(spec.categoryId);
        if (categoryName != null) metaParts.add(categoryName);
    }
    final candidates = settlementCandidates(
      flow: flow,
      txns: session.view.txns,
      groups: session.view.groups,
    );
    final open = _openStates.contains(flow.state);
    final kind = spec.kind;
    final neutral = kind == PlanKind.transfer || kind.isAdvance;
    final income = spec.direction == PlanDirection.inflow;
    final amountColor = neutral
        ? theme.colorScheme.onSurface
        : income
        ? theme.colorScheme.primary
        : theme.colorScheme.error;
    final amountSign = switch (kind) {
      PlanKind.income => '+',
      PlanKind.expense => '-',
      PlanKind.transfer || PlanKind.receivable || PlanKind.payable => '',
    };
    final icon = switch (kind) {
      PlanKind.income || PlanKind.receivable => Icons.south_west,
      PlanKind.expense || PlanKind.payable => Icons.north_east,
      PlanKind.transfer => Icons.swap_horiz,
    };
    final amount = Money(spec.amount.expectedCents);

    return ListTile(
      key: ValueKey('planning-flow:${spec.id}'),
      leading: CircleAvatar(child: Icon(icon, size: 18)),
      title: Text(spec.title),
      subtitle: Text(
        [
          scheduledAt == null ? '日期未定' : _dateText(scheduledAt),
          ...metaParts,
          _stateLabel(flow),
        ].join('\n'),
      ),
      isThreeLine: true,
      trailing: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 4,
        children: [
          Text(
            '$amountSign ¥ $amount',
            style: theme.textTheme.titleSmall?.copyWith(color: amountColor),
          ),
          LedgerPopupMenu<String>(
            key: ValueKey('planning-flow-menu:${spec.id}'),
            enabled: open,
            onSelected: (value) {
              if (value == 'skip') onSkip(flow);
              if (value == 'cancel') onCancel(flow);
              if (value == 'link') onLink(flow);
              if (value == 'move') onMove(flow);
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'move', child: Text('加入计划')),
              const PopupMenuItem(value: 'skip', child: Text('跳过')),
              const PopupMenuItem(value: 'cancel', child: Text('取消')),
              PopupMenuItem(
                value: 'link',
                enabled: candidates.isNotEmpty,
                child: Text(
                  candidates.isEmpty
                      ? '没有匹配的真实流水'
                      : '关联流水（${candidates.length}）',
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

final class _SettlementChoice {
  const _SettlementChoice({required this.txnId, required this.amountCents});

  final String txnId;
  final int amountCents;
}

class _SettlementSheet extends StatefulWidget {
  const _SettlementSheet({
    required this.flow,
    required this.candidates,
    required this.session,
  });

  final FutureFlow flow;
  final List<SettlementCandidate> candidates;
  final LedgerSession session;

  @override
  State<_SettlementSheet> createState() => _SettlementSheetState();
}

class _SettlementSheetState extends State<_SettlementSheet> {
  final _amountController = TextEditingController();
  String? _selectedTxnId;
  String? _amountError;

  @override
  void initState() {
    super.initState();
    if (widget.candidates.length == 1) {
      _select(widget.candidates.single);
    }
  }

  @override
  void dispose() {
    _amountController.dispose();
    super.dispose();
  }

  SettlementCandidate? get _selected {
    for (final candidate in widget.candidates) {
      if (candidate.txn.id == _selectedTxnId) return candidate;
    }
    return null;
  }

  void _select(SettlementCandidate candidate) {
    setState(() {
      _selectedTxnId = candidate.txn.id;
      _amountController.text = Money(candidate.txn.amountCents).toString();
      _amountError = null;
    });
  }

  void _submit() {
    final candidate = _selected;
    if (candidate == null) return;
    final money = Money.tryParse(_amountController.text);
    if (money == null || money.cents <= 0) {
      setState(() => _amountError = '请输入有效金额');
      return;
    }
    if (money.cents > candidate.txn.amountCents) {
      setState(() => _amountError = '不能超过实际流水金额');
      return;
    }
    Navigator.of(
      context,
    ).pop(_SettlementChoice(txnId: candidate.txn.id, amountCents: money.cents));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accountNames = {
      for (final account in widget.session.view.accounts)
        account.id: account.displayName,
    };

    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        0,
        16,
        16 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('关联真实流水', style: theme.textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(
              widget.candidates.length == 1
                  ? '找到 1 条接近的记录，请确认后建立关联。'
                  : '找到 ${widget.candidates.length} 条接近的记录，请手动选择。',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            RadioGroup<String>(
              groupValue: _selectedTxnId,
              onChanged: (value) {
                if (value == null) return;
                final candidate = widget.candidates.firstWhere(
                  (item) => item.txn.id == value,
                );
                _select(candidate);
              },
              child: Column(
                children: [
                  for (final candidate in widget.candidates)
                    RadioListTile<String>(
                      value: candidate.txn.id,
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        '${widget.flow.spec.title} · '
                        '${Money(candidate.txn.amountCents)}',
                      ),
                      subtitle: Text(
                        [
                          _dateText(candidate.txn.occurredAt),
                          accountNames[candidate.txn.accountId] ??
                              (candidate.txn.accountId?.replaceFirst(
                                    'acct:',
                                    '',
                                  ) ??
                                  '未记录账户'),
                          _differenceLabel(candidate, widget.flow),
                        ].join(' · '),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const ValueKey('planning-settlement-amount'),
              controller: _amountController,
              enabled: _selected != null,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: '关联金额',
                prefixText: '¥ ',
                errorText: _amountError,
              ),
              onChanged: (_) {
                if (_amountError != null) {
                  setState(() => _amountError = null);
                }
              },
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton(
                key: const ValueKey('planning-confirm-settlement'),
                onPressed: _selected == null ? null : _submit,
                child: const Text('确认关联'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _differenceLabel(SettlementCandidate candidate, FutureFlow flow) {
  if (candidate.sameAmount) return '同额';
  final difference =
      (candidate.txn.amountCents - flow.spec.amount.expectedCents).abs();
  return '差额 ¥ ${Money(difference)}';
}

/// 未排期往来的分区与行：只列没挂期次、没填到期日的未结对外欠条。
class _BorrowSection extends StatelessWidget {
  const _BorrowSection({
    required this.title,
    required this.empty,
    required this.borrows,
    required this.onSettle,
    required this.onCancel,
  });

  final String title;
  final String empty;
  final List<Borrow> borrows;
  final Future<void> Function(Borrow borrow) onSettle;
  final Future<void> Function(Borrow borrow) onCancel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          if (borrows.isEmpty)
            LedgerGlassCard(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  empty,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            )
          else
            LedgerGlassCard(
              child: Column(
                children: [
                  for (var index = 0; index < borrows.length; index++) ...[
                    _BorrowRow(
                      borrow: borrows[index],
                      onSettle: onSettle,
                      onCancel: onCancel,
                    ),
                    if (index != borrows.length - 1)
                      Divider(
                        height: 1,
                        color: theme.colorScheme.outlineVariant.withValues(
                          alpha: 0.5,
                        ),
                      ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _BorrowRow extends StatelessWidget {
  const _BorrowRow({
    required this.borrow,
    required this.onSettle,
    required this.onCancel,
  });

  final Borrow borrow;
  final Future<void> Function(Borrow borrow) onSettle;
  final Future<void> Function(Borrow borrow) onCancel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final payable = borrow.isPayable;
    final party = borrow.externalParty?.trim() ?? '';
    final title = party.isEmpty
        ? (borrow.reason.isEmpty ? (payable ? '待还' : '待收') : borrow.reason)
        : party;
    final subtitle = [
      '没有具体的结清时间',
      if (borrow.reason.isNotEmpty && party.isNotEmpty) borrow.reason,
    ].join('\n');

    return ListTile(
      key: ValueKey('planning-borrow:${borrow.id}'),
      leading: CircleAvatar(
        child: Icon(payable ? Icons.north_east : Icons.south_west, size: 18),
      ),
      title: Text(title),
      subtitle: Text(subtitle),
      isThreeLine: subtitle.contains('\n'),
      trailing: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 4,
        children: [
          Text(
            '¥ ${Money(borrow.outstandingCents)}',
            style: theme.textTheme.titleSmall,
          ),
          LedgerPopupMenu<String>(
            key: ValueKey('planning-borrow-menu:${borrow.id}'),
            onSelected: (value) {
              if (value == 'settle') onSettle(borrow);
              if (value == 'cancel') onCancel(borrow);
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'settle',
                child: Text(payable ? '记还款' : '记收回'),
              ),
              PopupMenuItem(
                value: 'cancel',
                enabled: borrow.repaidCents == 0 && borrow.writtenOffCents == 0,
                child: const Text('取消往来'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SummaryValue extends StatelessWidget {
  const _SummaryValue({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          value,
          style: theme.textTheme.titleMedium?.copyWith(
            color: color,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

String _stateLabel(FutureFlow flow) {
  if (flow.settledCents > flow.spec.amount.expectedCents) {
    final over = flow.settledCents - flow.spec.amount.expectedCents;
    return '已结算 · 实际超出 ¥ ${Money(over)}';
  }
  return switch (flow.state) {
    FutureFlowState.planned => '计划中',
    FutureFlowState.due => '到期',
    FutureFlowState.overdue => '待确认',
    FutureFlowState.partiallySettled =>
      '部分结算 · 已关联 ¥ ${Money(flow.settledCents)}',
    FutureFlowState.settled => '已结算',
    FutureFlowState.skipped => '已跳过',
    FutureFlowState.cancelled => '已取消',
    FutureFlowState.superseded => '已被新排期替代',
  };
}

String _dateText(DateTime value) =>
    '${value.year}-${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';
