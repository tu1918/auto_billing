import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/category.dart';
import '../../domain/model/ledger_view.dart';
import '../advance_labels.dart';
import '../ledger_reveal.dart';
import '../theme/ledger_theme.dart';
import '../theme/page_themes.dart';
import 'ledger_empty_state.dart';
import 'txn_day_section.dart';
import 'txn_edit_sheets.dart';
import 'txn_month_section.dart';
import './ledger_form_dialog.dart';

enum TxnRangePreset { all, thisMonth, lastMonth, recent90, custom }

/// 流水页的两种形态：明细列表与汇总报表。
enum TxnViewMode { detail, summary }

/// 流水视图：按时间筛选，按自然日分组，每组可折叠。
/// 常用时间筛选直接显示，平台筛选默认收进「筛选」面板。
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
    this.showFilters = true,
    this.showMonthHeaders = true,
    this.fixedRange,
    this.onShowAll,
    this.onTxnTap,
    this.onSetFlow,
    this.onMergeTap,
    this.onPathTap,
    this.rowActions,
    this.onAddTxn,
    this.onImport,
    this.onOpenReceivables,
    this.onOpenPayables,
    this.reveal,
    this.onRevealDismiss,
    this.reconciliation,
    this.onReconciliationExit,
    this.onReconcileDrop,
    this.onReconcileDelete,
    this.batchMode = false,
    this.onBatchExit,
    this.onBatchSetFlow,
    this.onBatchDelete,
    this.summaryView,
    this.onModeChanged,
    this.scrollController,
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

  /// 是否显示区间切换与筛选区；首页的月视图隐藏它们，保持干净。
  /// 隐藏时行内仍然保留「疑似同一笔」等可操作标记。
  final bool showFilters;

  /// 首页这类固定区间视图是否保留月份分组头。
  /// 今日 / 本月只按日呈现，季度 / 年可先看月份再看每一天。
  final bool showMonthHeaders;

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

  /// 点「待收」时打开待收列表。
  final VoidCallback? onOpenReceivables;

  /// 点「待还」时打开待还列表。
  final VoidCallback? onOpenPayables;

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
  final Future<void> Function(Set<String> ids)? onBatchDelete;

  /// 汇总视图；非空时支持明细 / 汇总两种形态，切换入口由宿主顶栏提供。
  /// 首页嵌的小视图不传，保持纯明细。
  final Widget? summaryView;

  /// 切换明细 / 汇总时通知宿主，便于顶栏与托盘按钮跟着换工具。
  final ValueChanged<TxnViewMode>? onModeChanged;

  /// 宿主统一持有页面滚动位置；未传入时视图自行创建。
  final ScrollController? scrollController;

  @override
  State<TxnsView> createState() => TxnsViewState();
}

class TxnsViewState extends State<TxnsView> {
  TxnRangePreset _preset = TxnRangePreset.all;
  DateTimeRange? _custom;
  TxnPlatform? _platform;
  static const _uncategorized = '__uncategorized__';
  String? _categoryId;
  AdvanceState? _advanceState;
  bool _filtersExpanded = false;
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

  static const _reconciliationBannerExtent = 64.0;

  ReconciliationTodo? _reconcile;
  bool _reconcileDragging = false;
  List<ReconciliationRow> _reconcileRows = const [];
  int _reconcileIndex = 0;
  String? _reconcileCurrentId;
  String? _reconcileSignature;

  bool get _reconciling => _reconcile != null;

  @override
  void initState() {
    super.initState();
    _attachScrollController();
    _preset = widget.initialPreset;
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
    if (!identical(widget.scrollController, oldWidget.scrollController)) {
      if (_ownsScrollController) _scroll.dispose();
      _attachScrollController();
    }
    if (!widget.batchMode && oldWidget.batchMode) {
      _batchSelected = {};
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
    if (_ownsScrollController) _scroll.dispose();
    super.dispose();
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
      setState(() {
        _mode = TxnViewMode.detail;
        _preset = TxnRangePreset.custom;
        _custom = DateTimeRange(start: date, end: date);
        _platform = null;
        _categoryId = null;
        _advanceState = null;
        _collapsedMonths.remove(DateTime(date.year, date.month));
        _highlightIds = const {};
        _revealDay = date;
        _revealDayKey = null;
      });
      widget.onModeChanged?.call(TxnViewMode.detail);
      return;
    }
    final byId = {for (final txn in widget.view.txns) txn.id: txn};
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
    setState(() {
      // 会挡住这批流水的筛选全部清掉。
      _mode = TxnViewMode.detail;
      _preset = TxnRangePreset.all;
      _custom = null;
      _platform = null;
      _categoryId = null;
      _advanceState = null;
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
    final byId = {for (final txn in widget.view.txns) txn.id: txn};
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
    setState(() {
      _mode = TxnViewMode.detail;
      _reconcile = todo;
      _reconcileRows = ordered;
      _reconcileIndex = index;
      _reconcileCurrentId = current.id;
      _reconcileSignature =
          '${todo.id}|${todo.rows.map((row) => row.txnId).join(',')}';
      _preset = TxnRangePreset.all;
      _custom = null;
      _platform = null;
      _categoryId = null;
      _advanceState = null;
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
    final byId = {for (final txn in widget.view.txns) txn.id: txn};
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
          final byId = {for (final item in widget.view.txns) item.id: item};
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

  int get _activeFilterCount =>
      (_preset == TxnRangePreset.all ? 0 : 1) +
      (_platform == null ? 0 : 1) +
      (_categoryId == null ? 0 : 1) +
      (_advanceState == null ? 0 : 1);

  DateTimeRange? get _range {
    final now = widget.now;
    final fixed = widget.fixedRange;
    if (fixed != null) return fixed;
    switch (_preset) {
      case TxnRangePreset.all:
        return null;
      case TxnRangePreset.thisMonth:
        return DateTimeRange(
          start: DateTime(now.year, now.month, 1),
          end: DateTime(now.year, now.month + 1, 0, 23, 59, 59, 999),
        );
      case TxnRangePreset.lastMonth:
        return DateTimeRange(
          start: DateTime(now.year, now.month - 1, 1),
          end: DateTime(now.year, now.month, 0, 23, 59, 59, 999),
        );
      case TxnRangePreset.recent90:
        final today = DateTime(now.year, now.month, now.day);
        return DateTimeRange(
          start: today.subtract(const Duration(days: 89)),
          end: DateTime(now.year, now.month, now.day, 23, 59, 59, 999),
        );
      case TxnRangePreset.custom:
        return _custom;
    }
  }

  Future<void> _selectPreset(TxnRangePreset preset) async {
    if (preset != TxnRangePreset.custom) {
      _dismissReveal();
      setState(() => _preset = preset);
      return;
    }

    final today = DateTime(widget.now.year, widget.now.month, widget.now.day);
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(widget.now.year + 1, 12, 31),
      initialDateRange:
          _custom ??
          DateTimeRange(
            start: today.subtract(const Duration(days: 29)),
            end: today,
          ),
      helpText: '选择流水时间范围',
      cancelText: '取消',
      confirmText: '确定',
      saveText: '确定',
    );
    if (picked == null || !mounted) return;

    _dismissReveal();
    setState(() {
      _custom = DateTimeRange(
        start: DateTime(
          picked.start.year,
          picked.start.month,
          picked.start.day,
        ),
        end: DateTime(
          picked.end.year,
          picked.end.month,
          picked.end.day,
          23,
          59,
          59,
          999,
        ),
      );
      _preset = TxnRangePreset.custom;
    });
  }

  /// 当前形态；汇总视图由宿主经 [TxnsView.summaryView] 注入。
  TxnViewMode _mode = TxnViewMode.detail;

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
    final range = _range;

    bool categoryMatches(Txn txn) {
      final selected = _categoryId;
      if (selected == null) return true;
      if (selected == _uncategorized) {
        return txn.categoryId == null &&
            (txn.flow == FlowKind.expense ||
                txn.flow == FlowKind.income ||
                txn.flow == FlowKind.yieldIncome);
      }
      if (txn.categoryId == selected) return true;
      var node = widget.view.categories.byId(txn.categoryId);
      final seen = <String>{};
      while (node != null) {
        if (node.parentId == selected) return true;
        final parentId = node.parentId;
        if (parentId == null || !seen.add(node.id)) break;
        node = widget.view.categories.byId(parentId);
      }
      return false;
    }

    bool advanceMatches(Txn txn) =>
        _advanceState == null ||
        (txn.advanceRole != AdvanceRole.none &&
            txn.advanceState == _advanceState);

    final filtered = widget.view.txns
        .where(
          (txn) =>
              (_platform == null || txn.platforms.contains(_platform)) &&
              categoryMatches(txn) &&
              advanceMatches(txn) &&
              (range == null ||
                  (!txn.occurredAt.isBefore(range.start) &&
                      !txn.occurredAt.isAfter(range.end))),
        )
        .toList();

    final income = filtered.fold<int>(
      0,
      (sum, txn) => sum + txn.countedIncomeCentsUnder(widget.basis),
    );
    final expense = filtered.fold<int>(
      0,
      (sum, txn) => sum + txn.countedExpenseCentsUnder(widget.basis),
    );
    final unreadCount = filtered.where((txn) => txn.isAccountUnread).length;

    final accountNames = {
      for (final account in widget.view.accounts)
        account.id: account.displayName,
    };

    /// 疑似同一笔的候选组：组内每条流水都挂同一个 chip。
    final txnsById = {for (final txn in widget.view.txns) txn.id: txn};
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
    for (final group in widget.view.groups) {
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

    final months = groupTxnsByMonth(filtered);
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
            ? (id) => setState(() {
                if (!_batchSelected.add(id)) _batchSelected.remove(id);
              })
            : null,
      );
    }

    final scrollView = NotificationListener<UserScrollNotification>(
      onNotification: _onUserScroll,
      child: CustomScrollView(
        controller: _scroll,
        slivers: [
          if (widget.contentTopInset > 0)
            SliverToBoxAdapter(child: SizedBox(height: widget.contentTopInset)),
          if (widget.header != null) SliverToBoxAdapter(child: widget.header),
          if (widget.showFilters) ...[
            SliverToBoxAdapter(
              child: _filterSummary(
                context,
                theme,
                count: shownCount,
                range: range,
                income: income,
                expense: expense,
                unreadCount: unreadCount,
              ),
            ),
            SliverToBoxAdapter(child: _quickRangeChips(context)),
            if (_filtersExpanded)
              SliverToBoxAdapter(child: _filterChips(context)),
          ],
          if (months.isEmpty)
            SliverToBoxAdapter(
              child: _EmptyTxns(
                hasAny: widget.view.txns.isNotEmpty,
                onAddTxn: widget.onAddTxn,
                onImport: widget.onImport,
                onShowAll: widget.showFilters
                    ? () => setState(() {
                        _preset = TxnRangePreset.all;
                        _custom = null;
                        _platform = null;
                        _categoryId = null;
                        _advanceState = null;
                      })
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
          if (widget.footer != null) SliverToBoxAdapter(child: widget.footer),
          SliverToBoxAdapter(
            child: SizedBox(height: _reconciling || widget.batchMode ? 88 : 24),
          ),
        ],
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
    return Stack(
      children: [
        Positioned.fill(child: body),
        if (!showSummary && widget.batchMode && !_reconciling)
          Positioned(
            left: 0,
            right: 0,
            bottom: 80,
            child: _batchBar(context, filtered),
          ),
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
    try {
      await widget.onBatchSetFlow?.call({..._batchSelected}, flow);
      if (mounted) setState(_batchSelected.clear);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text('批量改类型失败：\$error')));
      }
    } finally {
      if (mounted) setState(() => _batchBusy = false);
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
    try {
      await widget.onBatchDelete?.call({..._batchSelected});
      if (mounted) setState(_batchSelected.clear);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text('批量删除失败：\$error')));
      }
    } finally {
      if (mounted) setState(() => _batchBusy = false);
    }
  }

  Widget _batchBar(BuildContext context, List<Txn> filtered) {
    final colors = Theme.of(context).colorScheme;
    final allSelected =
        filtered.isNotEmpty &&
        filtered.every((txn) => _batchSelected.contains(txn.id));
    return SafeArea(
      top: false,
      child: Material(
        elevation: 8,
        color: colors.surfaceContainerHigh,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
          child: Row(
            children: [
              IconButton(
                key: const ValueKey('txn-batch-exit'),
                tooltip: '退出批量操作',
                onPressed: widget.onBatchExit,
                icon: const Icon(Icons.close, size: 20),
              ),
              Text('已选 ${_batchSelected.length} 笔'),
              const Spacer(),
              TextButton(
                onPressed: filtered.isEmpty
                    ? null
                    : () => setState(() {
                        if (allSelected) {
                          _batchSelected.clear();
                        } else {
                          _batchSelected
                            ..clear()
                            ..addAll(filtered.map((txn) => txn.id));
                        }
                      }),
                child: Text(allSelected ? '取消全选' : '全选'),
              ),
              FilledButton(
                key: const ValueKey('txn-batch-flow'),
                onPressed: _batchSelected.isEmpty || _batchBusy
                    ? null
                    : _setBatchFlow,
                child: const Text('改类型'),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                key: const ValueKey('txn-batch-delete'),
                onPressed: _batchSelected.isEmpty || _batchBusy
                    ? null
                    : _deleteBatch,
                child: const Text('删除'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _filterSummary(
    BuildContext context,
    ThemeData theme, {
    required int count,
    required DateTimeRange? range,
    required int income,
    required int expense,
    required int unreadCount,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 12, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('流水明细', style: theme.textTheme.titleLarge),
              const Spacer(),
              IconButton(
                key: const ValueKey('txn-more-filters'),
                tooltip: '更多筛选',
                visualDensity: VisualDensity.compact,
                onPressed: _openMoreFilters,
                icon: const Icon(Icons.calculate_outlined, size: 18),
              ),
              TextButton.icon(
                onPressed: () =>
                    setState(() => _filtersExpanded = !_filtersExpanded),
                icon: Icon(
                  _filtersExpanded ? Icons.expand_less : Icons.tune,
                  size: 18,
                ),
                label: Text(
                  _activeFilterCount == 0 ? '筛选' : '筛选 $_activeFilterCount',
                ),
              ),
            ],
          ),
          Text(
            '$count 笔 · '
            '${_platform == null ? '全部平台' : txnPlatformLabel(_platform!)} · '
            '${_rangeLabel(range)}'
            '${unreadCount == 0 ? '' : ' · $unreadCount 笔未读'}',
            style: theme.textTheme.bodySmall,
          ),
          if (income > 0 ||
              expense > 0 ||
              (widget.view.receivablesCents > 0 &&
                  widget.onOpenReceivables != null) ||
              (widget.view.liabilitiesCents > 0 &&
                  widget.onOpenPayables != null)) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (income > 0 || expense > 0)
                  Text(
                    [
                      if (income > 0) '收入 ¥ ${Money(income)}',
                      if (expense > 0) '支出 ¥ ${Money(expense)}',
                    ].join(' · '),
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                if (widget.view.receivablesCents > 0 &&
                    widget.onOpenReceivables != null)
                  ActionChip(
                    key: const ValueKey('txn-open-receivables'),
                    label: Text('待收 ¥ ${Money(widget.view.receivablesCents)}'),
                    labelStyle: theme.textTheme.labelSmall,
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    onPressed: widget.onOpenReceivables,
                  ),
                if (widget.view.liabilitiesCents > 0 &&
                    widget.onOpenPayables != null)
                  ActionChip(
                    key: const ValueKey('txn-open-payables'),
                    label: Text('待还 ¥ ${Money(widget.view.liabilitiesCents)}'),
                    labelStyle: theme.textTheme.labelSmall,
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    onPressed: widget.onOpenPayables,
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _quickRangeChips(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
      child: Row(
        children: [
          for (final preset in TxnRangePreset.values)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text(_presetLabel(preset)),
                selected: _preset == preset,
                showCheckmark: false,
                onSelected: (_) => _selectPreset(preset),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _openMoreFilters() async {
    final tree = widget.view.categories;
    final roots = [
      ...tree.rootsOf(CategoryKind.expense),
      ...tree.rootsOf(CategoryKind.income),
    ];
    await showLedgerModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) {
          void update(VoidCallback fn) {
            setSheetState(fn);
            if (mounted) setState(fn);
          }

          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.75,
              ),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                children: [
                  Text(
                    '按类目查看',
                    style: Theme.of(sheetContext).textTheme.labelLarge,
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      ChoiceChip(
                        label: const Text('全部类目'),
                        selected: _categoryId == null,
                        onSelected: (_) => update(() => _categoryId = null),
                      ),
                      ChoiceChip(
                        label: const Text('未分类'),
                        selected: _categoryId == _uncategorized,
                        onSelected: (_) =>
                            update(() => _categoryId = _uncategorized),
                      ),
                      for (final root in roots)
                        ChoiceChip(
                          label: Text(
                            '${categoryKindLabel(root.kind)} · ${root.name}',
                          ),
                          selected: _categoryId == root.id,
                          onSelected: (_) =>
                              update(() => _categoryId = root.id),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    '按垫付状态',
                    style: Theme.of(sheetContext).textTheme.labelLarge,
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      ChoiceChip(
                        label: const Text('全部'),
                        selected: _advanceState == null,
                        onSelected: (_) => update(() => _advanceState = null),
                      ),
                      for (final state in const [
                        AdvanceState.claimable,
                        AdvanceState.partiallySettled,
                        AdvanceState.settled,
                        AdvanceState.writtenOff,
                      ])
                        ChoiceChip(
                          label: Text(
                            advanceStateLabel(AdvanceKind.reimbursement, state),
                          ),
                          selected: _advanceState == state,
                          onSelected: (_) =>
                              update(() => _advanceState = state),
                        ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  FilledButton.tonal(
                    onPressed: () => Navigator.of(sheetContext).pop(),
                    child: const Text('完成'),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _filterChips(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 12, 0),
          child: Row(
            children: [
              Text('按平台查看', style: Theme.of(context).textTheme.labelLarge),
              const Spacer(),
              TextButton(
                key: const ValueKey('txn-more-filter-sheet'),
                onPressed: _openMoreFilters,
                child: const Text('更多筛选'),
              ),
            ],
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          child: Row(
            children: [
              ChoiceChip(
                label: const Text('全部平台'),
                selected: _platform == null,
                onSelected: (_) {
                  _dismissReveal();
                  setState(() => _platform = null);
                },
              ),
              for (final platform in TxnPlatform.values)
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: ChoiceChip(
                    label: Text(txnPlatformLabel(platform)),
                    selected: _platform == platform,
                    onSelected: (_) {
                      _dismissReveal();
                      setState(() => _platform = platform);
                    },
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

String _presetLabel(TxnRangePreset preset) => switch (preset) {
  TxnRangePreset.all => '全部',
  TxnRangePreset.thisMonth => '本月',
  TxnRangePreset.lastMonth => '上月',
  TxnRangePreset.recent90 => '近 90 天',
  TxnRangePreset.custom => '自定义',
};

String _rangeLabel(DateTimeRange? range) {
  if (range == null) return '全部时间';
  return '${_shortDate(range.start)} 至 ${_shortDate(range.end)}';
}

String _shortDate(DateTime date) {
  final month = date.month.toString().padLeft(2, '0');
  final day = date.day.toString().padLeft(2, '0');
  return '${date.year}-$month-$day';
}

class _EmptyTxns extends StatelessWidget {
  const _EmptyTxns({
    required this.hasAny,
    this.onShowAll,
    this.onAddTxn,
    this.onImport,
  });

  final bool hasAny;

  /// 为空时不显示「清除筛选」：筛选区隐藏的嵌入视图自己决定跳转。
  final VoidCallback? onShowAll;
  final VoidCallback? onAddTxn;
  final VoidCallback? onImport;

  @override
  Widget build(BuildContext context) {
    return LedgerEmptyState(
      icon: Icons.receipt_long_outlined,
      title: hasAny ? '没有符合条件的流水' : '还没有流水',
      message: hasAny
          ? onShowAll == null
                ? '这个时间范围里还没有流水，去「流水」页看全部。'
                : '换一个时间范围或平台试试。'
          : '先在首页导入微信、支付宝、京东或美团账单。',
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
