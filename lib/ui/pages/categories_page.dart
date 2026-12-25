import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/categories.dart';
import '../../domain/model/category.dart';
import '../advance_labels.dart';
import '../category_visuals.dart';
import '../theme/ledger_theme.dart';
import '../widgets/category_icon_picker.dart';
import '../theme/page_themes.dart';
import '../widgets/ledger_dropdown.dart';
import '../widgets/ledger_empty_state.dart';
import '../widgets/ledger_form_dialog.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/ledger_help_tip.dart';
import '../widgets/ledger_list_tile.dart';
import '../widgets/ledger_section_header.dart';
import '../widgets/ledger_page_shell.dart';
import '../widgets/page_toolbar.dart';
import '../widgets/tab_swipe_physics.dart';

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
  Future<({String name, String? iconKey})?> _askCategory({
    required String title,
    required CategoryKind kind,
    String initialName = '',
    String? initialIconKey,
    bool allowIcon = true,
  }) {
    final controller = TextEditingController(text: initialName);
    var iconKey = initialIconKey;
    return showLedgerDialog<({String name, String? iconKey})>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) {
          final theme = Theme.of(dialogContext);
          void submit() =>
              Navigator.of(dialogContext)
                  .pop((name: controller.text.trim(), iconKey: iconKey));
          Future<void> pickIcon() async {
            final choice = await showCategoryIconPicker(
              dialogContext,
              kind: kind,
              name: controller.text,
              selectedKey: iconKey,
            );
            if (choice == null || !dialogContext.mounted) return;
            setDialogState(() => iconKey = choice.key);
          }

          return LedgerFormDialog(
            title: Text(title),
            confirmLabel: '保存',
            onConfirm: submit,
            child: Row(
              children: [
                if (allowIcon) ...[
                  Tooltip(
                    message: '选择图标',
                    child: InkWell(
                      key: const ValueKey('category-icon-pick'),
                      borderRadius: context.ledgerShapes.circular(14),
                      onTap: pickIcon,
                      child: Container(
                        width: 52,
                        height: 52,
                        decoration: BoxDecoration(
                          color: theme.colorScheme.surfaceContainerHigh,
                          borderRadius: context.ledgerShapes.circular(14),
                        ),
                        child: categoryIconPreview(
                          name: controller.text,
                          kind: kind,
                          iconKey: iconKey,
                          size: 26,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: TextField(
                    controller: controller,
                    autofocus: true,
                    maxLength: 12,
                    decoration: const InputDecoration(labelText: '名称'),
                    onChanged: (_) => setDialogState(() {}),
                    onSubmitted: (_) => submit(),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _addRoot() async {
    final result = await _askCategory(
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

  Future<void> _addChild(Category parent) async {
    final result = await _askCategory(
      title: '在「${parent.name}」下新增小类',
      kind: parent.kind,
    );
    if (result == null || result.name.isEmpty || !mounted) return;
    await _run(
      () => _categories.addChild(
        parentId: parent.id,
        name: result.name,
        iconKey: result.iconKey,
      ),
      '已新增小类「${result.name}」',
    );
  }

  Future<void> _rename(Category category) async {
    final result = await _askCategory(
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

  Future<void> _pickIcon(Category category) async {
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

  Future<void> _setArchived(Category category, bool archived) async {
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
            trailing: LedgerPopupMenu<String>(
              key: ValueKey('category-menu-${category.id}'),
              onSelected: (value) {
                switch (value) {
                  case 'child':
                    _addChild(category);
                  case 'icon':
                    _pickIcon(category);
                  case 'rename':
                    _rename(category);
                  case 'archive':
                    _setArchived(category, !archived);
                }
              },
              itemBuilder: (context) => [
                if (!archived)
                  const PopupMenuItem(value: 'child', child: Text('新增小类')),
                const PopupMenuItem(value: 'icon', child: Text('更换图标')),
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
                  trailing: LedgerPopupMenu<String>(
                    key: ValueKey('category-menu-${child.id}'),
                    onSelected: (value) {
                      switch (value) {
                        case 'icon':
                          _pickIcon(child);
                        case 'rename':
                          _rename(child);
                        case 'archive':
                          _setArchived(child, !childArchived);
                      }
                    },
                    itemBuilder: (context) => [
                      const PopupMenuItem(value: 'icon', child: Text('更换图标')),
                      if (!childArchived)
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
                    contentPadding: const EdgeInsets.only(left: 12, right: 8),
                    leading: _iconBadge(root, size: 28),
                    title: Text(root.name),
                    subtitle: const Text('恢复后重新出现在选择器里'),
                    trailing: TextButton(
                      onPressed: () => _setArchived(root, false),
                      child: const Text('恢复'),
                    ),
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
