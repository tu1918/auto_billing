// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../theme/page_themes.dart';
import '../widgets/ledger_glass_card.dart';

enum PlanCreateKind { expensePlan, savingPlan, recurringEvent }

/// 规划页唯一的创建入口：先选场景，再进入对应表单。
Future<PlanCreateKind?> showPlanCreateSheet(BuildContext context) {
  return showLedgerModalBottomSheet<PlanCreateKind>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => const _PlanCreateSheet(),
  );
}

class _PlanCreateSheet extends StatelessWidget {
  const _PlanCreateSheet();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget option({
      required PlanCreateKind kind,
      required IconData icon,
      required String title,
      required String subtitle,
    }) => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: LedgerGlassCard(
        child: ListTile(
          key: ValueKey('plan-create-${kind.name}'),
          leading: CircleAvatar(child: Icon(icon)),
          title: Text(title),
          subtitle: Text(subtitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).pop(kind),
        ),
      ),
    );

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('新建', style: theme.textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(
              '支出计划分额度预算和支出目标；攒钱记计划；工资房租这类重复收支记周期事件。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            option(
              kind: PlanCreateKind.expensePlan,
              icon: Icons.pie_chart_outline,
              title: '支出计划',
              subtitle: '定额度做预算，或定目标攒一笔支出；可列明细、拆子计划',
            ),
            option(
              kind: PlanCreateKind.savingPlan,
              icon: Icons.savings_outlined,
              title: '攒钱计划',
              subtitle: '开始时间、可选结束日、可选目标金额；也可以只记每月存多少',
            ),
            option(
              kind: PlanCreateKind.recurringEvent,
              icon: Icons.event_repeat_outlined,
              title: '周期事件',
              subtitle: '工资、房租、订阅等重复收支；一次性的走待收待还',
            ),
          ],
        ),
      ),
    );
  }
}
