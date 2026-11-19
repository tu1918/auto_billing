import 'package:flutter/material.dart';

import '../../domain/model/ledger_view.dart';
import './ledger_list_tile.dart';

/// 待办列表：导入对账批次与 gap 缺口混排。返回用户点开的那一条。
Future<ReconciliationTodo?> showReconciliationTodoSheet(
  BuildContext context, {
  required List<ReconciliationTodo> todos,
  required bool Function(String id) isUnread,
}) {
  return showModalBottomSheet<ReconciliationTodo>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => _TodoSheet(todos: todos, isUnread: isUnread),
  );
}

class _TodoSheet extends StatelessWidget {
  const _TodoSheet({required this.todos, required this.isUnread});

  final List<ReconciliationTodo> todos;
  final bool Function(String id) isUnread;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('待办', style: theme.textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(
              '导入账单里拿不准的流水，以及账单覆盖区间里缺失的日期。',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            if (todos.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Center(
                  child: Text('暂无待办', style: theme.textTheme.bodyMedium),
                ),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 420),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: todos.length,
                  separatorBuilder: (_, _) =>
                      Divider(height: 1, color: colors.outlineVariant),
                  itemBuilder: (context, index) {
                    final todo = todos[index];
                    final unread = isUnread(todo.id);
                    return LedgerListTile(
                      key: ValueKey('reconcile-todo-${todo.id}'),
                      contentPadding: EdgeInsets.zero,
                      onTap: () => Navigator.of(context).pop(todo),
                      leading: SizedBox(
                        width: 12,
                        child: unread
                            ? Container(
                                width: 8,
                                height: 8,
                                decoration: BoxDecoration(
                                  color: colors.error,
                                  shape: BoxShape.circle,
                                ),
                              )
                            : null,
                      ),
                      title: Text(
                        todo.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        todo.detail,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: Icon(
                        todo.kind == ReconciliationTodoKind.importBatch
                            ? Icons.fact_check_outlined
                            : Icons.report_outlined,
                        size: 18,
                        color: colors.onSurfaceVariant,
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
