import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/txn_view_mode.dart';
import '../ledger_reveal.dart';
import '../theme/ledger_theme.dart';
import '../theme/page_themes.dart';
import '../txn_filter.dart';
import 'ledger_empty_state.dart';
import 'txn_day_section.dart';
import 'txn_edit_sheets.dart';
import 'txn_month_section.dart';
import './ledger_form_dialog.dart';

export '../../domain/model/txn_view_mode.dart';
export '../txn_filter.dart' show TxnFilter, TxnFilterController, TxnRangePreset;

/// 流水批量选择的可观察快照；底部批量托盘和顶栏据此同步。
final class TxnBatchSelection {
  const TxnBatchSelection({
    required this.count,
    required this.visibleCount,
    required this.allSelected,
    required this.busy,
  });

  static const empty = TxnBatchSelection(
    count: 0,
    visibleCount: 0,
    allSelected: false,
    busy: false,
  );

  final int count;
  final int visibleCount;
  final bool allSelected;
  final bool busy;
}

/// 流水视图：时间 / 平台 / 类目条件由顶栏玻璃弹窗提供，按自然日分组。
final class TxnsView extends StatefulWidget {
  const TxnsView({
    super.key,
    required this.view,
    required this.now,
    this.basis = StatsBasis.economic,
    this.header,
    this.contentTopInset = 0,
    this.footer,
    this.initialPreset = TxnRangePreset.all,
    this.filterController,
    this.initialMode = TxnViewMode.detail,
    this.showFilters = true,
    this.showMonthHeaders = true,
    this.accountTrackingEnabled = true,
    this.fixedRange,
    this.onShowAll,
    this.onTxnTap,
    this.onSetFlow,
    this.onMergeTap,
    this.onPathTap,
    this.rowActions,
    this.onAddTxn,
    this.onImport,
    this.reveal,
    this.onRevealDismiss,
    this.reconciliation,
    this.onReconciliationExit,
    this.onReconcileDrop,
    this.onReconcileDelete,
    this.batchMode = false,
    this.onBatchExit,
    this.onBatchSetFlow,
    this.onBatchLinkPlan,
    this.onBatchDelete,
    this.onBatchSelectionChanged,
    this.summaryView,
    this.onModeChanged,
    this.scrollController,
    this.visibleDays,
    this.onLoadMore,
  });

  final LedgerView view;

  /// 由组合根注入，保证「本月 / 近 90 天」在测试里可复现。
  final DateTime now;

  /// 账本合计口径；账户详情页自己的合计不受影响。
  final StatsBasis basis;

  /// 列表顶部的固定内容，例如首页的总资产卡片。
  final Widget? header;

  /// 顶栏改为透明浮层后，首屏内容需要额外让出的高度。
  final double contentTopInset;

  /// 列表末尾的附加信息，例如调试用的 op 记录与数据目录。
  final Widget? footer;

  /// 初始区间；首页嵌的小视图用「本月」，完整流水页保持「全部」。
  final TxnRangePreset initialPreset;

  /// 明细与汇总共用的筛选状态；为空时视图自己创建并在销毁时释放。
  /// 完整流水页由宿主传入，供顶栏筛选弹窗修改同一份条件。
  final TxnFilterController? filterController;

  /// 上次停留的形态；由界面偏好持久化，下次打开仍是这个视图。
  final TxnViewMode initialMode;

  /// 是否显示当前筛选摘要与空态里的清除入口；首页的月视图隐藏它们，
  /// 保持干净。隐藏时行内仍然保留「疑似同一笔」等可操作标记。
  final bool showFilters;

  /// 首页这类固定区间视图是否保留月份分组头。
  /// 今日 / 本月只按日呈现，季度 / 年可先看月份再看每一天。
  final bool showMonthHeaders;

  /// 关闭账户功能时，流水行不再展示账户名与账户未读状态。
  final bool accountTrackingEnabled;

  /// 由宿主直接给定的区间；设置后忽略内部预设筛选。
  final DateTimeRange? fixedRange;

  /// 「没有流水」空态里点「看全部」时的回调；提供后替代本视图内部的
  /// 重置（首页用它跳到完整流水页）。为空且 [showFilters] 为 false 时
  /// 隐藏该按钮，避免用户切到无法切回的区间。
  final VoidCallback? onShowAll;

  /// 点一行流水时交给调用方查看详情；为空时行不可点。
  final void Function(Txn txn)? onTxnTap;

  /// 行内「修改状态」菜单选中后回调；为空时不显示菜单。
  final void Function(Txn txn, FlowKind flow)? onSetFlow;

  /// 点「疑似同一笔」时把整组候选交给调用方。
  final void Function(List<Txn> candidates)? onMergeTap;

  /// 点「路径待确认」时把整组候选路径交给调用方。
  final void Function(List<List<String>> candidatePaths)? onPathTap;

  /// 流水行的直接操作：点 icon 改类型、点金额改金额、长按待收/周期/删除。
  final TxnRowActions? rowActions;

  final VoidCallback? onAddTxn;
  final VoidCallback? onImport;

  /// 导入历史「去对账」：定位到这批流水所在的最新一天并临时高亮。
  final LedgerReveal? reveal;

  /// 高亮结束（超时、手动滚动或筛选）时通知调用方清掉请求。
  final VoidCallback? onRevealDismiss;

  /// 当前正在处理的导入对账待办；非空时进入对账模式。
  final ReconciliationTodo? reconciliation;

  /// 左上角退出对账。
  final VoidCallback? onReconciliationExit;

  /// 对账拖拽：把待对账行拖到另一条流水上合并。
  final void Function(String draggedId, String targetId)? onReconcileDrop;

  /// 对账拖拽：把待对账行拖到左右边缘删除。
  final void Function(String draggedId)? onReconcileDelete;

  /// 右上角工具栏启动的批量模式。
  final bool batchMode;
  final VoidCallback? onBatchExit;
  final Future<void> Function(Set<String> ids, FlowKind flow)? onBatchSetFlow;
  final Future<int?> Function(Set<String> ids)? onBatchLinkPlan;
  final Future<void> Function(Set<String> ids)? onBatchDelete;

  /// 选择数量与“当前结果是否已全选”变化时通知宿主，供玻璃顶栏和底部
  /// 批量托盘共用；选择本身仍只有这一份状态。
  final ValueChanged<TxnBatchSelection>? onBatchSelectionChanged;

  /// 汇总视图；非空时支持明细 / 汇总两种形态，切换入口由宿主顶栏提供。
  /// 首页嵌的小视图不传，保持纯明细。
  final Widget? summaryView;

  /// 切换明细 / 汇总时通知宿主，便于顶栏与托盘按钮跟着换工具。
  final ValueChanged<TxnViewMode>? onModeChanged;

  /// 宿主统一持有页面滚动位置；未传入时视图自行创建。
  final ScrollController? scrollController;

  /// 按日分组后先露出的最近天数；null 表示全部。
  ///
  /// 首页用它做「上拉松手加载更多」：配 [onLoadMore] 一起用，
  /// 到达底部还有更早的流水时显示提示。
  final int? visibleDays;

  /// 列表拉到底后继续上拉并松手时回调，用来把 [visibleDays] 放大。
  final VoidCallback? onLoadMore;

  @override
  State<TxnsView> createState() => TxnsViewState();
}

class TxnsViewState extends State<TxnsView> {
  late TxnFilterController _filterController;
  late bool _ownsFilterController;
  bool _mutatingFilterFromView = false;
  TxnViewMode _mode = TxnViewMode.detail;
  final Set<DateTime> _collapsedMonths = {};
  late ScrollController _scroll;
  late bool _ownsScrollController;

  /// 去对账的目标日与高亮 id；目标日挂在 GlobalKey 上，方便滚到那里。
  DateTime? _revealDay;
  GlobalKey? _revealDayKey;
  GlobalKey? _reconcileRowKey;
  Set<String> _highlightIds = const {};
  bool _revealScrolling = false;
  bool _batchBusy = false;
  Set<String> _batchSelected = {};
  Set<String> _batchVisibleIds = {};
  String? _lastBatchSelectionSignature;

  static const _reconciliationBannerExtent = 64.0;

  ReconciliationTodo? _reconcile;
  bool _reconcileDragging = false;
  List<ReconciliationRow> _reconcileRows = const [];
  int _reconcileIndex = 0;
  String? _reconcileCurrentId;
  String? _reconcileSignature;

  bool get _reconciling => _reconcile != null;

  double _loadMorePull = 0;
  bool _hasMoreDays = false;
  static const _loadMorePullThreshold = 48.0;

  @override
  void initState() {
    super.initState();
    _attachScrollController();
    _attachFilterController();
    _mode = widget.initialMode;
    // 被外层 TabBarView 回收后重建时，宿主的形态记录也要跟着复位。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onModeChanged?.call(_mode);
    });
    final reveal = widget.reveal;
    if (reveal != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _applyReveal(reveal));
    }
    final reconciliation = widget.reconciliation;
    if (reconciliation != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _applyReconciliation(reconciliation),
      );
    }
  }

  @override
  void didUpdateWidget(TxnsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.filterController, oldWidget.filterController)) {
      _filterController.removeListener(_onFilterChanged);
      if (_ownsFilterController) _filterController.dispose();
      _attachFilterController();
    }
    if (!identical(widget.scrollController, oldWidget.scrollController)) {
      if (_ownsScrollController) _scroll.dispose();
      _attachScrollController();
    }
    if (!widget.batchMode && oldWidget.batchMode) {
      _batchSelected = {};
      _scheduleBatchSelectionUpdate();
    }
    if (widget.initialMode != oldWidget.initialMode &&
        widget.initialMode != _mode) {
      setState(() => _mode = widget.initialMode);
    }
    final reconciliation = widget.reconciliation;
    final signature = reconciliation == null
        ? null
        : '${reconciliation.id}|${reconciliation.rows.map((row) => row.txnId).join(',')}';
    if (signature != _reconcileSignature) {
      if (reconciliation == null) {
        final completed = _reconcile;
        final wasReconciling = _reconciling;
        _reconcile = null;
        _reconcileRows = const [];
        _reconcileIndex = 0;
        _reconcileCurrentId = null;
        _reconcileSignature = null;
        _highlightIds = const {};
        _revealDay = null;
        _revealDayKey = null;
        _reconcileRowKey = null;
        if (wasReconciling && completed != null && completed.totalCount > 0) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            widget.onReconciliationExit?.call();
            _showReconciliationDone(completed.totalCount);
          });
        }
      } else {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _applyReconciliation(reconciliation),
        );
      }
    }
    if (identical(widget.reveal, oldWidget.reveal)) return;
    final reveal = widget.reveal;
    if (reveal == null) {
      _revealDay = null;
      _revealDayKey = null;
      if (!_reconciling) _highlightIds = const {};
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _applyReveal(reveal));
  }

  @override
  void dispose() {
    _filterController.removeListener(_onFilterChanged);
    if (_ownsFilterController) _filterController.dispose();
    if (_ownsScrollController) _scroll.dispose();
    super.dispose();
  }

  void _attachFilterController() {
    final external = widget.filterController;
    _ownsFilterController = external == null;
    _filterController =
        external ??
        TxnFilterController(
          initialFilter: TxnFilter(preset: widget.initialPreset),
        );
    _filterController.addListener(_onFilterChanged);
  }

  void _onFilterChanged() {
    if (!_mutatingFilterFromView) _dismissReveal();
    if (mounted) setState(() {});
  }

  void _mutateFilter(VoidCallback change) {
    _mutatingFilterFromView = true;
    try {
      change();
    } finally {
      _mutatingFilterFromView = false;
    }
  }

  void _attachScrollController() {
    _ownsScrollController = widget.scrollController == null;
    _scroll = widget.scrollController ?? ScrollController();
  }

  void _toggleMonth(DateTime month) {
    _dismissReveal();
    setState(() {
      if (!_collapsedMonths.remove(month)) _collapsedMonths.add(month);
    });
  }

  /// 清掉筛选状态，落到这批流水最新的一天，并安排滚动。
  void _applyReveal(LedgerReveal request) {
    if (!mounted) return;
    if (request.txnIds.isEmpty) {
      final day = request.day;
      if (day == null) {
        widget.onRevealDismiss?.call();
        return;
      }
      final date = DateTime(day.year, day.month, day.day);
      _mutateFilter(
        () => _filterController.replace(
          TxnFilter(
            preset: TxnRangePreset.custom,
            customRange: DateTimeRange(start: date, end: date),
          ),
        ),
      );
      setState(() {
        _mode = TxnViewMode.detail;
        _collapsedMonths.remove(DateTime(date.year, date.month));
        _highlightIds = const {};
        _revealDay = date;
        _revealDayKey = null;
      });
      widget.onModeChanged?.call(TxnViewMode.detail);
      return;
    }
    final byId = {for (final txn in widget.view.txnsOf()) txn.id: txn};
    final found = [for (final id in request.txnIds) ?byId[id]];
    if (found.isEmpty) {
      widget.onRevealDismiss?.call();
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(const SnackBar(content: Text('这批流水已不在账本里')));
      return;
    }
    final days = found.map((txn) {
      final at = txn.occurredAt;
      return DateTime(at.year, at.month, at.day);
    });
    final day = days.reduce((a, b) => a.isAfter(b) ? a : b);
    // 会挡住这批流水的筛选全部清掉。
    _mutateFilter(() => _filterController.replace(const TxnFilter()));
    setState(() {
      _mode = TxnViewMode.detail;
      _collapsedMonths.remove(DateTime(day.year, day.month));
      _highlightIds = {for (final txn in found) txn.id};
      _revealDay = day;
      _revealDayKey = GlobalKey();
    });
    widget.onModeChanged?.call(TxnViewMode.detail);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_scrollToReveal());
    });
  }

  void _applyReconciliation(ReconciliationTodo todo) {
    if (!mounted) return;
    final byId = {for (final txn in widget.view.txnsOf()) txn.id: txn};
    final ordered =
        [
          for (final row in todo.rows)
            if (byId.containsKey(row.txnId)) row,
        ]..sort(
          (a, b) =>
              byId[b.txnId]!.occurredAt.compareTo(byId[a.txnId]!.occurredAt),
        );
    if (ordered.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onReconciliationExit?.call();
      });
      return;
    }
    final keepId = _reconcileCurrentId;
    var index = keepId == null
        ? 0
        : ordered.indexWhere((row) => row.txnId == keepId);
    if (index < 0) index = 0;
    final current = byId[ordered[index].txnId]!;
    final day = DateTime(
      current.occurredAt.year,
      current.occurredAt.month,
      current.occurredAt.day,
    );
    _mutateFilter(() => _filterController.replace(const TxnFilter()));
    setState(() {
      _mode = TxnViewMode.detail;
      _reconcile = todo;
      _reconcileRows = ordered;
      _reconcileIndex = index;
      _reconcileCurrentId = current.id;
      _reconcileSignature =
          '${todo.id}|${todo.rows.map((row) => row.txnId).join(',')}';
      _collapsedMonths.remove(DateTime(day.year, day.month));
      _revealDay = day;
      _revealDayKey = GlobalKey();
      _reconcileRowKey = GlobalKey();
      _highlightIds = {for (final row in ordered) row.txnId};
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_scrollToReveal());
    });
  }

  void _stepReconciliation(int delta) {
    if (!_reconciling) return;
    final next = _reconcileIndex + delta;
    if (next < 0 || next >= _reconcileRows.length) return;
    final byId = {for (final txn in widget.view.txnsOf()) txn.id: txn};
    final current = byId[_reconcileRows[next].txnId];
    if (current == null) return;
    final day = DateTime(
      current.occurredAt.year,
      current.occurredAt.month,
      current.occurredAt.day,
    );
    setState(() {
      _reconcileIndex = next;
      _reconcileCurrentId = current.id;
      _revealDay = day;
      _revealDayKey = GlobalKey();
      _reconcileRowKey = GlobalKey();
      _collapsedMonths.remove(DateTime(day.year, day.month));
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_scrollToReveal());
    });
  }

  Future<void> _requestExitReconciliation() async {
    if (!_reconciling) return;
    final remaining = _reconcileRows.length;
    if (remaining == 0) {
      final total = _reconcile?.totalCount ?? 0;
      _exitReconciliation();
      if (total > 0 && mounted) _showReconciliationDone(total);
      return;
    }
    final leave = await showLedgerDialog<bool>(
      context: context,
      builder: (context) => LedgerFormDialog(
        title: Text('还有 $remaining 条未对账'),
        confirmLabel: '退出',
        onConfirm: () => Navigator.of(context).pop(true),
        cancelLabel: '继续处理',
        child: const Text('退出后这些流水仍留在待办里，可以稍后再处理。'),
      ),
    );
    if (leave == true && mounted) _exitReconciliation();
  }

  void _showReconciliationDone(int total) {
    if (!mounted) return;
    showLedgerDialog<void>(
      context: context,
      builder: (context) => LedgerFormDialog(
        title: const Text('对账完成'),
        confirmLabel: '完成',
        showCancel: false,
        onConfirm: () => Navigator.of(context).pop(),
        child: Text('这批账单的 $total 条待对账已全部处理。'),
      ),
    );
  }

  void _exitReconciliation() {
    setState(() {
      _reconcile = null;
      _reconcileRows = const [];
      _reconcileIndex = 0;
      _reconcileCurrentId = null;
      _reconcileSignature = null;
      _highlightIds = const {};
      _revealDay = null;
      _revealDayKey = null;
      _reconcileRowKey = null;
    });
    widget.onReconciliationExit?.call();
  }

  void _onReconcileTxnTap(Txn txn) {
    if (_reconciling) {
      final rowIndex = _reconcileRows.indexWhere((row) => row.txnId == txn.id);
      if (rowIndex >= 0) {
        final row = _reconcileRows[rowIndex];
        if (row.candidateTxnIds.isNotEmpty) {
          final byId = {for (final item in widget.view.txnsOf()) item.id: item};
          final candidates = [
            txn,
            for (final id in row.candidateTxnIds)
              if (byId[id] != null) byId[id]!,
          ];
          if (candidates.length >= 2) {
            widget.onMergeTap?.call(candidates);
            return;
          }
        }
      }
    }
    widget.onTxnTap?.call(txn);
  }

  /// 目标日在当前视口里的内容偏移；日期还没量出尺寸时返回 null。
  double? _revealTargetOffset(GlobalKey key) {
    if (!_scroll.hasClients) return null;
    final position = _scroll.position;
    if (!position.hasContentDimensions) return null;
    final targetContext = key.currentContext;
    if (targetContext == null || !targetContext.mounted) return null;
    final targetBox = targetContext.findRenderObject();
    final originBox = context.findRenderObject();
    if (targetBox is! RenderBox ||
        !targetBox.attached ||
        !targetBox.hasSize ||
        originBox is! RenderBox ||
        !originBox.attached) {
      return null;
    }
    final offsetInViewport = targetBox
        .localToGlobal(Offset.zero, ancestor: originBox)
        .dy;
    // 月份标题是 pinned 的，把日期头留在标题下面；对账条也会盖住顶部。
    final banner = _reconciling ? _reconciliationBannerExtent : 0.0;
    return (position.pixels +
            offsetInViewport -
            txnMonthHeaderExtent(targetContext) -
            banner)
        .clamp(position.minScrollExtent, position.maxScrollExtent);
  }

  /// 定位期间整份列表是非懒构建，目标日的尺寸与位置都是准的；
  /// 日期还没量出尺寸时先翻一屏，不依赖视口对未布局月份的高度估算。
  Future<void> _scrollToReveal({int retry = 0}) async {
    final key = _reconciling
        ? (_reconcileRowKey ?? _revealDayKey)
        : _revealDayKey;
    if (key == null || !mounted) return;
    if (!_scroll.hasClients) {
      // 从别的页签切回来时，滚动视图可能还没挂上；等下一帧再试。
      if (retry < 20) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          unawaited(_scrollToReveal(retry: retry + 1));
        });
      }
      return;
    }
    _revealScrolling = true;
    try {
      for (var attempt = 0; attempt < 20; attempt++) {
        if (!mounted || !_scroll.hasClients) return;
        final next = _revealTargetOffset(key);
        if (next != null) {
          if ((next - _scroll.offset).abs() < 1) return;
          await _scroll.animateTo(
            next,
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOut,
          );
          return;
        }

        final position = _scroll.position;
        if (!position.hasContentDimensions) return;
        final step = (position.pixels + position.viewportDimension * 0.85)
            .clamp(position.minScrollExtent, position.maxScrollExtent);
        if ((step - position.pixels).abs() < 1) return;
        _scroll.jumpTo(step);
        await WidgetsBinding.instance.endOfFrame;
      }
    } finally {
      _revealScrolling = false;
    }
  }

  void _dismissReveal() {
    if (_highlightIds.isEmpty || _reconciling) return;
    widget.onRevealDismiss?.call();
  }

  bool _onUserScroll(UserScrollNotification notification) {
    if (!_revealScrolling) _dismissReveal();
    return false;
  }

  static bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  /// 明细与汇总共用的筛选条件；宿主只维护这一份。
  TxnFilter get _filter => _filterController.filter;

  void _resetFilters() {
    _dismissReveal();
    _mutateFilter(_filterController.reset);
  }

  /// 托盘在汇总态提供的时间快切：全部 → 本月 → 上月 → 近 90 天。
  void cycleTimePreset() {
    const order = [
      TxnRangePreset.all,
      TxnRangePreset.thisMonth,
      TxnRangePreset.lastMonth,
      TxnRangePreset.recent90,
    ];
    final index = order.indexOf(_filter.preset);
    final next = order[(index < 0 ? 0 : index + 1) % order.length];
    _dismissReveal();
    _mutateFilter(() => _filterController.setPreset(next));
  }

  /// 宿主顶栏触发的形态切换；对账进行中保持明细，避免对账条被藏住。
  void setMode(TxnViewMode next) {
    if (_reconciling) next = TxnViewMode.detail;
    if (next == _mode) return;
    setState(() => _mode = next);
    widget.onModeChanged?.call(next);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final filter = _filter;
    final fixed = widget.fixedRange;
    final filtered = widget.view.txnsOf()
        .where(
          (txn) =>
              !txn.needsAmountChoice &&
              filter.matches(txn, widget.view.categories, now: widget.now) &&
              (fixed == null ||
                  (!txn.occurredAt.isBefore(fixed.start) &&
                      !txn.occurredAt.isAfter(fixed.end))),
        )
        .toList();
    _syncBatchContext(filtered);

    final income = filtered.fold<int>(
      0,
      (sum, txn) => sum + txn.countedIncomeCentsUnder(widget.basis),
    );
    final expense = filtered.fold<int>(
      0,
      (sum, txn) => sum + txn.countedExpenseCentsUnder(widget.basis),
    );
    final unreadCount = widget.accountTrackingEnabled
        ? filtered.where((txn) => txn.isAccountUnread).length
        : 0;

    final accountNames = {
      if (widget.accountTrackingEnabled)
        for (final account in widget.view.accounts)
          account.id: account.displayName,
    };

    /// 疑似同一笔的候选组：组内每条流水都挂同一个 chip。
    final txnsById = {for (final txn in widget.view.txnsOf()) txn.id: txn};
    final mergeGroups = <String, List<Txn>>{};
    for (final item in widget.view.pending) {
      if (item.kind != PendingKind.mergeCandidate) continue;
      final members = <Txn>[];
      for (final id in item.candidateTxnIds) {
        final txn = txnsById[id];
        if (txn != null) members.add(txn);
      }
      if (members.length < 2) continue;
      for (final member in members) {
        mergeGroups[member.id] = members;
      }
    }

    /// 路径候选：候选里出现过的每条流水都挂同一个 chip。
    final pathGroups = <String, List<List<String>>>{};
    for (final item in widget.view.pending) {
      if (item.kind != PendingKind.pathCandidate) continue;
      for (final path in item.candidatePaths) {
        for (final id in path) {
          pathGroups[id] = item.candidatePaths;
        }
      }
    }

    /// 已配对的转账组折叠成一行；还挂着待确认 chip 的组先不折叠，
    /// 避免把「疑似同一笔」「路径待确认」藏起来。
    final rawGroupByTxn = <String, TransferGroup>{};
    for (final group
        in widget.accountTrackingEnabled
            ? widget.view.groups
            : const <TransferGroup>[]) {
      // 用户把某一侧的收支改掉后，这组已经不是资金转移，
      // 拆回独立流水显示，避免另一侧还挂着「资金转移」。
      final stillTransfer = group.txnIds.every(
        (id) => txnsById[id]?.flow == FlowKind.transfer,
      );
      if (!stillTransfer) continue;
      for (final id in group.txnIds) {
        rawGroupByTxn[id] = group;
      }
    }
    final blockedGroupIds = <String>{};
    for (final entry in rawGroupByTxn.entries) {
      if ((mergeGroups[entry.key]?.isNotEmpty ?? false) ||
          (pathGroups[entry.key]?.isNotEmpty ?? false)) {
        blockedGroupIds.add(entry.value.id);
      }
    }
    final transferGroups = <String, TransferGroup>{
      for (final entry in rawGroupByTxn.entries)
        if (!blockedGroupIds.contains(entry.value.id)) entry.key: entry.value,
    };

    /// 退款对：原支出与退款到账两条都在当前列表时才折叠。微信转账退款由
    /// 状态机给出，账单退款由单号前缀在派生层关联。
    final refundPairs = <String, List<String>>{
      for (final link in widget.view.wechatTransferInbox.refunds)
        link.originalTxnId: [link.originalTxnId, link.refundTxnId],
      for (final link in widget.view.refundLinks)
        link.originalTxnId: [link.originalTxnId, link.refundTxnId],
    };

    final allMonths = groupTxnsByMonth(filtered);
    final visibleDayLimit = widget.visibleDays;
    var months = allMonths;
    var hasMoreDays = false;
    final totalDayCount = allMonths.fold<int>(
      0,
      (sum, month) => sum + month.days.length,
    );
    if (visibleDayLimit != null && totalDayCount > visibleDayLimit) {
      hasMoreDays = true;
      var remaining = visibleDayLimit;
      final kept = <TxnMonth>[];
      for (final month in allMonths) {
        if (remaining <= 0) break;
        final days = month.days.take(remaining).toList();
        remaining -= days.length;
        kept.add((
          month: month.month,
          days: days,
          txns: [for (final day in days) ...day.txns],
        ));
      }
      months = kept;
    }
    _hasMoreDays = hasMoreDays;
    final shownCount = months.fold(
      0,
      (sum, month) =>
          sum +
          displayTxnEntries(
            month.txns,
            transferGroups,
            refundPairs: refundPairs,
          ).length,
    );

    /// 定位期间改成非懒构建：懒列表没量过的月份只能按估算高度算偏移，
    /// 会落不到目标日。定位结束后换回懒列表，布局高度完全一致。
    final revealEager = _revealDay != null;

    Widget daySection(TxnDay entry) {
      final isRevealDay =
          _revealDay != null && _sameDay(entry.day, _revealDay!);
      return TxnDaySection(
        key: isRevealDay ? _revealDayKey : ValueKey(entry.day),
        day: entry.day,
        txns: entry.txns,
        basis: widget.basis,
        accountNames: accountNames,
        categories: widget.view.categories,
        showAccountName: widget.accountTrackingEnabled,
        mergeGroups: mergeGroups,
        pathGroups: pathGroups,
        transferGroups: transferGroups,
        refundPairs: refundPairs,
        highlightIds: _highlightIds,
        onTxnTap: _reconciling ? _onReconcileTxnTap : widget.onTxnTap,
        currentTxnId: _reconcileCurrentId,
        currentRowKey: _reconcileRowKey,
        reconcileDraggableIds: _reconciling ? _highlightIds : const {},
        onReconcileDrop: widget.onReconcileDrop,
        onReconcileDragStart: (_) => setState(() => _reconcileDragging = true),
        onReconcileDragUpdate: _autoScrollDuringDrag,
        onReconcileDragEnd: () => setState(() => _reconcileDragging = false),
        onMergeTap: widget.onMergeTap,
        onPathTap: widget.onPathTap,
        onSetFlow: widget.onSetFlow,
        rowActions: _reconciling ? null : widget.rowActions,
        batchMode: widget.batchMode && !_reconciling,
        selectedTxnIds: _batchSelected,
        onBatchSelect: widget.batchMode
            ? (id) => _toggleBatchSelection(id)
            : null,
      );
    }

    final scrollView = NotificationListener<ScrollNotification>(
      onNotification: _onLoadMoreScroll,
      child:
      NotificationListener<UserScrollNotification>(
      onNotification: _onUserScroll,
      child: CustomScrollView(
        controller: _scroll,
        slivers: [
          if (widget.contentTopInset > 0)
            SliverToBoxAdapter(child: SizedBox(height: widget.contentTopInset)),
          if (widget.header != null) SliverToBoxAdapter(child: widget.header),
          if (widget.showFilters)
            SliverToBoxAdapter(
              child: _filterMeta(
                context,
                theme,
                filter: filter,
                count: shownCount,
                income: income,
                expense: expense,
                unreadCount: unreadCount,
              ),
            ),
          if (months.isEmpty)
            SliverToBoxAdapter(
              child: _EmptyTxns(
                hasAny: widget.view.txnsOf().any((txn) => !txn.needsAmountChoice),
                onAddTxn: widget.onAddTxn,
                onImport: widget.onImport,
                onShowAll: widget.showFilters
                    ? _resetFilters
                    : widget.onShowAll,
              ),
            )
          else if (!widget.showMonthHeaders)
            if (revealEager)
              SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final month in months)
                      for (final entry in month.days) daySection(entry),
                  ],
                ),
              )
            else
              SliverList.builder(
                itemCount: months.fold<int>(0, (sum, m) => sum + m.days.length),
                itemBuilder: (context, index) {
                  var remaining = index;
                  for (final month in months) {
                    if (remaining < month.days.length) {
                      return daySection(month.days[remaining]);
                    }
                    remaining -= month.days.length;
                  }
                  throw StateError('unreachable');
                },
              )
          else
            for (final month in months) ...[
              SliverPersistentHeader(
                pinned: true,
                delegate: TxnMonthHeaderDelegate(
                  extent: txnMonthHeaderExtent(context),
                  child: TxnMonthHeader(
                    key: ValueKey(
                      'txn-month-header-${month.month.year}-${month.month.month}',
                    ),
                    month: month.month,
                    totals: txnTotals(month.txns, basis: widget.basis),
                    dayCount: month.days.length,
                    txnCount: displayTxnEntries(
                      month.txns,
                      transferGroups,
                    ).length,
                    expanded: !_collapsedMonths.contains(month.month),
                    onTap: () => _toggleMonth(month.month),
                  ),
                ),
              ),
              if (!_collapsedMonths.contains(month.month))
                if (revealEager)
                  SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final entry in month.days) daySection(entry),
                      ],
                    ),
                  )
                else
                  SliverList.builder(
                    itemCount: month.days.length,
                    itemBuilder: (context, index) =>
                        daySection(month.days[index]),
                  ),
            ],
          if (hasMoreDays)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Center(
                  child: Text(
                    '上拉加载更多',
                    key: const ValueKey('txn-load-more-hint'),
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
          if (widget.footer != null) SliverToBoxAdapter(child: widget.footer),
          SliverToBoxAdapter(child: SizedBox(height: _reconciling ? 88 : 24)),
        ],
      ),
    ),
    );
    // 汇总视图存在时提供「明细 / 汇总」切换；两侧都用 Offstage 保活，
    // 来回切换不丢筛选与报表周期。
    final summaryView = widget.summaryView;
    // 对账进行中锁定明细形态：对账条与拖拽合并都只对列表生效。
    final showSummary =
        summaryView != null && _mode == TxnViewMode.summary && !_reconciling;
    Widget body = scrollView;
    if (summaryView != null) {
      body = Stack(
        children: [
          Positioned.fill(
            child: Offstage(offstage: showSummary, child: scrollView),
          ),
          Positioned.fill(
            child: Offstage(offstage: !showSummary, child: summaryView),
          ),
        ],
      );
    }
    final content = Stack(
      children: [
        Positioned.fill(child: body),
        if (!showSummary && _reconciling) ...[
          Positioned(
            top: widget.contentTopInset,
            left: 0,
            right: 0,
            child: _reconciliationHeader(context),
          ),
          if (_reconcileDragging && widget.onReconcileDelete != null) ...[
            Positioned(
              left: 0,
              top: widget.contentTopInset + _reconciliationBannerExtent,
              bottom: 72,
              width: 56,
              child: _deleteZone(context, left: true),
            ),
            Positioned(
              right: 0,
              top: widget.contentTopInset + _reconciliationBannerExtent,
              bottom: 72,
              width: 56,
              child: _deleteZone(context, left: false),
            ),
          ],
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: _reconciliationBar(context),
          ),
        ],
      ],
    );
    // 筛选条件挂在子树上一份：明细与汇总报表读取同一份状态，切换视图时
    // 不会各自丢条件。
    return TxnFilterScope(
      filter: filter,
      now: widget.now,
      categories: widget.view.categories,
      child: content,
    );
  }

  /// 拉到底后继续上拉、松手时触发加载更早的流水；不到阈值不触发。
  bool _onLoadMoreScroll(ScrollNotification notification) {
    if (widget.onLoadMore == null || !_hasMoreDays) return false;
    final metrics = notification.metrics;
    if (metrics.axis != Axis.vertical) return false;
    if (notification is ScrollUpdateNotification) {
      final over = metrics.pixels - metrics.maxScrollExtent;
      if (notification.dragDetails != null && over > 0) {
        _loadMorePull = math.max(_loadMorePull, over);
      }
    } else if (notification is OverscrollNotification) {
      if (notification.dragDetails != null && notification.overscroll > 0) {
        _loadMorePull += notification.overscroll;
      }
    } else if (notification is ScrollEndNotification) {
      final armed = _loadMorePull >= _loadMorePullThreshold;
      _loadMorePull = 0;
      if (armed) widget.onLoadMore?.call();
    }
    return false;
  }

  void _autoScrollDuringDrag(Offset globalPosition) {
    if (!_scroll.hasClients) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final local = box.globalToLocal(globalPosition);
    const edge = 72.0;
    final position = _scroll.position;
    if (local.dy < edge) {
      _scroll.jumpTo(
        (position.pixels - 14).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        ),
      );
    } else if (local.dy > box.size.height - edge) {
      _scroll.jumpTo(
        (position.pixels + 14).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        ),
      );
    }
  }

  Widget _deleteZone(BuildContext context, {required bool left}) {
    final colors = Theme.of(context).colorScheme;
    return DragTarget<String>(
      onWillAcceptWithDetails: (_) => widget.onReconcileDelete != null,
      onAcceptWithDetails: (details) =>
          widget.onReconcileDelete?.call(details.data),
      builder: (context, candidates, rejected) {
        final active = candidates.isNotEmpty;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          alignment: left ? Alignment.centerLeft : Alignment.centerRight,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: left ? Alignment.centerLeft : Alignment.centerRight,
              end: left ? Alignment.centerRight : Alignment.centerLeft,
              colors: [
                colors.error.withValues(alpha: active ? 0.32 : 0.08),
                colors.error.withValues(alpha: 0),
              ],
            ),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Icon(
            Icons.delete_outline,
            size: 26,
            color: active ? colors.error : colors.onSurfaceVariant,
          ),
        );
      },
    );
  }

  Widget _reconciliationHeader(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final total = _reconcile?.totalCount ?? _reconcileRows.length;
    final remaining = _reconcileRows.length;
    final done = total > remaining ? total - remaining : 0;
    final progress = total > 0 ? done / total : 0.0;
    return Material(
      key: const ValueKey('reconcile-progress'),
      elevation: 3,
      color: colors.surfaceContainerHigh,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 16, 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                IconButton(
                  key: const ValueKey('reconcile-exit'),
                  tooltip: '退出对账',
                  onPressed: _requestExitReconciliation,
                  icon: const Icon(Icons.close, size: 20),
                ),
                Text('对账进度', style: Theme.of(context).textTheme.labelMedium),
                const Spacer(),
                Text(
                  '已处理 $done / $total',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ],
            ),
            ClipRRect(
              borderRadius: context.ledgerShapes.circular(2),
              child: LinearProgressIndicator(value: progress, minHeight: 3),
            ),
          ],
        ),
      ),
    );
  }

  Widget _reconciliationBar(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final hasPrev = _reconcileIndex > 0;
    final hasNext = _reconcileIndex < _reconcileRows.length - 1;
    final total = _reconcileRows.length;
    return SafeArea(
      top: false,
      child: Material(
        elevation: 8,
        color: colors.surfaceContainerHigh,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
          child: Row(
            children: [
              if (hasPrev)
                TextButton.icon(
                  key: const ValueKey('reconcile-prev'),
                  onPressed: () => _stepReconciliation(-1),
                  icon: const Icon(Icons.chevron_left, size: 18),
                  label: const Text('上一条'),
                )
              else
                const SizedBox(width: 96),
              Expanded(
                child: Text(
                  '待对账 ${_reconcileIndex + 1} / $total',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.labelMedium,
                ),
              ),
              if (hasNext)
                FilledButton.icon(
                  key: const ValueKey('reconcile-next'),
                  onPressed: () => _stepReconciliation(1),
                  icon: const Icon(Icons.chevron_right, size: 18),
                  label: const Text('下一条'),
                )
              else
                const SizedBox(width: 96),
            ],
          ),
        ),
      ),
    );
  }

  void _syncBatchContext(List<Txn> filtered) {
    _batchVisibleIds = {for (final txn in filtered) txn.id};
    _scheduleBatchSelectionUpdate();
  }

  void _scheduleBatchSelectionUpdate() {
    final visibleSelected = _batchVisibleIds.where(_batchSelected.contains);
    final allSelected =
        _batchVisibleIds.isNotEmpty &&
        visibleSelected.length == _batchVisibleIds.length;
    final signature =
        '${_batchSelected.length}|${_batchVisibleIds.length}|$allSelected|$_batchBusy';
    if (signature == _lastBatchSelectionSignature) return;
    _lastBatchSelectionSignature = signature;
    final selection = TxnBatchSelection(
      count: _batchSelected.length,
      visibleCount: _batchVisibleIds.length,
      allSelected: allSelected,
      busy: _batchBusy,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.onBatchSelectionChanged?.call(selection);
    });
  }

  void _toggleBatchSelection(String id) {
    setState(() {
      if (!_batchSelected.add(id)) _batchSelected.remove(id);
    });
    _scheduleBatchSelectionUpdate();
  }

  void toggleBatchAll() {
    if (!widget.batchMode || _batchBusy) return;
    final allSelected =
        _batchVisibleIds.isNotEmpty &&
        _batchVisibleIds.every(_batchSelected.contains);
    setState(() {
      if (allSelected) {
        _batchSelected.removeAll(_batchVisibleIds);
      } else {
        _batchSelected.addAll(_batchVisibleIds);
      }
    });
    _scheduleBatchSelectionUpdate();
  }

  Future<void> showBatchFlow() => _setBatchFlow();

  Future<void> linkBatchToPlan() => _linkBatchToPlan();

  Future<void> deleteBatch() => _deleteBatch();

  Future<void> _setBatchFlow() async {
    if (_batchSelected.isEmpty || _batchBusy) return;
    final flow = await showLedgerModalBottomSheet<FlowKind>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('批量改类型', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 8),
              ListTile(
                key: const ValueKey('txn-batch-flow-expense'),
                leading: const Icon(Icons.north_east),
                title: const Text('支出'),
                onTap: () => Navigator.of(context).pop(FlowKind.expense),
              ),
              ListTile(
                key: const ValueKey('txn-batch-flow-income'),
                leading: const Icon(Icons.south_west),
                title: const Text('收入'),
                onTap: () => Navigator.of(context).pop(FlowKind.income),
              ),
              ListTile(
                key: const ValueKey('txn-batch-flow-excluded'),
                leading: const Icon(Icons.block_outlined),
                title: const Text('不计收支'),
                onTap: () => Navigator.of(context).pop(FlowKind.excluded),
              ),
            ],
          ),
        ),
      ),
    );
    if (flow == null || !mounted) return;
    setState(() => _batchBusy = true);
    _scheduleBatchSelectionUpdate();
    try {
      await widget.onBatchSetFlow?.call({..._batchSelected}, flow);
      if (mounted) {
        setState(_batchSelected.clear);
        _scheduleBatchSelectionUpdate();
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text('批量改类型失败：$error')));
      }
    } finally {
      if (mounted) {
        setState(() => _batchBusy = false);
        _scheduleBatchSelectionUpdate();
      }
    }
  }

  Future<void> _linkBatchToPlan() async {
    if (_batchSelected.isEmpty ||
        _batchBusy ||
        widget.onBatchLinkPlan == null) {
      return;
    }
    setState(() => _batchBusy = true);
    _scheduleBatchSelectionUpdate();
    try {
      final linked = await widget.onBatchLinkPlan!({..._batchSelected});
      if (linked == null || !mounted) return;
      setState(_batchSelected.clear);
      _scheduleBatchSelectionUpdate();
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('已关联 $linked 笔流水')));
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text('批量关联计划失败：$error')));
      }
    } finally {
      if (mounted) {
        setState(() => _batchBusy = false);
        _scheduleBatchSelectionUpdate();
      }
    }
  }

  Future<void> _deleteBatch() async {
    if (_batchSelected.isEmpty || _batchBusy) return;
    final confirmed = await showLedgerDialog<bool>(
      context: context,
      builder: (context) => LedgerFormDialog(
        title: Text('删除 ${_batchSelected.length} 笔流水？'),
        confirmLabel: '删除',
        confirmKey: const ValueKey('txn-batch-delete-confirm'),
        onConfirm: () => Navigator.of(context).pop(true),
        child: const Text('删除后这些流水不再显示。'),
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _batchBusy = true);
    _scheduleBatchSelectionUpdate();
    try {
      await widget.onBatchDelete?.call({..._batchSelected});
      if (mounted) {
        setState(_batchSelected.clear);
        _scheduleBatchSelectionUpdate();
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text('批量删除失败：$error')));
      }
    } finally {
      if (mounted) {
        setState(() => _batchBusy = false);
        _scheduleBatchSelectionUpdate();
      }
    }
  }

  /// 筛选结果概览：时间口径、笔数与各维度口径，加收入 / 支出合计。
  /// 时间与平台、类目都在顶栏筛选弹窗里选择，这里不再放任何按钮。
  Widget _filterMeta(
    BuildContext context,
    ThemeData theme, {
    required TxnFilter filter,
    required int count,
    required int income,
    required int expense,
    required int unreadCount,
  }) {
    final details = StringBuffer(
      '$count 笔 · ${filter.platformLabel} · '
      '${filter.categoryLabel(widget.view.categories)}',
    );
    final flowLabel = filter.flowFilterLabel;
    if (flowLabel != null) details.write(' · $flowLabel');
    final amountLabel = filter.amountFilterLabel;
    if (amountLabel != null) details.write(' · $amountLabel');
    final sourcesLabel = filter.sourcesFilterLabel;
    if (sourcesLabel != null) details.write(' · $sourcesLabel');
    if (unreadCount > 0) details.write(' · $unreadCount 笔未读');
    TextStyle? amountStyle(Color color) =>
        theme.textTheme.labelMedium?.copyWith(
          color: color,
          fontWeight: FontWeight.w600,
          fontFeatures: const [FontFeature.tabularFigures()],
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest,
                  borderRadius: context.ledgerShapes.circular(999),
                ),
                child: Text(
                  filter.rangeLabel(widget.now),
                  style: theme.textTheme.labelSmall,
                ),
              ),
              Text(
                details.toString(),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          if (income > 0 || expense > 0) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 16,
              runSpacing: 4,
              children: [
                if (income > 0)
                  Text(
                    '收入 ¥ ${Money(income)}',
                    style: amountStyle(theme.colorScheme.primary),
                  ),
                if (expense > 0)
                  Text(
                    '支出 ¥ ${Money(expense)}',
                    style: amountStyle(theme.colorScheme.error),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _EmptyTxns extends StatelessWidget {
  const _EmptyTxns({
    required this.hasAny,
    this.onShowAll,
    this.onAddTxn,
    this.onImport,
  });

  final bool hasAny;

  /// 为空时不显示「清除筛选」：隐藏筛选入口的嵌入视图自己决定跳转。
  final VoidCallback? onShowAll;
  final VoidCallback? onAddTxn;
  final VoidCallback? onImport;

  @override
  Widget build(BuildContext context) {
    return LedgerEmptyState(
      icon: Icons.receipt_long_outlined,
      title: hasAny ? '没有符合条件的流水' : '这里显示全部账单流水',
      message: hasAny
          ? '换一个时间范围或平台试试。'
          : '导入微信、支付宝、京东或美团账单，或手动记一笔都会记在这里。',
      actions: hasAny
          ? [
              if (onShowAll != null)
                FilledButton.tonalIcon(
                  onPressed: onShowAll,
                  icon: const Icon(Icons.filter_alt_off_outlined),
                  label: const Text('清除筛选'),
                ),
            ]
          : [
              if (onImport != null)
                FilledButton.icon(
                  onPressed: onImport,
                  icon: const Icon(Icons.file_download_outlined),
                  label: const Text('导入账单'),
                ),
              if (onAddTxn != null)
                OutlinedButton.icon(
                  onPressed: onAddTxn,
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('手动记一笔'),
                ),
            ],
    );
  }
}
