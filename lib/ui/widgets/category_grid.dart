import 'package:flutter/material.dart';

import '../../domain/model/category.dart';
import '../category_visuals.dart';
import '../theme/ledger_theme.dart';

/// 类目图标网格：大类平铺，点选后成为当前类目；带下级的大类再点一次
/// 或首次点选时展开二级图标，二级类目就在同一块区域里继续选。
class CategoryGrid extends StatefulWidget {
  const CategoryGrid({
    super.key,
    required this.tree,
    required this.kind,
    required this.selectedId,
    required this.onSelected,
    this.includeUnclassified = true,
    this.frequentCategoryIds = const [],
  });

  final CategoryTree tree;
  final CategoryKind kind;
  final String? selectedId;
  final ValueChanged<String?> onSelected;

  /// 第一格是否提供「未分类」。编辑已归类流水时用来清除类目。
  final bool includeUnclassified;

  /// 顶部「常用」区展示的类目 id，按传入顺序排列；为空时不显示常用区。
  final List<String> frequentCategoryIds;

  @override
  State<CategoryGrid> createState() => _CategoryGridState();
}

class _CategoryGridState extends State<CategoryGrid> {
  static const _columns = 5;
  static const _gap = 4.0;

  String? _expandedRootId;
  String? _lastSelectedId;

  @override
  void initState() {
    super.initState();
    _lastSelectedId = widget.selectedId;
    _expandedRootId = _rootIdOf(widget.selectedId);
  }

  @override
  void didUpdateWidget(CategoryGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selectedId == _lastSelectedId) return;
    _lastSelectedId = widget.selectedId;
    final rootId = _rootIdOf(widget.selectedId);
    if (rootId != null) _expandedRootId = rootId;
  }

  String? _rootIdOf(String? id) {
    var node = widget.tree.byId(id);
    final seen = <String>{};
    while (node != null) {
      if (node.parentId == null) return node.id;
      if (!seen.add(node.id)) return null;
      node = widget.tree.byId(node.parentId);
    }
    return null;
  }

  void _select(String? id) => widget.onSelected(id);

  void _tapRoot(Category root) {
    final children = widget.tree.childrenOf(root.id);
    if (children.isEmpty) {
      setState(() => _expandedRootId = null);
      _select(root.id);
      return;
    }
    final active = _rootIdOf(widget.selectedId) == root.id;
    if (active && _expandedRootId == root.id) {
      setState(() => _expandedRootId = null);
      return;
    }
    _select(root.id);
    setState(() => _expandedRootId = root.id);
  }

  Widget _tile({
    required String label,
    required Widget Function(Color foreground) icon,
    required bool selected,
    required bool expandable,
    required bool expanded,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final foreground = selected
        ? colors.onPrimaryContainer
        : colors.onSurfaceVariant;

    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkWell(
        onTap: onTap,
        borderRadius: context.ledgerShapes.chipRadius,
        child: Ink(
          decoration: BoxDecoration(
            color: selected ? colors.primaryContainer : Colors.transparent,
            border: selected
                ? Border.all(color: colors.primary, width: 1)
                : null,
            borderRadius: context.ledgerShapes.chipRadius,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  icon(foreground),
                  if (expandable)
                    Positioned(
                      right: -8,
                      bottom: -2,
                      child: Icon(
                        expanded ? Icons.arrow_drop_up : Icons.arrow_drop_down,
                        size: 13,
                        color: foreground,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 5),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: foreground,
                  fontWeight: selected ? FontWeight.w600 : null,
                  height: 1.1,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(List<Widget> tiles, double tileWidth) {
    return Row(
      children: [
        for (var i = 0; i < _columns; i++) ...[
          SizedBox(
            width: tileWidth,
            child: i < tiles.length ? tiles[i] : const SizedBox.shrink(),
          ),
          if (i != _columns - 1) const SizedBox(width: _gap),
        ],
      ],
    );
  }

  List<List<Category?>> _rootRows(List<Category> roots) {
    final items = <Category?>[if (widget.includeUnclassified) null, ...roots];
    return [
      for (var start = 0; start < items.length; start += _columns)
        items.sublist(
          start,
          start + _columns > items.length ? items.length : start + _columns,
        ),
    ];
  }

  Widget _rootTile(Category? root) {
    if (root == null) {
      return _tile(
        label: '未分类',
        icon: (foreground) =>
            Icon(Icons.remove_circle_outline, size: 20, color: foreground),
        selected: widget.selectedId == null,
        expandable: false,
        expanded: false,
        onTap: () => _select(null),
      );
    }
    return _tile(
      label: root.name,
      icon: (foreground) =>
          categoryIconWidget(root, size: 20, color: foreground),
      selected: _rootIdOf(widget.selectedId) == root.id,
      expandable: widget.tree.childrenOf(root.id).isNotEmpty,
      expanded: _expandedRootId == root.id,
      onTap: () => _tapRoot(root),
    );
  }

  Widget _subPanel(Category root) {
    final colors = Theme.of(context).colorScheme;
    final children = widget.tree.childrenOf(root.id);
    if (children.isEmpty) return const SizedBox.shrink();

    final tiles = [
      for (final child in children)
        _tile(
          label: child.name,
          icon: (foreground) =>
              categoryIconWidget(child, size: 20, color: foreground),
          selected: widget.selectedId == child.id,
          expandable: false,
          expanded: false,
          onTap: () => _select(child.id),
        ),
    ];

    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Material(
        color: colors.surfaceContainerHigh,
        borderRadius: context.ledgerShapes.tileRadius,
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final childWidth =
                  (constraints.maxWidth - _gap * (_columns - 1)) / _columns;
              return Column(
                children: [
                  for (var start = 0; start < tiles.length; start += _columns)
                    _row(
                      tiles.sublist(
                        start,
                        start + _columns > tiles.length
                            ? tiles.length
                            : start + _columns,
                      ),
                      childWidth,
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  List<Category> _frequentCategories() {
    final result = <Category>[];
    for (final id in widget.frequentCategoryIds) {
      final category = widget.tree.byId(id);
      if (category == null || category.kind != widget.kind) continue;
      if (widget.tree.isArchived(category.id)) continue;
      if (result.any((item) => item.id == category.id)) continue;
      result.add(category);
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final roots = widget.tree.rootsOf(widget.kind);
    final frequent = _frequentCategories();
    if (roots.isEmpty && !widget.includeUnclassified && frequent.isEmpty) {
      return const SizedBox.shrink();
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final tileWidth =
            (constraints.maxWidth - _gap * (_columns - 1)) / _columns;
        final rows = _rootRows(roots);
        final expandedRoot = roots
            .where((root) => root.id == _expandedRootId)
            .firstOrNull;

        return AnimatedSize(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (frequent.isNotEmpty) ...[
                KeyedSubtree(
                  key: const ValueKey('category-frequent-section'),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text(
                          '常用',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                      _row([
                        for (final category in frequent)
                          _tile(
                            label: category.name,
                            icon: (foreground) => categoryIconWidget(
                              category,
                              size: 20,
                              color: foreground,
                            ),
                            selected: widget.selectedId == category.id,
                            expandable: false,
                            expanded: false,
                            onTap: () => _select(category.id),
                          ),
                      ], tileWidth),
                      const SizedBox(height: 10),
                      Divider(
                        height: 1,
                        thickness: 1,
                        color: colors.outlineVariant,
                      ),
                      const SizedBox(height: 10),
                    ],
                  ),
                ),
              ],
              for (final row in rows) ...[
                _row([for (final root in row) _rootTile(root)], tileWidth),
                if (expandedRoot != null &&
                    row.any((root) => root?.id == expandedRoot.id))
                  _subPanel(expandedRoot),
              ],
            ],
          ),
        );
      },
    );
  }
}
