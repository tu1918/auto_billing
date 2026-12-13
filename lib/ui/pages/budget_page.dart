// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/budget.dart';
import '../../core/money.dart';
import '../../domain/model/budget.dart';
import '../../domain/model/budget_view.dart';
import '../../domain/model/planning.dart';
import '../theme/ledger_theme.dart';
import '../widgets/budget_entry_dialog.dart';
import '../widgets/ledger_app_bar.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/ledger_dropdown.dart';
import '../theme/page_themes.dart';
import '../widgets/ledger_form_dialog.dart';
import '../widgets/ledger_help_tip.dart';

final class BudgetPage extends StatefulWidget {
  const BudgetPage({super.key, required this.session, this.onChanged});

  final LedgerSession session;
  final VoidCallback? onChanged;

  @override
  State<BudgetPage> createState() => _BudgetPageState();
}

class _BudgetPageState extends State<BudgetPage> {
  bool _busy = false;

  BudgetUseCase get _usecase => BudgetUseCase(session: widget.session);

  Future<void> _add() async {
    final input = await showBudgetEntryDialog(
      context,
      view: widget.session.view,
    );
    if (input == null) return;
    await _run(
      () => _usecase.create(
        direction: input.direction,
        period: input.period,
        scope: input.scope,
        allocatedCents: input.allocatedCents,
        categoryId: input.categoryId,
        anchorDate: widget.session.now,
        periodInterval: input.periodInterval,
        customPeriod: input.customPeriod,
        rolloverPolicy: input.rolloverPolicy,
        dailyPacingEnabled: input.dailyPacingEnabled,
      ),
    );
  }

  /// 收入联动软约束：一键把本期额度改成参考上限；不动其他字段。
  Future<void> _applyIncomeLinked(
    BudgetEnvelope envelope,
    int referenceCents,
  ) async {
    setState(() => _busy = true);
    try {
      await BudgetUseCase(session: widget.session).revise(
        planId: envelope.planId,
        effectiveFrom: DateTime(
          widget.session.now.year,
          widget.session.now.month,
          widget.session.now.day,
        ),
        allocatedCents: referenceCents,
      );
      widget.onChanged?.call();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _close(BudgetEnvelope envelope) async {
    final confirmed = await showLedgerDialog<bool>(
      context: context,
      builder: (context) => LedgerFormDialog(
        title: const Text('关闭预算？'),
        confirmLabel: '关闭',
        onConfirm: () => Navigator.of(context).pop(true),
        child: const Text('关闭后，新周期不再生成这条预算；已经发生的流水不会变化。'),
      ),
    );
    if (confirmed != true) return;
    await _run(
      () => _usecase.close(envelope.planId, effectiveFrom: widget.session.now),
    );
  }

  Future<void> _revise(BudgetEnvelope envelope) async {
    final input = await showBudgetReviseDialog(
      context,
      initialCents: envelope.allocatedCents,
      initialRolloverPolicy: envelope.rolloverPolicy,
      initialDailyPacingEnabled: envelope.dailyPacingEnabled,
    );
    if (input == null) return;
    await _run(
      () => _usecase.revise(
        planId: envelope.planId,
        effectiveFrom: widget.session.now,
        allocatedCents: input.allocatedCents,
        rolloverPolicy: input.rolloverPolicy,
        dailyPacingEnabled: input.dailyPacingEnabled,
      ),
    );
  }

  Future<void> _run(Future<Object?> Function() action) async {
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
    final view = widget.session.budgetNow;
    final envelopes = [...view.envelopes]
      ..sort((a, b) {
        final byPeriod = a.period.index.compareTo(b.period.index);
        if (byPeriod != 0) return byPeriod;
        final byStart = a.periodStart.compareTo(b.periodStart);
        if (byStart != 0) return byStart;
        return a.planId.compareTo(b.planId);
      });
    return Scaffold(
      appBar: LedgerAppBar(
        title: const Text('预算'),
        actions: [
          IconButton(
            key: const ValueKey('budget-add'),
            tooltip: '添加预算',
            onPressed: _busy ? null : _add,
            icon: const Icon(Icons.add),
          ),
          const LedgerHelpTip(
            message:
                '预算只统计实际流水；未来计划单独列为已承诺和预计，'
                '不会重复计入已用',
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: [
          if (view.envelopes.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 20),
              child: LedgerGlassCard(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(
                    '还没有预算。先设置一个总预算或类目预算。',
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
              ),
            )
          else
            for (final (index, envelope) in envelopes.indexed)
              Padding(
                padding: EdgeInsets.only(top: index == 0 ? 0 : 16),
                child: _BudgetCard(
                  envelope: envelope,
                  session: widget.session,
                  onClose: () => _close(envelope),
                  onEdit: () => _revise(envelope),
                  onRevise: () => _revise(envelope),
                  onApplyIncomeLinked: (reference) =>
                      _applyIncomeLinked(envelope, reference),
                ),
              ),
        ],
      ),
    );
  }
}

class _BudgetCard extends StatelessWidget {
  const _BudgetCard({
    required this.envelope,
    required this.session,
    required this.onClose,
    required this.onEdit,
    required this.onRevise,
    required this.onApplyIncomeLinked,
  });

  final BudgetEnvelope envelope;
  final LedgerSession session;
  final VoidCallback onClose;
  final VoidCallback onEdit;
  final VoidCallback onRevise;
  final ValueChanged<int> onApplyIncomeLinked;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final shapes =
        theme.extension<LedgerShapes>() ?? const LedgerShapes.fallback();
    final over = envelope.availableCents < 0;
    final category = envelope.scope == BudgetScope.category
        ? session.view.categories.pathOf(envelope.categoryId) ?? '未分类'
        : null;
    final periodLabel = _periodName(envelope.period, envelope.periodInterval);

    return LedgerGlassCard(
      key: ValueKey('budget-plan:${envelope.planId}'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: InkWell(
          key: ValueKey('budget-edit:${envelope.planId}'),
          onTap: onEdit,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${_directionName(envelope.direction)} · $periodLabel '
                      '${category ?? '总计'} · '
                      '${_dateRange(envelope.periodStart, envelope.periodEnd)}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    '¥ ${Money(envelope.actualCents)}'
                    ' / ¥ ${Money(envelope.effectiveAllocatedCents)}',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: over
                          ? theme.colorScheme.error
                          : theme.colorScheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  LedgerPopupMenu<String>(
                    key: ValueKey('budget-menu:${envelope.planId}'),
                    onSelected: (value) {
                      if (value == 'revise') {
                        onRevise();
                      } else if (value == 'close') {
                        onClose();
                      }
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'revise', child: Text('修订预算')),
                      PopupMenuItem(value: 'close', child: Text('关闭预算')),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: shapes.chipRadius,
                child: LinearProgressIndicator(
                  minHeight: 6,
                  value: envelope.progress.clamp(0, 1).toDouble(),
                  color: over
                      ? theme.colorScheme.error
                      : theme.colorScheme.primary,
                  backgroundColor: theme.colorScheme.surfaceContainerHighest,
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 16,
                runSpacing: 8,
                children: [
                  _Metric(label: '已用', cents: envelope.actualCents),
                  _Metric(label: '已承诺', cents: envelope.committedCents),
                  _Metric(label: '预计', cents: envelope.forecastCents),
                  _Metric(
                    label: '可用',
                    cents: envelope.availableCents,
                    color: over ? theme.colorScheme.error : null,
                  ),
                  _Metric(
                    label: '扣除承诺后可用',
                    cents: envelope.freeAfterCommittedCents,
                    color: envelope.freeAfterCommittedCents < 0
                        ? theme.colorScheme.error
                        : null,
                  ),
                  if (envelope.reservedForPlansCents > 0)
                    _Metric(
                      label: '为专项目标预留',
                      cents: envelope.reservedForPlansCents,
                    ),
                  if (envelope.reservedForPlansCents > 0) ...[
                    _Metric(
                      label: '实际可花',
                      cents: envelope.spendableCents,
                      key: ValueKey('budget-spendable:${envelope.planId}'),
                    ),
                    if (envelope.overReservedCents > 0)
                      _Metric(
                        label: '超出额度',
                        cents: envelope.overReservedCents,
                        color: theme.colorScheme.error,
                      ),
                  ],
                  if (envelope.dailyAvailableCents case final daily?)
                    _Metric(
                      label: '今日还能花',
                      cents: daily,
                      key: ValueKey('budget-daily:${envelope.planId}'),
                    ),
                ],
              ),
              if (envelope.incomeLinked &&
                  envelope.direction == PlanDirection.outflow &&
                  envelope.scope == BudgetScope.total) ...[
                const SizedBox(height: 12),
                switch (envelope.incomeLinkedReferenceCents) {
                  null => Text(
                    '收入联动：请先录入收入计划',
                    key: const ValueKey('budget-income-missing'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  final reference => Row(
                    children: [
                      Expanded(
                        child: Text(
                          '收入联动参考上限 ¥ ${Money(reference)}（软约束）',
                          key: const ValueKey('budget-income-reference'),
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      TextButton(
                        key: const ValueKey('budget-income-apply'),
                        onPressed: () => onApplyIncomeLinked(reference),
                        child: const Text('一键套用'),
                      ),
                    ],
                  ),
                },
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric({
    super.key,
    required this.label,
    required this.cents,
    this.color,
  });

  final String label;
  final int cents;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      width: 96,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            '¥ ${Money(cents)}',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: color,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

String _periodName(BudgetPeriodUnit period, int interval) {
  if (interval == 1) {
    return switch (period) {
      BudgetPeriodUnit.day => '今日',
      BudgetPeriodUnit.week => '本周',
      BudgetPeriodUnit.month => '本月',
      BudgetPeriodUnit.quarter => '本季',
      BudgetPeriodUnit.year => '今年',
    };
  }
  final unit = switch (period) {
    BudgetPeriodUnit.day => '天',
    BudgetPeriodUnit.week => '周',
    BudgetPeriodUnit.month => '个月',
    BudgetPeriodUnit.quarter => '个季度',
    BudgetPeriodUnit.year => '年',
  };
  return '每$interval$unit';
}

String _directionName(PlanDirection direction) =>
    direction == PlanDirection.inflow ? '收入' : '支出';

String _dateRange(DateTime start, DateTime end) {
  final last = DateTime(
    end.year,
    end.month,
    end.day,
  ).subtract(const Duration(days: 1));
  if (start.year == last.year &&
      start.month == last.month &&
      start.day == last.day) {
    return '${start.month}月${start.day}日';
  }
  if (start.year == last.year && start.month == last.month) {
    return '${start.month}月${start.day}日–${last.day}日';
  }
  if (start.year == last.year) {
    return '${start.month}月${start.day}日–${last.month}月${last.day}日';
  }
  return '${start.year}年${start.month}月${start.day}日'
      '–${last.year}年${last.month}月${last.day}日';
}
