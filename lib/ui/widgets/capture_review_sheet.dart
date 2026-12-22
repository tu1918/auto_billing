import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart'
    show
        CupertinoDatePicker,
        CupertinoDatePickerMode,
        CupertinoTheme,
        CupertinoThemeData;
import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../application/session/ledger_session.dart';
import '../../application/usecases/delete_txn.dart';
import '../../application/usecases/edit_txn.dart';
import '../../application/usecases/plan_funding.dart';
import '../../domain/model/budget.dart';
import '../../domain/model/budget_view.dart';
import '../../domain/model/category.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/planning.dart';
import '../theme/ledger_theme.dart';
import '../theme/page_themes.dart';
import 'account_picker.dart';
import 'ledger_dropdown.dart';
import 'ledger_glass_button.dart';
import 'ledger_glass_card.dart';
import 'ledger_undo_snackbar.dart';
import 'linked_plan_dropdown.dart';
import 'recurring_params_dialog.dart';
import 'swipe_card_stack.dart';
import 'txn_edit_sheets.dart';
import 'txn_plan_link.dart';
import 'txn_planning_menu.dart';
import 'txn_write_off.dart';

/// 首页「N 笔待入账」提醒卡片和待入账复核卡片之间的 Hero 飞行标签。
const captureReviewHeroTag = 'capture-review-active-card';

/// 打开截图识别后的待入账卡组。所有确认动作走 [EditTxnUseCase]，并在同一次
/// 写入里完成复核标记，避免只补了账户却从列表消失。
Future<void> showCaptureReviewSheet(
  BuildContext context, {
  required LedgerSession session,
  required EditTxnUseCase editTxn,
  required bool accountTrackingEnabled,
  VoidCallback? onChanged,
  AdvanceActions? advanceActions,
  RecurringActions? recurringActions,
}) async {
  // 透明路由让来源页面继续留在背后；卡组浮在真实工作台上，而不是整页盖住。
  final pageTheme = ledgerPageThemeOf(context);

  final route = PageRouteBuilder<void>(
    opaque: false,
    transitionDuration: const Duration(milliseconds: 340),
    reverseTransitionDuration: const Duration(milliseconds: 280),
    pageBuilder: (_, animation, _) {
      final page = _CaptureReviewPage(
        session: session,
        editTxn: editTxn,
        accountTrackingEnabled: accountTrackingEnabled,
        entrance: animation,
        onChanged: onChanged,
        advanceActions: advanceActions,
        recurringActions: recurringActions,
      );
      return pageTheme == null ? page : Theme(data: pageTheme, child: page);
    },
    // 动画全部由页面内部按 route animation 驱动：卡片 Hero 放大、
    // 操作条展开。避免整页透明 / 缩放让液态玻璃按钮闪入。
    transitionsBuilder: (_, _, _, child) => child,
  );
  final navigator = Navigator.of(context, rootNavigator: true);
  final result = navigator.push<void>(route);
  await result;
  // push 的结果在 didPop 时就会完成；等路由真正销毁，确保退场玻璃已经
  // 卸载后，首页再恢复自己的顶栏和底栏。
  await route.completed;
}

final class _CaptureReviewPage extends StatefulWidget {
  const _CaptureReviewPage({
    required this.session,
    required this.editTxn,
    required this.accountTrackingEnabled,
    required this.entrance,
    this.onChanged,
    this.advanceActions,
    this.recurringActions,
  });

  final LedgerSession session;
  final EditTxnUseCase editTxn;
  final bool accountTrackingEnabled;

  /// 路由进入 / 退出的动画，用来同步遮罩、顶栏、操作条和卡片内容。
  final Animation<double> entrance;
  final VoidCallback? onChanged;
  final AdvanceActions? advanceActions;
  final RecurringActions? recurringActions;

  @override
  State<_CaptureReviewPage> createState() => _CaptureReviewPageState();
}

class _CaptureReviewPageState extends State<_CaptureReviewPage> {
  late final List<Txn> _items = List.of(widget.session.view.captureReviewTxns);
  final SwipeCardStackController _stackController = SwipeCardStackController();
  final Map<String, GlobalKey<_CaptureReviewCardState>> _cardKeys = {};
  bool _dismissing = false;

  GlobalKey<_CaptureReviewCardState> _cardKey(String txnId) =>
      _cardKeys.putIfAbsent(txnId, () => GlobalKey<_CaptureReviewCardState>());

  @override
  void dispose() {
    _stackController.dispose();
    super.dispose();
  }

  void _sessionChanged() {
    if (!mounted) return;
    if (widget.session.view.captureReviewTxns.isEmpty) {
      widget.onChanged?.call();
      _dismiss();
      return;
    }
    setState(() {
      _items
        ..clear()
        ..addAll(widget.session.view.captureReviewTxns);
      _cardKeys.removeWhere(
        (txnId, _) => !_items.any((txn) => txn.id == txnId),
      );
    });
    widget.onChanged?.call();
  }

  void _remove(String txnId) {
    if (!mounted) return;
    final willDismiss = _items.length == 1;
    setState(() {
      _items.removeWhere((txn) => txn.id == txnId);
      _cardKeys.remove(txnId);
    });
    widget.onChanged?.call();
    if (willDismiss) _dismiss();
  }

  void _dismiss() {
    if (!mounted || _dismissing) return;
    _dismissing = true;
    final navigator = Navigator.of(context);
    if (!navigator.canPop()) {
      _dismissing = false;
      return;
    }
    navigator.maybePop();
  }

  /// 卡堆动作：左 = 删除这笔待入账，右 = 按识别方向确认入账。
  /// 返回 false 时卡片弹簧回弹，不移除。
  Future<bool> _runStackAction(StackSwipeAction action) async {
    if (_items.isEmpty) return false;
    final txn = _items.first;
    switch (action) {
      case StackSwipeAction.left:
        try {
          await DeleteTxnUseCase(session: widget.session)(txn.id);
          return true;
        } catch (error) {
          if (mounted) _message('删除失败：$error');
          return false;
        }
      case StackSwipeAction.right:
        final state = _cardKey(txn.id).currentState;
        if (state == null) return false;
        return state.confirm(notify: false);
    }
  }

  /// 飞出动画结束后才把卡片移出牌堆，避免列表变化和动画抢同一帧。
  void _stackActionDone(StackSwipeAction action) {
    if (_items.isEmpty) return;
    final txn = _items.first;
    _remove(txn.id);
    if (action == StackSwipeAction.left) _offerUndoDelete(txn);
  }

  void _offerUndoDelete(Txn txn) {
    final messenger = ScaffoldMessenger.of(context);
    final session = widget.session;
    final onChanged = widget.onChanged;
    showLedgerUndoSnackBar(
      context,
      message: '已删除待入账',
      onUndo: () async {
        try {
          await DeleteTxnUseCase(session: session).restore(txn.id);
          if (mounted) {
            _sessionChanged();
          } else {
            onChanged?.call();
          }
        } catch (error) {
          messenger
            ..hideCurrentSnackBar()
            ..showSnackBar(SnackBar(content: Text('撤销失败：$error')));
        }
      },
    );
  }

  void _message(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final entrance = widget.entrance;
    final chrome = entrance.drive(
      CurveTween(curve: const Interval(0.34, 1, curve: Curves.easeOutCubic)),
    );
    final actionReveal = entrance.drive(
      Tween<double>(begin: 0, end: 1).chain(
        CurveTween(curve: const Interval(0.34, 1, curve: Curves.easeOutCubic)),
      ),
    );
    // 托盘贴近屏幕底边，而操作条在安全区内。变形起点先与托盘中心重合，
    // 展开时再随液滴向安全区上移，避免两个阶段之间出现位置跳变。
    final dockLift = math.max(
      0.0,
      MediaQuery.paddingOf(context).bottom * 0.75 -
          4 * context.ledgerSpacing.scale,
    );

    // Scaffold 只提供键盘尺寸和命中的小控件；背景保持透明，来源页面
    // 原亮度透出来。空白点击层不绘画，也不使用模糊或压暗色。
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          // 卡片外的空白处点击或上滑直接退出；卡片仍优先处理自己的手势。
          Positioned.fill(
            child: GestureDetector(
              key: const ValueKey('capture-review-dismiss-area'),
              behavior: HitTestBehavior.translucent,
              onTap: _dismiss,
              onVerticalDragEnd: (details) {
                if ((details.primaryVelocity ?? 0) < -220) _dismiss();
              },
            ),
          ),
          SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final cardWidth = math.min(
                        360.0,
                        math.max(288.0, constraints.maxWidth * 0.86),
                      );
                      // 表单已由回车提交，不再为底部按钮预留高度；有账户
                      // 选择时多一行，两处都保持内容上下各约 16 的留白。
                      final hasPlanRow = _items.any(
                        (txn) =>
                            txn.flow == FlowKind.income ||
                            txn.flow == FlowKind.expense,
                      );
                      final preferredCardHeight =
                          (widget.accountTrackingEnabled ? 524.0 : 422.0) +
                          (hasPlanRow ? 79.0 : 0.0) +
                          (_items.any((txn) => txn.needsAmountChoice)
                              ? 72.0
                              : 0.0);
                      final cardHeight = math.min(
                        preferredCardHeight,
                        constraints.maxHeight,
                      );
                      return Column(
                        children: [
                          Expanded(
                            child: Align(
                              alignment: const Alignment(0, 0.2),
                              child: SizedBox(
                                width: cardWidth,
                                height: cardHeight,
                                child: SwipeCardStack(
                                  key: const ValueKey('capture-review-stack'),
                                  controller: _stackController,
                                  itemCount: _items.length,
                                  cardBuilder: (context, index) {
                                    final txn = _items[index];
                                    return _CaptureReviewCard(
                                      key: _cardKey(txn.id),
                                      sheet: widget,
                                      txn: txn,
                                      hero: index == 0,
                                      entrance: entrance,
                                      onCompleted: () => _remove(txn.id),
                                      onSessionChanged: _sessionChanged,
                                      onDismiss: _dismiss,
                                    );
                                  },
                                  onAction: (_, action) =>
                                      _runStackAction(action),
                                  onActionDone: (_, action) =>
                                      _stackActionDone(action),
                                ),
                              ),
                            ),
                          ),
                          AnimatedBuilder(
                            animation: actionReveal,
                            builder: (context, child) => Transform.translate(
                              offset: Offset(
                                0,
                                dockLift * (1 - actionReveal.value),
                              ),
                              child: Transform.scale(
                                scale: 0.015 + 0.985 * actionReveal.value,
                                child: child,
                              ),
                            ),
                            child: FadeTransition(
                              opacity: chrome,
                              child: _StackActionBar(
                                count: _items.length,
                                controller: _stackController,
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 卡组底部的常驻操作条：左删除、右入账、中间剩余数量。
/// 按钮与滑动手势走同一条 [SwipeCardStackController] 动画管线。
final class _StackActionBar extends StatelessWidget {
  const _StackActionBar({required this.count, required this.controller});

  final int count;
  final SwipeCardStackController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final shapes = context.ledgerShapes;
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final busy = controller.busy;
        final enabled = !busy && count > 0;
        return Padding(
          key: const ValueKey('capture-review-actions'),
          padding: const EdgeInsets.fromLTRB(0, 6, 0, 10),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              LedgerGlassButton(
                onPressed: enabled
                    ? () => unawaited(controller.trigger(StackSwipeAction.left))
                    : null,
                tooltip: '删除',
                semanticLabel: '删除这笔待入账',
                width: 58,
                height: 58,
                tintColor: colors.error,
                child: Icon(Icons.close_rounded, size: 22, color: colors.error),
              ),
              const SizedBox(width: 22),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: colors.surfaceContainerHigh.withValues(alpha: 0.55),
                  borderRadius: shapes.chipRadius,
                  border: Border.all(
                    color: colors.outlineVariant.withValues(alpha: 0.4),
                  ),
                ),
                child: Text(
                  '剩余 $count 笔',
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(width: 22),
              LedgerGlassButton(
                onPressed: enabled
                    ? () =>
                          unawaited(controller.trigger(StackSwipeAction.right))
                    : null,
                tooltip: '入账',
                semanticLabel: '确认入账',
                width: 58,
                height: 58,
                tintColor: colors.primary,
                child: Icon(
                  Icons.check_rounded,
                  size: 22,
                  color: colors.primary,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

final class _CaptureReviewCard extends StatefulWidget {
  const _CaptureReviewCard({
    super.key,
    required this.sheet,
    required this.txn,
    required this.entrance,
    this.hero = false,
    this.onCompleted,
    this.onSessionChanged,
    this.onDismiss,
  });

  final _CaptureReviewPage sheet;
  final Txn txn;
  final Animation<double> entrance;

  /// 顶卡才挂 Hero 标签：打开时从首页待入账提醒卡片放大过来。
  final bool hero;
  final VoidCallback? onCompleted;
  final VoidCallback? onSessionChanged;
  final VoidCallback? onDismiss;

  @override
  State<_CaptureReviewCard> createState() => _CaptureReviewCardState();
}

class _CaptureReviewCardState extends State<_CaptureReviewCard> {
  static const _unselectedBudget = '__unselected-budget__';

  late final TextEditingController _counterparty = TextEditingController(
    text: widget.txn.counterparty,
  );

  /// 页面模板（如「支付宝支付页面」「手动截图页面」）不是用途说明，
  /// 编辑时直接清空；有语义的说明保留，避免用户反复删除。
  late final TextEditingController _description = TextEditingController(
    text: _meaningfulDescription(widget.txn.description),
  );

  late int _amountCents = widget.txn.amountCents;
  late DateTime _occurredAt = widget.txn.occurredAt;
  late String _accountId = widget.txn.accountId ?? '';
  late FlowKind _flow = widget.txn.flow;
  late String? _categoryId = widget.txn.categoryId;
  TxnPlanCandidate? _planCandidate;
  bool _saving = false;

  @override
  void dispose() {
    _counterparty.dispose();
    _description.dispose();
    super.dispose();
  }

  _CaptureReviewPage get _sheet => widget.sheet;

  Txn get _currentTxn =>
      _sheet.session.view.txnsOf()
          .where((txn) => txn.id == widget.txn.id)
          .firstOrNull ??
      widget.txn;

  /// 把卡片当前编辑值写回流水；[completeReview] 为 true 时同时结束复核。
  Future<void> _submitCardEdits({
    required String txnId,
    required String accountId,
    required FlowKind targetFlow,
    required bool completeReview,
  }) async {
    final sheet = _sheet;
    final txn = _currentTxn;
    // 滑动是显式改方向。如果选中的类目与新方向冲突，就退回未分类，
    // 避免一次手势被类目锁否决。
    final targetCategory = _categoryKindFor(targetFlow) == null
        ? null
        : _categoryId;
    final categoryKind = _categoryKindFor(targetFlow);
    final selectedCategoryKind = targetCategory == null
        ? null
        : sheet.session.view.categories.byId(targetCategory)?.kind;
    final useCategory = selectedCategoryKind == null
        ? null
        : selectedCategoryKind == categoryKind
        ? targetCategory
        : null;
    await sheet.editTxn(
      txnId: txnId,
      flow: targetFlow == txn.flow ? null : targetFlow,
      amountCents: _amountCents == txn.amountCents ? null : _amountCents,
      occurredAt: _occurredAt == txn.occurredAt ? null : _occurredAt,
      accountId: sheet.accountTrackingEnabled ? accountId : null,
      counterparty: _counterparty.text.trim(),
      description: _description.text.trim(),
      categoryId: useCategory,
      clearCategory: useCategory == null,
      completeReview: completeReview,
    );
  }

  /// [notify] 为 false 时由 Dismissible 在滑动动画结束后统一移除，
  /// 避免 confirm 和 dismiss 同时改列表。
  Future<bool> confirm({bool notify = true, FlowKind? flowOverride}) async {
    if (_saving) return false;
    final txn = widget.txn;
    final sheet = _sheet;
    final accountId = _accountId;
    if (txn.needsAmountChoice && _amountCents <= 0) {
      _message('请选择实际支付金额');
      return false;
    }
    if (sheet.accountTrackingEnabled && accountId.isEmpty) {
      _message('请选择入账账户');
      return false;
    }

    final targetFlow = flowOverride ?? _flow;
    setState(() => _saving = true);
    try {
      await _submitCardEdits(
        txnId: txn.id,
        accountId: accountId,
        targetFlow: targetFlow,
        completeReview: true,
      );
      final plan = _planCandidate;
      if (plan != null) {
        try {
          await PlanFundingUseCase(session: sheet.session).setExistingTxnPlan(
            txnId: txn.id,
            nodeId: plan.nodeId,
            amountCents: _amountCents,
          );
        } catch (error) {
          if (mounted) _message('已入账，但关联计划失败：$error');
        }
      }
      if (notify) widget.onCompleted?.call();
      return true;
    } catch (error) {
      if (mounted) _message('确认入账失败：$error');
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  List<TxnPlanCandidate> get _planOptions => planCandidatesForEntry(
    _sheet.session,
    flow: _flow,
    occurredAt: _occurredAt,
  );

  String get _planValue => _planCandidate?.title ?? '选一个收支计划';

  Future<void> _pickPlan() async {
    if (_saving) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final session = _sheet.session;
    final flow = _flow;
    final candidates = _planOptions;
    if (candidates.isEmpty) {
      _message('还没有可选的收支计划');
      return;
    }
    final paging = entryPlanPagingFor(session);
    final choice = await showLinkedPlanPicker(
      context,
      candidates: candidates,
      selectedNodeId: _planCandidate?.nodeId,
      showClear: _planCandidate != null,
      now: session.now,
      nextPlanMonth: (afterMonth) => paging.nextMonth(flow, afterMonth),
      loadPlanMonth: (month) => paging.loadMonth(flow, _occurredAt, month),
    );
    if (choice == null || !mounted) return;
    setState(() => _planCandidate = choice.candidate);
  }

  /// 核销前先把卡片上的金额 / 方向 / 账户落库（不结束复核），核销用最终值。
  Future<bool> _persistDraft() async {
    try {
      await _submitCardEdits(
        txnId: widget.txn.id,
        accountId: _accountId,
        targetFlow: _flow,
        completeReview: false,
      );
      return true;
    } catch (error) {
      if (mounted) _message('保存修改失败：$error');
      return false;
    }
  }

  /// 右上角「更多操作 → 核销」：收入核销待收，支出核销待还。
  Future<void> _writeOff() async {
    if (_saving) return;
    final income = _flow == FlowKind.income;
    final expense = _flow == FlowKind.expense;
    if (!income && !expense) return;
    if (widget.txn.needsAmountChoice && _amountCents <= 0) {
      _message('请选择实际支付金额');
      return;
    }
    if (_sheet.accountTrackingEnabled && _accountId.isEmpty) {
      _message('请选择入账账户');
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _saving = true);
    try {
      if (!await _persistDraft()) return;
      if (!mounted) return;
      final ok = await runCaptureTxnWriteOff(
        context,
        session: _sheet.session,
        txnId: widget.txn.id,
        income: income,
        amountCents: _amountCents,
      );
      if (!ok || !mounted) return;
      await _sheet.editTxn(txnId: widget.txn.id, completeReview: true);
      if (!mounted) return;
      widget.onCompleted?.call();
    } catch (error) {
      if (mounted) _message('核销失败：$error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _confirmFromKeyboard() async {
    if (_saving) return;
    FocusManager.instance.primaryFocus?.unfocus();
    await confirm();
  }

  CategoryKind? get _categoryKind => switch (_flow) {
    FlowKind.expense => CategoryKind.expense,
    FlowKind.income || FlowKind.yieldIncome => CategoryKind.income,
    _ => null,
  };

  CategoryKind? _categoryKindFor(FlowKind flow) => switch (flow) {
    FlowKind.expense => CategoryKind.expense,
    FlowKind.income || FlowKind.yieldIncome => CategoryKind.income,
    _ => null,
  };

  PlanDirection get _budgetDirection => switch (_flow) {
    FlowKind.income || FlowKind.yieldIncome => PlanDirection.inflow,
    FlowKind.expense => PlanDirection.outflow,
    _ =>
      widget.txn.direction == Direction.inflow
          ? PlanDirection.inflow
          : PlanDirection.outflow,
  };

  /// 预算和流水之间当前用类目归属建立关系。这里只列与方向一致的类目预算；
  /// 选择预算就是把这笔流水归到该预算的类目范围。
  List<BudgetEnvelope> get _budgetOptions {
    final tree = _sheet.session.view.categories;
    final options = <BudgetEnvelope>[];
    final seen = <String>{};
    for (final envelope in _sheet.session.budgetNow.envelopes) {
      final categoryId = envelope.categoryId;
      if (envelope.direction != _budgetDirection) continue;
      if (envelope.scope != BudgetScope.category ||
          categoryId == null ||
          !seen.add(categoryId)) {
        continue;
      }
      final node = tree.byId(categoryId);
      if (node == null || node.kind != _categoryKind) continue;
      options.add(envelope);
    }
    return options;
  }

  String? get _matchedBudgetCategoryId {
    final tree = _sheet.session.view.categories;
    for (final envelope in _budgetOptions) {
      final budgetId = envelope.categoryId;
      if (budgetId == null) continue;
      var current = tree.byId(_categoryId);
      final seen = <String>{};
      while (current != null && seen.add(current.id)) {
        if (current.id == budgetId) return budgetId;
        current = tree.byId(current.parentId);
      }
    }
    return null;
  }

  Future<void> _pickClassification() async {
    if (_saving) return;
    final choice = await showTxnClassificationChoice(
      context,
      tree: _sheet.session.view.categories,
      initialFlow: editableFlowOf(_flow),
      initialCategoryId: _categoryId,
      showVariants: false,
    );
    if (choice == null || !mounted) return;
    final txn = widget.txn;
    final flow = choice.flow;
    final categoryId = choice.categoryId;
    final flowChanged = _flow != flow;
    final categoryChanged = _categoryId != categoryId;
    if (!flowChanged && !categoryChanged) return;

    setState(() => _saving = true);
    try {
      await _sheet.editTxn(
        txnId: txn.id,
        flow: flowChanged ? flow : null,
        categoryId: categoryId,
        clearCategory: categoryId == null,
        completeReview: false,
      );
      if (!mounted) return;
      setState(() {
        _flow = flow;
        _categoryId = categoryId;
        if (flow != FlowKind.income && flow != FlowKind.expense) {
          _planCandidate = null;
        }
      });
      widget.onSessionChanged?.call();
    } catch (error) {
      if (mounted) _message('修改分类失败：$error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _selectBudget(String? value) {
    if (value == null || value == _unselectedBudget) return;
    final tree = _sheet.session.view.categories;
    final node = tree.byId(value);
    if (node == null || node.kind != _categoryKind) return;
    setState(() => _categoryId = value);
  }

  Future<void> _editAmount() async {
    final value = await showTxnTextFieldSheet(
      context,
      title: '修改金额',
      label: '金额（元）',
      initial: _amountCents > 0 ? Money(_amountCents).toString() : '',
      hint: '例如 12.50',
      prefixText: '¥ ',
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
    );
    if (value == null || !mounted) return;
    final amount = Money.tryParse(value);
    if (amount == null || amount.cents <= 0) {
      _message('金额需要大于 0');
      return;
    }
    setState(() => _amountCents = amount.cents);
  }

  Future<DateTime?> _showDateTimeWheel({
    required String title,
    required CupertinoDatePickerMode mode,
  }) {
    var picked = _occurredAt;
    return showLedgerModalBottomSheet<DateTime>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        return SafeArea(
          child: SizedBox(
            height: 300,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
                  child: Row(
                    children: [
                      TextButton(
                        onPressed: () => Navigator.of(sheetContext).pop(),
                        child: const Text('取消'),
                      ),
                      const Spacer(),
                      Text(title, style: theme.textTheme.titleSmall),
                      const Spacer(),
                      TextButton(
                        onPressed: () => Navigator.of(sheetContext).pop(picked),
                        child: const Text('确定'),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: CupertinoTheme(
                    data: CupertinoThemeData(brightness: theme.brightness),
                    child: CupertinoDatePicker(
                      key: ValueKey(
                        mode == CupertinoDatePickerMode.date
                            ? 'capture-review-date-picker'
                            : 'capture-review-time-picker',
                      ),
                      mode: mode,
                      use24hFormat: true,
                      initialDateTime: _occurredAt,
                      minimumDate: DateTime(2000),
                      maximumDate: DateTime(2100),
                      onDateTimeChanged: (value) => picked = value,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _pickDate() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final current = _occurredAt;
    final picked = await _showDateTimeWheel(
      title: '选择流水日期',
      mode: CupertinoDatePickerMode.date,
    );
    if (picked == null || !mounted) return;
    setState(() {
      _occurredAt = DateTime(
        picked.year,
        picked.month,
        picked.day,
        current.hour,
        current.minute,
      );
    });
  }

  Future<void> _pickTime() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final current = _occurredAt;
    final picked = await _showDateTimeWheel(
      title: '选择流水时间',
      mode: CupertinoDatePickerMode.time,
    );
    if (picked == null || !mounted) return;
    setState(() {
      _occurredAt = DateTime(
        current.year,
        current.month,
        current.day,
        picked.hour,
        picked.minute,
      );
    });
  }

  Future<void> _markAdvance({required bool payable}) async {
    final txn = _currentTxn;
    final sheet = _sheet;
    final actions = sheet.advanceActions;
    if (actions == null ||
        txn.advanceId != null ||
        (_flow != FlowKind.expense && _flow != FlowKind.income)) {
      return;
    }
    final ok = await markTxnAdvance(
      context,
      txn: txn,
      view: sheet.session.view,
      payable: payable,
      advanceActions: actions,
      onChanged: null,
      accountTrackingEnabled: sheet.accountTrackingEnabled,
    );
    if (ok && mounted) widget.onSessionChanged?.call();
  }

  Future<void> _openRecurring({
    required RecurringPlanMode preferredMode,
  }) async {
    final txn = _currentTxn;
    final sheet = _sheet;
    final actions = sheet.recurringActions;
    if (actions == null) return;
    final rule = actions.ruleOf?.call(txn);
    final existingVersion = rule?.versionAt(txn.occurredAt);
    await editTxnRecurring(
      context,
      txn: txn,
      transferGroup: null,
      recurringActions: actions,
      existingRuleId: rule?.id,
      existingVersion: existingVersion,
      onChanged: null,
      allowInstallment: true,
      preferredMode: preferredMode,
    );
    if (mounted) widget.onSessionChanged?.call();
  }

  void _message(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  static String _meaningfulDescription(String description) {
    final value = description.trim();
    if (value.isEmpty) return value;
    if (value == '支付页面' ||
        value == '手动截图' ||
        value == '截图识别流水' ||
        (value.endsWith('页面') &&
            (value.contains('支付') || value.contains('截图')))) {
      return '';
    }
    return value;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final txn = widget.txn;
    final sheet = _sheet;
    final categoryKind = _categoryKind;
    final date = _occurredAt;
    final planningTxn = _currentTxn;
    final categoryPath = sheet.session.view.categories.pathOf(_categoryId);
    final accountId = _accountId;
    final accountOptions = [
      for (final account in sheet.session.view.accounts)
        if (!account.deleted) LedgerAccountOption.account(account),
    ];
    final canMarkAdvance =
        sheet.advanceActions != null &&
        planningTxn.advanceId == null &&
        (_flow == FlowKind.expense || _flow == FlowKind.income);
    final canRecurring =
        sheet.recurringActions != null &&
        (txnIsExternalAdvance(planningTxn) || planKindOfTxnFlow(_flow) != null);
    final canInstallment =
        canRecurring &&
        (txnIsExternalAdvance(planningTxn) ||
            (planKindOfTxnFlow(_flow) != null &&
                planKindOfTxnFlow(_flow) != PlanKind.transfer));
    final recurringRule = sheet.recurringActions?.ruleOf?.call(planningTxn);
    final recurringVersion = recurringRule?.versionAt(planningTxn.occurredAt);
    final canWriteOff =
        sheet.advanceActions != null &&
        planningTxn.advanceId == null &&
        (_flow == FlowKind.income || _flow == FlowKind.expense);
    final showMoreMenu =
        canMarkAdvance || canWriteOff || canInstallment || canRecurring;
    final classificationValue = categoryKind == null
        ? '不计入'
        : categoryPath ?? '未分类';
    final flowLabel = switch (_flow) {
      FlowKind.expense => '支出',
      FlowKind.income || FlowKind.yieldIncome => '收入',
      FlowKind.excluded => '不计入',
      FlowKind.transfer => '资金转移',
      _ => '支出',
    };
    final amountCandidates = [...txn.amountCandidatesCents]..sort();

    final content = LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: math.max(0, constraints.maxHeight - 32),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              GestureDetector(
                onVerticalDragEnd: widget.onDismiss == null
                    ? null
                    : (details) {
                        if ((details.primaryVelocity ?? 0) < -80) {
                          widget.onDismiss!();
                        }
                      },
                behavior: HitTestBehavior.deferToChild,
                child: Stack(
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: showMoreMenu ? 44 : 0,
                          ),
                          child: Center(
                            child: txn.needsAmountChoice
                                ? Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        _amountCents > 0
                                            ? '已选 ${txn.direction == Direction.inflow ? '+' : '-'}'
                                                  '¥ ${Money(_amountCents)}'
                                            : '识别到多个金额',
                                        style: theme.textTheme.titleMedium
                                            ?.copyWith(
                                              fontWeight: FontWeight.w700,
                                            ),
                                      ),
                                      const SizedBox(height: 6),
                                      Wrap(
                                        alignment: WrapAlignment.center,
                                        spacing: 8,
                                        runSpacing: 6,
                                        children: [
                                          for (final cents in amountCandidates)
                                            ChoiceChip(
                                              key: ValueKey(
                                                'capture-review-amount-option-'
                                                '${txn.id}-$cents',
                                              ),
                                              label: Text(
                                                '¥ ${Money(cents)}',
                                                style: const TextStyle(
                                                  fontFeatures: [
                                                    FontFeature.tabularFigures(),
                                                  ],
                                                ),
                                              ),
                                              selected: _amountCents == cents,
                                              onSelected: _saving
                                                  ? null
                                                  : (selected) {
                                                      if (selected) {
                                                        ScaffoldMessenger.of(
                                                          context,
                                                        ).hideCurrentSnackBar();
                                                        setState(
                                                          () => _amountCents =
                                                              cents,
                                                        );
                                                      }
                                                    },
                                            ),
                                        ],
                                      ),
                                      TextButton(
                                        key: ValueKey(
                                          'capture-review-other-amount-'
                                          '${txn.id}',
                                        ),
                                        onPressed: _saving ? null : _editAmount,
                                        child: const Text('其他金额'),
                                      ),
                                    ],
                                  )
                                : FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: InkWell(
                                      key: ValueKey(
                                        'capture-review-amount-${txn.id}',
                                      ),
                                      onTap: _saving ? null : _editAmount,
                                      borderRadius:
                                          context.ledgerShapes.chipRadius,
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 2,
                                          horizontal: 6,
                                        ),
                                        child: Text(
                                          '${txn.direction == Direction.inflow ? '+' : '-'}'
                                          '¥ ${Money(_amountCents)}',
                                          key: ValueKey(
                                            'capture-review-amount-text-${txn.id}',
                                          ),
                                          style: theme.textTheme.headlineSmall
                                              ?.copyWith(
                                                fontSize: context.ledgerType(
                                                  32,
                                                ),
                                                height: 1.05,
                                                fontWeight: FontWeight.w800,
                                                letterSpacing: -0.6,
                                                fontFeatures: const [
                                                  FontFeature.tabularFigures(),
                                                ],
                                              ),
                                        ),
                                      ),
                                    ),
                                  ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            ActionChip(
                              key: ValueKey('capture-review-date-${txn.id}'),
                              avatar: const Icon(
                                Icons.calendar_today,
                                size: 15,
                              ),
                              label: Text('${date.month}月${date.day}日'),
                              onPressed: _saving ? null : _pickDate,
                              visualDensity: VisualDensity.compact,
                            ),
                            const SizedBox(width: 8),
                            ActionChip(
                              key: ValueKey('capture-review-time-${txn.id}'),
                              avatar: const Icon(Icons.schedule, size: 15),
                              label: Text(
                                '${date.hour.toString().padLeft(2, '0')}:'
                                '${date.minute.toString().padLeft(2, '0')}',
                              ),
                              onPressed: _saving ? null : _pickTime,
                              visualDensity: VisualDensity.compact,
                            ),
                          ],
                        ),
                      ],
                    ),
                    if (showMoreMenu)
                      Positioned(
                        top: 0,
                        right: 0,
                        child: TxnPlanningMenu(
                          menuKey: const ValueKey(
                            'capture-review-actions-menu',
                          ),
                          receivableKey: const ValueKey(
                            'capture-review-receivable',
                          ),
                          payableKey: const ValueKey('capture-review-payable'),
                          writeOffKey: const ValueKey('capture-review-write-off'),
                          installmentKey: const ValueKey(
                            'capture-review-installment',
                          ),
                          recurringKey: const ValueKey(
                            'capture-review-recurring',
                          ),
                          canReceivable:
                              canMarkAdvance && _flow == FlowKind.expense,
                          canPayable:
                              canMarkAdvance && _flow == FlowKind.income,
                          canWriteOff: canWriteOff,
                          writeOffSubtitle: _flow == FlowKind.income
                              ? '待收 · 选对象'
                              : '待还 · 选对象',
                          canInstallment: canInstallment,
                          canRecurring: canRecurring,
                          recurringStatus: recurringVersion == null
                              ? null
                              : recurringRuleLabel(recurringVersion),
                          enabled: !_saving,
                          onSelected: (action) {
                            switch (action) {
                              case TxnPlanningAction.receivable:
                                unawaited(_markAdvance(payable: false));
                                break;
                              case TxnPlanningAction.payable:
                                unawaited(_markAdvance(payable: true));
                                break;
                              case TxnPlanningAction.writeOff:
                                unawaited(_writeOff());
                                break;
                              case TxnPlanningAction.installment:
                                unawaited(
                                  _openRecurring(
                                    preferredMode:
                                        RecurringPlanMode.installment,
                                  ),
                                );
                                break;
                              case TxnPlanningAction.recurring:
                                unawaited(
                                  _openRecurring(
                                    preferredMode: RecurringPlanMode.period,
                                  ),
                                );
                                break;
                              case TxnPlanningAction.transfer:
                                break;
                            }
                          },
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              OutlinedButton(
                key: ValueKey('capture-review-category-${txn.id}'),
                onPressed: _saving ? null : _pickClassification,
                style: OutlinedButton.styleFrom(
                  alignment: Alignment.centerLeft,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      categoryKind == null
                          ? Icons.block_outlined
                          : Icons.category_outlined,
                      size: 20,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(
                                '类目',
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                              const Spacer(),
                              Text(
                                flowLabel,
                                key: ValueKey('capture-review-flow-${txn.id}'),
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: colors.primary,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            classificationValue,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    const Icon(Icons.chevron_right),
                  ],
                ),
              ),
              if (categoryKind != null) ...[
                const SizedBox(height: 12),
                LedgerSelect<String?>(
                  key: ValueKey('capture-review-budget-${txn.id}'),
                  initialValue: _matchedBudgetCategoryId ?? _unselectedBudget,
                  items: [
                    for (final envelope in _budgetOptions)
                      if (envelope.categoryId != null)
                        LedgerSelectItem(
                          value: envelope.categoryId!,
                          label:
                              sheet.session.view.categories.pathOf(
                                envelope.categoryId,
                              ) ??
                              '预算类目',
                        ),
                    const LedgerSelectItem(
                      value: _unselectedBudget,
                      label: '计入总预算',
                    ),
                  ],
                  onChanged: _selectBudget,
                  decoration: const InputDecoration(
                    labelText: '预算',
                    prefixIcon: Icon(Icons.savings_outlined),
                  ),
                ),
              ],
              if (_flow == FlowKind.income || _flow == FlowKind.expense) ...[
                const SizedBox(height: 12),
                OutlinedButton(
                  key: ValueKey('capture-review-plan-${txn.id}'),
                  onPressed: _saving ? null : _pickPlan,
                  style: OutlinedButton.styleFrom(
                    alignment: Alignment.centerLeft,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 14,
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.account_tree_outlined, size: 20),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  '计划',
                                  style: theme.textTheme.labelMedium
                                      ?.copyWith(
                                        color: colors.onSurfaceVariant,
                                      ),
                                ),
                                const Spacer(),
                                Text(
                                  _planCandidate == null ? '不关联' : '已关联',
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    color: colors.primary,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              _planValue,
                              key: ValueKey(
                                'capture-review-plan-value-${txn.id}',
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      const Icon(Icons.chevron_right),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 12),
              TextField(
                key: ValueKey('capture-review-counterparty-${txn.id}'),
                controller: _counterparty,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: '对方',
                  hintText: '商户、收款人或转账对象',
                  prefixIcon: Icon(Icons.person_outline),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: ValueKey('capture-review-description-${txn.id}'),
                controller: _description,
                minLines: 1,
                maxLines: 2,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => unawaited(_confirmFromKeyboard()),
                decoration: const InputDecoration(
                  labelText: '说明',
                  hintText: '可选，写清楚用途',
                  prefixIcon: Icon(Icons.notes_outlined),
                ),
              ),
              if (sheet.accountTrackingEnabled) ...[
                const SizedBox(height: 12),
                LedgerAccountPicker(
                  controlKey: ValueKey('capture-review-account-${txn.id}'),
                  fieldLabel: '入账账户',
                  options: accountOptions,
                  value: accountId,
                  unselectedLabel: '请选择入账账户',
                  unselectedSubtitle: accountOptions.isEmpty
                      ? '还没有可用账户'
                      : '点击选择资金原来所在的账户',
                  onChanged: (value) => setState(() => _accountId = value),
                ),
              ],
            ],
          ),
        ),
      ),
    );

    final shapes = context.ledgerShapes;
    // 顶卡从首页提醒卡片放大：Hero 只负责卡片外壳，内部表单在放大接近
    // 完成时淡入，避免小尺寸飞行时整张表单被挤压溢出。
    final shellFade = widget.hero
        ? widget.entrance.drive(
            CurveTween(curve: const Interval(0, 0.3, curve: Curves.easeOut)),
          )
        : widget.entrance.drive(
            CurveTween(curve: const Interval(0.28, 0.8, curve: Curves.easeOut)),
          );
    final contentReveal = widget.entrance.drive(
      Tween<double>(begin: 0, end: 1).chain(
        CurveTween(curve: const Interval(0.54, 1, curve: Curves.easeOutCubic)),
      ),
    );
    Widget shell = LedgerGlassCard(child: const SizedBox.expand());
    if (widget.hero) {
      shell = Hero(
        tag: captureReviewHeroTag,
        curve: Curves.easeOutCubic,
        flightShuttleBuilder: _captureReviewFlightShuttle,
        child: shell,
      );
    }
    return DecoratedBox(
      key: ValueKey('capture-review-card-${txn.id}'),
      decoration: ShapeDecoration(
        shape: RoundedSuperellipseBorder(
          borderRadius: shapes.exact(shapes.card),
        ),
        shadows: [
          BoxShadow(
            color: colors.shadow.withValues(alpha: 0.22),
            blurRadius: 48,
            spreadRadius: -2,
            offset: const Offset(0, 18),
          ),
          BoxShadow(
            color: colors.shadow.withValues(alpha: 0.08),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: FadeTransition(opacity: shellFade, child: shell),
          ),
          Positioned.fill(
            child: AnimatedBuilder(
              animation: contentReveal,
              child: Material(
                type: MaterialType.transparency,
                clipBehavior: Clip.antiAlias,
                shape: RoundedSuperellipseBorder(
                  borderRadius: shapes.exact(shapes.card),
                ),
                child: content,
              ),
              builder: (context, child) {
                final reveal = contentReveal.value;
                return Transform.translate(
                  offset: Offset(0, 10 * (1 - reveal)),
                  child: Transform.scale(
                    scale: 0.985 + 0.015 * reveal,
                    child: FadeTransition(
                      key: ValueKey('capture-review-content-${txn.id}'),
                      opacity: contentReveal,
                      child: child,
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// 首页提醒卡片 ↔ 待入账复核卡片的飞行外壳：只做圆角、底色和阴影的
/// 连续过渡，内容由两边的卡片自己呈现。
Widget _captureReviewFlightShuttle(
  BuildContext context,
  Animation<double> animation,
  HeroFlightDirection flightDirection,
  BuildContext fromHeroContext,
  BuildContext toHeroContext,
) {
  final reminderContext = flightDirection == HeroFlightDirection.push
      ? fromHeroContext
      : toHeroContext;
  final reviewContext = flightDirection == HeroFlightDirection.push
      ? toHeroContext
      : fromHeroContext;
  final reminderColors = Theme.of(reminderContext).colorScheme;
  final reviewColors = Theme.of(reviewContext).colorScheme;
  final reviewShapes = reviewContext.ledgerShapes;
  final startColor = reminderColors.primaryContainer;
  final endColor = reviewColors.brightness == Brightness.dark
      ? reviewColors.surfaceContainerLow
      : reviewColors.surfaceContainerLowest;
  final startRadius = reminderContext.ledgerShapes.tile;
  final endRadius = reviewShapes.card;
  final shadow = reviewColors.shadow;
  return AnimatedBuilder(
    animation: animation,
    builder: (context, _) {
      final t = Curves.easeInOutCubic.transform(animation.value);
      final color = Color.lerp(startColor, endColor, t)!;
      final radius = ui.lerpDouble(startRadius, endRadius, t)!;
      return DecoratedBox(
        decoration: BoxDecoration(
          color: color,
          borderRadius: reviewShapes.exact(radius),
          boxShadow: [
            BoxShadow(
              color: shadow.withValues(alpha: 0.06 + 0.14 * t),
              blurRadius: 6 + 22 * t,
              offset: Offset(0, 2 + 8 * t),
            ),
          ],
        ),
        child: const SizedBox.expand(),
      );
    },
  );
}
