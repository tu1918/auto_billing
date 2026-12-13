import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../core/money.dart';
import '../../domain/model/budget.dart';
import '../../domain/model/budget_view.dart';
import '../../domain/model/forecast_view.dart';
import '../../domain/model/planning.dart';
import '../theme/ledger_theme.dart';
import '../widgets/ledger_glass_card.dart';
import 'budget_page.dart';
import 'planning_page.dart';

/// 规划页：预算与未来收支的总览入口。
///
/// 规划是「计划」的口径，与报表（已发生）的报表页签分开；
/// 两者共用类目与周期，但互不混算。
final class PlanningOverviewPage extends StatelessWidget {
  const PlanningOverviewPage({
    super.key,
    required this.session,
    this.onChanged,
    this.accountTrackingEnabled = true,
  });

  final LedgerSession session;
  final VoidCallback? onChanged;
  final bool accountTrackingEnabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final now = session.now;
    final forecast = session.forecast(
      now,
      DateTime(now.year, now.month, now.day + 30),
    );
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
          key: const ValueKey('plan-open-planning'),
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
        builder: (_) => PlanningPage(
          session: session,
          onChanged: onChanged,
          accountTrackingEnabled: accountTrackingEnabled,
        ),
      ),
    );
  }
}

class _BudgetCard extends StatelessWidget {
  const _BudgetCard({
    required this.budget,
    required this.session,
    this.onChanged,
  });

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
    final overspent = [
      for (final envelope in envelopes)
        if (envelope.availableCents < 0) envelope,
    ];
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
            else ...[
              if (overspent.isNotEmpty)
                Padding(
                  key: const ValueKey('budget-overspent-alert'),
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Row(
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        size: 18,
                        color: theme.colorScheme.error,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          overspent.length == 1
                              ? '有 1 条预算已超支'
                              : '有 ${overspent.length} 条预算已超支',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.error,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              for (final (index, envelope) in envelopes.take(3).indexed) ...[
                if (index > 0) const SizedBox(height: 12),
                _EnvelopeRow(
                  envelope: envelope,
                  categoryName: envelope.categoryId == null
                      ? null
                      : categoryNames[envelope.categoryId!],
                ),
              ],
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
              key: const ValueKey('plan-open-budget'),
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
    final daily = envelope.dailyAvailableCents;
    final dailySuffix = daily == null ? '' : ' · 今日 ¥ ${Money(daily)}';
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
        if (envelope.reservedForPlansCents > 0)
          Text(
            '为专项目标预留 ¥ ${Money(envelope.reservedForPlansCents)} · '
            '实际可花 ¥ ${Money(envelope.spendableCents)}$dailySuffix',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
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
                cell(
                  '预计收入',
                  forecast.expectedIncomeCents,
                  theme.colorScheme.primary,
                ),
                cell(
                  '预计支出',
                  forecast.expectedExpenseCents,
                  theme.colorScheme.error,
                ),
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
            OutlinedButton.icon(
              onPressed: onManage,
              icon: const Icon(Icons.event_repeat_outlined),
              label: const Text('管理'),
            ),
          ],
        ),
      ),
    );
  }
}
