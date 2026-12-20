// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/ledger_view.dart';
import 'ledger_form_dialog.dart';

/// 新建子计划时填写的表单。
final class SubPlanInput {
  const SubPlanInput({
    required this.title,
    required this.amountCents,
    required this.start,
    required this.end,
    this.accountId,
  });

  final String title;
  final int amountCents;
  final DateTime start;
  final DateTime end;
  final String? accountId;
}

/// 新建明细时填写的表单。
///
/// 明细是一笔待收 / 待支出，落在某一天；也可以是周期收支在计划期间内的一个实例。
final class PlanDetailInput {
  const PlanDetailInput({
    required this.title,
    required this.amountCents,
    required this.date,
    this.accountId,
  });

  final String title;
  final int amountCents;
  final DateTime date;
  final String? accountId;
}

/// 在父计划下新增子计划：额度从父计划让出，期间不能超出父计划。
Future<SubPlanInput?> showSubPlanDialog(
  BuildContext context, {
  required String parentTitle,
  required DateTime minDate,
  /// 父计划没有结束日时传空：子计划也不受上限约束。
  DateTime? maxDate,
  required List<Account> accounts,
  required int availableCents,
  required DateTime today,
  String? initialAccountId,
  String keyPrefix = 'plan-node-child',
}) => showDialog<SubPlanInput>(
  context: context,
  builder: (_) => _SubPlanDialog(
    parentTitle: parentTitle,
    minDate: minDate,
    maxDate: maxDate,
    accounts: accounts,
    availableCents: availableCents,
    today: today,
    initialAccountId: initialAccountId,
    keyPrefix: keyPrefix,
  ),
);

/// 在父计划下新增明细：一笔待收 / 待支出，日期落在父计划期间内。
Future<PlanDetailInput?> showPlanDetailDialog(
  BuildContext context, {
  required DateTime minDate,
  /// 父计划没有结束日时传空：明细日期也不受上限约束。
  DateTime? maxDate,
  required List<Account> accounts,
  required DateTime initialDate,
  String? initialAccountId,
  String keyPrefix = 'plan-detail',
  String title = '添加明细',
  String? initialTitle,
  int? initialAmountCents,
}) => showDialog<PlanDetailInput>(
  context: context,
  builder: (_) => _PlanDetailDialog(
    minDate: minDate,
    maxDate: maxDate,
    accounts: accounts,
    initialDate: initialDate,
    initialAccountId: initialAccountId,
    keyPrefix: keyPrefix,
    title: title,
    initialTitle: initialTitle,
    initialAmountCents: initialAmountCents,
  ),
);

String _date(DateTime value) =>
    '${value.year}.${value.month.toString().padLeft(2, '0')}.${value.day.toString().padLeft(2, '0')}';

class _SubPlanDialog extends StatefulWidget {
  const _SubPlanDialog({
    required this.parentTitle,
    required this.minDate,
    required this.maxDate,
    required this.accounts,
    required this.availableCents,
    required this.today,
    required this.keyPrefix,
    this.initialAccountId,
  });

  final String parentTitle;
  final DateTime minDate;
  final DateTime? maxDate;
  final List<Account> accounts;
  final int availableCents;
  final DateTime today;
  final String keyPrefix;
  final String? initialAccountId;

  @override
  State<_SubPlanDialog> createState() => _SubPlanDialogState();
}

class _SubPlanDialogState extends State<_SubPlanDialog> {
  late final TextEditingController _titleController;
  late final TextEditingController _amountController;
  late DateTime _start;
  late DateTime _end;
  String? _accountId;

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController();
    _amountController = TextEditingController();
    final maxDate = widget.maxDate;
    _start = widget.today.isBefore(widget.minDate)
        ? widget.minDate
        : (maxDate != null && widget.today.isAfter(maxDate)
              ? maxDate
              : widget.today);
    _end = _start;
    _accountId = widget.initialAccountId;
  }

  @override
  void dispose() {
    _titleController.dispose();
    _amountController.dispose();
    super.dispose();
  }

  Future<void> _pick(bool isStart) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: isStart ? _start : _end,
      firstDate: widget.minDate,
      lastDate: widget.maxDate ?? DateTime(2100),
      helpText: isStart ? '子计划开始日' : '子计划结束日',
    );
    if (picked == null) return;
    setState(() {
      final day = _dayOf(picked);
      if (isStart) {
        _start = day;
        if (_end.isBefore(_start)) _end = _start;
      } else {
        _end = day;
        if (_end.isBefore(_start)) _start = _end;
      }
    });
  }

  void _confirm() {
    final title = _titleController.text.trim();
    final cents = (double.tryParse(_amountController.text.trim()) ?? 0) * 100;
    if (title.isEmpty || cents <= 0) return;
    Navigator.of(context).pop(
      SubPlanInput(
        title: title,
        amountCents: cents.round(),
        start: _start,
        end: _end,
        accountId: _accountId,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LedgerFormDialog(
      title: Text('在「${widget.parentTitle}」下新增子计划'),
      confirmLabel: '保存',
      confirmKey: ValueKey('${widget.keyPrefix}-confirm'),
      onConfirm: _confirm,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            key: ValueKey('${widget.keyPrefix}-title'),
            controller: _titleController,
            decoration: const InputDecoration(labelText: '名称'),
          ),
          const SizedBox(height: 12),
          TextField(
            key: ValueKey('${widget.keyPrefix}-amount'),
            controller: _amountController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: '金额（元）'),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: TextButton(
                  key: ValueKey('${widget.keyPrefix}-start'),
                  onPressed: () => _pick(true),
                  child: Text('开始 ${_date(_start)}'),
                ),
              ),
              Expanded(
                child: TextButton(
                  key: ValueKey('${widget.keyPrefix}-end'),
                  onPressed: () => _pick(false),
                  child: Text('结束 ${_date(_end)}'),
                ),
              ),
            ],
          ),
          if (widget.accounts.isNotEmpty) ...[
            DropdownButtonFormField<String?>(
              key: ValueKey('${widget.keyPrefix}-account'),
              initialValue: _accountId,
              items: [
                const DropdownMenuItem(value: null, child: Text('结算时再定')),
                for (final account in widget.accounts)
                  DropdownMenuItem(
                    value: account.id,
                    child: Text(account.displayName),
                  ),
              ],
              onChanged: (value) => setState(() => _accountId = value),
              decoration: const InputDecoration(labelText: '预计落点账户'),
            ),
          ],
          const SizedBox(height: 8),
          Text(
            '父计划还可分配 ¥ ${Money(widget.availableCents)}；'
            '不足部分会从父计划自己负责的额度让出。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _PlanDetailDialog extends StatefulWidget {
  const _PlanDetailDialog({
    required this.minDate,
    required this.maxDate,
    required this.accounts,
    required this.initialDate,
    required this.keyPrefix,
    required this.title,
    this.initialAccountId,
    this.initialTitle,
    this.initialAmountCents,
  });

  final DateTime minDate;
  final DateTime? maxDate;
  final List<Account> accounts;
  final DateTime initialDate;
  final String keyPrefix;
  final String title;
  final String? initialAccountId;
  final String? initialTitle;
  final int? initialAmountCents;

  @override
  State<_PlanDetailDialog> createState() => _PlanDetailDialogState();
}

class _PlanDetailDialogState extends State<_PlanDetailDialog> {
  late final TextEditingController _titleController = TextEditingController(
    text: widget.initialTitle,
  );
  late final TextEditingController _amountController = TextEditingController(
    text: widget.initialAmountCents == null
        ? ''
        : Money(widget.initialAmountCents!).toString(),
  );
  late DateTime _date;
  late final TextEditingController _dateController;
  String? _accountId;

  @override
  void initState() {
    super.initState();
    _date = widget.initialDate;
    _dateController = TextEditingController(text: _dateText(_date));
    _accountId = widget.initialAccountId;
  }

  @override
  void dispose() {
    _titleController.dispose();
    _amountController.dispose();
    _dateController.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: widget.minDate,
      lastDate: widget.maxDate ?? DateTime(2100),
      helpText: '选择明细日期',
    );
    if (picked == null) return;
    setState(() {
      _date = _dayOf(picked);
      _dateController.text = _dateText(_date);
    });
  }

  void _submit() {
    final title = _titleController.text.trim();
    final money = Money.tryParse(_amountController.text);
    if (title.isEmpty || money == null || money.cents <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请填写名称和大于 0 的金额')),
      );
      return;
    }
    Navigator.of(context).pop(
      PlanDetailInput(
        title: title,
        amountCents: money.cents,
        date: _date,
        accountId: _accountId,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LedgerFormDialog(
      title: Text(widget.title),
      confirmLabel: '保存',
      confirmKey: ValueKey('${widget.keyPrefix}-confirm'),
      onConfirm: _submit,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            key: ValueKey('${widget.keyPrefix}-title'),
            controller: _titleController,
            decoration: const InputDecoration(labelText: '名称'),
          ),
          const SizedBox(height: 12),
          TextField(
            key: ValueKey('${widget.keyPrefix}-amount'),
            controller: _amountController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: '金额',
              prefixText: '¥ ',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: ValueKey('${widget.keyPrefix}-date'),
            controller: _dateController,
            readOnly: true,
            onTap: _pickDate,
            decoration: const InputDecoration(
              labelText: '日期',
              suffixIcon: Icon(Icons.calendar_today_outlined),
            ),
          ),
          if (widget.accounts.isNotEmpty) ...[
            const SizedBox(height: 12),
            DropdownButtonFormField<String?>(
              key: ValueKey('${widget.keyPrefix}-account'),
              initialValue: _accountId,
              items: [
                const DropdownMenuItem(value: null, child: Text('结算时再定')),
                for (final account in widget.accounts)
                  DropdownMenuItem(
                    value: account.id,
                    child: Text(account.displayName),
                  ),
              ],
              onChanged: (value) => setState(() => _accountId = value),
              decoration: const InputDecoration(labelText: '预计落点账户'),
            ),
          ],
        ],
      ),
    );
  }
}

DateTime _dayOf(DateTime value) =>
    DateTime(value.year, value.month, value.day);

String _dateText(DateTime value) =>
    '${value.year}-${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';
