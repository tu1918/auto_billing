// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/ui_prefs.dart';
import '../../core/money.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_semantics.dart';
import '../../domain/model/tray_page.dart';
import '../../domain/rules/report.dart';
import '../theme/ledger_theme.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/ledger_list_tile.dart';
import '../widgets/ledger_page_shell.dart';
import '../widgets/page_more_menu.dart';
import '../widgets/page_toolbar.dart';
import '../widgets/tab_swipe_physics.dart';
import 'expense_plan_editor_page.dart';
import 'plan_editor_page.dart';
import 'plan_node_detail_page.dart';

String _planPeriodText(PlanBudgetNode node) {
  final start = node.period.start;
  final end = node.period.end;
  final startText = '${start.year}-${start.month.toString().padLeft(2, '0')}-${start.day.toString().padLeft(2, '0')}';
  if (end == null) return '$startText 起 · 长期';
  final endText = '${end.year}-${end.month.toString().padLeft(2, '0')}-${end.day.toString().padLeft(2, '0')}';
  return '$startText ~ $endText';
}

/// 计划管理：收入计划与支出计划分开两页签，节点就是计划预算树里的计划。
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

  /// 同一方向的节点按父子关系排成树；孤立节点（父节点不在这份列表里）
  /// 当作根节点显示，保证一个计划都不会漏掉。
  List<(PlanBudgetNode, int)> _orderedNodes(PlanBudgetDirection direction) {
    final nodes = [
      for (final node in widget.session.planBudgetView.nodes)
        if (node.direction == direction && !_isDueNode(node.id)) node,
    ];
    final children = <String, List<PlanBudgetNode>>{};
    final byId = {for (final node in nodes) node.id: node};
    for (final node in nodes) {
      final parent = node.parentId;
      if (parent != null && byId.containsKey(parent)) {
        children.putIfAbsent(parent, () => []).add(node);
      }
    }
    for (final list in children.values) {
      list.sort((a, b) {
        final byStart = a.period.start.compareTo(b.period.start);
        return byStart != 0 ? byStart : a.title.compareTo(b.title);
      });
    }
    final roots = [
      for (final node in nodes)
        if (node.parentId == null || !byId.containsKey(node.parentId)) node,
    ]..sort((a, b) {
      final byStart = a.period.start.compareTo(b.period.start);
      return byStart != 0 ? byStart : a.title.compareTo(b.title);
    });
    final result = <(PlanBudgetNode, int)>[];
    final seen = <String>{};
    void visit(PlanBudgetNode node, int depth) {
      if (!seen.add(node.id)) return;
      result.add((node, depth));
      for (final child in children[node.id] ?? const <PlanBudgetNode>[]) {
        visit(child, depth + 1);
      }
    }

    for (final root in roots) {
      visit(root, 0);
    }
    for (final node in nodes) {
      if (!seen.contains(node.id)) visit(node, 0);
    }
    return result;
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
    final created = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => direction == PlanBudgetDirection.inflow
            ? PlanEditorPage(
                session: widget.session,
                initialPeriod: _period,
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

  Widget _tabBody(PlanBudgetDirection direction) {
    final theme = Theme.of(context);
    final nodes = _orderedNodes(direction);
    final income = direction == PlanBudgetDirection.inflow;
    return ListView(
      padding: EdgeInsets.fromLTRB(
        context.ledgerSpacing.pagePadding,
        12,
        context.ledgerSpacing.pagePadding,
        widget.bottomInset,
      ),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                income ? '收入计划：预计到账的收入与攒钱目标。' : '支出计划：预算额度与支出目标。',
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
        if (nodes.isEmpty)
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
                for (final (index, item) in nodes.indexed) ...[
                  if (index > 0)
                    Divider(
                      height: 1,
                      indent: 18,
                      endIndent: 14,
                      color: theme.colorScheme.outlineVariant.withValues(
                        alpha: 0.4,
                      ),
                    ),
                  LedgerListTile(
                    key: ValueKey('plan-node-${item.$1.id}'),
                    contentPadding: EdgeInsets.only(
                      left: 16 + item.$2 * 18,
                      right: 8,
                    ),
                    title: Text(item.$1.title),
                    subtitle: Text(_planPeriodText(item.$1)),
                    trailing: Text(
                      '¥ ${Money(item.$1.amountCents)}',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    onTap: () => _openNode(item.$1),
                  ),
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
          page: TrayPage.plans,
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
