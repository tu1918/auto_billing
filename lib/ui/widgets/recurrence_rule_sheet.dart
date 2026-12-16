import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../core/money.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_recurrence.dart';
import '../../domain/rules/report.dart';
import '../pages/recurring_event_editor_page.dart';
import '../theme/page_themes.dart';

/// 弹出生成规则管理。
///
/// 规则只负责对后续将要生成的期次统一口径，不是计划条目：统一列表与收支日历
/// 都不渲染它，修订或删除规则只影响尚未物化的期次。
Future<void> showRecurrenceRuleSheet(
  BuildContext context, {
  required LedgerSession session,
  required ReportPeriod period,
  VoidCallback? onChanged,
}) {
  return showLedgerModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => _RecurrenceRuleSheet(
      session: session,
      period: period,
      onChanged: onChanged,
    ),
  );
}

final class _RecurrenceRuleSheet extends StatelessWidget {
  const _RecurrenceRuleSheet({
    required this.session,
    required this.period,
    this.onChanged,
  });

  final LedgerSession session;
  final ReportPeriod period;
  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final view = session.planRecurrences;
    final rules = view.current.values.toList()
      ..sort((a, b) => a.title.compareTo(b.title));
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '生成规则',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '规则只决定后面还会生成哪些计划；已经生成的计划各自独立，改规则不动它们。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            if (rules.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Text(
                  '还没有生成规则。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              )
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: rules.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final rule = rules[index];
                    final stopped = view.stoppedOn[rule.id] != null;
                    return ListTile(
                      key: ValueKey('recurrence-rule:${rule.id}'),
                      contentPadding: EdgeInsets.zero,
                      title: Text(rule.title),
                      subtitle: Text(
                        '${_unitLabel(rule)} · '
                        '${rule.direction == PlanBudgetDirection.inflow ? '收入' : '支出'}'
                        '${stopped ? ' · 已停止' : ''}',
                      ),
                      trailing: Text(
                        Money(rule.amountCents).toString(),
                        style: theme.textTheme.bodyMedium,
                      ),
                      onTap: () => _edit(context, rule),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _edit(BuildContext context, PlanRecurrenceRule rule) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => RecurringEventEditorPage(
          session: session,
          initialPeriod: period,
          ruleId: rule.id,
          onChanged: onChanged,
        ),
      ),
    );
    if (changed == true && context.mounted) {
      Navigator.of(context).pop();
    }
  }
}

String _unitLabel(PlanRecurrenceRule rule) {
  final unit = switch (rule.unit) {
    PlanRecurrenceUnit.day => '日',
    PlanRecurrenceUnit.week => '周',
    PlanRecurrenceUnit.month => '月',
    PlanRecurrenceUnit.quarter => '季',
    PlanRecurrenceUnit.year => '年',
  };
  return rule.interval == 1 ? '每$unit' : '每 ${rule.interval} $unit';
}
