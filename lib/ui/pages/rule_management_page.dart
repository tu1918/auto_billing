// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/plan_recurrence.dart';
import '../../application/usecases/pool_recovery.dart';
import '../../application/usecases/ui_prefs.dart';
import '../../core/money.dart';
import '../../domain/model/budget_view.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_recurrence.dart';
import '../../domain/model/plan_semantics.dart';
import '../../domain/model/pool_deficit.dart';
import '../../domain/model/tray_page.dart';
import '../../domain/plan_recurrence_schedule.dart';
import '../../domain/rules/report.dart';
import '../planning/plan_editor_route.dart';
import '../planning/recurrence_labels.dart';
import '../theme/ledger_theme.dart';
import '../theme/page_themes.dart';
import '../widgets/progress_card.dart';
import '../widgets/ledger_empty_state.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/ledger_help_tip.dart';
import '../widgets/ledger_list_tile.dart';
import '../widgets/ledger_section_header.dart';
import '../widgets/ledger_page_shell.dart';
import '../widgets/page_more_menu.dart';
import '../widgets/page_toolbar.dart';
import '../widgets/ledger_form_dialog.dart';
import '../adapters/budget_entry_plan_adapter.dart';
import '../widgets/budget_entry_dialog.dart';
import '../widgets/plan_create_tray.dart';
import '../widgets/saving_plan_create_tray.dart';
import 'income_plan_create_page.dart';
import 'expense_plan_editor_page.dart';
import 'plan_editor_page.dart';
import 'plan_node_detail_page.dart';
import 'recurring_event_editor_page.dart';
import 'recurring_rule_detail_page.dart';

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

  @override
  void initState() {
    super.initState();
    if (widget.category == PlanRuleCategory.allocation) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _maybePromptPoolDeficit(),
      );
    }
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _ensureCurrentBudgets(),
    );
  }

  /// 跨月后预算规则当期期次还没物化：进来先补齐，否则「支出预算」列表是空的。
  Future<void> _ensureCurrentBudgets() async {
    try {
      final created = await PlanRecurrenceUseCase(
        session: widget.session,
      ).materializeBudgetOccurrencesThrough(widget.session.now);
      if (created > 0 && mounted) setState(() {});
    } catch (_) {
      // 物化失败不挡列表，下次进入再试。
    }
  }

  /// 上一个结账周期超额消耗资金池时提示一次：补回（一次性 / 分期）或暂不补回。
  Future<void> _maybePromptPoolDeficit() async {
    if (!mounted) return;
    final usecase = PoolRecoveryUseCase(session: widget.session);
    final pending = usecase.pending();
    if (pending == null) return;
    final mode = await showLedgerDialog<PoolDeficitMode>(
      context: context,
      builder: (dialogContext) => LedgerFormDialog(
        title: const Text('上期超额消耗了资金池'),
        confirmLabel: '下期一次性补回',
        confirmKey: const ValueKey('pool-deficit-one-off'),
        onConfirm: () =>
            Navigator.of(dialogContext).pop(PoolDeficitMode.oneOff),
        contentWidth: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '¥ ${Money(pending.deficitCents)} · '
              '${pending.periodStart.year}-${pending.periodStart.month.toString().padLeft(2, '0')}'
              '\n流入 ¥ ${Money(pending.inflowCents)}，流出 ¥ ${Money(pending.outflowCents)}，'
              '差额需要从后面的收入补回。',
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: [
                TextButton(
                  key: const ValueKey('pool-deficit-installment'),
                  onPressed: () =>
                      Navigator.of(dialogContext)
                          .pop(PoolDeficitMode.installment),
                  child: const Text('分 3 期慢慢补回'),
                ),
                TextButton(
                  key: const ValueKey('pool-deficit-dismiss'),
                  onPressed: () =>
                      Navigator.of(dialogContext)
                          .pop(PoolDeficitMode.dismissed),
                  child: const Text('暂不补回'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    if (mode == null || !mounted) return;
    try {
      await usecase.arrange(assessment: pending, mode: mode);
      if (!mounted) return;
      await _afterChange();
      if (mode != PoolDeficitMode.dismissed) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('已生成资金池补回目标')));
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('保存失败：$error')));
    }
  }

  Future<void> _afterChange() async {
    if (!mounted) return;
    setState(() {});
    widget.onChanged?.call();
  }

  Future<void> _pushEditor(Widget page) async {
    await Navigator.of(context).push<bool>(MaterialPageRoute<bool>(builder: (_) => page));
    if (!mounted) return;
    // 详情页里的操作（编辑、停止、封存、重新启用等）可能不带着结果回退，
    // 返回列表后一律刷新一次。
    await _afterChange();
  }

  /// 点周期规则行先看详情：进行中、未完成、下一次与起止时间；编辑在「更多操作」里。
  Future<void> _openRuleDetail(PlanRecurrenceRule rule) async {
    await _pushEditor(
      RecurringRuleDetailPage(
        session: widget.session,
        ruleId: rule.id,
        onChanged: widget.onChanged,
      ),
    );
  }

  /// 点计划卡片是查看详情。
  Future<void> _openNode(PlanBudgetNode node) async {
    await _pushEditor(
      PlanNodeDetailPage(
        session: widget.session,
        nodeId: node.id,
        onChanged: widget.onChanged,
      ),
    );
  }

  /// 一次性收入 / 收入目标：先在托盘选类型，再进对应类型的独立创建页。
  Future<void> _createIncomePlan() async {
    final kind = await showPlanCreateTray<IncomePlanCreateKind>(
      context,
      title: '新建收入计划',
      types: const [
        PlanCreateType(
          key: ValueKey('income-plan-create-oneOff'),
          icon: Icons.payments_outlined,
          title: '一次性收入',
          subtitle: '名称、金额与预计到账日期',
          value: IncomePlanCreateKind.oneOff,
        ),
        PlanCreateType(
          key: ValueKey('income-plan-create-goal'),
          icon: Icons.flag_outlined,
          title: '收入目标',
          subtitle: '名称、目标金额与起止期间',
          value: IncomePlanCreateKind.goal,
        ),
      ],
    );
    if (kind == null || !mounted) return;
    await _pushEditor(switch (kind) {
      IncomePlanCreateKind.oneOff => IncomeOneOffCreatePage(
        session: widget.session,
        initialPeriod: _period,
        onChanged: widget.onChanged,
      ),
      IncomePlanCreateKind.goal => IncomeGoalCreatePage(
        session: widget.session,
        initialPeriod: _period,
        onChanged: widget.onChanged,
      ),
    });
  }

  Future<void> _createRecurring(PlanBudgetDirection direction) async {
    await _pushEditor(
      RecurringEventEditorPage(
        session: widget.session,
        initialPeriod: _period,
        initialDirection: direction,
        directionLocked: true,
        onChanged: widget.onChanged,
      ),
    );
  }

  Future<void> _createIncomeRecurring() =>
      _createRecurring(PlanBudgetDirection.inflow);

  Future<void> _createExpenseRecurring() =>
      _createRecurring(PlanBudgetDirection.outflow);

  /// 支出预算 / 支出目标：先在托盘选类型。
  ///
  /// 支出预算是周期生成的预算规则（和预算页「添加预算」同一条链路），期次由
  /// 规则生成，不是一次性计划实例；支出目标仍进支出计划编辑器。
  Future<void> _createExpensePlan() async {
    final mode = await showPlanCreateTray<ExpensePlanMode>(
      context,
      title: '新建支出预算',
      types: const [
        PlanCreateType(
          key: ValueKey('expense-plan-create-budget'),
          icon: Icons.pie_chart_outline,
          title: '支出预算',
          subtitle: '周期生成的预算规则：周期、额度、类目与今日可用',
          value: ExpensePlanMode.budget,
        ),
        PlanCreateType(
          key: ValueKey('expense-plan-create-goal'),
          icon: Icons.savings_outlined,
          title: '支出目标',
          subtitle: '目标金额、截止日与提前留存；可挂明细',
          value: ExpensePlanMode.goal,
        ),
      ],
    );
    if (mode == null || !mounted) return;
    if (mode == ExpensePlanMode.budget) {
      final input = await showBudgetEntryDialog(
        context,
        view: widget.session.view,
      );
      if (input == null || !mounted) return;
      try {
        await createUnifiedBudgetFromEntry(
          session: widget.session,
          input: input,
        );
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(SnackBar(content: Text('保存失败：$error')));
        }
      }
      await _afterChange();
      return;
    }
    await _pushEditor(
      ExpensePlanEditorPage(
        session: widget.session,
        initialPeriod: _period,
        initialMode: mode,
        onChanged: widget.onChanged,
      ),
    );
  }

  Future<void> _createSavingPlan() async {
    final mode = await showSavingPlanCreateFlow(context);
    if (mode == null || !mounted) return;
    await _pushEditor(
      PlanEditorPage(
        session: widget.session,
        initialPeriod: _period,
        createMode: mode,
        onChanged: widget.onChanged,
      ),
    );
  }

  /// 周期规则物化出来的期次节点（连同子树）不按普通节点重复列出。
  ///
  /// 预算规则的「当期」期次例外：它就是当期预算卡，留在「支出预算」列表里；
  /// 预算规则的其它期次（过去 / 下一期）以及非预算规则的期次照常隐藏。
  Set<String> get _occurrenceNodeIds {
    final view = widget.session.planBudgetView;
    final ids = <String>{};
    void visit(PlanBudgetNode node) {
      if (!ids.add(node.id)) return;
      for (final child in view.childrenOf(node.id)) {
        visit(child);
      }
    }

    final currentBudgetNodeIds = {
      for (final envelope in widget.session.budgetNow.envelopes) envelope.planId,
    };
    for (final rule in widget.session.planRecurrences.current.values) {
      final isBudgetRule = rule.defaults.usage == PlanUsage.budget;
      for (final occurrence in widget.session.planRecurrences.occurrencesOf(
        rule.id,
      )) {
        if (isBudgetRule && currentBudgetNodeIds.contains(occurrence.nodeId)) {
          continue;
        }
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
        final children = [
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
    final current = widget.session.planRecurrences.visibleRules;
    final rules = [
      for (final rule in current)
        if (accepts(rule)) rule,
    ]..sort(_byRuleAnchorThenTitle);
    return rules;
  }

  Widget _sectionTitle(String text, {List<Widget> actions = const []}) =>
      LedgerSectionHeader(text, actions: actions);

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
      contentPadding: const EdgeInsets.only(left: 16, right: 4),
      title: Text(rule.title),
      subtitle: Text(meta),
      trailing: Text(
        '${rule.direction == PlanBudgetDirection.inflow ? '+' : '-'}¥ ${Money(rule.amountCents)}',
        style: theme.textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.w600,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      // 列表只做预览；整行点进详情，编辑 / 停止 / 删除在详情页右上「更多操作」。
      onTap: () => _openRuleDetail(rule),
    );
  }

  Widget _nodeTile(PlanBudgetNode node, int depth) {
    final theme = Theme.of(context);
    final policy = widget.session.planSemantics.of(node.id);
    final envelope = _envelopeOf(node);
    final occupied = envelope?.advanceOccupiedCents ?? 0;
    final closed = widget.session
        .planBudgetLifecycleOn(widget.session.now)
        .closedNodeIds
        .contains(node.id);
    final content = Padding(
      padding: const EdgeInsets.only(left: 16, right: 4),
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
                          if (closed) '已封存',
                        ].join(' · '),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Text(
                  // 没有目标金额的攒钱计划不显示目标额，改显示已攒。
                  node.direction == PlanBudgetDirection.inflow &&
                          policy?.usage == PlanUsage.goal &&
                          policy?.savingPlan == true &&
                          policy?.goalTargetCents == null
                      ? '已攒 ¥ ${Money(widget.session.planSavingLedger.savedCentsOf(node.id))}'
                      : '${node.direction == PlanBudgetDirection.inflow ? '+' : '-'}¥ ${Money(node.amountCents)}',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          // 垫付占用的口径说明只在这种情况出现；平时预算数字与别的计划一样
          // 收在进度条右侧，不再单独占一行。
          if (envelope != null &&
              node.direction == PlanBudgetDirection.outflow &&
              occupied > 0)
            Padding(
              padding: const EdgeInsets.only(right: 12, bottom: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    _budgetLine(envelope),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Text(
                        '垫付占用 ¥ ${Money(occupied)}',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const LedgerHelpTip(
                        message: '垫付占用不改变已用；到账 / 核销后释放。',
                        iconSize: 14,
                      ),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
    );
    // 进度挂在节点这一行下面：父计划和每个子计划各画各的，按层级缩进。
    final progress = _progressOf(node);
    final Widget presented = progress == null
        ? content
        : ledgerCardProgressLayoutOf(context)
              .present(context, progress, content);
    final body = Padding(
      padding: EdgeInsets.only(left: depth * 18),
      child: presented,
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

  /// 垫付占用时的口径：原预算 − 垫付 = 实际预算。
  String _budgetLine(BudgetEnvelope envelope) =>
      '原预算 ¥ ${Money(envelope.effectiveAllocatedCents)} − '
      '垫付 ¥ ${Money(envelope.advanceOccupiedCents)} '
      '= 实际预算 ¥ ${Money(envelope.actualBudgetCents)} '
      '· 已用 ¥ ${Money(envelope.actualCents)}';

  /// 周期规则：仍是同一张卡里的若干行。
  Widget _rulesCard(List<PlanRecurrenceRule> rules) {
    final children = <Widget>[];
    for (final rule in rules) {
      if (children.isNotEmpty) children.add(_divider());
      children.add(_ruleTile(rule));
    }
    if (children.isEmpty) return const SizedBox.shrink();
    return LedgerGlassCard(child: Column(children: children));
  }

  /// 每个计划一张独立卡片；卡片之间留 itemGap。
  Widget _planCards(List<_NodeSegment> segments) {
    final gap = context.ledgerSpacing.itemGap;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, segment) in segments.indexed) ...[
          if (index > 0) SizedBox(height: gap),
          _planCard(segment),
        ],
      ],
    );
  }

  /// 一个计划（根节点连同子节点）一张卡：进度挂在各自的节点行下面，
  /// 父计划和子计划各显示自己的进度，不再合并成卡片底部的一条。
  Widget _planCard(_NodeSegment segment) {
    final root = segment.root;
    final rows = <Widget>[];
    for (final (index, (node, depth)) in segment.rows.indexed) {
      if (index > 0) rows.add(_divider());
      rows.add(_nodeTile(node, depth));
    }
    return LedgerGlassCard(
      key: ValueKey('plan-card:${root.id}'),
      child: Column(children: rows),
    );
  }

  /// 规则与计划混排的一节：规则一张卡，每个计划各自一张卡。
  Widget _plansSection(
    List<_NodeSegment> segments,
    List<PlanRecurrenceRule> rules,
  ) {
    if (rules.isEmpty && segments.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (rules.isNotEmpty) _rulesCard(rules),
        if (rules.isNotEmpty && segments.isNotEmpty)
          SizedBox(height: context.ledgerSpacing.itemGap),
        if (segments.isNotEmpty) _planCards(segments),
      ],
    );
  }

  /// 每个节点自己的进度，父子各算各的。进度条与右侧数字的样式统一：
  /// - 支出预算沿用节奏分段条，数字是「已用 / 实际预算」；
  /// - 攒钱计划 / 支出目标按已攒或已留对目标；
  /// - 收入目标按已收对目标；
  /// - 子计划与明细按自己的已结算对应付额。
  LedgerCardProgress? _progressOf(PlanBudgetNode node) {
    final policy = widget.session.planSemantics.of(node.id);
    if (policy == null) return null;
    final inflow = node.direction == PlanBudgetDirection.inflow;
    final envelope = _envelopeOf(node);
    if (envelope != null && !inflow) {
      return BudgetCardProgress(
        envelope,
        label:
            '¥ ${Money(envelope.actualCents)} / '
            '¥ ${Money(envelope.actualBudgetCents)}',
      );
    }
    if (isSavingPlanPolicy(policy)) {
      // 目标型按「已攒 / 已留 对目标」给比例进度；没有目标就不画进度。
      final funding = widget.session.planView.summaryById(node.id)?.funding;
      final target = funding?.needCents ?? node.amountCents;
      final saved = funding?.savedCents ?? policy.initialSavedCents;
      if (target <= 0) return null;
      return RatioCardProgress(
        ratio: saved / target,
        label: '¥ ${Money(saved)} / ¥ ${Money(target)}',
      );
    }
    if (inflow && policy.usage == PlanUsage.budget) {
      // 收入目标：按「已收 / 目标」给比例进度。
      final target = envelope?.allocatedCents ?? node.amountCents;
      final received =
          envelope?.actualCents ??
          widget.session.projectionQueries.effectiveReceivedCentsOf(node.id);
      if (target <= 0) return null;
      return RatioCardProgress(
        ratio: received / target,
        label: '¥ ${Money(received)} / ¥ ${Money(target)}',
      );
    }
    // 子计划与明细：只按节点自己的结算算进度，父计划不替子计划汇总，
    // 子计划也不把父计划的额度算进来。
    final received = widget.session.projectionQueries.effectiveReceivedCentsOf(
      node.id,
    );
    final paid = widget.session.projectionQueries.effectivePaidCentsOf(node.id);
    final net = received - paid;
    final amount = inflow
        ? node.amountCents - (net < 0 ? net : 0)
        : node.amountCents + received;
    final settled = inflow ? (net > 0 ? net : 0) : paid;
    if (amount <= 0) return null;
    return RatioCardProgress(
      ratio: settled / amount,
      label: '¥ ${Money(settled)} / ¥ ${Money(amount)}',
    );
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

  Widget _emptyCard(String message) => LedgerEmptyHint(message);

  Widget _incomeBody() {
    final occurrenceIds = _occurrenceNodeIds;
    final rules = _rules(
      (rule) =>
          rule.direction == PlanBudgetDirection.inflow &&
          !_isDueRule(rule) &&
          !rule.defaults.savingPlan &&
          rule.defaults.usage != PlanUsage.budget,
    );
    final segments = _segments(
      direction: PlanBudgetDirection.inflow,
      excluded: occurrenceIds,
      accepts: (policy) => !isSavingPlanPolicy(policy),
    );
    return ListView(
      key: const ValueKey('income-rules-list'),
      padding: EdgeInsets.fromLTRB(
        context.ledgerSpacing.pagePadding,
        4 + widget.contentTopInset,
        context.ledgerSpacing.pagePadding,
        widget.bottomInset,
      ),
      children: [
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
          _emptyCard('工资、奖金、租金这类重复收入在这里按月记。')
        else
          _rulesCard(rules),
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
          _emptyCard('年终奖、退税这类预计到账或收入目标在这里记。')
        else
          _planCards(segments),
      ],
    );
  }

  Widget _allocationBody() {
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
      accepts: isSavingPlanPolicy,
    );
    final expenseSegments = _segments(
      direction: PlanBudgetDirection.outflow,
      excluded: occurrenceIds,
      accepts: (policy) => true,
    );
    final expenseRules = _rules(
      (rule) =>
          rule.direction == PlanBudgetDirection.outflow &&
          !_isDueRule(rule) &&
          rule.defaults.usage != PlanUsage.budget,
    );
    return ListView(
      key: const ValueKey('allocation-rules-list'),
      padding: EdgeInsets.fromLTRB(
        context.ledgerSpacing.pagePadding,
        4 + widget.contentTopInset,
        context.ledgerSpacing.pagePadding,
        widget.bottomInset,
      ),
      children: [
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
          _emptyCard('有目标攒钱、按月存或为某笔支出提前留存都在这里。')
        else
          _plansSection(savingSegments, savingRules),
        _sectionTitle(
          '支出预算',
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
          _emptyCard('生活费预算、旅游经费、大额支出目标都在这里。')
        else
          _planCards(expenseSegments),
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
          _emptyCard('房租、订阅、保费这类重复支出在这里按月记。')
        else
          _rulesCard(expenseRules),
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
