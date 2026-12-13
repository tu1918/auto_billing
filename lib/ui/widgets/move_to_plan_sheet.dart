// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../domain/model/plan.dart';
import '../theme/page_themes.dart';
import 'ledger_form_dialog.dart';

/// 选择要加入的进行中计划。
Future<String?> showMoveToPlanSheet(
  BuildContext context, {
  required List<Plan> openPlans,
}) => showLedgerDialog<String>(
  context: context,
  builder: (dialogContext) => LedgerFormDialog(
    title: const Text('加入计划'),
    confirmLabel: '关闭',
    showCancel: false,
    onConfirm: () => Navigator.of(dialogContext).pop(),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final plan in openPlans)
          ListTile(
            title: Text(plan.spec.title),
            onTap: () => Navigator.of(dialogContext).pop(plan.id),
          ),
      ],
    ),
  ),
);
