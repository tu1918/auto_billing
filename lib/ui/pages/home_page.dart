import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart' show CupertinoTabBar, CupertinoTheme;
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform, listEquals;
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
import '../../domain/rules/report.dart';
import '../../domain/model/budget_view.dart';
import '../../domain/model/budget.dart';
import '../adapters/planning_entry_plan_adapter.dart';
import '../../domain/model/home_strips.dart';
import '../../domain/model/page_tool.dart';
import '../../domain/model/tray_page.dart';
import '../../domain/model/ledger_view.dart';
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
import '../home_budget_progress.dart';
import '../widgets/accounts_view.dart';
import '../widgets/add_open_item_dialog.dart';
import '../widgets/advance_budget_picker.dart';
import '../widgets/add_txn_dialog.dart';
import '../widgets/budget_pace_bar.dart';
import '../widgets/capture_review_sheet.dart';
import '../widgets/ledger_backdrop.dart';
import '../widgets/ledger_glass_adaptation.dart';
import '../widgets/ledger_glass_surface.dart';
import '../widgets/page_toolbar.dart';
import '../widgets/home_strips_section.dart';
import '../widgets/home_budget_progress_picker.dart';
import '../widgets/recurring_params_dialog.dart';
import '../widgets/ledger_money_text.dart';
import '../widgets/ledger_undo_snackbar.dart';
import '../widgets/monthly_recurring_sheet.dart';
import '../widgets/merge_candidate_sheet.dart';
import '../widgets/page_capture_alert_card.dart';
import '../widgets/payment_path_sheet.dart';
import '../widgets/tab_swipe_physics.dart';
import '../widgets/reconciliation_todo_sheet.dart';
import '../widgets/transfer_mark_dialog.dart';
import '../widgets/theme_edit_target.dart';
import '../widgets/txn_detail_sheet.dart';
import '../widgets/txn_edit_sheets.dart';
import '../widgets/txn_plan_link.dart';
import '../widgets/txn_write_off.dart';
import '../widgets/txns_view.dart';
import '../widgets/wechat_transfer_sheet.dart';
import 'account_detail_page.dart';
import 'open_items_page.dart';
import 'rule_management_page.dart';
import 'smart_repayment_plans_page.dart';
import 'settings_page.dart';
import 'my_page.dart';
import 'party_management_page.dart';
import 'txn_search_page.dart';
import 'report_view_page.dart';
import 'spending_plan_calculator_page.dart';
import '../theme/ledger_theme.dart';
import '../theme/page_themes.dart';
import '../theme/theme_edit_scope.dart';
import '../widgets/theme_edit_tray.dart';
import '../widgets/tray_tab_icon.dart';
import '../account_tracking_scope.dart';
import '../widgets/glass_effect.dart';
import '../widgets/ledger_app_bar.dart';
import '../widgets/page_more_menu.dart';
import '../widgets/ledger_page_shell.dart';
import '../widgets/ledger_form_dialog.dart';

/// 托盘页面 → 页面主题段。
ThemePageKind _themeKindOf(TrayPage page) => switch (page) {
  TrayPage.home => ThemePageKind.home,
  TrayPage.income => ThemePageKind.income,
  TrayPage.allocation => ThemePageKind.allocation,
  TrayPage.debts => ThemePageKind.debts,
  TrayPage.accounts => ThemePageKind.accounts,
  TrayPage.settings => ThemePageKind.settings,
};

/// 从页面主题段反查托盘页面；不在托盘里的旧页面类型返回 null。
TrayPage? _trayPageOf(ThemePageKind kind) => switch (kind) {
  ThemePageKind.home => TrayPage.home,
  ThemePageKind.income => TrayPage.income,
  ThemePageKind.allocation => TrayPage.allocation,
  ThemePageKind.debts => TrayPage.debts,
  ThemePageKind.accounts => TrayPage.accounts,
  ThemePageKind.settings => TrayPage.settings,
  ThemePageKind.transactions ||
  ThemePageKind.reports ||
  ThemePageKind.planning ||
  ThemePageKind.plans ||
  ThemePageKind.recurring => null,
};

IconData _trayIcon(TrayPage page) => switch (page) {
  TrayPage.home => Icons.home_outlined,
  TrayPage.income => Icons.trending_up_outlined,
  TrayPage.allocation => Icons.pie_chart_outline,
  TrayPage.debts => Icons.handshake_outlined,
  TrayPage.accounts => Icons.account_balance_wallet_outlined,
  TrayPage.settings => Icons.settings_outlined,
};

String _trayKeySuffix(TrayPage page) => switch (page) {
  TrayPage.home => 'home',
  TrayPage.income => 'income',
  TrayPage.allocation => 'allocation',
  TrayPage.debts => 'debts',
  TrayPage.accounts => 'accounts',
  TrayPage.settings => 'settings',
};

/// 卡片底部优先展示“总计支出预算”；没有总计预算时退回任一支出预算。
///
/// 用户设置过固定看的预算（[preferredRef]）时优先用它；那条预算已经不在了
/// 就静默退回默认选择。
BudgetEnvelope? _displayBudgetEnvelope(
  LedgerSession session,
  BudgetView budget, {
  String? preferredRef,
}) {
  final outflow = budget.envelopes
      .where((envelope) => envelope.direction == PlanDirection.outflow)
      .toList();
  if (outflow.isEmpty) return null;
  final selected = homeBudgetProgressEnvelope(session, budget, preferredRef);
  if (selected != null) return selected;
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

String? _homeBudgetProgressTitleOf(LedgerSession session, String ref) {
  final envelope = homeBudgetProgressEnvelope(session, session.budgetNow, ref);
  if (envelope == null) return null;
  return homeBudgetProgressTitle(session, envelope);
}

/// 首页：顶部卡片 + 流水明细；托盘常驻首页与规划，其他管理页可以加入。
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
    this.pageSwitchRequest,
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

  /// 外部（如背景预设页应用单页）请求切到某个主页签。
  final ValueNotifier<ThemePageKind?>? pageSwitchRequest;

  /// 设置页「应用背景」入口。
  final VoidCallback? onStartBackgroundEdit;

  /// 四个主页签的页面级主题；为 null 时全部走全局主题。
  final LedgerPageThemes? pageThemes;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late List<TrayPage> _trayPages;
  late List<ThemePageKind> _tabPageKinds;
  late TabController _tabs;
  StreamSubscription<CaptureCommit>? _captureSub;
  StreamSubscription<String>? _openTxnSub;
  bool _reloading = false;
  bool _batchMode = false;
  TxnBatchSelection _txnBatchSelection = TxnBatchSelection.empty;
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

  /// 规划页页面顶上时间范围药丸的淡出进度：0 是完整药丸，1 是已滚出顶栏。
  ///
  /// 只用来淡出内容区那颗药丸；顶栏里的日历按钮和首页回顶键一样，
  /// 越过滚动阈值后走同一套 220ms 展开过渡，不再跟着这条进度半透明出现。
  // 页面内部控件需要被顶栏 / 托盘调用时，用 GlobalKey 显式桥接。
  final Map<ThemePageKind, double> _scrollOffsets = <ThemePageKind, double>{};
  static const _chromeScrollThreshold = 80.0;
  late final Map<ThemePageKind, ScrollController> _pageScrollControllers;
  final _txnsKey = GlobalKey<TxnsViewState>();
  final _accountsKey = GlobalKey<AccountsViewState>();

  /// 首页流水一次露出的天数；上拉加载更多时再放大一批。
  static const _homeLoadMoreStep = 30;
  int _homeVisibleDays = _homeLoadMoreStep;
  final _trayFraction = ValueNotifier<double>(0.42);
  final _trayMinimize = GlassTabBarMinimizeController(
    behavior: GlassBarMinimizeBehavior.onScrollDown,
  );

  /// 收入 / 分配 / 债务往来三枚托盘图标的激活动画进度。
  static const _trayAnimatedPages = {
    TrayPage.income,
    TrayPage.allocation,
    TrayPage.debts,
  };
  late final Map<TrayPage, AnimationController> _trayGlyphControllers;
  int? _lastTrayTabIndex;

  /// 首页格的「记一笔」和普通按钮一样在松手时才触发。库对托盘页签的选中
  /// 回调有两种时机：慢按时按下就回调，快点则等抬手被识别成 tap 之后才回调。
  /// 这里记下按下 / 松手位置，两种时机都以「同一根手指在原地松手」为准。
  int? _trayPointer;
  Offset? _trayPointerDown;
  Offset? _trayPointerUp;
  bool _pendingHomeAddTxn = false;

  void _resetTrayTap() {
    _trayPointerDown = null;
    _trayPointerUp = null;
    _pendingHomeAddTxn = false;
  }

  /// 松手点是否仍落在按下处：拖走、划选都不算一次点击。
  bool _trayTapStayedPut() {
    final down = _trayPointerDown;
    final up = _trayPointerUp;
    return down != null && up != null && (up - down).distance <= 16;
  }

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
          budgetId,
        }) => _advances.markReimbursable(
          txnId: txnId,
          externalParty: externalParty,
          dueAt: dueAt,
          reason: reason,
          settleToOrigin: settleToOrigin,
          budgetId: budgetId,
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
    createParty: (name) => PartyUseCase(session: widget.session).add(name),
    assignToRepaymentPlan: ({required txnId, required profileId}) =>
        SmartRepaymentPlanUseCase(session: widget.session)
            .assignExpense(txnId: txnId, profileId: profileId),
    repaymentPlans: widget.session.smartRepaymentPlans.profiles,
    budgetOptions: advanceBudgetOptions(widget.session),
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
    _trayPages = resolveTrayPages(
      widget.uiPrefs?.trayPages,
      accountsEnabled: widget.accountTrackingEnabled,
    );
    _tabPageKinds = [for (final page in _trayPages) _themeKindOf(page)];
    _pageScrollControllers = {
      for (final kind in ThemePageKind.values) kind: ScrollController(),
    };
    _tabs = TabController(length: _tabPageKinds.length, vsync: this);
    _tabs.addListener(_onTabChanged);
    _trayGlyphControllers = {
      for (final page in _trayAnimatedPages)
        page: AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 600),
        ),
    };
    _lastTrayTabIndex = _tabs.index;
    widget.pageSwitchRequest?.addListener(_handlePageSwitchRequest);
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
    if (_tabs.index < 0 || _tabs.index >= _tabPageKinds.length) return;
    if (_lastTrayTabIndex != _tabs.index) {
      _lastTrayTabIndex = _tabs.index;
      _playTrayGlyphAnimation(_trayPages[_tabs.index]);
    }
    final kind = _tabPageKinds[_tabs.index];
    // 换页签后列表处于明确位置，托盘先恢复完整导航。
    _trayMinimize.expand();
    _scrollOffsets.putIfAbsent(kind, () => 0);
    // 用户自己切到别的页签就结束高亮；去对账时的跳转不会误伤。
    if (_reveal != null && kind != ThemePageKind.home) {
      _clearReveal();
    }
    // 编辑态换页签就换编辑目标页，否则第一笔改动会写到进入时的页面。
    final edit = ThemeEditScope.read(context);
    if (edit != null) {
      edit.page = kind;
    }
    setState(() {});
  }

  void _playTrayGlyphAnimation(TrayPage page) {
    for (final entry in _trayGlyphControllers.entries) {
      if (entry.key == page) {
        entry.value.forward(from: 0);
      } else {
        entry.value.stop();
        entry.value.value = 0;
      }
    }
  }

  void _handlePageSwitchRequest() {
    final request = widget.pageSwitchRequest?.value;
    if (request == null) return;
    widget.pageSwitchRequest?.value = null;
    _gotoTabPage(request);
  }

  @override
  void didUpdateWidget(HomePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pageSwitchRequest != widget.pageSwitchRequest) {
      oldWidget.pageSwitchRequest?.removeListener(_handlePageSwitchRequest);
      widget.pageSwitchRequest?.addListener(_handlePageSwitchRequest);
    }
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
        _gotoTabPage(ThemePageKind.home);
        setState(() {
          _reveal = null;
          _reconcileId = todo.id;
        });
      case ReconciliationTodoKind.gap:
        _gotoTabPage(ThemePageKind.home);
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
    _gotoTabPage(ThemePageKind.home);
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
    widget.pageSwitchRequest?.removeListener(_handlePageSwitchRequest);
    _tabs.removeListener(_onTabChanged);
    _tabs.dispose();
    for (final controller in _pageScrollControllers.values) {
      controller.dispose();
    }
    _trayFraction.dispose();
    _trayMinimize.dispose();
    for (final controller in _trayGlyphControllers.values) {
      controller.dispose();
    }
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
    final byId = {for (final txn in widget.session.view.txnsOf()) txn.id: txn};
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
    _gotoTabPage(ThemePageKind.home);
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
      onWriteOff: (target) => runTxnWriteOff(
        context,
        session: widget.session,
        txnId: target.id,
        income: target.flow == FlowKind.income,
        amountCents: target.amountCents,
      ),
      onConfirmEntry: (target) =>
          widget.editTxn(txnId: target.id, completeReview: true),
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
        view: widget.session.view,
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
    await ensureNextBudgetOccurrences(widget.session);
    if (!mounted) return;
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
    await ensureNextBudgetOccurrences(widget.session);
    if (!mounted) return;
    final result = await showAddTxnDialog(
      context,
      view: widget.session.view,
      now: widget.session.now,
      autoFocusAmount: autoFocusAmount,
      accountTrackingEnabled: widget.accountTrackingEnabled,
      planCandidates: _planCandidatesFor,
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
          await PartyUseCase(session: widget.session).add(input.party);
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
    if (ThemeEditScope.read(context) != null) {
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

  /// 首页流水上拉松手：多露出 30 天。
  void _loadMoreHomeTxns() {
    if (!mounted) return;
    setState(() => _homeVisibleDays += _homeLoadMoreStep);
  }

  /// 托盘偏好变化后重排页签：保留当前页，被移出的页退回首页。
  void _syncTrayPages() {
    final next = resolveTrayPages(
      widget.uiPrefs?.trayPages,
      accountsEnabled: widget.accountTrackingEnabled,
    );
    if (listEquals(next, _trayPages)) {
      if (mounted) setState(() {});
      return;
    }
    final currentKind = _tabPageKinds[_tabs.index];
    final nextKinds = [for (final page in next) _themeKindOf(page)];
    var nextIndex = nextKinds.indexOf(currentKind);
    if (nextIndex < 0) nextIndex = 0;
    final previous = _tabs;
    final controller = TabController(
      length: nextKinds.length,
      vsync: this,
      initialIndex: nextIndex,
    )..addListener(_onTabChanged);
    setState(() {
      _trayPages = next;
      _tabPageKinds = nextKinds;
      _tabs = controller;
      _lastTrayTabIndex = nextIndex;
    });
    _playTrayGlyphAnimation(next[nextIndex]);
    // 旧控制器等这一帧用完了再释放，避免和正在构建的 TabBarView 抢。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      previous.removeListener(_onTabChanged);
      previous.dispose();
    });
  }

  /// 管理页里的数据变化或托盘开关变化都走这里。
  void _onManagementChanged() {
    _refresh();
    _syncTrayPages();
  }

  /// 设置页的共用构造；独立路由再套一层和托盘页签同款的壳。
  Widget _settingsView({required double contentTopInset}) => SettingsPage(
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
  );

  void _openSettings() {
    final index = _tabPageKinds.indexOf(ThemePageKind.settings);
    if (index >= 0) {
      // 设置已加入托盘时直接切页签；从「我的」等上层页面进入时先退回首页。
      final navigator = Navigator.of(context);
      if (navigator.canPop()) {
        navigator.popUntil((route) => route.isFirst);
      }
      _tabs.animateTo(index);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => LedgerPageShell(
          title: '设置',
          toolbar: PageToolbar(
            id: 'page-toolbar-settings',
            pinned: const [],
            menuActions: pageMoreMenuItems(
              page: TrayPage.settings,
              prefs: widget.uiPrefs,
              onChanged: _onManagementChanged,
            ),
          ),
          body: (context, contentTopInset) =>
              _settingsView(contentTopInset: contentTopInset),
        ),
      ),
    );
  }

  Future<void> _openTxnSearchPage() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TxnSearchPage(
          session: widget.session,
          now: widget.session.now,
          basis: widget.statsBasis,
          accountTrackingEnabled: widget.accountTrackingEnabled,
          onTxnTap: _openTxnDetail,
          onSetFlow: _setFlow,
          onMergeTap: _resolveMerge,
          onPathTap: _resolvePath,
          rowActions: _rowActions,
          onAddTxn: _addTxn,
          onImport: widget.onImport,
        ),
      ),
    );
  }

  Future<void> _openReportPage() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReportViewPage(
          session: widget.session,
          editTxn: widget.editTxn,
          accountTrackingEnabled: widget.accountTrackingEnabled,
        ),
      ),
    );
  }

  Future<void> _pushIncomeRules() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => IncomeRulesPage(
          session: widget.session,
          prefs: widget.uiPrefs,
          onChanged: _onManagementChanged,
        ),
      ),
    );
    if (!mounted) return;
    setState(() {});
    _syncTrayPages();
  }

  Future<void> _pushAllocationRules() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AllocationRulesPage(
          session: widget.session,
          prefs: widget.uiPrefs,
          onChanged: _onManagementChanged,
        ),
      ),
    );
    if (!mounted) return;
    setState(() {});
    _syncTrayPages();
  }

  /// 切到分配页签；分配不在托盘时打开独立页面。
  Future<void> _openAllocationRules() async {
    final index = _tabPageKinds.indexOf(ThemePageKind.allocation);
    if (index >= 0) {
      _tabs.animateTo(index);
      return;
    }
    await _pushAllocationRules();
  }

  Future<void> _openSmartRepaymentPlans() async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => SmartRepaymentPlansPage(
          session: widget.session,
          onChanged: _onManagementChanged,
        ),
      ),
    );
    if (!mounted) return;
    setState(() {});
    _syncTrayPages();
  }

  Future<void> _openSpendingCalculator() async {
    final period = ReportPeriod.covering(
      widget.session.now,
      ReportPeriodUnit.month,
    );
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => SpendingPlanCalculatorPage(
          session: widget.session,
          rangeStart: period.start,
          rangeEnd: period.end,
        ),
      ),
    );
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _pushPartyManagement() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PartyManagementPage(
          session: widget.session,
          prefs: widget.uiPrefs,
          onChanged: _onManagementChanged,
        ),
      ),
    );
    if (!mounted) return;
    setState(() {});
    _syncTrayPages();
  }

  Future<void> _pushAccountsManagement() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => LedgerPageShell(
          title: '账户管理',
          toolbar: PageToolbar(
            id: 'page-toolbar-accounts-management',
            pinned: const [],
            menuActions: pageMoreMenuItems(
              page: TrayPage.accounts,
              prefs: widget.uiPrefs,
              onChanged: _onManagementChanged,
            ),
          ),
          body: (context, contentTopInset) => AccountsView(
            session: widget.session,
            claim: widget.claim,
            accountPrefs: widget.accountPrefs,
            merge: widget.merge,
            contentTopInset: contentTopInset,
            onChanged: _refresh,
            onImport: widget.onImport,
            header: _AssetsCard(
              view: widget.session.view,
              obscured: _amountsHidden,
            ),
          ),
        ),
      ),
    );
    if (!mounted) return;
    setState(() {});
    _syncTrayPages();
  }

  Future<void> _openMyPage() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MyPage(
          showAccounts: widget.accountTrackingEnabled,
          onOpenIncome: _pushIncomeRules,
          onOpenAllocation: _pushAllocationRules,
          onOpenDebts: _pushPartyManagement,
          onOpenAccounts: _pushAccountsManagement,
          onOpenSettings: _openSettings,
        ),
      ),
    );
    if (!mounted) return;
    setState(() {});
    _syncTrayPages();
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

  /// 首页预算进度选哪条预算：配置落在界面偏好里，只改展示不改口径。
  Future<void> _pickHomeBudgetProgress() async {
    final prefs = widget.uiPrefs;
    if (prefs == null) return;
    final picked = await showHomeBudgetProgressPicker(
      context,
      options: homeBudgetProgressOptions(widget.session),
      selectedRef: prefs.homeBudgetRef,
    );
    if (picked == null) return;
    await prefs.setHomeBudgetRef(picked.isEmpty ? null : picked);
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

    final homeHeader = Padding(
      padding: EdgeInsets.fromLTRB(
        context.ledgerSpacing.pagePadding,
        8,
        context.ledgerSpacing.pagePadding,
        8,
      ),
      child: Column(
        children: [
          _MonthCard(
            view: view,
            now: now,
            basis: widget.statsBasis,
            obscured: _amountsHidden,
            budget: _displayBudgetEnvelope(
              widget.session,
              widget.session.budgetNow,
              preferredRef: widget.uiPrefs?.homeBudgetRef,
            ),
            budgetTitle: widget.uiPrefs?.homeBudgetRef == null
                ? null
                : _homeBudgetProgressTitleOf(
                    widget.session,
                    widget.uiPrefs!.homeBudgetRef!,
                  ),
            guidance: widget.session.spendingGuidance,
            onToggleObscured: () =>
                setState(() => _amountsHidden = !_amountsHidden),
            onPickBudget: _pickHomeBudgetProgress,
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
            onOpenPlannedTransfers: () => unawaited(_openAllocationRules()),
          ),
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
                onOpenSettings: _openSettings,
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
    );

    Widget pageFor(TrayPage page, double contentTopInset) => switch (page) {
      // 首页：顶部卡片 + 流水；列表拉到最底上拉松手加载更早的流水。
      TrayPage.home => TxnsView(
        key: _txnsKey,
        view: view,
        now: now,
        basis: widget.statsBasis,
        scrollController: _pageScrollControllers[ThemePageKind.home],
        contentTopInset: contentTopInset,
        showFilters: false,
        showMonthHeaders: true,
        accountTrackingEnabled: widget.accountTrackingEnabled,
        onTxnTap: _openTxnDetail,
        onSetFlow: _setFlow,
        onMergeTap: _resolveMerge,
        onPathTap: _resolvePath,
        rowActions: _rowActions,
        onAddTxn: _addTxn,
        onImport: widget.onImport,
        visibleDays: _homeVisibleDays,
        onLoadMore: _loadMoreHomeTxns,
        reveal: _reveal,
        onRevealDismiss: _clearReveal,
        reconciliation: reconciliation,
        onReconciliationExit: () => setState(() => _reconcileId = null),
        onReconcileDrop: _reconcileDrop,
        onReconcileDelete: _reconcileDelete,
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
        header: homeHeader,
      ),
      TrayPage.income => PlanRulesView(
        session: widget.session,
        category: PlanRuleCategory.income,
        contentTopInset: contentTopInset,
        onChanged: _refresh,
      ),
      TrayPage.allocation => PlanRulesView(
        session: widget.session,
        category: PlanRuleCategory.allocation,
        contentTopInset: contentTopInset,
        onChanged: _refresh,
      ),
      TrayPage.debts => PartyManagementView(
        session: widget.session,
        contentTopInset: contentTopInset,
        onChanged: _refresh,
      ),
      TrayPage.accounts => AccountsView(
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
      TrayPage.settings => _settingsView(contentTopInset: contentTopInset),
    };

    final edit = editSession;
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
    // 统一页面外壳（规范 §1）：L0 背景 / L1 内容 / L2 液态玻璃操作层。
    final scaffold = LedgerPageShell(
      hideAppBar: _captureReviewChromeHidden,
      appBar: appBar,
      extendBody: glassOn,
      bottomBar: _captureReviewChromeHidden || bottomBar == null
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
      body: (context, contentTopInset) {
        final tabPages = [
          for (final page in _trayPages) pageFor(page, contentTopInset),
        ];
        return LayoutBuilder(
          builder: (context, constraints) {
            return NotificationListener<ScrollNotification>(
              onNotification: (notification) {
                _trayMinimize.handleNotification(notification);
                _handleChromeScroll(notification);
                return false;
              },
              child: KeyedSubtree(
                child: TabBarView(
                  controller: _tabs,
                  physics: ledgerTabSwipePhysics,
                  children: [
                    for (var i = 0; i < tabPages.length; i++)
                      _withPageScroll(i, _themedPage(i, tabPages[i])),
                  ],
                ),
              ),
            );
          },
        );
      },
    );

    final screenHeight = MediaQuery.sizeOf(context).height;
    final trayHeight = (screenHeight * _trayFraction.value)
        .clamp(screenHeight * 0.24, screenHeight * 0.72)
        .toDouble();
    final content = Stack(
      children: [
        Positioned.fill(child: scaffold),
        if (edit != null)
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
    final kind = _tabPageKinds[index];
    final wasCompact = (_scrollOffsets[kind] ?? 0) > _chromeScrollThreshold;
    final compact = offset > _chromeScrollThreshold;
    _scrollOffsets[kind] = offset;
    if (compact != wasCompact) {
      setState(() {});
    }
  }

  bool get _topChromeCompact =>
      (_scrollOffsets[_tabPageKinds[_tabs.index]] ?? 0) >
      _chromeScrollThreshold;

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
        _openSettings();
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
      case PageTool.txnSummary:
      case PageTool.txnDetail:
        // 筛选住进了搜索页与报表页；明细 / 汇总切换随流水页一起取消。
        break;
      case PageTool.txnSearch:
        unawaited(_openTxnSearchPage());
      case PageTool.report:
        unawaited(_openReportPage());
      case PageTool.mine:
        unawaited(_openMyPage());
      case PageTool.createPlan:
        unawaited(_openAllocationRules());
      case PageTool.smartRepayment:
        unawaited(_openSmartRepaymentPlans());
      case PageTool.spendingCalculator:
        unawaited(_openSpendingCalculator());
      case PageTool.batch:
        setState(() {
          _batchMode = !_batchMode;
          if (!_batchMode) _txnBatchSelection = TxnBatchSelection.empty;
        });
      case PageTool.batchExit:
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
      case PageTool.save:
        break;
    }
  }

  void _enterThemeEdit({ThemeComponentKind? kind}) {
    final start = widget.onStartThemeEdit;
    if (start == null) return;
    HapticFeedback.mediumImpact();
    start(_tabPageKinds[_tabs.index], kind);
  }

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
    if (kind == ThemePageKind.home) {
      return child;
    }
    return PrimaryScrollController(
      controller: _pageScrollControllers[kind]!,
      child: child,
    );
  }

  Set<PageTool> get _batchToolbarDisabledItems {
    if (!_batchMode || _tabPageKinds[_tabs.index] != ThemePageKind.home) {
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
    final trayPage = _trayPageOf(page);
    final appBarStyle = context.ledgerComponentStyle(ThemeComponentKind.appBar);

    var pinned = const <PageTool>[];
    var collapsed = const <PageTool>[];
    switch (page) {
      case ThemePageKind.home:
        if (_batchMode) {
          // 批量态右上角只保留「退出批量操作」的 X；全选 / 改类型 / 关联计划 /
          // 删除这些具体操作带文案进底部批量托盘，避免顶栏和托盘重复出现。
          pinned = const [PageTool.batchExit];
          collapsed = const [];
        } else {
          // 右上角只放首页自己的动作：搜索、报表常驻，其余收进「更多操作」。
          // 「我的」是页面入口，固定在左上角，不混进本页操作。
          pinned = const [PageTool.txnSearch, PageTool.report];
          collapsed = const [
            PageTool.batch,
            PageTool.notifications,
            PageTool.editStrips,
          ];
        }
      case ThemePageKind.accounts:
        pinned = const [PageTool.batch, PageTool.toggleAmounts];
        collapsed = const [];
      case ThemePageKind.income:
      case ThemePageKind.allocation:
      case ThemePageKind.settings:
      case ThemePageKind.debts:
        pinned = const [];
        collapsed = const [];
      // 流水页、旧报表与旧计划 / 规划页签已经取消，枚举值只为兼容旧主题数据保留。
      case ThemePageKind.transactions:
      case ThemePageKind.reports:
      case ThemePageKind.planning:
      case ThemePageKind.plans:
      case ThemePageKind.recurring:
        break;
    }

    // 可加入托盘的展示页：右上角的「更多操作」里带加入 / 移出托盘。
    final showTrayPin =
        trayPage != null && TrayPage.pinnable.contains(trayPage);

    if (pinned.isEmpty &&
        collapsed.isEmpty &&
        !showTrayPin &&
        shell != PageShell.topTabs) {
      return null;
    }

    final visibleCount = pinned.length + (collapsed.isEmpty ? 0 : 1);
    final splitCount = visibleCount ~/ 2;
    // 首页左上角固定成「我的」入口；搜索与报表留在右上角「更多操作」
    // 左边，其余页仍按原规则把常用工具分成左右两组。
    final leadingPinned = page == ThemePageKind.home
        ? (_batchMode ? const <PageTool>[] : const <PageTool>[PageTool.mine])
        : pinned
              .take(splitCount > pinned.length ? pinned.length : splitCount)
              .toList(growable: false);
    final trailingPinned = page == ThemePageKind.home
        ? pinned
        : pinned.skip(leadingPinned.length).toList(growable: false);
    final showScrollToTop = _topChromeCompact;
    final badgeCounts = <PageTool, int>{PageTool.notifications: unreadTodos};
    final leadingVisibleCount =
        leadingPinned.length + (showScrollToTop ? 1 : 0);
    final Widget? leadingToolbar;
    // 首页左上角固定挂着「我的」；其他没有常驻入口的页不挂空药丸。
    if (leadingVisibleCount == 0 && page != ThemePageKind.home) {
      leadingToolbar = null;
    } else {
      leadingToolbar = PageToolbar(
        id: 'page-toolbar-leading',
        pinned: leadingPinned,
        badgeCounts: badgeCounts,
        disabledItems: _batchToolbarDisabledItems,
        onAction: _handlePageTool,
        showScrollToTop: showScrollToTop,
        onScrollToTop: _scrollCurrentPageToTop,
        singleGroup: true,
      );
    }
    // 管理页的「加入 / 移出托盘」与本页动作住在同一颗「更多操作」玻璃菜单里。
    final pageMoreActions = <PageToolMenuItem>[
      if (showTrayPin)
        ...pageMoreMenuItems(
          page: trayPage,
          prefs: widget.uiPrefs,
          onChanged: _onManagementChanged,
          actions: trayPage == TrayPage.debts
              ? [
                  PageMoreAction(
                    key: const ValueKey('debts-smart-repayment'),
                    label: '智能还款计划',
                    onSelected: () => unawaited(_openSmartRepaymentPlans()),
                  ),
                ]
              : const [],
        ),
    ];

    final trailingToolbar =
        trailingPinned.isEmpty && collapsed.isEmpty && pageMoreActions.isEmpty
        ? null
        : PageToolbar(
            pinned: trailingPinned,
            collapsed: collapsed,
            menuActions: pageMoreActions,
            badgeCounts: badgeCounts,
            disabledItems: _batchToolbarDisabledItems,
            onAction: _handlePageTool,
          );
    final scale = context.ledgerSpacing.scale;
    // 左侧槽位宽度必须等于 PageToolbar 真正渲染出的宽度：常用工具与
    // 回顶键同在一颗药丸里，没有额外的分桶间距。
    final toolbarItemWidth = PageToolbar.itemExtentOf(context);

    // 页面级操作全部住在顶栏右侧的玻璃药丸里（规范 §3.4）：创建计划、
    // 更多操作与本页动作共用同一套组件与菜单动效，不再另起 Material 控件。
    final actions = <Widget>[?trailingToolbar];

    final title = Text(
      page == ThemePageKind.home && _batchMode
          ? '已选 ${_txnBatchSelection.count} 笔'
          : trayPage?.label ?? page.name,
    );

    // 槽宽与工具实际宽度严格相等：多留的松弛量会把标题从屏幕正中挤开。
    // 日历按钮和回顶键同属这颗药丸，出现时按同一段 220ms 过渡展开。
    final leadingToolbarWidth =
        (leadingPinned.length + (showScrollToTop ? 1 : 0)) * toolbarItemWidth;
    final leadingWidth = leadingToolbar == null
        ? null
        : 20 * scale + leadingToolbarWidth;
    return LedgerAppBar(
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
              tabs: [for (final page in _trayPages) Tab(text: page.label)],
            )
          : null,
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
    if (_batchMode && _tabPageKinds[_tabs.index] == ThemePageKind.home) {
      return _buildTxnBatchTray(context);
    }
    if (_trayPages.length == 1 && _shell != PageShell.topTabs) {
      // 首页之外的展示页都移出后：隐藏托盘，只把「记一笔」居中。
      return _buildCenteredAddButton(context);
    }
    return switch (_shell) {
      PageShell.tray => _trackTrayPointer(_buildTray(context)),
      PageShell.ios => _buildIosTabs(context),
      PageShell.topTabs => null,
    };
  }

  /// 托盘整条的指针跟踪，配合首页格「记一笔」的松手触发。
  Widget _trackTrayPointer(Widget child) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: (event) {
      if (_trayPointer != null) return;
      _trayPointer = event.pointer;
      _trayPointerDown = event.localPosition;
      _trayPointerUp = null;
      _pendingHomeAddTxn = false;
    },
    onPointerUp: (event) {
      if (event.pointer != _trayPointer) return;
      _trayPointer = null;
      _trayPointerUp = event.localPosition;
      if (!_pendingHomeAddTxn) return;
      // 慢按：按下时已经回调过选中，这里等松手落点仍在原处才记账。
      final trigger = _trayTapStayedPut();
      _pendingHomeAddTxn = false;
      if (trigger) _addTxn();
    },
    onPointerCancel: (event) {
      if (event.pointer != _trayPointer) return;
      _trayPointer = null;
      _resetTrayTap();
    },
    child: child,
  );

  /// 只剩首页时的底部操作：不渲染托盘，只居中放一颗「记一笔」圆钮。
  Widget _buildCenteredAddButton(BuildContext context) {
    final theme = Theme.of(context);
    final navStyle = context.ledgerComponentStyle(
      ThemeComponentKind.navigation,
    );
    final navColor = navStyle?.background == null
        ? theme.colorScheme.surfaceContainerLowest
        : Color(navStyle!.background!);
    final iconColor = navStyle?.foreground == null
        ? theme.colorScheme.onSurface
        : Color(navStyle!.foreground!);
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.paddingOf(context).bottom + 8,
      ),
      child: ThemeEditTarget(
        kind: ThemeComponentKind.navigation,
        child: Center(
          heightFactor: 1,
          child: Tooltip(
            message: '记一笔',
            child: GlassIconButton(
              key: const ValueKey('tray-action'),
              icon: const Icon(Icons.add),
              size: 56,
              iconSize: 26,
              iconColor: iconColor,
              semanticLabel: '记一笔',
              onPressed: _addTxn,
              quality: ledgerGlassQualityOf(context),
              settings: ledgerTraySurfaceSettingsOf(context, tint: navColor),
            ),
          ),
        ),
      ),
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

    final homeActive = _trayPages[_tabs.index] == TrayPage.home;
    Widget tabIcon(TrayPage page, String label, IconData icon, bool active) {
      final progress = active
          ? _trayGlyphControllers[page] ??
                const AlwaysStoppedAnimation<double>(1)
          : const AlwaysStoppedAnimation<double>(1);
      return TrayTabIcon(
        page: page,
        label: label,
        iconData: icon,
        labelStyle: labelStyle,
        progress: progress,
      );
    }

    GlassTab tab({
      required Key key,
      required TrayPage page,
      required IconData icon,
      required String label,
      required bool active,
    }) => GlassTab(
      // 文字和图标放在同一颗 icon 里：托盘收起后库只画选中格的内容，
      // 这样往中间收成短托盘时文字也一起保留。
      icon: KeyedSubtree(key: key, child: tabIcon(page, label, icon, active)),
      semanticLabel: label,
    );

    // 首页激活时，首页那一格承担本页主操作「记一笔」：仍是托盘里的普通一格，
    // 槽位、指示器和几何都不变，点击直接打开记账页；离开首页后恢复成普通
    // 首页页签。托盘因此不用在右下角另挂动作圆钮，左右对称。
    GlassTab homeActionTab() => GlassTab(
      icon: KeyedSubtree(
        key: const ValueKey('tray-tab-home'),
        child: tabIcon(TrayPage.home, '记一笔', Icons.add, false),
      ),
      semanticLabel: '记一笔',
    );

    GlassTabBarTrailingButton? trailingAction() {
      if (ThemeEditScope.maybeOf(context) != null) return null;
      switch (_trayPages[_tabs.index]) {
        case TrayPage.home:
          // 记一笔已经住进首页页签那一格，不再单独占右侧圆钮槽位。
          return null;
        case TrayPage.accounts:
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
        case TrayPage.income:
        case TrayPage.allocation:
        case TrayPage.debts:
          return null;
        case TrayPage.settings:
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

    final trailing = trailingAction();
    // 常驻托盘只在页面多时铺满；首页 + 规划两页时收成一枚水平居中的
    // 短托盘，不再把两枚页签拉开占满整条屏幕。
    // 每枚页签一个宽度，动作圆钮与药丸之间留 8pt（库里的 spacing）。
    final perTab = (navStyle?.height == null ? 76.0 : 84.0) * scale;
    final trailingWidth = trailing == null ? 0.0 : geometry.barHeight + 8;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final trayWidth = math.min(
      screenWidth,
      geometry.horizontalPadding * 2 +
          perTab * _trayPages.length +
          trailingWidth,
    );

    return Padding(
      // 原生 Tab Bar 贴近屏幕底边；原有安全区与呼吸位整体缩到 1/4。
      padding: EdgeInsets.only(bottom: geometry.bottomInset),
      child: ThemeEditTarget(
        kind: ThemeComponentKind.navigation,
        child: Center(
          // bottomNavigationBar 给的是整屏的松弛约束；不给 heightFactor
          // 的 Center 会撑满整屏高度，把页面内容挤成 0 高。
          heightFactor: 1,
          child: SizedBox(
            width: trayWidth,
            child: GlassTabBar.minimizable(
              key: const ValueKey('tray-control'),
              tabs: [
                for (var i = 0; i < _trayPages.length; i++)
                  if (_trayPages[i] == TrayPage.home && homeActive)
                    homeActionTab()
                  else
                    tab(
                      key: ValueKey(
                        'tray-tab-${_trayKeySuffix(_trayPages[i])}',
                      ),
                      page: _trayPages[i],
                      icon: _trayIcon(_trayPages[i]),
                      label: _trayPages[i].label,
                      active: i == _tabs.index,
                    ),
              ],
              selectedIndex: _tabs.index,
              onTabSelected: (index) {
                _trayMinimize.expand();
                // 首页激活时，首页那一格是「记一笔」：点它直接记账，不再重复选页。
                if (_trayPages[index] == TrayPage.home &&
                    _trayPages[_tabs.index] == TrayPage.home) {
                  if (_trayPointer != null) {
                    // 慢按：按下就回调到这里，等同一根手指原地松手再记账。
                    _pendingHomeAddTxn = true;
                    return;
                  }
                  // 快点：库在抬手识别成 tap 之后才回调，此时手指已离开；
                  // 只有松手点仍在按下处才算一次点击。
                  final trigger = _trayTapStayedPut();
                  _resetTrayTap();
                  if (trigger) _addTxn();
                  return;
                }
                _pendingHomeAddTxn = false;
                _tabs.animateTo(index);
              },
              minimizeController: _trayMinimize,
              onMinimizedTabTap: () {
                _trayMinimize.expand();
                // 收起态只剩选中页签圆钮：在首页它就是那颗「记一笔」。
                if (_trayPages[_tabs.index] == TrayPage.home) _addTxn();
              },
              trailingButton: trailing,
              horizontalPadding: geometry.horizontalPadding,
              verticalPadding: geometry.verticalPadding,
              barHeight: geometry.barHeight,
              // 收起态从两侧往中间收：居中保留选中格（图标 + 文字），
              // 高度与展开态一致，不再缩成一颗小圆钮。
              minimizedBarHeight: geometry.barHeight,
              tabPillAnchor: GlassTabPillAnchor.center,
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
                      aberration: ui.lerpDouble(
                        0.8,
                        2.7,
                        liquidStyle.dispersion,
                      ),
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
        for (final page in _trayPages)
          BottomNavigationBarItem(
            icon: Icon(_trayIcon(page), size: iconSize),
            label: page.label,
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
    this.budgetTitle,
    required this.guidance,
    required this.onToggleObscured,
    this.onPickBudget,
  });

  final LedgerView view;
  final DateTime now;
  final StatsBasis basis;
  final bool obscured;
  final BudgetEnvelope? budget;
  final String? budgetTitle;
  final SpendingGuidance guidance;
  final VoidCallback onToggleObscured;
  final VoidCallback? onPickBudget;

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
              budgetTitle: budgetTitle,
              guidance: guidance,
              obscured: obscured,
              onPickBudget: onPickBudget,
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
    this.budgetTitle,
    required this.guidance,
    required this.obscured,
    this.onPickBudget,
  });

  final BudgetEnvelope? envelope;
  final String? budgetTitle;
  final SpendingGuidance guidance;
  final bool obscured;
  final VoidCallback? onPickBudget;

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
              Expanded(
                child: InkWell(
                  key: const ValueKey('home-budget-picker-trigger'),
                  onTap: onPickBudget,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('预算进度', style: theme.textTheme.labelMedium),
                      if (budgetTitle != null)
                        Flexible(
                          child: Text(
                            ' · $budgetTitle',
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                      Icon(
                        Icons.expand_more,
                        size: 16,
                        color: colors.onSurfaceVariant,
                      ),
                    ],
                  ),
                ),
              ),
              Text(
                obscured
                    ? '¥ ••••••'
                    : envelope.advanceOccupiedCents > 0
                    ? '原 ¥ ${Money(envelope.effectiveAllocatedCents)} − '
                          '垫付 ¥ ${Money(envelope.advanceOccupiedCents)} '
                          '= 实际 ¥ ${Money(envelope.actualBudgetCents)}'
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

/// 底部托盘共用的几何。
///
/// 顶栏工具、搜索栏与托盘要对齐的内距必须和托盘自己画出来的那份完全一致，
/// 所以只在这里算一次。
final class _TrayGeometry {
  const _TrayGeometry({
    required this.bottomInset,
    required this.verticalPadding,
    required this.horizontalPadding,
    required this.barHeight,
  });

  /// 托盘外层底部内距（含安全区的那 1/4 呼吸位）。
  final double bottomInset;

  /// 玻璃条内部上下内距。
  final double verticalPadding;

  /// 玻璃条内部左右内距。
  final double horizontalPadding;

  /// 玻璃条高度；展开态与收起态保持一致。
  final double barHeight;

  /// 托盘整体高度（含外层底部内距）。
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
  );
}
