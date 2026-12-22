// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../theme/page_themes.dart';
import 'ledger_glass_card.dart';

/// 创建托盘里的一种可选类型：图标 + 标题 + 一句说明。
final class PlanCreateType<T> {
  const PlanCreateType({
    required this.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
  });

  final Key key;
  final IconData icon;
  final String title;
  final String subtitle;
  final T value;
}

/// 创建入口的类型托盘：一个入口能创建不止一种类型时，先用底部托盘列出
/// 可创建的类型，选定后再进入该类型独立的创建页。
///
/// 托盘只负责选类型，表单字段交给对应创建页，避免几种类型混在一张表里。
Future<T?> showPlanCreateTray<T>(
  BuildContext context, {
  required String title,
  String? hint,
  required List<PlanCreateType<T>> types,
}) {
  return showLedgerModalBottomSheet<T>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) =>
        _PlanCreateTray<T>(title: title, hint: hint, types: types),
  );
}

class _PlanCreateTray<T> extends StatelessWidget {
  const _PlanCreateTray({
    required this.title,
    required this.hint,
    required this.types,
  });

  final String title;
  final String? hint;
  final List<PlanCreateType<T>> types;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: theme.textTheme.titleLarge),
            if (hint != null) ...[
              const SizedBox(height: 4),
              Text(
                hint!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 16),
            for (final type in types)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: LedgerGlassCard(
                  child: ListTile(
                    key: type.key,
                    leading: CircleAvatar(child: Icon(type.icon)),
                    title: Text(type.title),
                    subtitle: Text(type.subtitle),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).pop(type.value),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
