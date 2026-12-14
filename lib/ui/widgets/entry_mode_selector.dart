import 'package:flutter/material.dart';

import 'ledger_controls.dart';

/// 记一笔与修改分类共用的大类。
enum LedgerEntryGroup { expense, income, excluded }

/// 大类下的具体记法。周期是方式不是类型：周期性收支在计划层建
/// （未来收支弹窗），不再作为记一笔的并列选项。
enum LedgerEntryVariant { standard, receivable, payable, transfer }

typedef LedgerEntryVariantOption = ({LedgerEntryVariant value, String label});

List<LedgerEntryVariantOption> ledgerEntryVariantsFor(LedgerEntryGroup group) =>
    switch (group) {
      LedgerEntryGroup.expense => const [
        (value: LedgerEntryVariant.receivable, label: '待收'),
      ],
      LedgerEntryGroup.income => const [
        (value: LedgerEntryVariant.payable, label: '待还'),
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
    this.showTransfer = true,
    this.showVariants = true,
  });

  final LedgerEntryGroup group;
  final LedgerEntryVariant variant;
  final ValueChanged<LedgerEntryGroup> onGroupChanged;
  final ValueChanged<LedgerEntryVariant> onVariantChanged;
  final bool showTransfer;
  final bool showVariants;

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
        if (showVariants) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final item in ledgerEntryVariantsFor(group))
                if (showTransfer || item.value != LedgerEntryVariant.transfer)
                  ChoiceChip(
                    key: ValueKey('entry-variant-${item.value.name}'),
                    label: Text(item.label),
                    selected: variant == item.value,
                    onSelected: (_) => onVariantChanged(item.value),
                  ),
            ],
          ),
        ],
      ],
    );
  }
}
