// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../domain/model/ledger_view.dart';
import '../../domain/model/planning.dart';
import '../../domain/rules/recurrence.dart';
import 'ledger_dropdown.dart';
import '../theme/page_themes.dart';

/// 周期记法的两种形态。
enum RecurringPlanMode {
  /// 按频率重复，直到结束日或手动停止。
  period,

  /// 固定期数，到期自动结束（手机分期、房租 12 期这类）。
  installment,
}

/// 参数弹窗收集到的周期参数；结束日由期数换算而来。
final class RecurringParamsInput {
  const RecurringParamsInput({
    required this.recurrence,
    required this.firstDueAt,
    this.endDate,
  });

  final RecurrenceSpec recurrence;
  final DateTime firstDueAt;
  final DateTime? endDate;
}

/// 从一笔流水推出的周期规则内容；用例层负责落库。
final class RecurringFromTxn {
  const RecurringFromTxn({
    required this.kind,
    required this.title,
    required this.amountCents,
    required this.sourceTxnId,
    required this.firstDueAt,
    required this.recurrence,
    this.endDate,
    this.categoryId,
    this.accountId,
    this.fromAccountId,
    this.toAccountId,
    this.advanceId,
    this.principalCents,
  });

  final PlanKind kind;
  final String title;
  final int amountCents;
  final String sourceTxnId;
  final DateTime firstDueAt;
  final RecurrenceSpec recurrence;
  final DateTime? endDate;
  final String? categoryId;

  /// 支出 / 收入的账户；转移不用它。
  final String? accountId;

  /// 转移的转出与转入账户。
  final String? fromAccountId;
  final String? toAccountId;

  /// 归还期次挂的欠条。只有待收 / 待还的流水会带上它。
  final String? advanceId;

  /// 每期本金，仅归还期次；为空表示整笔都是本金。
  final int? principalCents;
}

/// 详情弹层里「记为周期性」的写操作。调用方把用例绑到这里。
final class RecurringActions {
  const RecurringActions({
    required this.createFromTxn,
    required this.revise,
    required this.stop,
    this.ruleOf,
  });

  /// 创建周期规则，返回规则 id。
  final Future<String> Function(RecurringFromTxn input) createFromTxn;

  /// 修改现有规则；从 [RecurringFromTxn.sourceTxnId] 的流水发起。
  final Future<void> Function(String ruleId, RecurringFromTxn input) revise;

  /// 停止规则，[effectiveFrom] 之后的期次不再生成。
  final Future<void> Function(String ruleId, {required DateTime effectiveFrom})
  stop;

  /// 这条流水已经挂的周期规则；没有返回 null。
  final RecurringRule? Function(Txn txn)? ruleOf;
}

/// 频率选项与计划弹窗保持一致；值是选项下标。
const List<({String label, RecurrenceSpec recurrence})> kRecurringFrequencies =
    [
      (
        label: '每周',
        recurrence: RecurrenceSpec(interval: 1, unit: RecurrenceUnit.week),
      ),
      (
        label: '每月',
        recurrence: RecurrenceSpec(interval: 1, unit: RecurrenceUnit.month),
      ),
      (
        label: '每 3 个月',
        recurrence: RecurrenceSpec(interval: 3, unit: RecurrenceUnit.month),
      ),
      (
        label: '每半年',
        recurrence: RecurrenceSpec(interval: 6, unit: RecurrenceUnit.month),
      ),
      (
        label: '每年',
        recurrence: RecurrenceSpec(interval: 1, unit: RecurrenceUnit.year),
      ),
    ];

/// 频率的短标签：每月、每 3 个月、每半年、每年、每周。
String recurringFrequencyLabel(RecurrenceSpec spec) {
  for (final option in kRecurringFrequencies) {
    final value = option.recurrence;
    if (value.interval == spec.interval && value.unit == spec.unit) {
      return option.label;
    }
  }
  return switch (spec.unit) {
    RecurrenceUnit.week => '每 ${spec.interval} 周',
    RecurrenceUnit.month => '每 ${spec.interval} 个月',
    RecurrenceUnit.year => '每 ${spec.interval} 年',
  };
}

/// 规则当前版本的显示标签：每月 / 每半年 · 12期。
String recurringRuleLabel(RecurringRuleVersion version) {
  final base = recurringFrequencyLabel(version.recurrence);
  final end = version.endDate;
  if (end == null) return base;
  return '$base · ${recurringOccurrenceCount(version)}期';
}

/// 固定结束日的规则一共多少期（结束日当天含在内）。
int recurringOccurrenceCount(RecurringRuleVersion version) =>
    recurringPeriodCount(
      firstDueAt: version.effectiveFrom,
      recurrence: version.recurrence,
      endDate: version.endDate,
    );

/// 首期到结束日（含当天）之间的期数；没有结束日时返回 0（不限期数）。
int recurringPeriodCount({
  required DateTime firstDueAt,
  required RecurrenceSpec recurrence,
  required DateTime? endDate,
}) {
  if (endDate == null) return 0;
  final endExclusive = DateTime(endDate.year, endDate.month, endDate.day + 1);
  return occurrencesBetween(
    anchor: firstDueAt,
    spec: recurrence,
    start: firstDueAt,
    end: endExclusive,
  ).length;
}

PlanKind? planKindOfTxnFlow(FlowKind flow) => switch (flow) {
  FlowKind.expense => PlanKind.expense,
  FlowKind.income => PlanKind.income,
  FlowKind.transfer => PlanKind.transfer,
  _ => null,
};

/// 「记为周期性」的参数弹窗：周期选频率与结束条件，分期选期数。
Future<RecurringParamsInput?> showRecurringParamsDialog(
  BuildContext context, {
  required RecurringPlanMode mode,
  required DateTime anchor,
  required DateTime now,
  RecurringParamsInput? initial,
}) {
  return showLedgerDialog<RecurringParamsInput>(
    context: context,
    builder: (_) => _RecurringParamsDialog(
      mode: mode,
      anchor: anchor,
      now: now,
      initial: initial,
    ),
  );
}

class _RecurringParamsDialog extends StatefulWidget {
  const _RecurringParamsDialog({
    required this.mode,
    required this.anchor,
    required this.now,
    this.initial,
  });

  /// 流水发生日：首期日期的默认值按它推下一期。
  final DateTime anchor;
  final DateTime now;
  final RecurringPlanMode mode;
  final RecurringParamsInput? initial;

  @override
  State<_RecurringParamsDialog> createState() => _RecurringParamsDialogState();
}

class _RecurringParamsDialogState extends State<_RecurringParamsDialog> {
  final _formKey = GlobalKey<FormState>();
  final _occurrencesController = TextEditingController();
  late int _frequencyIndex;
  late DateTime _firstDueAt;
  DateTime? _endDate;

  /// 用户手动改过首期日期后，换频率不再自动重推。
  bool _dateEdited = false;

  bool get _isInstallment => widget.mode == RecurringPlanMode.installment;

  RecurrenceSpec get _recurrence =>
      kRecurringFrequencies[_frequencyIndex].recurrence;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    final spec = initial?.recurrence;
    _frequencyIndex = spec == null
        ? 1
        : kRecurringFrequencies.indexWhere(
            (option) =>
                option.recurrence.interval == spec.interval &&
                option.recurrence.unit == spec.unit,
          );
    if (_frequencyIndex < 0) _frequencyIndex = 1;
    _firstDueAt = initial?.firstDueAt ?? _nextAnchor(widget.anchor);
    _endDate = initial?.endDate;
    if (initial?.endDate != null) {
      final count = recurringOccurrenceCount(
        RecurringRuleVersion(
          effectiveFrom: initial!.firstDueAt,
          kind: PlanKind.expense,
          title: '',
          amount: AmountPolicy.fixed(0),
          recurrence: initial.recurrence,
          timingCertainty: TimingCertainty.fixed,
          commitment: CommitmentKind.committed,
          endDate: initial.endDate,
        ),
      );
      if (count > 0) _occurrencesController.text = '$count';
    }
  }

  @override
  void dispose() {
    _occurrencesController.dispose();
    super.dispose();
  }

  /// 锚点的下一期：每月记法默认从下个月同一天开始，
  /// 这笔流水本身已经记过账，不再重复生成当期。
  DateTime _nextAnchor(DateTime anchor) => occurrenceAt(
    DateTime(anchor.year, anchor.month, anchor.day),
    1,
    _recurrence,
  );

  void _setFrequency(int index) {
    setState(() {
      _frequencyIndex = index;
      if (!_dateEdited) _firstDueAt = _nextAnchor(widget.anchor);
    });
  }

  Future<void> _pickFirstDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _firstDueAt,
      firstDate: DateTime(widget.now.year - 5),
      lastDate: DateTime(widget.now.year + 20),
    );
    if (picked == null) return;
    setState(() {
      _firstDueAt = picked;
      _dateEdited = true;
    });
  }

  Future<void> _pickEndDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _endDate ?? _firstDueAt,
      firstDate: _firstDueAt,
      lastDate: DateTime(widget.now.year + 30),
    );
    if (picked == null) return;
    setState(() => _endDate = picked);
  }

  /// 「共 N 期」换算成结束日：第 N 期就是结束日（含当天）。
  DateTime? get _effectiveEndDate {
    if (!_isInstallment && !_formHasOccurrences) return _endDate;
    final text = _occurrencesController.text.trim();
    if (text.isEmpty) return _isInstallment ? null : _endDate;
    final total = int.tryParse(text);
    if (total == null || total < 1) return null;
    return occurrenceAt(_firstDueAt, total - 1, _recurrence);
  }

  bool get _formHasOccurrences => _occurrencesController.text.trim().isNotEmpty;

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    final endDate = _effectiveEndDate;
    if (_isInstallment && endDate == null) return;
    Navigator.of(context).pop(
      RecurringParamsInput(
        recurrence: _recurrence,
        firstDueAt: _firstDueAt,
        endDate: endDate,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(_isInstallment ? '设分期' : '设周期'),
      content: SizedBox(
        width: 360,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_isInstallment) ...[
                  TextFormField(
                    key: const ValueKey('recurring-occurrences'),
                    controller: _occurrencesController,
                    decoration: const InputDecoration(
                      labelText: '期数',
                      hintText: '例如 12',
                    ),
                    keyboardType: const TextInputType.numberWithOptions(),
                    autofocus: true,
                    validator: (value) {
                      final total = int.tryParse((value ?? '').trim());
                      if (total == null || total < 1) return '请输入期数';
                      return null;
                    },
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: 12),
                ],
                LedgerSelect<int>(
                  controlKey: const ValueKey('recurring-frequency'),
                  initialValue: _frequencyIndex,
                  decoration: InputDecoration(
                    labelText: _isInstallment ? '每期间隔' : '重复频率',
                  ),
                  items: [
                    for (var i = 0; i < kRecurringFrequencies.length; i++)
                      DropdownMenuItem(
                        value: i,
                        child: Text(kRecurringFrequencies[i].label),
                      ),
                  ],
                  onChanged: (value) => _setFrequency(value ?? 1),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  key: const ValueKey('recurring-first-date'),
                  onPressed: _pickFirstDate,
                  icon: const Icon(Icons.calendar_today_outlined),
                  label: Text('首期 ${_dateText(_firstDueAt)}'),
                ),
                if (!_isInstallment) ...[
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _occurrencesController,
                    decoration: const InputDecoration(
                      labelText: '共 N 期（可选）',
                      hintText: '填了以后结束日按期数换算',
                    ),
                    keyboardType: const TextInputType.numberWithOptions(),
                    validator: (value) {
                      final text = value?.trim();
                      if (text == null || text.isEmpty) return null;
                      final total = int.tryParse(text);
                      if (total == null || total < 1) return '请输入期数';
                      return null;
                    },
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: _pickEndDate,
                    icon: const Icon(Icons.event_busy_outlined),
                    label: Text(
                      _effectiveEndDate == null
                          ? '结束日（可选）'
                          : '重复到 ${_dateText(_effectiveEndDate!)}',
                    ),
                  ),
                ],
                const SizedBox(height: 4),
                Text(
                  '这笔流水本身保持不变，${_firstDueLabel}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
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
          key: const ValueKey('recurring-save'),
          onPressed: _submit,
          child: const Text('保存'),
        ),
      ],
    );
  }

  String get _firstDueLabel {
    final date = _dateText(_firstDueAt);
    return _isInstallment
        ? '从 $date 起每期生成一条计划。'
        : '从 $date 起按${kRecurringFrequencies[_frequencyIndex].label}生成计划。';
  }
}

String _dateText(DateTime value) =>
    '${value.year}-${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';
