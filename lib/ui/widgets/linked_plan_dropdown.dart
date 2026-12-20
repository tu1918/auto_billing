import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../core/money.dart';
import '../../domain/model/plan_budget.dart';
import '../theme/page_themes.dart';
import '../theme/ledger_theme.dart';
import 'ledger_glass_adaptation.dart';
import 'txn_plan_link.dart';

const LiquidRoundedSuperellipse _linkedPlanCapsuleShape =
    LiquidRoundedSuperellipse(borderRadius: 1000);

/// 关联计划下拉里的按月分页。
///
/// 一次性计划始终保留；周期期次从锚点月开始展示，逾期且尚未结清的更早
/// 期次也保留。后续每个月只在加载后加入。
final class LinkedPlanPager {
  LinkedPlanPager({
    required List<TxnPlanCandidate> candidates,
    required DateTime anchorDate,
    required DateTime now,
    DateTime? loadedThrough,
  }) : _candidates = List.unmodifiable(_sortCandidates(candidates)),
       _anchorMonth = _monthOf(anchorDate),
       _loadedThrough = _monthOf(loadedThrough ?? anchorDate),
       _today = DateTime(now.year, now.month, now.day);

  final List<TxnPlanCandidate> _candidates;
  final DateTime _anchorMonth;
  final DateTime _today;
  DateTime _loadedThrough;

  DateTime get loadedThrough => _loadedThrough;

  List<TxnPlanCandidate> get visible => [
    for (final candidate in _candidates)
      if (_isVisible(candidate)) candidate,
  ];

  /// 下一个仍有新期次的月份。
  DateTime? get nextMonth {
    final loadedEnd = DateTime(
      _loadedThrough.year,
      _loadedThrough.month + 1,
      1,
    );
    for (final candidate in _candidates) {
      if (!candidate.isRecurring) continue;
      final start = _monthOf(candidate.periodStart);
      if (!start.isBefore(loadedEnd)) return start;
    }
    return null;
  }

  void loadThrough(DateTime month) {
    final target = _monthOf(month);
    if (target.isAfter(_loadedThrough)) _loadedThrough = target;
  }

  bool _isVisible(TxnPlanCandidate candidate) {
    if (!candidate.isRecurring) return true;
    if (_isOverdue(candidate)) return true;
    final monthEnd = DateTime(_loadedThrough.year, _loadedThrough.month + 1, 1);
    final end = candidate.periodEnd;
    return (end == null || !end.isBefore(_anchorMonth)) &&
        candidate.periodStart.isBefore(monthEnd);
  }

  bool _isOverdue(TxnPlanCandidate candidate) {
    final end = candidate.periodEnd;
    return end != null &&
        end.isBefore(_today) &&
        candidate.settledCents < candidate.amountCents;
  }
}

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

DateTime _monthOf(DateTime value) => DateTime(value.year, value.month);

/// 统一的关联计划底部弹层：记一笔与流水详情共用同一份面板。
///
/// 返回选中的计划；`candidate` 为空表示明确选了「不关联计划」，
/// 整个返回值为 null 表示用户直接关掉了弹层、没有做选择。
Future<({TxnPlanCandidate? candidate})?> showLinkedPlanPicker(
  BuildContext context, {
  required List<TxnPlanCandidate> candidates,
  required String? selectedNodeId,
  required DateTime now,
  bool? showClear,
  DateTime? Function(DateTime afterMonth)? nextPlanMonth,
  Future<List<TxnPlanCandidate>> Function(DateTime month)? loadPlanMonth,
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
            now: now,
            showClear: showClear ?? selectedNodeId != null,
            nextPlanMonth: nextPlanMonth,
            loadPlanMonth: loadPlanMonth,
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
    required this.now,
    required this.onChanged,
    this.nextPlanMonth,
    this.loadPlanMonth,
  });

  final Key controlKey;
  final List<TxnPlanCandidate> candidates;
  final TxnPlanCandidate? selected;
  final DateTime now;
  final ValueChanged<TxnPlanCandidate?> onChanged;
  final DateTime? Function(DateTime afterMonth)? nextPlanMonth;
  final Future<List<TxnPlanCandidate>> Function(DateTime month)? loadPlanMonth;

  Future<void> _openPicker(BuildContext context) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final choice = await showLinkedPlanPicker(
      context,
      candidates: candidates,
      selectedNodeId: selected?.nodeId,
      now: now,
      nextPlanMonth: nextPlanMonth,
      loadPlanMonth: loadPlanMonth,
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
      onTap: () => unawaited(_openPicker(context)),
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

class _LinkedPlanPanel extends StatefulWidget {
  const _LinkedPlanPanel({
    required this.candidates,
    required this.selectedNodeId,
    required this.now,
    required this.showClear,
    required this.onSelected,
    required this.onClose,
    this.nextPlanMonth,
    this.loadPlanMonth,
  });

  final List<TxnPlanCandidate> candidates;
  final String? selectedNodeId;
  final DateTime now;
  final bool showClear;
  final ValueChanged<TxnPlanCandidate?> onSelected;
  final VoidCallback onClose;
  final DateTime? Function(DateTime afterMonth)? nextPlanMonth;
  final Future<List<TxnPlanCandidate>> Function(DateTime month)? loadPlanMonth;

  @override
  State<_LinkedPlanPanel> createState() => _LinkedPlanPanelState();
}

class _LinkedPlanPanelState extends State<_LinkedPlanPanel> {
  static const _loadThreshold = 48.0;

  final _scrollController = ScrollController();
  late LinkedPlanPager _pager;
  double _pullProgress = 0;
  bool _loadArmed = false;
  bool _thresholdHaptic = false;
  bool _loading = false;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    _pager = _pagerFor(widget.candidates);
  }

  @override
  void didUpdateWidget(covariant _LinkedPlanPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.candidates, widget.candidates)) {
      _pager = _pagerFor(widget.candidates);
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  LinkedPlanPager _pagerFor(
    List<TxnPlanCandidate> candidates, {
    DateTime? loadedThrough,
  }) => LinkedPlanPager(
    candidates: candidates,
    anchorDate: widget.now,
    now: widget.now,
    loadedThrough: loadedThrough ?? widget.now,
  );

  DateTime? get _nextMonth {
    final external = widget.nextPlanMonth?.call(_pager.loadedThrough);
    final materialized = _pager.nextMonth;
    if (external == null) return materialized;
    final month = _monthOf(external);
    if (materialized == null || month.isBefore(materialized)) return month;
    return materialized;
  }

  void _updatePull(ScrollMetrics metrics) {
    if (!_scrollController.hasClients) return;
    final excess = metrics.pixels - metrics.maxScrollExtent;
    final progress = (excess / _loadThreshold).clamp(0.0, 1.0);
    if ((progress - _pullProgress).abs() < 0.01) return;
    final armed = progress >= 1;
    setState(() {
      _pullProgress = progress;
      _loadArmed = armed;
      if (!armed) _thresholdHaptic = false;
    });
    if (armed && !_thresholdHaptic) {
      _thresholdHaptic = true;
      HapticFeedback.selectionClick();
    }
  }

  bool _onScrollNotification(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    if (notification is ScrollUpdateNotification &&
        notification.dragDetails != null) {
      _updatePull(notification.metrics);
    }
    if (notification is ScrollEndNotification) {
      final shouldLoad = _loadArmed;
      if (_pullProgress > 0 || _loadArmed) {
        setState(() {
          _pullProgress = 0;
          _loadArmed = false;
          _thresholdHaptic = false;
        });
      }
      if (shouldLoad) unawaited(_loadNext());
    }
    return false;
  }

  Future<void> _loadNext() async {
    if (_loading) return;
    final target = _nextMonth;
    if (target == null) return;
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final loader = widget.loadPlanMonth;
      final updated = loader == null ? widget.candidates : await loader(target);
      if (!mounted) return;
      final loadedThrough = target.isBefore(_pager.loadedThrough)
          ? _pager.loadedThrough
          : target;
      setState(() {
        _pager = _pagerFor(updated, loadedThrough: loadedThrough);
        _loading = false;
      });
      await HapticFeedback.lightImpact();
      if (!mounted) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scrollController.hasClients) return;
        unawaited(
          _scrollController.animateTo(
            _scrollController.position.maxScrollExtent,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
          ),
        );
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = '加载失败，请再上滑一次';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final visible = _pager.visible;
    final showClear = widget.showClear;
    final empty = visible.isEmpty && !showClear;
    final next = _nextMonth;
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
                  onPressed: widget.onClose,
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
                : NotificationListener<ScrollNotification>(
                    onNotification: _onScrollNotification,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        ListView.builder(
                          key: const ValueKey('linked-plan-options'),
                          controller: _scrollController,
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
                                onTap: () => widget.onSelected(null),
                              );
                            }
                            final candidate =
                                visible[index - (showClear ? 1 : 0)];
                            return _PlanOptionRow(
                              key: ValueKey(
                                'plan-node-option:${candidate.nodeId}',
                              ),
                              title: candidate.title,
                              subtitle: _candidateSubtitle(candidate),
                              icon:
                                  candidate.direction ==
                                      PlanBudgetDirection.inflow
                                  ? Icons.south_west_rounded
                                  : Icons.north_east_rounded,
                              selected:
                                  candidate.nodeId == widget.selectedNodeId,
                              onTap: () => widget.onSelected(candidate),
                            );
                          },
                        ),
                        if (_pullProgress > 0 || _loading)
                          Align(
                            alignment: Alignment.bottomCenter,
                            child: _LoadFeedback(
                              progress: _pullProgress,
                              armed: _loadArmed,
                              loading: _loading,
                              nextMonth: next,
                            ),
                          ),
                      ],
                    ),
                  ),
          ),
          _LoadFooter(
            nextMonth: next,
            loading: _loading,
            error: _loadError,
            hasRecurring: visible.any((candidate) => candidate.isRecurring),
          ),
        ],
      ),
    );
  }

  String _candidateSubtitle(TxnPlanCandidate candidate) {
    final direction = candidate.direction == PlanBudgetDirection.inflow
        ? '收入计划'
        : '支出计划';
    final tags = [
      if (candidate.isRecurring) '周期',
      if (candidate.isRecurring &&
          (candidate.periodEnd?.isBefore(
                DateTime(widget.now.year, widget.now.month, widget.now.day),
              ) ??
              false) &&
          candidate.settledCents < candidate.amountCents)
        '逾期',
      direction,
    ];
    return '${tags.join(' · ')}\n'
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

class _LoadFooter extends StatelessWidget {
  const _LoadFooter({
    required this.nextMonth,
    required this.loading,
    required this.error,
    required this.hasRecurring,
  });

  final DateTime? nextMonth;
  final bool loading;
  final String? error;
  final bool hasRecurring;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final message = switch ((loading, error, nextMonth)) {
      (true, _, final month?) => '正在加载 ${_monthText(month)}…',
      (_, final error?, _) => error,
      (_, _, final month?) => '上滑加载 ${_monthText(month)}',
      _ when hasRecurring => '已显示全部计划',
      _ => '已显示全部计划',
    };
    return Container(
      key: const ValueKey('linked-plan-load-more'),
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: colors.outlineVariant.withValues(alpha: 0.55)),
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (loading)
            const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 1.8),
            )
          else if (nextMonth != null)
            Icon(
              Icons.keyboard_arrow_up_rounded,
              size: 18,
              color: colors.primary,
            ),
          if (loading || nextMonth != null) const SizedBox(width: 4),
          Text(
            message,
            style: theme.textTheme.labelSmall?.copyWith(
              color: error != null ? colors.error : colors.onSurfaceVariant,
              fontWeight: nextMonth == null ? null : FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _LoadFeedback extends StatelessWidget {
  const _LoadFeedback({
    required this.progress,
    required this.armed,
    required this.loading,
    required this.nextMonth,
  });

  final double progress;
  final bool armed;
  final bool loading;
  final DateTime? nextMonth;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final shapes = context.ledgerShapes;
    final month = nextMonth == null ? '' : ' ${_monthText(nextMonth!)}';
    final label = loading
        ? '正在加载$month…'
        : armed
        ? '松手加载$month'
        : '继续上滑';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: AnimatedScale(
        scale: loading ? 1 : 0.92 + 0.08 * progress,
        duration: const Duration(milliseconds: 90),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surfaceContainerHighest.withValues(alpha: 0.96),
            borderRadius: shapes.circular(999),
            border: Border.all(color: colors.outlineVariant),
            boxShadow: [
              BoxShadow(
                color: colors.shadow.withValues(alpha: 0.12),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    value: loading ? null : progress,
                    strokeWidth: 2,
                    color: armed ? colors.primary : colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 7),
                Text(
                  label,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: armed ? colors.primary : colors.onSurfaceVariant,
                    fontWeight: FontWeight.w700,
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

String _monthText(DateTime value) => '${value.year}年${value.month}月';
