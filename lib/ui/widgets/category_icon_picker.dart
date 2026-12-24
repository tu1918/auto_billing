import 'package:flutter/material.dart';

import '../../domain/model/category.dart';
import '../category_visuals.dart';
import '../theme/ledger_theme.dart';
import '../theme/page_themes.dart';
import 'ledger_modal_sheet.dart';

/// 选中的图标：`key == null` 表示恢复按类目名取默认图标。
/// 返回 null 表示取消。
typedef CategoryIconChoice = ({String? key});

/// 自定义收支类型图标的选择弹层：内置图标 / Emoji 两种模式，
/// 「默认」项与「恢复默认」清空自定义图标；点选即回传，不再二次确认。
Future<CategoryIconChoice?> showCategoryIconPicker(
  BuildContext context, {
  required CategoryKind kind,
  String? name,
  String? selectedKey,
}) {
  return showLedgerModalBottomSheet<CategoryIconChoice>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheetContext) {
      final displayName = name?.trim() ?? '';
      return LedgerModalSheet(
        title: '选择图标',
        subtitle: displayName.isEmpty
            ? '选一个图标代表这个收支类型'
            : '为「$displayName」选一个图标',
        maxHeightFactor: 0.82,
        footer: Row(
          children: [
            TextButton(
              onPressed: () => Navigator.of(sheetContext).pop(),
              child: const Text('取消'),
            ),
            const Spacer(),
            TextButton(
              onPressed: selectedKey == null
                  ? null
                  : () => Navigator.of(sheetContext).pop((key: null)),
              child: const Text('恢复默认'),
            ),
          ],
        ),
        child: _CategoryIconPicker(
          kind: kind,
          name: displayName,
          selectedKey: selectedKey,
          onSelected: (key) => Navigator.of(sheetContext).pop((key: key)),
        ),
      );
    },
  );
}

enum _PickerMode { icon, emoji }

class _CategoryIconPicker extends StatefulWidget {
  const _CategoryIconPicker({
    required this.kind,
    required this.name,
    required this.selectedKey,
    required this.onSelected,
  });

  final CategoryKind kind;
  final String name;
  final String? selectedKey;
  final ValueChanged<String?> onSelected;

  @override
  State<_CategoryIconPicker> createState() => _CategoryIconPickerState();
}

class _CategoryIconPickerState extends State<_CategoryIconPicker> {
  late _PickerMode _mode = isCategoryEmojiKey(widget.selectedKey)
      ? _PickerMode.emoji
      : _PickerMode.icon;
  late final TextEditingController _customController;

  @override
  void initState() {
    super.initState();
    final emoji = categoryEmojiOfKey(widget.selectedKey);
    _customController = TextEditingController(
      text: emoji != null && !categoryEmojiOptions.contains(emoji) ? emoji : '',
    );
  }

  @override
  void dispose() {
    _customController.dispose();
    super.dispose();
  }

  void _submitCustom() {
    final emoji = _customController.text.trim();
    if (emoji.isEmpty) return;
    widget.onSelected(categoryEmojiKeyOf(emoji));
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            ChoiceChip(
              key: const ValueKey('category-icon-mode-icon'),
              label: const Text('图标'),
              selected: _mode == _PickerMode.icon,
              onSelected: (_) => setState(() => _mode = _PickerMode.icon),
            ),
            const SizedBox(width: 8),
            ChoiceChip(
              key: const ValueKey('category-icon-mode-emoji'),
              label: const Text('Emoji'),
              selected: _mode == _PickerMode.emoji,
              onSelected: (_) => setState(() => _mode = _PickerMode.emoji),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (_mode == _PickerMode.icon)
          _IconOptionGrid(
            kind: widget.kind,
            name: widget.name,
            selectedKey: widget.selectedKey,
            onSelected: widget.onSelected,
          )
        else
          _EmojiOptionGrid(
            selectedKey: widget.selectedKey,
            controller: _customController,
            onChanged: () => setState(() {}),
            onSubmit: _submitCustom,
            onSelected: widget.onSelected,
          ),
      ],
    );
  }
}

class _IconOptionGrid extends StatelessWidget {
  const _IconOptionGrid({
    required this.kind,
    required this.name,
    required this.selectedKey,
    required this.onSelected,
  });

  final CategoryKind kind;
  final String name;
  final String? selectedKey;
  final ValueChanged<String?> onSelected;

  @override
  Widget build(BuildContext context) {
    const columns = 5;
    const gap = 8.0;
    return LayoutBuilder(
      builder: (context, constraints) {
        final tileWidth =
            (constraints.maxWidth - gap * (columns - 1)) / columns;
        Widget cell(String key, IconData icon, String label) => SizedBox(
          width: tileWidth,
          child: _CategoryIconTile(
            key: ValueKey(
              key == 'default'
                  ? 'category-icon-option-default'
                  : 'category-icon-option-$key',
            ),
            icon: icon,
            label: label,
            selected: key == 'default'
                ? selectedKey == null
                : selectedKey == key,
            onTap: () => onSelected(key == 'default' ? null : key),
          ),
        );
        return Wrap(
          spacing: gap,
          runSpacing: 12,
          children: [
            cell('default', categoryIconOfName(name, kind: kind), '默认'),
            for (final option in categoryIconOptions)
              cell(option.key, option.icon, option.label),
          ],
        );
      },
    );
  }
}

class _EmojiOptionGrid extends StatelessWidget {
  const _EmojiOptionGrid({
    required this.selectedKey,
    required this.controller,
    required this.onChanged,
    required this.onSubmit,
    required this.onSelected,
  });

  final String? selectedKey;
  final TextEditingController controller;
  final VoidCallback onChanged;
  final VoidCallback onSubmit;
  final ValueChanged<String?> onSelected;

  @override
  Widget build(BuildContext context) {
    const columns = 6;
    const gap = 8.0;
    final custom = controller.text.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const ValueKey('category-emoji-input'),
                controller: controller,
                maxLength: 8,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: context.ledgerType(22)),
                decoration: const InputDecoration(
                  labelText: '输入 emoji',
                  counterText: '',
                ),
                onChanged: (_) => onChanged(),
                onSubmitted: (_) => onSubmit(),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              key: const ValueKey('category-emoji-use'),
              onPressed: custom.isEmpty ? null : onSubmit,
              child: const Text('使用'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        LayoutBuilder(
          builder: (context, constraints) {
            final tileWidth =
                (constraints.maxWidth - gap * (columns - 1)) / columns;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final emoji in categoryEmojiOptions)
                  SizedBox(
                    width: tileWidth,
                    child: _EmojiTile(
                      key: ValueKey('category-emoji-option-$emoji'),
                      emoji: emoji,
                      selected: selectedKey == categoryEmojiKeyOf(emoji),
                      onTap: () => onSelected(categoryEmojiKeyOf(emoji)),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _CategoryIconTile extends StatelessWidget {
  const _CategoryIconTile({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkWell(
        onTap: onTap,
        borderRadius: context.ledgerShapes.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: selected ? colors.primary : colors.surfaceContainerHigh,
                  borderRadius: context.ledgerShapes.circular(14),
                ),
                child: Icon(
                  icon,
                  size: 22,
                  color: selected ? colors.onPrimary : colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: selected ? colors.primary : colors.onSurfaceVariant,
                  fontWeight: selected ? FontWeight.w600 : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmojiTile extends StatelessWidget {
  const _EmojiTile({
    super.key,
    required this.emoji,
    required this.selected,
    required this.onTap,
  });

  final String emoji;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: emoji,
      child: InkWell(
        onTap: onTap,
        borderRadius: context.ledgerShapes.circular(12),
        child: Container(
          height: 48,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? colors.primaryContainer : colors.surfaceContainerHigh,
            border: selected ? Border.all(color: colors.primary, width: 1.5) : null,
            borderRadius: context.ledgerShapes.circular(12),
          ),
          child: Text(
            emoji,
            style: TextStyle(
              fontSize: context.ledgerType(24),
              height: 1.1,
            ),
          ),
        ),
      ),
    );
  }
}
