import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/category.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/smart_repayment_plan.dart';
import '../theme/ledger_theme.dart';
import '../theme/page_themes.dart';
import 'account_picker.dart';
import 'add_open_item_dialog.dart';
import 'category_grid.dart';
import 'entry_mode_selector.dart';
import 'linked_plan_dropdown.dart';
import 'party_picker.dart';
import 'recurring_params_dialog.dart';
import 'txn_edit_sheets.dart' show showSmartRepaymentPlanPicker;
import 'txn_plan_link.dart';
import 'txn_planning_menu.dart';

/// 手动补记时可选附带的一笔自己账户之间的资金转移。
final class ManualTransferInput {
  const ManualTransferInput({
    required this.fromAccountHint,
    required this.toAccountHint,
    required this.amountCents,
    required this.needsRepay,
  });

  final String fromAccountHint;
  final String toAccountHint;
  final int amountCents;
  final bool needsRepay;
}

/// 记一笔时直接关联的计划节点。
///
/// 保存后按流水金额整体归属；只写结算记录，不再写流水、不动余额。
final class ManualPlanLink {
  const ManualPlanLink({required this.nodeId});

  final String nodeId;
}

/// 「记一笔」按收支方向取候选计划。调用方已经绑定好当前会话。
typedef EntryPlanCandidates = List<TxnPlanCandidate> Function(
  FlowKind flow,
  DateTime occurredAt,
);

/// 手动补记一条流水的输入。金额恒为正数，方向由状态决定。
final class ManualTxnInput {
  const ManualTxnInput({
    required this.accountHint,
    required this.amountCents,
    required this.flow,
    required this.direction,
    required this.occurredAt,
    required this.description,
    this.categoryId,
    this.transfer,
    this.planMode,
    this.planLink,
    this.smartRepaymentPlanId,
  });

  final String? accountHint;
  final int amountCents;
  final FlowKind flow;
  final Direction direction;
  final DateTime occurredAt;
  final String description;

  /// 手动选择的一级或二级类目；未选为 null。
  final String? categoryId;

  /// 同一笔操作里附带记录的资金转移。
  final ManualTransferInput? transfer;

  /// 保存流水后继续创建的计划；为空表示一次性流水。
  final RecurringPlanMode? planMode;

  /// 保存时直接归属到的计划；为空表示不归属。
  final ManualPlanLink? planLink;

  /// 保存后记入的智能还款计划。账户功能关闭时仍用它表达这笔消费由哪笔
  /// 负债承担；账户功能开启、目标负债账户尚未建立时也走同一条路径。
  final String? smartRepaymentPlanId;
}

/// 「记一笔」保存的结果：一条流水，或一笔对外往来。
sealed class AddTxnResult {
  const AddTxnResult();
}

final class AddTxnEntry extends AddTxnResult {
  const AddTxnEntry(this.input);

  final ManualTxnInput input;
}

final class AddOpenItemEntry extends AddTxnResult {
  const AddOpenItemEntry(this.input, {this.planMode});

  final OpenItemInput input;
  final RecurringPlanMode? planMode;
}

/// 从采集通知等入口打开“记一笔”时的预填值。
final class ManualTxnDefaults {
  const ManualTxnDefaults({
    required this.flow,
    this.amountCents,
    this.occurredAt,
    this.description = '',
    this.requireAccountChoice = false,
  });

  final FlowKind flow;
  final int? amountCents;
  final DateTime? occurredAt;
  final String description;
  final bool requireAccountChoice;
}

Future<AddTxnResult?> showAddTxnDialog(
  BuildContext context, {
  required LedgerView view,
  required DateTime now,
  bool autoFocusAmount = false,
  ManualTxnDefaults? defaults,
  bool accountTrackingEnabled = true,
  EntryPlanCandidates? planCandidates,
  EntryPlanPaging? planPaging,
  List<SmartRepaymentPlanProfile> repaymentPlans = const [],
}) {
  final pageTheme = ledgerPageThemeOf(context);
  return Navigator.of(context, rootNavigator: true).push<AddTxnResult>(
    MaterialPageRoute<AddTxnResult>(
      builder: (_) {
        final page = _AddTxnDialog(
          view: view,
          now: now,
          autoFocusAmount: autoFocusAmount,
          defaults: defaults,
          accountTrackingEnabled: accountTrackingEnabled,
          planCandidates: planCandidates,
          planPaging: planPaging,
          repaymentPlans: repaymentPlans,
        );
        return pageTheme == null ? page : Theme(data: pageTheme, child: page);
      },
    ),
  );
}

class _AddTxnDialog extends StatefulWidget {
  const _AddTxnDialog({
    required this.view,
    required this.now,
    this.autoFocusAmount = false,
    this.defaults,
    this.accountTrackingEnabled = true,
    this.planCandidates,
    this.planPaging,
    this.repaymentPlans = const [],
  });

  final LedgerView view;
  final DateTime now;
  final bool autoFocusAmount;
  final ManualTxnDefaults? defaults;
  final bool accountTrackingEnabled;

  /// 取候选计划的回调；不传就不显示「关联计划」入口。
  final EntryPlanCandidates? planCandidates;

  /// 周期计划下拉的分页；不传时仍可翻阅已经传入的候选。
  final EntryPlanPaging? planPaging;

  /// 可用于承担消费的智能还款计划；已停用或非待还计划会被过滤。
  final List<SmartRepaymentPlanProfile> repaymentPlans;

  @override
  State<_AddTxnDialog> createState() => _AddTxnDialogState();
}

class _AddTxnDialogState extends State<_AddTxnDialog> {
  static const _newAccount = '__new__';
  static const _unselectedAccount = '__unselected__';
  static const _noAccount = '';

  final _formKey = GlobalKey<FormState>();
  final _amountFocus = FocusNode();
  final _amountController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _accountController = TextEditingController();
  final _scrollController = ScrollController();

  late final List<Account> _accounts =
      widget.view.accounts.where((account) => !account.deleted).toList()
        ..sort((a, b) => a.displayName.compareTo(b.displayName));
  late final List<SmartRepaymentPlanProfile> _repaymentPlans = widget
      .repaymentPlans
      .where(
        (profile) =>
            !profile.archived &&
            profile.direction == SmartRepaymentDirection.payable,
      )
      .toList();
  late String _accountId;
  String? _smartRepaymentPlanId;
  String _openItemAccountId = _noAccount;
  late DateTime _occurredAt;
  late LedgerEntryGroup _group;
  LedgerEntryVariant _variant = LedgerEntryVariant.standard;
  RecurringPlanMode? _plannedMode;
  String? _categoryId;
  String? _party;
  bool _partyIsNew = false;

  /// 记一笔时直接归属的计划；为空表示不归属。
  TxnPlanCandidate? _planCandidate;

  bool _transferNeedsRepay = false;
  late String _transferFromId;
  late String _transferToId;

  bool get _customAccount => _accountId == _newAccount;

  Account? get _selectedAccount =>
      _accounts.where((account) => account.id == _accountId).firstOrNull;

  bool get _canUseRepaymentPlan =>
      _group == LedgerEntryGroup.expense &&
      _variant == LedgerEntryVariant.standard &&
      !_isOpenItem;

  SmartRepaymentPlanProfile? get _selectedRepaymentPlan {
    final profileId = _smartRepaymentPlanId;
    if (profileId == null) return null;
    return _repaymentPlans
        .where((profile) => profile.id == profileId)
        .firstOrNull;
  }

  bool get _canTransfer => _accounts.length >= 2;

  bool get _income => _group == LedgerEntryGroup.income;

  bool get _payable => _variant == LedgerEntryVariant.payable;

  bool get _isOpenItem =>
      _variant == LedgerEntryVariant.receivable ||
      _variant == LedgerEntryVariant.payable;

  bool get _isTransfer => _variant == LedgerEntryVariant.transfer;

  /// 只有真实收支能关联计划；待收待还、资金转移都没有计划可挂。
  bool get _canPickPlan =>
      widget.planCandidates != null &&
      !_isOpenItem &&
      !_isTransfer &&
      (_group == LedgerEntryGroup.expense || _group == LedgerEntryGroup.income);

  /// 当前可关联的全部有效计划；方向和日期都不限制。
  List<TxnPlanCandidate> get _planOptions {
    final candidates = widget.planCandidates;
    if (candidates == null) return const [];
    return candidates(_flow, _occurredAt);
  }

  FlowKind get _flow {
    if (_variant == LedgerEntryVariant.transfer) return FlowKind.transfer;
    if (_group == LedgerEntryGroup.excluded) return FlowKind.excluded;
    return _income ? FlowKind.income : FlowKind.expense;
  }

  CategoryKind get _categoryKind => _group == LedgerEntryGroup.income
      ? CategoryKind.income
      : CategoryKind.expense;

  String get _categoryLabel =>
      widget.view.categories.pathOf(_categoryId) ?? '未分类';

  String get _amountLabel => switch (_variant) {
    LedgerEntryVariant.transfer => '转移金额（元）',
    LedgerEntryVariant.receivable => '借出金额（元）',
    LedgerEntryVariant.payable => '借入金额（元）',
    _ => '金额（元）',
  };

  String get _payablePartyLabel => _payable ? '还款对象' : '待收对象';

  String _dateLabel(DateTime at) {
    final today = DateTime(widget.now.year, widget.now.month, widget.now.day);
    final day = DateTime(at.year, at.month, at.day);
    if (day == today) return '今天';
    if (day == today.subtract(const Duration(days: 1))) return '昨天';
    final month = at.month.toString().padLeft(2, '0');
    final date = at.day.toString().padLeft(2, '0');
    return '${at.year}-$month-$date';
  }

  void _setGroup(LedgerEntryGroup group) {
    setState(() {
      _group = group;
      _variant = LedgerEntryVariant.standard;
      _plannedMode = null;
      _categoryId = null;
      _pruneCategory();
      _prunePlanCandidate();
      _pruneRepaymentPlanChoice();
    });
  }

  /// 计划只承担消费支出。切到收入、往来或转移后，不能继续沿用隐藏的计划 id。
  void _pruneRepaymentPlanChoice() {
    if (!_canUseRepaymentPlan) _smartRepaymentPlanId = null;
  }

  /// 日期或方向变了以后，原来选中的计划可能已经不在候选里。
  void _prunePlanCandidate() {
    final current = _planCandidate;
    if (current == null) return;
    if (!_planOptions.any((option) => option.nodeId == current.nodeId)) {
      _planCandidate = null;
    }
  }

  Set<TxnPlanningAction> get _selectedPlanningActions => {
    if (_variant == LedgerEntryVariant.receivable) TxnPlanningAction.receivable,
    if (_variant == LedgerEntryVariant.payable) TxnPlanningAction.payable,
    if (_group == LedgerEntryGroup.expense && _smartRepaymentPlanId != null)
      TxnPlanningAction.payable,
    if (_variant == LedgerEntryVariant.transfer) TxnPlanningAction.transfer,
    if (_plannedMode == RecurringPlanMode.installment)
      TxnPlanningAction.installment,
    if (_plannedMode == RecurringPlanMode.period) TxnPlanningAction.recurring,
  };

  void _selectPlanningAction(TxnPlanningAction action) {
    switch (action) {
      case TxnPlanningAction.receivable:
        if (_group != LedgerEntryGroup.expense) return;
        setState(() {
          _variant = _variant == LedgerEntryVariant.receivable
              ? LedgerEntryVariant.standard
              : LedgerEntryVariant.receivable;
          if (_variant != LedgerEntryVariant.standard) _categoryId = null;
          _pruneCategory();
          _prunePlanCandidate();
          _pruneRepaymentPlanChoice();
        });
      case TxnPlanningAction.payable:
        if (_group == LedgerEntryGroup.income) {
          setState(() {
            _variant = _variant == LedgerEntryVariant.payable
                ? LedgerEntryVariant.standard
                : LedgerEntryVariant.payable;
            if (_variant != LedgerEntryVariant.standard) _categoryId = null;
            _pruneCategory();
            _prunePlanCandidate();
            _pruneRepaymentPlanChoice();
          });
          return;
        }
        // 支出侧的「待还」是记入智能还款计划；只在右上角菜单里选。
        if (_group == LedgerEntryGroup.expense) {
          unawaited(_pickSmartRepaymentPlan());
        }
      case TxnPlanningAction.confirmEntry:
        // 记一笔保存时本来就「入账」，不需要再确认。
        return;
      case TxnPlanningAction.writeOff:
        // 记一笔里没有已落账的流水可核销，入口在待入账卡片与流水详情上。
        return;
      case TxnPlanningAction.installment:
        setState(() {
          if (_group == LedgerEntryGroup.excluded) return;
          _applyRecurringMode(RecurringPlanMode.installment);
        });
      case TxnPlanningAction.recurring:
        setState(() {
          if (_group == LedgerEntryGroup.excluded) return;
          _applyRecurringMode(RecurringPlanMode.period);
        });
      case TxnPlanningAction.transfer:
        setState(() {
          if (!widget.accountTrackingEnabled ||
              _group != LedgerEntryGroup.excluded) {
            return;
          }
          _variant = _variant == LedgerEntryVariant.transfer
              ? LedgerEntryVariant.standard
              : LedgerEntryVariant.transfer;
          _plannedMode = null;
          _categoryId = null;
          _pruneCategory();
          _prunePlanCandidate();
          _pruneRepaymentPlanChoice();
        });
    }
  }

  void _applyRecurringMode(RecurringPlanMode mode) {
    _plannedMode = _plannedMode == mode ? null : mode;
    if (_variant == LedgerEntryVariant.transfer) {
      _variant = LedgerEntryVariant.standard;
      _categoryId = null;
    }
    _pruneCategory();
    _prunePlanCandidate();
    _pruneRepaymentPlanChoice();
  }

  /// 支出侧的「待还」：从右上角菜单进入，挑选智能还款计划。
  Future<void> _pickSmartRepaymentPlan() async {
    if (_group != LedgerEntryGroup.expense) return;
    if (_repaymentPlans.isEmpty) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('还没有可用的智能还款计划')));
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    final choice = await showSmartRepaymentPlanPicker(
      context,
      profiles: _repaymentPlans,
      selectedId: _smartRepaymentPlanId,
      allowClear: _smartRepaymentPlanId != null,
    );
    if (choice == null || !mounted) return;
    setState(() {
      _smartRepaymentPlanId = choice.profileId;
      if (_smartRepaymentPlanId != null &&
          _variant != LedgerEntryVariant.standard) {
        // 智能还款计划只承担普通消费支出；从待收切回来再记入。
        _variant = LedgerEntryVariant.standard;
        _categoryId = null;
      }
      _pruneCategory();
      _prunePlanCandidate();
      _pruneRepaymentPlanChoice();
    });
  }

  /// 收支方向换了以后，已经不是同一侧的类目不能继续选中。
  void _pruneCategory() {
    if (_variant != LedgerEntryVariant.standard) {
      _categoryId = null;
      return;
    }
    final selected = widget.view.categories.byId(_categoryId);
    if (selected != null && selected.kind != _categoryKind) _categoryId = null;
  }

  Future<void> _pickParty() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final selection = await showPartyPicker(
      context,
      view: widget.view,
      initial: _party,
    );
    if (selection == null || !mounted) return;
    setState(() {
      _party = selection.name;
      _partyIsNew = selection.isNew;
    });
  }

  @override
  void initState() {
    super.initState();
    final defaults = widget.defaults;
    _occurredAt = defaults?.occurredAt ?? widget.now;
    _group = switch (defaults?.flow) {
      FlowKind.income => LedgerEntryGroup.income,
      FlowKind.excluded || FlowKind.transfer => LedgerEntryGroup.excluded,
      _ => LedgerEntryGroup.expense,
    };
    _accountId = _accounts.isEmpty
        ? _newAccount
        : defaults?.requireAccountChoice == true
        ? _unselectedAccount
        : _accounts.first.id;
    if (defaults?.amountCents case final cents?) {
      _amountController.text = Money(cents).toString();
    }
    _descriptionController.text = defaults?.description ?? '';
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.autoFocusAmount) {
        _amountFocus.requestFocus();
      } else {
        FocusManager.instance.primaryFocus?.unfocus();
      }
    });
    if (_accounts.isEmpty) {
      if (defaults?.requireAccountChoice != true) {
        _accountController.text = '现金';
      }
      _transferFromId = '';
      _transferToId = '';
    } else {
      // 默认从另一个账户转入当前记账账户，转账方向和付款账户一致。
      _transferToId = _accounts.first.id;
      _transferFromId = _accounts.length >= 2
          ? _accounts[1].id
          : _accounts.first.id;
    }
  }

  @override
  void dispose() {
    _amountFocus.dispose();
    _amountController.dispose();
    _descriptionController.dispose();
    _accountController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _close() {
    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.of(context).pop();
  }

  Future<DateTime?> _showWheel({
    required String title,
    required Widget Function(ValueChanged<DateTime>) builder,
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
                    child: builder((value) => picked = value),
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
    final picked = await _showWheel(
      title: '选择流水日期',
      builder: (onChanged) => _WheelDatePicker(
        initial: _occurredAt,
        minimumYear: 2000,
        maximumYear: widget.now.year + 1,
        onChanged: onChanged,
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _occurredAt = DateTime(
        picked.year,
        picked.month,
        picked.day,
        _occurredAt.hour,
        _occurredAt.minute,
      );
      _prunePlanCandidate();
    });
  }

  Future<void> _pickTime() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final picked = await _showWheel(
      title: '选择流水时间',
      builder: (onChanged) => CupertinoDatePicker(
        mode: CupertinoDatePickerMode.time,
        use24hFormat: true,
        initialDateTime: _occurredAt,
        onDateTimeChanged: onChanged,
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _occurredAt = DateTime(
        _occurredAt.year,
        _occurredAt.month,
        _occurredAt.day,
        picked.hour,
        picked.minute,
      );
    });
  }

  String _accountHintOf(String accountId) => _accounts
      .firstWhere((account) => account.id == accountId)
      .id
      .replaceFirst('acct:', '');

  String _accountNameOf(String accountId) =>
      _accounts.firstWhere((account) => account.id == accountId).displayName;

  List<LedgerAccountOption> get _accountOptions => [
    for (final account in _accounts) LedgerAccountOption.account(account),
  ];

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final selectedRepaymentPlan = _selectedRepaymentPlan;
    if (!_isTransfer &&
        !_isOpenItem &&
        selectedRepaymentPlan == null &&
        widget.accountTrackingEnabled &&
        _accounts.isNotEmpty &&
        _accountId == _unselectedAccount) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('请选择账户')));
      return;
    }
    final money = Money.tryParse(_amountController.text);
    if (money == null || money.cents <= 0) return;

    if (_isOpenItem) {
      _submitOpenItem(money.cents);
      return;
    }

    final isTransfer = _isTransfer;
    final hint = !widget.accountTrackingEnabled || selectedRepaymentPlan != null
        ? null
        : isTransfer
        ? _accountHintOf(_transferToId)
        : _customAccount
        ? _accountController.text.trim()
        : _accountHintOf(_accountId);

    ManualTransferInput? transfer;
    if (isTransfer) {
      if (!_canTransfer) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(const SnackBar(content: Text('资金转移至少需要两个账户')));
        return;
      }
      if (_transferFromId == _transferToId) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(const SnackBar(content: Text('转出与转入账户不能相同')));
        return;
      }
      transfer = ManualTransferInput(
        fromAccountHint: _accountHintOf(_transferFromId),
        toAccountHint: _accountHintOf(_transferToId),
        amountCents: money.cents,
        needsRepay: _transferNeedsRepay,
      );
    }

    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.of(context).pop(
      AddTxnEntry(
        ManualTxnInput(
          accountHint: hint,
          amountCents: money.cents,
          flow: _flow,
          direction: Direction.outflow,
          occurredAt: _occurredAt,
          description: _descriptionController.text.trim(),
          categoryId: isTransfer ? null : _categoryId,
          transfer: transfer,
          planMode: isTransfer ? null : _plannedMode,
          planLink: _planCandidate == null
              ? null
              : ManualPlanLink(nodeId: _planCandidate!.nodeId),
          smartRepaymentPlanId: _canUseRepaymentPlan
              ? selectedRepaymentPlan?.id
              : null,
        ),
      ),
    );
  }

  void _submitOpenItem(int amountCents) {
    final party = _party?.trim() ?? '';
    if (party.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('请选择往来对象')));
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.of(context).pop(
      AddOpenItemEntry((
        kind: _payable ? OpenItemKind.payable : OpenItemKind.receivable,
        party: party,
        partyIsNew: _partyIsNew,
        amountCents: amountCents,
        borrowedAt: _occurredAt,
        dueAt: null,
        reason: _descriptionController.text.trim(),
        accountId: _openItemAccountId == _noAccount ? null : _openItemAccountId,
        settleToOrigin: true,
        budgetId: null,
      ), planMode: _plannedMode),
    );
  }

  Widget _repayHint(ThemeData theme) {
    final money = Money.tryParse(_amountController.text);
    if (money == null || money.cents <= 0) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Text(
        '「${_accountNameOf(_transferFromId)}」需要补入 ¥ ${Money(money.cents)}，'
        '「${_accountNameOf(_transferToId)}」需要补出 ¥ ${Money(money.cents)}',
        style: theme.textTheme.bodySmall,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pageColor = Color.alphaBlend(
      theme.colorScheme.surface,
      theme.colorScheme.surfaceContainerLowest,
    );
    final detail = _detailSection(theme);
    return Scaffold(
      key: const ValueKey('add-txn-page'),
      backgroundColor: pageColor,
      body: SafeArea(
        child: Column(
          children: [
            _header(theme),
            Expanded(
              child: Scrollbar(
                controller: _scrollController,
                thumbVisibility: true,
                child: SingleChildScrollView(
                  controller: _scrollController,
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                  child: Form(
                    key: _formKey,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _entryModelSelector(),
                        const SizedBox(height: 10),
                        _timeRow(theme),
                        const SizedBox(height: 16),
                        _amountField(),
                        const SizedBox(height: 16),
                        ..._accountSection(theme),
                        if (_canPickPlan) ...[
                          const SizedBox(height: 16),
                          _planRow(theme),
                        ],
                        if (detail.isNotEmpty) ...[
                          const SizedBox(height: 16),
                          ...detail,
                        ],
                        if (!_isTransfer) ...[
                          const SizedBox(height: 16),
                          TextFormField(
                            controller: _descriptionController,
                            textInputAction: TextInputAction.done,
                            decoration: const InputDecoration(
                              labelText: '备注（可选）',
                              hintText: '例如 午饭、朋友代付',
                            ),
                            onFieldSubmitted: (_) => _submit(),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
            _footer(theme),
          ],
        ),
      ),
    );
  }

  Widget _header(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 12, 8),
      child: Row(
        children: [
          IconButton(
            onPressed: _close,
            tooltip: '返回',
            icon: const Icon(Icons.arrow_back),
          ),
          const SizedBox(width: 4),
          Expanded(child: Text('记一笔', style: theme.textTheme.titleLarge)),
          TxnPlanningMenu(
            menuKey: const ValueKey('add-txn-actions-menu'),
            receivableKey: const ValueKey('add-txn-plan-receivable'),
            payableKey: const ValueKey('add-txn-plan-payable'),
            installmentKey: const ValueKey('add-txn-plan-installment'),
            recurringKey: const ValueKey('add-txn-plan-recurring'),
            transferKey: const ValueKey('add-txn-plan-transfer'),
            // 支出：待收（垫付）、待还（智能还款计划）、分期、周期；
            // 收入：待还（借入）、分期、周期。
            canReceivable: _group == LedgerEntryGroup.expense,
            canPayable:
                _group == LedgerEntryGroup.expense ||
                _group == LedgerEntryGroup.income,
            canInstallment: _group != LedgerEntryGroup.excluded,
            canRecurring: _group != LedgerEntryGroup.excluded,
            canTransfer:
                widget.accountTrackingEnabled &&
                _group == LedgerEntryGroup.excluded,
            selectedActions: _selectedPlanningActions,
            payableSubtitle: _group == LedgerEntryGroup.expense
                ? _selectedRepaymentPlan?.title
                : null,
            installmentStatus: _plannedMode == RecurringPlanMode.installment
                ? '保存后设置'
                : null,
            recurringStatus: _plannedMode == RecurringPlanMode.period
                ? '保存后设置'
                : null,
            enabled: true,
            onSelected: _selectPlanningAction,
          ),
        ],
      ),
    );
  }

  Widget _footer(ThemeData theme) {
    final footerColor = Color.alphaBlend(
      theme.colorScheme.surface,
      theme.colorScheme.surfaceContainerLowest,
    );
    return Material(
      key: const ValueKey('add-txn-footer'),
      color: footerColor,
      child: Container(
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: theme.colorScheme.outlineVariant),
          ),
        ),
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
        child: Row(
          children: [
            TextButton(onPressed: _close, child: const Text('取消')),
            const Spacer(),
            FilledButton.icon(
              onPressed: _submit,
              icon: const Icon(Icons.check, size: 18),
              label: const Text('保存'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _entryModelSelector() {
    return LedgerEntryModeSelector(
      group: _group,
      variant: _variant,
      onGroupChanged: _setGroup,
      onVariantChanged: (_) {},
      showTransfer: widget.accountTrackingEnabled,
      showVariants: false,
    );
  }

  Widget _timeRow(ThemeData theme) {
    return Row(
      children: [
        const Spacer(),
        ActionChip(
          avatar: const Icon(Icons.calendar_today, size: 15),
          label: Text(_dateLabel(_occurredAt)),
          onPressed: _pickDate,
        ),
        const SizedBox(width: 6),
        ActionChip(
          avatar: const Icon(Icons.schedule, size: 15),
          label: Text(_timeLabel(_occurredAt)),
          onPressed: _pickTime,
        ),
      ],
    );
  }

  Widget _amountField() {
    return TextFormField(
      controller: _amountController,
      focusNode: _amountFocus,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      textInputAction: TextInputAction.next,
      decoration: InputDecoration(
        labelText: _amountLabel,
        hintText: '例如 12.50',
        prefixText: '¥ ',
      ),
      validator: (value) {
        final money = Money.tryParse(value ?? '');
        if (money == null || money.cents <= 0) {
          return '请输入大于 0 的金额，例如 12.50';
        }
        return null;
      },
    );
  }

  List<Widget> _accountSection(ThemeData theme) {
    // 选中智能还款计划后，消费由该计划承担，不再同时要求填写资金账户；
    // 智能还款计划本身只从右上角「更多操作 → 待还」里选。
    if (_selectedRepaymentPlan case final plan?) {
      return [_repaymentPlanNote(theme, plan)];
    }
    if (!widget.accountTrackingEnabled) return const [];
    return _accountFields(theme);
  }

  Widget _repaymentPlanNote(ThemeData theme, SmartRepaymentPlanProfile plan) {
    final colors = theme.colorScheme;
    return Container(
      key: const ValueKey('add-txn-repayment-plan-note'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLowest,
        borderRadius: context.ledgerShapes.cardRadius,
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Row(
        children: [
          Icon(Icons.event_repeat_outlined, size: 18, color: colors.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '这笔支出会计入「${plan.title}」的待还',
              style: theme.textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _accountFields(ThemeData theme) {
    if (_isTransfer) {
      if (!_canTransfer) {
        return [
          Text(
            '资金转移至少需要两个账户',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.error,
            ),
          ),
        ];
      }
      return [
        LedgerAccountPicker(
          controlKey: const ValueKey('add-txn-transfer-from'),
          fieldLabel: '转出账户',
          value: _transferFromId,
          options: _accountOptions,
          onChanged: (value) => setState(() => _transferFromId = value),
        ),
        const SizedBox(height: 12),
        LedgerAccountPicker(
          controlKey: const ValueKey('add-txn-transfer-to'),
          fieldLabel: '转入账户',
          value: _transferToId,
          options: _accountOptions,
          onChanged: (value) => setState(() => _transferToId = value),
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          controlAffinity: ListTileControlAffinity.leading,
          title: const Text('需要补回'),
          subtitle: const Text('之后要把这笔钱补回转出账户'),
          value: _transferNeedsRepay,
          onChanged: (value) =>
              setState(() => _transferNeedsRepay = value ?? false),
        ),
        if (_transferNeedsRepay) _repayHint(theme),
      ];
    }
    if (_isOpenItem) {
      if (_accounts.isEmpty) return const [];
      return [
        LedgerAccountPicker(
          controlKey: const ValueKey('add-txn-open-item-account'),
          fieldLabel: _payable ? '到账账户（可选）' : '出账账户（可选）',
          helperText: _payable ? '选了账户会记一笔借入，但不计入收入' : '选了账户会记一笔借出，但不计入支出',
          value: _openItemAccountId,
          options: [
            LedgerAccountOption(
              value: _noAccount,
              label: _payable ? '不指定，只记欠条' : '不指定，只记应收',
              subtitle: '不创建账户流水',
              icon: Icons.receipt_long_outlined,
            ),
            ..._accountOptions,
          ],
          onChanged: (value) => setState(() => _openItemAccountId = value),
        ),
      ];
    }
    if (_accounts.isEmpty) {
      return [
        TextFormField(
          controller: _accountController,
          decoration: const InputDecoration(
            labelText: '账户',
            hintText: '例如 现金、招商银行储蓄卡(1234)',
          ),
          validator: (value) => (value ?? '').trim().isEmpty ? '请输入账户名称' : null,
        ),
      ];
    }
    return [
      LedgerAccountPicker(
        controlKey: const ValueKey('add-txn-account-picker'),
        value: _accountId,
        options: [
          ..._accountOptions,
          const LedgerAccountOption(
            value: _newAccount,
            label: '其他（手动输入）',
            subtitle: '填写账单里的账户名称',
            icon: Icons.edit_outlined,
          ),
        ],
        onChanged: (value) => setState(() => _accountId = value),
      ),
      if (!_customAccount && _selectedAccount?.isLiability == true)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text('这笔支出会计入该账户的待还', style: theme.textTheme.bodySmall),
        ),
      if (_customAccount) ...[
        const SizedBox(height: 12),
        TextFormField(
          controller: _accountController,
          decoration: const InputDecoration(
            labelText: '账户名称',
            hintText: '例如 现金、招商银行储蓄卡(1234)',
          ),
          validator: (value) => (value ?? '').trim().isEmpty ? '请输入账户名称' : null,
        ),
      ],
    ];
  }

  Widget _planRow(ThemeData theme) {
    final paging = widget.planPaging;
    return Row(
      children: [
        Text('关联计划', style: theme.textTheme.titleSmall),
        const Spacer(),
        Flexible(
          child: LinkedPlanDropdown(
            controlKey: const ValueKey('add-txn-plan-picker'),
            candidates: _planOptions,
            selected: _planCandidate,
            now: widget.now,
            onChanged: (candidate) {
              setState(() => _planCandidate = candidate);
            },
            nextPlanMonth: paging == null
                ? null
                : (afterMonth) => paging.nextMonth(_flow, afterMonth),
            loadPlanMonth: paging == null
                ? null
                : (month) => paging.loadMonth(_flow, _occurredAt, month),
          ),
        ),
      ],
    );
  }

  List<Widget> _detailSection(ThemeData theme) {
    if (_isOpenItem) {
      return [
        Row(
          children: [
            Text(_payablePartyLabel, style: theme.textTheme.titleSmall),
            const Spacer(),
            TextButton.icon(
              key: const ValueKey('txn-party'),
              onPressed: _pickParty,
              icon: const Icon(Icons.person_outline, size: 18),
              label: Text(_party ?? '选择'),
            ),
          ],
        ),
      ];
    }
    if (_group == LedgerEntryGroup.excluded ||
        _variant != LedgerEntryVariant.standard) {
      return const [];
    }
    return [
      Row(
        children: [
          Text('类目', style: theme.textTheme.titleSmall),
          const Spacer(),
          Text(
            _categoryLabel,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
      const SizedBox(height: 6),
      CategoryGrid(
        tree: widget.view.categories,
        kind: _categoryKind,
        selectedId: _categoryId,
        onSelected: (id) {
          FocusScope.of(context).unfocus();
          setState(() => _categoryId = id);
        },
      ),
    ];
  }
}

class _WheelDatePicker extends StatefulWidget {
  const _WheelDatePicker({
    required this.initial,
    required this.minimumYear,
    required this.maximumYear,
    required this.onChanged,
  });

  final DateTime initial;
  final int minimumYear;
  final int maximumYear;
  final ValueChanged<DateTime> onChanged;

  @override
  State<_WheelDatePicker> createState() => _WheelDatePickerState();
}

class _WheelDatePickerState extends State<_WheelDatePicker> {
  late int _year = widget.initial.year;
  late int _month = widget.initial.month;
  late int _day = widget.initial.day;

  late final FixedExtentScrollController _yearController =
      FixedExtentScrollController(initialItem: _year - widget.minimumYear);
  late final FixedExtentScrollController _monthController =
      FixedExtentScrollController(initialItem: _month - 1);
  late final FixedExtentScrollController _dayController =
      FixedExtentScrollController(initialItem: _day - 1);

  int _daysInMonth(int year, int month) => DateTime(year, month + 1, 0).day;

  void _notify() => widget.onChanged(DateTime(_year, _month, _day));

  void _setYear(int index) {
    setState(() {
      _year = widget.minimumYear + index;
      _clampDay();
    });
    _notify();
  }

  void _setMonth(int index) {
    setState(() {
      _month = index + 1;
      _clampDay();
    });
    _notify();
  }

  void _setDay(int index) {
    _day = index + 1;
    _notify();
  }

  void _clampDay() {
    final maxDay = _daysInMonth(_year, _month);
    if (_day <= maxDay) return;
    _day = maxDay;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_dayController.hasClients) return;
      _dayController.jumpToItem(_day - 1);
    });
  }

  @override
  void dispose() {
    _yearController.dispose();
    _monthController.dispose();
    _dayController.dispose();
    super.dispose();
  }

  Widget _wheel({
    required FixedExtentScrollController controller,
    required int count,
    required String Function(int) label,
    required ValueChanged<int> onChanged,
  }) {
    final style = Theme.of(context).textTheme.titleMedium;
    return CupertinoPicker(
      itemExtent: 40,
      scrollController: controller,
      onSelectedItemChanged: onChanged,
      children: [
        for (var i = 0; i < count; i++)
          Center(child: Text(label(i), style: style)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          flex: 4,
          child: _wheel(
            controller: _yearController,
            count: widget.maximumYear - widget.minimumYear + 1,
            label: (index) => '${widget.minimumYear + index}年',
            onChanged: _setYear,
          ),
        ),
        Expanded(
          flex: 3,
          child: _wheel(
            controller: _monthController,
            count: 12,
            label: (index) => '${index + 1}月',
            onChanged: _setMonth,
          ),
        ),
        Expanded(
          flex: 3,
          child: _wheel(
            controller: _dayController,
            count: _daysInMonth(_year, _month),
            label: (index) => '${index + 1}日',
            onChanged: _setDay,
          ),
        ),
      ],
    );
  }
}

String _timeLabel(DateTime at) {
  final hour = at.hour.toString().padLeft(2, '0');
  final minute = at.minute.toString().padLeft(2, '0');
  return '$hour:$minute';
}
