import 'package:flutter/material.dart';

import '../../domain/model/ledger_view.dart';
import '../theme/page_themes.dart';
import './ledger_list_tile.dart';

/// 待办列表：导入对账批次与 gap 缺口混排。
/// 返回用户点「处理」或点开的那一条；单条 / 全部已读只改未读标记。
Future<ReconciliationTodo?> showReconciliationTodoSheet(
  BuildContext context, {
  required List<ReconciliationTodo> todos,
  required bool Function(String id) isUnread,
  required Future<void> Function(Iterable<String> ids) onMarkRead,
}) {
  return showLedgerModalBottomSheet<ReconciliationTodo>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => _TodoSheet(
      todos: todos,
      isUnread: isUnread,
      onMarkRead: onMarkRead,
    ),
  );
}

class _TodoSheet extends StatefulWidget {
  const _TodoSheet({
    required this.todos,
    required this.isUnread,
    required this.onMarkRead,
  });

  final List<ReconciliationTodo> todos;
  final bool Function(String id) isUnread;
  final Future<void> Function(Iterable<String> ids) onMarkRead;

  @override
  State<_TodoSheet> createState() => _TodoSheetState();
}

class _TodoSheetState extends State<_TodoSheet> {
  /// 本次弹层里已经点过已读的条目，避免等上层刷新才消失。
  final _marked = <String>{};
  bool _busy = false;

  bool _unread(ReconciliationTodo todo) =>
      !_marked.contains(todo.id) && widget.isUnread(todo.id);

  Future<void> _markRead(Iterable<String> ids) async {
    final pending = [
      for (final id in ids)
        if (_unreadId(id)) id,
    ];
    if (pending.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      await widget.onMarkRead(pending);
      if (mounted) setState(() => _marked.addAll(pending));
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text('标记已读失败：$error')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool _unreadId(String id) => !_marked.contains(id) && widget.isUnread(id);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final unread = [
      for (final todo in widget.todos)
        if (_unread(todo)) todo.id,
    ];
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('待办', style: theme.textTheme.titleLarge),
                      const SizedBox(height: 4),
                      Text(
                        '导入账单里拿不准的流水，以及账单覆盖区间里缺失的日期。',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                if (unread.isNotEmpty)
                  TextButton.icon(
                    key: const ValueKey('reconcile-todo-mark-all'),
                    onPressed: _busy
                        ? null
                        : () => _markRead([
                            for (final todo in widget.todos) todo.id,
                          ]),
                    icon: const Icon(Icons.done_all, size: 18),
                    label: const Text('全部已读'),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            if (widget.todos.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Center(
                  child: Text('有需要核对的流水时会出现在这里', style: theme.textTheme.bodyMedium),
                ),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 420),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: widget.todos.length,
                  separatorBuilder: (_, _) =>
                      Divider(height: 1, color: colors.outlineVariant),
                  itemBuilder: (context, index) {
                    final todo = widget.todos[index];
                    final isUnread = _unread(todo);
                    return LedgerListTile(
                      key: ValueKey('reconcile-todo-${todo.id}'),
                      contentPadding: EdgeInsets.zero,
                      onTap: () => Navigator.of(context).pop(todo),
                      leading: SizedBox(
                        width: 12,
                        child: isUnread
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
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (isUnread)
                            IconButton(
                              key: ValueKey(
                                'reconcile-todo-read-${todo.id}',
                              ),
                              tooltip: '标为已读',
                              visualDensity: VisualDensity.compact,
                              onPressed: _busy
                                  ? null
                                  : () => _markRead([todo.id]),
                              icon: const Icon(
                                Icons.mark_email_read_outlined,
                                size: 18,
                              ),
                            ),
                          TextButton(
                            key: ValueKey(
                              'reconcile-todo-handle-${todo.id}',
                            ),
                            onPressed: () =>
                                Navigator.of(context).pop(todo),
                            child: const Text('处理'),
                          ),
                        ],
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
