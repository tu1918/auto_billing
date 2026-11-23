// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/budget.dart';
import '../../domain/model/category.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/planning.dart';
import 'category_picker_sheet.dart';

final class BudgetEntryInput {
  const BudgetEntryInput({
    required this.direction,
    required this.period,
    required this.scope,
    required this.allocatedCents,
    this.categoryId,
  });

  final PlanDirection direction;
  final BudgetPeriodUnit period;
  final BudgetScope scope;
  final int allocatedCents;
  final String? categoryId;
}

Future<BudgetEntryInput?> showBudgetEntryDialog(
  BuildContext context, {
  required LedgerView view,
}) => showDialog<BudgetEntryInput>(
  context: context,
  builder: (_) => _BudgetEntryDialog(view: view),
);

class _BudgetEntryDialog extends StatefulWidget {
  const _BudgetEntryDialog({required this.view});

  final LedgerView view;

  @override
  State<_BudgetEntryDialog> createState() => _BudgetEntryDialogState();
}

class _BudgetEntryDialogState extends State<_BudgetEntryDialog> {
  final _formKey = GlobalKey<FormState>();
  final _amountController = TextEditingController();
  PlanDirection _direction = PlanDirection.outflow;
  BudgetPeriodUnit _period = BudgetPeriodUnit.month;
  BudgetScope _scope = BudgetScope.total;
  String? _categoryId;

  @override
  void dispose() {
    _amountController.dispose();
    super.dispose();
  }

  void _setDirection(PlanDirection direction) {
    final category = widget.view.categories.byId(_categoryId);
    final expectedKind = direction == PlanDirection.inflow
        ? CategoryKind.income
        : CategoryKind.expense;
    setState(() {
      _direction = direction;
      if (category != null && category.kind != expectedKind) {
        _categoryId = null;
      }
    });
  }

  Future<void> _pickCategory() async {
    final choice = await showCategoryPicker(
      context,
      tree: widget.view.categories,
      kind: _direction == PlanDirection.inflow
          ? CategoryKind.income
          : CategoryKind.expense,
      selectedId: _categoryId,
    );
    if (choice == null) return;
    setState(() => _categoryId = choice.clear ? null : choice.id);
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    if (_scope == BudgetScope.category && _categoryId == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请选择预算类目')));
      return;
    }
    final money = Money.tryParse(_amountController.text);
    if (money == null || money.cents < 0) return;
    Navigator.of(context).pop(
      BudgetEntryInput(
        direction: _direction,
        period: _period,
        scope: _scope,
        allocatedCents: money.cents,
        categoryId: _scope == BudgetScope.category ? _categoryId : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final categoryLabel = widget.view.categories.pathOf(_categoryId) ?? '选择类目';
    return AlertDialog(
      title: const Text('添加预算'),
      content: SizedBox(
        width: 440,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SegmentedButton<PlanDirection>(
                  segments: const [
                    ButtonSegment(
                      value: PlanDirection.outflow,
                      label: Text('支出'),
                    ),
                    ButtonSegment(
                      value: PlanDirection.inflow,
                      label: Text('收入'),
                    ),
                  ],
                  selected: {_direction},
                  onSelectionChanged: (value) => _setDirection(value.single),
                ),
                const SizedBox(height: 16),
                DropdownButtonFormField<BudgetPeriodUnit>(
                  initialValue: _period,
                  decoration: const InputDecoration(labelText: '周期'),
                  items: const [
                    DropdownMenuItem(
                      value: BudgetPeriodUnit.day,
                      child: Text('每日'),
                    ),
                    DropdownMenuItem(
                      value: BudgetPeriodUnit.week,
                      child: Text('每周'),
                    ),
                    DropdownMenuItem(
                      value: BudgetPeriodUnit.month,
                      child: Text('每月'),
                    ),
                    DropdownMenuItem(
                      value: BudgetPeriodUnit.year,
                      child: Text('每年'),
                    ),
                  ],
                  onChanged: (value) {
                    if (value != null) setState(() => _period = value);
                  },
                ),
                const SizedBox(height: 16),
                SegmentedButton<BudgetScope>(
                  segments: const [
                    ButtonSegment(
                      value: BudgetScope.total,
                      label: Text('总预算'),
                    ),
                    ButtonSegment(
                      value: BudgetScope.category,
                      label: Text('类目预算'),
                    ),
                  ],
                  selected: {_scope},
                  onSelectionChanged: (value) =>
                      setState(() => _scope = value.single),
                ),
                if (_scope == BudgetScope.category) ...[
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    key: const ValueKey('budget-category'),
                    onPressed: _pickCategory,
                    icon: const Icon(Icons.category_outlined),
                    label: Text(categoryLabel),
                  ),
                ],
                const SizedBox(height: 16),
                TextFormField(
                  key: const ValueKey('budget-amount'),
                  controller: _amountController,
                  autofocus: true,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: '本期额度',
                    hintText: '0.00',
                    prefixText: '¥ ',
                  ),
                  validator: (raw) {
                    final money = Money.tryParse(raw ?? '');
                    if (money == null || money.cents < 0) {
                      return '请输入不小于 0 的金额';
                    }
                    return null;
                  },
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey('budget-save'),
          onPressed: _submit,
          child: const Text('保存'),
        ),
      ],
    );
  }
}
