import 'package:flutter/material.dart';

import 'ledger_controls.dart';

/// 记一笔与修改分类共用的大类。
enum LedgerEntryGroup { expense, income, excluded }

/// 大类下的具体记法。
enum LedgerEntryVariant {
  standard,
  receivable,
  payable,
  recurringExpense,
  recurringIncome,
  transfer,
}

typedef LedgerEntryVariantOption = ({LedgerEntryVariant value, String label});

List<LedgerEntryVariantOption> ledgerEntryVariantsFor(LedgerEntryGroup group) =>
    switch (group) {
      LedgerEntryGroup.expense => const [
        (value: LedgerEntryVariant.receivable, label: '待收'),
        (value: LedgerEntryVariant.recurringExpense, label: '周期性支出'),
      ],
      LedgerEntryGroup.income => const [
        (value: LedgerEntryVariant.payable, label: '待还'),
        (value: LedgerEntryVariant.recurringIncome, label: '周期性收入'),
      ],
      LedgerEntryGroup.excluded => const [
        (value: LedgerEntryVariant.transfer, label: '资金转移'),
      ],
    };

/// 支出 / 收入 / 不计入与下级记法的统一选择器。
final class LedgerEntryModeSelector extends StatelessWidget {
  const LedgerEntryModeSelector({
    super.key,
    required this.group,
    required this.variant,
    required this.onGroupChanged,
    required this.onVariantChanged,
  });

  final LedgerEntryGroup group;
  final LedgerEntryVariant variant;
  final ValueChanged<LedgerEntryGroup> onGroupChanged;
  final ValueChanged<LedgerEntryVariant> onVariantChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LedgerSegmentedButton<LedgerEntryGroup>(
          controlKey: const ValueKey('entry-primary-group'),
          showSelectedIcon: false,
          style: const ButtonStyle(
            visualDensity: VisualDensity.compact,
            padding: WidgetStatePropertyAll(
              EdgeInsets.symmetric(horizontal: 6),
            ),
          ),
          segments: const [
            ButtonSegment(value: LedgerEntryGroup.expense, label: Text('支出')),
            ButtonSegment(value: LedgerEntryGroup.income, label: Text('收入')),
            ButtonSegment(value: LedgerEntryGroup.excluded, label: Text('不计入')),
          ],
          selected: {group},
          onSelectionChanged: (selection) => onGroupChanged(selection.first),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final item in ledgerEntryVariantsFor(group))
              ChoiceChip(
                key: ValueKey('entry-variant-${item.value.name}'),
                label: Text(item.label),
                selected: variant == item.value,
                onSelected: (_) => onVariantChanged(item.value),
              ),
          ],
        ),
      ],
    );
  }
}
