// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../core/money.dart';
import '../../domain/model/page_tool.dart';
import '../../domain/rules/report.dart';
import '../adapters/plan_editor_plan_adapter.dart';
import '../theme/ledger_theme.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/ledger_page_shell.dart';
import '../widgets/page_toolbar.dart';

/// 收入页可以创建的一次性计划类型。
///
/// 两种类型各走独立的创建页，表单只保留该类型必需的字段。
enum IncomePlanCreateKind { oneOff, goal }

DateTime _day(DateTime value) => DateTime(value.year, value.month, value.day);

String _dateText(DateTime value) =>
    '${value.year}-${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';

/// 一次性收入的创建页：只要名称、金额与预计到账日期。
///
/// 收入目标（期间 + 目标金额）有自己独立的创建页，不混在同一张表里。
final class IncomeOneOffCreatePage extends StatefulWidget {
  const IncomeOneOffCreatePage({
    super.key,
    required this.session,
    required this.initialPeriod,
    this.onChanged,
  });

  final LedgerSession session;
  final ReportPeriod initialPeriod;
  final VoidCallback? onChanged;

  @override
  State<IncomeOneOffCreatePage> createState() => _IncomeOneOffCreatePageState();
}

class _IncomeOneOffCreatePageState extends State<IncomeOneOffCreatePage> {
  final _titleController = TextEditingController();
  final _amountController = TextEditingController();
  final _baselineController = TextEditingController();
  late final TextEditingController _dateController;
  late DateTime _date;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final now = widget.session.now;
    final today = DateTime(now.year, now.month, now.day);
    final start = widget.initialPeriod.start;
    _date = start.isAfter(today) ? start : today;
    _dateController = TextEditingController(text: _dateText(_date));
  }

  @override
  void dispose() {
    _titleController.dispose();
    _amountController.dispose();
    _baselineController.dispose();
    _dateController.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      helpText: '选择预计到账日期',
    );
    if (picked == null) return;
    setState(() {
      _date = _day(picked);
      _dateController.text = _dateText(_date);
    });
  }

  Future<void> _save() async {
    if (_busy) return;
    final title = _titleController.text.trim();
    final money = Money.tryParse(_amountController.text);
    if (title.isEmpty || money == null || money.cents <= 0) {
      _error('请填写名称和大于 0 的金额');
      return;
    }
    final baseline = Money.tryParse(_baselineController.text);
    final baselineCents = baseline != null && baseline.cents > 0
        ? baseline.cents
        : null;
    if (baselineCents != null && baselineCents > money.cents) {
      _error('基准金额不能高于金额');
      return;
    }
    setState(() => _busy = true);
    try {
      await createUnifiedIncomePlan(
        session: widget.session,
        title: title,
        amountCents: money.cents,
        day: _date,
        baselineCents: baselineCents,
      );
      widget.onChanged?.call();
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      _error('保存失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _error(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LedgerPageShell(
      title: '新建一次性收入',
      toolbar: PageToolbar(
        id: 'income-one-off-toolbar',
        pinned: const [PageTool.save],
        itemKeys: const {PageTool.save: ValueKey('income-plan-save')},
        onAction: (_) => _save(),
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
                  Text(
                    '年终奖、退税、卖闲置这类预计会来的一笔钱。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const ValueKey('income-plan-title'),
                    controller: _titleController,
                    autofocus: true,
                    decoration: const InputDecoration(labelText: '名称'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const ValueKey('income-plan-amount'),
                    controller: _amountController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: '金额',
                      prefixText: '¥ ',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const ValueKey('income-plan-baseline'),
                    controller: _baselineController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: '基准金额（用于分配规划，可不填）',
                      prefixText: '¥ ',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const ValueKey('income-plan-date'),
                    controller: _dateController,
                    readOnly: true,
                    onTap: _pickDate,
                    decoration: const InputDecoration(
                      labelText: '预计到账日期',
                      suffixIcon: Icon(Icons.calendar_today_outlined, size: 18),
                      suffixIconConstraints: BoxConstraints(
                        minWidth: 32,
                        minHeight: 32,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 收入目标的创建页：名称、目标金额、起止期间。
///
/// 只有目标型才有结束日；一次性收入的创建页不带这些字段。
final class IncomeGoalCreatePage extends StatefulWidget {
  const IncomeGoalCreatePage({
    super.key,
    required this.session,
    required this.initialPeriod,
    this.onChanged,
  });

  final LedgerSession session;
  final ReportPeriod initialPeriod;
  final VoidCallback? onChanged;

  @override
  State<IncomeGoalCreatePage> createState() => _IncomeGoalCreatePageState();
}

class _IncomeGoalCreatePageState extends State<IncomeGoalCreatePage> {
  final _titleController = TextEditingController();
  final _amountController = TextEditingController();
  late final TextEditingController _startController;
  late final TextEditingController _endController;
  late DateTime _start;
  DateTime? _end;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final now = widget.session.now;
    final today = DateTime(now.year, now.month, now.day);
    final start = widget.initialPeriod.start;
    _start = start.isAfter(today) ? start : today;
    _startController = TextEditingController(text: _dateText(_start));
    _endController = TextEditingController();
  }

  @override
  void dispose() {
    _titleController.dispose();
    _amountController.dispose();
    _startController.dispose();
    _endController.dispose();
    super.dispose();
  }

  Future<void> _pickStart() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _start,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      helpText: '选择开始日期',
    );
    if (picked == null) return;
    setState(() {
      _start = _day(picked);
      _startController.text = _dateText(_start);
      final end = _end;
      if (end != null && end.isBefore(_start)) {
        _end = _start;
        _endController.text = _dateText(_start);
      }
    });
  }

  Future<void> _pickEnd() async {
    final end = _end;
    final picked = await showDatePicker(
      context: context,
      initialDate: end == null || end.isBefore(_start) ? _start : end,
      firstDate: _start,
      lastDate: DateTime(2100),
      helpText: '选择结束日期',
    );
    if (picked == null) return;
    setState(() {
      _end = _day(picked);
      _endController.text = _dateText(_end!);
    });
  }

  void _clearEnd() {
    setState(() {
      _end = null;
      _endController.text = '';
    });
  }

  Future<void> _save() async {
    if (_busy) return;
    final title = _titleController.text.trim();
    final money = Money.tryParse(_amountController.text);
    if (title.isEmpty || money == null || money.cents <= 0) {
      _error('请填写名称和大于 0 的目标金额');
      return;
    }
    final end = _end;
    if (end != null && end.isBefore(_start)) {
      _error('结束日期不能早于开始日期');
      return;
    }
    setState(() => _busy = true);
    try {
      await createUnifiedIncomePlan(
        session: widget.session,
        title: title,
        amountCents: money.cents,
        day: _start,
        end: end,
        target: true,
      );
      widget.onChanged?.call();
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      _error('保存失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _error(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LedgerPageShell(
      title: '新建收入目标',
      toolbar: PageToolbar(
        id: 'income-goal-toolbar',
        pinned: const [PageTool.save],
        itemKeys: const {PageTool.save: ValueKey('income-plan-save')},
        onAction: (_) => _save(),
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
                  Text(
                    '给一段时间里的收入定个目标；结束日可以不设。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const ValueKey('income-plan-title'),
                    controller: _titleController,
                    autofocus: true,
                    decoration: const InputDecoration(labelText: '名称'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const ValueKey('income-plan-amount'),
                    controller: _amountController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: '目标金额',
                      prefixText: '¥ ',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const ValueKey('income-plan-start'),
                    controller: _startController,
                    readOnly: true,
                    onTap: _pickStart,
                    decoration: const InputDecoration(
                      labelText: '开始日期',
                      suffixIcon: Icon(Icons.calendar_today_outlined, size: 18),
                      suffixIconConstraints: BoxConstraints(
                        minWidth: 32,
                        minHeight: 32,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const ValueKey('income-plan-end'),
                    controller: _endController,
                    readOnly: true,
                    onTap: _pickEnd,
                    decoration: InputDecoration(
                      labelText: '结束日期',
                      hintText: '不设结束日',
                      suffixIcon: _end == null
                          ? const Icon(Icons.calendar_today_outlined, size: 18)
                          : IconButton(
                              key: const ValueKey('income-plan-end-clear'),
                              tooltip: '清除结束日期',
                              onPressed: _clearEnd,
                              icon: const Icon(Icons.close, size: 18),
                            ),
                      suffixIconConstraints: const BoxConstraints(
                        minWidth: 32,
                        minHeight: 32,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
