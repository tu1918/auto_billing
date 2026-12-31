// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../home_budget_progress.dart';
import '../theme/page_themes.dart';
import 'ledger_list_tile.dart';

/// 选择首页预算进度看哪条预算。
///
/// 返回空字符串表示改回「自动」，null 表示取消选择。
Future<String?> showHomeBudgetProgressPicker(
  BuildContext context, {
  required List<HomeBudgetProgressOption> options,
  required String? selectedRef,
}) {
  return showLedgerModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) {
      final theme = Theme.of(sheetContext);
      return SafeArea(
        child: ListView(
          key: const ValueKey('home-budget-progress-sheet'),
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          children: [
            Text('首页预算进度', style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              '选择首页收支卡底部进度条显示哪条预算。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            LedgerListTile(
              key: const ValueKey('home-budget-option-auto'),
              contentPadding: EdgeInsets.zero,
              title: const Text('自动'),
              subtitle: const Text('优先看总支出预算'),
              trailing: selectedRef == null
                  ? const Icon(Icons.check, size: 18)
                  : null,
              onTap: () => Navigator.of(sheetContext).pop(''),
            ),
            for (final option in options)
              LedgerListTile(
                key: ValueKey('home-budget-option-${option.title}'),
                contentPadding: EdgeInsets.zero,
                title: Text(option.title),
                subtitle: Text(option.subtitle),
                trailing: selectedRef == option.ref
                    ? const Icon(Icons.check, size: 18)
                    : null,
                onTap: () => Navigator.of(sheetContext).pop(option.ref),
              ),
          ],
        ),
      );
    },
  );
}
