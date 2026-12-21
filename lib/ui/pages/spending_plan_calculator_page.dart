import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/spending_plan_view.dart';

/// 支出规划计算器：问上限、问「假如在某天花一笔」。
///
/// 全部结果都从规划页那条曲线的点直接算出来，不重跑派生：
/// 在 [day] 花 X，只影响那天及之后的余额，所以只需看那天起的最低点。
class SpendingPlanCalculatorPage extends StatefulWidget {
  const SpendingPlanCalculatorPage({super.key, required this.view});

  final SpendingPlanView view;

  @override
  State<SpendingPlanCalculatorPage> createState() =>
      _SpendingPlanCalculatorPageState();
}

class _SpendingPlanCalculatorPageState
    extends State<SpendingPlanCalculatorPage> {
  final _amountController = TextEditingController();
  late DateTime _day;

  @override
  void initState() {
    super.initState();
    final today = DateTime.now();
    _day = DateTime(today.year, today.month, today.day);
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
    final today = DateTime.now();
    final first = DateTime(today.year, today.month, today.day);
    final picked = await showDatePicker(
      context: context,
      initialDate: _day.isBefore(first) ? first : _day,
      firstDate: first,
      lastDate: widget.view.horizonEnd,
    );
    if (picked != null && mounted) {
      setState(() => _day = DateTime(picked.year, picked.month, picked.day));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final view = widget.view;
    final limit = view.maxSpendableOn(_day);
    final amount = _amountCents;

    return Scaffold(
      appBar: AppBar(title: const Text('支出规划计算器')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 40),
        children: [
          Text(
            view.anchorTitle,
            style: theme.textTheme.titleMedium,
          ),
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
              if (_firstShortfall(amount) case (final day, final gap)) ...[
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
          ],
        ],
      ),
    );
  }

  /// 花了 [amount] 之后，最早见红的日期和缺口；没见红返回 null。
  (DateTime, int)? _firstShortfall(int amount) {
    for (final point in widget.view.curve) {
      if (point.day.isBefore(_day)) continue;
      final after = point.balanceCents - amount;
      if (after < 0) return (point.day, -after);
    }
    return null;
  }
}
