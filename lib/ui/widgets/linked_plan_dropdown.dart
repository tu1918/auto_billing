import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../core/money.dart';
import '../../domain/model/plan_budget.dart';
import '../theme/page_themes.dart';
import '../theme/ledger_theme.dart';
import 'ledger_glass_adaptation.dart';
import 'txn_plan_link.dart';

const LiquidRoundedSuperellipse _linkedPlanCapsuleShape =
    LiquidRoundedSuperellipse(borderRadius: 1000);

List<TxnPlanCandidate> _sortCandidates(Iterable<TxnPlanCandidate> candidates) {
  final sorted = candidates.toList(growable: false);
  sorted.sort((left, right) {
    final byStart = left.periodStart.compareTo(right.periodStart);
    if (byStart != 0) return byStart;
    final byEnd = _comparePlanEnd(left.periodEnd, right.periodEnd);
    if (byEnd != 0) return byEnd;
    final byTitle = left.title.compareTo(right.title);
    if (byTitle != 0) return byTitle;
    return left.nodeId.compareTo(right.nodeId);
  });
  return sorted;
}

/// 统一的关联计划底部弹层：记一笔、待入账与流水详情共用同一份面板。
///
/// 只列不随时间展开的计划；周期规则生成的期次起止都是当天，仅用于核销，
/// 不会出现在这里。返回选中的计划；`candidate` 为空表示明确选了
/// 「不关联计划」，整个返回值为 null 表示用户直接关掉了弹层、没有做选择。
Future<({TxnPlanCandidate? candidate})?> showLinkedPlanPicker(
  BuildContext context, {
  required List<TxnPlanCandidate> candidates,
  required String? selectedNodeId,
  bool? showClear,
}) async {
  return showLedgerModalBottomSheet<({TxnPlanCandidate? candidate})>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetContext) {
      final media = MediaQuery.of(sheetContext);
      final availableHeight =
          media.size.height -
          math.max(media.viewInsets.bottom, media.padding.bottom);
      return SafeArea(
        top: false,
        child: SizedBox(
          height: math.min(620, availableHeight * 0.72),
          child: _LinkedPlanPanel(
            candidates: candidates,
            selectedNodeId: selectedNodeId,
            showClear: showClear ?? selectedNodeId != null,
            onClose: () => Navigator.of(sheetContext).pop(),
            onSelected: (candidate) =>
                Navigator.of(sheetContext).pop((candidate: candidate)),
          ),
        ),
      );
    },
  );
}

/// 「记一笔」里的关联计划选择器。
///
/// 触发器留在表单行内，点击后用底部弹层展示完整计划列表。
final class LinkedPlanDropdown extends StatelessWidget {
  const LinkedPlanDropdown({
    super.key,
    required this.controlKey,
    required this.candidates,
    required this.selected,
    required this.onChanged,
  });

  final Key controlKey;
  final List<TxnPlanCandidate> candidates;
  final TxnPlanCandidate? selected;
  final ValueChanged<TxnPlanCandidate?> onChanged;

  Future<void> _openPicker(BuildContext context) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final choice = await showLinkedPlanPicker(
      context,
      candidates: candidates,
      selectedNodeId: selected?.nodeId,
    );
    if (choice == null || !context.mounted) return;
    onChanged(choice.candidate);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final liquid = ledgerUsesLiquidGlass(context);
    return GlassButton.custom(
      key: controlKey,
      onTap: () => _openPicker(context),
      shape: _linkedPlanCapsuleShape,
      style: GlassButtonStyle.transparent,
      surfaceStyle: ledgerGlassButtonStyleOf(context),
      color: Colors.transparent,
      tintColor: colors.primary,
      quality: liquid ? ledgerGlassQualityOf(context) : null,
      useOwnLayer: liquid,
      stretch: 0.12,
      interactionScale: 1.015,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 196),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  selected?.title ?? '不关联',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.primary,
                    fontWeight: selected == null ? null : FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 2),
              Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 20,
                color: colors.primary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LinkedPlanPanel extends StatelessWidget {
  const _LinkedPlanPanel({
    required this.candidates,
    required this.selectedNodeId,
    required this.showClear,
    required this.onSelected,
    required this.onClose,
  });

  final List<TxnPlanCandidate> candidates;
  final String? selectedNodeId;
  final bool showClear;
  final ValueChanged<TxnPlanCandidate?> onSelected;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final visible = _sortCandidates(candidates);
    final empty = visible.isEmpty && !showClear;
    return Material(
      color: Colors.transparent,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
            child: Row(
              children: [
                Text(
                  '关联计划',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '按时间升序',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: onClose,
                  visualDensity: VisualDensity.compact,
                  tooltip: '关闭',
                  icon: const Icon(Icons.close_rounded, size: 18),
                ),
              ],
            ),
          ),
          Divider(
            height: 1,
            color: colors.outlineVariant.withValues(alpha: 0.55),
          ),
          Expanded(
            child: empty
                ? Center(
                    child: Text(
                      '没有可选的计划',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  )
                : ListView.builder(
                    key: const ValueKey('linked-plan-options'),
                    physics: const BouncingScrollPhysics(
                      parent: AlwaysScrollableScrollPhysics(),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 6,
                    ),
                    itemCount: visible.length + (showClear ? 1 : 0),
                    itemBuilder: (context, index) {
                      if (showClear && index == 0) {
                        return _PlanOptionRow(
                          key: const ValueKey('plan-node-option-clear'),
                          title: '不关联计划',
                          subtitle: '保存时不关联',
                          icon: Icons.link_off_rounded,
                          selected: false,
                          onTap: () => onSelected(null),
                        );
                      }
                      final candidate = visible[index - (showClear ? 1 : 0)];
                      return _PlanOptionRow(
                        key: ValueKey('plan-node-option:${candidate.nodeId}'),
                        title: candidate.title,
                        subtitle: _candidateSubtitle(candidate),
                        icon: candidate.direction == PlanBudgetDirection.inflow
                            ? Icons.south_west_rounded
                            : Icons.north_east_rounded,
                        selected: candidate.nodeId == selectedNodeId,
                        onTap: () => onSelected(candidate),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  String _candidateSubtitle(TxnPlanCandidate candidate) {
    return '${candidate.kindLabel}\n'
        '${_periodText(candidate.periodStart, candidate.periodEnd)} · '
        '已结 ¥ ${Money(candidate.settledCents)} / '
        '额度 ¥ ${Money(candidate.amountCents)}';
  }
}

class _PlanOptionRow extends StatelessWidget {
  const _PlanOptionRow({
    super.key,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final shapes = context.ledgerShapes;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Material(
        color: selected
            ? colors.primaryContainer.withValues(alpha: 0.78)
            : Colors.transparent,
        borderRadius: shapes.circular(14),
        child: InkWell(
          onTap: onTap,
          borderRadius: shapes.circular(14),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: selected
                        ? colors.surface.withValues(alpha: 0.82)
                        : colors.surfaceContainerHigh,
                    borderRadius: shapes.circular(10),
                  ),
                  child: Icon(
                    icon,
                    size: 18,
                    color: selected ? colors.primary : colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colors.onSurfaceVariant,
                          height: 1.25,
                        ),
                      ),
                    ],
                  ),
                ),
                if (selected)
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Icon(
                      Icons.check_circle_rounded,
                      size: 19,
                      color: colors.primary,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String _periodText(DateTime start, DateTime? end) {
  String short(DateTime value) =>
      '${value.month.toString().padLeft(2, '0')}.'
      '${value.day.toString().padLeft(2, '0')}';

  if (end == null) return '${short(start)} 起';
  if (start == end) return short(start);
  if (start.year == end.year) return '${short(start)} – ${short(end)}';
  return '${start.year}.${short(start)} – ${end.year}.${short(end)}';
}

int _comparePlanEnd(DateTime? left, DateTime? right) {
  if (left == null && right == null) return 0;
  if (left == null) return 1;
  if (right == null) return -1;
  return left.compareTo(right);
}
