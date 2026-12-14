import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../core/money.dart';
import '../../application/session/ledger_session.dart';
import '../../application/usecases/delete_txn.dart';
import '../../application/usecases/edit_txn.dart';
import '../../domain/model/budget.dart';
import '../../domain/model/budget_view.dart';
import '../../domain/model/category.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/planning.dart';
import '../theme/ledger_theme.dart';
import '../theme/page_themes.dart';
import 'account_picker.dart';
import 'category_picker_sheet.dart';
import 'ledger_dropdown.dart';
import 'ledger_glass_button.dart';
import 'ledger_glass_card.dart';
import 'recurring_params_dialog.dart';
import 'source_badge.dart';
import 'swipe_card_stack.dart';
import 'txn_edit_sheets.dart';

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
}) {
  // 透明路由让来源页面继续留在背后；卡组浮在真实工作台上，而不是整页盖住。
  final pageTheme = ledgerPageThemeOf(context);
  final page = _CaptureReviewPage(
    session: session,
    editTxn: editTxn,
    accountTrackingEnabled: accountTrackingEnabled,
    onChanged: onChanged,
    advanceActions: advanceActions,
    recurringActions: recurringActions,
  );

  return Navigator.of(context, rootNavigator: true).push<void>(
    PageRouteBuilder<void>(
      opaque: false,
      transitionDuration: const Duration(milliseconds: 280),
      reverseTransitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (_, _, _) =>
          pageTheme == null ? page : Theme(data: pageTheme, child: page),
      transitionsBuilder: (_, animation, _, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.96, end: 1).animate(curved),
            alignment: Alignment.bottomCenter,
            child: child,
          ),
        );
      },
    ),
  );
}

final class _CaptureReviewPage extends StatefulWidget {
  const _CaptureReviewPage({
    required this.session,
    required this.editTxn,
    required this.accountTrackingEnabled,
    this.onChanged,
    this.advanceActions,
    this.recurringActions,
  });

  final LedgerSession session;
  final EditTxnUseCase editTxn;
  final bool accountTrackingEnabled;
  final VoidCallback? onChanged;
  final AdvanceActions? advanceActions;
  final RecurringActions? recurringActions;

  @override
  State<_CaptureReviewPage> createState() => _CaptureReviewPageState();
}

class _CaptureReviewPageState extends State<_CaptureReviewPage> {
  late final List<Txn> _items = List.of(widget.session.view.captureReviewTxns);
  final SwipeCardStackController _stackController = SwipeCardStackController();
  bool _collapsed = false;
  static const _collapseMotion = Duration(milliseconds: 440);
  static const _collapseCurve = Curves.easeInOutQuart;
  final Map<String, GlobalKey<_CaptureReviewCardState>> _cardKeys = {};

  GlobalKey<_CaptureReviewCardState> _cardKey(String txnId) =>
      _cardKeys.putIfAbsent(txnId, () => GlobalKey<_CaptureReviewCardState>());

  @override
  void dispose() {
    _stackController.dispose();
    super.dispose();
  }

  void _sessionChanged() {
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
    setState(() {
      _items.removeWhere((txn) => txn.id == txnId);
      _cardKeys.remove(txnId);
    });
    widget.onChanged?.call();
  }

  void _collapse() {
    if (_collapsed) return;
    setState(() => _collapsed = true);
  }

  void _toggleCollapsed() {
    if (!mounted || _items.isEmpty) return;
    setState(() => _collapsed = !_collapsed);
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
    final title = txn.displayTitle.trim().isNotEmpty
        ? txn.displayTitle.trim()
        : txn.counterparty.trim();
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('已删除待入账：$title'),
          action: SnackBarAction(
            label: '撤销',
            onPressed: () async {
              try {
                await DeleteTxnUseCase(
                  session: widget.session,
                ).restore(txn.id);
                _sessionChanged();
              } catch (error) {
                _message('撤销失败：$error');
              }
            },
          ),
        ),
      );
  }

  void _message(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final hasItems = _items.isNotEmpty;

    // Scaffold 只提供键盘尺寸和命中的小控件；背景保持透明，来源页面透出来。
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                onVerticalDragEnd: (details) {
                  if ((details.primaryVelocity ?? 0) < -220) _collapse();
                },
                behavior: HitTestBehavior.opaque,
                child: IgnorePointer(
                  child: ClipRect(
                    child: BackdropFilter(
                      filter: ui.ImageFilter.blur(sigmaX: 7, sigmaY: 7),
                      child: ColoredBox(
                        color: colors.scrim.withValues(alpha: 0.18),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 4, 10, 0),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      LedgerGlassButton(
                        onPressed: () => Navigator.of(context).pop(),
                        tooltip: '返回',
                        semanticLabel: '返回',
                        size: GlassButtonSize.small,
                        width: 34,
                        height: 34,
                        child: const Icon(
                          Icons.arrow_back_ios_new_rounded,
                          size: 16,
                        ),
                      ),
                      const Spacer(),
                      if (hasItems)
                        _MiniDeckCorner(
                          count: _items.length,
                          expanded: !_collapsed,
                          onTap: _toggleCollapsed,
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: AnimatedSlide(
                    offset: _collapsed ? const Offset(0, -1.28) : Offset.zero,
                    duration: _collapseMotion,
                    curve: _collapseCurve,
                    child: AnimatedScale(
                      scale: _collapsed ? 0.14 : 1,
                      alignment: Alignment.topCenter,
                      duration: _collapseMotion,
                      curve: _collapseCurve,
                      child: AnimatedOpacity(
                        opacity: _collapsed ? 0 : 1,
                        duration: _collapseMotion,
                        curve: _collapseCurve,
                        child: IgnorePointer(
                          ignoring: _collapsed,
                          child: hasItems
                              ? LayoutBuilder(
                                  builder: (context, constraints) {
                                    final cardWidth = math.min(
                                      360.0,
                                      math.max(
                                        288.0,
                                        constraints.maxWidth * 0.86,
                                      ),
                                    );
                                    final cardHeight = math.min(
                                      568.0,
                                      math.max(
                                        420.0,
                                        constraints.maxHeight * 0.74,
                                      ),
                                    );
                                    return Column(
                                      children: [
                                        Expanded(
                                          child: Align(
                                            alignment: const Alignment(0, 0.22),
                                            child: SizedBox(
                                              width: cardWidth,
                                              height: cardHeight,
                                              child: SwipeCardStack(
                                                key: const ValueKey(
                                                  'capture-review-stack',
                                                ),
                                                controller: _stackController,
                                                itemCount: _items.length,
                                                cardBuilder: (context, index) {
                                                  final txn = _items[index];
                                                  return _CaptureReviewCard(
                                                    key: _cardKey(txn.id),
                                                    sheet: widget,
                                                    txn: txn,
                                                    onCompleted: () =>
                                                        _remove(txn.id),
                                                    onSessionChanged:
                                                        _sessionChanged,
                                                    onCollapse: _collapse,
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
                                        _StackActionBar(
                                          count: _items.length,
                                          controller: _stackController,
                                        ),
                                      ],
                                    );
                                  },
                                )
                              : const Center(child: _ReviewEmptyState()),
                        ),
                      ),
                    ),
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

final class _ReviewEmptyState extends StatelessWidget {
  const _ReviewEmptyState();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 44),
      child: Column(
        children: [
          Icon(
            Icons.task_alt_rounded,
            size: 44,
            color: theme.colorScheme.primary,
          ),
          const SizedBox(height: 12),
          Text('没有待入账流水', style: theme.textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(
            '新的截图识别完成后会出现在这里。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// 顶栏常驻的小角牌；收起时它是整套卡组的入口。
final class _MiniDeckCorner extends StatelessWidget {
  const _MiniDeckCorner({
    required this.count,
    required this.expanded,
    required this.onTap,
  });

  final int count;
  final bool expanded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final shapes = context.ledgerShapes;

    Widget corner({
      required double rotation,
      required Color color,
      required Color borderColor,
      double? width = 31,
      double? height = 41,
      Widget? child,
    }) {
      return Transform.rotate(
        angle: rotation,
        alignment: Alignment.bottomRight,
        child: Container(
          width: width,
          height: height,
          decoration: BoxDecoration(
            color: color,
            borderRadius: shapes.chipRadius,
            border: Border.all(color: borderColor, width: 1),
            boxShadow: [
              BoxShadow(
                color: colors.shadow.withValues(alpha: 0.18),
                blurRadius: 14,
                offset: const Offset(0, 5),
              ),
            ],
          ),
          alignment: Alignment.center,
          child: child,
        ),
      );
    }

    return Semantics(
      button: true,
      label: expanded ? '收起待入账' : '展开待入账',
      child: Tooltip(
        message: expanded ? '收起' : '展开',
        child: GestureDetector(
          onTap: onTap,
          behavior: HitTestBehavior.opaque,
          child: SizedBox(
            width: 58,
            height: 56,
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.bottomRight,
              children: [
                corner(
                  rotation: 0.10,
                  color: colors.surfaceContainerHigh.withValues(alpha: 0.42),
                  borderColor: colors.outlineVariant.withValues(alpha: 0.36),
                ),
                corner(
                  rotation: -0.02,
                  color: colors.surfaceContainerHighest.withValues(alpha: 0.62),
                  borderColor: colors.outlineVariant.withValues(alpha: 0.46),
                ),
                corner(
                  rotation: 0.03,
                  color: colors.surfaceContainerLow.withValues(alpha: 0.92),
                  borderColor: colors.outlineVariant.withValues(alpha: 0.58),
                  child: Text(
                    count.toString(),
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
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
        return Padding(
          padding: const EdgeInsets.fromLTRB(0, 6, 0, 10),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              LedgerGlassButton(
                onPressed: busy
                    ? null
                    : () => unawaited(
                        controller.trigger(StackSwipeAction.left),
                      ),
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
                onPressed: busy
                    ? null
                    : () => unawaited(
                        controller.trigger(StackSwipeAction.right),
                      ),
                tooltip: '入账',
                semanticLabel: '确认入账',
                width: 58,
                height: 58,
                tintColor: colors.primary,
                child: Icon(Icons.check_rounded, size: 22, color: colors.primary),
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
    this.onCompleted,
    this.onSessionChanged,
    this.onCollapse,
  });

  final _CaptureReviewPage sheet;
  final Txn txn;
  final VoidCallback? onCompleted;
  final VoidCallback? onSessionChanged;
  final VoidCallback? onCollapse;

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
  late String _accountId = widget.txn.accountId ?? '';
  late String? _categoryId = widget.txn.categoryId;
  bool _saving = false;

  @override
  void dispose() {
    _counterparty.dispose();
    _description.dispose();
    super.dispose();
  }

  _CaptureReviewPage get _sheet => widget.sheet;

  /// [notify] 为 false 时由 Dismissible 在滑动动画结束后统一移除，
  /// 避免 confirm 和 dismiss 同时改列表。
  Future<bool> confirm({bool notify = true, FlowKind? flowOverride}) async {
    if (_saving) return false;
    final txn = widget.txn;
    final sheet = _sheet;
    final accountId = _accountId;
    if (sheet.accountTrackingEnabled && accountId.isEmpty) {
      _message('请选择入账账户');
      return false;
    }

    // 滑动是显式改方向。如果选中的类目与新方向冲突，就退回未分类，
    // 避免一次手势被类目锁否决。
    final targetCategory = flowOverride == null
        ? _categoryId
        : _categoryKindFor(flowOverride) == null
        ? null
        : _categoryId;
    final categoryKind = _categoryKindFor(flowOverride);
    final selectedCategoryKind = targetCategory == null
        ? null
        : sheet.session.view.categories.byId(targetCategory)?.kind;
    final useCategory = selectedCategoryKind == null
        ? null
        : selectedCategoryKind == categoryKind
        ? targetCategory
        : null;

    setState(() => _saving = true);
    try {
      await sheet.editTxn(
        txnId: txn.id,
        flow: flowOverride,
        amountCents: _amountCents == txn.amountCents ? null : _amountCents,
        accountId: sheet.accountTrackingEnabled ? accountId : null,
        counterparty: _counterparty.text.trim(),
        description: _description.text.trim(),
        categoryId: useCategory,
        clearCategory: useCategory == null,
        completeReview: true,
      );
      if (notify) widget.onCompleted?.call();
      return true;
    } catch (error) {
      if (mounted) _message('确认入账失败：$error');
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  CategoryKind? get _categoryKind => switch (widget.txn.flow) {
    FlowKind.expense => CategoryKind.expense,
    FlowKind.income || FlowKind.yieldIncome => CategoryKind.income,
    _ => null,
  };

  CategoryKind? _categoryKindFor(FlowKind? flow) => switch (flow) {
    FlowKind.expense => CategoryKind.expense,
    FlowKind.income || FlowKind.yieldIncome => CategoryKind.income,
    _ => _categoryKind,
  };

  PlanDirection get _budgetDirection => widget.txn.direction == Direction.inflow
      ? PlanDirection.inflow
      : PlanDirection.outflow;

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

  Future<void> _pickCategory() async {
    final kind = _categoryKind;
    if (kind == null) return;
    final choice = await showCategoryPicker(
      context,
      tree: _sheet.session.view.categories,
      kind: kind,
      selectedId: _categoryId,
    );
    if (choice == null || !mounted) return;
    setState(() => _categoryId = choice.id);
  }

  void _selectBudget(String? value) {
    if (value == null) return;
    final tree = _sheet.session.view.categories;
    if (value == _unselectedBudget) {
      setState(() => _categoryId = null);
      return;
    }
    final node = tree.byId(value);
    if (node == null || node.kind != _categoryKind) return;
    setState(() => _categoryId = value);
  }

  Future<void> _editAmount() async {
    final value = await showTxnTextFieldSheet(
      context,
      title: '修改金额',
      label: '金额（元）',
      initial: Money(widget.txn.amountCents).toString(),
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

  Future<void> _markPayable() async {
    final txn = widget.txn;
    final sheet = _sheet;
    final actions = sheet.advanceActions;
    if (actions == null || txn.advanceId != null) return;
    final ok = await markTxnAdvance(
      context,
      txn: txn,
      view: sheet.session.view,
      payable: true,
      advanceActions: actions,
      onChanged: null,
    );
    if (ok && mounted) widget.onSessionChanged?.call();
  }

  Future<void> _setInstallment() async {
    final txn = widget.txn;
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
      allowInstallment: txnAllowsInstallment(sheet.session.view, txn),
    );
    widget.onSessionChanged?.call();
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

  String _sourceLabel(Txn txn) {
    if (txn.sources.contains(TxnSource.page)) {
      final platform = txn.platforms.firstOrNull;
      return switch (platform) {
        TxnPlatform.wechat => '微信支付页面',
        TxnPlatform.alipay => '支付宝支付页面',
        TxnPlatform.manual => '手动截图页面',
        _ => '支付页面记账',
      };
    }
    return fullSourcesLabel(txn.sources);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final txn = widget.txn;
    final sheet = _sheet;
    final categoryKind = _categoryKind;
    final date = txn.occurredAt;
    final source = _sourceLabel(txn);
    final categoryPath = sheet.session.view.categories.pathOf(_categoryId);
    final accountId = _accountId;
    final accountOptions = [
      for (final account in sheet.session.view.accounts)
        if (!account.deleted) LedgerAccountOption.account(account),
    ];
    final canMarkPayable =
        sheet.advanceActions != null &&
        txn.advanceId == null &&
        txn.flow == FlowKind.income;
    final canSetInstallment =
        sheet.recurringActions != null &&
        txnAllowsInstallment(sheet.session.view, txn);
    final showMoreMenu = canMarkPayable || canSetInstallment;

    return LedgerGlassCard(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              GestureDetector(
                onVerticalDragEnd: widget.onCollapse == null
                    ? null
                    : (details) {
                        if ((details.primaryVelocity ?? 0) < -80) {
                          widget.onCollapse!();
                        }
                      },
                behavior: HitTestBehavior.deferToChild,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          InkWell(
                            key: ValueKey('capture-review-amount-${txn.id}'),
                            onTap: _saving ? null : _editAmount,
                            borderRadius: context.ledgerShapes.chipRadius,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 2),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    '${txn.direction == Direction.inflow ? '+' : '-'}'
                                    '¥ ${Money(_amountCents)}',
                                    style: theme.textTheme.headlineSmall
                                        ?.copyWith(
                                          fontWeight: FontWeight.w700,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                  ),
                                  const SizedBox(width: 6),
                                  Icon(
                                    Icons.edit_outlined,
                                    size: 18,
                                    color: colors.onSurfaceVariant,
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '${date.month}月${date.day}日 '
                            '${date.hour.toString().padLeft(2, '0')}:'
                            '${date.minute.toString().padLeft(2, '0')} · $source',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (showMoreMenu) ...[
                      const SizedBox(width: 6),
                      LedgerPopupMenu<String>(
                        tooltip: '更多操作',
                        icon: const Icon(Icons.more_horiz),
                        onSelected: (value) {
                          if (value == 'payable') {
                            unawaited(_markPayable());
                          } else if (value == 'installment') {
                            unawaited(_setInstallment());
                          }
                        },
                        itemBuilder: (context) => [
                          if (canMarkPayable)
                            const PopupMenuItem<String>(
                              key: ValueKey('capture-review-payable'),
                              value: 'payable',
                              height: 44,
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.assignment_return_outlined,
                                    size: 20,
                                  ),
                                  SizedBox(width: 12),
                                  Text('标记待还'),
                                ],
                              ),
                            ),
                          if (canSetInstallment)
                            const PopupMenuItem<String>(
                              key: ValueKey('capture-review-installment'),
                              value: 'installment',
                              height: 44,
                              child: Row(
                                children: [
                                  Icon(Icons.view_timeline_outlined, size: 20),
                                  SizedBox(width: 12),
                                  Text('设分期'),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 16),
              if (categoryKind != null) ...[
                OutlinedButton(
                  key: ValueKey('capture-review-category-${txn.id}'),
                  onPressed: _pickCategory,
                  style: OutlinedButton.styleFrom(
                    alignment: Alignment.centerLeft,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 14,
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.category_outlined, size: 20),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '类目',
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              categoryPath ?? '未分类',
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
                      label: '未分类（计入总预算）',
                    ),
                  ],
                  onChanged: _selectBudget,
                  decoration: const InputDecoration(
                    labelText: '预算',
                    prefixIcon: Icon(Icons.savings_outlined),
                  ),
                ),
                const SizedBox(height: 12),
              ],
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
              const SizedBox(height: 14),
              FilledButton.icon(
                key: ValueKey('capture-review-confirm-${txn.id}'),
                onPressed: _saving
                    ? null
                    : () async {
                        final ok = await confirm();
                        if (ok && mounted) sheet.onChanged?.call();
                      },
                icon: _saving
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.check),
                label: Text(_saving ? '正在入账…' : '确认入账'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
