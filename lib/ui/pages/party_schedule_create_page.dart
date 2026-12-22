// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../adapters/party_schedule_plan_adapter.dart';
import '../theme/ledger_theme.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/ledger_page_shell.dart';
import '../widgets/page_toolbar.dart';
import '../../domain/model/page_tool.dart';

/// 对象排期的两种创建类型：一次性与周期（分期）。
enum PartyScheduleCreateKind { once, recurring }

/// 对象名下的收款 / 还款排期创建页。
///
/// 两种类型各有独立页面：一次性只要金额与日期（日期可留空 = 未排期）；
/// 周期排期填金额、开始日、频率、间隔与可选期数，不再混在同一张表里。
final class PartyScheduleCreatePage extends StatefulWidget {
  const PartyScheduleCreatePage({
    super.key,
    required this.kind,
    required this.receivable,
    required this.today,
    this.initialStart,
    this.initialAmountCents,
    this.helperText,
  });

  final PartyScheduleCreateKind kind;
  final bool receivable;
  final DateTime today;
  final DateTime? initialStart;
  final int? initialAmountCents;
  final String? helperText;

  @override
  State<PartyScheduleCreatePage> createState() =>
      _PartyScheduleCreatePageState();
}

class _PartyScheduleCreatePageState extends State<PartyScheduleCreatePage> {
  final _amountController = TextEditingController();
  final _intervalController = TextEditingController(text: '1');
  final _occurrencesController = TextEditingController();
  DateTime? _start;
  PartyScheduleFrequency _frequency = PartyScheduleFrequency.monthly;

  bool get _once => widget.kind == PartyScheduleCreateKind.once;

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
    final money = Money.tryParse(_amountController.text);
    if (money == null || money.cents <= 0) {
      _message('请输入大于 0 的金额，例如 100.00');
      return;
    }
    final start = _start;
    if (_once) {
      FocusManager.instance.primaryFocus?.unfocus();
      Navigator.of(context).pop(
        PartyScheduleDraft(
          amountCents: money.cents,
          start: start,
          frequency: PartyScheduleFrequency.once,
        ),
      );
      return;
    }
    if (start == null) {
      _message('周期排期需要先选开始日');
      return;
    }
    final interval = int.tryParse(_intervalController.text.trim()) ?? 1;
    final occurrences = int.tryParse(_occurrencesController.text.trim());
    if (occurrences != null && occurrences < 1) {
      _message('期数需要大于 0');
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

  void _message(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final start = _start;
    final title = _once
        ? (widget.receivable ? '添加收款排期' : '添加还款排期')
        : (widget.receivable ? '添加周期收款排期' : '添加周期还款排期');
    return LedgerPageShell(
      title: title,
      toolbar: PageToolbar(
        id: 'party-schedule-toolbar',
        pinned: const [PageTool.save],
        itemKeys: const {PageTool.save: ValueKey('party-schedule-save')},
        onAction: (_) => _submit(),
      ),
      body: (context, contentTopInset) => ListView(
        padding: EdgeInsets.fromLTRB(
          context.ledgerSpacing.pagePadding,
          contentTopInset + 4,
          context.ledgerSpacing.pagePadding,
          LedgerPageShell.bottomInsetOf(context),
        ),
        children: [
          LedgerGlassCard(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextFormField(
                    key: const ValueKey('party-schedule-amount'),
                    controller: _amountController,
                    autofocus: true,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: widget.receivable
                          ? (widget.kind == PartyScheduleCreateKind.once
                                ? '收款金额（元）'
                                : '每期收款金额（元）')
                          : (widget.kind == PartyScheduleCreateKind.once
                                ? '还款金额（元）'
                                : '每期还款金额（元）'),
                      hintText: '例如 100.00',
                      prefixText: '¥ ',
                    ),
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
                      Text(
                        _once ? '预计日期' : '开始日',
                        style: theme.textTheme.bodyMedium,
                      ),
                      const Spacer(),
                      if (start == null)
                        TextButton.icon(
                          key: const ValueKey('party-schedule-start'),
                          onPressed: _pickStart,
                          icon: const Icon(Icons.calendar_today, size: 15),
                          label: Text(_once ? '不设日期（未排期）' : '选择开始日'),
                        )
                      else
                        TextButton.icon(
                          key: const ValueKey('party-schedule-start'),
                          onPressed: _pickStart,
                          icon: const Icon(Icons.calendar_today, size: 15),
                          label: Text(_dateText(start)),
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
                      _once
                          ? (start == null
                                ? '不设日期就是未排期：只记在对象名下，不生成任何计划。'
                                : '有日期才会生成一条计划期次。')
                          : (start == null
                                ? '周期排期需要先选开始日才会生成期次。'
                                : '从开始日起按下面的频率生成计划期次。'),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  if (!_once) ...[
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        for (final frequency in const [
                          PartyScheduleFrequency.daily,
                          PartyScheduleFrequency.weekly,
                          PartyScheduleFrequency.monthly,
                          PartyScheduleFrequency.yearly,
                        ])
                          ChoiceChip(
                            key: ValueKey(
                              'party-schedule-freq-${frequency.name}',
                            ),
                            label: Text(
                              partyScheduleFrequencyLabel(frequency, 1),
                            ),
                            selected: _frequency == frequency,
                            onSelected: (_) =>
                                setState(() => _frequency = frequency),
                          ),
                      ],
                    ),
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
              ),
            ),
          ),
        ],
      ),
    );
  }
}
