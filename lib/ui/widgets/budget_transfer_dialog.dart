// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/budget_transfer.dart';
import '../../domain/model/budget.dart';
import '../../domain/model/budget_view.dart';
import '../theme/page_themes.dart';
import 'ledger_dropdown.dart';
import 'ledger_form_dialog.dart';

final class BudgetTransferInput {
  const BudgetTransferInput({
    required this.fromBudgetId,
    required this.toBudgetId,
    required this.amountCents,
    required this.occurredAt,
    required this.semantics,
    this.note,
  });

  final String fromBudgetId;
  final String toBudgetId;
  final int amountCents;
  final DateTime occurredAt;
  final BudgetTransferSemantics semantics;
  final String? note;
}

/// 预算池调拨弹窗。source / target 选项是当前 active 的预算（按 planId）。
Future<BudgetTransferInput?> showBudgetTransferDialog(
  BuildContext context, {
  required BudgetView view,
  required DateTime now,
}) => showLedgerDialog<BudgetTransferInput>(
  context: context,
  builder: (_) => _BudgetTransferDialog(view: view, now: now),
);

class _BudgetTransferDialog extends StatefulWidget {
  const _BudgetTransferDialog({required this.view, required this.now});

  final BudgetView view;
  final DateTime now;

  @override
  State<_BudgetTransferDialog> createState() => _BudgetTransferDialogState();
}

class _BudgetTransferDialogState extends State<_BudgetTransferDialog> {
  final _formKey = GlobalKey<FormState>();
  final _amountController = TextEditingController();
  final _noteController = TextEditingController();
  String? _fromBudgetId;
  String? _toBudgetId;
  BudgetTransferSemantics _semantics = BudgetTransferSemantics.transfer;

  List<BudgetEnvelope> get _outflowEnvelopes =>
      [...widget.view.envelopes]
        ..sort((a, b) => a.planId.compareTo(b.planId));

  @override
  void dispose() {
    _amountController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    final from = _fromBudgetId;
    final to = _toBudgetId;
    if (from == null || to == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('请选择调拨源和目标预算')));
      return;
    }
    if (from == to) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('调拨源和目标不能是同一个预算')));
      return;
    }
    final money = Money.tryParse(_amountController.text);
    if (money == null || money.cents <= 0) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('调拨金额需要大于 0')));
      return;
    }
    Navigator.of(context).pop(
      BudgetTransferInput(
        fromBudgetId: from,
        toBudgetId: to,
        amountCents: money.cents,
        occurredAt: widget.now,
        semantics: _semantics,
        note: _noteController.text.trim().isEmpty
            ? null
            : _noteController.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final envelopes = _outflowEnvelopes;
    return LedgerFormDialog(
      title: const Text('预算调拨'),
      confirmLabel: '保存',
      confirmKey: const ValueKey('budget-transfer-save'),
      onConfirm: _submit,
      contentWidth: 440,
      child: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _BudgetPicker(
                label: '从',
                value: _fromBudgetId,
                envelopes: envelopes,
                excludeId: _toBudgetId,
                onChanged: (value) => setState(() => _fromBudgetId = value),
              ),
              const SizedBox(height: 12),
              _BudgetPicker(
                label: '到',
                value: _toBudgetId,
                envelopes: envelopes,
                excludeId: _fromBudgetId,
                onChanged: (value) => setState(() => _toBudgetId = value),
              ),
              const SizedBox(height: 16),
              TextFormField(
                key: const ValueKey('budget-transfer-amount'),
                controller: _amountController,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: '调拨金额',
                  prefixText: '¥ ',
                ),
                validator: (raw) {
                  final money = Money.tryParse(raw ?? '');
                  if (money == null || money.cents <= 0) {
                    return '请输入大于 0 的金额';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              SegmentedButton<BudgetTransferSemantics>(
                segments: const [
                  ButtonSegment(
                    value: BudgetTransferSemantics.transfer,
                    label: Text('正式转移'),
                  ),
                  ButtonSegment(
                    value: BudgetTransferSemantics.borrow,
                    label: Text('临时借调'),
                  ),
                ],
                selected: {_semantics},
                onSelectionChanged: (value) =>
                    setState(() => _semantics = value.single),
              ),
              Text(
                _semantics == BudgetTransferSemantics.transfer
                    ? '转移后不记补回，两边额度直接变化。'
                    : '临时借调会一直挂在「未结清借调」里，直到你补回或豁免。',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              TextFormField(
                key: const ValueKey('budget-transfer-note'),
                controller: _noteController,
                decoration: const InputDecoration(
                  labelText: '备注（可选）',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BudgetPicker extends StatelessWidget {
  const _BudgetPicker({
    required this.label,
    required this.value,
    required this.envelopes,
    required this.excludeId,
    required this.onChanged,
  });

  final String label;
  final String? value;
  final List<BudgetEnvelope> envelopes;
  final String? excludeId;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    return LedgerSelect<String>(
      controlKey: ValueKey('budget-transfer-$label'),
      initialValue: value,
      decoration: InputDecoration(labelText: '调拨$label'),
      items: [
        for (final envelope in envelopes)
          if (envelope.planId != excludeId)
            LedgerSelectItem(
              value: envelope.planId,
              label:
                  '${envelope.scope == BudgetScope.category
                      ? envelope.categoryId ?? envelope.planId
                      : '总预算 · ${envelope.planId}'}'
                  '（¥ ${Money(envelope.effectiveAllocatedCents)}）',
            ),
      ],
      onChanged: onChanged,
    );
  }
}
