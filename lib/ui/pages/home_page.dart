import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart' show CupertinoTabBar, CupertinoTheme;
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform, ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback, SystemNavigator;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../application/capture/capture_commit_gateway.dart';
import '../../application/capture/capture_runner.dart';
import '../../application/session/ledger_session.dart';
import '../../application/usecases/account_prefs.dart';
import '../../application/usecases/add_txn.dart';
import '../../application/usecases/advances.dart';
import '../../application/usecases/claim_account.dart';
import '../../application/usecases/confirm_transfer.dart';
import '../../application/usecases/delete_txn.dart';
import '../../application/usecases/edit_txn.dart';
import '../../application/usecases/import_local_bills.dart';
import '../../application/usecases/link_paths.dart';
import '../../application/usecases/merge_accounts.dart';
import '../../application/usecases/merge_txns.dart';
import '../../application/usecases/page_extensions.dart';
import '../../application/usecases/parties.dart';
import '../../application/usecases/planning.dart';
import '../../application/usecases/smart_repayment_plans.dart';
import '../../application/usecases/theme_extensions.dart';
import '../../application/usecases/ui_prefs.dart';
import '../../application/usecases/wechat_transfers.dart';
import '../../core/money.dart';
import '../../domain/derive_window_dues.dart';
import '../../domain/model/budget_view.dart';
import '../../domain/model/budget.dart';
import '../../domain/rules/report.dart';
import '../adapters/planning_entry_plan_adapter.dart';
import '../../domain/model/home_strips.dart';
import '../../domain/model/page_tool.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/party.dart';
import '../../domain/model/page_shell.dart';
import '../../domain/model/planning.dart';
import '../../domain/model/spending_guidance.dart';
import '../../domain/theme/theme_tokens.dart';
import '../../domain/model/wechat_transfer.dart';
import '../../ports/device_bridge.dart';
import '../../ports/diagnostics.dart';
import '../../ports/local_data.dart';
import '../../ports/theme_extensions.dart';
import '../../ports/plan_reminder_scheduler.dart';
import '../../ports/txn_notifier.dart';
import '../../application/usecases/plan_reminder_service.dart';
import '../../ports/ui_prefs.dart';
import '../ledger_reveal.dart';
import '../widgets/accounts_view.dart';
import '../widgets/add_open_item_dialog.dart';
import '../widgets/add_txn_dialog.dart';
import '../widgets/budget_pace_bar.dart';
import '../widgets/capture_review_sheet.dart';
import '../widgets/ledger_backdrop.dart';
import '../widgets/ledger_glass_adaptation.dart';
import '../widgets/ledger_glass_surface.dart';
import '../widgets/page_toolbar.dart';
import '../widgets/home_strips_section.dart';
import '../widgets/recurring_params_dialog.dart';
import '../widgets/ledger_money_text.dart';
import '../widgets/ledger_undo_snackbar.dart';
import '../widgets/monthly_recurring_sheet.dart';
import '../widgets/merge_candidate_sheet.dart';
import '../widgets/page_capture_alert_card.dart';
import '../widgets/payment_path_sheet.dart';
import '../widgets/planning_calendar_card.dart';
import '../widgets/tab_swipe_physics.dart';
import '../widgets/reconciliation_todo_sheet.dart';
import '../widgets/transfer_mark_dialog.dart';
import '../widgets/theme_edit_target.dart';
import '../widgets/txn_detail_sheet.dart';
import '../widgets/txn_edit_sheets.dart';
import '../widgets/txn_filter_panel.dart';
import '../widgets/txn_plan_link.dart';
import '../widgets/txns_view.dart';
import '../widgets/wechat_transfer_sheet.dart';
import 'account_detail_page.dart';
import 'open_items_page.dart';
import 'planning_overview_page.dart';
import 'report_page.dart';
import 'settings_page.dart';
import '../theme/ledger_theme.dart';
import '../theme/page_themes.dart';
import '../theme/theme_edit_scope.dart';
import '../widgets/background_preset_page.dart';
import '../widgets/theme_edit_tray.dart';
import '../account_tracking_scope.dart';
import '../widgets/glass_effect.dart';
import '../widgets/ledger_app_bar.dart';
import '../widgets/ledger_form_dialog.dart';

/// 页签顺序与 ThemePageKind 的对应；账户关闭时整个账户页不进入列表。
/// 报表并入流水页的汇总形态，不再是独立页签。
List<ThemePageKind> _enabledTabPageKinds(bool accountsEnabled) => [
  ThemePageKind.home,
  ThemePageKind.transactions,
  if (accountsEnabled) ThemePageKind.accounts,
  ThemePageKind.planning,
  ThemePageKind.settings,
];

/// 首页内容的时间口径；所有区间都是左闭右开。
ReportPeriod _homeContentPeriod(DateTime now, HomeFlowPeriod period) =>
    ReportPeriod.covering(now, switch (period) {
      HomeFlowPeriod.today => ReportPeriodUnit.day,
      HomeFlowPeriod.month => ReportPeriodUnit.month,
      HomeFlowPeriod.quarter => ReportPeriodUnit.quarter,
      HomeFlowPeriod.year => ReportPeriodUnit.year,
    });

/// 卡片底部优先展示“总计支出预算”；没有总计预算时退回任一支出预算。
BudgetEnvelope? _displayBudgetEnvelope(BudgetView budget) {
  final outflow = budget.envelopes
      .where((envelope) => envelope.direction == PlanDirection.outflow)
      .toList();
  if (outflow.isEmpty) return null;
  return outflow.firstWhere(
    (envelope) =>
        envelope.scope == BudgetScope.total &&
        envelope.dailyAvailableCents != null,
    orElse: () => outflow.firstWhere(
      (envelope) => envelope.scope == BudgetScope.total,
      orElse: () => outflow.first,
    ),
  );
}

/// 页签文案跟随流水页形态：明细用「流水」，汇总用「报表」。
/// 托盘图标同样跟随形态，两者必须一致，不能只换图标不换文案。
String _tabLabel(
  ThemePageKind kind, {
  TxnViewMode txnsMode = TxnViewMode.detail,
}) => switch (kind) {
  ThemePageKind.home => '首页',
  ThemePageKind.transactions => txnsMode == TxnViewMode.summary ? '报表' : '流水',
  ThemePageKind.accounts => '账户',
  ThemePageKind.reports => '报表',
  ThemePageKind.planning => '规划',
  ThemePageKind.settings => '设置',
};

/// 托盘图标跟随流水页形态：明细用流水图标，汇总用图表图标。
IconData _tabIcon(
  ThemePageKind kind, {
  TxnViewMode txnsMode = TxnViewMode.detail,
}) => switch (kind) {
  ThemePageKind.home => Icons.home_outlined,
  ThemePageKind.transactions =>
    txnsMode == TxnViewMode.summary
        ? Icons.bar_chart_outlined
        : Icons.receipt_long_outlined,
  ThemePageKind.accounts => Icons.account_balance_wallet_outlined,
  ThemePageKind.reports => Icons.bar_chart_outlined,
  ThemePageKind.planning => Icons.insights_outlined,
  ThemePageKind.settings => Icons.settings_outlined,
};

String _tabKeySuffix(ThemePageKind kind) => switch (kind) {
  ThemePageKind.transactions => 'txns',
  _ => kind.name,
};

/// 首页：流水、账户、报表、规划与设置通过底部页签或左右滑动切换；
/// 记一笔固定在动态托盘右侧。
final class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.session,
    required this.claim,
    required this.accountPrefs,
    required this.merge,
    required this.editTxn,
    required this.confirmMerge,
    required this.rejectMerge,
    required this.linkPaths,
    required this.addTxn,
    required this.deleteTxn,
    required this.dataDirectory,
    required this.device,
    this.localData,
    this.capture,
    this.localBills,
    this.captureEnabled = true,
    this.accountTrackingEnabled = true,
    this.notifier,
    this.uiPrefs,
    this.reminderScheduler,
    this.themePreference = ThemePreference.system,
    this.onThemeChanged,
    this.statsBasis = StatsBasis.economic,
    this.onStatsBasisChanged,
    this.onGlassModeChanged,
    this.onLiquidGlassStrengthChanged,
    this.pageExtensions,
    this.themePacks,
    this.themeId,
    this.onThemePackChanged,
    this.resolveThemeFont,
    this.onImport,
    this.reveal,
    this.onStartThemeEdit,
    this.onCancelThemeEdit,
    this.onConfirmThemeEdit,
    this.themeEditSaving = false,
    this.themeEditBackgroundOnly = false,
    this.onStartBackgroundEdit,
    this.pageThemes,
  });

  final LedgerSession session;
  final ClaimAccountUseCase claim;
  final AccountPrefsUseCase accountPrefs;
  final MergeAccountsUseCase merge;
  final EditTxnUseCase editTxn;
  final ConfirmTxnMergeUseCase confirmMerge;
  final RejectTxnMergeUseCase rejectMerge;
  final LinkPathsUseCase linkPaths;
  final AddTxnUseCase addTxn;
  final DeleteTxnUseCase deleteTxn;
  final String dataDirectory;
  final DeviceBridge device;
  final LocalData? localData;

  /// 可选的采集轮询器；测试与纯查看场景可以不传。
  final CaptureRunner? capture;

  /// 系统分享与文件管理器送来的本地账单。
  final ImportLocalBillsUseCase? localBills;

  /// 用户是否已经同意隐私政策；未同意时不启动采集轮询。
  final bool captureEnabled;
  final bool accountTrackingEnabled;
  final TxnNotifier? notifier;
  final UiPrefsUseCase? uiPrefs;

  /// null 表示测试环境 / 当前平台不启用计划前一天提醒。
  final PlanReminderScheduler? reminderScheduler;
  final ThemePreference themePreference;
  final ValueChanged<ThemePreference>? onThemeChanged;
  final StatsBasis statsBasis;
  final ValueChanged<StatsBasis>? onStatsBasisChanged;

  /// 常规 / 液态玻璃；null 表示当前入口不支持切换（如测试桩）。
  final Future<bool> Function(GlassEffectMode)? onGlassModeChanged;
  final Future<bool> Function(double)? onLiquidGlassStrengthChanged;
  final PageExtensionService? pageExtensions;
  final ThemeExtensionService? themePacks;
  final String? themeId;
  final Future<bool> Function(String? id)? onThemePackChanged;
  final ThemeFontResolver? resolveThemeFont;
  final VoidCallback? onImport;

  /// 导入历史「去对账」带回来的定位请求；只处理新实例。
  final LedgerReveal? reveal;

  /// 就地主题编辑：进入（可指定组件）、取消、确认与保存中状态。
  final void Function(ThemePageKind page, ThemeComponentKind? kind)?
  onStartThemeEdit;
  final VoidCallback? onCancelThemeEdit;
  final VoidCallback? onConfirmThemeEdit;
  final bool themeEditSaving;

  /// 背景编辑走整页预览：页面只用来预览，不提供组件点击与组件面板。
  final bool themeEditBackgroundOnly;

  /// 设置页「应用背景」入口。
  final VoidCallback? onStartBackgroundEdit;

  /// 四个主页签的页面级主题；为 null 时全部走全局主题。
  final LedgerPageThemes? pageThemes;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late final List<ThemePageKind> _tabPageKinds;
  late final TabController _tabs;
  StreamSubscription<CaptureCommit>? _captureSub;
  StreamSubscription<String>? _openTxnSub;
  bool _reloading = false;
  bool _batchMode = false;
  TxnBatchSelection _txnBatchSelection = TxnBatchSelection.empty;
  bool _homeSettingsExpanded = false;
  final _homeSettingsKey = GlobalKey();
  bool _addTxnOpened = false;
  bool _amountsHidden = false;
  bool _pageAlertDismissed = false;
  bool _consumingOpenTxn = false;
  bool _consumePendingReview = false;
  bool _refreshingReminders = false;
  bool _reviewSheetOpen = false;
  bool _reviewRequested = false;
  DateTime? _reviewRequestedAt;
  bool _captureReviewChromeHidden = false;
  late final AnimationController _captureReviewBar;
  LedgerReveal? _reveal;
  Timer? _revealTimer;
  String? _reconcileId;

  /// 规划页的时间范围：页面顶上的选择器与顶栏日历按钮共用同一份状态。
  PlanningRange _planningRange = PlanningRange.week;
  DateTimeRange? _planningCustomRange;

  /// 规划页收起进度：0 是页面顶上的完整药丸，1 是顶栏药丸接管。
  ///
  /// 滚动时实时更新，页面顶上的药丸与顶栏那颗日历按钮都跟着它走，
  /// 两处交接才是连续的。
  final ValueNotifier<double> _planningCollapse = ValueNotifier(0);
  // 页面内部控件需要被顶栏 / 托盘调用时，用 GlobalKey 显式桥接。
  final Map<int, double> _scrollOffsets = <int, double>{};
  static const _chromeScrollThreshold = 80.0;
  late final Map<ThemePageKind, ScrollController> _pageScrollControllers;
  final _txnsKey = GlobalKey<TxnsViewState>();
  final _txnFilterController = TxnFilterController();
  final _txnSearchController = TextEditingController();
  final _txnSearchFocus = FocusNode();
  late final AnimationController _txnSearchMotion;
  late final CurvedAnimation _txnSearchCurve;
  bool _txnSearchOpen = false;
  bool _txnSearchPresented = false;
  late final PageToolPopoverContentBuilder _txnFilterPopoverBuilder;
  final _accountsKey = GlobalKey<AccountsViewState>();
  final _reportKey = GlobalKey<ReportViewState>();
  final _planningKey = GlobalKey<PlanningOverviewPageState>();

  /// 流水页当前形态；汇总态时顶栏与托盘按钮换成报表工具。
  TxnViewMode _txnsMode = TxnViewMode.detail;
  final _trayFraction = ValueNotifier<double>(0.42);
  final _trayMinimize = GlassTabBarMinimizeController(
    behavior: GlassBarMinimizeBehavior.onScrollDown,
  );
  DateTime? _lastBackAt;

  AdvanceUseCase get _advances => AdvanceUseCase(session: widget.session);

  AdvanceActions get _advanceActions => AdvanceActions(
    markReimbursable:
        ({
          required txnId,
          required externalParty,
          dueAt,
          reason,
          settleToOrigin = true,
        }) => _advances.markReimbursable(
          txnId: txnId,
          externalParty: externalParty,
          dueAt: dueAt,
          reason: reason,
          settleToOrigin: settleToOrigin,
        ),
    markPayable:
        ({
          required txnId,
          required externalParty,
          dueAt,
          reason,
          settleToOrigin = true,
        }) => _advances.markPayable(
          txnId: txnId,
          externalParty: externalParty,
          dueAt: dueAt,
          reason: reason,
          settleToOrigin: settleToOrigin,
        ),
    settle: ({required borrowId, required amountCents, txnId}) => _advances
        .settle(borrowId: borrowId, amountCents: amountCents, txnId: txnId),
    close: (borrowId) => _advances.close(borrowId),
    cancel: (borrowId) => _advances.cancel(borrowId),
    createParty: (name, {required kind}) =>
        PartyUseCase(session: widget.session).add(name, kind: kind),
    assignToRepaymentPlan: ({required txnId, required profileId}) =>
        SmartRepaymentPlanUseCase(session: widget.session)
            .assignExpense(txnId: txnId, profileId: profileId),
    repaymentPlans: widget.session.smartRepaymentPlans.profiles,
  );

  /// 详情弹层里「记为周期性」的写操作，落到计划层的周期规则。
  RecurringActions get _recurringActions {
    final usecase = PlanningUseCase(session: widget.session);
    return RecurringActions(
      createFromTxn: (input) async {
        final unified = await createUnifiedRecurringFromTxn(
          session: widget.session,
          input: input,
        );
        if (unified != null) return unified;
        return usecase.createRecurring(
          kind: input.kind,
          title: input.title,
          amountCents: input.amountCents,
          firstDueAt: input.firstDueAt,
          recurrence: input.recurrence,
          endDate: input.endDate,
          categoryId: input.categoryId,
          accountId: input.accountId,
          fromAccountId: input.fromAccountId,
          toAccountId: input.toAccountId,
          advanceId: input.advanceId,
          principalCents: input.principalCents,
          sourceTxnId: input.sourceTxnId.isEmpty ? null : input.sourceTxnId,
        );
      },
      revise: (ruleId, input) async {
        if (isUnifiedRecurrenceRule(widget.session, ruleId)) {
          await reviseUnifiedRecurringFromTxn(
            session: widget.session,
            ruleId: ruleId,
            input: input,
          );
          return;
        }
        await usecase.reviseRecurring(
          ruleId: ruleId,
          effectiveFrom: input.firstDueAt,
          kind: input.kind,
          title: input.title,
          amountCents: input.amountCents,
          recurrence: input.recurrence,
          endDate: input.endDate,
          categoryId: input.categoryId,
          accountId: input.accountId,
          fromAccountId: input.fromAccountId,
          toAccountId: input.toAccountId,
          advanceId: input.advanceId,
          principalCents: input.principalCents,
          sourceTxnId: input.sourceTxnId.isEmpty ? null : input.sourceTxnId,
        );
      },
      stop: (ruleId, {required effectiveFrom}) async {
        if (isUnifiedRecurrenceRule(widget.session, ruleId)) {
          await stopUnifiedRecurrence(
            session: widget.session,
            ruleId: ruleId,
            effectiveFrom: effectiveFrom,
          );
          return;
        }
        await usecase.stopRecurring(ruleId, effectiveFrom: effectiveFrom);
      },
      ruleOf: (txn) => widget.session.planning.rules
          .where(
            (rule) =>
                rule.stoppedFrom == null &&
                rule.versions.any((version) => version.sourceTxnId == txn.id),
          )
          .firstOrNull,
    );
  }

  /// 高亮保留一段时间，够用户扫一眼；之后自动恢复平铺列表。
  static const _revealDuration = Duration(seconds: 15);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _captureReviewBar = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 160),
      reverseDuration: const Duration(milliseconds: 240),
    );
    // 展开走快出慢停，收起走更短、更直接的缓入；和系统搜索栏的
    // 可逆连续动效一致，而不是同一个时长机械倒放。
    _txnSearchMotion = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 360),
      reverseDuration: const Duration(milliseconds: 220),
    );
    _txnSearchCurve = CurvedAnimation(
      parent: _txnSearchMotion,
      curve: Curves.easeOutQuint,
      reverseCurve: Curves.easeInCubic,
    );
    _tabPageKinds = _enabledTabPageKinds(widget.accountTrackingEnabled);
    _txnsMode = widget.uiPrefs?.txnsViewMode ?? TxnViewMode.detail;
    _pageScrollControllers = {
      for (final kind in _tabPageKinds) kind: ScrollController(),
    };
    _tabs = TabController(length: _tabPageKinds.length, vsync: this);
    _tabs.addListener(_onTabChanged);
    _txnFilterPopoverBuilder = _buildTxnFilterPopover;
    _txnFilterController.addListener(_onTxnFilterChanged);
    _captureSub = widget.capture?.reports.listen((report) {
      if (!mounted) return;
      setState(() {});
      if (report.received > 0) unawaited(_consumeReviewAfterCommit(report));
    });
    _openTxnSub = widget.notifier?.openTxnRequests.listen(
      (txnId) => unawaited(_openTxnById(txnId)),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_consumePendingOpenTxn());
      unawaited(_refreshFromSourcesThenReview());
    });
    if (widget.captureEnabled) widget.capture?.start();
  }

  void _onTabChanged() {
    if (!mounted) return;
    if (_tabPageKinds[_tabs.index] != ThemePageKind.transactions &&
        _txnSearchPresented) {
      _closeTxnSearch();
    }
    // 换页签后列表处于明确位置，托盘先恢复完整导航。
    _trayMinimize.expand();
    _scrollOffsets.putIfAbsent(_tabs.index, () => 0);
    // 离开规划页时收起进度归零：回来时药丸重新是完整形态。
    if (_tabPageKinds[_tabs.index] != ThemePageKind.planning &&
        _planningCollapse.value != 0) {
      _planningCollapse.value = 0;
    }
    // 用户自己切到别的页签就结束高亮；去对账时的跳转不会误伤。
    if (_reveal != null &&
        _tabs.index != _tabPageKinds.indexOf(ThemePageKind.transactions)) {
      _clearReveal();
    }
    // 编辑态换页签就换编辑目标页，否则第一笔改动会写到进入时的页面。
    final edit = context.getInheritedWidgetOfExactType<ThemeEditScope>();
    if (edit != null) {
      edit.notifier?.page = _tabPageKinds[_tabs.index];
    }
    setState(() {});
  }

  void _onTxnFilterChanged() {
    if (mounted) setState(() {});
  }

  void _toggleTxnSearch() {
    if (_txnSearchOpen) {
      _closeTxnSearch();
    } else {
      _openTxnSearch();
    }
  }

  void _openTxnSearch() {
    if (_txnSearchOpen) {
      _txnSearchFocus.requestFocus();
      return;
    }
    setState(() {
      _txnSearchOpen = true;
      _txnSearchPresented = true;
    });
    _txnSearchMotion.forward(from: 0);
  }

  void _closeTxnSearch() {
    if (!_txnSearchOpen && !_txnSearchPresented) return;
    _txnSearchFocus.unfocus();
    _txnSearchController.clear();
    _txnFilterController.setQuery('');
    if (mounted) setState(() => _txnSearchOpen = false);
    _txnSearchMotion.reverse().whenComplete(() {
      if (!mounted || _txnSearchOpen) return;
      setState(() => _txnSearchPresented = false);
    });
  }

  Widget _buildTxnFilterPopover(BuildContext context, VoidCallback close) =>
      TxnFilterPanel(
        controller: _txnFilterController,
        categories: widget.session.view.categories,
        now: widget.session.now,
        onClose: close,
      );

  /// 顶栏左侧药丸里的时间范围按钮：点开就是页面顶上那份范围菜单。
  ///
  /// 药丸由 [PageToolbar] 统一画，这颗按钮只是药丸最左边的一格。
  GlassButtonGroupItem _planningRangeItem(VoidCallback openPopover) {
    final color =
        Theme.of(context).appBarTheme.foregroundColor ??
        Theme.of(context).colorScheme.onSurface;
    return GlassButtonGroupItem(
      icon: KeyedSubtree(
        key: const ValueKey('planning-range-navbar'),
        child: Icon(
          Icons.calendar_month_outlined,
          size: PageToolbar.iconSizeOf(context),
          color: color,
        ),
      ),
      label: '时间范围',
      onTap: openPopover,
    );
  }

  /// 药丸里弹出的时间范围面板：与页面顶上的药丸共用同一份状态。
  Widget _buildPlanningRangePopover(BuildContext context, VoidCallback close) =>
      PlanningRangePanel(
        selected: _planningRange,
        onSelected: (range) {
          close();
          unawaited(_selectPlanningRange(range, null));
        },
        onCustom: () {
          close();
          unawaited(_pickPlanningCustomRange());
        },
      );

  /// 自定义区间：等弹层收完再开日历，避免两层玻璃叠在一起。
  Future<void> _pickPlanningCustomRange() async {
    await Future<void>.delayed(const Duration(milliseconds: 180));
    if (!mounted) return;
    await choosePlanningRange(
      context,
      value: PlanningRange.custom,
      selected: _planningRange,
      period: planningReportPeriod(
        now: widget.session.now,
        range: _planningRange,
        customRange: _planningCustomRange,
      ),
      now: widget.session.now,
      onSelected: _selectPlanningRange,
    );
  }

  @override
  void didUpdateWidget(HomePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final request = widget.reveal;
    if (request != null && !identical(request, oldWidget.reveal)) {
      _startReveal(request);
    }
  }

  Future<void> _openReconcileTodos() async {
    final todos = widget.session.view.reconciliationTodos;
    if (todos.isEmpty) return;
    final todo = await showReconciliationTodoSheet(
      context,
      todos: todos,
      isUnread: (id) => widget.uiPrefs?.isTodoUnread(id) ?? true,
      onMarkRead: (ids) =>
          widget.uiPrefs?.markTodosRead(ids) ?? Future<void>.value(),
    );
    if (!mounted) return;
    setState(() {});
    if (todo == null) return;
    await widget.uiPrefs?.markTodoRead(todo.id);
    if (!mounted) return;
    _revealTimer?.cancel();
    _revealTimer = null;
    switch (todo.kind) {
      case ReconciliationTodoKind.importBatch:
        _gotoTabPage(ThemePageKind.transactions);
        setState(() {
          _reveal = null;
          _reconcileId = todo.id;
        });
      case ReconciliationTodoKind.gap:
        _gotoTabPage(ThemePageKind.transactions);
        final day = todo.day;
        setState(() {
          _reconcileId = null;
          _reveal = day == null
              ? null
              : LedgerReveal(txnIds: const {}, day: day);
        });
        if (day == null) _showMessage('${todo.title}：${todo.detail}');
    }
  }

  void _startReveal(LedgerReveal request) {
    _gotoTabPage(ThemePageKind.transactions);
    if (request.reconcileLatest) {
      final view = widget.session.view;
      final todo = view.reconciliationTodos
          .where((item) => item.kind == ReconciliationTodoKind.importBatch)
          .firstOrNull;
      _revealTimer?.cancel();
      _revealTimer = null;
      if (todo == null) {
        _showMessage('这批账单没有需要人工对账的流水');
        setState(() => _reveal = null);
        return;
      }
      unawaited(widget.uiPrefs?.markTodoRead(todo.id));
      setState(() {
        _reveal = null;
        _reconcileId = todo.id;
      });
      return;
    }
    if (request.txnIds.isEmpty) {
      if (request.day == null) return;
      _revealTimer?.cancel();
      _revealTimer = null;
      setState(() => _reveal = request);
      return;
    }
    _revealTimer?.cancel();
    _revealTimer = Timer(_revealDuration, _clearReveal);
    setState(() => _reveal = request);
  }

  void _clearReveal() {
    _revealTimer?.cancel();
    _revealTimer = null;
    if (mounted && _reveal != null) setState(() => _reveal = null);
  }

  @override
  void dispose() {
    _revealTimer?.cancel();
    _captureSub?.cancel();
    _openTxnSub?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _captureReviewBar.dispose();
    widget.capture?.stop();
    _tabs.removeListener(_onTabChanged);
    _tabs.dispose();
    _txnFilterController.removeListener(_onTxnFilterChanged);
    _txnFilterController.dispose();
    _txnSearchCurve.dispose();
    _txnSearchMotion.dispose();
    _txnSearchFocus.dispose();
    _txnSearchController.dispose();
    for (final controller in _pageScrollControllers.values) {
      controller.dispose();
    }
    _trayFraction.dispose();
    _trayMinimize.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_refreshFromSourcesThenReview());
      unawaited(_consumePendingOpenTxn());
    }
  }

  Future<void> _refreshFromSourcesThenReview() async {
    await _refreshFromSources();
    await _consumePendingCaptureReview();
  }

  Future<void> _showCaptureOutcomeDialog({
    required String title,
    required String message,
  }) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title.isEmpty ? '截图未识别' : title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  /// 分享扩展只写一次性标记；真正打开卡片前先确保采集与派生已经完成。
  Future<void> _consumePendingCaptureReview() async {
    if (_consumePendingReview) return;
    _consumePendingReview = true;
    try {
      final pending = await widget.device.takePendingCaptureReview();
      if (!pending || !mounted) return;
      _markReviewRequested();
      _log('capture.review_request_consumed', {'entry': 'resume'});
      await widget.capture?.poll();
      await widget.session.reload();
      if (!mounted) return;
      setState(() {});
    } catch (error) {
      if (mounted) _showMessage('打开待入账失败：$error');
    } finally {
      _consumePendingReview = false;
    }
  }

  /// 快捷指令的识别在 App 回前台之后才落盘。启动时消费的一次性请求
  /// 可能早于事件写入，所以每次采集提交后再消费一次，避免跳转被竞态吃掉。
  Future<void> _consumeReviewAfterCommit(CaptureCommit report) async {
    var requested = false;
    try {
      requested = await widget.device.takePendingCaptureReview();
    } catch (error) {
      _log('capture.review_request_failed', {'error': '$error'});
    }
    if (!mounted) return;
    if (requested) {
      _markReviewRequested();
      _log('capture.review_request_consumed', {'entry': 'commit'});
    }
    // 自动进入只针对用户主动提交的截图；后台轮询不能把复核卡片顶出来。
    if (report.manualReceived <= 0) return;
    final explicit = _hasReviewRequest;
    final autoOpen = widget.uiPrefs?.autoOpenCaptureReview ?? false;
    if (!explicit && !autoOpen) return;
    // 只有本次识别真的新增了待入账才跳转；历史遗留的待入账不能顶替这次结果。
    if (!report.hasNewReview) {
      _clearReviewRequest();
      _log('capture.review_skipped_no_new_review', {
        'manualReceived': report.manualReceived,
        'explicit': explicit,
      });
      if (explicit) {
        // 用户主动识别（快捷指令 / 分享）却没有待入账：告诉原因，别静默吞掉。
        if (report.newTxns > 0) {
          await _showCaptureOutcomeDialog(
            title: '已并入已有流水',
            message: '已识别 ${report.newTxns} 笔并入账（与已有流水合并）',
          );
        } else if (report.mergedIntoExisting > 0) {
          // 识别成功、但账上早就有同一笔：合并进原记录，不是识别失败。
          await _showCaptureOutcomeDialog(
            title: '这笔已经记过了',
            message: _mergedIntoExistingMessage(report),
          );
        } else if (report.skipped > 0) {
          await _showCaptureOutcomeDialog(
            title: '截图已收到过',
            message: '这张截图已经收到过，没有重复入账',
          );
        } else {
          await _showCaptureOutcomeDialog(
            title: '截图未识别',
            message: '没有从这张截图里识别出可入账的流水',
          );
        }
      }
      return;
    }
    await _openCaptureReview();
  }

  /// 识别到的内容被合并进已有流水时，说清并到了哪一条，
  /// 不要再让用户以为截图没识别出来。
  String _mergedIntoExistingMessage(CaptureCommit report) {
    final byId = {
      for (final txn in widget.session.view.txnsOf()) txn.id: txn,
    };
    final targets = [
      for (final id in report.mergedIntoExistingIds)
        if (byId[id] != null) byId[id]!,
    ];
    if (targets.isEmpty) {
      return '识别到的内容与账上已有流水是同一笔，已合并进原记录，没有重复入账。';
    }
    final described = targets
        .take(2)
        .map((txn) {
          final title = txn.displayTitle.trim();
          final day = '${txn.occurredAt.month}月${txn.occurredAt.day}日';
          final amount = '¥ ${Money(txn.amountCents)}';
          return title.isEmpty ? '$day $amount' : '$day $amount · $title';
        })
        .join('；');
    final more = targets.length > 2 ? '等 ${targets.length} 笔' : '';
    return '识别到的内容与账上已有流水是同一笔（$described$more），'
        '已合并进原记录，没有重复入账。';
  }

  /// 自动跳转请求只在该次识别前后有效，避免隔了很久才误开待入账。
  static const _reviewRequestTtl = Duration(seconds: 30);

  void _markReviewRequested() {
    _reviewRequested = true;
    _reviewRequestedAt = DateTime.now();
  }

  bool get _hasReviewRequest {
    final at = _reviewRequestedAt;
    if (!_reviewRequested || at == null) return false;
    if (DateTime.now().difference(at) <= _reviewRequestTtl) return true;
    _reviewRequested = false;
    _reviewRequestedAt = null;
    return false;
  }

  void _clearReviewRequest() {
    _reviewRequested = false;
    _reviewRequestedAt = null;
  }

  void _log(String event, [Map<String, Object?>? fields]) {
    widget.capture?.diagnostics.log(LogLevel.info, event, fields);
  }

  Future<void> _openCaptureReview() async {
    if (_reviewSheetOpen || !mounted) return;
    if (widget.session.view.captureReviewTxns.isEmpty) {
      _clearReviewRequest();
      return;
    }
    _log('capture.review_opened', {
      'count': widget.session.view.captureReviewTxns.length,
    });
    _reviewSheetOpen = true;
    _clearReviewRequest();
    _trayMinimize.expand();
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (!reduceMotion) {
      try {
        await _captureReviewBar
            .animateTo(1, curve: Curves.easeInCubic)
            .orCancel;
      } on TickerCanceled {
        return;
      }
    } else {
      _captureReviewBar.value = 1;
    }
    if (!mounted) return;

    // 先卸载首页的顶栏和底栏，再推入透明路由。两处都是液态玻璃功能层；
    // 它们不能隔着透明页面继续可见，否则会和待入账页的顶层按钮叠画。
    setState(() => _captureReviewChromeHidden = true);
    try {
      await showCaptureReviewSheet(
        context,
        session: widget.session,
        editTxn: widget.editTxn,
        accountTrackingEnabled: widget.accountTrackingEnabled,
        onChanged: _refresh,
        advanceActions: _advanceActions,
        recurringActions: _recurringActions,
      );
    } finally {
      if (mounted) {
        setState(() => _captureReviewChromeHidden = false);
        if (reduceMotion) {
          _captureReviewBar.value = 0;
        } else {
          try {
            await _captureReviewBar
                .animateTo(0, curve: Curves.easeOutCubic)
                .orCancel;
          } on TickerCanceled {
            // 首页已销毁时由 AnimationController.dispose 收尾。
          }
        }
        _reviewSheetOpen = false;
        if (mounted) setState(() {});
      }
    }
  }

  /// 回到账本时把后台写过的 op 读回来，并立即 drain 一次采集队列，
  /// 不再等 20 秒轮询，也不要求用户手动点刷新。
  Future<void> _refreshFromSources() async {
    LocalBillImportReport? localReport;
    try {
      localReport = await widget.localBills?.syncShared();
    } catch (error) {
      if (mounted) _showMessage('导入分享的账单失败：$error');
    }
    try {
      await widget.session.reload();
    } catch (error) {
      if (mounted) _showMessage('刷新流水失败：$error');
    }
    await widget.capture?.poll();
    if (!mounted) return;
    setState(() {});
    unawaited(_refreshPlanReminders());
    final report = localReport;
    if (report != null && report.received > 0 && report.message.isNotEmpty) {
      _showMessage(report.message);
    }
  }

  void _refresh() {
    if (mounted) setState(() {});
    unawaited(_refreshPlanReminders());
  }

  /// 预约失败不打扰用户；下一次刷新 / 启动会再尝试。
  Future<void> _refreshPlanReminders() async {
    final scheduler = widget.reminderScheduler;
    if (scheduler == null || _refreshingReminders) return;
    _refreshingReminders = true;
    try {
      await PlanReminderService(scheduler: scheduler).refresh(widget.session);
    } catch (_) {
      // 预约失败不影响首页展示。
    } finally {
      _refreshingReminders = false;
    }
  }

  Future<void> _setFlow(Txn txn, FlowKind flow) async {
    if (flow == FlowKind.transfer) {
      if (!widget.accountTrackingEnabled) return;
      await _markTransfer(txn);
      return;
    }
    try {
      await widget.editTxn(txnId: txn.id, flow: flow);
      if (!mounted) return;
      _showMessage('已改为${_flowName(flow)}');
      _refresh();
    } catch (error) {
      if (mounted) _showMessage('修改状态失败：$error');
    }
  }

  /// 把已有流水改成资金转移：这条流水本身算一侧，用户补另一侧并决定是否补回。
  Future<void> _markTransfer(Txn txn) async {
    final current = widget.session.view.borrows
        .where((borrow) => borrow.id == 'transferMark:${txn.id}')
        .firstOrNull;
    final input = await showTransferMarkDialog(
      context,
      txn: txn,
      accounts: widget.session.view.accounts,
      current: current,
    );
    if (input == null || !mounted) return;

    try {
      await widget.editTxn(
        txnId: txn.id,
        flow: FlowKind.transfer,
        transferFromAccountId: input.fromAccountId,
        transferToAccountId: input.toAccountId,
        transferNeedsRepay: input.needsRepay,
      );
      if (!mounted) return;
      _showMessage(input.needsRepay ? '已改为资金转移，需要补回' : '已改为资金转移');
      _refresh();
    } catch (error) {
      if (mounted) _showMessage('修改状态失败：$error');
    }
  }

  Future<void> _reconcileDrop(String draggedId, String targetId) async {
    final view = widget.session.view;
    final dragged = view
        .txnsOf()
        .where((txn) => txn.id == draggedId)
        .firstOrNull;
    final target = view.txnsOf().where((txn) => txn.id == targetId).firstOrNull;
    if (dragged == null || target == null) return;
    if (dragged.amountCents != target.amountCents ||
        dragged.direction != target.direction ||
        dragged.accountId != target.accountId) {
      if (dragged.amountCents == target.amountCents &&
          dragged.direction != target.direction &&
          dragged.accountId != target.accountId) {
        final pair = await showLedgerDialog<bool>(
          context: context,
          builder: (context) => LedgerFormDialog(
            title: const Text('配对为资金转移？'),
            confirmLabel: '配对',
            onConfirm: () => Navigator.of(context).pop(true),
            cancelLabel: '不是',
          ),
        );
        if (pair == true && mounted) {
          try {
            await ConfirmTransferUseCase(session: widget.session)([
              draggedId,
              targetId,
            ]);
            _refresh();
            if (mounted) _showMessage('已配对为资金转移');
          } catch (error) {
            if (mounted) _showMessage('配对失败：$error');
          }
        }
        return;
      }
      _showMessage(
        widget.accountTrackingEnabled ? '金额、方向或账户不一致，不能合并' : '金额、方向或时间不一致，不能合并',
      );
      return;
    }
    try {
      await widget.confirmMerge([draggedId, targetId], keepTxnId: targetId);
      _refresh();
      if (!mounted) return;
      _showUndo('已合并', () => widget.confirmMerge.split([draggedId, targetId]));
    } catch (error) {
      if (mounted) _showMessage('合并失败：$error');
    }
  }

  Future<void> _reconcileDelete(String txnId) async {
    try {
      await widget.deleteTxn(txnId);
      _refresh();
      if (!mounted) return;
      _showUndo('已删除流水', () => widget.deleteTxn.restore(txnId));
    } catch (error) {
      if (mounted) _showMessage('删除失败：$error');
    }
  }

  void _showUndo(String message, Future<void> Function() undo) {
    showLedgerUndoSnackBar(
      context,
      message: message,
      onUndo: () => unawaited(_runUndo(undo)),
    );
  }

  Future<void> _runUndo(Future<void> Function() undo) async {
    try {
      await undo();
      if (mounted) _refresh();
    } catch (error) {
      if (mounted) _showMessage('撤销失败：$error');
    }
  }

  Future<void> _resolveMerge(List<Txn> candidates) async {
    final accountNames = {
      for (final account in widget.session.view.accounts)
        account.id: account.displayName,
    };
    final choice = await showMergeCandidateSheet(
      context,
      candidates: candidates,
      accountNames: widget.accountTrackingEnabled ? accountNames : const {},
      accountTrackingEnabled: widget.accountTrackingEnabled,
    );
    if (choice == null || !mounted) return;

    final ids = [for (final txn in candidates) txn.id];
    try {
      if (choice.merge) {
        await widget.confirmMerge(ids, keepTxnId: choice.keepTxnId);
        if (!mounted) return;
        _showMessage('已保留一条');
      } else {
        await widget.rejectMerge(ids);
        if (!mounted) return;
        _showMessage('已分别保留');
      }
      _refresh();
    } catch (error) {
      if (mounted) _showMessage('处理疑似同一笔失败：$error');
    }
  }

  /// 通知点开后按 id 找到流水；数据还没读回来时补一次 reload。
  Future<void> _openTxnById(String txnId) async {
    if (!mounted) return;
    _gotoTabPage(ThemePageKind.transactions);
    var txn = widget.session.view
        .txnsOf()
        .where((item) => item.id == txnId)
        .firstOrNull;
    if (txn == null) {
      try {
        await widget.session.reload();
      } catch (_) {
        // 找不到时下面统一提示，不把 reload 失败单独抛给界面。
      }
      if (!mounted) return;
      txn = widget.session.view
          .txnsOf()
          .where((item) => item.id == txnId)
          .firstOrNull;
    }
    if (txn == null) {
      _showMessage('通知对应的流水已不存在');
      return;
    }
    await _openTxnDetail(txn);
  }

  /// 冷启动时通知带的流水 id 存在原生侧，进首页后取一次；
  /// 热启动由 [TxnNotifier.openTxnRequests] 推送。
  Future<void> _consumePendingOpenTxn() async {
    if (_consumingOpenTxn) return;
    final txnId = await widget.notifier?.takePendingTxnId();
    if (txnId == null || txnId.isEmpty || !mounted) return;
    _consumingOpenTxn = true;
    try {
      await _openTxnById(txnId);
    } finally {
      _consumingOpenTxn = false;
    }
  }

  void _openItems({int initialTab = 0}) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => OpenItemsPage(
          session: widget.session,
          accountTrackingEnabled: widget.accountTrackingEnabled,
          onOpenBorrow: _openBorrow,
          onOpenAccount: _openAccount,
          onChanged: _refresh,
          initialTab: initialTab,
        ),
      ),
    );
  }

  Future<void> _openAccount(Account account) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AccountDetailPage(
          session: widget.session,
          claim: widget.claim,
          accountId: account.id,
        ),
      ),
    );
    _refresh();
  }

  Future<void> _openBorrow(Borrow borrow) async {
    final view = widget.session.view;
    final origin =
        view
            .txnsOf()
            .where(
              (txn) =>
                  txn.advanceId == borrow.id &&
                  txn.advanceRole == AdvanceRole.origin,
            )
            .firstOrNull ??
        view.txnsOf().where((txn) => txn.id == borrow.originTxnId).firstOrNull;
    if (origin == null) {
      _showMessage('这笔往来没有可打开的原始流水');
      return;
    }
    await _openTxnDetail(origin);
  }

  Future<void> _openTxnDetail(Txn txn) async {
    _clearReveal();
    var current = txn;
    if (widget.accountTrackingEnabled && txn.isAccountUnread) {
      // 用户打开详情即视为已读：这时才把流水落到应用默认账户。
      try {
        await widget.editTxn(txnId: txn.id, accountId: txn.accountId);
        current =
            widget.session.view
                .txnsOf()
                .where((item) => item.id == txn.id)
                .firstOrNull ??
            txn;
        if (mounted) {
          final name =
              widget.session.view.accounts
                  .where((item) => item.id == current.accountId)
                  .firstOrNull
                  ?.displayName ??
              current.accountId;
          _showMessage('已按默认账户「$name」记入');
        }
      } catch (error) {
        if (mounted) _showMessage('暂未记入默认账户：$error');
      }
    }
    if (!mounted) return;

    final view = widget.session.view;
    final txnsById = {for (final item in view.txnsOf()) item.id: item};
    // 只有两侧都还是「资金转移」时才把整组带进详情。某一侧被改成
    // 支出 / 收入后，这组已经拆开，按普通流水显示。
    final group = view.groups
        .where(
          (item) =>
              item.txnIds.contains(current.id) &&
              item.txnIds.every(
                (id) => txnsById[id]?.flow == FlowKind.transfer,
              ),
        )
        .firstOrNull;
    final members = group == null
        ? const <Txn>[]
        : [for (final id in group.txnIds) ?txnsById[id]];

    await showTxnDetailSheet(
      context,
      txn: current,
      view: view,
      transferGroup: group,
      transferMembers: members,
      accountTrackingEnabled: widget.accountTrackingEnabled,
      actionsFor: (target) => (
        setFlow: (flow) => widget.editTxn(txnId: target.id, flow: flow),
        setTransfer:
            ({
              String? fromAccountId,
              String? toAccountId,
              required bool needsRepay,
            }) => widget.editTxn(
              txnId: target.id,
              flow: FlowKind.transfer,
              transferFromAccountId: fromAccountId,
              transferToAccountId: toAccountId,
              transferNeedsRepay: needsRepay,
            ),
        setAccount: (accountId) =>
            widget.editTxn(txnId: target.id, accountId: accountId),
        setCounterparty: (counterparty) =>
            widget.editTxn(txnId: target.id, counterparty: counterparty),
        setDetails: ({String? title, int? amountCents, String? description}) =>
            widget.editTxn(
              txnId: target.id,
              title: title,
              amountCents: amountCents,
              description: description,
            ),
        setCategory: (categoryId) => widget.editTxn(
          txnId: target.id,
          categoryId: categoryId,
          clearCategory: categoryId == null,
        ),
        delete: () => _deleteTxnOrTransfer(target),
        onChanged: _refresh,
      ),
      advanceActions: _advanceActions,
      recurringActions: _recurringActions,
      planLinkActions: txnPlanLinkActionsFor(widget.session),
      onOpenTxn: _openTxnDetail,
    );
    if (mounted) _refresh();
  }

  /// 删除资金转移时两侧一起移除；已经拆开的流水只删自己。
  Future<void> _deleteTxnOrTransfer(Txn txn) async {
    final view = widget.session.view;
    final txnsById = {for (final item in view.txnsOf()) item.id: item};
    final group = view.groups
        .where(
          (item) =>
              item.txnIds.contains(txn.id) &&
              item.txnIds.every(
                (id) => txnsById[id]?.flow == FlowKind.transfer,
              ),
        )
        .firstOrNull;
    for (final id in (group?.txnIds ?? [txn.id]).toSet()) {
      await widget.deleteTxn(id);
    }
  }

  /// 这条流水已经挂的周期事件规则；徽标与「修改周期」用。
  RecurringRule? _recurringRuleOf(Txn txn) => widget.session.planning.rules
      .where(
        (rule) =>
            rule.stoppedFrom == null &&
            rule.versions.any((version) => version.sourceTxnId == txn.id),
      )
      .firstOrNull;

  /// 流水行的直接操作：点 icon 改类型、点金额改金额、长按待收/周期/删除。
  TxnRowActions get _rowActions => TxnRowActions(
    classify: (txn) async {
      await classifyTxnEntry(
        context,
        txn: txn,
        tree: widget.session.view.categories,
        setFlow: (flow) => _setFlow(txn, flow),
        setCategory: (categoryId) => widget.editTxn(
          txnId: txn.id,
          categoryId: categoryId,
          clearCategory: categoryId == null,
        ),
        markTransfer: () async {
          await _markTransfer(txn);
          return true;
        },
        markAdvance: (payable) => markTxnAdvance(
          context,
          txn: txn,
          view: widget.session.view,
          payable: payable,
          advanceActions: _advanceActions,
          onChanged: _refresh,
          accountTrackingEnabled: widget.accountTrackingEnabled,
        ),
        allowTransfer: widget.accountTrackingEnabled,
      );
      _refresh();
    },
    editAmount: (txn) => editTxnAmountViaSheet(
      context,
      txn: txn,
      setDetails: ({title, amountCents, description}) => widget.editTxn(
        txnId: txn.id,
        title: title,
        amountCents: amountCents,
        description: description,
      ),
      onChanged: _refresh,
    ),
    markAdvance: (txn) => markTxnAdvance(
      context,
      txn: txn,
      view: widget.session.view,
      payable: txn.flow == FlowKind.income,
      advanceActions: _advanceActions,
      onChanged: _refresh,
      accountTrackingEnabled: widget.accountTrackingEnabled,
    ),
    recurring: (txn, group) {
      final rule = _recurringRuleOf(txn);
      return editTxnRecurring(
        context,
        txn: txn,
        transferGroup: group,
        recurringActions: _recurringActions,
        existingRuleId: rule?.id,
        existingVersion: rule == null ? null : rule.versionAt(txn.occurredAt),
        onChanged: _refresh,
        allowInstallment: txnAllowsInstallment(widget.session.view, txn),
      );
    },
    delete: (txn, group) => confirmDeleteTxn(
      context,
      txn: txn,
      isTransfer: group != null,
      delete: () => _deleteTxnOrTransfer(txn),
      onChanged: _refresh,
    ),
    recurringRuleOf: _recurringRuleOf,
    showTransfer: widget.accountTrackingEnabled,
  );

  Future<void> _openWechatTransfers() async {
    final view = widget.session.view;
    final inbox = view.wechatTransferInbox;
    final txnsById = {for (final txn in view.txnsOf()) txn.id: txn};
    final transfersById = {
      for (final transfer in inbox.transfers) transfer.transferId: transfer,
    };
    await showWechatTransferInboxSheet(
      context,
      inbox: inbox,
      txnsById: txnsById,
      accounts: widget.accountTrackingEnabled ? view.accounts : const [],
      accountTrackingEnabled: widget.accountTrackingEnabled,
      onAssignAccount: (transfer) async {
        final hint = await showWechatTransferAccountSheet(
          context,
          transfer: transfer,
          accounts: view.accounts,
        );
        if (hint == null || !mounted) return;
        await AssignWechatTransferAccountUseCase(session: widget.session)(
          transferId: transfer.transferId,
          accountHint: hint,
        );
        _refresh();
      },
      onAssignAccountHint: (transfer, hint) async {
        await AssignWechatTransferAccountUseCase(session: widget.session)(
          transferId: transfer.transferId,
          accountHint: hint,
        );
        _refresh();
      },
      onMatch: (notice) async {
        final candidates = [
          for (final id in notice.candidateTransferIds)
            if (transfersById[id] != null) transfersById[id]!,
        ];
        final transferId = await showWechatTransferMatchSheet(
          context,
          notice: notice,
          candidates: candidates,
          accountTrackingEnabled: widget.accountTrackingEnabled,
          available: [
            for (final transfer in inbox.transfers)
              if (transfer.state == WechatTransferEventKind.initiated) transfer,
          ],
        );
        if (transferId == null || !mounted) return;
        await MatchWechatTransferUseCase(session: widget.session)(
          sourceRawId: notice.sourceRawId,
          transferId: transferId,
        );
        _refresh();
      },
      onAdd: (notice) async {
        await _addWechatTransferNotice(notice);
      },
      onIgnore: (sourceRawId) async {
        await IgnoreWechatTransferUseCase(session: widget.session)(
          sourceRawId: sourceRawId,
        );
        _refresh();
      },
      onTxnTap: _openTxnDetail,
    );
    if (mounted) _refresh();
  }

  Future<void> _addWechatTransferNotice(WechatTransferNotice notice) async {
    final result = await showAddTxnDialog(
      context,
      view: widget.session.view,
      now: widget.session.now,
      autoFocusAmount: notice.amountCents == null,
      accountTrackingEnabled: widget.accountTrackingEnabled,
      defaults: ManualTxnDefaults(
        flow: FlowKind.expense,
        amountCents: notice.amountCents,
        occurredAt: notice.receivedAt ?? notice.occurredAt,
        description: '微信转账',
        requireAccountChoice: widget.accountTrackingEnabled,
      ),
      planCandidates: _planCandidatesFor,
      planPaging: entryPlanPagingFor(widget.session),
      repaymentPlans: widget.session.smartRepaymentPlans.profiles,
    );
    if (result is! AddTxnEntry || !mounted) return;
    final input = result.input;
    final beforeTxnIds = widget.session.view
        .txnsOf()
        .map((txn) => txn.id)
        .toSet();
    String? txnId;
    try {
      txnId = await widget.addTxn(
        accountHint: input.accountHint,
        amountCents: input.amountCents,
        flow: input.flow,
        direction: input.direction,
        occurredAt: input.occurredAt,
        description: input.description,
        categoryId: input.categoryId,
        transferFromAccountHint: input.transfer?.fromAccountHint,
        transferToAccountHint: input.transfer?.toAccountHint,
        transferAmountCents: input.transfer?.amountCents,
        transferNeedsRepay: input.transfer?.needsRepay ?? false,
        smartRepaymentPlanId: input.smartRepaymentPlanId,
      );
    } catch (error) {
      if (mounted) _showMessage('添加流水失败：$error');
      return;
    }
    if (!mounted) return;

    final repaymentPlanSaved = await _assignSmartRepaymentPlan(
      txnId: txnId,
      input: input,
    );
    if (!mounted) return;

    await _linkPlanOf(input, beforeTxnIds);
    if (!mounted) return;

    if (txnId != null &&
        input.flow == FlowKind.expense &&
        input.transfer == null) {
      await HandleWechatTransferUseCase(session: widget.session)(
        sourceRawIds: notice.sourceRawIds.isEmpty
            ? [notice.sourceRawId]
            : notice.sourceRawIds,
        txnId: txnId,
      );
    }
    if (!mounted) return;
    if (repaymentPlanSaved) _showMessage('已保存流水');
    _refresh();
  }

  Future<void> _reviewPending(PendingItem item) async {
    switch (item.kind) {
      case PendingKind.mergeCandidate:
        final txnsById = {
          for (final txn in widget.session.view.txnsOf()) txn.id: txn,
        };
        final candidates = [
          for (final id in item.candidateTxnIds)
            if (txnsById[id] != null) txnsById[id]!,
        ];
        if (candidates.length < 2) {
          _showMessage('这条待确认记录已不存在');
          return;
        }
        await _resolveMerge(candidates);
      case PendingKind.pathCandidate:
        if (item.candidatePaths.isEmpty) {
          _showMessage('这条待确认记录已不存在');
          return;
        }
        await _resolvePath(item.candidatePaths);
      case PendingKind.advanceIssue:
        final txnId = item.txnId;
        if (txnId == null) {
          // 没有可点的流水（例如结算腿对不上）：说明原因后带去往来页处理，
          // 别只弹一句话就结束。
          _showMessage(item.message);
          _openItems();
          return;
        }
        await _openTxnById(txnId);
      default:
        return;
    }
  }

  /// 确认或否认一组「订单 / 支付 / 资金腿」属于同一次支付。
  Future<void> _resolvePath(List<List<String>> candidatePaths) async {
    final view = widget.session.view;
    final txnsById = {for (final txn in view.txnsOf()) txn.id: txn};
    final accountNames = {
      for (final account in view.accounts) account.id: account.displayName,
    };
    final choice = await showPaymentPathSheet(
      context,
      candidatePaths: candidatePaths,
      txnsById: txnsById,
      accountNames: widget.accountTrackingEnabled ? accountNames : const {},
    );
    if (choice == null || !mounted) return;

    try {
      if (choice.confirm) {
        await widget.linkPaths.confirm(txnIds: choice.txnIds);
        if (!mounted) return;
        _showMessage('已确认支付路径');
      } else {
        await widget.linkPaths.reject(txnIds: choice.txnIds);
        if (!mounted) return;
        _showMessage('已按不同支付保留');
      }
      _refresh();
    } catch (error) {
      if (mounted) _showMessage('处理支付路径失败：$error');
    }
  }

  /// 「记一笔」里的候选计划：真实收支都可关联任意有效计划。
  List<TxnPlanCandidate> _planCandidatesFor(
    FlowKind flow,
    DateTime occurredAt,
  ) => planCandidatesForEntry(
    widget.session,
    flow: flow,
    occurredAt: occurredAt,
  );

  /// 把刚记下的消费归到智能还款计划。关闭账户功能时，这份归属关系是
  /// 还款计划能看见这笔消费的唯一入口；账户功能开启时也兼容尚未建号的
  /// 内置负债计划。
  Future<bool> _assignSmartRepaymentPlan({
    required String? txnId,
    required ManualTxnInput input,
  }) async {
    final planId = input.smartRepaymentPlanId;
    if (planId == null) return true;
    if (txnId == null) return false;
    final txn = widget.session.view
        .txnsOf()
        .where((item) => item.id == 'manual:$txnId')
        .firstOrNull;
    if (txn == null) {
      if (mounted) _showMessage('流水已保存，但没有找到对应的还款计划归属');
      return false;
    }
    try {
      await SmartRepaymentPlanUseCase(session: widget.session)
          .assignExpense(txnId: txn.id, profileId: planId);
      return true;
    } catch (error) {
      if (mounted) _showMessage('流水已保存，但记入智能还款计划失败：$error');
      return false;
    }
  }

  /// 记一笔时直接选了计划：流水落账后再按这笔金额归属过去。
  ///
  /// 归属只写结算记录，不改流水、不动余额；失败也只提示，不回滚流水。
  Future<void> _linkPlanOf(
    ManualTxnInput input,
    Set<String> beforeTxnIds,
  ) async {
    final link = input.planLink;
    if (link == null) return;
    final created = widget.session.view
        .txnsOf()
        .where((txn) => !beforeTxnIds.contains(txn.id))
        .toList();
    if (created.length != 1) return;
    final txn = created.single;
    try {
      await linkTxnToPlan(
        widget.session,
        txn: txn,
        nodeId: link.nodeId,
        amountCents: txn.amountCents,
      );
    } catch (error) {
      if (mounted) _showMessage('流水已保存，但关联计划失败：$error');
    }
  }

  Future<void> _addTxn() async {
    final autoFocusAmount = !_addTxnOpened;
    _addTxnOpened = true;
    final result = await showAddTxnDialog(
      context,
      view: widget.session.view,
      now: widget.session.now,
      autoFocusAmount: autoFocusAmount,
      accountTrackingEnabled: widget.accountTrackingEnabled,
      planCandidates: _planCandidatesFor,
      planPaging: entryPlanPagingFor(widget.session),
      repaymentPlans: widget.session.smartRepaymentPlans.profiles,
    );
    if (result == null || !mounted) return;

    switch (result) {
      case AddOpenItemEntry(:final input):
        await _createOpenItem(input, planMode: result.planMode);
      case AddTxnEntry(:final input):
        await _createTxn(input);
    }
  }

  Future<void> _createTxn(ManualTxnInput input) async {
    final beforeTxnIds = widget.session.view
        .txnsOf()
        .map((txn) => txn.id)
        .toSet();
    String? txnId;
    try {
      txnId = await widget.addTxn(
        accountHint: input.accountHint,
        amountCents: input.amountCents,
        flow: input.flow,
        direction: input.direction,
        occurredAt: input.occurredAt,
        description: input.description,
        categoryId: input.categoryId,
        transferFromAccountHint: input.transfer?.fromAccountHint,
        transferToAccountHint: input.transfer?.toAccountHint,
        transferAmountCents: input.transfer?.amountCents,
        transferNeedsRepay: input.transfer?.needsRepay ?? false,
        smartRepaymentPlanId: input.smartRepaymentPlanId,
      );
    } catch (error) {
      if (mounted) _showMessage('添加流水失败：$error');
      return;
    }
    if (!mounted) return;

    final repaymentPlanSaved = await _assignSmartRepaymentPlan(
      txnId: txnId,
      input: input,
    );
    if (!mounted) return;

    await _linkPlanOf(input, beforeTxnIds);
    if (!mounted) return;

    var planned = false;
    final planMode = input.planMode;
    if (txnId != null && planMode != null) {
      // 写入用例返回的是证据 op id；派生后的流水 id 可能带来源前缀，
      // 所以用写入前后的差集找到刚保存的这条普通流水。
      final created = widget.session.view.txnsOf().where(
        (item) => !beforeTxnIds.contains(item.id),
      );
      final txn = created.length == 1 ? created.single : null;
      if (txn != null) {
        final result = await editTxnRecurring(
          context,
          txn: txn,
          transferGroup: null,
          recurringActions: _recurringActions,
          existingRuleId: null,
          existingVersion: null,
          onChanged: _refresh,
          preferredMode: planMode,
        );
        planned = result != null;
      }
    }
    if (!mounted) return;
    if (!planned && repaymentPlanSaved) {
      _showMessage(
        input.flow == FlowKind.transfer
            ? '已保存资金转移'
            : input.transfer == null
            ? '已保存流水'
            : '已保存流水与资金转移',
      );
    }
    _refresh();
  }

  Future<void> _createOpenItem(
    OpenItemInput input, {
    RecurringPlanMode? planMode,
  }) async {
    final payable = input.kind == OpenItemKind.payable;
    late final String borrowId;
    try {
      if (input.partyIsNew) {
        try {
          await PartyUseCase(session: widget.session).add(
            input.party,
            kind: payable ? PartyKind.payable : PartyKind.receivable,
          );
        } catch (_) {
          // 同名对象已经存在时不用再写一次。
        }
      }
      if (payable) {
        borrowId = await _advances.createPayable(
          externalParty: input.party,
          amountCents: input.amountCents,
          borrowedAt: input.borrowedAt,
          dueAt: input.dueAt,
          reason: input.reason,
          accountId: input.accountId,
          settleToOrigin: input.settleToOrigin,
        );
      } else {
        borrowId = await _advances.createReceivable(
          externalParty: input.party,
          amountCents: input.amountCents,
          borrowedAt: input.borrowedAt,
          dueAt: input.dueAt,
          reason: input.reason,
          accountId: input.accountId,
          settleToOrigin: input.settleToOrigin,
        );
      }
    } catch (error) {
      if (mounted) _showMessage('添加往来失败：$error');
      return;
    }
    if (!mounted) return;
    var planned = false;
    if (planMode != null) {
      planned = await _planNewOpenItem(input, borrowId, planMode);
    }
    if (!mounted) return;
    if (!planned) {
      _showMessage(payable ? '已保存待还' : '已保存待收');
    }
    _refresh();
  }

  Future<bool> _planNewOpenItem(
    OpenItemInput input,
    String borrowId,
    RecurringPlanMode mode,
  ) async {
    final params = await showRecurringParamsDialog(
      context,
      mode: mode,
      anchor: input.borrowedAt,
      now: widget.session.now,
    );
    if (params == null || !mounted) return false;
    var amountCents = input.amountCents;
    if (mode == RecurringPlanMode.installment) {
      final count = recurringPeriodCount(
        firstDueAt: params.firstDueAt,
        recurrence: params.recurrence,
        endDate: params.endDate,
      );
      if (count > 1) amountCents = (amountCents / count).ceil();
    }
    try {
      await _recurringActions.createFromTxn(
        RecurringFromTxn(
          kind: input.kind == OpenItemKind.payable
              ? PlanKind.payable
              : PlanKind.receivable,
          title: input.party,
          amountCents: amountCents,
          sourceTxnId: '',
          firstDueAt: params.firstDueAt,
          recurrence: params.recurrence,
          endDate: params.endDate,
          advanceId: borrowId,
        ),
      );
    } catch (error) {
      if (mounted) _showMessage('创建计划失败：$error');
      return false;
    }
    if (mounted) {
      _showMessage(mode == RecurringPlanMode.installment ? '已创建分期' : '已创建周期');
    }
    return true;
  }

  Future<void> _batchSetFlow(Set<String> ids, FlowKind flow) async {
    var done = 0;
    for (final id in ids) {
      try {
        await widget.editTxn(txnId: id, flow: flow);
        done++;
      } catch (error) {
        if (mounted) {
          _showMessage('批量改类型失败：$error');
          break;
        }
      }
    }
    if (done > 0 && mounted) {
      _showMessage('已改类型 \$done 笔');
      _refresh();
    }
  }

  Future<void> _batchDelete(Set<String> ids) async {
    var done = 0;
    for (final id in ids) {
      try {
        await widget.deleteTxn(id);
        done++;
      } catch (error) {
        if (mounted) {
          _showMessage('批量删除失败：$error');
          break;
        }
      }
    }
    if (done > 0 && mounted) {
      _showMessage('已删除 \$done 笔');
      _refresh();
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  /// 系统返回：先结束编辑、回到首页页签，已在首页时连按两次才退出应用。
  void _handleBack() {
    if (context.getInheritedWidgetOfExactType<ThemeEditScope>() != null) {
      widget.onCancelThemeEdit?.call();
      return;
    }
    if (_tabs.index != 0) {
      _tabs.animateTo(0);
      return;
    }
    final now = DateTime.now();
    final last = _lastBackAt;
    if (last != null && now.difference(last) < const Duration(seconds: 2)) {
      _lastBackAt = null;
      SystemNavigator.pop();
      return;
    }
    _lastBackAt = now;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text('再按一次返回键退出应用'),
          duration: Duration(seconds: 2),
        ),
      );
  }

  /// 调试包专用：按当前规则重新 fold + derive 全部历史流水。
  Future<void> _reload() async {
    setState(() => _reloading = true);
    try {
      await widget.session.reload();
      if (!mounted) return;
      _showMessage('已重新处理 ${widget.session.view.txnsOf().length} 笔流水');
      _refresh();
    } catch (error) {
      if (mounted) _showMessage('重新处理失败：$error');
    } finally {
      if (mounted) setState(() => _reloading = false);
    }
  }

  void _toggleHomeSettings() {
    if (widget.uiPrefs == null) {
      _gotoTabPage(ThemePageKind.settings);
      return;
    }
    final opening = !_homeSettingsExpanded;
    setState(() => _homeSettingsExpanded = opening);
    if (!opening) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _homeSettingsKey.currentContext;
      if (!mounted || target == null) return;
      Scrollable.ensureVisible(
        target,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      );
    });
  }

  /// 按页面语义跳页签；报表并入流水页后不再写死下标。
  void _gotoTabPage(ThemePageKind kind) {
    final index = _tabPageKinds.indexOf(kind);
    if (index >= 0) _tabs.animateTo(index);
  }

  /// 首页提示条的编辑弹层；配置落在界面偏好里，口径不跟着变。
  Future<void> _editHomeStrips() async {
    final prefs = widget.uiPrefs;
    if (prefs == null) return;
    final result = await showHomeStripsEditSheet(
      context,
      settings: prefs.homeStrips,
    );
    if (result == null) return;
    await prefs.setHomeStrips(result);
    if (mounted) setState(() {});
  }

  /// 骨架来自界面偏好，不跟随主题包。
  PageShell get _shell => widget.uiPrefs?.pageShell ?? PageShell.tray;

  @override
  Widget build(BuildContext context) {
    final view = widget.session.view;
    final now = widget.session.now;
    final captureReview = view.captureReviewTxns;
    final pending = view.pending
        .where(
          (item) =>
              item.kind == PendingKind.mergeCandidate ||
              item.kind == PendingKind.pathCandidate ||
              item.kind == PendingKind.advanceIssue,
        )
        .toList();
    final todos = view.reconciliationTodos;
    final unreadTodos = todos
        .where((todo) => widget.uiPrefs?.isTodoUnread(todo.id) ?? true)
        .length;
    ReconciliationTodo? reconciliation;
    for (final todo in todos) {
      if (todo.id == _reconcileId) {
        reconciliation = todo;
        break;
      }
    }
    final editSession = ThemeEditScope.maybeOf(context);
    // 提示条数字：待收 / 待还是债务的时间窗切片，预计转移来自计划层，
    // 两套口径分开算，永不合计。
    final strips =
        widget.uiPrefs?.homeStrips ?? const HomeStripsSettings.fallback();
    final homePeriod = _homeContentPeriod(now, strips.flowPeriod);
    final monthDues = deriveWindowDues(
      view: view,
      planning: widget.session.planning,
      start: DateTime(now.year, now.month, 1),
      end: DateTime(now.year, now.month + 1, 1),
    );
    final upcomingDues = deriveWindowDues(
      view: view,
      planning: widget.session.planning,
      start: DateTime(now.year, now.month, now.day),
      end: DateTime(now.year, now.month, now.day + strips.upcomingDays),
    );
    final appBar = _buildAppBar(context, unreadTodos);
    final contentTopInset =
        MediaQuery.paddingOf(context).top + (appBar?.preferredSize.height ?? 0);

    final tabPages = <Widget>[
      // 首页：本月收支 + 提示条 + 行动卡 + 本月明细，保持干净。
      TxnsView(
        view: view,
        now: now,
        basis: widget.statsBasis,
        scrollController: _pageScrollControllers[ThemePageKind.home],
        initialPreset: TxnRangePreset.thisMonth,
        fixedRange: DateTimeRange(
          start: homePeriod.start,
          end: homePeriod.end.subtract(const Duration(microseconds: 1)),
        ),
        showMonthHeaders:
            strips.flowPeriod == HomeFlowPeriod.quarter ||
            strips.flowPeriod == HomeFlowPeriod.year,
        contentTopInset: contentTopInset,
        showFilters: false,
        accountTrackingEnabled: widget.accountTrackingEnabled,
        onTxnTap: _openTxnDetail,
        onSetFlow: _setFlow,
        onMergeTap: _resolveMerge,
        onPathTap: _resolvePath,
        rowActions: _rowActions,
        onAddTxn: _addTxn,
        onImport: widget.onImport,
        onShowAll: () => _gotoTabPage(ThemePageKind.transactions),
        footer: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: TextButton.icon(
            key: const ValueKey('home-view-all'),
            onPressed: () => _gotoTabPage(ThemePageKind.transactions),
            icon: const Icon(Icons.unfold_more_rounded),
            label: const Text('看全部流水'),
          ),
        ),
        header: Padding(
          padding: EdgeInsets.fromLTRB(
            context.ledgerSpacing.pagePadding,
            8,
            context.ledgerSpacing.pagePadding,
            8,
          ),
          child: Column(
            children: [
              AnimatedSize(
                duration: const Duration(milliseconds: 300),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: _homeSettingsExpanded
                    ? Padding(
                        key: _homeSettingsKey,
                        padding: const EdgeInsets.only(bottom: 12),
                        child: HomeContentSettingsCard(
                          prefs: widget.uiPrefs!,
                          onChanged: () {
                            if (mounted) setState(() {});
                          },
                          onClose: _toggleHomeSettings,
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
              _MonthCard(
                view: view,
                now: now,
                basis: widget.statsBasis,
                obscured: _amountsHidden,
                budget: _displayBudgetEnvelope(widget.session.budgetNow),
                guidance: widget.session.spendingGuidance,
                onToggleObscured: () =>
                    setState(() => _amountsHidden = !_amountsHidden),
              ),
              const SizedBox(height: 12),
              HomeStripsSection(
                month: monthDues,
                upcoming: upcomingDues,
                settings: strips,
                upcomingLabel: '未来 ${strips.upcomingDays} 天',
                obscured: _amountsHidden,
                onOpenReceivables: _openItems,
                onOpenPayables: () => _openItems(initialTab: 1),
                onOpenPlannedTransfers: () =>
                    _gotoTabPage(ThemePageKind.planning),
              ),
              if (strips.showCalendar) ...[
                const SizedBox(height: 12),
                ThemeEditTarget(
                  kind: ThemeComponentKind.card,
                  child: PlanningCalendarCard(
                    period: homePeriod,
                    today: now,
                    entries: planningCalendarEntriesForSession(
                      session: widget.session,
                      flows: widget.session.planning.flows,
                    ),
                    timeline: widget.session.cashTimeline(end: homePeriod.end),
                  ),
                ),
              ],
              if (widget.capture != null &&
                  defaultTargetPlatform != TargetPlatform.iOS &&
                  (widget.uiPrefs?.privacyAccepted ?? true))
                ThemeEditTarget(
                  kind: ThemeComponentKind.card,
                  child: PageCaptureAlertCard(
                    runner: widget.capture!,
                    prefs: widget.uiPrefs,
                    onEnable: () =>
                        unawaited(widget.device.openAccessibilitySettings()),
                    onOpenSettings: () => _gotoTabPage(ThemePageKind.settings),
                    dismissed: _pageAlertDismissed,
                    onDismiss: () => setState(() => _pageAlertDismissed = true),
                  ),
                ),
              if (pending.isNotEmpty)
                ThemeEditTarget(
                  kind: ThemeComponentKind.card,
                  child: _PendingCard(
                    count: pending.length,
                    onTap: () => _reviewPending(pending.first),
                  ),
                ),
              if (captureReview.isNotEmpty)
                ThemeEditTarget(
                  kind: ThemeComponentKind.card,
                  child: _CaptureReviewCard(
                    count: captureReview.length,
                    onTap: () => unawaited(_openCaptureReview()),
                  ),
                ),
              ThemeEditTarget(
                kind: ThemeComponentKind.card,
                child: WechatTransferCard(
                  inbox: view.wechatTransferInbox,
                  accountTrackingEnabled: widget.accountTrackingEnabled,
                  onTap: _openWechatTransfers,
                ),
              ),
            ],
          ),
        ),
      ),
      // 流水：完整浏览、筛选、批量与对账；汇总（原报表页签）内嵌其中。
      TxnsView(
        key: _txnsKey,
        view: view,
        now: now,
        basis: widget.statsBasis,
        filterController: _txnFilterController,
        scrollController: _pageScrollControllers[ThemePageKind.transactions],
        contentTopInset: contentTopInset,
        summaryView: ReportPage(
          key: _reportKey,
          session: widget.session,
          editTxn: widget.editTxn,
          batchMode: _batchMode,
          contentTopInset: contentTopInset,
        ),
        initialMode: _txnsMode,
        accountTrackingEnabled: widget.accountTrackingEnabled,
        onModeChanged: (mode) {
          if (_txnsMode == mode) return;
          setState(() => _txnsMode = mode);
          // 下次打开沿用这个视图；筛选条件仍只在本页内保留。
          unawaited(
            widget.uiPrefs?.setTxnsViewMode(mode) ?? Future<void>.value(),
          );
        },
        reveal: _reveal,
        onRevealDismiss: _clearReveal,
        reconciliation: reconciliation,
        onReconciliationExit: () => setState(() => _reconcileId = null),
        onReconcileDrop: _reconcileDrop,
        onReconcileDelete: _reconcileDelete,
        onTxnTap: _openTxnDetail,
        onSetFlow: _setFlow,
        onMergeTap: _resolveMerge,
        onPathTap: _resolvePath,
        rowActions: _rowActions,
        batchMode: _batchMode,
        onBatchExit: () => setState(() => _batchMode = false),
        onBatchSetFlow: _batchSetFlow,
        onBatchLinkPlan: (ids) => linkSelectedTxnsToPlan(
          context: context,
          session: widget.session,
          txnIds: ids,
        ),
        onBatchDelete: _batchDelete,
        onBatchSelectionChanged: (selection) {
          if (mounted) setState(() => _txnBatchSelection = selection);
        },
        onAddTxn: _addTxn,
        onImport: widget.onImport,
      ),
      if (widget.accountTrackingEnabled) ...[
        // 账户：总资产、待收、待还与账户列表。
        AccountsView(
          key: _accountsKey,
          session: widget.session,
          claim: widget.claim,
          accountPrefs: widget.accountPrefs,
          merge: widget.merge,
          contentTopInset: contentTopInset,
          onChanged: _refresh,
          onImport: widget.onImport,
          batchMode: _batchMode,
          onBatchExit: () => setState(() => _batchMode = false),
          header: _AssetsCard(view: view, obscured: _amountsHidden),
        ),
      ],
      // 规划：预算与未来收支（计划的口径）。
      PlanningOverviewPage(
        key: _planningKey,
        session: widget.session,
        onChanged: _refresh,
        accountTrackingEnabled: widget.accountTrackingEnabled,
        contentTopInset: contentTopInset,
        range: _planningRange,
        customRange: _planningCustomRange,
        onRangeChanged: _selectPlanningRange,
        collapseProgress: _planningCollapse,
      ),
      SettingsPage(
        capture: widget.capture,
        notifier: widget.notifier,
        uiPrefs: widget.uiPrefs,
        themePreference: widget.themePreference,
        onThemeChanged: widget.onThemeChanged,
        statsBasis: widget.statsBasis,
        onStatsBasisChanged: widget.onStatsBasisChanged,
        onGlassModeChanged: widget.onGlassModeChanged,
        onLiquidGlassStrengthChanged: widget.onLiquidGlassStrengthChanged,
        device: widget.device,
        session: widget.session,
        accountPrefs: widget.accountPrefs,
        accountTrackingEnabled: widget.accountTrackingEnabled,
        localData: widget.localData,
        opCount: widget.session.evidence.seen.length,
        dataDirectory: widget.dataDirectory,
        pageExtensions: widget.pageExtensions,
        themePacks: widget.themePacks,
        themeId: widget.themeId,
        onThemePackChanged: widget.onThemePackChanged,
        resolveThemeFont: widget.resolveThemeFont,
        onChanged: _refresh,
        onImport: widget.onImport,
        onReload: _reload,
        reloading: _reloading,
        onStartThemeEdit: widget.onStartBackgroundEdit ?? _enterThemeEdit,
        showAppBar: false,
        contentTopInset: contentTopInset,
      ),
    ];

    final edit = editSession;
    final editing = edit != null;
    // 背景编辑只预览：页面不再响应点击与长按，换页仍由外层 TabBarView 处理。
    final backgroundOnly = editing && widget.themeEditBackgroundOnly;
    // 只有底部托盘会读取玻璃档位与参数。托盘有透明或模糊时，让页面
    // 内容延伸到它后面，否则材质只能采到 Scaffold 的纯色底。
    final trayEffects = context.ledgerEffects;
    final trayGlass = context.ledgerTrayGlass;
    final trayMode = GlassEffectScope.maybeOf(context);
    final glassOn =
        _shell == PageShell.tray &&
        !MediaQuery.highContrastOf(context) &&
        (trayMode == GlassEffectMode.liquid ||
            (trayGlass.trayGlass.regular?.opacity ?? 1) < 1 ||
            (trayGlass.trayGlass.regular?.blur ?? 0) > 0 ||
            trayEffects.navigationSurfaceOpacity < 1 ||
            trayEffects.hasNavigationBlur);
    final bottomBar = _buildBottomBar(context);
    final scaffold = Scaffold(
      extendBody: glassOn,
      extendBodyBehindAppBar: appBar != null,
      appBar: _captureReviewChromeHidden ? null : appBar,
      body: ThemeEditBackground(
        child: LayoutBuilder(
          builder: (context, constraints) {
            return NotificationListener<ScrollNotification>(
              onNotification: (notification) {
                _trayMinimize.handleNotification(notification);
                _handleChromeScroll(notification);
                return false;
              },
              child: _withBackdrop(
                context,
                KeyedSubtree(
                  child: TabBarView(
                    controller: _tabs,
                    physics: ledgerTabSwipePhysics,
                    children: [
                      for (var i = 0; i < tabPages.length; i++)
                        _withPageScroll(
                          i,
                          _themedPage(
                            i,
                            backgroundOnly
                                ? IgnorePointer(child: tabPages[i])
                                : tabPages[i],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
      bottomNavigationBar: _captureReviewChromeHidden || bottomBar == null
          ? null
          : AnimatedBuilder(
              animation: _captureReviewBar,
              child: bottomBar,
              builder: (context, child) => Transform.scale(
                scale: 1 - (1 - 0.015) * _captureReviewBar.value,
                child: IgnorePointer(
                  ignoring: _captureReviewBar.value > 0,
                  child: child!,
                ),
              ),
            ),
    );

    final screenHeight = MediaQuery.sizeOf(context).height;
    final trayHeight = (screenHeight * _trayFraction.value)
        .clamp(screenHeight * 0.24, screenHeight * 0.72)
        .toDouble();
    final content = Stack(
      children: [
        Positioned.fill(child: scaffold),
        if (edit != null && backgroundOnly)
          Positioned.fill(
            child: BackgroundPresetPage(
              session: edit,
              device: widget.device,
              saving: widget.themeEditSaving,
              onCancel: widget.onCancelThemeEdit ?? () {},
              onConfirm: widget.onConfirmThemeEdit ?? () {},
              onPageSelected: (page) => _gotoTabPage(page),
            ),
          )
        else if (edit != null)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            // 托盘覆盖在页面上而不是挤占高度：收起 / 裁切时页面布局不变，
            // 背景与组件的取景位置也不会跳。
            child: Offstage(
              offstage: edit.chromeHidden,
              child: ThemeEditTray(
                session: edit,
                device: widget.device,
                height: trayHeight,
                heightFraction: _trayFraction,
                viewportHeight: screenHeight,
                compact: edit.chromeCollapsed,
                onToggleCompact: edit.toggleChromeCollapsed,
                onDragBy: (dy) {
                  if (edit.chromeCollapsed) {
                    if (dy < -4) edit.setChromeCollapsed(false);
                    return;
                  }
                  _trayFraction.value =
                      (_trayFraction.value - dy / screenHeight).clamp(
                        0.24,
                        0.72,
                      );
                },
                onDragEnd: () => unawaited(edit.revealSelection()),
                onCancel: widget.onCancelThemeEdit ?? () {},
                onConfirm: widget.onConfirmThemeEdit ?? () {},
                saving: widget.themeEditSaving,
                panel: null,
              ),
            ),
          ),
      ],
    );
    return AccountTrackingScope(
      enabled: widget.accountTrackingEnabled,
      child: BackdropGroup(
        child: PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) _handleBack();
          },
          child: content,
        ),
      ),
    );
  }

  void _handleChromeScroll(ScrollNotification notification) {
    final metrics = notification.metrics;
    if (metrics.axis != Axis.vertical) return;
    final index = _tabs.index;
    if (index < 0 || index >= _tabPageKinds.length) return;
    final offset = metrics.pixels;
    final wasCompact = (_scrollOffsets[index] ?? 0) > _chromeScrollThreshold;
    final compact = offset > _chromeScrollThreshold;
    _scrollOffsets[index] = offset;
    if (_tabPageKinds[index] == ThemePageKind.planning) {
      final progress = (offset / _chromeScrollThreshold).clamp(0.0, 1.0);
      if (_planningCollapse.value != progress) {
        _planningCollapse.value = progress;
      }
    }
    if (compact != wasCompact) {
      setState(() {});
    }
  }

  bool get _topChromeCompact =>
      (_scrollOffsets[_tabs.index] ?? 0) > _chromeScrollThreshold;

  Future<void> _selectPlanningRange(
    PlanningRange range,
    DateTimeRange? customRange,
  ) async {
    if (range == _planningRange && customRange == _planningCustomRange) return;
    setState(() {
      _planningRange = range;
      _planningCustomRange = customRange;
    });
  }

  void _scrollCurrentPageToTop() {
    final controller = _pageScrollControllers[_tabPageKinds[_tabs.index]];
    if (controller == null || !controller.hasClients) return;
    unawaited(
      controller.animateTo(
        0,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  void _handlePageTool(PageTool item) {
    switch (item) {
      case PageTool.openSettings:
        if (_tabPageKinds[_tabs.index] == ThemePageKind.home) {
          _toggleHomeSettings();
        } else {
          _gotoTabPage(ThemePageKind.settings);
        }
      case PageTool.toggleAmounts:
        setState(() => _amountsHidden = !_amountsHidden);
      case PageTool.notifications:
        unawaited(_openReconcileTodos());
      case PageTool.recurring:
        unawaited(showMonthlyRecurringSheet(context, session: widget.session));
      case PageTool.editStrips:
        unawaited(_editHomeStrips());
      case PageTool.import:
        widget.onImport?.call();
      case PageTool.filter:
        // 流水页的筛选按钮由 PageToolbar 的 GlassPopover 接管。
        break;
      case PageTool.txnSummary:
        _txnsKey.currentState?.setMode(TxnViewMode.summary);
      case PageTool.txnDetail:
        _txnsKey.currentState?.setMode(TxnViewMode.detail);
      case PageTool.batch:
        if (_batchMode && _txnSearchPresented) _closeTxnSearch();
        if (!_batchMode && _txnsMode == TxnViewMode.summary) {
          // 汇总态的归类勾选是报表内部状态；统一进入批量前先回明细，
          // 让选择、全选和底部批量动作始终由同一份流水集合驱动。
          _txnsKey.currentState?.setMode(TxnViewMode.detail);
        }
        setState(() {
          _batchMode = !_batchMode;
          if (!_batchMode) _txnBatchSelection = TxnBatchSelection.empty;
        });
      case PageTool.batchExit:
        if (_txnSearchPresented) _closeTxnSearch();
        setState(() {
          _batchMode = false;
          _txnBatchSelection = TxnBatchSelection.empty;
        });
      case PageTool.batchSelectAll:
        _txnsKey.currentState?.toggleBatchAll();
      case PageTool.batchFlow:
        unawaited(_txnsKey.currentState?.showBatchFlow());
      case PageTool.batchLinkPlan:
        unawaited(_txnsKey.currentState?.linkBatchToPlan());
      case PageTool.batchDelete:
        unawaited(_txnsKey.currentState?.deleteBatch());
      case PageTool.themeEdit:
        _enterThemeEdit();
    }
  }

  void _enterThemeEdit({ThemeComponentKind? kind}) {
    final start = widget.onStartThemeEdit;
    if (start == null) return;
    HapticFeedback.mediumImpact();
    start(_tabPageKinds[_tabs.index], kind);
  }

  /// 当前页签可视区域在屏幕上的矩形；页面背景的取景框按它定位。
  Widget _withBackdrop(BuildContext context, Widget child) =>
      context.ledgerMotif.hasImage
      ? child
      : LedgerBackdrop(
          editSession: ThemeEditScope.maybeOf(context),
          child: child,
        );

  /// 主页签内容按页面合并主题渲染；页面声明了自己的背景时在页面
  /// Theme 内画自己的背景层，没声明沿用 app 层的全局背景，不叠画。
  /// 用 widget 包一层，页面主题只在真正布局到这一页时才构建。
  Widget _themedPage(int index, Widget body) {
    final themes = widget.pageThemes;
    if (themes == null) return body;
    return _PageTheme(themes: themes, kind: _tabPageKinds[index], child: body);
  }

  Widget _withPageScroll(int index, Widget child) {
    final kind = _tabPageKinds[index];
    if (kind == ThemePageKind.home || kind == ThemePageKind.transactions) {
      return child;
    }
    return PrimaryScrollController(
      controller: _pageScrollControllers[kind]!,
      child: child,
    );
  }

  Set<PageTool> get _batchToolbarDisabledItems {
    if (!_batchMode ||
        _tabPageKinds[_tabs.index] != ThemePageKind.transactions) {
      return const {};
    }
    final selection = _txnBatchSelection;
    return {
      if (selection.visibleCount == 0 || selection.busy)
        PageTool.batchSelectAll,
      if (selection.count == 0 || selection.busy) ...[
        PageTool.batchFlow,
        PageTool.batchLinkPlan,
        PageTool.batchDelete,
      ],
    };
  }

  PreferredSizeWidget? _buildAppBar(BuildContext context, int unreadTodos) {
    final shell = _shell;
    final page = _tabPageKinds[_tabs.index];
    final appBarStyle = context.ledgerComponentStyle(ThemeComponentKind.appBar);

    final themeEdit = widget.onStartThemeEdit != null
        ? [PageTool.themeEdit]
        : <PageTool>[];
    var pinned = const <PageTool>[];
    var collapsed = const <PageTool>[];
    switch (page) {
      case ThemePageKind.home:
        pinned = [PageTool.openSettings, PageTool.notifications];
        collapsed = [
          PageTool.recurring,
          PageTool.editStrips,
          ...themeEdit,
          if (widget.onImport != null) PageTool.import,
        ];
      case ThemePageKind.transactions:
        if (_batchMode) {
          // 批量态不是叠一条普通批注栏，而是让整组玻璃顶栏工具换语义。
          pinned = const [
            PageTool.batchExit,
            PageTool.batchSelectAll,
            PageTool.batchFlow,
            PageTool.batchLinkPlan,
            PageTool.batchDelete,
          ];
          collapsed = const [];
        } else {
          // 筛选、批量与明细 / 汇总切换都在顶栏玻璃工具组里；切换视图永远
          // 占最右侧同一格，位置不随形态变化。
          pinned = [
            PageTool.filter,
            PageTool.batch,
            _txnsMode == TxnViewMode.summary
                ? PageTool.txnDetail
                : PageTool.txnSummary,
          ];
          collapsed = [
            if (widget.onImport != null) PageTool.import,
            PageTool.notifications,
            PageTool.recurring,
            ...themeEdit,
          ];
        }
      case ThemePageKind.accounts:
        pinned = [PageTool.batch, PageTool.toggleAmounts];
        collapsed = [
          ...themeEdit,
          if (widget.onImport != null) PageTool.import,
        ];
      case ThemePageKind.planning:
        pinned = const [];
        collapsed = const [];
      case ThemePageKind.settings:
        pinned = const [];
        collapsed = const [];
      // 报表不再是独立页签；枚举值只为兼容旧主题数据保留。
      case ThemePageKind.reports:
        break;
    }

    // 非托盘形态没有右侧主操作，规划页在顶栏保留一个创建计划入口。
    final showPlanningCreate =
        page == ThemePageKind.planning && shell != PageShell.tray;

    // 设置页没有页面工具，但仍保留标题栏与返回顶部入口。
    if (pinned.isEmpty &&
        collapsed.isEmpty &&
        page != ThemePageKind.settings &&
        page != ThemePageKind.planning &&
        !showPlanningCreate &&
        shell != PageShell.topTabs) {
      return null;
    }

    final visibleCount = pinned.length + (collapsed.isEmpty ? 0 : 1);
    final splitCount = visibleCount ~/ 2;
    final leadingPinned = pinned
        .take(splitCount > pinned.length ? pinned.length : splitCount)
        .toList(growable: false);
    final trailingPinned = pinned
        .skip(leadingPinned.length)
        .toList(growable: false);
    final showScrollToTop = _topChromeCompact;
    // 规划页的时间范围交接给同一条滚动进度：页面顶上的药丸跟着进度淡出，
    // 顶栏左侧药丸里的日历按钮同时长出来，两处不再硬换。
    final planningRangeProgress = page == ThemePageKind.planning
        ? _planningCollapse
        : null;
    final badgeCounts = <PageTool, int>{
      PageTool.notifications: unreadTodos,
      if (page == ThemePageKind.transactions)
        PageTool.filter: _txnFilterController.activeCount,
    };
    final filterPopover = page == ThemePageKind.transactions && !_batchMode
        ? _txnFilterPopoverBuilder
        : null;
    final leadingVisibleCount =
        leadingPinned.length +
        (showScrollToTop ? 1 : 0) +
        (planningRangeProgress != null ? 1 : 0);
    final Widget? leadingToolbar;
    if (leadingVisibleCount == 0) {
      leadingToolbar = null;
    } else {
      leadingToolbar = PageToolbar(
        id: 'page-toolbar-leading',
        pinned: leadingPinned,
        badgeCounts: badgeCounts,
        disabledItems: _batchToolbarDisabledItems,
        onAction: _handlePageTool,
        popoverItem: filterPopover == null ? null : PageTool.filter,
        popoverContentBuilder:
            filterPopover ??
            (planningRangeProgress != null ? _buildPlanningRangePopover : null),
        popoverLabel: filterPopover == null ? '时间范围' : null,
        showScrollToTop: showScrollToTop,
        onScrollToTop: _scrollCurrentPageToTop,
        singleGroup: true,
        // 时间范围按钮住进左侧药丸的最左边，和回顶键同一颗玻璃。
        extraItem: planningRangeProgress == null ? null : _planningRangeItem,
        extraProgress: planningRangeProgress,
      );
    }
    final trailingToolbar = trailingPinned.isEmpty && collapsed.isEmpty
        ? null
        : PageToolbar(
            pinned: trailingPinned,
            collapsed: collapsed,
            badgeCounts: badgeCounts,
            disabledItems: _batchToolbarDisabledItems,
            onAction: _handlePageTool,
            popoverItem: filterPopover == null ? null : PageTool.filter,
            popoverContentBuilder: filterPopover,
          );
    final scale = context.ledgerSpacing.scale;
    // 左侧槽位宽度必须等于 PageToolbar 真正渲染出的宽度：常用工具与
    // 回顶键同在一颗药丸里，没有额外的分桶间距。
    final toolbarItemWidth = PageToolbar.itemExtentOf(context);

    final actions = <Widget>[
      if (page == ThemePageKind.planning)
        PopupMenuButton<String>(
          key: const ValueKey('planning-more-actions'),
          tooltip: '更多操作',
          onSelected: (value) {
            if (value == 'smart-repayment') {
              _planningKey.currentState?.openSmartRepaymentPlans();
            }
          },
          itemBuilder: (context) => const [
            PopupMenuItem<String>(
              value: 'smart-repayment',
              key: ValueKey('planning-menu-smart-repayment'),
              child: Text('智能还款计划'),
            ),
          ],
        ),
      if (showPlanningCreate)
        IconButton(
          key: const ValueKey('appbar-create-plan'),
          tooltip: '创建计划',
          onPressed: () => _planningKey.currentState?.openPlanEditor(),
          icon: const Icon(Icons.add),
        ),
      ?trailingToolbar,
    ];

    final title = Text(
      page == ThemePageKind.transactions && _batchMode
          ? '已选 ${_txnBatchSelection.count} 笔'
          : _tabLabel(page, txnsMode: _txnsMode),
    );

    PreferredSizeWidget buildBar() {
      // 药丸宽度按进度连续算：日历按钮的槽位长出来多少，左侧槽位就跟着
      // 长多少，两边始终对得上。
      final extraProgress = planningRangeProgress == null
          ? 0.0
          : planningRangeProgress.value;
      final extraWidth = planningRangeProgress == null
          ? 0.0
          : toolbarItemWidth -
                PageToolbar.iconSizeOf(context) +
                PageToolbar.iconSizeOf(context) * extraProgress;
      final leadingToolbarWidth =
          (leadingPinned.length + (showScrollToTop ? 1 : 0)) *
              toolbarItemWidth +
          extraWidth;
      // 槽宽与工具实际宽度严格相等：多留的松弛量会把标题从屏幕正中挤开。
      final leadingWidth = leadingToolbar == null
          ? null
          : 20 * scale + leadingToolbarWidth;
      return LedgerAppBar(
        key: page == ThemePageKind.planning
            ? const ValueKey('appbar-planning')
            : null,
        toolbarHeight: appBarStyle?.height ?? 56,
        title: title,
        centerTitle: true,
        leading: null,
        leadingToolbar: leadingToolbar,
        leadingWidth: leadingWidth,
        automaticallyImplyLeading: false,
        actions: actions.isEmpty ? null : actions,
        bottom: shell == PageShell.topTabs
            ? TabBar(
                key: const ValueKey('shell-top-tabs'),
                controller: _tabs,
                tabs: [
                  for (final kind in _tabPageKinds)
                    Tab(text: _tabLabel(kind, txnsMode: _txnsMode)),
                ],
              )
            : null,
      );
    }

    final progress = planningRangeProgress;
    if (progress == null) return buildBar();
    // 规划页的顶栏跟着滚动进度重建：药丸长出来时，左侧槽位与标题
    // 一起连续变化，而不是等收起完成后才换一次。
    final bar = buildBar();
    return _ProgressAppBar(
      progress: progress,
      preferredSize: bar.preferredSize,
      builder: (context) => buildBar(),
    );
  }

  LedgerColorRoles _seedRolesForPage(int index, BuildContext context) {
    final theme =
        widget.pageThemes?.themeFor(
          _tabPageKinds[index],
          Theme.of(context).brightness,
        ) ??
        Theme.of(context);
    return theme.extension<LedgerColorRoles>() ??
        const LedgerColorRoles.fallback();
  }

  Widget? _buildBottomBar(BuildContext context) {
    if (_batchMode &&
        _tabPageKinds[_tabs.index] == ThemePageKind.transactions) {
      return _buildTxnBatchTray(context);
    }
    if (_txnSearchPresented) {
      return _buildSearchAwareTray(context);
    }
    return switch (_shell) {
      PageShell.tray => _buildTray(context),
      PageShell.ios => _buildIosTabs(context),
      PageShell.topTabs => null,
    };
  }

  /// 流水搜索栏的底部停靠：键盘弹起时悬在键盘上方；键盘收起后，托盘
  /// 展开时留在托盘上方，托盘收起时收进底部两枚圆钮之间。
  Widget _buildSearchAwareTray(BuildContext context) {
    final tray = _shell == PageShell.tray
        ? _buildTray(context)
        : _buildIosTabs(context);
    final geometry = _trayGeometry(context);
    return AnimatedBuilder(
      animation: Listenable.merge([_txnSearchCurve, _trayMinimize]),
      child: tray,
      builder: (context, tray) => TweenAnimationBuilder<double>(
        // 收起 / 展开托盘时，搜索栏跟着在两枚圆钮之间与托盘上方之间迁移。
        // 时长与曲线跟 GlassTabBar 自己变高变矮的那一段一致，托盘落下去
        // 的同时搜索栏也收到位，不会先跳一下再等它。
        tween: Tween<double>(
          end:
              _shell == PageShell.tray &&
                  _trayMinimize.minimized &&
                  MediaQuery.viewInsetsOf(context).bottom == 0
              ? 1
              : 0,
        ),
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
        builder: (context, dock, _) =>
            _buildSearchDock(context, tray, geometry, dock),
      ),
    );
  }

  /// [dock] 0 是托盘上方（或键盘上方），1 是收进底部两枚圆钮之间。
  Widget _buildSearchDock(
    BuildContext context,
    Widget? tray,
    _TrayGeometry geometry,
    double dock,
  ) {
    const gap = 8.0;
    const expandedBarHeight = 50.0;
    final value = _txnSearchCurve.value.clamp(0.0, 1.0);
    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    final keyboardUp = keyboardInset > 0;

    final barHeight = ui.lerpDouble(
      expandedBarHeight,
      geometry.itemExtent,
      dock,
    )!;
    final horizontalInset = ui.lerpDouble(
      20.0,
      geometry.horizontalPadding + geometry.itemExtent + gap,
      dock,
    )!;
    final restingBottom = ui.lerpDouble(
      geometry.expandedHeight + gap * value,
      geometry.bottomInset + geometry.verticalPadding,
      dock,
    )!;
    // 键盘弹起时搜索栏跟着键盘走；键盘还没完全顶上来时仍停在原位，
    // 不会先往下掉一段再升回去。
    final bottom = math.max(restingBottom, keyboardInset + gap);
    // 键盘弹起时托盘留在键盘后面：底栏只给搜索栏和键盘这段留高。
    // 键盘收起后，托盘上方要空出搜索栏 + 间距；收进圆钮之间则不额外占高。
    final reserve = keyboardUp
        ? bottom + barHeight
        : value * (expandedBarHeight + gap) * (1 - dock);
    final compact = dock > 0.001;

    return Stack(
      alignment: Alignment.bottomCenter,
      clipBehavior: Clip.none,
      children: [
        SizedBox(
          width: double.infinity,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(height: reserve),
              // 键盘弹起时托盘留在键盘后面，不跟着浮上来；Offstage 让它
              // 仍留在树上，键盘收起时接着用原来的状态。
              Offstage(offstage: keyboardUp, child: tray),
            ],
          ),
        ),
        Positioned(
          left: horizontalInset,
          right: horizontalInset,
          bottom: bottom,
          height: barHeight,
          child: _buildSearchReveal(
            _buildTxnSearchBar(context, compact: compact, height: barHeight),
            value: value,
            dock: dock,
          ),
        ),
      ],
    );
  }

  /// 搜索栏的露出 / 收起：托盘上方时从原位淡入，收进圆钮之间时贴着右侧
  /// 圆钮向左展开。
  Widget _buildSearchReveal(
    Widget bar, {
    required double value,
    required double dock,
  }) {
    final widthFactor = ((1 - dock) + dock * value).clamp(0.0, 1.0);
    return LayoutBuilder(
      builder: (context, constraints) {
        final fullWidth = constraints.maxWidth;
        final fullHeight = constraints.maxHeight;
        return Opacity(
          opacity: value,
          child: IgnorePointer(
            ignoring: !_txnSearchOpen,
            child: Align(
              alignment: Alignment.centerRight,
              child: SizedBox(
                key: const ValueKey('txn-search-reveal'),
                width: fullWidth * widthFactor,
                height: fullHeight,
                child: ClipRect(
                  child: OverflowBox(
                    alignment: Alignment.centerRight,
                    minWidth: fullWidth,
                    maxWidth: fullWidth,
                    minHeight: fullHeight,
                    maxHeight: fullHeight,
                    child: bar,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildTxnSearchBar(
    BuildContext context, {
    required bool compact,
    required double height,
  }) {
    final colors = Theme.of(context).colorScheme;
    return GlassSearchBar(
      key: const ValueKey('txn-search-bar'),
      controller: _txnSearchController,
      focusNode: _txnSearchFocus,
      // 收进两枚圆钮之间后搜索栏窄一截，占位提示跟着收短，别在末尾被切掉。
      placeholder: compact ? '搜索金额、商户、说明' : '搜索金额、商户、说明或日期',
      autofocus: true,
      // 收进两枚圆钮之间时右侧那颗「收起搜索」就是退出口，搜索栏里
      // 不再重复放一颗取消钮。
      showsCancelButton: !compact,
      cancelButtonAlwaysVisible: !compact,
      onChanged: _txnFilterController.setQuery,
      onCancel: _closeTxnSearch,
      useOwnLayer: true,
      quality: ledgerGlassQualityOf(context),
      settings: ledgerTraySurfaceSettingsOf(
        context,
        tint: colors.surfaceContainerLowest,
      ),
      textStyle: TextStyle(color: colors.onSurface),
      placeholderStyle: TextStyle(color: colors.onSurfaceVariant),
      searchIconColor: colors.onSurfaceVariant,
      clearIconColor: colors.onSurfaceVariant,
      cancelButtonColor: colors.onSurface,
      height: height,
    );
  }

  Widget _buildTxnBatchTray(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final selection = _txnBatchSelection;
    final canAct = selection.count > 0 && !selection.busy;
    final canSelect = selection.visibleCount > 0 && !selection.busy;
    final navStyle = context.ledgerComponentStyle(
      ThemeComponentKind.navigation,
    );
    final tint = navStyle?.background == null
        ? colors.surfaceContainerLowest
        : Color(navStyle!.background!);
    final iconColor = navStyle?.foreground == null
        ? colors.onSurface
        : Color(navStyle!.foreground!);
    GlassButtonGroupItem item({
      required Key key,
      required String label,
      required IconData icon,
      required VoidCallback onTap,
      bool enabled = true,
    }) => GlassButtonGroupItem(
      icon: KeyedSubtree(
        key: key,
        child: Tooltip(
          message: label,
          child: Icon(icon, color: iconColor),
        ),
      ),
      label: label,
      enabled: enabled,
      onTap: enabled ? onTap : null,
    );

    return Padding(
      padding: EdgeInsets.only(
        bottom: (MediaQuery.paddingOf(context).bottom + 8) / 2,
      ),
      child: ThemeEditTarget(
        kind: ThemeComponentKind.navigation,
        child: Align(
          heightFactor: 1,
          alignment: Alignment.center,
          child: GlassButtonGroup.icons(
            key: const ValueKey('txn-batch-toolbar'),
            items: [
              item(
                key: const ValueKey('txn-batch-exit'),
                label: '退出批量操作',
                icon: Icons.close,
                onTap: () => _handlePageTool(PageTool.batchExit),
              ),
              item(
                key: const ValueKey('txn-batch-select-all'),
                label: selection.allSelected ? '取消全选' : '全选当前结果',
                icon: selection.allSelected ? Icons.deselect : Icons.select_all,
                enabled: canSelect,
                onTap: () => _handlePageTool(PageTool.batchSelectAll),
              ),
              item(
                key: const ValueKey('txn-batch-flow'),
                label: '批量改类型',
                icon: Icons.swap_horiz_rounded,
                enabled: canAct,
                onTap: () => _handlePageTool(PageTool.batchFlow),
              ),
              item(
                key: const ValueKey('txn-batch-plan-link'),
                label: '批量关联计划',
                icon: Icons.link_rounded,
                enabled: canAct,
                onTap: () => _handlePageTool(PageTool.batchLinkPlan),
              ),
              item(
                key: const ValueKey('txn-batch-delete'),
                label: '批量删除',
                icon: Icons.delete_outline,
                enabled: canAct,
                onTap: () => _handlePageTool(PageTool.batchDelete),
              ),
            ],
            settings: ledgerTraySurfaceSettingsOf(context, tint: tint),
            quality: ledgerGlassQualityOf(context),
            iconSize: 22,
            itemPadding: const EdgeInsets.all(13),
          ),
        ),
      ),
    );
  }

  Widget _buildTray(BuildContext context) {
    // 常规 / 液态强度共用同一几何：首页独立圆钮，其余页签在药丸托盘中。
    final colors = Theme.of(context).colorScheme;
    final theme = Theme.of(context);
    final spacing = context.ledgerSpacing;
    final scale = spacing.scale;
    final reduceEffects = MediaQuery.highContrastOf(context);
    final mode = reduceEffects
        ? GlassEffectMode.regular
        : GlassEffectScope.maybeOf(context);
    final liquidStrength = LiquidGlassStrengthScope.maybeOf(context);
    final trayGlassConfig = context.ledgerTrayGlass;
    final liquidStyle = trayGlassConfig.trayGlass.liquidAtStrength(
      liquidStrength,
    );
    final navStyle = context.ledgerComponentStyle(
      ThemeComponentKind.navigation,
    );
    final navColor = navStyle?.background == null
        ? colors.surfaceContainerLowest
        : Color(navStyle!.background!);
    final strength = liquidStyle.refraction;
    final active = navStyle?.foreground == null
        ? _seedRolesForPage(_tabs.index, context).theme
        : Color(navStyle!.foreground!);
    final inactive = navStyle?.foreground == null
        ? colors.onSurfaceVariant
        : Color(navStyle!.foreground!).withValues(alpha: 0.58);
    final glassQuality = mode == GlassEffectMode.liquid
        ? GlassQuality.premium
        : GlassQuality.minimal;
    final labelStyle = theme.textTheme.labelSmall?.copyWith(
      fontSize: context.ledgerType(navStyle?.fontSize ?? 10),
      fontWeight: FontWeight.w600,
    );
    final geometry = _trayGeometry(context);
    final barBorderRadius = geometry.barHeight / 2;

    GlassTab tab({
      required Key key,
      required IconData icon,
      required String label,
    }) => GlassTab(
      icon: KeyedSubtree(key: key, child: Icon(icon)),
      label: label,
      semanticLabel: label,
    );

    GlassTabBarTrailingButton? trailingAction() {
      if (ThemeEditScope.maybeOf(context) != null) return null;
      switch (_tabPageKinds[_tabs.index]) {
        case ThemePageKind.home:
          return GlassTabBarTrailingButton(
            icon: KeyedSubtree(
              key: const ValueKey('tray-action'),
              child: Tooltip(message: '记一笔', child: const Icon(Icons.add)),
            ),
            label: '记一笔',
            onTap: _addTxn,
          );
        case ThemePageKind.transactions:
          return GlassTabBarTrailingButton(
            icon: KeyedSubtree(
              key: const ValueKey('tray-action'),
              child: Tooltip(
                message: _txnSearchOpen ? '收起搜索' : '搜索流水',
                child: Icon(
                  _txnSearchOpen ? Icons.search_off_rounded : Icons.search,
                ),
              ),
            ),
            label: _txnSearchOpen ? '收起搜索' : '搜索流水',
            onTap: _toggleTxnSearch,
          );
        case ThemePageKind.accounts:
          return GlassTabBarTrailingButton(
            icon: KeyedSubtree(
              key: const ValueKey('tray-action'),
              child: Tooltip(
                message: '添加账户',
                child: const Icon(Icons.person_add_alt_outlined),
              ),
            ),
            label: '添加账户',
            onTap: () => _accountsKey.currentState?.addAccount(),
          );
        // 报表不再是独立页签；枚举值只为兼容旧主题数据保留。
        case ThemePageKind.reports:
          return null;
        case ThemePageKind.planning:
          return GlassTabBarTrailingButton(
            icon: KeyedSubtree(
              key: const ValueKey('tray-action'),
              child: Tooltip(message: '创建计划', child: const Icon(Icons.add)),
            ),
            label: '创建计划',
            onTap: () => _planningKey.currentState?.openPlanEditor(),
          );
        case ThemePageKind.settings:
          if (widget.onStartThemeEdit == null) return null;
          return GlassTabBarTrailingButton(
            icon: KeyedSubtree(
              key: const ValueKey('tray-action'),
              child: Tooltip(
                message: '主题编辑',
                child: const Icon(Icons.palette_outlined),
              ),
            ),
            label: '主题编辑',
            onTap: () => _handlePageTool(PageTool.themeEdit),
          );
      }
    }

    return Padding(
      // 原生 Tab Bar 贴近屏幕底边；原有安全区与呼吸位整体缩到 1/4。
      padding: EdgeInsets.only(bottom: geometry.bottomInset),
      child: ThemeEditTarget(
        kind: ThemeComponentKind.navigation,
        child: GlassTabBar.minimizable(
          key: const ValueKey('tray-control'),
          tabs: [
            for (final kind in _tabPageKinds)
              tab(
                key: ValueKey('tray-tab-${_tabKeySuffix(kind)}'),
                icon: _tabIcon(kind, txnsMode: _txnsMode),
                label: _tabLabel(kind, txnsMode: _txnsMode),
              ),
          ],
          selectedIndex: _tabs.index,
          onTabSelected: (index) {
            _trayMinimize.expand();
            _tabs.animateTo(index);
          },
          minimizeController: _trayMinimize,
          onMinimizedTabTap: _trayMinimize.expand,
          trailingButton: trailingAction(),
          horizontalPadding: geometry.horizontalPadding,
          verticalPadding: geometry.verticalPadding,
          barHeight: geometry.barHeight,
          // 收起态只剩选中页签圆钮和右侧动作圆钮，两者与顶部工具同尺寸。
          minimizedBarHeight: geometry.itemExtent,
          barBorderRadius: barBorderRadius,
          iconSize: navStyle?.iconSize ?? 22 * scale,
          labelFontSize: context.ledgerType(navStyle?.fontSize ?? 10),
          selectedIconColor: active,
          unselectedIconColor: inactive,
          selectedLabelColor: active,
          unselectedLabelColor: inactive,
          selectedLabelStyle: labelStyle,
          unselectedLabelStyle: labelStyle,
          indicatorBorderRadius: barBorderRadius,
          indicatorExpansion: const EdgeInsets.symmetric(
            horizontal: 8,
            vertical: 4,
          ),
          indicatorPinchStrength: 0.58,
          indicatorLens: mode == GlassEffectMode.liquid
              ? IndicatorLensOptics.native.copyWith(
                  aberration: ui.lerpDouble(0.8, 2.7, liquidStyle.dispersion),
                )
              : IndicatorLensOptics.disabled,
          quality: glassQuality,
          backgroundQuality: glassQuality,
          settings: _trayGlassSettings(
            context,
            mode: mode,
            liquidStyle: liquidStyle,
            theme: trayGlassConfig,
            navColor: navColor,
            navStyleOpacity:
                navStyle?.opacity ??
                context.ledgerEffects.navigationSurfaceOpacity,
            navStyleBlur:
                navStyle?.blur ?? context.ledgerEffects.navigationBlurSigma,
            reduceEffects: reduceEffects,
          ),
          indicatorSettings: _trayIndicatorSettings(
            mode: mode,
            strength: strength,
          ),
        ),
      ),
    );
  }

  LiquidGlassSettings _trayGlassSettings(
    BuildContext context, {
    required GlassEffectMode mode,
    required ThemeLiquidTrayGlass liquidStyle,
    required LedgerTrayGlass theme,
    required Color navColor,
    required double navStyleOpacity,
    required double navStyleBlur,
    required bool reduceEffects,
  }) {
    final base = LiquidGlassSettings.ios27(context);
    if (mode == GlassEffectMode.liquid) {
      return base.copyWith(
        glassColor: navColor.withValues(alpha: liquidStyle.opacity),
        thickness: ui.lerpDouble(24, 40, liquidStyle.refraction),
        refractiveIndex: ui.lerpDouble(1.16, 1.34, liquidStyle.refraction),
        chromaticAberration: ui.lerpDouble(0.04, 0.16, liquidStyle.dispersion),
        frost: liquidStyle.frost,
        saturation: liquidStyle.saturation,
        rimLight: liquidStyle.highlight,
      );
    }
    final regular = theme.trayGlass.regular;
    final explicitRegular = theme.explicit && regular != null;
    final opacity = reduceEffects
        ? 1.0
        : explicitRegular
        ? regular.opacity
        : navStyleOpacity;
    return base.copyWith(
      glassColor: navColor.withValues(alpha: opacity),
      thickness: 0,
      blur: reduceEffects
          ? 0
          : explicitRegular
          ? regular.blur
          : navStyleBlur,
      saturation: reduceEffects ? 1 : regular?.saturation ?? 1,
      frost: 0,
      chromaticAberration: 0,
      refractiveIndex: 1,
      lightIntensity: 0,
      ambientStrength: 0,
      fresnelStrength: 0,
      shadowElevation: 0,
      shadow: const <BoxShadow>[],
    );
  }

  LiquidGlassSettings _trayIndicatorSettings({
    required GlassEffectMode mode,
    required double strength,
  }) {
    final base = LiquidGlassSettings.ios27Indicator;
    if (mode == GlassEffectMode.liquid) {
      return base.copyWith(
        thickness: ui.lerpDouble(22, 34, strength),
        refractiveIndex: ui.lerpDouble(1.16, 1.38, strength),
        chromaticAberration: ui.lerpDouble(0.35, 1.2, strength),
      );
    }
    return base.copyWith(
      thickness: 0,
      refractiveIndex: 1,
      chromaticAberration: 0,
    );
  }

  Widget _buildIosTabs(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final spacing = context.ledgerSpacing;
    final seed = _seedRolesForPage(_tabs.index, context);
    final navStyle = context.ledgerComponentStyle(
      ThemeComponentKind.navigation,
    );
    final active = navStyle?.foreground == null
        ? seed.theme
        : Color(navStyle!.foreground!);
    final inactive = navStyle?.foreground == null
        ? colors.onSurfaceVariant
        : Color(navStyle!.foreground!).withValues(alpha: 0.6);
    final background = navStyle?.background == null
        ? context.ledgerEffects.navigationSurface(colors.surfaceContainerLowest)
        : navStyle!.opacity == null
        ? Color(navStyle.background!)
        : Color(navStyle.background!).withValues(alpha: navStyle.opacity!);
    final iconSize = navStyle?.iconSize;

    final navImage = context.ledgerComponentImage(
      ThemeComponentKind.navigation,
    );
    Widget tabs = CupertinoTabBar(
      key: const ValueKey('shell-ios-tabs'),
      currentIndex: _tabs.index,
      height: navStyle?.height ?? 54 * spacing.scale,
      activeColor: active,
      inactiveColor: inactive,
      backgroundColor: navImage == null ? background : Colors.transparent,
      iconSize: iconSize ?? 30,
      onTap: (index) => _tabs.animateTo(index),
      items: [
        for (final kind in _tabPageKinds)
          BottomNavigationBarItem(
            icon: Icon(_tabIcon(kind, txnsMode: _txnsMode), size: iconSize),
            label: _tabLabel(kind, txnsMode: _txnsMode),
          ),
      ],
    );

    if (navImage != null) {
      tabs = DecoratedBox(
        decoration: BoxDecoration(
          image: DecorationImage(
            image: navImage,
            fit: BoxFit.cover,
            opacity: (navStyle?.opacity ?? 1).clamp(0, 1),
          ),
        ),
        child: tabs,
      );
    }

    final fontSize = navStyle?.fontSize;
    if (fontSize != null) {
      final theme = CupertinoTheme.of(context);
      tabs = CupertinoTheme(
        data: theme.copyWith(
          textTheme: theme.textTheme.copyWith(
            tabLabelTextStyle: theme.textTheme.tabLabelTextStyle.copyWith(
              fontSize: context.ledgerType(fontSize),
            ),
          ),
        ),
        child: tabs,
      );
    }
    return ThemeEditTarget(kind: ThemeComponentKind.navigation, child: tabs);
  }
}

/// 顶栏跟随一条滚动进度重建。
///
/// 规划页左侧药丸里的日历按钮是按进度长出来的，标题让位的槽位也得跟着
/// 一起变；这里让顶栏按进度重建，两处才不会各走各的。
final class _ProgressAppBar extends StatelessWidget
    implements PreferredSizeWidget {
  const _ProgressAppBar({
    required this.progress,
    required this.preferredSize,
    required this.builder,
  });

  final ValueListenable<double> progress;
  final Size preferredSize;
  final PreferredSizeWidget Function(BuildContext context) builder;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<double>(
    valueListenable: progress,
    builder: (context, _, __) => builder(context),
  );
}

String _flowName(FlowKind flow) => switch (flow) {
  FlowKind.expense => '支出',
  FlowKind.income => '收入',
  FlowKind.excluded => '不计入',
  FlowKind.transfer => '资金转移',
  _ => flow.name,
};

class _AssetsCard extends EditableComponent {
  const _AssetsCard({required this.view, required this.obscured})
    : super(kind: ThemeComponentKind.assetsCard);

  final LedgerView view;
  final bool obscured;

  @override
  Widget buildContent(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final colorRoles = context.ledgerColorRoles;
    final style = context.ledgerComponentStyle(ThemeComponentKind.assetsCard);
    final image = context.ledgerComponentImage(ThemeComponentKind.assetsCard);
    final foreground = style?.foreground == null
        ? colorRoles.onTheme
        : Color(style!.foreground!);
    final muted = foreground.withValues(alpha: 0.72);
    final background = style?.background == null
        ? colorRoles.theme
        : Color(style!.background!);
    final radius = style?.radius == null
        ? context.ledgerShapes.panel
        : style!.radius! * context.ledgerShapes.scale;
    final border = style?.border == null && style?.borderWidth == null
        ? null
        : Border.all(
            color: style?.border == null
                ? colors.outlineVariant
                : Color(style!.border!),
            width: style?.borderWidth ?? 1,
          );
    return LedgerGlassSurface(
      color: background,
      radius: radius,
      opacity: style?.opacity,
      blurSigma: style?.blur,
      image: image,
      imageKind: ThemeComponentKind.assetsCard,
      border: border,
      padding: const EdgeInsets.fromLTRB(24, 16, 16, 18),
      child: DefaultTextStyle.merge(
        style: TextStyle(color: foreground),
        child: IconTheme.merge(
          data: IconThemeData(color: foreground),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '净资产',
                style: theme.textTheme.labelLarge?.copyWith(color: muted),
              ),
              LedgerMoneyText(
                view.netWorthCents,
                obscured: obscured,
                size: 38,
                color: foreground,
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '总资产',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: muted,
                          ),
                        ),
                        Text(
                          obscured
                              ? '••••••'
                              : '¥ ${Money(view.totalAssetsCents)}',
                          key: const ValueKey('accounting-total-assets'),
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: foreground,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '总负债',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: muted,
                          ),
                        ),
                        Text(
                          obscured
                              ? '••••••'
                              : '¥ ${Money(view.totalLiabilitiesCents)}',
                          key: const ValueKey('accounting-total-liabilities'),
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: foreground,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 首页的本月收支卡：只回答「这个月收了多少、花了多少」，不含资产；
/// 底部附带当前预算节奏，总资产、待收、待还在账户页。
class _MonthCard extends StatelessWidget {
  const _MonthCard({
    required this.view,
    required this.now,
    required this.basis,
    required this.obscured,
    required this.budget,
    required this.guidance,
    required this.onToggleObscured,
  });

  final LedgerView view;
  final DateTime now;
  final StatsBasis basis;
  final bool obscured;
  final BudgetEnvelope? budget;
  final SpendingGuidance guidance;
  final VoidCallback onToggleObscured;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final income = view.incomeCents(now, basis: basis);
    final expense = view.expenseCents(now, basis: basis);
    final balance = income - expense;
    final muted = colors.onSurfaceVariant;

    return Material(
      key: const ValueKey('home-month-card'),
      color: colors.surfaceContainerLow,
      borderRadius: context.ledgerShapes.tileRadius,
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 8, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('本月收支', style: theme.textTheme.labelLarge),
                      const SizedBox(height: 2),
                      Text(
                        '${now.year} 年 ${now.month} 月',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: muted,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  key: const ValueKey('home-toggle-amounts'),
                  tooltip: obscured ? '显示金额' : '隐藏金额',
                  onPressed: onToggleObscured,
                  icon: Icon(
                    obscured
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    size: 20,
                  ),
                ),
              ],
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _MonthAmount(
                    key: const ValueKey('home-month-income'),
                    label: '收入',
                    cents: income,
                    obscured: obscured,
                    color: theme.colorScheme.primary,
                  ),
                ),
                Expanded(
                  child: _MonthAmount(
                    key: const ValueKey('home-month-expense'),
                    label: '支出',
                    cents: expense,
                    obscured: obscured,
                    color: theme.colorScheme.error,
                  ),
                ),
                Expanded(
                  child: _MonthAmount(
                    key: const ValueKey('home-month-balance'),
                    label: '结余',
                    cents: balance,
                    obscured: obscured,
                    color: colors.onSurface,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Divider(
              height: 1,
              color: colors.outlineVariant.withValues(alpha: .55),
            ),
            _BudgetFooter(
              envelope: budget,
              guidance: guidance,
              obscured: obscured,
            ),
          ],
        ),
      ),
    );
  }
}

/// 收支卡底部的预算节奏；预算已并入计划，这里只做展示，不再提供创建入口。
class _BudgetFooter extends StatelessWidget {
  const _BudgetFooter({
    required this.envelope,
    required this.guidance,
    required this.obscured,
  });

  final BudgetEnvelope? envelope;
  final SpendingGuidance guidance;
  final bool obscured;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final envelope = this.envelope;
    final captionStyle = theme.textTheme.labelSmall?.copyWith(
      color: colors.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    if (envelope == null) {
      final usable = guidance.usableNow;
      final caption = switch (usable.state) {
        GuidanceValueState.value => '消费未设上限 · 今日可用 ¥ ${Money(usable.cents!)}',
        GuidanceValueState.unlimited => '消费与资金均未设上限',
        GuidanceValueState.unknown => '消费未设上限 · 可用资金未知',
      };
      return Padding(
        padding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
        child: Text(
          obscured && usable.state == GuidanceValueState.value
              ? '消费未设上限 · 今日可用 ¥ ••••••'
              : caption,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
      );
    }

    final available = envelope.spendableAvailableCents;
    final over = available < 0;
    final progress = envelope.progress.clamp(0.0, 1.0);
    // 与规划页同口径：今日可用优先取预算动态日均，不要混入现金可用。
    final daily = envelope.dailyAvailableCents;
    return Padding(
      key: const ValueKey('home-budget-footer'),
      padding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text('预算进度', style: theme.textTheme.labelMedium)),
              Text(
                obscured
                    ? '¥ ••••••'
                    : '¥ ${Money(envelope.actualCents)} / '
                          '¥ ${Money(envelope.spendableCents)}',
                style: captionStyle,
              ),
            ],
          ),
          const SizedBox(height: 8),
          BudgetPaceBar(envelope: envelope),
          const SizedBox(height: 8),
          Row(
            children: [
              if (daily != null) ...[
                Text('今日可用', style: captionStyle),
                const SizedBox(width: 5),
                Text(
                  obscured ? '¥ ••••••' : '¥ ${Money(daily)}',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: daily <= 0 ? colors.error : colors.onSurface,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ] else
                Text(
                  obscured ? '今日可用 ¥ ••••••' : '本期剩余 ¥ ${Money(available)}',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              const Spacer(),
              if (envelope.hasPace && !obscured) ...[
                Text(
                  envelope.paceVarianceCents > 0
                      ? '超节奏 ¥ ${Money(envelope.paceVarianceCents)}'
                      : '低于节奏 ¥ ${Money(-envelope.paceVarianceCents)}',
                  style: captionStyle?.copyWith(
                    color: envelope.paceVarianceCents > 0
                        ? colors.error
                        : colors.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Text(
                over
                    ? '已超支'
                    : '剩余 ${progress > 0 ? '${(100 - progress * 100).round()}%' : '100%'}',
                style: captionStyle?.copyWith(
                  color: over ? colors.error : colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MonthAmount extends StatelessWidget {
  const _MonthAmount({
    super.key,
    required this.label,
    required this.cents,
    required this.obscured,
    required this.color,
  });

  final String label;
  final int cents;
  final bool obscured;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = color.withValues(alpha: 0.68);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: theme.textTheme.labelMedium?.copyWith(color: muted)),
        const SizedBox(height: 5),
        LedgerMoneyText(
          cents,
          obscured: obscured,
          size: 18,
          color: color,
          weight: FontWeight.w600,
        ),
      ],
    );
  }
}

class _CaptureReviewCard extends StatelessWidget {
  const _CaptureReviewCard({required this.count, required this.onTap});

  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Hero(
        tag: captureReviewHeroTag,
        curve: Curves.easeOutCubic,
        child: Material(
          color: colors.primaryContainer,
          borderRadius: context.ledgerShapes.tileRadius,
          child: InkWell(
            key: const ValueKey('home-capture-review'),
            onTap: onTap,
            borderRadius: context.ledgerShapes.tileRadius,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  Icon(
                    Icons.playlist_add_check_circle_outlined,
                    color: colors.primary,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      '$count 笔待入账',
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                  Text(
                    '去补全',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colors.primary,
                    ),
                  ),
                  Icon(Icons.chevron_right, size: 20, color: colors.primary),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PendingCard extends StatelessWidget {
  const _PendingCard({required this.count, required this.onTap});

  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Material(
        color: colors.tertiaryContainer,
        borderRadius: context.ledgerShapes.tileRadius,
        child: InkWell(
          onTap: onTap,
          borderRadius: context.ledgerShapes.tileRadius,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                Icon(Icons.rate_review_outlined, color: colors.tertiary),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('$count 项待确认', style: theme.textTheme.titleSmall),
                      Text('确认后才能还原准确的资金路径', style: theme.textTheme.bodySmall),
                    ],
                  ),
                ),
                Text('去处理', style: TextStyle(color: colors.tertiary)),
                Icon(Icons.chevron_right, color: colors.tertiary),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 单个主页签的 Theme 包装：ThemeData 延迟到这一页实际构建时生成，
/// 四个页签不必在每次重建时都重算一遍。
final class _PageTheme extends StatelessWidget {
  const _PageTheme({
    required this.themes,
    required this.kind,
    required this.child,
  });

  final LedgerPageThemes themes;
  final ThemePageKind kind;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final data = themes.themeFor(kind, Theme.of(context).brightness);
    final scoped = LedgerPageThemeScope(
      kind: kind,
      themes: themes,
      child: child,
    );
    final declaresBackground = themes.tokens?.pages[kind]?.background != null;
    return Theme(
      data: data,
      child: declaresBackground
          ? LedgerBackdrop(
              editSession: ThemeEditScope.maybeOf(context),
              page: kind,
              child: scoped,
            )
          : scoped,
    );
  }
}

/// 底部托盘与流水搜索栏共用的几何。
///
/// 搜索栏要在托盘上方、收起后的两枚圆钮之间、键盘上方三处对齐，这些内距
/// 必须和托盘自己画出来的那份完全一致，所以只在这里算一次。
final class _TrayGeometry {
  const _TrayGeometry({
    required this.bottomInset,
    required this.verticalPadding,
    required this.horizontalPadding,
    required this.barHeight,
    required this.itemExtent,
  });

  /// 托盘外层底部内距（含安全区的那 1/4 呼吸位）。
  final double bottomInset;

  /// 玻璃条内部上下内距。
  final double verticalPadding;

  /// 玻璃条内部左右内距。
  final double horizontalPadding;

  /// 展开态玻璃条高度。
  final double barHeight;

  /// 收起态圆钮直径，也等于收起态玻璃条的高度。
  final double itemExtent;

  /// 展开态托盘整体高度（含外层底部内距）。
  double get expandedHeight => bottomInset + barHeight + verticalPadding * 2;
}

_TrayGeometry _trayGeometry(BuildContext context) {
  final scale = context.ledgerSpacing.scale;
  const verticalPadding = 8.0;
  final navStyle = context.ledgerComponentStyle(ThemeComponentKind.navigation);
  final barHeight = navStyle?.height == null
      ? 64 * scale
      : (navStyle!.height! - verticalPadding * 2 * scale)
            .clamp(44 * scale, double.infinity)
            .toDouble();
  return _TrayGeometry(
    bottomInset: (MediaQuery.paddingOf(context).bottom + 12 * scale) / 4,
    verticalPadding: verticalPadding * scale,
    horizontalPadding: 20 * scale,
    barHeight: barHeight,
    itemExtent: PageToolbar.itemExtentOf(context),
  );
}
