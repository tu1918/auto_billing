// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../core/money.dart';
import '../../domain/category_usage.dart';
import '../../domain/model/category.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_recurrence.dart';
import '../../domain/model/plan_semantics.dart';
import '../../domain/plan_recurrence_schedule.dart';
import '../../domain/rules/report.dart';
import '../adapters/recurring_event_plan_adapter.dart';
import '../theme/page_themes.dart';
import '../widgets/category_picker_sheet.dart';
import '../widgets/ledger_controls.dart';
import '../widgets/ledger_dropdown.dart';
import '../widgets/ledger_form_dialog.dart';
import '../widgets/ledger_glass_card.dart';
import '../../domain/model/page_tool.dart';
import '../theme/ledger_theme.dart';
import '../widgets/ledger_page_shell.dart';
import '../widgets/page_toolbar.dart';

/// 周期事件：工资、房租、订阅等重复收支。
///
/// 一次性收支走待收待还，不在这里创建。
final class RecurringEventEditorPage extends StatefulWidget {
  const RecurringEventEditorPage({
    super.key,
    required this.session,
    required this.initialPeriod,
    this.ruleId,
    this.initialDirection = PlanBudgetDirection.outflow,
    this.directionLocked = false,
    this.onChanged,
  });

  final LedgerSession session;
  final ReportPeriod initialPeriod;
  final String? ruleId;

  /// 新建时的默认方向；收入页新建周期收入时传 inflow。
  final PlanBudgetDirection initialDirection;

  /// 创建页是否固定方向：从收入 / 分配页或类型托盘选好类型后不再切换方向。
  final bool directionLocked;
  final VoidCallback? onChanged;

  @override
  State<RecurringEventEditorPage> createState() =>
      _RecurringEventEditorPageState();
}

class _RecurringEventEditorPageState extends State<RecurringEventEditorPage> {
  final _titleController = TextEditingController();
  final _amountController = TextEditingController();
  final _baselineController = TextEditingController();
  final _intervalController = TextEditingController(text: '1');
  late final TextEditingController _firstController;
  late final TextEditingController _endController;
  late DateTime _first;
  DateTime? _end;
  late PlanBudgetDirection _direction = widget.initialDirection;
  PlanRecurrenceUnit _unit = PlanRecurrenceUnit.month;
  bool _busy = false;
  String? _categoryId;
  String? _budgetId;

  PlanRecurrenceRule? get _rule => widget.ruleId == null
      ? null
      : widget.session.planRecurrences.byId(widget.ruleId!);

  bool get _editing => widget.ruleId != null;

  /// 正在编辑的规则是否已停止：停止后仍可编辑（保存即按新设置重启）或删除。
  bool get _stopped =>
      widget.ruleId != null &&
      widget.session.planRecurrences.stoppedOn.containsKey(widget.ruleId!);

  DateTime get _today {
    final now = widget.session.now;
    return DateTime(now.year, now.month, now.day);
  }

  @override
  void initState() {
    super.initState();
    _first = _today;
    final rule = _rule;
    if (rule != null) {
      _titleController.text = rule.title;
      _amountController.text = Money(rule.amountCents).toString();
      _direction = rule.direction;
      _unit = rule.unit;
      _intervalController.text = '${rule.interval}';
      // 已停止的规则重新开始时从今天算起；生效中的规则从下一个未生成期次起。
      if (_stopped) {
        _first = _today;
      } else {
        final next = _nextOccurrence(rule);
        _first = next.isBefore(_today) ? _today : next;
      }
      _end = rule.endingOn;
      _categoryId = rule.defaults.categoryId;
      _budgetId = rule.budgetId;
      if (rule.defaults.baselineCents case final baseline?) {
        _baselineController.text = Money(baseline).toString();
      }
    } else {
      final start = widget.initialPeriod.start;
      _first = start.isAfter(_today) ? start : _today;
    }
    _firstController = TextEditingController(text: _dateText(_first));
    _endController = TextEditingController(
      text: _end == null ? '' : _dateText(_end!),
    );
  }

  @override
  void dispose() {
    _titleController.dispose();
    _amountController.dispose();
    _baselineController.dispose();
    _intervalController.dispose();
    _firstController.dispose();
    _endController.dispose();
    super.dispose();
  }

  DateTime _nextOccurrence(PlanRecurrenceRule rule) {
    for (final slot in planRecurrenceSlots(
      rule,
      DateTime(_today.year + 2, _today.month, _today.day),
    )) {
      if (!slot.period.start.isBefore(_today)) return slot.period.start;
    }
    return _today;
  }

  /// 编辑时只替换未生成的期次，保留原规则里编辑页不改的语义。
  PlanRecurrenceDefaults _defaultsFor(PlanRecurrenceRule rule) =>
      PlanRecurrenceDefaults(
        categoryId: _categoryId,
        counterpartyId: rule.defaults.counterpartyId,
        preferredAccountId: rule.defaults.preferredAccountId,
        rolloverPolicy: rule.defaults.rolloverPolicy,
        dailyPacingEnabled: rule.defaults.dailyPacingEnabled,
        dailyPaceCents: rule.defaults.dailyPaceCents,
        usage: rule.defaults.usage,
        timingCertainty: rule.defaults.timingCertainty,
        windowDays: rule.defaults.windowDays,
        sourceTxnId: rule.defaults.sourceTxnId,
        savingPlan: rule.defaults.savingPlan,
        baselineCents: _baselineForSave,
      );

  /// 新规则要接着生成的期数：原上限减去 [_first] 之前已经发生的期次。
  int? _remainingOccurrences(PlanRecurrenceRule rule) {
    final cap = rule.maxOccurrences;
    if (cap == null) return null;
    final before = DateTime(_first.year, _first.month, _first.day - 1);
    final used = planRecurrenceSlots(rule, before).length;
    return cap - used;
  }

  Future<void> _pickFirst() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _first,
      firstDate: _today,
      lastDate: DateTime(2100),
      helpText: '选择首次发生日',
    );
    if (picked == null) return;
    setState(() {
      _first = DateTime(picked.year, picked.month, picked.day);
      _firstController.text = _dateText(_first);
    });
  }

  Future<void> _pickEnd() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _end ?? _first,
      firstDate: _first,
      lastDate: DateTime(2100),
      helpText: '选择结束日',
    );
    if (picked == null) return;
    setState(() {
      _end = DateTime(picked.year, picked.month, picked.day);
      _endController.text = _dateText(_end!);
    });
  }

  void _clearEnd() {
    setState(() {
      _end = null;
      _endController.text = '';
    });
  }

  Future<void> _pickCategory() async {
    final kind = _direction == PlanBudgetDirection.inflow
        ? CategoryKind.income
        : CategoryKind.expense;
    final choice = await showCategoryPicker(
      context,
      tree: widget.session.view.categories,
      kind: kind,
      selectedId: _categoryId,
      frequentCategoryIds: frequentCategoryIdsOf(
        widget.session.view,
        kind: kind,
      ),
    );
    if (choice == null) return;
    setState(() => _categoryId = choice.clear ? null : choice.id);
  }

  /// 归属预算：这条周期事件的期次物化后挂到同名预算的同期节点下面。
  ///
  /// 候选包含周期预算规则（按期解析到覆盖期次日的那一期）和不带规则的
  /// 单期预算节点（期间覆盖期次日时挂上去）。
  Future<void> _pickBudget() async {
    final session = widget.session;
    final today = _today;
    final recurrence = session.planRecurrences;
    final occurrenceIds = <String>{
      for (final occurrences in recurrence.occurrences.values)
        for (final occurrence in occurrences) occurrence.nodeId,
    };
    final closed = session.planBudgetLifecycleOn(today).closedNodeIds;
    final budgetRules = [
      for (final rule in recurrence.activeRules)
        if (rule.defaults.usage == PlanUsage.budget &&
            rule.direction == _direction &&
            rule.id != widget.ruleId)
          rule,
    ]..sort((a, b) => a.title.compareTo(b.title));
    final singleBudgets = [
      for (final node in session.planBudgetView.nodes)
        if (!closed.contains(node.id) &&
            !occurrenceIds.contains(node.id) &&
            node.direction == _direction &&
            session.planSemantics.of(node.id)?.usage == PlanUsage.budget &&
            (node.period.end == null || !node.period.end!.isBefore(today)))
          node,
    ]..sort((a, b) => a.period.start.compareTo(b.period.start));
    final picked = await showLedgerModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              key: const ValueKey('recurring-event-budget-none'),
              title: const Text('不归属预算'),
              subtitle: const Text('期次留在顶层，不算进预算'),
              selected: _budgetId == null,
              onTap: () => Navigator.of(sheetContext).pop(''),
            ),
            for (final rule in budgetRules)
              ListTile(
                key: ValueKey('recurring-event-budget-${rule.id}'),
                title: Text(rule.title),
                subtitle: Text(
                  '${_cadenceText(rule)} · ¥ ${Money(rule.amountCents)}',
                ),
                selected: rule.id == _budgetId,
                onTap: () => Navigator.of(sheetContext).pop(rule.id),
              ),
            for (final node in singleBudgets)
              ListTile(
                key: ValueKey('recurring-event-budget-${node.id}'),
                title: Text(node.title),
                subtitle: Text(
                  '${_shortPeriodText(node.period)} · ¥ ${Money(node.amountCents)}',
                ),
                selected: node.id == _budgetId,
                onTap: () => Navigator.of(sheetContext).pop(node.id),
              ),
          ],
        ),
      ),
    );
    if (picked == null) return;
    setState(() => _budgetId = picked.isEmpty ? null : picked);
  }

  String get _budgetLabel {
    final id = _budgetId;
    if (id == null) return '不归属（期次留在顶层）';
    final rule = widget.session.planRecurrences.byId(id);
    if (rule != null) return rule.title;
    final node = widget.session.planBudgetView.byId(id);
    return node == null ? '已删除的预算' : node.title;
  }

  /// 只有收入方向才有基准金额；支出清空。
  int? get _baselineForSave {
    if (_direction != PlanBudgetDirection.inflow) return null;
    final money = Money.tryParse(_baselineController.text);
    return money != null && money.cents > 0 ? money.cents : null;
  }

  Future<void> _save() async {
    if (_busy) return;
    final title = _titleController.text.trim();
    final money = Money.tryParse(_amountController.text);
    final interval = int.tryParse(_intervalController.text.trim());
    if (title.isEmpty || money == null || money.cents <= 0) {
      _error('请填写名称和大于 0 的金额');
      return;
    }
    if (interval == null || interval < 1) {
      _error('周期间隔必须是不小于 1 的整数');
      return;
    }
    if (_end != null && _end!.isBefore(_first)) {
      _error('结束日不能早于首次发生日');
      return;
    }
    final baseline = _baselineForSave;
    if (baseline != null && baseline > money.cents) {
      _error('基准金额不能高于每次金额');
      return;
    }

    setState(() => _busy = true);
    try {
      final current = _rule;
      if (current == null) {
        await createRecurringActivity(
          session: widget.session,
          title: title,
          direction: _direction,
          amountCents: money.cents,
          unit: _unit,
          interval: interval,
          firstDate: _first,
          endingOn: _end,
          categoryId: _categoryId,
          budgetId: _budgetId,
          baselineCents: baseline,
        );
      } else {
        final remaining = _remainingOccurrences(current);
        if (remaining != null && remaining < 1) {
          _error('这条周期已经没有可调整的后续期次');
          return;
        }
        await replaceRecurringActivity(
          session: widget.session,
          oldRuleId: current.id,
          title: title,
          direction: _direction,
          amountCents: money.cents,
          unit: _unit,
          interval: interval,
          firstDate: _first,
          endingOn: _end,
          budgetId: _budgetId,
          categoryId: _categoryId,
          savingPlan: current.defaults.savingPlan,
          defaults: _defaultsFor(current),
          maxOccurrences: remaining,
        );
      }
      widget.onChanged?.call();
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      _error('保存失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete() async {
    final rule = _rule;
    if (rule == null) return;
    final confirmed = await showLedgerDialog<bool>(
      context: context,
      builder: (dialogContext) => LedgerFormDialog(
        title: const Text('删除这条周期事件？'),
        confirmLabel: '删除',
        destructive: true,
        onConfirm: () => Navigator.of(dialogContext).pop(true),
        child: const Text('之后不再生成新期次，未结算的未来期次会一并关闭；已发生的流水不受影响。'),
      ),
    );
    if (confirmed != true) return;
    setState(() => _busy = true);
    try {
      await deleteRecurringActivity(session: widget.session, ruleId: rule.id);
      widget.onChanged?.call();
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      _error('删除失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 停止这条周期：保留规则行并标记为已停止，可稍后编辑重启或删除。
  Future<void> _stop() async {
    final rule = _rule;
    if (rule == null) return;
    setState(() => _busy = true);
    try {
      await stopRecurringActivity(session: widget.session, ruleId: rule.id);
      widget.onChanged?.call();
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      _error('停止失败：$error');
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
    final category = _categoryId == null
        ? '未分类'
        : widget.session.view.categories.pathOf(_categoryId) ?? '未分类';
    final lockedDirection = widget.directionLocked || _editing;
    final pageTitle = _editing
        ? '编辑周期事件'
        : (widget.directionLocked
              ? (_direction == PlanBudgetDirection.inflow ? '新建周期收入' : '新建周期支出')
              : '新建周期事件');
    return LedgerPageShell(
      title: pageTitle,
      toolbar: PageToolbar(
        id: 'recurring-event-toolbar',
        pinned: const [PageTool.save],
        separatePills: true,
        itemKeys: const {PageTool.save: ValueKey('recurring-event-save')},
        disabledItems: _busy ? const {PageTool.save} : const {},
        onAction: (_) => _save(),
        menuActions: [
          if (_editing && !_stopped)
            PageToolMenuItem(
              key: const ValueKey('recurring-event-stop'),
              label: '停止这条周期',
              icon: Icons.pause_circle_outline_rounded,
              enabled: !_busy,
              onTap: _stop,
            ),
          if (_editing)
            PageToolMenuItem(
              key: const ValueKey('recurring-event-delete'),
              label: '删除周期事件',
              icon: Icons.delete_outline,
              enabled: !_busy,
              onTap: _delete,
            ),
        ],
      ),
      body: (context, contentTopInset) => ListView(
        padding: EdgeInsets.fromLTRB(
          context.ledgerSpacing.pagePadding,
          contentTopInset + 4,
          context.ledgerSpacing.pagePadding,
          LedgerPageShell.bottomInsetOf(context),
        ),
        children: [
          if (_stopped) ...[
            LedgerGlassCard(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  '这条周期已停止：保存后会按新设置从「从下次开始」重新开始，也可以直接删除。',
                  key: const ValueKey('recurring-event-stopped-hint'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
          LedgerGlassCard(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!lockedDirection) ...[
                    LedgerSegmentedButton<PlanBudgetDirection>(
                      controlKey: const ValueKey('recurring-event-direction'),
                      segments: const [
                        ButtonSegment(
                          value: PlanBudgetDirection.outflow,
                          label: Text('支出'),
                        ),
                        ButtonSegment(
                          value: PlanBudgetDirection.inflow,
                          label: Text('收入'),
                        ),
                      ],
                      selected: {_direction},
                      onSelectionChanged: (value) {
                        setState(() {
                          _direction = value.first;
                          final node = _categoryId == null
                              ? null
                              : widget.session.view.categories.byId(
                                  _categoryId,
                                );
                          final expected =
                              _direction == PlanBudgetDirection.inflow
                              ? CategoryKind.income
                              : CategoryKind.expense;
                          if (node != null && node.kind != expected) {
                            _categoryId = null;
                          }
                        });
                          final budget = _budgetId == null
                              ? null
                              : widget.session.planRecurrences.byId(
                                  _budgetId!,
                                );
                          if (budget != null &&
                              budget.direction != _direction) {
                            _budgetId = null;
                          }
                      },
                    ),
                    const SizedBox(height: 12),
                  ] else ...[
                    Text(
                      _direction == PlanBudgetDirection.inflow
                          ? '周期收入：工资、奖金、租金这类重复到账。'
                          : '周期支出：房租、订阅、保费这类重复支出。',
                      key: const ValueKey('recurring-event-direction-hint'),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  TextField(
                    key: const ValueKey('recurring-event-title'),
                    controller: _titleController,
                    decoration: const InputDecoration(
                      labelText: '名称',
                      hintText: '例如工资、房租、会员订阅',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const ValueKey('recurring-event-amount'),
                    controller: _amountController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: '每次金额',
                      prefixText: '¥ ',
                    ),
                  ),
                  if (_direction == PlanBudgetDirection.inflow) ...[
                    const SizedBox(height: 12),
                    TextField(
                      key: const ValueKey('recurring-event-baseline'),
                      controller: _baselineController,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: '基准金额（用于分配规划，可不填）',
                        prefixText: '¥ ',
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: LedgerSelect<PlanRecurrenceUnit>(
                          key: const ValueKey('recurring-event-unit'),
                          initialValue: _unit,
                          items: const [
                            LedgerSelectItem(
                              value: PlanRecurrenceUnit.day,
                              label: '每天',
                            ),
                            LedgerSelectItem(
                              value: PlanRecurrenceUnit.week,
                              label: '每周',
                            ),
                            LedgerSelectItem(
                              value: PlanRecurrenceUnit.month,
                              label: '每月',
                            ),
                            LedgerSelectItem(
                              value: PlanRecurrenceUnit.quarter,
                              label: '每季度',
                            ),
                            LedgerSelectItem(
                              value: PlanRecurrenceUnit.year,
                              label: '每年',
                            ),
                          ],
                          decoration: const InputDecoration(labelText: '周期'),
                          onChanged: (value) {
                            if (value != null) setState(() => _unit = value);
                          },
                        ),
                      ),
                      const SizedBox(width: 12),
                      SizedBox(
                        width: 110,
                        child: TextField(
                          key: const ValueKey('recurring-event-interval'),
                          controller: _intervalController,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: '每几次'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          key: const ValueKey('recurring-event-first'),
                          controller: _firstController,
                          readOnly: true,
                          onTap: _pickFirst,
                          decoration: InputDecoration(
                            labelText: _editing ? '从下次开始' : '首次发生日',
                            suffixIcon: const Icon(
                              Icons.calendar_today_outlined,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          key: const ValueKey('recurring-event-end'),
                          controller: _endController,
                          readOnly: true,
                          onTap: _pickEnd,
                          decoration: InputDecoration(
                            labelText: '结束日（可选）',
                            suffixIcon: _end == null
                                ? const Icon(Icons.calendar_today_outlined)
                                : IconButton(
                                    tooltip: '清除结束日',
                                    onPressed: _clearEnd,
                                    icon: const Icon(Icons.close),
                                  ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  ListTile(
                    key: const ValueKey('recurring-event-category'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('类目'),
                    subtitle: Text(category),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: _pickCategory,
                  ),
                  ListTile(
                    key: const ValueKey('recurring-event-budget'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('归属预算'),
                    subtitle: Text(_budgetLabel),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: _pickBudget,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '周期事件只记录重复收支；一次性款项请走待收待还。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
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

String _dateText(DateTime value) =>
    '${value.year}-${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';

String _cadenceText(PlanRecurrenceRule rule) {
  final unit = switch (rule.unit) {
    PlanRecurrenceUnit.day => '天',
    PlanRecurrenceUnit.week => '周',
    PlanRecurrenceUnit.month => '月',
    PlanRecurrenceUnit.quarter => '季度',
    PlanRecurrenceUnit.year => '年',
  };
  return rule.interval <= 1 ? '每$unit' : '每 ${rule.interval} $unit';
}

String _shortPeriodText(PlanBudgetPeriod period) {
  final end = period.end;
  final start = _monthDay(period.start);
  if (end == null || end == period.start) return start;
  return '$start–${_monthDay(end)}';
}

String _monthDay(DateTime value) =>
    '${value.month.toString().padLeft(2, '0')}.'
    '${value.day.toString().padLeft(2, '0')}';
