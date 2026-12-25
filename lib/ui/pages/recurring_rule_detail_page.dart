// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../core/money.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_recurrence.dart';
import '../../domain/model/plan_semantics.dart';
import '../../domain/plan_recurrence_schedule.dart';
import '../../domain/rules/report.dart';
import '../adapters/recurring_event_plan_adapter.dart';
import '../planning/recurrence_labels.dart';
import '../theme/brand_colors.dart';
import '../theme/ledger_theme.dart';
import '../theme/page_themes.dart';
import '../widgets/ledger_form_dialog.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/ledger_page_shell.dart';
import '../widgets/page_toolbar.dart';
import 'recurring_event_editor_page.dart';
import 'plan_node_detail_page.dart';

/// 周期计划详情：先看模板（金额、频率、结束时间与状态灯），下面按「未完成 /
/// 进行中 / 未开始」三段列出具体期次实例。
///
/// 期次卡点进去就是计划详情，可绑定流水、核销、改金额；「未开始」默认只铺
/// 最近一期，点「点击加载更多」再往下放。编辑 / 停止 / 删除收在右上角「更多操作」。
final class RecurringRuleDetailPage extends StatefulWidget {
  const RecurringRuleDetailPage({
    super.key,
    required this.session,
    required this.ruleId,
    this.onChanged,
  });

  final LedgerSession session;
  final String ruleId;
  final VoidCallback? onChanged;

  @override
  State<RecurringRuleDetailPage> createState() =>
      _RecurringRuleDetailPageState();
}

/// 一条具体的期次实例（已物化的节点 + 它所在的那一天）。
final class _OccurrenceItem {
  const _OccurrenceItem({required this.occurrence, required this.node});

  final PlanRecurrenceOccurrence occurrence;
  final PlanBudgetNode node;

  DateTime get day => planBudgetDay(occurrence.period.start);
}

class _RecurringRuleDetailPageState extends State<RecurringRuleDetailPage> {
  bool _busy = false;

  /// 「未开始」默认只加载最近一期，点「点击加载更多」再逐条放出来。
  int _upcomingVisible = 1;

  /// 归属预算默认收起，点预算行展开它下面的子计划 / 明细。
  bool _budgetExpanded = false;

  ReportPeriod get _period =>
      ReportPeriod.covering(widget.session.now, ReportPeriodUnit.month);

  PlanRecurrenceRule? get _rule =>
      widget.session.planRecurrences.byId(widget.ruleId);

  int _settledCentsOf(PlanBudgetNode node) {
    final queries = widget.session.projectionQueries;
    return node.direction == PlanBudgetDirection.inflow
        ? queries.effectiveReceivedCentsOf(node.id)
        : queries.effectivePaidCentsOf(node.id);
  }

  bool _isSettled(PlanBudgetNode node) {
    final settled = _settledCentsOf(node);
    return node.amountCents > 0 && settled >= node.amountCents;
  }

  Future<void> _edit() async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => RecurringEventEditorPage(
          session: widget.session,
          initialPeriod: _period,
          ruleId: widget.ruleId,
          onChanged: widget.onChanged,
        ),
      ),
    );
    if (!mounted) return;
    widget.onChanged?.call();
    // 修订会替换规则本身：旧规则已移除时回到列表，不留在「已不存在」的详情页。
    if (_rule == null) {
      Navigator.of(context).pop(true);
      return;
    }
    if (changed == true) setState(() {});
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      if (!mounted) return;
      setState(() {});
      widget.onChanged?.call();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('操作失败：$error')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _stop() => _run(
    () => stopRecurringActivity(session: widget.session, ruleId: widget.ruleId),
  );

  Future<void> _delete() async {
    final confirmed = await showLedgerDialog<bool>(
      context: context,
      builder: (dialogContext) => LedgerFormDialog(
        title: const Text('删除这条周期规则？'),
        confirmLabel: '删除',
        destructive: true,
        onConfirm: () => Navigator.of(dialogContext).pop(true),
        child: const Text('之后不再生成新期次，未结算的未来期次会一并关闭；已经发生的流水不受影响。'),
      ),
    );
    if (confirmed != true || !mounted) return;
    await _run(() async {
      await deleteRecurringActivity(
        session: widget.session,
        ruleId: widget.ruleId,
      );
      if (mounted) Navigator.of(context).pop(true);
    });
  }

  String _date(DateTime value) =>
      '${value.year}.${value.month.toString().padLeft(2, '0')}.${value.day.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rule = _rule;
    if (rule == null) {
      return LedgerPageShell(
        title: '周期规则详情',
        body: (context, contentTopInset) => Padding(
          padding: EdgeInsets.fromLTRB(20, contentTopInset + 12, 20, 32),
          child: Text(
            '这条周期规则已经不存在。',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }
    final session = widget.session;
    final recurrence = session.planRecurrences;
    final stoppedOn = recurrence.stoppedOn[rule.id];
    final stopped = stoppedOn != null;
    final today = planBudgetDay(session.now);
    final view = session.planBudgetView;
    final closedIds = session.planBudgetLifecycleOn(session.now).closedNodeIds;
    final unfinished = <_OccurrenceItem>[];
    final active = <_OccurrenceItem>[];
    final upcoming = <_OccurrenceItem>[];
    for (final occurrence in recurrence.occurrencesOf(rule.id)) {
      final node = view.byId(occurrence.nodeId);
      if (node == null) continue;
      // 已结算 / 已封存的期次算完成态，三段列表只列待处理的具体实例。
      if (_isSettled(node) || closedIds.contains(node.id)) continue;
      final item = _OccurrenceItem(occurrence: occurrence, node: node);
      final day = item.day;
      if (day.isAfter(today)) {
        upcoming.add(item);
      } else if (day == today) {
        active.add(item);
      } else {
        unfinished.add(item);
      }
    }
    int byStart(_OccurrenceItem a, _OccurrenceItem b) {
      final byDay = a.day.compareTo(b.day);
      return byDay != 0
          ? byDay
          : a.occurrence.index.compareTo(b.occurrence.index);
    }

    unfinished.sort(byStart);
    active.sort(byStart);
    upcoming.sort(byStart);
    final shownUpcoming = upcoming.take(_upcomingVisible).toList();
    // 有截止日期（结束日 / 次数上限）才报「共 x 个」；长期规则没有总数。
    final remaining = planRecurrenceRemainingCount(rule, today);
    // 当前期次当天进行中时，下一次是它之后的期次；否则从现在往后找第一个期次。
    final from = active.isNotEmpty
        ? today
        : DateTime(today.year, today.month, today.day - 1);
    var nextStart = stopped ? null : nextPlanRecurrenceStart(rule, from);
    if (nextStart != null &&
        stoppedOn != null &&
        !nextStart.isAfter(planBudgetDay(stoppedOn))) {
      nextStart = null;
    }
    final ended = !stopped && active.isEmpty && nextStart == null;
    final statusLabel = stopped ? '已停止' : (ended ? '已结束' : '进行中');
    final statusColor = stopped
        ? SettingsIconColors.orange
        : (ended ? SettingsIconColors.gray : SettingsIconColors.green);
    final end = rule.endingOn == null ? null : planBudgetDay(rule.endingOn!);
    final total = planRecurrenceTotalCount(rule);
    final endText = stoppedOn != null
        ? '结束时间：${_date(planBudgetDay(stoppedOn))}'
        : end != null
        ? '结束时间：${_date(end)}'
        : total != null
        ? '结束时间：共 $total 期'
        : '结束时间：长期';

    return LedgerPageShell(
      key: const ValueKey('recurring-rule-detail-page'),
      title: rule.title,
      toolbar: PageToolbar(
        id: 'recurring-rule-toolbar',
        pinned: const [],
        disabledItems: _busy ? const {} : const {},
        menuActions: [
          PageToolMenuItem(
            key: const ValueKey('recurring-rule-detail-edit'),
            label: '编辑',
            icon: Icons.edit_outlined,
            enabled: !_busy,
            onTap: _edit,
          ),
          if (!stopped)
            PageToolMenuItem(
              key: const ValueKey('recurring-rule-detail-stop'),
              label: '停止',
              icon: Icons.pause_circle_outline,
              enabled: !_busy,
              onTap: _stop,
            ),
          PageToolMenuItem(
            key: const ValueKey('recurring-rule-detail-delete'),
            label: '删除',
            icon: Icons.delete_outline,
            enabled: !_busy,
            onTap: _delete,
          ),
        ],
        onAction: (_) {},
      ),
      body: (context, contentTopInset) => ListView(
        padding: EdgeInsets.fromLTRB(
          20,
          contentTopInset + 12,
          20,
          LedgerPageShell.bottomInsetOf(context),
        ),
        children: [
          _summaryCard(
            theme,
            rule,
            statusLabel: statusLabel,
            statusColor: statusColor,
            endText: endText,
          ),
          const SizedBox(height: 12),
          _sectionHeader(theme, '未完成'),
          if (unfinished.isEmpty)
            _emptyHint(
              theme,
              '无未完成计划',
              hintKey: const ValueKey('recurring-rule-detail-unfinished-empty'),
            )
          else
            for (final item in unfinished)
              _occurrenceCard(theme, item, today: today),
          _sectionHeader(theme, '进行中'),
          if (active.isEmpty)
            _emptyHint(
              theme,
              '无进行中计划',
              hintKey: const ValueKey('recurring-rule-detail-active-empty'),
            )
          else
            for (final item in active) _occurrenceCard(theme, item, today: today),
          _sectionHeader(
            theme,
            '未开始',
            trailing: remaining == null ? null : '共 $remaining 个',
          ),
          if (upcoming.isEmpty)
            _emptyHint(
              theme,
              '无未开始计划',
              hintKey: const ValueKey('recurring-rule-detail-upcoming-empty'),
            )
          else ...[
            for (final item in shownUpcoming)
              _occurrenceCard(theme, item, today: today),
            if (upcoming.length > shownUpcoming.length)
              Center(
                child: TextButton(
                  key: const ValueKey('recurring-rule-detail-load-more'),
                  onPressed: () => setState(() => _upcomingVisible++),
                  child: const Text('点击加载更多'),
                ),
              ),
          ],
        ],
      ),
    );
  }

  /// 模板卡：名称与金额、频率与结束时间，右下角一颗状态灯。
  Widget _summaryCard(
    ThemeData theme,
    PlanRecurrenceRule rule, {
    required String statusLabel,
    required Color statusColor,
    required String endText,
  }) {
    final inflow = rule.direction == PlanBudgetDirection.inflow;
    final subtle = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return LedgerGlassCard(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    rule.title,
                    key: const ValueKey('recurring-rule-detail-title'),
                    style: theme.textTheme.titleLarge,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  '${inflow ? '+' : '-'}¥ ${Money(rule.amountCents)}',
                  key: const ValueKey('recurring-rule-detail-amount'),
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: Text(
                    recurrenceFrequencyLabel(rule),
                    key: const ValueKey('recurring-rule-detail-frequency'),
                    style: subtle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  endText,
                  key: const ValueKey('recurring-rule-detail-end'),
                  style: subtle?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (_budgetTitle(rule) case final title?) ...[
              const SizedBox(height: 8),
              _budgetSection(theme, rule, title, subtle),
            ],
            Align(
              alignment: Alignment.centerRight,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _statusLight(statusColor),
                  const SizedBox(width: 6),
                  Text(
                    statusLabel,
                    key: const ValueKey('recurring-rule-detail-status'),
                    style: subtle,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 归属预算这一块：点预算名展开 / 收起它下面的子计划与明细。
  Widget _budgetSection(
    ThemeData theme,
    PlanRecurrenceRule rule,
    String title,
    TextStyle? subtle,
  ) {
    final budgetNode = _budgetNode(rule);
    final children = budgetNode == null
        ? const <({PlanBudgetNode node, int depth})>[]
        : _budgetChildren(budgetNode.id);
    final expandable = children.isNotEmpty;
    final header = InkWell(
      borderRadius: context.ledgerShapes.circular(8),
      onTap: expandable
          ? () => setState(() => _budgetExpanded = !_budgetExpanded)
          : null,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Row(
          children: [
            Expanded(
              child: Text(
                '归属预算：$title',
                key: const ValueKey('recurring-rule-detail-budget'),
                style: subtle,
              ),
            ),
            if (expandable)
              Icon(
                _budgetExpanded ? Icons.expand_less : Icons.expand_more,
                key: const ValueKey('recurring-rule-detail-budget-toggle'),
                size: 20,
                color: theme.colorScheme.onSurfaceVariant,
              ),
          ],
        ),
      ),
    );
    if (!expandable || !_budgetExpanded) return header;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        for (final entry in children) _budgetChildRow(theme, entry),
      ],
    );
  }

  /// 归属预算当前这一期（没覆盖今天时取最近一期）对应的节点。
  PlanBudgetNode? _budgetNode(PlanRecurrenceRule rule) {
    final budgetId = rule.budgetId;
    if (budgetId == null) return null;
    final view = widget.session.planBudgetView;
    final budgetRule = widget.session.planRecurrences.byId(budgetId);
    if (budgetRule != null) {
      final today = planBudgetDay(widget.session.now);
      final occurrences = widget.session.planRecurrences.occurrencesOf(
        budgetRule.id,
      );
      PlanRecurrenceOccurrence? chosen;
      for (final occurrence in occurrences) {
        if (occurrence.period.containsDay(today)) {
          chosen = occurrence;
          break;
        }
        if (occurrence.period.start.isAfter(today) &&
            (chosen == null ||
                occurrence.period.start.isBefore(chosen.period.start))) {
          chosen = occurrence;
        }
      }
      if (chosen == null && occurrences.isNotEmpty) {
        chosen = occurrences.reduce(
          (a, b) => a.period.start.isAfter(b.period.start) ? a : b,
        );
      }
      return chosen == null ? null : view.byId(chosen.nodeId);
    }
    return view.byId(budgetId);
  }

  /// 归属预算下面的子计划 / 明细，按层级展开成带缩进的扁平列表。
  List<({PlanBudgetNode node, int depth})> _budgetChildren(String rootId) {
    final view = widget.session.planBudgetView;
    final result = <({PlanBudgetNode node, int depth})>[];
    final seen = <String>{rootId};
    void walk(String parentId, int depth) {
      final children = [
        for (final child in view.childrenOf(parentId))
          if (seen.add(child.id)) child,
      ]..sort((a, b) {
        final byStart = a.period.start.compareTo(b.period.start);
        return byStart != 0 ? byStart : a.title.compareTo(b.title);
      });
      for (final child in children) {
        result.add((node: child, depth: depth));
        walk(child.id, depth + 1);
      }
    }

    walk(rootId, 0);
    return result;
  }

  Widget _budgetChildRow(
    ThemeData theme,
    ({PlanBudgetNode node, int depth}) entry,
  ) {
    final node = entry.node;
    final usage = widget.session.planSemantics.of(node.id)?.usage;
    final kind = switch (usage) {
      PlanUsage.subPlan => '子计划',
      PlanUsage.detail => '明细',
      _ => null,
    };
    final meta = [?kind, _periodText(node.period)].join(' · ');
    final metaStyle = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return InkWell(
      key: ValueKey('recurring-rule-detail-budget-child-${node.id}'),
      borderRadius: context.ledgerShapes.circular(8),
      onTap: () => _openNode(node.id),
      child: Padding(
        padding: EdgeInsets.only(
          left: 12 + entry.depth * 14,
          right: 2,
          top: 4,
          bottom: 4,
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      node.title,
                      style: theme.textTheme.bodyMedium,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      meta,
                      style: metaStyle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '${node.direction == PlanBudgetDirection.inflow ? '+' : '-'}¥ ${Money(node.amountCents)}',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: 2),
              Icon(
                Icons.chevron_right,
                size: 16,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _periodText(PlanBudgetPeriod period) {
    final start = _date(period.start);
    final end = period.end;
    return end == null ? '$start 起' : '$start – ${_date(end)}';
  }

  /// 规则归属的预算名；没归属或预算已删除时返回空。
  String? _budgetTitle(PlanRecurrenceRule rule) {
    final budgetId = rule.budgetId;
    if (budgetId == null) return null;
    final ruleTitle = widget.session.planRecurrences.byId(budgetId)?.title;
    if (ruleTitle != null) return ruleTitle;
    return widget.session.planBudgetView.byId(budgetId)?.title ?? '已删除的预算';
  }

  /// 状态灯：进行中绿、已停止橙、已结束灰。
  Widget _statusLight(Color color) => Container(
    key: const ValueKey('recurring-rule-detail-status-light'),
    width: 10,
    height: 10,
    decoration: BoxDecoration(
      color: color,
      shape: BoxShape.circle,
      boxShadow: [
        BoxShadow(
          color: color.withValues(alpha: 0.5),
          blurRadius: 6,
          spreadRadius: 1,
        ),
      ],
    ),
  );

  Widget _sectionHeader(ThemeData theme, String title, {String? trailing}) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 15, 4, 8),
        child: Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: theme.textTheme.titleSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (trailing != null)
              Text(
                trailing,
                key: const ValueKey('recurring-rule-detail-upcoming-total'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
      );

  Widget _emptyHint(ThemeData theme, String text, {required Key hintKey}) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
        child: Text(
          text,
          key: hintKey,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      );

  Future<void> _openNode(String nodeId) async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => PlanNodeDetailPage(
          session: widget.session,
          nodeId: nodeId,
          onChanged: widget.onChanged,
        ),
      ),
    );
    if (!mounted) return;
    setState(() {});
    widget.onChanged?.call();
  }

  /// 具体期次一张卡：日期 + 期次信息（第几期、逾期 / 今天 / 还剩几天、已核销），
  /// 右侧金额；点进去就是这一期的计划详情。
  Widget _occurrenceCard(
    ThemeData theme,
    _OccurrenceItem item, {
    required DateTime today,
  }) {
    final occurrence = item.occurrence;
    final node = item.node;
    final day = item.day;
    final inflow = node.direction == PlanBudgetDirection.inflow;
    final settled = _settledCentsOf(node);
    final detail = [
      '第 ${occurrence.index + 1} 期',
      _phaseText(day, today),
      if (settled > 0) '已核销 ¥ ${Money(settled)}',
    ].join(' · ');
    return LedgerGlassCard(
      key: ValueKey('recurring-rule-detail-occurrence-${occurrence.key}'),
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _openNode(node.id),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _date(day),
                      key: ValueKey(
                        'recurring-rule-detail-occurrence-time-${occurrence.key}',
                      ),
                      style: theme.textTheme.bodyLarge,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      detail,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Text(
                '${inflow ? '+' : '-'}¥ ${Money(node.amountCents)}',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _phaseText(DateTime day, DateTime today) {
    if (day == today) return '今天';
    if (day.isAfter(today)) {
      final days = day.difference(today).inDays;
      return '还有 $days 天';
    }
    return '逾期 ${today.difference(day).inDays} 天';
  }
}
