import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/ledger_view.dart';
import '../theme/page_themes.dart';

/// 记一笔收回 / 还款：默认填未结金额，返回金额（分）；取消返回 null。
Future<int?> showSettleOpenItemDialog(
  BuildContext context, {
  required Borrow borrow,
}) {
  return showLedgerDialog<int>(
    context: context,
    builder: (_) => _SettleOpenItemDialog(borrow: borrow),
  );
}

class _SettleOpenItemDialog extends StatefulWidget {
  const _SettleOpenItemDialog({required this.borrow});

  final Borrow borrow;

  @override
  State<_SettleOpenItemDialog> createState() => _SettleOpenItemDialogState();
}

class _SettleOpenItemDialogState extends State<_SettleOpenItemDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: Money(widget.borrow.outstandingCents).toString(),
  );

  bool get _payable => widget.borrow.isPayable;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final money = Money.tryParse(_controller.text);
    if (money == null || money.cents <= 0) return;
    Navigator.of(context).pop(money.cents);
  }

  @override
  Widget build(BuildContext context) {
    final borrow = widget.borrow;
    final party = borrow.externalParty?.trim() ?? '';
    return AlertDialog(
      title: Text(_payable ? '记还款' : '记收回'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${party.isEmpty ? '对方' : party} · 未结 ¥ ${Money(borrow.outstandingCents)}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _controller,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: _payable ? '还款金额（元）' : '收回金额（元）',
              prefixText: '¥ ',
            ),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: Text(_payable ? '记还款' : '记收回')),
      ],
    );
  }
}
