import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/edit_txn.dart';
import '../../core/money.dart';
import '../../domain/model/budget.dart';
import '../../domain/model/budget_view.dart';
import '../../domain/model/forecast_view.dart';
import '../../domain/model/planning.dart';
import '../theme/ledger_theme.dart';
import '../widgets/ledger_glass_card.dart';
import 'budget_page.dart';
import 'planning_page.dart';
import 'report_page.dart';

/// 规划页：回顾（报表、支出分类）与规划（预算、未来收支）一个页签。
///
/// 回顾是「已发生」的口径，规划是「计划」的口径；两者共用类目与周期，
/// 用顶部分段切换，互不混算。
final class PlanningHubPage extends StatefulWidget {
  const PlanningHubPage({
    super.key,
    required this.session,
    this.editTxn,
    this.batchMode = false,
    this.onChanged,
  });

  final LedgerSession session;

  /// 回顾里批量编辑流水用；与流水页签共享同一个批量模式状态。
  final EditTxnUseCase? editTxn;
  final bool batchMode;
  final VoidCallback? onChanged;

  @override
  State<PlanningHubPage> createState() => _PlanningHubPageState();
}

class _PlanningHubPageState extends State<PlanningHubPage> {
  int _section = 0;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
          child: Row(
            children: [
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  key: const ValueKey('hub-segment-review'),
                  label: const Text('回顾'),
                  selected: _section == 0,
                  showCheckmark: false,
                  onSelected: (_) => setState(() => _section = 0),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  key: const ValueKey('hub-segment-plan'),
                  label: const Text('规划'),
                  selected: _section == 1,
                  showCheckmark: false,
                  onSelected: (_) => setState(() => _section = 1),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: IndexedStack(
            index: _section,
            children: [
              ReportPage(
                session: widget.session,
                editTxn: widget.editTxn,
                batchMode: widget.batchMode,
              ),
              _PlanPane(session: widget.session, onChanged: widget.onChanged),
            ],
          ),
        ),
      ],
    );
  }
}

class _PlanPane extends StatelessWidget {
  const _PlanPane({required this.session, this.onChanged});

  final LedgerSession session;
  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final now = session.now;
    final forecast = session.forecast(now, DateTime(now.year, now.month, now.day + 30));
    final budget = session.budgetNow;
    final pendingConfirm = session.planning.flows
        .where((flow) => flow.state == FutureFlowState.overdue)
        .length;

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 168),
      children: [
        Text('预算', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        _BudgetCard(budget: budget, session: session, onChanged: onChanged),
        const SizedBox(height: 20),
        Text('未来收支', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        _FutureFlowCard(
          forecast: forecast,
          pendingConfirm: pendingConfirm,
          onManage: () => _openPlanning(context),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          key: const ValueKey('hub-open-planning'),
          onPressed: () => _openPlanning(context),
          icon: const Icon(Icons.event_repeat_outlined),
          label: const Text('管理未来收支与周期规则'),
        ),
      ],
    );
  }

  void _openPlanning(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PlanningPage(session: session, onChanged: onChanged),
      ),
    );
  }
}

class _BudgetCard extends StatelessWidget {
  const _BudgetCard({required this.budget, required this.session, this.onChanged});

  final BudgetView budget;
  final LedgerSession session;
  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final envelopes = budget.envelopes;
    final categoryNames = {
      for (final node in session.view.categories.nodes) node.id: node.name,
    };
    return LedgerGlassCard(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (envelopes.isEmpty)
              Text(
                '还没有预算。按日、周、月、年设额度，可按总计或类目。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              )
            else
              for (final (index, envelope) in envelopes.take(3).indexed) ...[
                if (index > 0) const SizedBox(height: 12),
                _EnvelopeRow(
                  envelope: envelope,
                  categoryName: envelope.categoryId == null
                      ? null
                      : categoryNames[envelope.categoryId!],
                ),
              ],
            if (envelopes.length > 3)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  '还有 ${envelopes.length - 3} 条预算',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const ValueKey('hub-open-budget'),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      BudgetPage(session: session, onChanged: onChanged),
                ),
              ),
              icon: const Icon(Icons.savings_outlined),
              label: Text(envelopes.isEmpty ? '设置预算' : '管理预算'),
            ),
          ],
        ),
      ),
    );
  }
}

class _EnvelopeRow extends StatelessWidget {
  const _EnvelopeRow({required this.envelope, this.categoryName});

  final BudgetEnvelope envelope;
  final String? categoryName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = [
      _directionName(envelope.direction),
      if (envelope.scope == BudgetScope.category)
        categoryName ?? '类目预算'
      else
        '总计',
    ].join(' · ');
    final progress = envelope.allocatedCents <= 0
        ? 0.0
        : (envelope.actualCents / envelope.allocatedCents).clamp(0.0, 1.0);
    final over = envelope.actualCents > envelope.allocatedCents;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text(label, style: theme.textTheme.bodyMedium)),
            Text(
              '已用 ¥ ${Money(envelope.actualCents)}'
              ' / ¥ ${Money(envelope.allocatedCents)}',
              style: theme.textTheme.labelMedium?.copyWith(
                color: over
                    ? theme.colorScheme.error
                    : theme.colorScheme.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        LinearProgressIndicator(
          value: progress,
          minHeight: 4,
          borderRadius: context.ledgerShapes.circular(2),
          color: over ? theme.colorScheme.error : null,
        ),
        const SizedBox(height: 4),
        Text(
          '已承诺 ¥ ${Money(envelope.committedCents)} · '
          '预计 ¥ ${Money(envelope.forecastCents)}',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

String _directionName(PlanDirection direction) =>
    direction == PlanDirection.inflow ? '收入' : '支出';

class _FutureFlowCard extends StatelessWidget {
  const _FutureFlowCard({
    required this.forecast,
    required this.pendingConfirm,
    required this.onManage,
  });

  final ForecastView forecast;
  final int pendingConfirm;
  final VoidCallback onManage;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget cell(String label, int cents, Color? color) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: theme.textTheme.bodySmall),
          Text(
            '¥ ${Money(cents)}',
            style: theme.textTheme.titleMedium?.copyWith(
              color: color,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
    return LedgerGlassCard(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('未来 30 天', style: theme.textTheme.bodySmall),
            const SizedBox(height: 8),
            Row(
              children: [
                cell('预计收入', forecast.expectedIncomeCents, theme.colorScheme.primary),
                cell('预计支出', forecast.expectedExpenseCents, theme.colorScheme.error),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                cell(
                  '预计转移',
                  forecast.expectedTransferCents,
                  theme.colorScheme.onSurfaceVariant,
                ),
                cell(
                  '归还本金',
                  forecast.expectedRepaymentCents,
                  theme.colorScheme.onSurfaceVariant,
                ),
              ],
            ),
            if (pendingConfirm > 0) ...[
              const SizedBox(height: 12),
              Text(
                '$pendingConfirm 笔期次待确认',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ],
            const SizedBox(height: 8),
            OutlinedButton.icon(onPressed: onManage, icon: const Icon(Icons.event_repeat_outlined), label: const Text('管理')),
          ],
        ),
      ),
    );
  }
}
