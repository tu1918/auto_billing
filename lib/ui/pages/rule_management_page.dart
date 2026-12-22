// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/ui_prefs.dart';
import '../../core/money.dart';
import '../../domain/model/budget_view.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_recurrence.dart';
import '../../domain/model/plan_semantics.dart';
import '../../domain/model/tray_page.dart';
import '../../domain/plan_recurrence_schedule.dart';
import '../../domain/rules/report.dart';
import '../planning/recurrence_labels.dart';
import '../theme/ledger_theme.dart';
import '../widgets/budget_pace_bar.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/ledger_list_tile.dart';
import '../widgets/ledger_page_shell.dart';
import '../widgets/page_more_menu.dart';
import '../widgets/page_toolbar.dart';
import '../adapters/plan_editor_plan_adapter.dart';
import 'expense_plan_editor_page.dart';
import 'plan_editor_page.dart';
import 'plan_node_detail_page.dart';
import 'recurring_event_editor_page.dart';

/// 计划规则三页里的「收入」与「分配」。
///
/// 三页只管理规则：周期收入 / 周期支出规则、一次性收支计划、收入目标、
/// 支出预算、支出计划 / 支出目标、攒钱计划。物化出来的期次、结算记录与
/// 实际流水不在这里展示。
enum PlanRuleCategory { income, allocation }

String _planPeriodText(PlanBudgetNode node) {
  final start = node.period.start;
  final end = node.period.end;
  final startText =
      '${start.year}-${start.month.toString().padLeft(2, '0')}-${start.day.toString().padLeft(2, '0')}';
  if (end == null) return '$startText 起 · 长期';
  final endText =
      '${end.year}-${end.month.toString().padLeft(2, '0')}-${end.day.toString().padLeft(2, '0')}';
  return '$startText ~ $endText';
}

int _byStartThenTitle(PlanBudgetNode a, PlanBudgetNode b) {
  final byStart = a.period.start.compareTo(b.period.start);
  return byStart != 0 ? byStart : a.title.compareTo(b.title);
}

int _byRuleAnchorThenTitle(PlanRecurrenceRule a, PlanRecurrenceRule b) {
  final byAnchor = a.anchorDate.compareTo(b.anchorDate);
  return byAnchor != 0 ? byAnchor : a.title.compareTo(b.title);
}

/// 攒钱语义：目标型、每月留存、无目标存钱、伴生攒钱，方向虽然是流入，
/// 但归分配页，不算收入规则。
bool _isSavingPolicy(PlanSemantics? policy) {
  if (policy == null) return false;
  return policy.savingPlan ||
      policy.usage == PlanUsage.goal ||
      policy.periodicSaveCents != null ||
      policy.goalTargetCents != null ||
      policy.servesBudgetId != null;
}

bool _isDueRule(PlanRecurrenceRule rule) =>
    rule.defaults.usage == PlanUsage.due;

bool _isDuePolicy(PlanSemantics? policy) => policy?.usage == PlanUsage.due;

/// 一条顶层节点（含子节点 / 明细行）。
final class _NodeSegment {
  const _NodeSegment({required this.rows});

  final List<(PlanBudgetNode, int)> rows;

  PlanBudgetNode get root => rows.first.$1;
}

final class PlanRulesView extends StatefulWidget {
  const PlanRulesView({
    super.key,
    required this.session,
    required this.category,
    this.contentTopInset = 0,
    this.bottomInset = 96,
    this.onChanged,
  });

  final LedgerSession session;
  final PlanRuleCategory category;
  final double contentTopInset;

  /// 列表末尾留白：托盘页取 96（底部托盘 + 呼吸位），独立页取安全区 + 32。
  final double bottomInset;
  final VoidCallback? onChanged;

  @override
  State<PlanRulesView> createState() => _PlanRulesViewState();
}

class _PlanRulesViewState extends State<PlanRulesView> {
  ReportPeriod get _period =>
      ReportPeriod.covering(widget.session.now, ReportPeriodUnit.month);

  Future<void> _afterChange() async {
    if (!mounted) return;
    setState(() {});
    widget.onChanged?.call();
  }

  Future<void> _pushEditor(Widget page) async {
    final changed = await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute<bool>(builder: (_) => page));
    if (changed == true) await _afterChange();
  }

  Future<void> _editRule(PlanRecurrenceRule rule) async {
    await _pushEditor(
      RecurringEventEditorPage(
        session: widget.session,
        initialPeriod: _period,
        ruleId: rule.id,
        onChanged: widget.onChanged,
      ),
    );
  }

  Future<void> _openNode(PlanBudgetNode node) async {
    final policy = widget.session.planSemantics.of(node.id);
    final view = widget.session.planBudgetView;
    final isRoot = node.parentId == null || view.byId(node.parentId!) == null;
    if (isRoot &&
        node.direction == PlanBudgetDirection.outflow &&
        (policy?.usage == PlanUsage.budget || policy?.usage == PlanUsage.goal)) {
      await _pushEditor(
        ExpensePlanEditorPage(
          session: widget.session,
          initialPeriod: _period,
          nodeId: node.id,
          onChanged: widget.onChanged,
        ),
      );
      return;
    }
    if (isRoot &&
        node.direction == PlanBudgetDirection.inflow &&
        _isSavingPolicy(policy)) {
      await _pushEditor(
        PlanEditorPage(
          session: widget.session,
          initialPeriod: _period,
          planId: node.id,
          onChanged: widget.onChanged,
        ),
      );
      return;
    }
    await _pushEditor(
      PlanNodeDetailPage(
        session: widget.session,
        nodeId: node.id,
        onChanged: widget.onChanged,
      ),
    );
  }

  Future<void> _createIncomePlan() async {
    final draft = await showDialog<_IncomePlanInput>(
      context: context,
      builder: (_) => _IncomePlanDialog(today: widget.session.now),
    );
    if (draft == null || !mounted) return;
    try {
      await createUnifiedIncomePlan(
        session: widget.session,
        title: draft.title,
        amountCents: draft.amountCents,
        day: draft.day,
        end: draft.end,
        target: draft.target,
      );
      await _afterChange();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('保存失败：$error')));
    }
  }

  Future<void> _createRecurring(PlanBudgetDirection direction) async {
    await _pushEditor(
      RecurringEventEditorPage(
        session: widget.session,
        initialPeriod: _period,
        initialDirection: direction,
        onChanged: widget.onChanged,
      ),
    );
  }

  Future<void> _createIncomeRecurring() =>
      _createRecurring(PlanBudgetDirection.inflow);

  Future<void> _createExpenseRecurring() =>
      _createRecurring(PlanBudgetDirection.outflow);

  Future<void> _createExpensePlan() async {
    await _pushEditor(
      ExpensePlanEditorPage(
        session: widget.session,
        initialPeriod: _period,
        onChanged: widget.onChanged,
      ),
    );
  }

  Future<void> _createSavingPlan() async {
    await _pushEditor(
      PlanEditorPage(
        session: widget.session,
        initialPeriod: _period,
        onChanged: widget.onChanged,
      ),
    );
  }

  /// 所有周期规则物化出来的期次节点（连同子树）不再作为独立规则重复列出。
  Set<String> get _occurrenceNodeIds {
    final view = widget.session.planBudgetView;
    final ids = <String>{};
    void visit(PlanBudgetNode node) {
      if (!ids.add(node.id)) return;
      for (final child in view.childrenOf(node.id)) {
        visit(child);
      }
    }

    for (final rule in widget.session.planRecurrences.current.values) {
      for (final occurrence in widget.session.planRecurrences.occurrencesOf(
        rule.id,
      )) {
        final node = view.byId(occurrence.nodeId);
        if (node != null) visit(node);
      }
    }
    return ids;
  }

  /// 将满足条件的节点按父子关系排成根分段；父子都满足时子节点缩进显示。
  List<_NodeSegment> _segments({
    required bool Function(PlanSemantics? policy) accepts,
    required PlanBudgetDirection direction,
    required Set<String> excluded,
  }) {
    final view = widget.session.planBudgetView;
    final semantics = widget.session.planSemantics;
    final nodes = [
      for (final node in view.nodes)
        if (node.direction == direction && !excluded.contains(node.id))
          if (!_isDuePolicy(semantics.of(node.id)) &&
              accepts(semantics.of(node.id)))
            node,
    ];
    final allowedIds = {for (final node in nodes) node.id};
    final roots = [
      for (final node in nodes)
        if (node.parentId == null || !allowedIds.contains(node.parentId)) node,
    ]..sort(_byStartThenTitle);
    final segments = <_NodeSegment>[];
    final seen = <String>{};
    void visit(PlanBudgetNode root) {
      final rows = <(PlanBudgetNode, int)>[];
      final localSeen = <String>{};
      void walk(PlanBudgetNode node, int depth) {
        if (!allowedIds.contains(node.id) ||
            localSeen.contains(node.id) ||
            seen.contains(node.id)) {
          return;
        }
        localSeen.add(node.id);
        rows.add((node, depth));
        final children =
            [
              for (final child in view.childrenOf(node.id))
                if (allowedIds.contains(child.id)) child,
            ]..sort(_byStartThenTitle);
        for (final child in children) {
          walk(child, depth + 1);
        }
      }

      walk(root, 0);
      if (rows.isEmpty) return;
      seen.addAll(localSeen);
      segments.add(_NodeSegment(rows: rows));
    }

    for (final root in roots) {
      visit(root);
    }
    // 成环等异常兜底。
    for (final node in nodes) {
      if (!seen.contains(node.id)) visit(node);
    }
    segments.sort((a, b) {
      final byStart = a.root.period.start.compareTo(b.root.period.start);
      return byStart != 0 ? byStart : a.root.title.compareTo(b.root.title);
    });
    return segments;
  }

  List<PlanRecurrenceRule> _rules(bool Function(PlanRecurrenceRule) accepts) {
    final current = widget.session.planRecurrences.current.values;
    final rules = [for (final rule in current) if (accepts(rule)) rule]
      ..sort(_byRuleAnchorThenTitle);
    return rules;
  }

  Widget _sectionTitle(String text, {List<Widget> actions = const []}) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 18, 0, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.titleSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          ...actions,
        ],
      ),
    );
  }

  Widget _ruleTile(PlanRecurrenceRule rule) {
    final theme = Theme.of(context);
    final recurrence = widget.session.planRecurrences;
    final stopped = recurrence.stoppedOn.containsKey(rule.id);
    final total = planRecurrenceTotalCount(rule);
    final meta = [
      recurrenceLabel(rule),
      if (stopped) '已停止',
      total == null ? '长期' : '共 $total 期',
    ].join(' · ');
    return LedgerListTile(
      key: ValueKey('rule-${rule.id}'),
      contentPadding: const EdgeInsets.only(left: 16, right: 12),
      title: Text(rule.title),
      subtitle: Text(meta),
      trailing: Text(
        '${rule.direction == PlanBudgetDirection.inflow ? '+' : '-'}¥ ${Money(rule.amountCents)}',
        style: theme.textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.w600,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      onTap: stopped ? null : () => _editRule(rule),
    );
  }

  Widget _nodeTile(PlanBudgetNode node, int depth) {
    final theme = Theme.of(context);
    final policy = widget.session.planSemantics.of(node.id);
    final envelope = _envelopeOf(node);
    final occupied = envelope?.advanceOccupiedCents ?? 0;
    final body = Padding(
      padding: EdgeInsets.only(left: 16 + depth * 18, right: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(node.title, style: theme.textTheme.bodyLarge),
                      const SizedBox(height: 2),
                      Text(
                        [
                          _planPeriodText(node),
                          if (policy?.usage == PlanUsage.goal) '目标',
                          if (policy?.usage == PlanUsage.budget) '预算',
                        ].join(' · '),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Text(
                  '${node.direction == PlanBudgetDirection.inflow ? '+' : '-'}¥ ${Money(node.amountCents)}',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          if (envelope != null && node.direction == PlanBudgetDirection.outflow)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  BudgetPaceBar(envelope: envelope),
                  const SizedBox(height: 6),
                  Text(
                    _budgetLine(envelope),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  if (occupied > 0) ...[
                    const SizedBox(height: 2),
                    Text(
                      '垫付占用 ¥ ${Money(occupied)}（不改变已用；到账 / 核销后释放）',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
    return InkWell(
      key: ValueKey('rule-node-${node.id}'),
      onTap: () => _openNode(node),
      child: body,
    );
  }

  BudgetEnvelope? _envelopeOf(PlanBudgetNode node) {
    for (final envelope in widget.session.budgetNow.envelopes) {
      if (envelope.planId == node.id) return envelope;
    }
    return null;
  }

  String _budgetLine(BudgetEnvelope envelope) {
    final original = envelope.effectiveAllocatedCents;
    final occupied = envelope.advanceOccupiedCents;
    final actual = envelope.actualBudgetCents;
    if (occupied > 0) {
      return '原预算 ¥ ${Money(original)} − 垫付 ¥ ${Money(occupied)} '
          '= 实际预算 ¥ ${Money(actual)} · 已用 ¥ ${Money(envelope.actualCents)}';
    }
    return '已用 ¥ ${Money(envelope.actualCents)} / '
        '预算 ¥ ${Money(actual)}';
  }

  Widget _rulesCard(List<_NodeSegment> segments, List<PlanRecurrenceRule> rules) {
    final children = <Widget>[];
    for (final rule in rules) {
      if (children.isNotEmpty) children.add(_divider());
      children.add(_ruleTile(rule));
    }
    for (final segment in segments) {
      for (final (index, (node, depth)) in segment.rows.indexed) {
        if (children.isNotEmpty && (index == 0 || depth == 0)) {
          children.add(_divider());
        }
        children.add(_nodeTile(node, depth));
      }
    }
    if (children.isEmpty) return const SizedBox.shrink();
    return LedgerGlassCard(child: Column(children: children));
  }

  Widget _divider() {
    final theme = Theme.of(context);
    return Divider(
      height: 1,
      indent: 18,
      endIndent: 14,
      color: theme.colorScheme.outlineVariant.withValues(alpha: 0.4),
    );
  }

  Widget _emptyCard(String message) {
    final theme = Theme.of(context);
    return LedgerGlassCard(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Text(
          message,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }

  Widget _incomeBody() {
    final theme = Theme.of(context);
    final occurrenceIds = _occurrenceNodeIds;
    final rules = _rules(
      (rule) =>
          rule.direction == PlanBudgetDirection.inflow &&
          !_isDueRule(rule) &&
          !rule.defaults.savingPlan,
    );
    final segments = _segments(
      direction: PlanBudgetDirection.inflow,
      excluded: occurrenceIds,
      accepts: (policy) => !_isSavingPolicy(policy),
    );
    return ListView(
      key: const ValueKey('income-rules-list'),
      padding: EdgeInsets.fromLTRB(
        context.ledgerSpacing.pagePadding,
        12 + widget.contentTopInset,
        context.ledgerSpacing.pagePadding,
        widget.bottomInset,
      ),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '周期工资、奖金等固定收入与其他预计到账；报销与待回笼走债务往来。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
        _sectionTitle(
          '周期收入规则',
          actions: [
            TextButton.icon(
              key: const ValueKey('income-add-recurring'),
              onPressed: _createIncomeRecurring,
              icon: const Icon(Icons.add, size: 18),
              label: const Text('新建'),
            ),
          ],
        ),
        if (rules.isEmpty)
          _emptyCard('还没有周期收入规则。工资、奖金、租金这类重复收入从这里新建。')
        else
          _rulesCard(const [], rules),
        _sectionTitle(
          '一次性收入与收入目标',
          actions: [
            TextButton.icon(
              key: const ValueKey('income-add-plan'),
              onPressed: _createIncomePlan,
              icon: const Icon(Icons.add, size: 18),
              label: const Text('新建'),
            ),
          ],
        ),
        if (segments.isEmpty)
          _emptyCard('还没有收入计划。年终奖、退税这类预计到账或收入目标从这里新建。')
        else
          _rulesCard(segments, const []),
      ],
    );
  }

  Widget _allocationBody() {
    final theme = Theme.of(context);
    final occurrenceIds = _occurrenceNodeIds;
    final savingRules = _rules(
      (rule) =>
          rule.direction == PlanBudgetDirection.inflow &&
          !_isDueRule(rule) &&
          rule.defaults.savingPlan,
    );
    final savingSegments = _segments(
      direction: PlanBudgetDirection.inflow,
      excluded: occurrenceIds,
      accepts: _isSavingPolicy,
    );
    final expenseSegments = _segments(
      direction: PlanBudgetDirection.outflow,
      excluded: occurrenceIds,
      accepts: (policy) => true,
    );
    final expenseRules = _rules(
      (rule) =>
          rule.direction == PlanBudgetDirection.outflow && !_isDueRule(rule),
    );
    return ListView(
      key: const ValueKey('allocation-rules-list'),
      padding: EdgeInsets.fromLTRB(
        context.ledgerSpacing.pagePadding,
        12 + widget.contentTopInset,
        context.ledgerSpacing.pagePadding,
        widget.bottomInset,
      ),
      children: [
        Text(
          '攒钱计划、支出预算、支出目标与周期支出；垫付占用的预算按「原预算 − 垫付 = 实际预算」显示。',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        _sectionTitle(
          '攒钱计划',
          actions: [
            TextButton.icon(
              key: const ValueKey('allocation-add-saving'),
              onPressed: _createSavingPlan,
              icon: const Icon(Icons.add, size: 18),
              label: const Text('新建'),
            ),
          ],
        ),
        if (savingRules.isEmpty && savingSegments.isEmpty)
          _emptyCard('还没有攒钱计划。有目标攒钱、按月存或为某笔支出提前留存从这里新建。')
        else
          _rulesCard(savingSegments, savingRules),
        _sectionTitle(
          '支出预算与支出计划',
          actions: [
            TextButton.icon(
              key: const ValueKey('allocation-add-expense'),
              onPressed: _createExpensePlan,
              icon: const Icon(Icons.add, size: 18),
              label: const Text('新建'),
            ),
          ],
        ),
        if (expenseSegments.isEmpty)
          _emptyCard('还没有支出预算或支出计划。生活费预算、旅游经费、大额支出目标从这里新建。')
        else
          _rulesCard(expenseSegments, const []),
        _sectionTitle(
          '周期支出规则',
          actions: [
            TextButton.icon(
              key: const ValueKey('allocation-add-recurring'),
              onPressed: _createExpenseRecurring,
              icon: const Icon(Icons.add, size: 18),
              label: const Text('新建'),
            ),
          ],
        ),
        if (expenseRules.isEmpty)
          _emptyCard('还没有周期支出规则。房租、订阅、保费这类重复支出从这里新建。')
        else
          _rulesCard(const [], expenseRules),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return switch (widget.category) {
      PlanRuleCategory.income => _incomeBody(),
      PlanRuleCategory.allocation => _allocationBody(),
    };
  }
}

/// 独立打开的收入页；托盘里直接嵌 [PlanRulesView]。
final class IncomeRulesPage extends StatelessWidget {
  const IncomeRulesPage({
    super.key,
    required this.session,
    this.prefs,
    this.onChanged,
  });

  final LedgerSession session;
  final UiPrefsUseCase? prefs;
  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context) {
    return LedgerPageShell(
      title: '收入',
      toolbar: PageToolbar(
        id: 'page-toolbar-income',
        pinned: const [],
        menuActions: pageMoreMenuItems(
          page: TrayPage.income,
          prefs: prefs,
          onChanged: onChanged,
        ),
      ),
      body: (context, contentTopInset) => PlanRulesView(
        session: session,
        category: PlanRuleCategory.income,
        contentTopInset: contentTopInset,
        bottomInset: LedgerPageShell.bottomInsetOf(context),
        onChanged: onChanged,
      ),
    );
  }
}

/// 独立打开的分配页；托盘里直接嵌 [PlanRulesView]。
final class AllocationRulesPage extends StatelessWidget {
  const AllocationRulesPage({
    super.key,
    required this.session,
    this.prefs,
    this.onChanged,
  });

  final LedgerSession session;
  final UiPrefsUseCase? prefs;
  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context) {
    return LedgerPageShell(
      title: '分配',
      toolbar: PageToolbar(
        id: 'page-toolbar-allocation',
        pinned: const [],
        menuActions: pageMoreMenuItems(
          page: TrayPage.allocation,
          prefs: prefs,
          onChanged: onChanged,
        ),
      ),
      body: (context, contentTopInset) => PlanRulesView(
        session: session,
        category: PlanRuleCategory.allocation,
        contentTopInset: contentTopInset,
        bottomInset: LedgerPageShell.bottomInsetOf(context),
        onChanged: onChanged,
      ),
    );
  }
}

final class _IncomePlanInput {
  const _IncomePlanInput({
    required this.title,
    required this.amountCents,
    required this.day,
    required this.daily,
    this.end,
    this.target = false,
  });

  final String title;
  final int amountCents;
  final DateTime day;
  final DateTime? end;
  final bool daily;
  final bool target;
}

class _IncomePlanDialog extends StatefulWidget {
  const _IncomePlanDialog({required this.today});

  final DateTime today;

  @override
  State<_IncomePlanDialog> createState() => _IncomePlanDialogState();
}

class _IncomePlanDialogState extends State<_IncomePlanDialog> {
  final _title = TextEditingController();
  final _amount = TextEditingController();
  late DateTime _start = DateTime(
    widget.today.year,
    widget.today.month,
    widget.today.day,
  );
  DateTime? _end;
  bool _target = false;

  @override
  void dispose() {
    _title.dispose();
    _amount.dispose();
    super.dispose();
  }

  String _date(DateTime at) =>
      '${at.year}-${at.month.toString().padLeft(2, '0')}-${at.day.toString().padLeft(2, '0')}';

  Future<void> _pickStart() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _start,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked != null) setState(() => _start = picked);
  }

  Future<void> _pickEnd() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _end ?? _start,
      firstDate: _start,
      lastDate: DateTime(2100),
    );
    if (picked != null) setState(() => _end = picked);
  }

  void _submit() {
    final title = _title.text.trim();
    final money = Money.tryParse(_amount.text);
    if (title.isEmpty || money == null || money.cents <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请填写名称和大于 0 的金额')),
      );
      return;
    }
    Navigator.of(context).pop(
      _IncomePlanInput(
        title: title,
        amountCents: money.cents,
        day: _start,
        end: _target ? _end : null,
        daily: !_target,
        target: _target,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('新建收入计划'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, label: Text('一次性收入')),
                ButtonSegment(value: true, label: Text('收入目标')),
              ],
              selected: {_target},
              onSelectionChanged: (values) =>
                  setState(() => _target = values.first),
            ),
            TextField(
              key: const ValueKey('income-plan-title'),
              controller: _title,
              decoration: const InputDecoration(labelText: '名称'),
            ),
            TextField(
              key: const ValueKey('income-plan-amount'),
              controller: _amount,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: '金额（元）'),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(_target ? '开始日期' : '预计到账日期'),
              subtitle: Text(_date(_start)),
              onTap: _pickStart,
            ),
            if (_target)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('结束日期'),
                subtitle: Text(_end == null ? '不设结束日' : _date(_end!)),
                onTap: _pickEnd,
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        TextButton(
          key: const ValueKey('income-plan-save'),
          onPressed: _submit,
          child: const Text('保存'),
        ),
      ],
    );
  }
}