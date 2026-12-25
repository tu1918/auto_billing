import 'package:flutter/material.dart';

import '../../domain/model/category.dart';
import '../category_visuals.dart';
import '../theme/ledger_theme.dart';
import '../theme/page_themes.dart';
import 'category_icon_picker.dart';
import 'ledger_form_dialog.dart';

/// 新增 / 改名类目共用的表单对话框：新增时可同时选图标，改名只改名称。
Future<({String name, String? iconKey})?> showCategoryFormDialog(
  BuildContext context, {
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
