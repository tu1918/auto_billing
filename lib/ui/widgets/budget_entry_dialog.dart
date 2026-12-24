// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/category_usage.dart';
import '../../domain/model/budget.dart';
import '../../domain/model/category.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/planning.dart';
import 'category_picker_sheet.dart';
import 'ledger_dropdown.dart';
import '../theme/page_themes.dart';
import 'ledger_controls.dart';
import 'ledger_form_dialog.dart';

final class BudgetEntryInput {
  const BudgetEntryInput({
    required this.direction,
    required this.period,
    required this.scope,
    required this.allocatedCents,
    this.periodInterval = 1,
    this.customPeriod = false,
    this.categoryId,
    this.rolloverPolicy = BudgetRolloverPolicy.none,
    this.dailyPacingEnabled = true,
    this.dailyPaceCents,
  });

  final PlanDirection direction;
  final BudgetPeriodUnit period;
  final BudgetScope scope;
  final int allocatedCents;

  /// 1 = 预设周期（每日 / 每周 / 每月 / 每年）；>1 = 每 N 个单位一个周期。
  final int periodInterval;

  /// true = 自定义周期：锚点保留当天，不归一化到日历边界。
  final bool customPeriod;
  final String? categoryId;

  /// 剩余额度怎么带到下一期。
  final BudgetRolloverPolicy rolloverPolicy;

  /// 是否展示「今日还能花」。
  final bool dailyPacingEnabled;

  /// 目标日均节奏；null = 不启用节奏模式，退回动态均摊。
  final int? dailyPaceCents;
}

Future<BudgetEntryInput?> showBudgetEntryDialog(
  BuildContext context, {
  required LedgerView view,
}) => showLedgerDialog<BudgetEntryInput>(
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
  bool _customPeriod = false;
  BudgetRolloverPolicy _rolloverPolicy = BudgetRolloverPolicy.none;
  bool _dailyPacingEnabled = true;
  final _paceController = TextEditingController();
  late final TextEditingController _intervalController = TextEditingController(
    text: '2',
  );

  @override
  void dispose() {
    _amountController.dispose();
    _paceController.dispose();
    _intervalController.dispose();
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
    final kind = _direction == PlanDirection.inflow
        ? CategoryKind.income
        : CategoryKind.expense;
    final choice = await showCategoryPicker(
      context,
      tree: widget.view.categories,
      kind: kind,
      selectedId: _categoryId,
      frequentCategoryIds: frequentCategoryIdsOf(widget.view, kind: kind),
    );
    if (choice == null) return;
    setState(() => _categoryId = choice.clear ? null : choice.id);
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    if (_scope == BudgetScope.category && _categoryId == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('请选择预算类目')));
      return;
    }
    final interval = _resolveInterval();
    if (interval == null) return;
    final money = Money.tryParse(_amountController.text);
    if (money == null || money.cents < 0) return;
    int? paceCents;
    final paceText = _paceController.text.trim();
    if (_dailyPacingEnabled &&
        _direction == PlanDirection.outflow &&
        paceText.isNotEmpty) {
      final pace = Money.tryParse(paceText);
      if (pace == null || pace.cents <= 0) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('目标日均需要是大于 0 的金额')));
        return;
      }
      paceCents = pace.cents;
    }
    Navigator.of(context).pop(
      BudgetEntryInput(
        direction: _direction,
        period: _period,
        scope: _scope,
        allocatedCents: money.cents,
        periodInterval: interval,
        customPeriod: _customPeriod,
        categoryId: _scope == BudgetScope.category ? _categoryId : null,
        rolloverPolicy: _rolloverPolicy,
        dailyPacingEnabled: _dailyPacingEnabled,
        dailyPaceCents: paceCents,
      ),
    );
  }

  /// 自定义模式解析间隔数；非法时提示并返回 null。
  int? _resolveInterval() {
    if (!_customPeriod) return 1;
    final raw = int.tryParse(_intervalController.text.trim());
    if (raw == null || raw < 1) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('周期间隔必须是不小于 1 的整数')));
      return null;
    }
    return raw;
  }

  @override
  Widget build(BuildContext context) {
    final categoryLabel = widget.view.categories.pathOf(_categoryId) ?? '选择类目';
    return LedgerFormDialog(
      title: const Text('添加预算'),
      confirmLabel: '保存',
      confirmKey: const ValueKey('budget-save'),
      onConfirm: _submit,
      contentWidth: 440,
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
                  ButtonSegment(value: PlanDirection.inflow, label: Text('收入')),
                ],
                selected: {_direction},
                onSelectionChanged: (value) => _setDirection(value.single),
              ),
              const SizedBox(height: 16),
              LedgerSelect<_PeriodPreset>(
                controlKey: const ValueKey('budget-period'),
                initialValue: _customPeriod
                    ? _PeriodPreset.custom
                    : _presetOf(_period),
                decoration: const InputDecoration(labelText: '周期'),
                items: const [
                  LedgerSelectItem(value: _PeriodPreset.day, label: '每日'),
                  LedgerSelectItem(value: _PeriodPreset.week, label: '每周'),
                  LedgerSelectItem(value: _PeriodPreset.month, label: '每月'),
                  LedgerSelectItem(value: _PeriodPreset.quarter, label: '每季'),
                  LedgerSelectItem(value: _PeriodPreset.year, label: '每年'),
                  LedgerSelectItem(value: _PeriodPreset.custom, label: '自定义'),
                ],
                onChanged: (value) {
                  if (value == null) return;
                  setState(() {
                    _customPeriod = value == _PeriodPreset.custom;
                    if (!_customPeriod) {
                      _period = switch (value) {
                        _PeriodPreset.day => BudgetPeriodUnit.day,
                        _PeriodPreset.week => BudgetPeriodUnit.week,
                        _PeriodPreset.month => BudgetPeriodUnit.month,
                        _PeriodPreset.quarter => BudgetPeriodUnit.quarter,
                        _PeriodPreset.year => BudgetPeriodUnit.year,
                        _PeriodPreset.custom => _period,
                      };
                    }
                  });
                },
              ),
              if (_customPeriod) ...[
                const SizedBox(height: 12),
                LedgerSelect<BudgetPeriodUnit>(
                  controlKey: const ValueKey('budget-custom-unit'),
                  initialValue: _period,
                  decoration: const InputDecoration(labelText: '周期单位'),
                  items: const [
                    LedgerSelectItem(value: BudgetPeriodUnit.day, label: '日'),
                    LedgerSelectItem(value: BudgetPeriodUnit.week, label: '周'),
                    LedgerSelectItem(value: BudgetPeriodUnit.month, label: '月'),
                    LedgerSelectItem(
                      value: BudgetPeriodUnit.quarter,
                      label: '季',
                    ),
                    LedgerSelectItem(value: BudgetPeriodUnit.year, label: '年'),
                  ],
                  onChanged: (value) {
                    if (value != null) setState(() => _period = value);
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const ValueKey('budget-interval'),
                  controller: _intervalController,
                  keyboardType: const TextInputType.numberWithOptions(),
                  decoration: const InputDecoration(
                    labelText: '每 N 个单位一个周期',
                    helperText: '从今天起算，例如每月 25 号到下月 24 号选「月 · 1」',
                  ),
                  validator: (raw) {
                    final value = int.tryParse(raw?.trim() ?? '');
                    if (value == null || value < 1) {
                      return '请输入不小于 1 的整数';
                    }
                    return null;
                  },
                ),
              ],
              const SizedBox(height: 16),
              SegmentedButton<BudgetScope>(
                segments: const [
                  ButtonSegment(value: BudgetScope.total, label: Text('总预算')),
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
              const SizedBox(height: 16),
              LedgerSelect<BudgetRolloverPolicy>(
                controlKey: const ValueKey('budget-rollover'),
                initialValue: _rolloverPolicy,
                decoration: const InputDecoration(labelText: '剩余额度结转'),
                items: const [
                  LedgerSelectItem(
                    value: BudgetRolloverPolicy.none,
                    label: '不结转，每期重新开始',
                  ),
                  LedgerSelectItem(
                    value: BudgetRolloverPolicy.carryBalance,
                    label: '结转剩余额度到下一期',
                  ),
                  LedgerSelectItem(
                    value: BudgetRolloverPolicy.carryBoth,
                    label: '超支也带到下一期',
                  ),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => _rolloverPolicy = value);
                },
              ),
              if (_direction == PlanDirection.outflow) ...[
                const SizedBox(height: 8),
                LedgerSwitchListTile(
                  controlKey: const ValueKey('budget-pacing'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('显示今日还能花'),
                  subtitle: const Text('按本期实际可花额度和剩余天数折算'),
                  value: _dailyPacingEnabled,
                  onChanged: (value) =>
                      setState(() => _dailyPacingEnabled = value),
                ),
                if (_dailyPacingEnabled) ...[
                  const SizedBox(height: 8),
                  TextFormField(
                    key: const ValueKey('budget-pace'),
                    controller: _paceController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: '目标日均（可选）',
                      hintText: '例如 ¥ 50',
                      helperText: '设定后优先按这个节奏展示，超节奏才退回动态均摊',
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

final class BudgetReviseInput {
  const BudgetReviseInput({
    required this.allocatedCents,
    required this.rolloverPolicy,
    this.dailyPacingEnabled = true,
    this.dailyPaceCents,
  });

  final int allocatedCents;
  final BudgetRolloverPolicy rolloverPolicy;
  final bool dailyPacingEnabled;

  /// null = 保持不变；0 = 清除节奏；> 0 = 设置目标日均。
  final int? dailyPaceCents;
}

Future<BudgetReviseInput?> showBudgetReviseDialog(
  BuildContext context, {
  required int initialCents,
  required BudgetRolloverPolicy initialRolloverPolicy,
  bool initialDailyPacingEnabled = true,
  int? initialDailyPaceCents,
}) => showLedgerDialog<BudgetReviseInput>(
  context: context,
  builder: (_) => _BudgetReviseDialog(
    initialCents: initialCents,
    initialRolloverPolicy: initialRolloverPolicy,
    initialDailyPacingEnabled: initialDailyPacingEnabled,
    initialDailyPaceCents: initialDailyPaceCents,
  ),
);

class _BudgetReviseDialog extends StatefulWidget {
  const _BudgetReviseDialog({
    required this.initialCents,
    required this.initialRolloverPolicy,
    required this.initialDailyPacingEnabled,
    required this.initialDailyPaceCents,
  });

  final int initialCents;
  final BudgetRolloverPolicy initialRolloverPolicy;
  final bool initialDailyPacingEnabled;
  final int? initialDailyPaceCents;

  @override
  State<_BudgetReviseDialog> createState() => _BudgetReviseDialogState();
}

class _BudgetReviseDialogState extends State<_BudgetReviseDialog> {
  late final TextEditingController _amountController = TextEditingController(
    text: Money(widget.initialCents).toString(),
  );
  late final TextEditingController _paceController = TextEditingController(
    text: widget.initialDailyPaceCents == null
        ? ''
        : Money(widget.initialDailyPaceCents!).toString(),
  );
  late BudgetRolloverPolicy _rolloverPolicy = widget.initialRolloverPolicy;
  late bool _dailyPacingEnabled = widget.initialDailyPacingEnabled;

  @override
  void dispose() {
    _amountController.dispose();
    _paceController.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    final money = Money.tryParse(_amountController.text);
    if (money == null || money.cents < 0) return;
    final paceText = _paceController.text.trim();
    final int? paceCents;
    if (!_dailyPacingEnabled || paceText.isEmpty) {
      // 空 = 清除节奏（0 在 usecase 层映射为 null）。
      paceCents = 0;
    } else {
      final pace = Money.tryParse(paceText);
      if (pace == null || pace.cents <= 0) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('目标日均需要是大于 0 的金额')));
        return;
      }
      paceCents = pace.cents;
    }
    Navigator.of(context).pop(
      BudgetReviseInput(
        allocatedCents: money.cents,
        rolloverPolicy: _rolloverPolicy,
        dailyPacingEnabled: _dailyPacingEnabled,
        dailyPaceCents: paceCents,
      ),
    );
  }

  late final _formKey = GlobalKey<FormState>();

  @override
  Widget build(BuildContext context) {
    return LedgerFormDialog(
      title: const Text('编辑预算'),
      confirmLabel: '保存',
      confirmKey: const ValueKey('budget-revise-save'),
      onConfirm: _submit,
      contentWidth: 440,
      child: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                key: const ValueKey('budget-revise-amount'),
                controller: _amountController,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: '本期额度',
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
              const SizedBox(height: 16),
              LedgerSelect<BudgetRolloverPolicy>(
                controlKey: const ValueKey('budget-revise-rollover'),
                initialValue: _rolloverPolicy,
                decoration: const InputDecoration(labelText: '剩余额度结转'),
                items: const [
                  LedgerSelectItem(
                    value: BudgetRolloverPolicy.none,
                    label: '不结转，每期重新开始',
                  ),
                  LedgerSelectItem(
                    value: BudgetRolloverPolicy.carryBalance,
                    label: '结转剩余额度到下一期',
                  ),
                  LedgerSelectItem(
                    value: BudgetRolloverPolicy.carryBoth,
                    label: '超支也带到下一期',
                  ),
                ],
                onChanged: (value) {
                  if (value != null) {
                    setState(() => _rolloverPolicy = value);
                  }
                },
              ),
              const SizedBox(height: 16),
              TextFormField(
                key: const ValueKey('budget-revise-pace'),
                controller: _paceController,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: '目标日均（可选）',
                  hintText: '留空清除',
                  helperText: '设定后优先按这个节奏展示，超节奏才退回动态均摊',
                ),
              ),
              const SizedBox(height: 8),
              LedgerSwitchListTile(
                controlKey: const ValueKey('budget-revise-pacing'),
                contentPadding: EdgeInsets.zero,
                title: const Text('显示今日还能花'),
                subtitle: const Text('按本期实际可花额度和剩余天数折算'),
                value: _dailyPacingEnabled,
                onChanged: (value) =>
                    setState(() => _dailyPacingEnabled = value),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

enum _PeriodPreset { day, week, month, quarter, year, custom }

_PeriodPreset _presetOf(BudgetPeriodUnit unit) => switch (unit) {
  BudgetPeriodUnit.day => _PeriodPreset.day,
  BudgetPeriodUnit.week => _PeriodPreset.week,
  BudgetPeriodUnit.month => _PeriodPreset.month,
  BudgetPeriodUnit.quarter => _PeriodPreset.quarter,
  BudgetPeriodUnit.year => _PeriodPreset.year,
};
