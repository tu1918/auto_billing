import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/ledger_view.dart';

/// 注册（第一次）或校准（之后）一个账户的余额。
/// 返回用户输入的金额（分）；取消返回 null。
Future<int?> showBalanceDialog(
  BuildContext context, {
  required Account account,
  required int initialCents,
  required bool claiming,
}) {
  return showDialog<int>(
    context: context,
    builder: (_) => _BalanceDialog(
      account: account,
      initialCents: initialCents,
      claiming: claiming,
    ),
  );
}

class _BalanceDialog extends StatefulWidget {
  const _BalanceDialog({
    required this.account,
    required this.initialCents,
    required this.claiming,
  });

  final Account account;
  final int initialCents;
  final bool claiming;

  @override
  State<_BalanceDialog> createState() => _BalanceDialogState();
}

class _BalanceDialogState extends State<_BalanceDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _controller = TextEditingController(
    text: widget.claiming ? '' : Money(widget.initialCents).toString(),
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final account = widget.account;
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(
        widget.claiming
            ? '登记「${account.displayName}」的当前余额'
            : '校准「${account.displayName}」',
      ),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextFormField(
              controller: _controller,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
                signed: true,
              ),
              decoration: InputDecoration(
                labelText: account.isLiability ? '当前欠款（元）' : '当前余额（元）',
                hintText: '例如 1234.56',
              ),
              validator: (value) => Money.tryParse(value ?? '') == null
                  ? '请输入有效金额，例如 1234.56'
                  : null,
            ),
            const SizedBox(height: 12),
            Text(
              widget.claiming
                  ? account.isLiability
                        ? '负债填负数，例如欠 1000 元填 -1000。花呗和信用卡不计入总资产。'
                        : '登记账户当前余额。之前导入的流水已经包含在这个数里，不会再重复计入。'
                  : '账单不含余额，请填入你此刻看到的实际余额；校准之后的流水会自动累加。',
              style: theme.textTheme.bodySmall,
            ),
            if (!widget.claiming) ...[
              const SizedBox(height: 8),
              Text(
                '当前推算余额 ¥ ${Money(widget.initialCents)}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () {
            if (!(_formKey.currentState?.validate() ?? false)) return;
            final money = Money.tryParse(_controller.text);
            if (money == null) return;
            Navigator.of(context).pop(money.cents);
          },
          child: Text(widget.claiming ? '注册' : '保存'),
        ),
      ],
    );
  }
}
