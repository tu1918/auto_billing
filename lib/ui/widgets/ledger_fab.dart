import 'package:flutter/material.dart';

import '../../domain/model/fab_settings.dart';
import '../theme/ledger_theme.dart';

/// 可选图标固定在编译期常量里，避免 release 包动态 IconData 触发字体裁剪问题。
const fabIconChoices = <String, IconData>{
  'add_rounded': Icons.add_rounded,
  'edit_rounded': Icons.edit_rounded,
  'receipt_long_rounded': Icons.receipt_long_rounded,
  'account_balance_wallet_rounded': Icons.account_balance_wallet_rounded,
  'note_add_rounded': Icons.note_add_rounded,
  'payments_rounded': Icons.payments_rounded,
  'savings_rounded': Icons.savings_rounded,
  'paid_rounded': Icons.paid_rounded,
  'add_circle_rounded': Icons.add_circle_rounded,
  'create_rounded': Icons.create_rounded,
  'bolt_rounded': Icons.bolt_rounded,
  'attach_money_rounded': Icons.attach_money_rounded,
};

const fabIconLabels = <String, String>{
  'add_rounded': '加号',
  'edit_rounded': '编辑',
  'receipt_long_rounded': '账单',
  'account_balance_wallet_rounded': '钱包',
  'note_add_rounded': '记一笔',
  'payments_rounded': '支付',
  'savings_rounded': '储蓄',
  'paid_rounded': '已付',
  'add_circle_rounded': '圆形加号',
  'create_rounded': '书写',
  'bolt_rounded': '闪电',
  'attach_money_rounded': '金额',
};

IconData fabIconOf(String name) => fabIconChoices[name] ?? Icons.add_rounded;

String fabIconLabelOf(String name) => fabIconLabels[name] ?? '加号';

/// 右下角自定义记一笔按钮。位置由调用方用 Positioned 摆放。
final class LedgerFab extends StatelessWidget {
  const LedgerFab({super.key, required this.settings, required this.onPressed});

  final FabSettings settings;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final shapes = context.ledgerShapes;
    final background = settings.background == null
        ? scheme.primary
        : Color(settings.background!);
    final foreground = settings.foreground == null
        ? scheme.onPrimary
        : Color(settings.foreground!);
    final size = settings.size;
    final border = switch (settings.shape) {
      FabShape.circle => const CircleBorder(),
      FabShape.rounded => RoundedRectangleBorder(
        borderRadius: shapes.circular(size * 0.28),
      ),
      FabShape.square => RoundedRectangleBorder(
        borderRadius: shapes.circular(4),
      ),
    };
    return Tooltip(
      message: '记一笔',
      child: Semantics(
        button: true,
        label: '记一笔',
        child: Material(
          color: background,
          elevation: 3,
          shape: border,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            customBorder: border,
            child: SizedBox(
              width: size,
              height: size,
              child: Center(
                child: Icon(
                  fabIconOf(settings.icon),
                  size: size * 0.46,
                  color: foreground,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
