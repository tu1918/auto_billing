import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/categories.dart';
import '../../domain/model/category.dart';
import '../advance_labels.dart';
import '../category_visuals.dart';
import '../theme/ledger_theme.dart';
import '../theme/page_themes.dart';
import '../widgets/category_form_dialog.dart';
import '../widgets/category_icon_picker.dart';
import '../widgets/ledger_empty_state.dart';
import '../widgets/ledger_form_dialog.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/ledger_list_tile.dart';
import '../widgets/ledger_page_shell.dart';
import '../widgets/ledger_section_header.dart';
import '../widgets/page_toolbar.dart';

/// 收支类型详情：看类目本身与它的小类；新增小类、更换图标、改名、停用 / 恢复
/// 统一收在右上角「更多操作」里。
///
/// 列表只做预览：大类 / 小类行整行点进这里，行尾不再挂三点菜单或行内按钮。
final class CategoryDetailPage extends StatefulWidget {
  const CategoryDetailPage({
    super.key,
    required this.session,
    required this.categoryId,
    this.onChanged,
  });

  final LedgerSession session;
  final String categoryId;
  final VoidCallback? onChanged;

  @override
  State<CategoryDetailPage> createState() => _CategoryDetailPageState();
}

class _CategoryDetailPageState extends State<CategoryDetailPage> {
  late final CategoryUseCase _categories = CategoryUseCase(
    session: widget.session,
  );
  bool _busy = false;

  Category? get _category => widget.session.view.categories.byId(
    widget.categoryId,
  );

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

  Future<void> _addChild() async {
    final category = _category;
    if (category == null) return;
    final result = await showCategoryFormDialog(
      context,
      title: '在「${category.name}」下新增小类',
      kind: category.kind,
    );
    if (result == null || result.name.isEmpty || !mounted) return;
    await _run(
      () => _categories.addChild(
        parentId: category.id,
        name: result.name,
        iconKey: result.iconKey,
      ),
      '已新增小类「${result.name}」',
    );
  }

  Future<void> _rename() async {
    final category = _category;
    if (category == null) return;
    final result = await showCategoryFormDialog(
      context,
      title: '重命名「${category.name}」',
      kind: category.kind,
      initialName: category.name,
      allowIcon: false,
    );
    if (result == null || result.name.isEmpty || result.name == category.name) {
      return;
    }
    if (!mounted) return;
    await _run(
      () => _categories.rename(categoryId: category.id, name: result.name),
      '已改名为「${result.name}」',
    );
  }

  Future<void> _pickIcon() async {
    final category = _category;
    if (category == null) return;
    final choice = await showCategoryIconPicker(
      context,
      kind: category.kind,
      name: category.name,
      selectedKey: category.iconKey,
    );
    if (choice == null || !mounted) return;
    if (choice.key == category.iconKey) return;
    if (choice.key == null) {
      await _run(
        () => _categories.setIcon(categoryId: category.id, iconKey: null),
        '已恢复「${category.name}」的默认图标',
      );
      return;
    }
    await _run(
      () => _categories.setIcon(categoryId: category.id, iconKey: choice.key),
      '已更换「${category.name}」的图标',
    );
  }

  Future<void> _setArchived(bool archived) async {
    final category = _category;
    if (category == null) return;
    if (archived) {
      final confirmed = await showLedgerDialog<bool>(
        context: context,
        builder: (dialogContext) => LedgerFormDialog(
          title: const Text('停用类目？'),
          confirmLabel: '停用',
          onConfirm: () => Navigator.of(dialogContext).pop(true),
          child: Text('「${category.name}」停用后不再出现在选择器里，历史流水继续显示原名。'),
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

  Future<void> _openChild(Category child) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => CategoryDetailPage(
          session: widget.session,
          categoryId: child.id,
          onChanged: widget.onChanged,
        ),
      ),
    );
    if (!mounted) return;
    setState(() {});
    widget.onChanged?.call();
  }

  Widget _iconBadge(Category category, {double size = 44}) {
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tree = widget.session.view.categories;
    final category = _category;
    if (category == null) {
      return LedgerPageShell(
        key: const ValueKey('category-detail-page'),
        title: '类目详情',
        body: (context, contentTopInset) => Padding(
          padding: EdgeInsets.fromLTRB(
            LedgerPageShell.horizontalPadOf(context),
            contentTopInset + 12,
            LedgerPageShell.horizontalPadOf(context),
            LedgerPageShell.bottomInsetOf(context),
          ),
          child: Text(
            '这个类目已经不存在。',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }
    final archived = tree.isArchived(category.id);
    final isRoot = category.parentId == null;
    final parent = tree.byId(category.parentId);
    final children = isRoot
        ? tree.childrenOf(category.id, includeArchived: true)
        : const <Category>[];
    return LedgerPageShell(
      key: const ValueKey('category-detail-page'),
      title: category.name,
      toolbar: PageToolbar(
        id: 'category-detail-toolbar',
        pinned: const [],
        menuActions: [
          if (isRoot && !archived)
            PageToolMenuItem(
              key: const ValueKey('category-detail-add-child'),
              label: '新增小类',
              icon: Icons.add_rounded,
              enabled: !_busy,
              onTap: _addChild,
            ),
          PageToolMenuItem(
            key: const ValueKey('category-detail-icon'),
            label: '更换图标',
            icon: Icons.palette_outlined,
            enabled: !_busy,
            onTap: _pickIcon,
          ),
          if (!archived)
            PageToolMenuItem(
              key: const ValueKey('category-detail-rename'),
              label: '改名',
              icon: Icons.edit_outlined,
              enabled: !_busy,
              onTap: _rename,
            ),
          PageToolMenuItem(
            key: const ValueKey('category-detail-archive'),
            label: archived ? '恢复' : '停用',
            icon: archived ? Icons.restore_rounded : Icons.archive_outlined,
            destructive: !archived,
            enabled: !_busy,
            onTap: () => _setArchived(!archived),
          ),
        ],
        onAction: (_) {},
      ),
      body: (context, contentTopInset) => ListView(
        padding: EdgeInsets.fromLTRB(
          LedgerPageShell.horizontalPadOf(context),
          contentTopInset + 12,
          LedgerPageShell.horizontalPadOf(context),
          LedgerPageShell.bottomInsetOf(context),
        ),
        children: [
          if (_busy) const LinearProgressIndicator(),
          LedgerGlassCard(
            key: const ValueKey('category-detail-summary'),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  _iconBadge(category),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          category.name,
                          key: const ValueKey('category-detail-title'),
                          style: theme.textTheme.titleLarge,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          [
                            categoryKindLabel(category.kind),
                            isRoot ? '大类' : '小类',
                            if (archived) '已停用',
                          ].join(' · '),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        if (parent != null) ...[
                          const SizedBox(height: 2),
                          Text(
                            '所属大类：${parent.name}',
                            key: const ValueKey('category-detail-parent'),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (isRoot) ...[
            const SizedBox(height: 12),
            LedgerSectionHeader(
              '小类',
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
              actions: [
                Text(
                  children.isEmpty ? '暂无' : '${children.length} 个',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            if (children.isEmpty)
              const LedgerEmptyHint('还没有小类。点右上角「更多操作 → 新增小类」添加。')
            else
              LedgerGlassCard(
                child: Column(
                  children: [
                    for (final (index, child) in children.indexed) ...[
                      if (index > 0)
                        Divider(
                          height: 1,
                          indent: 18,
                          endIndent: 14,
                          color: theme.colorScheme.outlineVariant.withValues(
                            alpha: 0.4,
                          ),
                        ),
                      LedgerListTile(
                        key: ValueKey('category-detail-child-${child.id}'),
                        contentPadding: const EdgeInsets.only(
                          left: 16,
                          right: 8,
                        ),
                        dense: true,
                        leading: _iconBadge(child, size: 28),
                        title: Row(
                          children: [
                            Flexible(child: Text(child.name)),
                            if (tree.isArchived(child.id)) ...[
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
                        onTap: () => _openChild(child),
                      ),
                    ],
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}
