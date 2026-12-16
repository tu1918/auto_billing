// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/budget.dart';
import '../../application/usecases/budget_transfer.dart';
import '../../application/usecases/plan_budget.dart';
import '../../core/money.dart';
import '../../domain/model/budget.dart';
import '../../domain/model/budget_view.dart';
import '../../domain/model/planning.dart';
import '../../domain/model/plan_budget.dart';
import '../adapters/budget_entry_plan_adapter.dart';
import '../theme/ledger_theme.dart';
import '../widgets/budget_entry_dialog.dart';
import '../widgets/budget_pace_bar.dart';
import '../widgets/budget_transfer_dialog.dart';
import '../widgets/ledger_app_bar.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/ledger_dropdown.dart';
import '../theme/page_themes.dart';
import '../widgets/ledger_form_dialog.dart';
import '../widgets/ledger_help_tip.dart';
import '../widgets/plan_settlement_link.dart';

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
      () => createUnifiedBudgetFromEntry(session: widget.session, input: input),
    );
  }

  Future<void> _addTransfer() async {
    final input = await showBudgetTransferDialog(
      context,
      view: widget.session.budgetNow,
      now: widget.session.now,
    );
    if (input == null) return;
    await _run(
      () => BudgetTransferUseCase(session: widget.session).add(
        fromBudgetId: input.fromBudgetId,
        toBudgetId: input.toBudgetId,
        amountCents: input.amountCents,
        occurredAt: input.occurredAt,
        semantics: input.semantics,
        note: input.note,
      ),
    );
  }

  Future<void> _settle(String transferId) async {
    await _run(
      () =>
          BudgetTransferUseCase(session: widget.session)
              .settle(transferId: transferId, occurredAt: widget.session.now),
    );
  }

  Future<void> _forgive(String transferId) async {
    await _run(
      () => BudgetTransferUseCase(session: widget.session).forgive(transferId),
    );
  }

  /// 收入联动软约束：一键把本期额度改成参考上限；不动其他字段。
  Future<void> _applyIncomeLinked(
    BudgetEnvelope envelope,
    int referenceCents,
  ) async {
    setState(() => _busy = true);
    try {
      if (isUnifiedBudgetNode(widget.session, envelope.planId)) {
        await reviseUnifiedBudgetFromEntry(
          session: widget.session,
          nodeId: envelope.planId,
          input: BudgetReviseInput(
            allocatedCents: referenceCents,
            rolloverPolicy: envelope.rolloverPolicy,
            dailyPacingEnabled: envelope.dailyPacingEnabled,
            dailyPaceCents: envelope.dailyPaceCents,
          ),
        );
      } else {
        await BudgetUseCase(session: widget.session).revise(
          planId: envelope.planId,
          effectiveFrom: DateTime(
            widget.session.now.year,
            widget.session.now.month,
            widget.session.now.day,
          ),
          allocatedCents: referenceCents,
        );
      }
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
    await _run(() {
      if (isUnifiedBudgetNode(widget.session, envelope.planId)) {
        return PlanBudgetUseCase(session: widget.session).seal(
          SealPlanBudget(
            nodeId: envelope.planId,
            effectiveOn: widget.session.now,
          ),
        );
      }
      return _usecase.close(envelope.planId, effectiveFrom: widget.session.now);
    });
  }

  Future<void> _revise(BudgetEnvelope envelope) async {
    final input = await showBudgetReviseDialog(
      context,
      initialCents: envelope.allocatedCents,
      initialRolloverPolicy: envelope.rolloverPolicy,
      initialDailyPacingEnabled: envelope.dailyPacingEnabled,
      initialDailyPaceCents: envelope.dailyPaceCents,
    );
    if (input == null) return;
    await _run(() {
      if (isUnifiedBudgetNode(widget.session, envelope.planId)) {
        return reviseUnifiedBudgetFromEntry(
          session: widget.session,
          nodeId: envelope.planId,
          input: input,
        );
      }
      return _usecase.revise(
        planId: envelope.planId,
        effectiveFrom: widget.session.now,
        allocatedCents: input.allocatedCents,
        rolloverPolicy: input.rolloverPolicy,
        dailyPacingEnabled: input.dailyPacingEnabled,
        dailyPaceCents: input.dailyPaceCents,
      );
    });
  }

  Future<void> _link(BudgetEnvelope envelope) async {
    final node = widget.session.planBudgetView.byId(envelope.planId);
    if (node == null) return;
    final linked = await linkExistingTxnToNode(
      context: context,
      session: widget.session,
      node: node,
    );
    if (!linked || !mounted) return;
    setState(() {});
    widget.onChanged?.call();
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
            key: const ValueKey('budget-transfer-add'),
            tooltip: '预算调拨',
            onPressed: _busy ? null : _addTransfer,
            icon: const Icon(Icons.swap_horiz),
          ),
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
          _OpenBorrowsSection(
            session: widget.session,
            busy: _busy,
            onSettle: _settle,
            onForgive: _forgive,
          ),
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
                  onLink: () => _link(envelope),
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
    required this.onLink,
    required this.onApplyIncomeLinked,
  });

  final BudgetEnvelope envelope;
  final LedgerSession session;
  final VoidCallback onClose;
  final VoidCallback onEdit;
  final VoidCallback onRevise;
  final VoidCallback onLink;
  final ValueChanged<int> onApplyIncomeLinked;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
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
                      } else if (value == 'link') {
                        onLink();
                      } else if (value == 'close') {
                        onClose();
                      }
                    },
                    itemBuilder: (_) => [
                      const PopupMenuItem(value: 'revise', child: Text('修订预算')),
                      if (session.planBudgetView.byId(envelope.planId) != null)
                        const PopupMenuItem(
                          value: 'link',
                          child: Text('关联已有流水'),
                        ),
                      const PopupMenuItem(value: 'close', child: Text('关闭预算')),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 12),
              BudgetAvailabilityBars(envelope: envelope),
              const SizedBox(height: 12),
              Wrap(
                spacing: 16,
                runSpacing: 8,
                children: [
                  _Metric(label: '已用', cents: envelope.actualCents),
                  if (envelope.carriedCents != 0)
                    _Metric(
                      label: '结转',
                      cents: envelope.carriedCents,
                      key: ValueKey('budget-carried:${envelope.planId}'),
                    ),
                  _Metric(label: '已承诺', cents: envelope.committedCents),
                  _Metric(label: '预计', cents: envelope.forecastCents),
                  _Metric(
                    label: '扣除承诺后可用',
                    cents: envelope.freeAfterCommittedCents,
                    color: envelope.freeAfterCommittedCents < 0
                        ? theme.colorScheme.error
                        : null,
                  ),
                  if (envelope.reservedForPlansCents > 0)
                    _Metric(
                      label: '为计划安排',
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
                ],
              ),
              if (envelope.hasPace) ...[
                const SizedBox(height: 12),
                _PaceTracker(envelope: envelope),
              ],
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

/// 节奏追踪条：已花 vs 应花，偏离展示在右侧。
class _PaceTracker extends StatelessWidget {
  const _PaceTracker({required this.envelope});

  final BudgetEnvelope envelope;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final shapes =
        theme.extension<LedgerShapes>() ?? const LedgerShapes.fallback();
    final variance = envelope.paceVarianceCents;
    final over = variance > 0;
    final expected = envelope.expectedSpentCents;
    // 进度基于目标节奏，方便看实际是不是走超了。
    final ratio = expected > 0
        ? (envelope.actualCents / expected).clamp(0.0, 1.5)
        : 0.0;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: .35),
        borderRadius: shapes.chipRadius,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '节奏追踪 · 目标 ¥ ${Money(envelope.dailyPaceCents ?? 0)}/天',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              Text(
                over
                    ? '超节奏 ¥ ${Money(variance)}'
                    : '低于节奏 ¥ ${Money(-variance)}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: over
                      ? theme.colorScheme.error
                      : theme.colorScheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: shapes.chipRadius,
            child: LinearProgressIndicator(
              minHeight: 4,
              value: ratio.clamp(0.0, 1.0),
              color: over ? theme.colorScheme.error : theme.colorScheme.primary,
              backgroundColor: theme.colorScheme.surfaceContainerHighest,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '已花 ¥ ${Money(envelope.actualCents)} / '
            '应花 ¥ ${Money(expected)}（第 ${envelope.daysElapsed} 天）',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

/// 未结清借调列表。空则不渲染，有内容时置于预算卡片上方。
class _OpenBorrowsSection extends StatelessWidget {
  const _OpenBorrowsSection({
    required this.session,
    required this.busy,
    required this.onSettle,
    required this.onForgive,
  });

  final LedgerSession session;
  final bool busy;
  final ValueChanged<String> onSettle;
  final ValueChanged<String> onForgive;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final borrows = session.budgetTransfers.openBorrows;
    if (borrows.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: LedgerGlassCard(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '未结清借调',
                key: const ValueKey('budget-borrows-title'),
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 4),
              Text(
                '预算池之间的临时借调，补回或豁免后从列表消失。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              for (final (index, record) in borrows.indexed) ...[
                if (index > 0) const Divider(height: 20),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${_budgetLabel(record.fromBudgetId)} '
                            '→ ${_budgetLabel(record.toBudgetId)} · '
                            '¥ ${Money(record.amountCents)}',
                            key: ValueKey('budget-borrow:${record.id}'),
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (record.note case final note?)
                            Text(
                              note,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                        ],
                      ),
                    ),
                    TextButton(
                      key: ValueKey('budget-borrow-settle:${record.id}'),
                      onPressed: busy ? null : () => onSettle(record.id),
                      child: const Text('补回'),
                    ),
                    TextButton(
                      key: ValueKey('budget-borrow-forgive:${record.id}'),
                      onPressed: busy ? null : () => onForgive(record.id),
                      child: const Text('豁免'),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  String _budgetLabel(String planId) {
    final envelopes = session.budgetNow.envelopes;
    for (final envelope in envelopes) {
      if (envelope.planId != planId) continue;
      final scope = envelope.scope == BudgetScope.category
          ? session.view.categories.pathOf(envelope.categoryId) ?? planId
          : '总计';
      return scope;
    }
    return planId;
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
