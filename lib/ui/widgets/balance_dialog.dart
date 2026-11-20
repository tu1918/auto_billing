import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/ledger_view.dart';
import '../theme/page_themes.dart';

/// 注册（第一次）或校准（之后）一个账户的余额。
/// 返回用户输入的金额（分）；取消返回 null。
Future<int?> showBalanceDialog(
  BuildContext context, {
  required Account account,
  required int initialCents,
  required bool claiming,
}) {
  return showLedgerDialog<int>(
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

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final money = Money.tryParse(_controller.text);
    if (money == null) return;

    if (widget.claiming) {
      Navigator.of(context).pop(money.cents);
      return;
    }

    final choice = await showLedgerDialog<_CalibrationChoice>(
      context: context,
      builder: (_) => const _CalibrationWarningDialog(),
    );
    if (!mounted) return;

    switch (choice) {
      case _CalibrationChoice.reconcile:
        Navigator.of(context).pop();
      case _CalibrationChoice.proceed:
        Navigator.of(context).pop(money.cents);
      case null:
        break;
    }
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
          onPressed: _submit,
          child: Text(widget.claiming ? '注册' : '保存'),
        ),
      ],
    );
  }
}

enum _CalibrationChoice { reconcile, proceed }

/// 手动校准前的提醒：账目不平时先对账，改余额前强制停三秒。
class _CalibrationWarningDialog extends StatefulWidget {
  const _CalibrationWarningDialog();

  @override
  State<_CalibrationWarningDialog> createState() =>
      _CalibrationWarningDialogState();
}

class _CalibrationWarningDialogState extends State<_CalibrationWarningDialog> {
  static const _holdSeconds = 3;
  int _secondsLeft = _holdSeconds;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return;
      setState(() {
        _secondsLeft -= 1;
        if (_secondsLeft <= 0) timer.cancel();
      });
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _reconcile() {
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('先核对该账户的流水，确认没有漏记或错记')));
    Navigator.of(context).pop(_CalibrationChoice.reconcile);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final ready = _secondsLeft <= 0;
    return AlertDialog(
      title: const Text('先对账，再改余额'),
      content: Text(
        '账目不平时，优先逐笔核对该账户的流水：漏记、错记或重复记账都会让余额对不上。'
        '不要为了让数字平了就直接改余额；确认流水无误后，再用校准对齐。',
        style: theme.textTheme.bodyMedium,
      ),
      actions: [
        TextButton(
          onPressed: ready
              ? () => Navigator.of(context).pop(_CalibrationChoice.proceed)
              : null,
          style: TextButton.styleFrom(foregroundColor: colors.onSurfaceVariant),
          child: Text(ready ? '仍要更改' : '仍要更改（$_secondsLeft 秒）'),
        ),
        FilledButton(onPressed: _reconcile, child: const Text('去对账')),
      ],
    );
  }
}
