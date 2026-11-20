import 'package:flutter/material.dart';

import '../../domain/model/category.dart';
import '../advance_labels.dart';
import '../theme/ledger_theme.dart';
import '../theme/page_themes.dart';
import 'category_grid.dart';

typedef CategoryChoice = ({String? id, bool clear});

/// 大类 / 小类选择器。返回 null 表示取消；`clear` 为 true 表示选「未分类」。
Future<CategoryChoice?> showCategoryPicker(
  BuildContext context, {
  required CategoryTree tree,
  required CategoryKind kind,
  String? selectedId,
}) {
  return showLedgerModalBottomSheet<CategoryChoice>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) =>
        _CategoryPickerSheet(tree: tree, kind: kind, selectedId: selectedId),
  );
}

class _CategoryPickerSheet extends StatefulWidget {
  const _CategoryPickerSheet({
    required this.tree,
    required this.kind,
    required this.selectedId,
  });

  final CategoryTree tree;
  final CategoryKind kind;
  final String? selectedId;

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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final current = widget.tree.byId(widget.selectedId);
    final archivedCurrent =
        current != null && widget.tree.isArchived(current.id) ? current : null;

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.78,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Row(
                children: [
                  Text('选择类目', style: theme.textTheme.titleMedium),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerHigh,
                      borderRadius: context.ledgerShapes.chipRadius,
                    ),
                    child: Text(
                      '${categoryKindLabel(widget.kind)}类目',
                      style: theme.textTheme.labelSmall,
                    ),
                  ),
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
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
                      onSelected: (id) => setState(() => _pendingId = id),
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
              ),
            ),
            Container(
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: colors.outlineVariant)),
              ),
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
              child: Row(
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
            ),
          ],
        ),
      ),
    );
  }
}
