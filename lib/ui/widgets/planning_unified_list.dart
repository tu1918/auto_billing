// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/ledger_view.dart';
import '../advance_labels.dart';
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
    this.onBorrowTap,
    this.notices = const {},
    this.emptyMessage = '这个筛选下还没有计划。',
  });

  final List<PlanningEntry> entries;
  final PlanningLedger ledger;
  final ValueChanged<PlanningEntry> onEntryTap;
  final ValueChanged<PlanningEntry>? onLongPress;

  /// 展开待收待还明细里的某一笔债时回调。
  final ValueChanged<Borrow>? onBorrowTap;
  final Map<String, String> notices;
  final String emptyMessage;

  @override
  State<PlanningUnifiedPlanList> createState() =>
      _PlanningUnifiedPlanListState();
}

class _PlanningUnifiedPlanListState extends State<PlanningUnifiedPlanList> {
  /// 展开了明细的待收待还条目。
  final Set<String> _expanded = {};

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
              expanded: _expanded.contains(entry.id),
              onTap: () => _tap(entry),
              onLongPress:
                  entry.source is GoalEntrySource && widget.onLongPress != null
                  ? () => widget.onLongPress!(entry)
                  : null,
            ),
            if (_expanded.contains(entry.id))
              _BorrowDetails(
                source: entry.source as BorrowGroupEntrySource,
                onBorrowTap: widget.onBorrowTap,
              ),
          ],
        ],
      ),
    );
  }

  Color _entryColor(PlanningEntry entry, ThemeData theme) =>
      switch (entry.status) {
        PlanningEntryStatus.completed => PlanningColors.completed,
        PlanningEntryStatus.unfinished => PlanningColors.unfinished,
        _ => PlanningPalette.colorFor(
          widget.ledger.colorSeeds[entry.id] ?? 0,
          theme.brightness,
        ),
      };

  /// 待收待还按对象聚合：点一行展开它下面的每笔债，其余照旧进详情页。
  void _tap(PlanningEntry entry) {
    if (entry.source case BorrowGroupEntrySource()) {
      setState(() {
        if (!_expanded.remove(entry.id)) _expanded.add(entry.id);
      });
      return;
    }
    widget.onEntryTap(entry);
  }
}

/// 待收待还的明细：对象名下的每笔债。
class _BorrowDetails extends StatelessWidget {
  const _BorrowDetails({required this.source, this.onBorrowTap});

  final BorrowGroupEntrySource source;
  final ValueChanged<Borrow>? onBorrowTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(29, 0, 14, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final borrow in source.borrows)
            InkWell(
              key: ValueKey('borrow-detail-${borrow.id}'),
              onTap: onBorrowTap == null ? null : () => onBorrowTap!(borrow),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            advanceKindLabel(borrow.advanceKind),
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            borrowDetailMeta(
                              borrow,
                              source.summaryOf(borrow.id),
                            ),
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '¥ ${Money(borrow.outstandingCents)}',
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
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

class _PlanningEntryRow extends StatelessWidget {
  const _PlanningEntryRow({
    required this.entry,
    required this.color,
    required this.onTap,
    this.notice,
    this.onLongPress,
    this.expanded = false,
  });

  final PlanningEntry entry;
  final Color color;
  final String? notice;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  /// 明细是否展开：可展开的行右侧给一个箭头。
  final bool expanded;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final completed = entry.status == PlanningEntryStatus.completed;
    final unfinished = entry.status == PlanningEntryStatus.unfinished;
    final statusColor = completed
        ? theme.colorScheme.onSurfaceVariant
        : unfinished
        ? PlanningColors.unfinishedText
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
                        if (entry.source case BorrowGroupEntrySource()) ...[
                          const SizedBox(width: 6),
                          Icon(
                            expanded
                                ? Icons.keyboard_arrow_up_rounded
                                : Icons.keyboard_arrow_down_rounded,
                            size: 18,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ],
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
