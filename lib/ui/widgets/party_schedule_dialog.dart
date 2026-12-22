import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../adapters/party_schedule_plan_adapter.dart';
import '../theme/page_themes.dart';
import 'ledger_modal_sheet.dart';

/// 给往来对象加一条收款 / 还款排期。
///
/// 开始日留空表示未排期：返回的草稿 [PartyScheduleDraft.start] 为空，
/// 调用方按约定不写任何计划，只在对象名下留作未排期。
Future<PartyScheduleDraft?> showPartyScheduleDialog(
  BuildContext context, {
  required bool receivable,
  required DateTime today,
  DateTime? initialStart,
  int? initialAmountCents,
  String? helperText,
}) {
  return showLedgerModalBottomSheet<PartyScheduleDraft>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => _PartyScheduleDialog(
      receivable: receivable,
      today: today,
      initialStart: initialStart,
      initialAmountCents: initialAmountCents,
      helperText: helperText,
    ),
  );
}

class _PartyScheduleDialog extends StatefulWidget {
  const _PartyScheduleDialog({
    required this.receivable,
    required this.today,
    this.initialStart,
    this.initialAmountCents,
    this.helperText,
  });

  final bool receivable;
  final DateTime today;
  final DateTime? initialStart;
  final int? initialAmountCents;
  final String? helperText;

  @override
  State<_PartyScheduleDialog> createState() => _PartyScheduleDialogState();
}

class _PartyScheduleDialogState extends State<_PartyScheduleDialog> {
  final _formKey = GlobalKey<FormState>();
  final _amountController = TextEditingController();
  final _intervalController = TextEditingController(text: '1');
  final _occurrencesController = TextEditingController();

  DateTime? _start;
  PartyScheduleFrequency _frequency = PartyScheduleFrequency.monthly;

  @override
  void initState() {
    super.initState();
    _start = widget.initialStart;
    final initialAmount = widget.initialAmountCents;
    if (initialAmount != null && initialAmount > 0) {
      _amountController.text = Money(initialAmount).toString();
    }
  }

  @override
  void dispose() {
    _amountController.dispose();
    _intervalController.dispose();
    _occurrencesController.dispose();
    super.dispose();
  }

  String _dateText(DateTime at) =>
      '${at.year}-${at.month.toString().padLeft(2, '0')}-'
      '${at.day.toString().padLeft(2, '0')}';

  Future<void> _pickStart() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final picked = await showDatePicker(
      context: context,
      initialDate: _start ?? widget.today,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      helpText: widget.receivable ? '选择预计收款日' : '选择预计还款日',
    );
    if (picked == null || !mounted) return;
    setState(() {
      _start = DateTime(picked.year, picked.month, picked.day);
    });
  }

  void _clearStart() => setState(() => _start = null);

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final money = Money.tryParse(_amountController.text);
    if (money == null || money.cents <= 0) return;
    final start = _start;
    if (start == null) {
      FocusManager.instance.primaryFocus?.unfocus();
      Navigator.of(context).pop(
        PartyScheduleDraft(
          amountCents: money.cents,
          start: null,
          frequency: PartyScheduleFrequency.once,
        ),
      );
      return;
    }
    final interval = int.tryParse(_intervalController.text.trim()) ?? 1;
    final occurrences = int.tryParse(_occurrencesController.text.trim());
    if (_frequency != PartyScheduleFrequency.once &&
        occurrences != null &&
        occurrences < 1) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('期数需要大于 0')));
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.of(context).pop(
      PartyScheduleDraft(
        amountCents: money.cents,
        start: start,
        frequency: _frequency,
        interval: interval < 1 ? 1 : interval,
        occurrences: occurrences,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final title = widget.receivable ? '添加收款排期' : '添加还款排期';
    final start = _start;

    return LedgerModalSheet(
      title: title,
      footer: Row(
        children: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          const Spacer(),
          FilledButton(
            key: const ValueKey('party-schedule-save'),
            onPressed: _submit,
            child: const Text('保存'),
          ),
        ],
      ),
      child: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextFormField(
              key: const ValueKey('party-schedule-amount'),
              controller: _amountController,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: widget.receivable ? '每期收款金额（元）' : '每期还款金额（元）',
                hintText: '例如 100.00',
                prefixText: '¥ ',
              ),
              validator: (value) {
                final money = Money.tryParse(value ?? '');
                if (money == null || money.cents <= 0) {
                  return '请输入大于 0 的金额，例如 100.00';
                }
                return null;
              },
            ),
            if (widget.helperText != null) ...[
              const SizedBox(height: 6),
              Text(
                widget.helperText!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                Text('开始日', style: theme.textTheme.bodyMedium),
                const Spacer(),
                ActionChip(
                  key: const ValueKey('party-schedule-start'),
                  avatar: const Icon(Icons.calendar_today, size: 15),
                  label: Text(start == null ? '不设日期（未排期）' : _dateText(start)),
                  onPressed: _pickStart,
                ),
                if (start != null)
                  IconButton(
                    key: const ValueKey('party-schedule-start-clear'),
                    tooltip: '清除开始日',
                    onPressed: _clearStart,
                    icon: const Icon(Icons.close, size: 18),
                  ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                start == null
                    ? '不设日期就是未排期：只记在对象名下，不生成任何计划。'
                    : '有日期才会生成计划期次。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            if (start != null) ...[
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final frequency in PartyScheduleFrequency.values)
                    ChoiceChip(
                      key: ValueKey('party-schedule-freq-${frequency.name}'),
                      label: Text(partyScheduleFrequencyLabel(frequency, 1)),
                      selected: _frequency == frequency,
                      onSelected: (_) => setState(() => _frequency = frequency),
                    ),
                ],
              ),
              if (_frequency != PartyScheduleFrequency.once) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextFormField(
                        key: const ValueKey('party-schedule-interval'),
                        controller: _intervalController,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: '间隔'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextFormField(
                        key: const ValueKey('party-schedule-occurrences'),
                        controller: _occurrencesController,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: '共几期',
                          hintText: '留空 = 不限期数',
                        ),
                      ),
                    ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    '每一期按上面的金额单独生成一条计划期次。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
