// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../planning/planning_ledger.dart';
import '../theme/brand_colors.dart';
import '../theme/ledger_theme.dart';
import 'ledger_glass_card.dart';

/// 所有计划共用的列表：预算、收支、周期、往来和专项目标只靠 tag 区分，
/// 不再拆成多个卡片或分节。色条与收支日历里的色带使用同一颗颜色种子。
final class PlanningUnifiedPlanList extends StatefulWidget {
  const PlanningUnifiedPlanList({
    super.key,
    required this.entries,
    required this.ledger,
    required this.onEntryTap,
    this.onLongPress,
    this.notices = const {},
    this.emptyMessage = '这个筛选下还没有计划。',
  });

  final List<PlanningEntry> entries;
  final PlanningLedger ledger;
  final ValueChanged<PlanningEntry> onEntryTap;
  final ValueChanged<PlanningEntry>? onLongPress;
  final Map<String, String> notices;
  final String emptyMessage;

  @override
  State<PlanningUnifiedPlanList> createState() =>
      _PlanningUnifiedPlanListState();
}

class _PlanningUnifiedPlanListState extends State<PlanningUnifiedPlanList> {
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (widget.entries.isEmpty) {
      return LedgerGlassCard(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            widget.emptyMessage,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }
    return LedgerGlassCard(
      key: const ValueKey('planning-unified-list'),
      child: Column(
        children: [
          for (final (index, entry) in widget.entries.indexed) ...[
            if (index > 0)
              Divider(
                height: 1,
                indent: 18,
                endIndent: 14,
                color: theme.colorScheme.outlineVariant.withValues(alpha: 0.4),
              ),
            _PlanningEntryRow(
              entry: entry,
              color: _entryColor(entry, theme),
              notice: widget.notices[entry.id],
              onTap: () => widget.onEntryTap(entry),
              onLongPress:
                  entry.source is GoalEntrySource && widget.onLongPress != null
                  ? () => widget.onLongPress!(entry)
                  : null,
            ),
          ],
        ],
      ),
    );
  }

  Color _entryColor(PlanningEntry entry, ThemeData theme) =>
      switch (entry.status) {
        PlanningEntryStatus.completed => PlanningColors.completed,
        // 逾期未完成统一用警告色，不再用黄色。
        PlanningEntryStatus.unfinished => theme.colorScheme.error,
        _ => PlanningPalette.colorFor(
          widget.ledger.colorSeeds[entry.id] ?? 0,
          theme.brightness,
        ),
      };

}

class _PlanningEntryRow extends StatelessWidget {
  const _PlanningEntryRow({
    required this.entry,
    required this.color,
    required this.onTap,
    this.notice,
    this.onLongPress,
  });

  final PlanningEntry entry;
  final Color color;
  final String? notice;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final completed = entry.status == PlanningEntryStatus.completed;
    final unfinished = entry.status == PlanningEntryStatus.unfinished;
    final statusColor = completed
        ? theme.colorScheme.onSurfaceVariant
        : unfinished
        ? theme.colorScheme.error
        : entry.status == PlanningEntryStatus.active
        ? theme.colorScheme.onSurface
        : theme.colorScheme.onSurfaceVariant;
    final key = switch (entry.source) {
      GoalEntrySource(:final summary) => ValueKey(
        'plan-card:${summary.plan.id}',
      ),
      BudgetEntrySource(:final envelope) => ValueKey(
        'budget-row:${envelope.planId}:'
        '${envelope.periodStart.microsecondsSinceEpoch}',
      ),
      _ => ValueKey('planning-entry:${entry.id}'),
    };
    return InkWell(
      key: key,
      onTap: onTap,
      onLongPress: onLongPress,
      child: Opacity(
        opacity: completed ? 0.72 : 1,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 4,
                height: 46,
                margin: const EdgeInsets.only(top: 2),
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: context.ledgerShapes.circular(4),
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            entry.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          entry.plainAmount
                              ? '¥ ${planningMoney(entry.amountCents)}'
                              : '${entry.inflow ? '+' : '−'}¥ ${planningMoney(entry.amountCents)}',
                          style: theme.textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: entry.inflow
                                ? theme.colorScheme.primary
                                : theme.colorScheme.onSurface,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    Row(
                      children: [
                        _TagChip(label: entry.tag.label),
                        const SizedBox(width: 7),
                        Flexible(
                          child: Text(
                            entry.status.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: statusColor,
                              fontWeight: unfinished || completed
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    Text(
                      entry.meta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    if (notice case final notice?) ...[
                      const SizedBox(height: 3),
                      Text(
                        notice,
                        key: switch (entry.source) {
                          GoalEntrySource(:final summary) => ValueKey(
                            'plan-conclusion:${summary.plan.id}',
                          ),
                          _ => null,
                        },
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.error,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                    if (entry.progress case final progress?) ...[
                      const SizedBox(height: 7),
                      Row(
                        children: [
                          Expanded(
                            child: ClipRRect(
                              borderRadius: context.ledgerShapes.circular(2),
                              child: LinearProgressIndicator(
                                value: progress,
                                minHeight: 4,
                                backgroundColor: theme
                                    .colorScheme
                                    .surfaceContainerHighest
                                    .withValues(alpha: 0.55),
                                color: color,
                              ),
                            ),
                          ),
                          if (entry.progressLabel case final label?) ...[
                            const SizedBox(width: 8),
                            Text(
                              label,
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontSize: context.ledgerType(9),
                                color: theme.colorScheme.onSurfaceVariant,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TagChip extends StatelessWidget {
  const _TagChip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      height: 18,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
        borderRadius: context.ledgerShapes.circular(5),
      ),
      child: Text(
        label,
        style: theme.textTheme.labelSmall?.copyWith(
          fontSize: context.ledgerType(9),
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}
