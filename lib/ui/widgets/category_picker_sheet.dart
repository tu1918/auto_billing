import 'package:flutter/material.dart';

import '../../domain/model/category.dart';
import '../advance_labels.dart';
import '../theme/ledger_theme.dart';
import '../theme/page_themes.dart';
import 'category_grid.dart';
import 'ledger_modal_sheet.dart';

typedef CategoryChoice = ({String? id, bool clear});

/// 大类 / 小类选择器。返回 null 表示取消；`clear` 为 true 表示选「未分类」。
/// [frequentCategoryIds] 是顶部「常用」区的类目 id，按使用频率排好序。
Future<CategoryChoice?> showCategoryPicker(
  BuildContext context, {
  required CategoryTree tree,
  required CategoryKind kind,
  String? selectedId,
  List<String> frequentCategoryIds = const [],
}) {
  return showLedgerModalBottomSheet<CategoryChoice>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => _CategoryPickerSheet(
      tree: tree,
      kind: kind,
      selectedId: selectedId,
      frequentCategoryIds: frequentCategoryIds,
    ),
  );
}

class _CategoryPickerSheet extends StatefulWidget {
  const _CategoryPickerSheet({
    required this.tree,
    required this.kind,
    required this.selectedId,
    this.frequentCategoryIds = const [],
  });

  final CategoryTree tree;
  final CategoryKind kind;
  final String? selectedId;
  final List<String> frequentCategoryIds;

  @override
  State<_CategoryPickerSheet> createState() => _CategoryPickerSheetState();
}

class _CategoryPickerSheetState extends State<_CategoryPickerSheet> {
  late String? _pendingId = widget.selectedId;

  bool get _canConfirm =>
      _pendingId == null || widget.tree.isSelectable(_pendingId);

  String get _pendingLabel {
    final path = widget.tree.pathOf(_pendingId);
    if (path == null) return '未分类';
    return widget.tree.isArchived(_pendingId) ? '$path（已停用）' : path;
  }

  void _confirm() {
    Navigator.of(context).pop((id: _pendingId, clear: _pendingId == null));
  }

  /// 点类目后的处理。
  ///
  /// 没有下级的类目（叶子类目）直接返回并关闭弹层；带下级的大类先展开二级，
  /// 由用户在二级里挑，挑完仍可直接返回。
  void _handleSelected(String? id) {
    if (id == null) {
      // 未分类没有下级：直接返回未分类并关闭弹层。
      Navigator.of(context).pop((id: null, clear: true));
      return;
    }
    if (widget.tree.childrenOf(id).isEmpty) {
      Navigator.of(context).pop((id: id, clear: false));
      return;
    }
    setState(() => _pendingId = id);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final current = widget.tree.byId(widget.selectedId);
    final archivedCurrent =
        current != null && widget.tree.isArchived(current.id) ? current : null;

    return LedgerModalSheet(
      title: '选择类目',
      trailing: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: colors.surfaceContainerHigh,
          borderRadius: context.ledgerShapes.chipRadius,
        ),
        child: Text(
          '${categoryKindLabel(widget.kind)}类目',
          style: theme.textTheme.labelSmall,
        ),
      ),
      maxHeightFactor: 0.82,
      footer: Row(
        children: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          const Spacer(),
          FilledButton(
            onPressed: _canConfirm ? _confirm : null,
            child: const Text('确定'),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (archivedCurrent != null) ...[
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: colors.errorContainer,
                borderRadius: context.ledgerShapes.chipRadius,
              ),
              child: Text(
                '原类目「${widget.tree.pathOf(archivedCurrent.id)}」'
                '已停用，请选择新类目或设为未分类。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onErrorContainer,
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
          CategoryGrid(
            tree: widget.tree,
            kind: widget.kind,
            selectedId: _pendingId,
            onSelected: _handleSelected,
            frequentCategoryIds: widget.frequentCategoryIds,
          ),
          const SizedBox(height: 12),
          Text(
            '已选：$_pendingLabel',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
