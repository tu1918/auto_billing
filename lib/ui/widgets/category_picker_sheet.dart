import 'package:flutter/material.dart';

import '../../domain/model/category.dart';
import '../advance_labels.dart';

typedef CategoryChoice = ({String? id, bool clear});

/// 大类 / 小类选择器。返回 null 表示取消；`clear` 为 true 表示选「未分类」。
Future<CategoryChoice?> showCategoryPicker(
  BuildContext context, {
  required CategoryTree tree,
  required CategoryKind kind,
  String? selectedId,
}) {
  return showModalBottomSheet<CategoryChoice>(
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
  late CategoryKind _kind = widget.kind;

  void _choose(String? id) {
    Navigator.of(context).pop((id: id, clear: id == null));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final roots = widget.tree.rootsOf(_kind);
    final current = widget.tree.byId(widget.selectedId);
    final archivedCurrent =
        current != null && widget.tree.isArchived(current.id) ? current : null;

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.72,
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
                  const Spacer(),
                  SegmentedButton<CategoryKind>(
                    segments: [
                      ButtonSegment(
                        value: CategoryKind.expense,
                        label: Text(categoryKindLabel(CategoryKind.expense)),
                      ),
                      ButtonSegment(
                        value: CategoryKind.income,
                        label: Text(categoryKindLabel(CategoryKind.income)),
                      ),
                    ],
                    selected: {_kind},
                    showSelectedIcon: false,
                    onSelectionChanged: (value) =>
                        setState(() => _kind = value.first),
                  ),
                ],
              ),
            ),
            Flexible(
              child: ListView(
                padding: const EdgeInsets.only(bottom: 24),
                children: [
                  ListTile(
                    leading: const Icon(Icons.remove_circle_outline),
                    title: const Text('未分类'),
                    trailing: widget.selectedId == null
                        ? const Icon(Icons.check)
                        : null,
                    onTap: () => _choose(null),
                  ),
                  if (archivedCurrent != null)
                    ListTile(
                      leading: const Icon(Icons.inventory_2_outlined),
                      title: Text(
                        '${widget.tree.pathOf(archivedCurrent.id)}（已停用）',
                      ),
                      trailing: const Icon(Icons.check),
                      onTap: () => _choose(archivedCurrent.id),
                    ),
                  for (final root in roots)
                    ExpansionTile(
                      key: ValueKey('category-root-${root.id}'),
                      title: Text(root.name),
                      children: [
                        ListTile(
                          contentPadding: const EdgeInsets.only(left: 32),
                          title: Text('整个${root.name}'),
                          trailing: widget.selectedId == root.id
                              ? const Icon(Icons.check)
                              : null,
                          onTap: () => _choose(root.id),
                        ),
                        for (final child in widget.tree.childrenOf(root.id))
                          ListTile(
                            contentPadding: const EdgeInsets.only(left: 40),
                            title: Text(child.name),
                            trailing: widget.selectedId == child.id
                                ? const Icon(Icons.check)
                                : null,
                            onTap: () => _choose(child.id),
                          ),
                      ],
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
