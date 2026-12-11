import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/categories.dart';
import '../../domain/model/category.dart';
import '../advance_labels.dart';
import '../widgets/ledger_list_tile.dart';
import '../widgets/ledger_app_bar.dart';
import '../widgets/ledger_dropdown.dart';
import '../widgets/tab_swipe_physics.dart';
import '../theme/page_themes.dart';

/// 收支类型的类目树维护：支出 / 收入两个 tab，大类下挂小类。
final class CategoriesPage extends StatefulWidget {
  const CategoriesPage({super.key, required this.session, this.onChanged});

  final LedgerSession session;
  final VoidCallback? onChanged;

  @override
  State<CategoriesPage> createState() => _CategoriesPageState();
}

class _CategoriesPageState extends State<CategoriesPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this);
  late final CategoryUseCase _categories = CategoryUseCase(
    session: widget.session,
  );
  bool _busy = false;

  CategoryKind get _kind =>
      _tabs.index == 0 ? CategoryKind.expense : CategoryKind.income;

  @override
  void initState() {
    super.initState();
    _tabs.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  void _message(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _run(Future<void> Function() action, String success) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      if (!mounted) return;
      setState(() {});
      widget.onChanged?.call();
      _message(success);
    } catch (error) {
      if (mounted) _message('$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _askName({required String title, String initial = ''}) {
    final controller = TextEditingController(text: initial);
    return showLedgerDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 12,
          decoration: const InputDecoration(labelText: '名称'),
          onSubmitted: (value) => Navigator.of(dialogContext).pop(value.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(controller.text.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
  }

  Future<void> _addRoot() async {
    final name = await _askName(title: '新增${categoryKindLabel(_kind)}大类');
    if (name == null || name.isEmpty || !mounted) return;
    await _run(
      () => _categories.addRoot(kind: _kind, name: name),
      '已新增大类「$name」',
    );
  }

  Future<void> _addChild(Category parent) async {
    final name = await _askName(title: '在「${parent.name}」下新增小类');
    if (name == null || name.isEmpty || !mounted) return;
    await _run(
      () => _categories.addChild(parentId: parent.id, name: name),
      '已新增小类「$name」',
    );
  }

  Future<void> _rename(Category category) async {
    final name = await _askName(
      title: '重命名「${category.name}」',
      initial: category.name,
    );
    if (name == null || name.isEmpty || name == category.name || !mounted) {
      return;
    }
    await _run(
      () => _categories.rename(categoryId: category.id, name: name),
      '已改名为「$name」',
    );
  }

  Future<void> _setArchived(Category category, bool archived) async {
    if (archived) {
      final confirmed = await showLedgerDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('停用类目？'),
          content: Text('「${category.name}」停用后不再出现在选择器里，历史流水继续显示原名。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('停用'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    await _run(
      () =>
          _categories.setArchived(categoryId: category.id, archived: archived),
      archived ? '已停用「${category.name}」' : '已恢复「${category.name}」',
    );
  }

  Widget _card(Category category, List<Category> children) {
    final theme = Theme.of(context);
    final tree = widget.session.view.categories;
    final archived = tree.isArchived(category.id);
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Column(
        children: [
          LedgerListTile(
            title: Row(
              children: [
                Flexible(child: Text(category.name)),
                if (archived) ...[
                  const SizedBox(width: 6),
                  Text('已停用', style: theme.textTheme.labelSmall),
                ],
              ],
            ),
            subtitle: Text(
              children.isEmpty ? '没有小类' : '${children.length} 个小类',
              style: theme.textTheme.bodySmall,
            ),
            trailing: LedgerPopupMenu<String>(
              onSelected: (value) {
                switch (value) {
                  case 'child':
                    _addChild(category);
                  case 'rename':
                    _rename(category);
                  case 'archive':
                    _setArchived(category, !archived);
                }
              },
              itemBuilder: (context) => [
                if (!archived)
                  const PopupMenuItem(value: 'child', child: Text('新增小类')),
                if (!archived)
                  const PopupMenuItem(value: 'rename', child: Text('改名')),
                PopupMenuItem(
                  value: 'archive',
                  child: Text(archived ? '恢复' : '停用'),
                ),
              ],
            ),
          ),
          for (final child in children)
            Builder(
              builder: (context) {
                final childArchived = tree.isArchived(child.id);
                return LedgerListTile(
                  contentPadding: const EdgeInsets.only(left: 32, right: 8),
                  dense: true,
                  leading: Icon(
                    Icons.subdirectory_arrow_right,
                    size: 16,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  title: Row(
                    children: [
                      Flexible(child: Text(child.name)),
                      if (childArchived) ...[
                        const SizedBox(width: 6),
                        Text('已停用', style: theme.textTheme.labelSmall),
                      ],
                    ],
                  ),
                  trailing: LedgerPopupMenu<String>(
                    onSelected: (value) {
                      switch (value) {
                        case 'rename':
                          _rename(child);
                        case 'archive':
                          _setArchived(child, !childArchived);
                      }
                    },
                    itemBuilder: (context) => [
                      const PopupMenuItem(value: 'rename', child: Text('改名')),
                      PopupMenuItem(
                        value: 'archive',
                        child: Text(childArchived ? '恢复' : '停用'),
                      ),
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _tabBody(CategoryKind kind) {
    final tree = widget.session.view.categories;
    final roots = tree.rootsOf(kind);
    final archived = tree
        .archivedOf(kind)
        .where((node) => node.parentId == null)
        .toList();
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 96),
      children: [
        if (_busy) const LinearProgressIndicator(),
        Text(
          kind == CategoryKind.expense
              ? '支出大类与小类。旧流水没有类目时显示「未分类」。'
              : '收入大类与小类。垫付收回不算收入。',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        for (final root in roots)
          _card(root, tree.childrenOf(root.id, includeArchived: true)),
        if (archived.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text('已停用', style: Theme.of(context).textTheme.titleSmall),
          for (final root in archived)
            LedgerListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(root.name),
              subtitle: const Text('恢复后重新出现在选择器里'),
              trailing: TextButton(
                onPressed: () => _setArchived(root, false),
                child: const Text('恢复'),
              ),
            ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: LedgerAppBar(
        title: const Text('收支类型'),
        bottom: TabBar(
          controller: _tabs,
          tabs: const [
            Tab(text: '支出'),
            Tab(text: '收入'),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _addRoot,
        icon: const Icon(Icons.add),
        label: Text('新增${categoryKindLabel(_kind)}大类'),
      ),
      body: TabBarView(
        controller: _tabs,
        physics: ledgerTabSwipePhysics,
        children: [
          _tabBody(CategoryKind.expense),
          _tabBody(CategoryKind.income),
        ],
      ),
    );
  }
}
