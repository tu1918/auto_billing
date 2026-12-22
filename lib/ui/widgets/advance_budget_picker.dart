// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../core/money.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_semantics.dart';
import '../../domain/model/planning.dart';
import '../theme/page_themes.dart';
import 'ledger_list_tile.dart';

/// 垫付可以占用的一条分配预算。
final class AdvanceBudgetOption {
  const AdvanceBudgetOption({
    required this.id,
    required this.title,
    this.remainingCents,
  });

  final String id;
  final String title;

  /// 当前实际可花（已扣除垫付占用）；空表示当前期间取不到预算视图。
  final int? remainingCents;
}

/// 当前可选的占用预算：有效的支出预算根节点与尚未迁移的旧预算。
List<AdvanceBudgetOption> advanceBudgetOptions(LedgerSession session) {
  final envelopes = {
    for (final envelope in session.budgetNow.envelopes)
      envelope.planId: envelope,
  };
  final lifecycle = session.planBudgetLifecycleOn(session.now);
  final result = <AdvanceBudgetOption>[];
  final seen = <String>{};
  for (final node in session.planBudgetView.nodes) {
    if (node.parentId != null) continue;
    if (node.direction != PlanBudgetDirection.outflow) continue;
    final policy = session.planSemantics.of(node.id);
    if ((policy?.usage ?? PlanUsage.budget) != PlanUsage.budget) continue;
    if (!lifecycle.isActive(session.planBudgetView, node.id)) continue;
    if (!seen.add(node.id)) continue;
    final envelope = envelopes[node.id];
    result.add(
      AdvanceBudgetOption(
        id: node.id,
        title: node.title,
        remainingCents: envelope?.spendableAvailableCents,
      ),
    );
  }
  for (final entry in envelopes.entries) {
    if (seen.contains(entry.key)) continue;
    final envelope = entry.value;
    if (envelope.direction != PlanDirection.outflow) continue;
    result.add(
      AdvanceBudgetOption(
        id: entry.key,
        title: '支出预算 ¥ ${Money(envelope.effectiveAllocatedCents)}',
        remainingCents: envelope.spendableAvailableCents,
      ),
    );
  }
  return result;
}

/// 选择这笔垫付要占用的预算；返回空字符串表示不占用，null 表示取消选择。
Future<String?> showAdvanceBudgetPicker(
  BuildContext context, {
  required List<AdvanceBudgetOption> options,
  String? selectedId,
}) {
  return showLedgerModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) {
      final theme = Theme.of(sheetContext);
      return SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          children: [
            Text('占用预算（可选）', style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              '垫付会按「原预算 − 垫付 = 实际预算」占用对应的分配预算；报销到账或核销后释放。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            LedgerListTile(
              key: const ValueKey('advance-budget-none'),
              contentPadding: EdgeInsets.zero,
              title: const Text('不占用预算'),
              trailing: selectedId == null
                  ? const Icon(Icons.check, size: 18)
                  : null,
              onTap: () => Navigator.of(sheetContext).pop(''),
            ),
            for (final option in options)
              LedgerListTile(
                key: ValueKey('advance-budget-${option.id}'),
                contentPadding: EdgeInsets.zero,
                title: Text(option.title),
                subtitle: option.remainingCents == null
                    ? null
                    : Text('实际可花 ¥ ${Money(option.remainingCents!)}'),
                trailing: selectedId == option.id
                    ? const Icon(Icons.check, size: 18)
                    : null,
                onTap: () => Navigator.of(sheetContext).pop(option.id),
              ),
          ],
        ),
      );
    },
  );
}