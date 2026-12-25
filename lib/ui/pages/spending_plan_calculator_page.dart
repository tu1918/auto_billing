import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../core/money.dart';
import '../../domain/model/plan.dart';
import '../../domain/model/spending_plan_view.dart';
import '../../domain/rules/report.dart';
import 'expense_plan_editor_page.dart';

/// 支出规划计算器：选规划对象、问上限、问「假如在某天花一笔」。
///
/// 全部结果都从规划页那条曲线的点直接算出来，不重跑派生：
/// 在 [day] 花 X，只影响那天及之后的余额，所以只需看那天起的最低点。
class SpendingPlanCalculatorPage extends StatefulWidget {
  const SpendingPlanCalculatorPage({
    super.key,
    required this.session,
    this.initialPlanId,
    required this.rangeStart,
    required this.rangeEnd,
    this.onApplyAmount,
  });

  final LedgerSession session;
  final String? initialPlanId;
  final DateTime rangeStart;
  final DateTime rangeEnd;

  /// 从支出计划编辑器进入时传入：把算出的额度回填到编辑器，不写账本。
  final void Function(int cents)? onApplyAmount;

  @override
  State<SpendingPlanCalculatorPage> createState() =>
      _SpendingPlanCalculatorPageState();
}

class _SpendingPlanCalculatorPageState
    extends State<SpendingPlanCalculatorPage> {
  final _amountController = TextEditingController();
  late DateTime _day;
  String? _planId;

  /// 可选作规划对象的支出型计划：未结束、设了支出目标额度。
  List<Plan> get _scopePlans {
    final byId = <String, Plan>{
      for (final plan in widget.session.planning.plans) plan.id: plan,
      for (final summary in widget.session.planView.summaries)
        summary.plan.id: summary.plan,
    };
    return [
      for (final plan in byId.values)
        if (!plan.closed &&
            plan.spec.targetCents != null &&
            plan.spec.targetDirection == PlanTargetDirection.outflow)
          plan,
    ];
  }

  String? get _scopeId {
    final id = _planId;
    if (id == null) return null;
    return _scopePlans.any((plan) => plan.id == id) ? id : null;
  }

  SpendingPlanView get _view => widget.session.spendingPlan(
    planId: _scopeId,
    rangeStart: widget.rangeStart,
    rangeEnd: widget.rangeEnd,
  );

  @override
  void initState() {
    super.initState();
    _planId = widget.initialPlanId;
    final now = widget.session.now;
    _day = DateTime(now.year, now.month, now.day);
    _amountController.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _amountController.dispose();
    super.dispose();
  }

  String _dateText(DateTime value) =>
      '${value.year}-${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';

  int? get _amountCents {
    final raw = _amountController.text.trim();
    if (raw.isEmpty) return null;
    return Money.tryParse(raw)?.cents;
  }

  Future<void> _pickDay() async {
    final now = widget.session.now;
    final first = DateTime(now.year, now.month, now.day);
    final picked = await showDatePicker(
      context: context,
      initialDate: _day.isBefore(first) ? first : _day,
      firstDate: first,
      lastDate: _view.horizonEnd,
    );
    if (picked != null && mounted) {
      setState(() => _day = DateTime(picked.year, picked.month, picked.day));
    }
  }

  Future<void> _newExpensePlan() async {
    final created = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => ExpensePlanEditorPage(
          session: widget.session,
          initialPeriod: ReportPeriod(
            unit: ReportPeriodUnit.day,
            start: widget.rangeStart,
            end: widget.rangeEnd,
          ),
        ),
      ),
    );
    if (created == true && mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final view = _view;
    final limit = view.maxSpendableOn(_day);
    final amount = _amountCents;
    final plans = _scopePlans;
    final scopeId = _scopeId;

    return Scaffold(
      appBar: AppBar(title: const Text('支出规划计算器')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 40),
        children: [
          Text('规划对象', style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                key: const ValueKey('calculator-scope-all'),
                label: const Text('全部资金'),
                selected: scopeId == null,
                onSelected: (_) => setState(() => _planId = null),
              ),
              for (final plan in plans)
                ChoiceChip(
                  key: ValueKey('calculator-scope-${plan.id}'),
                  label: Text(plan.spec.title),
                  selected: scopeId == plan.id,
                  onSelected: (_) => setState(() => _planId = plan.id),
                ),
              ActionChip(
                key: const ValueKey('calculator-scope-new'),
                avatar: const Icon(Icons.add_rounded, size: 16),
                label: const Text('新建支出预算'),
                onPressed: _newExpensePlan,
              ),
            ],
          ),
          if (plans.isEmpty) ...[
            const SizedBox(height: 6),
            Text(
              '按计划额度算要先选一个支出预算；也可以按全部资金算，或新建支出预算。',
              key: const ValueKey('calculator-scope-empty'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: 16),
          Text(view.anchorTitle, style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          if (!view.anchorAvailable)
            Text(
              view.unavailableReason ?? '暂时算不出可支配金额',
              key: const ValueKey('calculator-unavailable'),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.error,
              ),
            )
          else ...[
            Text(
              '现在起最多还能自由支出',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              '¥ ${Money(view.maxSpendableCents ?? 0)}',
              key: const ValueKey('calculator-limit'),
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(height: 20),
            Text('假如在某天花一笔', style: theme.textTheme.titleSmall),
            const SizedBox(height: 10),
            Row(
              children: [
                OutlinedButton.icon(
                  key: const ValueKey('calculator-pick-day'),
                  onPressed: _pickDay,
                  icon: const Icon(Icons.event_outlined, size: 18),
                  label: Text(_dateText(_day)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    key: const ValueKey('calculator-amount'),
                    controller: _amountController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: '金额（元）',
                      prefixText: '¥ ',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (limit == null)
              const SizedBox.shrink()
            else if (amount == null || amount <= 0)
              Text(
                '在这天或之后花一笔，最多能花 ¥ ${Money(limit)}。',
                key: const ValueKey('calculator-day-limit'),
                style: theme.textTheme.bodyMedium,
              )
            else if (amount <= limit)
              Text(
                '可以：花完 ¥ ${Money(amount)} 之后，之后最低点还剩 '
                '¥ ${Money(limit - amount)}，不会见红。',
                key: const ValueKey('calculator-result-ok'),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.primary,
                ),
              )
            else ...[
              Text(
                '不行：这笔钱比这天起能承受的多 ¥ ${Money(amount - limit)}。',
                key: const ValueKey('calculator-result-over'),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.error,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (_firstShortfall(view, _day, amount) case (
                final day,
                final gap,
              )) ...[
                const SizedBox(height: 6),
                Text(
                  '最早会在 ${_dateText(day)} 见红，缺口 ¥ ${Money(gap)}。',
                  key: const ValueKey('calculator-result-day'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ],
            ],
            if (view.maxSpendableCents case final max?
                when widget.onApplyAmount != null) ...[
              const SizedBox(height: 16),
              FilledButton.icon(
                key: const ValueKey('calculator-apply'),
                onPressed: () {
                  final cents = max < 0 ? 0 : max;
                  widget.onApplyAmount!(cents);
                  Navigator.of(context).pop();
                },
                icon: const Icon(Icons.check_circle_outline, size: 18),
                label: Text('用它作为额度（¥ ${Money(max < 0 ? 0 : max)}）'),
              ),
            ],
          ],
        ],
      ),
    );
  }

  /// 花了 [amount] 之后，最早见红的日期和缺口；没见红返回 null。
  (DateTime, int)? _firstShortfall(
    SpendingPlanView view,
    DateTime day,
    int amount,
  ) {
    for (final point in view.curve) {
      if (point.day.isBefore(day)) continue;
      final after = point.balanceCents - amount;
      if (after < 0) return (point.day, -after);
    }
    return null;
  }
}
