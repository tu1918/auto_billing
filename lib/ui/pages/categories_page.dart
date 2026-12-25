import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/categories.dart';
import '../../domain/model/category.dart';
import '../advance_labels.dart';
import '../category_visuals.dart';
import '../theme/ledger_theme.dart';
import '../widgets/category_form_dialog.dart';
import '../widgets/ledger_empty_state.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/ledger_help_tip.dart';
import '../widgets/ledger_list_tile.dart';
import '../widgets/ledger_section_header.dart';
import '../widgets/ledger_page_shell.dart';
import '../widgets/page_toolbar.dart';
import '../widgets/tab_swipe_physics.dart';
import 'category_detail_page.dart';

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

  /// 新增 / 改名共用的表单。新增时带图标选择；改名时只改名称。
  Future<void> _addRoot() async {
    final result = await showCategoryFormDialog(
      context,
      title: '新增${categoryKindLabel(_kind)}大类',
      kind: _kind,
    );
    if (result == null || result.name.isEmpty || !mounted) return;
    await _run(
      () => _categories.addRoot(
        kind: _kind,
        name: result.name,
        iconKey: result.iconKey,
      ),
      '已新增大类「${result.name}」',
    );
  }

  /// 整行点进类目详情；新增小类 / 换图标 / 改名 / 停用都在详情页右上「更多操作」。
  Future<void> _openCategory(String categoryId) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => CategoryDetailPage(
          session: widget.session,
          categoryId: categoryId,
          onChanged: widget.onChanged,
        ),
      ),
    );
    if (!mounted) return;
    setState(() {});
    widget.onChanged?.call();
  }

  Widget _iconBadge(Category category, {double size = 36}) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: colors.surfaceContainerHigh,
        borderRadius: context.ledgerShapes.circular(size * 0.32),
      ),
      child: categoryIconWidget(
        category,
        size: size * 0.52,
        color: colors.onSurfaceVariant,
      ),
    );
  }

  Widget _card(Category category, List<Category> children) {
    final theme = Theme.of(context);
    final tree = widget.session.view.categories;
    final archived = tree.isArchived(category.id);
    return LedgerGlassCard(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          LedgerListTile(
            key: ValueKey('category-row-${category.id}'),
            leading: _iconBadge(category),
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
            trailing: Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            onTap: () => _openCategory(category.id),
          ),
          for (final child in children)
            Builder(
              builder: (context) {
                final childArchived = tree.isArchived(child.id);
                return LedgerListTile(
                  key: ValueKey('category-row-${child.id}'),
                  contentPadding: const EdgeInsets.only(left: 16, right: 8),
                  dense: true,
                  leading: _iconBadge(child, size: 28),
                  title: Row(
                    children: [
                      Flexible(child: Text(child.name)),
                      if (childArchived) ...[
                        const SizedBox(width: 6),
                        Text('已停用', style: theme.textTheme.labelSmall),
                      ],
                    ],
                  ),
                  trailing: Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  onTap: () => _openCategory(child.id),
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
    final pad = context.ledgerSpacing.pagePadding;
    return ListView(
      padding: EdgeInsets.fromLTRB(
        pad,
        12,
        pad,
        LedgerPageShell.bottomInsetOf(context),
      ),
      children: [
        if (_busy) const LinearProgressIndicator(),
        LedgerSectionHeader(
          kind == CategoryKind.expense ? '支出类目' : '收入类目',
          padding: const EdgeInsets.fromLTRB(4, 0, 0, 8),
          actions: [
            LedgerHelpTip(
              message: kind == CategoryKind.expense
                  ? '支出大类与小类。旧流水没有类目时显示「未分类」。'
                  : '收入大类与小类。垫付收回不算收入。',
            ),
          ],
        ),
        if (roots.isEmpty)
          LedgerEmptyHint(
            '点右上角「+」新增${kind == CategoryKind.expense ? '支出' : '收入'}大类。',
          )
        else
          for (final root in roots)
            _card(root, tree.childrenOf(root.id, includeArchived: true)),
        if (archived.isNotEmpty) ...[
          const SizedBox(height: 8),
          const LedgerSectionHeader(
            '已停用',
            padding: EdgeInsets.fromLTRB(4, 0, 4, 8),
          ),
          LedgerGlassCard(
            child: Column(
              children: [
                for (final (index, root) in archived.indexed) ...[
                  if (index > 0) const Divider(height: 1),
                  LedgerListTile(
                    key: ValueKey('category-row-${root.id}'),
                    contentPadding: const EdgeInsets.only(left: 12, right: 8),
                    leading: _iconBadge(root, size: 28),
                    title: Text(root.name),
                    subtitle: const Text('恢复后重新出现在选择器里'),
                    trailing: Icon(
                      Icons.chevron_right_rounded,
                      size: 20,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                    onTap: () => _openCategory(root.id),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final foreground =
        theme.appBarTheme.foregroundColor ?? theme.colorScheme.onSurface;
    return LedgerPageShell(
      title: '收支类型',
      toolbar: PageToolbar(
        id: 'page-toolbar-categories',
        pinned: const [],
        singleGroup: true,
        showExtraItem: true,
        extraItem: (openPopover) => GlassButtonGroupItem(
          icon: Icon(
            Icons.add_rounded,
            key: const ValueKey('page-tool-add-category'),
            size: PageToolbar.iconSizeOf(context),
            color: foreground,
          ),
          label: '新增${categoryKindLabel(_kind)}大类',
          enabled: !_busy,
          onTap: _busy ? null : _addRoot,
        ),
      ),
      body: (context, contentTopInset) => Column(
        children: [
          Padding(padding: EdgeInsets.only(top: contentTopInset)),
          TabBar(
            controller: _tabs,
            tabs: const [
              Tab(text: '支出'),
              Tab(text: '收入'),
            ],
          ),
          Expanded(
            child: TabBarView(
              controller: _tabs,
              physics: ledgerTabSwipePhysics,
              children: [
                _tabBody(CategoryKind.expense),
                _tabBody(CategoryKind.income),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
