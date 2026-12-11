import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoTabBar, CupertinoTheme;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback, SystemNavigator;

import '../../application/capture/capture_runner.dart';
import '../../application/session/ledger_session.dart';
import '../../application/usecases/account_prefs.dart';
import '../../application/usecases/add_txn.dart';
import '../../application/usecases/advances.dart';
import '../../application/usecases/capture_events.dart';
import '../../application/usecases/claim_account.dart';
import '../../application/usecases/confirm_transfer.dart';
import '../../application/usecases/delete_txn.dart';
import '../../application/usecases/edit_txn.dart';
import '../../application/usecases/link_paths.dart';
import '../../application/usecases/merge_accounts.dart';
import '../../application/usecases/merge_txns.dart';
import '../../application/usecases/page_extensions.dart';
import '../../application/usecases/parties.dart';
import '../../application/usecases/planning.dart';
import '../../application/usecases/theme_extensions.dart';
import '../../application/usecases/ui_prefs.dart';
import '../../application/usecases/wechat_transfers.dart';
import '../../core/money.dart';
import '../../domain/derive_window_dues.dart';
import '../../domain/model/fab_settings.dart';
import '../../domain/model/home_strips.dart';
import '../../domain/model/home_toolbar.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/page_shell.dart';
import '../../domain/model/planning.dart';
import '../../domain/theme/theme_tokens.dart';
import '../../domain/model/wechat_transfer.dart';
import '../../ports/device_bridge.dart';
import '../../ports/local_data.dart';
import '../../ports/theme_extensions.dart';
import '../../ports/txn_notifier.dart';
import '../../ports/ui_prefs.dart';
import '../ledger_reveal.dart';
import '../widgets/accounts_view.dart';
import '../widgets/add_open_item_dialog.dart';
import '../widgets/add_txn_dialog.dart';
import '../widgets/ledger_backdrop.dart';
import '../widgets/ledger_fab.dart';
import '../widgets/ledger_glass_surface.dart';
import '../widgets/home_toolbar.dart';
import '../widgets/home_strips_section.dart';
import '../widgets/recurring_params_dialog.dart';
import '../widgets/ledger_money_text.dart';
import '../widgets/manual_merge_sheet.dart';
import '../widgets/monthly_recurring_sheet.dart';
import '../widgets/merge_candidate_sheet.dart';
import '../widgets/page_capture_alert_card.dart';
import '../widgets/payment_path_sheet.dart';
import '../widgets/reconciliation_todo_sheet.dart';
import '../widgets/transfer_mark_dialog.dart';
import '../widgets/theme_edit_target.dart';
import '../widgets/txn_detail_sheet.dart';
import '../widgets/txn_edit_sheets.dart';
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
import '../widgets/background_edit_panel.dart';
import '../widgets/theme_edit_tray.dart';
import '../widgets/ledger_app_bar.dart';

/// 页签顺序与 ThemePageKind 的对应；报表与规划各占一个页签，
/// 主题面板按这里的 kind 取页面覆盖段。
const List<ThemePageKind> _tabPageKinds = [
  ThemePageKind.home,
  ThemePageKind.transactions,
  ThemePageKind.accounts,
  ThemePageKind.reports,
  ThemePageKind.planning,
  ThemePageKind.settings,
];

/// 首页：流水、账户、报表、规划与设置通过底部页签或左右滑动切换；
/// 记一笔只保留右下角的悬浮加号，可在设置里开关。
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
    this.captureEnabled = true,
    this.notifier,
    this.uiPrefs,
    this.themePreference = ThemePreference.system,
    this.onThemeChanged,
    this.statsBasis = StatsBasis.economic,
    this.onStatsBasisChanged,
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

  /// 用户是否已经同意隐私政策；未同意时不启动采集轮询。
  final bool captureEnabled;
  final TxnNotifier? notifier;
  final UiPrefsUseCase? uiPrefs;
  final ThemePreference themePreference;
  final ValueChanged<ThemePreference>? onThemeChanged;
  final StatsBasis statsBasis;
  final ValueChanged<StatsBasis>? onStatsBasisChanged;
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
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final TabController _tabs = TabController(
    length: _tabPageKinds.length,
    vsync: this,
  );
  StreamSubscription<CaptureReport>? _captureSub;
  StreamSubscription<String>? _openTxnSub;
  bool _reloading = false;
  bool _batchMode = false;
  bool _addTxnOpened = false;
  bool _amountsHidden = false;
  bool _pageAlertDismissed = false;
  bool _consumingOpenTxn = false;
  LedgerReveal? _reveal;
  Timer? _revealTimer;
  String? _reconcileId;
  final _trayFraction = ValueNotifier<double>(0.42);
  final _pageViewportKey = GlobalKey();
  DateTime? _lastBackAt;

  AdvanceUseCase get _advances => AdvanceUseCase(session: widget.session);

  AdvanceActions get _advanceActions => AdvanceActions(
    markReimbursable:
        ({required txnId, required externalParty, dueAt, reason}) =>
            _advances.markReimbursable(
              txnId: txnId,
              externalParty: externalParty,
              dueAt: dueAt,
              reason: reason,
            ),
    markPayable: ({required txnId, required externalParty, dueAt, reason}) =>
        _advances.markPayable(
          txnId: txnId,
          externalParty: externalParty,
          dueAt: dueAt,
          reason: reason,
        ),
    settle: ({required borrowId, required amountCents, txnId}) => _advances
        .settle(borrowId: borrowId, amountCents: amountCents, txnId: txnId),
    close: (borrowId) => _advances.close(borrowId),
    cancel: (borrowId) => _advances.cancel(borrowId),
    createParty: (name) => PartyUseCase(session: widget.session).add(name),
  );

  /// 详情弹层里「记为周期性」的写操作，落到计划层的周期规则。
  RecurringActions get _recurringActions {
    final usecase = PlanningUseCase(session: widget.session);
    return RecurringActions(
      createFromTxn: (input) => usecase.createRecurring(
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
        sourceTxnId: input.sourceTxnId,
      ),
      revise: (ruleId, input) => usecase.reviseRecurring(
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
        sourceTxnId: input.sourceTxnId,
      ),
      stop: (ruleId, {required effectiveFrom}) =>
          usecase.stopRecurring(ruleId, effectiveFrom: effectiveFrom),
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
    _tabs.addListener(_onTabChanged);
    _captureSub = widget.capture?.reports.listen((_) {
      if (mounted) setState(() {});
    });
    _openTxnSub = widget.notifier?.openTxnRequests.listen(
      (txnId) => unawaited(_openTxnById(txnId)),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_consumePendingOpenTxn());
    });
    if (widget.captureEnabled) widget.capture?.start();
  }

  void _onTabChanged() {
    if (!mounted) return;
    // 用户自己切到别的页签就结束高亮；去对账时的 animateTo(1) 不会误伤。
    if (_reveal != null && _tabs.index != 1) _clearReveal();
    // 编辑态换页签就换编辑目标页，否则第一笔改动会写到进入时的页面。
    final edit = context.getInheritedWidgetOfExactType<ThemeEditScope>();
    if (edit != null) {
      edit.notifier?.page = _tabPageKinds[_tabs.index];
    }
    setState(() {});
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
        _tabs.animateTo(1);
        setState(() {
          _reveal = null;
          _reconcileId = todo.id;
        });
      case ReconciliationTodoKind.gap:
        _tabs.animateTo(1);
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
    _tabs.animateTo(1);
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
    widget.capture?.stop();
    _tabs.removeListener(_onTabChanged);
    _tabs.dispose();
    _trayFraction.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_refreshFromSources());
      unawaited(_consumePendingOpenTxn());
    }
  }

  /// 回到账本时把后台写过的 op 读回来，并立即 drain 一次采集队列，
  /// 不再等 20 秒轮询，也不要求用户手动点刷新。
  Future<void> _refreshFromSources() async {
    try {
      await widget.session.reload();
    } catch (error) {
      if (mounted) _showMessage('刷新流水失败：$error');
    }
    await widget.capture?.poll();
    if (mounted) setState(() {});
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  Future<void> _setFlow(Txn txn, FlowKind flow) async {
    if (flow == FlowKind.transfer) {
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
    final dragged = view.txns.where((txn) => txn.id == draggedId).firstOrNull;
    final target = view.txns.where((txn) => txn.id == targetId).firstOrNull;
    if (dragged == null || target == null) return;
    if (dragged.amountCents != target.amountCents ||
        dragged.direction != target.direction ||
        dragged.accountId != target.accountId) {
      if (dragged.amountCents == target.amountCents &&
          dragged.direction != target.direction &&
          dragged.accountId != target.accountId) {
        final pair = await showLedgerDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('配对为资金转移？'),
            content: const Text('两条流水金额相同、方向相反、账户不同，可能是同一笔转账的两端。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('不是'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('配对'),
              ),
            ],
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
      _showMessage('金额、方向或账户不一致，不能合并');
      return;
    }
    try {
      await widget.confirmMerge([draggedId, targetId], keepTxnId: targetId);
      _refresh();
      if (!mounted) return;
      _showUndo(
        '已合并为一笔',
        () => widget.confirmMerge.split([draggedId, targetId]),
      );
    } catch (error) {
      if (mounted) _showMessage('合并失败：$error');
    }
  }

  Future<void> _reconcileDelete(String txnId) async {
    try {
      await widget.deleteTxn(txnId);
      _refresh();
      if (!mounted) return;
      _showUndo('已删除这条导入流水', () => widget.deleteTxn.restore(txnId));
    } catch (error) {
      if (mounted) _showMessage('删除失败：$error');
    }
  }

  void _showUndo(String message, Future<void> Function() undo) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        action: SnackBarAction(
          label: '撤销',
          onPressed: () => unawaited(_runUndo(undo)),
        ),
      ),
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
      accountNames: accountNames,
    );
    if (choice == null || !mounted) return;

    final ids = [for (final txn in candidates) txn.id];
    try {
      if (choice.merge) {
        await widget.confirmMerge(choice.txnIds, keepTxnId: choice.keepTxnId);
        if (!mounted) return;
        _showMessage(
          choice.txnIds.length == ids.length ? '已合并为一笔' : '已合并选中的流水',
        );
      } else {
        await widget.rejectMerge(ids);
        if (!mounted) return;
        _showMessage('已按两笔保留');
      }
      _refresh();
    } catch (error) {
      if (mounted) _showMessage('处理疑似同一笔失败：$error');
    }
  }

  /// 任选另一笔流水，二次确认后合并为一笔，并明确保留哪一笔。
  Future<void> _mergeWith(Txn source) async {
    final view = widget.session.view;
    final candidates = [
      for (final txn in view.txns)
        if (txn.id != source.id) txn,
    ];
    if (candidates.isEmpty) {
      _showMessage('没有可以合并的另一笔流水');
      return;
    }
    final accountNames = {
      for (final account in view.accounts) account.id: account.displayName,
    };

    final target = await showTxnPickerSheet(
      context,
      candidates: candidates,
      accountNames: accountNames,
    );
    if (target == null || !mounted) return;

    final keepId = await showManualMergeConfirm(
      context,
      first: source,
      second: target,
      accountNames: accountNames,
    );
    if (keepId == null || !mounted) return;

    try {
      await widget.confirmMerge([source.id, target.id], keepTxnId: keepId);
      if (!mounted) return;
      _showMessage('已合并为一笔');
      _refresh();
    } catch (error) {
      if (mounted) _showMessage('合并失败：$error');
    }
  }

  /// 通知点开后按 id 找到流水；数据还没读回来时补一次 reload。
  Future<void> _openTxnById(String txnId) async {
    if (!mounted) return;
    _tabs.animateTo(1);
    var txn = widget.session.view.txns
        .where((item) => item.id == txnId)
        .firstOrNull;
    if (txn == null) {
      try {
        await widget.session.reload();
      } catch (_) {
        // 找不到时下面统一提示，不把 reload 失败单独抛给界面。
      }
      if (!mounted) return;
      txn = widget.session.view.txns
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
        view.txns
            .where(
              (txn) =>
                  txn.advanceId == borrow.id &&
                  txn.advanceRole == AdvanceRole.origin,
            )
            .firstOrNull ??
        view.txns.where((txn) => txn.id == borrow.originTxnId).firstOrNull;
    if (origin == null) {
      _showMessage('这笔往来没有可打开的原始流水');
      return;
    }
    await _openTxnDetail(origin);
  }

  Future<void> _openTxnDetail(Txn txn) async {
    _clearReveal();
    var current = txn;
    if (txn.isAccountUnread) {
      // 用户打开详情即视为已读：这时才把流水落到应用默认账户。
      try {
        await widget.editTxn(txnId: txn.id, accountId: txn.accountId);
        current =
            widget.session.view.txns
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
    final txnsById = {for (final item in view.txns) item.id: item};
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
      onOpenTxn: _openTxnDetail,
    );
    if (mounted) _refresh();
  }

  /// 删除资金转移时两侧一起移除；已经拆开的流水只删自己。
  Future<void> _deleteTxnOrTransfer(Txn txn) async {
    final view = widget.session.view;
    final txnsById = {for (final item in view.txns) item.id: item};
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
        ),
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
  );

  Future<void> _openWechatTransfers() async {
    final view = widget.session.view;
    final inbox = view.wechatTransferInbox;
    final txnsById = {for (final txn in view.txns) txn.id: txn};
    final transfersById = {
      for (final transfer in inbox.transfers) transfer.transferId: transfer,
    };
    await showWechatTransferInboxSheet(
      context,
      inbox: inbox,
      txnsById: txnsById,
      accounts: view.accounts,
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
      defaults: ManualTxnDefaults(
        flow: FlowKind.expense,
        amountCents: notice.amountCents,
        occurredAt: notice.receivedAt ?? notice.occurredAt,
        description: '微信转账',
        requireAccountChoice: true,
      ),
    );
    if (result is! AddTxnEntry || !mounted) return;
    final input = result.input;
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
      );
    } catch (error) {
      if (mounted) _showMessage('添加流水失败：$error');
      return;
    }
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
    _showMessage('已保存流水');
    _refresh();
  }

  Future<void> _reviewPending(PendingItem item) async {
    switch (item.kind) {
      case PendingKind.mergeCandidate:
        final txnsById = {
          for (final txn in widget.session.view.txns) txn.id: txn,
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
          _showMessage(item.message);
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
    final txnsById = {for (final txn in view.txns) txn.id: txn};
    final accountNames = {
      for (final account in view.accounts) account.id: account.displayName,
    };
    final choice = await showPaymentPathSheet(
      context,
      candidatePaths: candidatePaths,
      txnsById: txnsById,
      accountNames: accountNames,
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

  Future<void> _addTxn() async {
    final autoFocusAmount = !_addTxnOpened;
    _addTxnOpened = true;
    final result = await showAddTxnDialog(
      context,
      view: widget.session.view,
      now: widget.session.now,
      autoFocusAmount: autoFocusAmount,
    );
    if (result == null || !mounted) return;

    switch (result) {
      case AddOpenItemEntry(:final input):
        await _createOpenItem(input);
      case AddTxnEntry(:final input):
        await _createTxn(input);
    }
  }

  Future<void> _createTxn(ManualTxnInput input) async {
    try {
      await widget.addTxn(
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
      );
    } catch (error) {
      if (mounted) _showMessage('添加流水失败：$error');
      return;
    }
    if (!mounted) return;

    _showMessage(
      input.flow == FlowKind.transfer
          ? '已保存资金转移'
          : input.transfer == null
          ? '已保存流水'
          : '已保存流水与资金转移',
    );
    _refresh();
  }

  Future<void> _createOpenItem(OpenItemInput input) async {
    final payable = input.kind == OpenItemKind.payable;
    try {
      if (input.partyIsNew) {
        try {
          await PartyUseCase(session: widget.session).add(input.party);
        } catch (_) {
          // 同名对象已经存在时不用再写一次。
        }
      }
      if (payable) {
        await _advances.createPayable(
          externalParty: input.party,
          amountCents: input.amountCents,
          borrowedAt: input.borrowedAt,
          dueAt: input.dueAt,
          reason: input.reason,
          accountId: input.accountId,
        );
      } else {
        await _advances.createReceivable(
          externalParty: input.party,
          amountCents: input.amountCents,
          borrowedAt: input.borrowedAt,
          dueAt: input.dueAt,
          reason: input.reason,
          accountId: input.accountId,
        );
      }
    } catch (error) {
      if (mounted) _showMessage('添加往来失败：$error');
      return;
    }
    if (!mounted) return;
    _showMessage(payable ? '已保存待还' : '已保存待收');
    _refresh();
  }

  Future<void> _batchSetFlow(Set<String> ids, FlowKind flow) async {
    var done = 0;
    for (final id in ids) {
      try {
        await widget.editTxn(txnId: id, flow: flow);
        done++;
      } catch (error) {
        if (mounted) {
          _showMessage('批量改类型失败：\$error');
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
          _showMessage('批量删除失败：\$error');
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
      _showMessage('已重新处理 ${widget.session.view.txns.length} 笔流水');
      _refresh();
    } catch (error) {
      if (mounted) _showMessage('重新处理失败：$error');
    } finally {
      if (mounted) setState(() => _reloading = false);
    }
  }

  String get _tabTitle => switch (_tabs.index) {
    1 => '流水',
    2 => '账户',
    3 => '报表',
    4 => '规划',
    5 => '设置',
    _ => '寄己记',
  };

  /// 按页面语义跳页签；报表/规划拆成两页后不再写死下标。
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
    final fab = widget.uiPrefs?.fabSettings ?? const FabSettings();
    final editSession = ThemeEditScope.maybeOf(context);
    final showFab = fab.enabled;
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

    final tabPages = <Widget>[
      // 首页：本月收支 + 提示条 + 行动卡 + 本月明细，保持干净。
      TxnsView(
        view: view,
        now: now,
        basis: widget.statsBasis,
        initialPreset: TxnRangePreset.thisMonth,
        showFilters: false,
        onTxnTap: _openTxnDetail,
        onSetFlow: _setFlow,
        onMergeTap: _resolveMerge,
        onMergeWith: _mergeWith,
        onPathTap: _resolvePath,
        rowActions: _rowActions,
        onAddTxn: _addTxn,
        onImport: widget.onImport,
        onOpenReceivables: _openItems,
        onOpenPayables: () => _openItems(initialTab: 1),
        onShowAll: () => _tabs.animateTo(1),
        footer: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: TextButton.icon(
            key: const ValueKey('home-view-all'),
            onPressed: () => _tabs.animateTo(1),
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
              _MonthCard(
                view: view,
                now: now,
                basis: widget.statsBasis,
                obscured: _amountsHidden,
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
                onEdit: widget.uiPrefs == null ? null : _editHomeStrips,
                onOpenReceivables: _openItems,
                onOpenPayables: () => _openItems(initialTab: 1),
                onOpenPlannedTransfers: () =>
                    _gotoTabPage(ThemePageKind.planning),
              ),
              if (widget.capture != null &&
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
              ThemeEditTarget(
                kind: ThemeComponentKind.card,
                child: WechatTransferCard(
                  inbox: view.wechatTransferInbox,
                  onTap: _openWechatTransfers,
                ),
              ),
            ],
          ),
        ),
      ),
      // 流水：完整浏览、筛选、批量与对账。
      TxnsView(
        view: view,
        now: now,
        basis: widget.statsBasis,
        reveal: _reveal,
        onRevealDismiss: _clearReveal,
        reconciliation: reconciliation,
        onReconciliationExit: () => setState(() => _reconcileId = null),
        onReconcileDrop: _reconcileDrop,
        onReconcileDelete: _reconcileDelete,
        onTxnTap: _openTxnDetail,
        onSetFlow: _setFlow,
        onMergeTap: _resolveMerge,
        onMergeWith: _mergeWith,
        onPathTap: _resolvePath,
        rowActions: _rowActions,
        batchMode: _batchMode,
        onBatchExit: () => setState(() => _batchMode = false),
        onBatchSetFlow: _batchSetFlow,
        onBatchDelete: _batchDelete,
        onAddTxn: _addTxn,
        onImport: widget.onImport,
        onOpenReceivables: _openItems,
        onOpenPayables: () => _openItems(initialTab: 1),
      ),
      // 账户：总资产、待收、待还与账户列表。
      AccountsView(
        session: widget.session,
        claim: widget.claim,
        accountPrefs: widget.accountPrefs,
        merge: widget.merge,
        onChanged: _refresh,
        onImport: widget.onImport,
        batchMode: _batchMode,
        onBatchExit: () => setState(() => _batchMode = false),
        header: _AssetsCard(
          view: view,
          now: now,
          basis: widget.statsBasis,
          obscured: _amountsHidden,
          showMonthTotals: false,
          onToggleObscured: () =>
              setState(() => _amountsHidden = !_amountsHidden),
          onOpenReceivables: _openItems,
          onOpenPayables: () => _openItems(initialTab: 1),
        ),
      ),
      // 报表：报表与支出分类（已发生的口径）。
      ReportPage(
        session: widget.session,
        editTxn: widget.editTxn,
        batchMode: _batchMode,
      ),
      // 规划：预算与未来收支（计划的口径）。
      PlanningOverviewPage(session: widget.session, onChanged: _refresh),
      SettingsPage(
        capture: widget.capture,
        notifier: widget.notifier,
        uiPrefs: widget.uiPrefs,
        themePreference: widget.themePreference,
        onThemeChanged: widget.onThemeChanged,
        statsBasis: widget.statsBasis,
        onStatsBasisChanged: widget.onStatsBasisChanged,
        device: widget.device,
        session: widget.session,
        accountPrefs: widget.accountPrefs,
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
      ),
    ];

    final edit = editSession;
    final editing = edit != null;
    // 背景编辑只预览：页面不再响应点击与长按，换页仍由外层 TabBarView 处理。
    final backgroundOnly = editing && widget.themeEditBackgroundOnly;
    final scaffold = Scaffold(
      appBar: _buildAppBar(context, todos, unreadTodos),
      body: ThemeEditBackground(
        child: LayoutBuilder(
          builder: (context, constraints) {
            const inset = 16.0;
            final travelX = constraints.maxWidth - inset * 2 - fab.size;
            final travelY = constraints.maxHeight - inset * 2 - fab.size;
            final left = inset + (travelX > 0 ? travelX : 0) * fab.x;
            final top = inset + (travelY > 0 ? travelY : 0) * fab.y;
            return Stack(
              children: [
                Positioned.fill(
                  child: _withBackdrop(
                    context,
                    KeyedSubtree(
                      key: _pageViewportKey,
                      child: TabBarView(
                        controller: _tabs,
                        children: [
                          for (var i = 0; i < tabPages.length; i++)
                            _themedPage(
                              i,
                              backgroundOnly
                                  ? IgnorePointer(child: tabPages[i])
                                  : tabPages[i],
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (showFab && !editing)
                  Positioned(
                    left: left,
                    top: top,
                    // 加号浮在当前页上，配色跟着当前页的种子走。
                    child: _pageColors(
                      _tabs.index,
                      LedgerFab(
                        key: const ValueKey('shell-add'),
                        settings: fab,
                        onPressed: _addTxn,
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
      bottomNavigationBar: _buildBottomBar(context),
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
                panel: backgroundOnly
                    ? BackgroundEditPanel(
                        session: edit,
                        device: widget.device,
                        pageViewport: _pageViewportRect,
                        onPageSelected: (page) => _gotoTabPage(page),
                      )
                    : null,
              ),
            ),
          ),
      ],
    );
    return BackdropGroup(
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _handleBack();
        },
        child: content,
      ),
    );
  }

  void _handleToolbarAction(HomeToolbarItem item) {
    switch (item) {
      case HomeToolbarItem.notifications:
        unawaited(_openReconcileTodos());
      case HomeToolbarItem.themeEdit:
        _enterThemeEdit();
      case HomeToolbarItem.recurring:
        unawaited(showMonthlyRecurringSheet(context, session: widget.session));
      case HomeToolbarItem.batch:
        setState(() => _batchMode = !_batchMode);
    }
  }

  void _enterThemeEdit({ThemeComponentKind? kind}) {
    final start = widget.onStartThemeEdit;
    if (start == null) return;
    HapticFeedback.mediumImpact();
    start(_tabPageKinds[_tabs.index], kind);
  }

  /// 当前页签可视区域在屏幕上的矩形；页面背景的取景框按它定位。
  Rect? _pageViewportRect() {
    final box = _pageViewportKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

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
    return _PageTheme(
      themes: themes,
      kind: _tabPageKinds[index],
      child: body,
    );
  }

  /// 只套当前页配色的轻量包装，不画页面背景；给浮在页面上的加号用。
  Widget _pageColors(int index, Widget child) {
    final themes = widget.pageThemes;
    if (themes == null) return child;
    return Theme(
      data: themes.themeFor(
        _tabPageKinds[index],
        Theme.of(context).brightness,
      ),
      child: child,
    );
  }

  PreferredSizeWidget _buildAppBar(
    BuildContext context,
    List<ReconciliationTodo> todos,
    int unreadTodos,
  ) {
    final shell = _shell;
    final seed = _seedRolesForPage(_tabs.index, context);
    final ledger = shell == PageShell.tray;
    final appBarStyle = context.ledgerComponentStyle(ThemeComponentKind.appBar);
    return LedgerAppBar(
      toolbarHeight: appBarStyle?.height ?? (ledger ? 72 : 60),
      centerTitle: ledger ? null : true,
      title: ledger
          ? Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: seed.theme,
                    borderRadius: context.ledgerShapes.circular(13),
                  ),
                  child: Icon(
                    Icons.menu_book_rounded,
                    size: 21,
                    color: seed.onTheme,
                  ),
                ),
                const SizedBox(width: 12),
                Text(_tabTitle),
              ],
            )
          : Text(_tabTitle),
      actions: [
        HomeToolbar(
          settings:
              widget.uiPrefs?.homeToolbar ??
              HomeToolbarSettings.defaultSettings,
          unreadCount: unreadTodos,
          onAction: _handleToolbarAction,
        ),
      ],
      bottom: shell == PageShell.topTabs
          ? TabBar(
              key: const ValueKey('shell-top-tabs'),
              controller: _tabs,
              tabs: const [
                Tab(text: '首页'),
                Tab(text: '流水'),
                Tab(text: '账户'),
                Tab(text: '报表'),
                Tab(text: '规划'),
                Tab(text: '设置'),
              ],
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
    return switch (_shell) {
      PageShell.tray => _buildTray(context),
      PageShell.ios => _buildIosTabs(context),
      PageShell.topTabs => null,
    };
  }

  Widget _buildTray(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final spacing = context.ledgerSpacing;
    final shapes = context.ledgerShapes;
    final navStyle = context.ledgerComponentStyle(
      ThemeComponentKind.navigation,
    );
    // 液态玻璃：默认半透明底 + 背景模糊 + 顶部高光；
    // 主题包显式给过值时完全跟随主题包。
    final navColor = navStyle?.background == null
        ? colors.surfaceContainerLowest
        : Color(navStyle!.background!);
    final navRadius = navStyle?.radius == null
        ? shapes.navigation
        : navStyle!.radius! * shapes.scale;
    return ThemeEditTarget(
      kind: ThemeComponentKind.navigation,
      child: BottomAppBar(
        height: navStyle?.height ?? 80 * spacing.scale,
        padding: EdgeInsets.fromLTRB(
          spacing.pagePadding,
          8 * spacing.scale,
          spacing.pagePadding,
          10 * spacing.scale,
        ),
        color: Colors.transparent,
        elevation: 0,
        child: LedgerGlassSurface(
          navigation: true,
          color: navColor,
          radius: navRadius,
          opacity: navStyle?.opacity ?? 0.72,
          blurSigma: navStyle?.blur ?? 24,
          image: context.ledgerComponentImage(ThemeComponentKind.navigation),
          imageKind: ThemeComponentKind.navigation,
          sheen: true,
          padding: EdgeInsets.all(5 * spacing.scale),
          border: Border.all(color: colors.outlineVariant),
          child: _pageColors(
            _tabs.index,
            Stack(
              children: [
                const Positioned.fill(child: LedgerLaceEdge()),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: _TrayTab(
                        key: const ValueKey('tray-tab-home'),
                        selected: _tabs.index == 0,
                        icon: Icons.cottage_outlined,
                        label: '首页',
                        iconSize: navStyle?.iconSize,
                        fontSize: navStyle?.fontSize,
                        foreground: navStyle?.foreground == null
                            ? null
                            : Color(navStyle!.foreground!),
                        onTap: () => _tabs.animateTo(0),
                      ),
                    ),
                    Expanded(
                      child: _TrayTab(
                        key: const ValueKey('tray-tab-txns'),
                        selected: _tabs.index == 1,
                        icon: Icons.receipt_long_outlined,
                        label: '流水',
                        iconSize: navStyle?.iconSize,
                        fontSize: navStyle?.fontSize,
                        foreground: navStyle?.foreground == null
                            ? null
                            : Color(navStyle!.foreground!),
                        onTap: () => _tabs.animateTo(1),
                      ),
                    ),
                    Expanded(
                      child: _TrayTab(
                        key: const ValueKey('tray-tab-accounts'),
                        selected: _tabs.index == 2,
                        icon: Icons.account_balance_wallet_outlined,
                        label: '账户',
                        iconSize: navStyle?.iconSize,
                        fontSize: navStyle?.fontSize,
                        foreground: navStyle?.foreground == null
                            ? null
                            : Color(navStyle!.foreground!),
                        onTap: () => _tabs.animateTo(2),
                      ),
                    ),
                    Expanded(
                      // 报表：已发生的统计与分类；主题 kind 沿用 reports。
                      child: _TrayTab(
                        key: const ValueKey('tray-tab-reports'),
                        selected: _tabs.index == 3,
                        icon: Icons.bar_chart_outlined,
                        label: '报表',
                        iconSize: navStyle?.iconSize,
                        fontSize: navStyle?.fontSize,
                        foreground: navStyle?.foreground == null
                            ? null
                            : Color(navStyle!.foreground!),
                        onTap: () => _tabs.animateTo(3),
                      ),
                    ),
                    Expanded(
                      child: _TrayTab(
                        key: const ValueKey('tray-tab-planning'),
                        selected: _tabs.index == 4,
                        icon: Icons.insights_outlined,
                        label: '规划',
                        iconSize: navStyle?.iconSize,
                        fontSize: navStyle?.fontSize,
                        foreground: navStyle?.foreground == null
                            ? null
                            : Color(navStyle!.foreground!),
                        onTap: () => _tabs.animateTo(4),
                      ),
                    ),
                    Expanded(
                      child: _TrayTab(
                        key: const ValueKey('tray-tab-settings'),
                        selected: _tabs.index == 5,
                        icon: Icons.settings_outlined,
                        label: '设置',
                        iconSize: navStyle?.iconSize,
                        fontSize: navStyle?.fontSize,
                        foreground: navStyle?.foreground == null
                            ? null
                            : Color(navStyle!.foreground!),
                        onTap: () => _tabs.animateTo(5),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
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
        BottomNavigationBarItem(
          icon: Icon(Icons.cottage_outlined, size: iconSize),
          label: '首页',
        ),
        BottomNavigationBarItem(
          icon: Icon(Icons.receipt_long_outlined, size: iconSize),
          label: '流水',
        ),
        BottomNavigationBarItem(
          icon: Icon(Icons.account_balance_wallet_outlined, size: iconSize),
          label: '账户',
        ),
        BottomNavigationBarItem(
          icon: Icon(Icons.bar_chart_outlined, size: iconSize),
          label: '报表',
        ),
        BottomNavigationBarItem(
          icon: Icon(Icons.insights_outlined, size: iconSize),
          label: '规划',
        ),
        BottomNavigationBarItem(
          icon: Icon(Icons.settings_outlined, size: iconSize),
          label: '设置',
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

/// 托盘里的页签：液态玻璃底上的单项。
/// 激活时主题色高亮 + 主题色下划线 + 显示文案；未激活只留灰色图标。
class _TrayTab extends StatelessWidget {
  const _TrayTab({
    super.key,
    required this.selected,
    required this.icon,
    required this.label,
    required this.onTap,
    this.iconSize,
    this.fontSize,
    this.foreground,
  });

  final bool selected;
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final double? iconSize;
  final double? fontSize;
  final Color? foreground;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final spacing = context.ledgerSpacing;
    final shapes = context.ledgerShapes;
    final scale = spacing.scale;
    // 激活色优先取当前页种子色；主题包显式给了前景色时跟随主题包。
    final activeColor = foreground ?? context.ledgerColorRoles.theme;
    final inactiveColor = foreground == null
        ? colors.onSurfaceVariant
        : foreground!.withValues(alpha: 0.5);
    final color = selected ? activeColor : inactiveColor;
    return Semantics(
      button: true,
      selected: selected,
      // 未激活不显示文案，但保留读屏可用。
      label: label,
      child: InkWell(
        onTap: onTap,
        borderRadius: shapes.circular(14),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Padding(
              padding: EdgeInsets.symmetric(vertical: 4 * scale),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 180),
                    switchInCurve: Curves.easeOut,
                    switchOutCurve: Curves.easeIn,
                    child: Icon(
                      icon,
                      // 未选中灰色、选中主题色，切换时图标淡入淡出。
                      key: ValueKey('tray-icon-${selected ? 'on' : 'off'}'),
                      size: iconSize ?? 22 * scale,
                      color: color,
                    ),
                  ),
                  // 文案只在激活页签渲染；收起时高度动画，不占布局。
                  AnimatedSize(
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOut,
                    child: selected
                        ? Padding(
                            padding: EdgeInsets.only(top: 2 * scale),
                            child: Text(
                              label,
                              maxLines: 1,
                              style: TextStyle(
                                fontSize: context.ledgerType(fontSize ?? 11),
                                fontWeight: FontWeight.w600,
                                color: color,
                              ),
                            ),
                          )
                        : const SizedBox(width: double.infinity),
                  ),
                ],
              ),
            ),
            // 主题色下划线：贴着玻璃底边的页签指示条。
            Positioned(
              left: 0,
              right: 0,
              bottom: 2 * scale,
              child: Center(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOut,
                  height: 3,
                  width: selected ? 24 * scale : 0,
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: shapes.circular(2),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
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
  const _AssetsCard({
    required this.view,
    required this.now,
    required this.basis,
    required this.obscured,
    this.showMonthTotals = true,
    required this.onToggleObscured,
    required this.onOpenReceivables,
    required this.onOpenPayables,
  }) : super(kind: ThemeComponentKind.assetsCard);

  final LedgerView view;
  final DateTime now;
  final StatsBasis basis;
  final bool obscured;

  /// 是否附带本月收支两列；总资产卡迁到账户页后不再带，
  /// 本月收支由首页的 [_MonthCard] 负责。
  final bool showMonthTotals;
  final VoidCallback onToggleObscured;
  final VoidCallback onOpenReceivables;
  final VoidCallback onOpenPayables;

  @override
  Widget buildContent(BuildContext context) {
    final theme = Theme.of(context);
    final monthTxns = view.txns.where(
      (txn) =>
          txn.isEffective &&
          txn.occurredAt.year == now.year &&
          txn.occurredAt.month == now.month,
    );
    final income = monthTxns.fold<int>(
      0,
      (sum, txn) => sum + txn.countedIncomeCentsUnder(basis),
    );
    final expense = monthTxns.fold<int>(
      0,
      (sum, txn) => sum + txn.countedExpenseCentsUnder(basis),
    );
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
      padding: const EdgeInsets.fromLTRB(24, 20, 16, 20),
      child: DefaultTextStyle.merge(
        style: TextStyle(color: foreground),
        child: IconTheme.merge(
          data: IconThemeData(color: foreground),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    '总资产',
                    style: theme.textTheme.labelLarge?.copyWith(color: muted),
                  ),
                  const Spacer(),
                  IconButton(
                    onPressed: onToggleObscured,
                    tooltip: obscured ? '显示金额' : '隐藏金额',
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      obscured
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                      size: 20,
                      color: muted,
                    ),
                  ),
                ],
              ),
              LedgerMoneyText(
                view.assetsCents,
                obscured: obscured,
                size: 38,
                color: foreground,
              ),
              if (view.receivablesCents > 0)
                _AssetsLink(
                  text: obscured
                      ? '待收 · 未计入总资产'
                      : '待收 ¥ ${Money(view.receivablesCents)}（未计入总资产）',
                  color: muted,
                  onTap: onOpenReceivables,
                ),
              if (view.liabilitiesCents + view.externalPayablesCents > 0)
                _AssetsLink(
                  text: obscured
                      ? '待还 · 不计入总资产'
                      : '待还 ¥ ${Money(view.liabilitiesCents + view.externalPayablesCents)}（不计入总资产）',
                  color: muted,
                  onTap: onOpenPayables,
                ),
              if (showMonthTotals) ...[
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 18),
                  child: Divider(color: foreground.withValues(alpha: 0.18)),
                ),
                Row(
                  children: [
                    Expanded(
                      child: _MonthAmount(
                        label: '本月收入',
                        cents: income,
                        obscured: obscured,
                        color: foreground,
                      ),
                    ),
                    Container(
                      width: 1,
                      height: 42,
                      color: foreground.withValues(alpha: 0.18),
                    ),
                    const SizedBox(width: 20),
                    Expanded(
                      child: _MonthAmount(
                        label: '本月支出',
                        cents: expense,
                        obscured: obscured,
                        color: foreground,
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 首页的本月收支卡：只回答「这个月收了多少、花了多少」，不含资产；
/// 总资产、待收、待还在账户页。
class _MonthCard extends StatelessWidget {
  const _MonthCard({
    required this.view,
    required this.now,
    required this.basis,
    required this.obscured,
    required this.onToggleObscured,
  });

  final LedgerView view;
  final DateTime now;
  final StatsBasis basis;
  final bool obscured;
  final VoidCallback onToggleObscured;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final monthTxns = view.txns.where(
      (txn) =>
          txn.isEffective &&
          txn.occurredAt.year == now.year &&
          txn.occurredAt.month == now.month,
    );
    final income = monthTxns.fold<int>(
      0,
      (sum, txn) => sum + txn.countedIncomeCentsUnder(basis),
    );
    final expense = monthTxns.fold<int>(
      0,
      (sum, txn) => sum + txn.countedExpenseCentsUnder(basis),
    );
    final balance = income - expense;
    final muted = colors.onSurfaceVariant;
    return Material(
      key: const ValueKey('home-month-card'),
      color: colors.surfaceContainerLow,
      borderRadius: context.ledgerShapes.tileRadius,
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text('本月收支', style: theme.textTheme.labelLarge),
                const SizedBox(width: 8),
                Text(
                  '${now.year} 年 ${now.month} 月',
                  style: theme.textTheme.labelSmall?.copyWith(color: muted),
                ),
                const Spacer(),
                IconButton(
                  onPressed: onToggleObscured,
                  tooltip: obscured ? '显示金额' : '隐藏金额',
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    obscured
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                    size: 20,
                    color: muted,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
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
          ],
        ),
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

class _AssetsLink extends StatelessWidget {
  const _AssetsLink({
    required this.text,
    required this.color,
    required this.onTap,
  });

  final String text;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: context.ledgerShapes.circular(8),
      child: Padding(
        padding: const EdgeInsets.only(top: 6, bottom: 2),
        child: Row(
          children: [
            Expanded(
              child: Text(
                text,
                style: theme.textTheme.bodySmall?.copyWith(color: color),
              ),
            ),
            Icon(Icons.chevron_right, size: 16, color: color),
          ],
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
