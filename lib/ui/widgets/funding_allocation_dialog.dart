import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/budget.dart';
import '../../domain/model/budget_view.dart';
import '../../domain/model/spending_guidance.dart';
import '../theme/page_themes.dart';
import 'ledger_form_dialog.dart';

final class FundingAllocationInput {
  const FundingAllocationInput({required this.amountCents, this.budget});

  final int amountCents;

  /// 为空表示从当前资金中预留；有值表示降低该预算本期消费额度。
  final BudgetEnvelope? budget;
}

Future<FundingAllocationInput?> showFundingAllocationDialog(
  BuildContext context, {
  required List<BudgetEnvelope> budgets,
  required SpendingGuidance guidance,
}) => showLedgerDialog<FundingAllocationInput>(
  context: context,
  builder: (_) =>
      _FundingAllocationDialog(budgets: budgets, guidance: guidance),
);

class _FundingAllocationDialog extends StatefulWidget {
  const _FundingAllocationDialog({
    required this.budgets,
    required this.guidance,
  });

  final List<BudgetEnvelope> budgets;
  final SpendingGuidance guidance;

  @override
  State<_FundingAllocationDialog> createState() =>
      _FundingAllocationDialogState();
}

class _FundingAllocationDialogState extends State<_FundingAllocationDialog> {
  final _amount = TextEditingController();
  BudgetEnvelope? _budget;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  void _submit() {
    final cents = Money.tryParse(_amount.text)?.cents;
    if (cents == null || cents <= 0) return;
    Navigator.of(context)
        .pop(FundingAllocationInput(amountCents: cents, budget: _budget));
  }

  @override
  Widget build(BuildContext context) {
    final free = widget.guidance.freeFunds;
    final freeCaption = switch (free.state) {
      GuidanceValueState.value => '可用 ¥ ${Money(free.cents!)}',
      GuidanceValueState.unlimited => '资金不限额',
      GuidanceValueState.unknown => '可用余额未知',
    };
    return LedgerFormDialog(
      title: const Text('安排资金'),
      confirmLabel: '确认安排',
      confirmKey: const ValueKey('funding-allocation-save'),
      onConfirm: _submit,
      contentWidth: 400,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('只降低所选周期的支出额度，或预留现有资金；不会创建流水。'),
          const SizedBox(height: 12),
          DropdownButtonFormField<BudgetEnvelope?>(
            key: const ValueKey('funding-allocation-source'),
            initialValue: _budget,
            decoration: const InputDecoration(labelText: '资金来源'),
            items: [
              DropdownMenuItem(value: null, child: Text('当前资金 · $freeCaption')),
              for (final budget in widget.budgets)
                DropdownMenuItem(
                  value: budget,
                  child: Text(
                    '${budget.scope == BudgetScope.total ? '总预算' : '类目预算'}'
                    ' · 可用 ¥ ${Money(budget.spendableAvailableCents)}',
                  ),
                ),
            ],
            onChanged: (value) => setState(() => _budget = value),
          ),
          const SizedBox(height: 12),
          TextFormField(
            key: const ValueKey('funding-allocation-amount'),
            controller: _amount,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: '安排金额',
              prefixText: '¥ ',
            ),
          ),
          const SizedBox(height: 8),
          Text(
            _budget == null
                ? '这笔资金会从可用余额中预留，直到目标付款或收回安排。'
                : '只改变 ${_budget!.periodStart.month} 月这一期的消费额度。',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}
