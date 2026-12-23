// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/ui_prefs.dart';
import '../../core/money.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_recurrence.dart';
import '../../domain/model/plan_semantics.dart';
import '../../domain/model/tray_page.dart';
import '../../domain/plan_recurrence_schedule.dart';
import '../../domain/rules/report.dart';
import '../planning/recurrence_labels.dart';
import '../theme/ledger_theme.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/ledger_list_tile.dart';
import '../widgets/ledger_page_shell.dart';
import '../widgets/page_more_menu.dart';
import '../widgets/page_toolbar.dart';
import '../widgets/saving_plan_create_tray.dart';
import '../widgets/tab_swipe_physics.dart';
import 'expense_plan_editor_page.dart';
import '../adapters/plan_editor_plan_adapter.dart';
import 'plan_editor_page.dart';
import 'plan_node_detail_page.dart';
import 'recurring_event_editor_page.dart';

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

/// 一个周期计划：规则一行，下面挂着它已经物化出来的各期节点。
final class _RecurrenceGroup {
  const _RecurrenceGroup({
    required this.rule,
    required this.roots,
    required this.nodeIds,
  });

  final PlanRecurrenceRule rule;

  /// 已物化的期次节点，按期间起点排序。
  final List<PlanBudgetNode> roots;

  /// 期次节点连同挂在期次下面的子节点 / 明细。
  final Set<String> nodeIds;
}

/// 列表里的一条顶层项目：一个独立计划（含子节点）或一个周期计划。
final class _PlanListEntry {
  const _PlanListEntry({
    required this.start,
    required this.title,
    required this.tile,
  });

  final DateTime start;
  final String title;
  final Widget tile;
}

/// 计划管理：收入计划与支出计划分开两页签。周期计划按规则收成一行，
/// 默认收起，点开才列出已物化的各期，避免同名期次把列表刷成一长串。
final class PlanManagementView extends StatefulWidget {
  const PlanManagementView({
    super.key,
    required this.session,
    this.contentTopInset = 0,
    this.bottomInset = 96,
    this.onChanged,
  });

  final LedgerSession session;
  final double contentTopInset;

  /// 列表末尾留白：托盘页取 96（底部托盘 + 呼吸位），独立页取安全区 + 32。
  final double bottomInset;
  final VoidCallback? onChanged;

  @override
  State<PlanManagementView> createState() => _PlanManagementViewState();
}

class _PlanManagementViewState extends State<PlanManagementView>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this);

  /// 展开着的周期计划（ruleId）；默认全部收起。
  final Set<String> _expandedRules = {};

  ReportPeriod get _period =>
      ReportPeriod.covering(widget.session.now, ReportPeriodUnit.month);

  @override
  void initState() {
    super.initState();
    _tabs.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  /// 待收待还的排期属于往来对象，不混进收入 / 支出计划。
  bool _isDueNode(String nodeId) =>
      widget.session.planSemantics.of(nodeId)?.usage == PlanUsage.due;

  /// 节点连同它下面的整棵子树。
  Set<String> _subtreeIds(PlanBudgetNode root) {
    final view = widget.session.planBudgetView;
    final ids = <String>{};
    void visit(PlanBudgetNode node) {
      if (!ids.add(node.id)) return;
      for (final child in view.childrenOf(node.id)) {
        visit(child);
      }
    }

    visit(root);
    return ids;
  }

  /// 按父子关系排出一棵子树；[allowedIds] 之外的节点不参与。
  List<(PlanBudgetNode, int)> _subtreeRows(
    PlanBudgetNode root,
    Set<String> allowedIds,
  ) {
    final view = widget.session.planBudgetView;
    final result = <(PlanBudgetNode, int)>[];
    final seen = <String>{};
    void visit(PlanBudgetNode node, int depth) {
      if (!allowedIds.contains(node.id) || !seen.add(node.id)) return;
      result.add((node, depth));
      final children = [
        for (final child in view.childrenOf(node.id))
          if (allowedIds.contains(child.id)) child,
      ]..sort(_byStartThenTitle);
      for (final child in children) {
        visit(child, depth + 1);
      }
    }

    visit(root, 0);
    return result;
  }

  /// 同一方向的节点按父子关系排成树；孤立节点（父节点不在这份列表里）
  /// 当作根节点显示，保证一个计划都不会漏掉。
  List<(PlanBudgetNode, int)> _orderedNodes(
    PlanBudgetDirection direction,
    Set<String> excludedIds,
  ) {
    final nodes = [
      for (final node in widget.session.planBudgetView.nodes)
        if (node.direction == direction &&
            !excludedIds.contains(node.id) &&
            !_isDueNode(node.id))
          node,
    ];
    final allowedIds = {for (final node in nodes) node.id};
    final roots = [
      for (final node in nodes)
        if (node.parentId == null || !allowedIds.contains(node.parentId)) node,
    ]..sort(_byStartThenTitle);
    final result = <(PlanBudgetNode, int)>[];
    final seen = <String>{};
    for (final root in roots) {
      for (final (node, depth) in _subtreeRows(root, allowedIds)) {
        if (seen.add(node.id)) result.add((node, depth));
      }
    }
    // 成环等异常情况兜底：还没排进去的节点提到根层。
    for (final node in nodes) {
      if (seen.contains(node.id)) continue;
      for (final (child, depth) in _subtreeRows(node, allowedIds)) {
        if (seen.add(child.id)) result.add((child, depth));
      }
    }
    return result;
  }

  /// 已删除周期规则物化出来的期次节点：不再作为独立节点出现在计划列表里。
  Set<String> _deletedRuleNodeIds() {
    final recurrence = widget.session.planRecurrences;
    final view = widget.session.planBudgetView;
    final ids = <String>{};
    for (final ruleId in recurrence.deletedIds) {
      for (final occurrence in recurrence.occurrencesOf(ruleId)) {
        final node = view.byId(occurrence.nodeId);
        if (node != null) ids.addAll(_subtreeIds(node));
      }
    }
    return ids;
  }

  /// 该方向的周期计划：一条规则一行，带上它已物化的各期。
  List<_RecurrenceGroup> _recurrenceGroups(PlanBudgetDirection direction) {
    final recurrence = widget.session.planRecurrences;
    final view = widget.session.planBudgetView;
    final groups = <_RecurrenceGroup>[];
    for (final rule in recurrence.visibleRules) {
      if (rule.direction != direction) continue;
      // 对象排期（周期 / 分期）的期次都是待收待还，只在对象页出现。
      if (rule.defaults.usage == PlanUsage.due) continue;
      final roots = <PlanBudgetNode>[];
      final nodeIds = <String>{};
      for (final occurrence in recurrence.occurrencesOf(rule.id)) {
        final node = view.byId(occurrence.nodeId);
        if (node == null || _isDueNode(node.id)) continue;
        roots.add(node);
        nodeIds.addAll(_subtreeIds(node));
      }
      if (roots.isEmpty) continue;
      roots.sort(_byStartThenTitle);
      groups.add(_RecurrenceGroup(rule: rule, roots: roots, nodeIds: nodeIds));
    }
    groups.sort((a, b) {
      final byStart = a.rule.anchorDate.compareTo(b.rule.anchorDate);
      return byStart != 0 ? byStart : a.rule.title.compareTo(b.rule.title);
    });
    return groups;
  }

  Future<void> _editRule(PlanRecurrenceRule rule) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => RecurringEventEditorPage(
          session: widget.session,
          initialPeriod: _period,
          ruleId: rule.id,
          onChanged: widget.onChanged,
        ),
      ),
    );
    if (!mounted) return;
    if (changed == true) setState(() {});
    widget.onChanged?.call();
  }

  Future<void> _openNode(PlanBudgetNode node) async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => PlanNodeDetailPage(
          session: widget.session,
          nodeId: node.id,
          onChanged: widget.onChanged,
        ),
      ),
    );
    if (!mounted) return;
    setState(() {});
    widget.onChanged?.call();
  }

  Future<void> _create(PlanBudgetDirection direction) async {
    SavingPlanCreateMode? savingMode;
    if (direction == PlanBudgetDirection.inflow) {
      savingMode = await showSavingPlanCreateFlow(context);
      if (savingMode == null || !mounted) return;
    }
    final created = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => direction == PlanBudgetDirection.inflow
            ? PlanEditorPage(
                session: widget.session,
                initialPeriod: _period,
                createMode: savingMode,
                onChanged: widget.onChanged,
              )
            : ExpensePlanEditorPage(
                session: widget.session,
                initialPeriod: _period,
                onChanged: widget.onChanged,
              ),
      ),
    );
    if (!mounted) return;
    if (created == true) setState(() {});
    widget.onChanged?.call();
  }

  /// 没有目标金额的攒钱计划不显示目标额，改显示已攒。
  String _amountLabel(PlanBudgetNode node) {
    final policy = widget.session.planSemantics.of(node.id);
    if (node.direction == PlanBudgetDirection.inflow &&
        policy?.usage == PlanUsage.goal &&
        policy?.savingPlan == true &&
        policy?.goalTargetCents == null) {
      return '已攒 ¥ ${Money(widget.session.planSavingLedger.savedCentsOf(node.id))}';
    }
    return '¥ ${Money(node.amountCents)}';
  }

  Widget _nodeTile(PlanBudgetNode node, int depth) {
    final theme = Theme.of(context);
    final closed = widget.session
        .planBudgetLifecycleOn(widget.session.now)
        .closedNodeIds
        .contains(node.id);
    return LedgerListTile(
      key: ValueKey('plan-node-${node.id}'),
      contentPadding: EdgeInsets.only(left: 16 + depth * 18, right: 8),
      title: Text(node.title),
      subtitle: Text(
        closed ? '${_planPeriodText(node)} · 已封存' : _planPeriodText(node),
      ),
      trailing: Text(
        _amountLabel(node),
        style: theme.textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.w600,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      onTap: () => _openNode(node),
    );
  }

  Widget _recurrenceTile(_RecurrenceGroup group) {
    final theme = Theme.of(context);
    final rule = group.rule;
    final expanded = _expandedRules.contains(rule.id);
    final stopped = widget.session.planRecurrences.stoppedOn.containsKey(
      rule.id,
    );
    // 规则本身的编辑只对收支活动规则开放；预算规则有自己的修订入口。
    // 已停止的规则同样可点开编辑（保存即重启）或删除，不再是死行。
    final editable = rule.defaults.usage == PlanUsage.detail;
    void toggle() => setState(() {
      if (!_expandedRules.remove(rule.id)) _expandedRules.add(rule.id);
    });
    // 期数只看规则本身：已物化的期次数量取决于查看范围与物化窗口，不能当总期数。
    final total = planRecurrenceTotalCount(rule);
    final meta = [
      recurrenceLabel(rule),
      if (stopped) '已停止',
      total == null ? '长期' : '共 $total 期',
    ].join(' · ');
    final childRows = [
      for (final root in group.roots) ..._subtreeRows(root, group.nodeIds),
    ];
    return Column(
      children: [
        LedgerListTile(
          key: ValueKey('plan-rule-${rule.id}'),
          contentPadding: const EdgeInsets.only(left: 16, right: 8),
          title: Text(rule.title),
          subtitle: Text(meta),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '¥ ${Money(rule.amountCents)}',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: 2),
              IconButton(
                key: ValueKey('plan-rule-toggle-${rule.id}'),
                tooltip: expanded ? '收起各期' : '展开各期',
                onPressed: toggle,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                style: IconButton.styleFrom(
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: Icon(
                  expanded ? Icons.expand_less : Icons.expand_more,
                  size: 20,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          // 点规则行是改规则（只影响未生成期次）；展开各期由右侧箭头负责。
          onTap: editable ? () => _editRule(rule) : toggle,
        ),
        if (expanded)
          for (final (node, depth) in childRows) ...[
            Divider(
              height: 1,
              indent: 34,
              endIndent: 14,
              color: theme.colorScheme.outlineVariant.withValues(alpha: 0.4),
            ),
            _nodeTile(node, depth + 1),
          ],
      ],
    );
  }

  Widget _tabBody(PlanBudgetDirection direction) {
    final theme = Theme.of(context);
    final income = direction == PlanBudgetDirection.inflow;
    final groups = _recurrenceGroups(direction);
    final groupedIds = {
      for (final group in groups) ...group.nodeIds,
      ..._deletedRuleNodeIds(),
    };
    final nodeRows = _orderedNodes(direction, groupedIds);
    final entries = <_PlanListEntry>[];
    for (final group in groups) {
      entries.add(
        _PlanListEntry(
          start: group.rule.anchorDate,
          title: group.rule.title,
          tile: _recurrenceTile(group),
        ),
      );
    }
    // 普通计划按根节点分段：一个根连同它的子节点 / 明细算一张卡片条目。
    final segments = <List<(PlanBudgetNode, int)>>[];
    for (final row in nodeRows) {
      if (row.$2 == 0 || segments.isEmpty) {
        segments.add([row]);
      } else {
        segments.last.add(row);
      }
    }
    for (final segment in segments) {
      final root = segment.first.$1;
      entries.add(
        _PlanListEntry(
          start: root.period.start,
          title: root.title,
          tile: Column(
            children: [
              for (final (index, (node, depth)) in segment.indexed) ...[
                if (index > 0)
                  Divider(
                    height: 1,
                    indent: 18,
                    endIndent: 14,
                    color: theme.colorScheme.outlineVariant.withValues(
                      alpha: 0.4,
                    ),
                  ),
                _nodeTile(node, depth),
              ],
            ],
          ),
        ),
      );
    }
    entries.sort((a, b) {
      final byStart = a.start.compareTo(b.start);
      return byStart != 0 ? byStart : a.title.compareTo(b.title);
    });
    return ListView(
      padding: EdgeInsets.fromLTRB(
        context.ledgerSpacing.pagePadding,
        4,
        context.ledgerSpacing.pagePadding,
        widget.bottomInset,
      ),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                income ? '预计到账的收入与攒钱目标' : '预算额度与支出目标',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            TextButton.icon(
              key: ValueKey('plan-add-${income ? 'income' : 'expense'}'),
              onPressed: () => _create(direction),
              icon: const Icon(Icons.add),
              label: Text(income ? '新建收入计划' : '新建支出计划'),
            ),
          ],
        ),
        const SizedBox(height: 4),
        if (entries.isEmpty)
          LedgerGlassCard(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                income ? '还没有收入计划。' : '还没有支出计划。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          )
        else
          LedgerGlassCard(
            child: Column(
              children: [
                for (final (index, entry) in entries.indexed) ...[
                  if (index > 0)
                    Divider(
                      height: 1,
                      indent: 18,
                      endIndent: 14,
                      color: theme.colorScheme.outlineVariant.withValues(
                        alpha: 0.4,
                      ),
                    ),
                  entry.tile,
                ],
              ],
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(padding: EdgeInsets.only(top: widget.contentTopInset)),
        TabBar(
          controller: _tabs,
          tabs: const [
            Tab(text: '收入计划'),
            Tab(text: '支出计划'),
          ],
        ),
        Expanded(
          child: TabBarView(
            controller: _tabs,
            physics: ledgerTabSwipePhysics,
            children: [
              _tabBody(PlanBudgetDirection.inflow),
              _tabBody(PlanBudgetDirection.outflow),
            ],
          ),
        ),
      ],
    );
  }
}

/// 独立打开的「计划管理」页面；托盘里直接嵌 [PlanManagementView]。
final class PlanManagementPage extends StatelessWidget {
  const PlanManagementPage({
    super.key,
    required this.session,
    this.onChanged,
    this.prefs,
  });

  final LedgerSession session;
  final VoidCallback? onChanged;
  final UiPrefsUseCase? prefs;

  @override
  Widget build(BuildContext context) {
    return LedgerPageShell(
      title: '计划管理',
      toolbar: PageToolbar(
        id: 'page-toolbar-plans',
        pinned: const [],
        menuActions: pageMoreMenuItems(
          page: TrayPage.income,
          prefs: prefs,
          onChanged: onChanged,
        ),
      ),
      body: (context, contentTopInset) => PlanManagementView(
        session: session,
        contentTopInset: contentTopInset,
        bottomInset: LedgerPageShell.bottomInsetOf(context),
        onChanged: onChanged,
      ),
    );
  }
}
