import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/ledger_view.dart';
import '../theme/page_themes.dart';
import 'ledger_form_dialog.dart';

/// 设置当前预计能够收回的金额，返回可收回金额（分）。
Future<int?> showRecoverableEstimateDialog(
  BuildContext context, {
  required Borrow borrow,
}) {
  return showLedgerDialog<int>(
    context: context,
    builder: (_) => _RecoverableEstimateDialog(borrow: borrow),
  );
}

class _RecoverableEstimateDialog extends StatefulWidget {
  const _RecoverableEstimateDialog({required this.borrow});

  final Borrow borrow;

  @override
  State<_RecoverableEstimateDialog> createState() =>
      _RecoverableEstimateDialogState();
}

class _RecoverableEstimateDialogState
    extends State<_RecoverableEstimateDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: Money(widget.borrow.recoverableCents).toString(),
  );
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final money = Money.tryParse(_controller.text);
    if (money == null ||
        money.cents < 0 ||
        money.cents > widget.borrow.outstandingCents) {
      setState(() {
        _error = '请输入 0 到未结金额之间的数字';
      });
      return;
    }
    Navigator.of(context).pop(money.cents);
  }

  @override
  Widget build(BuildContext context) {
    final borrow = widget.borrow;
    final theme = Theme.of(context);
    return LedgerFormDialog(
      title: const Text('设置预计可收回'),
      confirmLabel: '保存',
      onConfirm: _submit,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '名义 ¥ ${Money(borrow.outstandingCents)}',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('recoverable-estimate-field'),
            controller: _controller,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: '预计可收回（元）',
              prefixText: '¥ ',
              errorText: _error,
            ),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
    );
  }
}
