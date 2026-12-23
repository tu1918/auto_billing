// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../core/money.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_recurrence.dart';
import '../../domain/plan_recurrence_schedule.dart';
import '../../domain/rules/report.dart';
import '../adapters/recurring_event_plan_adapter.dart';
import '../planning/recurrence_labels.dart';
import '../theme/page_themes.dart';
import '../widgets/ledger_form_dialog.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/ledger_page_shell.dart';
import '../widgets/page_toolbar.dart';
import 'recurring_event_editor_page.dart';
import 'plan_node_detail_page.dart';

/// 周期规则详情：状态、下一次与起止时间，下面按卡片列出具体期次实例
/// （未完成 / 进行中 / 未开始），未开始的写开始时间，其余写结束时间。
///
/// 点周期规则行先看这里；「编辑」收在右上角「更多操作 → 编辑」里。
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

/// 期次实例的状态：已过未结算 / 正在进行 / 还没开始。
enum _OccurrencePhase { unfinished, active, upcoming }

/// 一条具体的期次实例（已物化的节点 + 它所在的期间）。
final class _PendingOccurrence {
  const _PendingOccurrence({
    required this.occurrence,
    required this.node,
    required this.phase,
  });

  final PlanRecurrenceOccurrence occurrence;
  final PlanBudgetNode node;
  final _OccurrencePhase phase;
}

class _RecurringRuleDetailPageState extends State<RecurringRuleDetailPage> {
  bool _busy = false;

  ReportPeriod get _period =>
      ReportPeriod.covering(widget.session.now, ReportPeriodUnit.month);

  PlanRecurrenceRule? get _rule =>
      widget.session.planRecurrences.byId(widget.ruleId);

  bool _isSettled(PlanBudgetNode node) {
    final settled = node.direction == PlanBudgetDirection.inflow
        ? widget.session.projectionQueries.effectiveReceivedCentsOf(node.id)
        : widget.session.projectionQueries.effectivePaidCentsOf(node.id);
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
    final occurrences = recurrence.occurrencesOf(rule.id);
    var unfinished = 0;
    PlanBudgetPeriod? currentPeriod;
    final pending = <_PendingOccurrence>[];
    for (final occurrence in occurrences) {
      final node = view.byId(occurrence.nodeId);
      if (node == null) continue;
      final active = occurrence.period.containsDay(today);
      if (active) currentPeriod ??= occurrence.period;
      // 已结算 / 已封存的期次算完成态，「期次」卡片列表只列待处理的具体实例。
      if (_isSettled(node) || closedIds.contains(node.id)) continue;
      final phase = active
          ? _OccurrencePhase.active
          : occurrence.period.start.isAfter(today)
          ? _OccurrencePhase.upcoming
          : _OccurrencePhase.unfinished;
      if (phase == _OccurrencePhase.unfinished) unfinished++;
      pending.add(
        _PendingOccurrence(occurrence: occurrence, node: node, phase: phase),
      );
    }
    pending.sort((a, b) {
      final byStart = a.occurrence.period.start.compareTo(
        b.occurrence.period.start,
      );
      return byStart != 0
          ? byStart
          : a.occurrence.index.compareTo(b.occurrence.index);
    });
    // 未开始的只留最近一期：规则会物化到一年后，全铺出来会刷一长串同名卡片。
    final shown = <_PendingOccurrence>[];
    for (final item in pending) {
      shown.add(item);
      if (item.phase == _OccurrencePhase.upcoming) break;
    }
    DateTime? nextStart;
    if (!stopped) {
      // 当前期次正在进行时，下一次是它之后的期次；否则从现在往后找第一个期次。
      final from = currentPeriod != null
          ? today
          : DateTime(today.year, today.month, today.day - 1);
      nextStart = nextPlanRecurrenceStart(rule, from);
      if (nextStart != null &&
          stoppedOn != null &&
          !nextStart.isAfter(planBudgetDay(stoppedOn))) {
        nextStart = null;
      }
    }
    final start = planBudgetDay(rule.anchorDate);
    final end = rule.endingOn == null ? null : planBudgetDay(rule.endingOn!);
    final total = planRecurrenceTotalCount(rule);
    final range = end != null
        ? '${_date(start)} ~ ${_date(end)}'
        : total != null
        ? '${_date(start)} 起 · 共 $total 期'
        : '${_date(start)} 起 · 长期';
    final statusLabel = stopped
        ? '已停止'
        : (nextStart == null && currentPeriod == null ? '已结束' : '进行中');
    final inflow = rule.direction == PlanBudgetDirection.inflow;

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
          LedgerGlassCard(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    rule.title,
                    style: theme.textTheme.titleLarge,
                    key: const ValueKey('recurring-rule-detail-title'),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '${inflow ? '+' : '-'}¥ ${Money(rule.amountCents)}',
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    recurrenceLabel(rule),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          LedgerGlassCard(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _line(theme, '状态', statusLabel),
                  _line(
                    theme,
                    '下一次',
                    nextStart == null
                        ? (stopped ? '已停止，不再生成' : '没有后续期次')
                        : '${_date(nextStart)} · ¥ ${Money(rule.amountCents)}',
                    lineKey: const ValueKey('recurring-rule-detail-next'),
                  ),
                  _line(
                    theme,
                    '起止时间',
                    range,
                    lineKey: const ValueKey('recurring-rule-detail-range'),
                  ),
                  if (stoppedOn != null)
                    _line(theme, '停止于', _date(planBudgetDay(stoppedOn))),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Text('期次', style: theme.textTheme.titleMedium),
              const Spacer(),
              if (pending.isEmpty)
                Text(
                  '没有待处理的期次',
                  key: const ValueKey(
                    'recurring-rule-detail-occurrences-count',
                  ),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                )
              else if (unfinished > 0)
                Text(
                  '$unfinished 期未完成',
                  key: const ValueKey(
                    'recurring-rule-detail-occurrences-count',
                  ),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          for (final item in shown) _occurrenceCard(theme, item),
        ],
      ),
    );
  }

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

  /// 具体期次实例一张卡：名字后面写时间——没开始的写开始时间，进行中 /
  /// 已到期未结算的写结束时间。
  Widget _occurrenceCard(ThemeData theme, _PendingOccurrence item) {
    final occurrence = item.occurrence;
    return LedgerGlassCard(
      key: ValueKey('recurring-rule-detail-occurrence-${occurrence.key}'),
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _openNode(item.node.id),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  item.node.title,
                  style: theme.textTheme.bodyLarge,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 12),
              Text(
                _occurrenceTimeText(item),
                key: ValueKey(
                  'recurring-rule-detail-occurrence-time-${occurrence.key}',
                ),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _occurrenceTimeText(_PendingOccurrence item) {
    final period = item.occurrence.period;
    if (item.phase == _OccurrencePhase.upcoming) {
      return '开始 ${_date(period.start)}';
    }
    final end = period.end;
    return end == null ? '进行中' : '结束 ${_date(end)}';
  }

  Widget _line(ThemeData theme, String label, String value, {Key? lineKey}) =>
      Padding(
        key: lineKey,
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 88,
              child: Text(
                label,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            Expanded(child: Text(value, style: theme.textTheme.bodyMedium)),
          ],
        ),
      );
}
