import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/plan.dart';
import '../../core/money.dart';
import '../../domain/model/budget.dart';
import '../../domain/model/budget_view.dart';
import '../../domain/model/forecast_view.dart';
import '../../domain/model/plan.dart';
import '../../domain/model/plan_view.dart';
import '../../domain/model/planning.dart';
import '../../domain/model/rolling_forecast_view.dart';
import '../theme/ledger_theme.dart';
import '../widgets/ledger_glass_card.dart';
import 'budget_page.dart';
import 'plan_detail_page.dart';
import 'planning_page.dart';
import '../widgets/plan_entry_dialog.dart';

/// 规划页：预算与未来收支的总览入口。
///
/// 规划是「计划」的口径，与报表（已发生）的报表页签分开；
/// 两者共用类目与周期，但互不混算。
final class PlanningOverviewPage extends StatefulWidget {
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
  State<PlanningOverviewPage> createState() => _PlanningOverviewPageState();
}

class _PlanningOverviewPageState extends State<PlanningOverviewPage> {
  bool _busy = false;

  /// 滚动窗口天数：30 / 90 / 365，默认 90。
  int _windowDays = 90;

  Future<void> _addPlan() async {
    final input = await showPlanEntryDialog(context, now: widget.session.now);
    if (input == null) return;
    setState(() => _busy = true);
    try {
      await PlanUseCase(session: widget.session)
          .create(input.spec, initialSavedCents: input.initialSavedCents);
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
    final session = widget.session;
    final onChanged = widget.onChanged;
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
    final rolling = session.rollingForecast(days: _windowDays);

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 168),
      children: [
        _ForecastCard(
          rolling: rolling,
          incomeLinkedEnvelopes: [
            for (final envelope in budget.envelopes)
              if (envelope.incomeLinked &&
                  envelope.direction == PlanDirection.outflow &&
                  envelope.scope == BudgetScope.total)
                envelope,
          ],
          onWindowChanged: (days) => setState(() => _windowDays = days),
        ),
        const SizedBox(height: 20),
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
        const SizedBox(height: 20),
        Text('专项目标', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        _SpecialPlanSection(
          rolling: rolling,
          items: [
            for (final item in widget.session.unifiedPlans)
              if (item case SpecialPlanItem(:final summary)) summary,
          ],
          onOpen: (summary) => Navigator.of(context)
              .push(
                MaterialPageRoute<void>(
                  builder: (_) => PlanDetailPage(
                    session: widget.session,
                    planId: summary.plan.id,
                    onChanged: widget.onChanged,
                    accountTrackingEnabled: widget.accountTrackingEnabled,
                  ),
                ),
              )
              .then((_) {
                if (mounted) setState(() {});
              }),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          key: const ValueKey('plan-add'),
          onPressed: _busy ? null : _addPlan,
          icon: const Icon(Icons.flag_outlined),
          label: const Text('新建专项目标'),
        ),
        const SizedBox(height: 8),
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
          session: widget.session,
          onChanged: widget.onChanged,
          accountTrackingEnabled: widget.accountTrackingEnabled,
        ),
      ),
    );
  }
}

class _SpecialPlanSection extends StatefulWidget {
  const _SpecialPlanSection({
    required this.rolling,
    required this.items,
    required this.onOpen,
  });

  final RollingForecastView rolling;
  final List<PlanSummary> items;
  final ValueChanged<PlanSummary> onOpen;

  @override
  State<_SpecialPlanSection> createState() => _SpecialPlanSectionState();
}

class _SpecialPlanSectionState extends State<_SpecialPlanSection> {
  bool _showClosed = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (widget.items.isEmpty) {
      return LedgerGlassCard(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            '还没有专项目标。为旅行、采购或要攒的钱建一个，系统会算出每月要从日常预算留多少。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }
    final active = [
      for (final item in widget.items)
        if (item.phase != PlanPhase.closed) item,
    ];
    final closed = [
      for (final item in widget.items)
        if (item.phase == PlanPhase.closed) item,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, summary) in active.indexed) ...[
          if (index > 0) const SizedBox(height: 12),
          _PlanCard(
            summary: summary,
            conclusion: widget.rolling.conclusionOf(summary.plan.id),
            onTap: () => widget.onOpen(summary),
          ),
        ],
        if (closed.isNotEmpty) ...[
          const SizedBox(height: 8),
          TextButton.icon(
            key: const ValueKey('plan-closed-toggle'),
            onPressed: () => setState(() => _showClosed = !_showClosed),
            icon: Icon(_showClosed ? Icons.expand_less : Icons.expand_more),
            label: Text('已结束（${closed.length}）'),
          ),
          if (_showClosed)
            for (final summary in closed) ...[
              const SizedBox(height: 8),
              _PlanCard(
                summary: summary,
                conclusion: widget.rolling.conclusionOf(summary.plan.id),
                onTap: () => widget.onOpen(summary),
              ),
            ],
        ],
      ],
    );
  }
}

class _PlanCard extends StatelessWidget {
  const _PlanCard({
    required this.summary,
    required this.onTap,
    this.conclusion,
  });

  final PlanSummary summary;
  final VoidCallback onTap;
  final PlanConclusion? conclusion;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final spec = summary.plan.spec;
    final funding = summary.funding;
    final isSaving = spec.targetDirection == PlanTargetDirection.inflow;
    final progress = _progress(summary);
    final endSuffix = summary.effectiveEndAt == null
        ? ' 起'
        : '–${_dateText(summary.effectiveEndAt!)}';
    final lines = <String>[
      if (isSaving && funding != null)
        '已攒 ¥ ${Money(funding.savedCents)} / 目标 ¥ ${Money(funding.needCents)}'
      else if (funding != null)
        '已留 ¥ ${Money(funding.savedCents)} / 需 ¥ ${Money(funding.needCents)}'
      else
        '预计支出 ¥ ${Money(summary.totalOutCents)}'
            '${spec.targetCents == null ? '' : ' / 上限 ¥ ${Money(spec.targetCents!)}'}',
      if (funding != null && funding.monthlyContributionCents > 0)
        '外部 ¥ ${Money(funding.externalCents)} · 日常月留 ¥ ${Money(funding.monthlyContributionCents)}'
      else if (funding != null)
        '外部已覆盖',
    ];
    return LedgerGlassCard(
      key: ValueKey('plan-card:${summary.plan.id}'),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(spec.title, style: theme.textTheme.titleMedium),
                  ),
                  Text(
                    _phaseLabel(summary.phase),
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: summary.phase == PlanPhase.expired
                          ? theme.colorScheme.error
                          : null,
                    ),
                  ),
                ],
              ),
              if (conclusion != null &&
                  conclusion!.status != PlanFeasibility.feasible)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    _conclusionText(conclusion!),
                    key: ValueKey('plan-conclusion:${summary.plan.id}'),
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.error,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              if (summary.effectiveStartAt case final start?)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    '${_dateText(start)}$endSuffix',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: context.ledgerShapes.circular(2),
                child: LinearProgressIndicator(value: progress, minHeight: 6),
              ),
              const SizedBox(height: 8),
              for (final line in lines)
                Text(
                  line,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  double _progress(PlanSummary summary) {
    final funding = summary.funding;
    final total = funding?.needCents ?? summary.plan.spec.targetCents;
    if (total == null || total <= 0) return 0;
    final done = funding != null
        ? funding.savedCents
        : summary.actualSpentCents;
    return (done / total).clamp(0.0, 1.0);
  }
}

String _phaseLabel(PlanPhase phase) => switch (phase) {
  PlanPhase.upcoming => '即将开始',
  PlanPhase.active => '进行中',
  PlanPhase.expired => '已过期',
  PlanPhase.closed => '已结束',
};

String _dateText(DateTime value) =>
    '${value.year}-${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';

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

String _conclusionText(
  PlanConclusion conclusion,
) => switch (conclusion.status) {
  PlanFeasibility.shortfall =>
    '缺口 ¥ ${Money(conclusion.shortfallCents)}'
        '${conclusion.shortfallAt == null ? '' : '（${_dateText(conclusion.shortfallAt!)}）'}',
  PlanFeasibility.conflict => '和其他规划抢钱',
  PlanFeasibility.baselineShortfall => '已承诺基线已见底',
  PlanFeasibility.feasible => '可行',
};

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

/// 分配与滚动预测卡（spec 4.9 第 1 段）：
/// 统一滚动窗口、自由现金池、两档最低值、月留存合计与收入联动参考上限。
class _ForecastCard extends StatelessWidget {
  const _ForecastCard({
    required this.rolling,
    required this.incomeLinkedEnvelopes,
    required this.onWindowChanged,
  });

  final RollingForecastView rolling;
  final List<BudgetEnvelope> incomeLinkedEnvelopes;
  final ValueChanged<int> onWindowChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tracking = rolling.accountTrackingEnabled;
    Widget cell(
      String label,
      int cents,
      DateTime? at, {
      bool highlight = false,
    }) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: theme.textTheme.bodySmall),
          Text.rich(
            TextSpan(
              text: '¥ ${Money(cents)}',
              children: [
                if (at != null)
                  TextSpan(
                    text: '（${_dateText(at)}）',
                    style: theme.textTheme.labelMedium,
                  ),
              ],
            ),
            style: theme.textTheme.titleMedium?.copyWith(
              color: highlight && cents < 0 ? theme.colorScheme.error : null,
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
            Row(
              children: [
                Expanded(
                  child: Text('分配与滚动预测', style: theme.textTheme.bodyMedium),
                ),
                for (final (index, days) in const [30, 90, 365].indexed) ...[
                  if (index > 0) const SizedBox(width: 6),
                  ChoiceChip(
                    key: ValueKey('forecast-window-$days'),
                    label: Text('$days 天'),
                    selected:
                        rolling.to.difference(rolling.from).inDays == days,
                    onSelected: (_) => onWindowChanged(days),
                    visualDensity: VisualDensity.compact,
                    labelPadding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 10),
            if (tracking) ...[
              Text.rich(
                TextSpan(
                  text: '自由现金池 ¥ ${Money(rolling.freePoolCents)}',
                  children: [
                    if (rolling.reservedSavedCents > 0)
                      TextSpan(
                        text: ' · 已留存 ¥ ${Money(rolling.reservedSavedCents)}',
                        style: theme.textTheme.labelMedium,
                      ),
                  ],
                ),
                style: theme.textTheme.titleMedium?.copyWith(
                  color: rolling.freePoolCents < 0
                      ? theme.colorScheme.error
                      : null,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  cell(
                    '只算已承诺最低',
                    rolling.committedMinCents,
                    rolling.committedMinAt,
                  ),
                  const SizedBox(width: 12),
                  cell(
                    '全部计入最低',
                    rolling.allInMinCents,
                    rolling.allInMinAt,
                    highlight: true,
                  ),
                ],
              ),
            ],
            if (rolling.planMonthlySavingCents > 0) ...[
              const SizedBox(height: 10),
              Text(
                '专项目标月留合计 ¥ ${Money(rolling.planMonthlySavingCents)}',
                style: theme.textTheme.bodySmall?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
            if (tracking && rolling.incomeMissing) ...[
              const SizedBox(height: 8),
              Text(
                '未录入收入计划，长周期结论仅供参考',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ],
            for (final (index, envelope) in incomeLinkedEnvelopes.indexed) ...[
              if (index == 0) const SizedBox(height: 8),
              Builder(
                builder: (context) {
                  final reference = envelope.incomeLinkedReferenceCents;
                  return Text(
                    reference == null
                        ? '收入联动：请先录入收入计划'
                        : '收入联动参考上限 ¥ ${Money(reference)}（软约束）',
                    key: const ValueKey('income-linked-reference'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}
