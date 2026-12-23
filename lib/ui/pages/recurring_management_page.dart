// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/ui_prefs.dart';
import '../../core/money.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/tray_page.dart';
import '../../domain/rules/report.dart';
import '../adapters/recurring_event_plan_adapter.dart';
import '../planning/recurrence_labels.dart';
import '../theme/ledger_theme.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/ledger_list_tile.dart';
import '../widgets/ledger_page_shell.dart';
import '../widgets/monthly_recurring_sheet.dart';
import '../widgets/page_more_menu.dart';
import '../widgets/page_toolbar.dart';
import '../widgets/plan_create_tray.dart';
import 'recurring_event_editor_page.dart';
import 'recurring_rule_detail_page.dart';

/// 周期管理：工资、房租、订阅等重复收支的规则列表。
final class RecurringManagementView extends StatefulWidget {
  const RecurringManagementView({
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
  State<RecurringManagementView> createState() =>
      _RecurringManagementViewState();
}

class _RecurringManagementViewState extends State<RecurringManagementView> {
  ReportPeriod get _period =>
      ReportPeriod.covering(widget.session.now, ReportPeriodUnit.month);

  /// 点规则行先看详情；编辑收在详情页的「更多操作 → 编辑」里。
  Future<void> _openRuleDetail(String ruleId) async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => RecurringRuleDetailPage(
          session: widget.session,
          ruleId: ruleId,
          onChanged: widget.onChanged,
        ),
      ),
    );
    if (!mounted) return;
    setState(() {});
    widget.onChanged?.call();
  }

  Future<void> _openEditor({
    String? ruleId,
    PlanBudgetDirection? direction,
  }) async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => RecurringEventEditorPage(
          session: widget.session,
          initialPeriod: _period,
          ruleId: ruleId,
          initialDirection: direction ?? PlanBudgetDirection.outflow,
          directionLocked: ruleId == null && direction != null,
          onChanged: widget.onChanged,
        ),
      ),
    );
    if (!mounted) return;
    setState(() {});
    widget.onChanged?.call();
  }

  /// 新建周期：先在托盘选类型，再进固定方向的创建页。
  Future<void> _create() async {
    final direction = await showPlanCreateTray<PlanBudgetDirection>(
      context,
      title: '新建周期',
      hint: '两类周期收支各有一张只填必要字段的创建页。',
      types: const [
        PlanCreateType(
          key: ValueKey('recurring-create-income'),
          icon: Icons.trending_up_outlined,
          title: '周期收入',
          subtitle: '工资、奖金、租金这类重复到账',
          value: PlanBudgetDirection.inflow,
        ),
        PlanCreateType(
          key: ValueKey('recurring-create-expense'),
          icon: Icons.trending_down_outlined,
          title: '周期支出',
          subtitle: '房租、订阅、保费这类重复支出',
          value: PlanBudgetDirection.outflow,
        ),
      ],
    );
    if (direction == null || !mounted) return;
    await _openEditor(direction: direction);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rules = visibleActivityRules(widget.session);
    final stoppedOn = widget.session.planRecurrences.stoppedOn;
    rules.sort((a, b) {
      final byDirection = a.direction.index.compareTo(b.direction.index);
      return byDirection != 0 ? byDirection : a.title.compareTo(b.title);
    });
    return ListView(
      padding: EdgeInsets.fromLTRB(
        context.ledgerSpacing.pagePadding,
        4 + widget.contentTopInset,
        context.ledgerSpacing.pagePadding,
        widget.bottomInset,
      ),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '工资、房租、订阅等重复收支的规则。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            TextButton.icon(
              key: const ValueKey('recurring-add'),
              onPressed: _create,
              icon: const Icon(Icons.add),
              label: const Text('新建周期'),
            ),
          ],
        ),
        const SizedBox(height: 4),
        if (rules.isEmpty)
          LedgerGlassCard(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                '还没有周期事件。点右上角「新建周期」添加工资、房租或订阅。',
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
                for (final (index, rule) in rules.indexed) ...[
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
                    key: ValueKey('recurring-rule-${rule.id}'),
                    title: Text(rule.title),
                    subtitle: Text(
                      '${rule.direction == PlanBudgetDirection.inflow ? '收入' : '支出'}'
                      ' · ${recurrenceLabel(rule)}'
                      '${stoppedOn.containsKey(rule.id) ? ' · 已停止' : ''}',
                    ),
                    trailing: Text(
                      '${rule.direction == PlanBudgetDirection.inflow ? '+' : '-'}¥ ${Money(rule.amountCents)}',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    onTap: () => _openRuleDetail(rule.id),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

/// 独立打开的「周期管理」页面；托盘里直接嵌 [RecurringManagementView]。
final class RecurringManagementPage extends StatelessWidget {
  const RecurringManagementPage({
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
      title: '周期管理',
      toolbar: PageToolbar(
        id: 'page-toolbar-recurring',
        pinned: const [],
        menuActions: pageMoreMenuItems(
          page: TrayPage.allocation,
          prefs: prefs,
          onChanged: onChanged,
          actions: [
            PageMoreAction(
              key: const ValueKey('recurring-monthly-overview'),
              label: '本月周期性收支',
              onSelected: () =>
                  showMonthlyRecurringSheet(context, session: session),
            ),
          ],
        ),
      ),
      body: (context, contentTopInset) => RecurringManagementView(
        session: session,
        contentTopInset: contentTopInset,
        bottomInset: LedgerPageShell.bottomInsetOf(context),
        onChanged: onChanged,
      ),
    );
  }
}
