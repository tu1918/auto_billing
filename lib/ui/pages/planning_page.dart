import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/planning.dart';
import '../../core/money.dart';
import '../../domain/model/planning.dart';
import '../../domain/rules/plan_match.dart';
import '../widgets/ledger_app_bar.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/planning_entry_dialog.dart';

final class PlanningPage extends StatefulWidget {
  const PlanningPage({super.key, required this.session, this.onChanged});

  final LedgerSession session;
  final VoidCallback? onChanged;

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
    );
    if (input == null) return;
    await _run(() async {
      if (input.repeat) {
        await _usecase.createRecurring(
          direction: input.direction,
          title: input.title,
          amountCents: input.amountCents,
          firstDueAt: input.firstDueAt,
          recurrence: input.recurrence,
          endDate: input.endDate,
          categoryId: input.categoryId,
          accountId: input.accountId,
        );
      } else {
        await _usecase.addFutureFlow(
          direction: input.direction,
          title: input.title,
          amountCents: input.amountCents,
          expectedAt: input.firstDueAt,
          categoryId: input.categoryId,
          accountId: input.accountId,
        );
      }
    });
  }

  Future<void> _skip(FutureFlow flow) =>
      _run(() => _usecase.skipFutureFlow(flow.spec.id));

  Future<void> _cancel(FutureFlow flow) =>
      _run(() => _usecase.cancelFutureFlow(flow.spec.id));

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
              _openStates.contains(flow.state) &&
              _scheduledAt(flow.spec) != null,
        )
        .toList();
    final unknown = planning.flows
        .where(
          (flow) =>
              _openStates.contains(flow.state) &&
              _scheduledAt(flow.spec) == null,
        )
        .toList();
    final closed = planning.flows
        .where((flow) => !_openStates.contains(flow.state))
        .toList();
    final minimum = forecast.accounts.isEmpty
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
      appBar: const LedgerAppBar(title: Text('未来收支')),
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey('planning-add'),
        onPressed: _busy ? null : _add,
        icon: const Icon(Icons.add),
        label: const Text('添加未来收支'),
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
                  Text(
                    '日期未定：${unknown.length} 笔'
                    ' · 收入 ¥ ${Money(forecast.unplacedIncomeCents)}'
                    ' / 支出 ¥ ${Money(forecast.unplacedExpenseCents)}',
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    minimum == null
                        ? '暂无账户预测'
                        : '最低余额：$minimumName '
                              '¥ ${Money(minimum.minimumBalanceCents)}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: minimum != null && minimum.minimumBalanceCents < 0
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
          ),
          _FlowSection(
            title: '日期未定',
            empty: '暂无日期未定的项目',
            flows: unknown,
            session: widget.session,
            onSkip: _skip,
            onCancel: _cancel,
          ),
          _FlowSection(
            title: '已结算 / 已跳过',
            empty: '暂无已结束项目',
            flows: closed,
            session: widget.session,
            onSkip: _skip,
            onCancel: _cancel,
          ),
        ],
      ),
    );
  }
}

const _openStates = {
  FutureFlowState.planned,
  FutureFlowState.due,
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
  });

  final String title;
  final String empty;
  final List<FutureFlow> flows;
  final LedgerSession session;
  final Future<void> Function(FutureFlow flow) onSkip;
  final Future<void> Function(FutureFlow flow) onCancel;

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
  });

  final FutureFlow flow;
  final LedgerSession session;
  final Future<void> Function(FutureFlow flow) onSkip;
  final Future<void> Function(FutureFlow flow) onCancel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final spec = flow.spec;
    final scheduledAt = _scheduledAt(spec);
    final accountName = spec.accountId == null
        ? null
        : session.view.accounts
              .where((account) => account.id == spec.accountId)
              .firstOrNull
              ?.displayName;
    final categoryName = spec.categoryId == null
        ? null
        : session.view.categories.pathOf(spec.categoryId);
    final meta = [?accountName, ?categoryName].join(' · ');
    final candidates = settlementCandidates(
      flow: flow,
      txns: session.view.txns,
    );
    final open = _openStates.contains(flow.state);
    final income = spec.direction == PlanDirection.inflow;
    final amount = Money(spec.amount.expectedCents);

    return ListTile(
      key: ValueKey('planning-flow:${spec.id}'),
      leading: CircleAvatar(
        child: Icon(income ? Icons.south_west : Icons.north_east, size: 18),
      ),
      title: Text(spec.title),
      subtitle: Text(
        [
          scheduledAt == null ? '日期未定' : _dateText(scheduledAt),
          if (meta.isNotEmpty) meta,
          _stateLabel(flow),
        ].join('\n'),
      ),
      isThreeLine: true,
      trailing: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 4,
        children: [
          Text(
            '${income ? '+' : '-'} ¥ $amount',
            style: theme.textTheme.titleSmall?.copyWith(
              color: income
                  ? theme.colorScheme.primary
                  : theme.colorScheme.error,
            ),
          ),
          PopupMenuButton<String>(
            key: ValueKey('planning-flow-menu:${spec.id}'),
            enabled: open,
            onSelected: (value) {
              if (value == 'skip') onSkip(flow);
              if (value == 'cancel') onCancel(flow);
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'skip', child: Text('跳过')),
              const PopupMenuItem(value: 'cancel', child: Text('取消')),
              PopupMenuItem(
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
    FutureFlowState.due => '待确认',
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
