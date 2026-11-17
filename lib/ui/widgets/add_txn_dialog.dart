import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/category.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../theme/ledger_theme.dart';
import 'account_visuals.dart';
import 'category_grid.dart';
import 'party_picker.dart';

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
    this.reimbursableParty,
    this.reimbursablePartyIsNew = false,
    this.transfer,
  });

  final String accountHint;
  final int amountCents;
  final FlowKind flow;
  final Direction direction;
  final DateTime occurredAt;
  final String description;

  /// 手动选择的一级或二级类目；未选为 null。
  final String? categoryId;

  /// 这笔支出要不要记成待收垫付，以及向谁收回。
  final String? reimbursableParty;
  final bool reimbursablePartyIsNew;

  /// 同一笔操作里附带记录的资金转移。
  final ManualTransferInput? transfer;
}

Future<ManualTxnInput?> showAddTxnDialog(
  BuildContext context, {
  required LedgerView view,
  required DateTime now,
  bool autoFocusAmount = false,
}) {
  return showModalBottomSheet<ManualTxnInput>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) =>
        _AddTxnDialog(view: view, now: now, autoFocusAmount: autoFocusAmount),
  );
}

class _AddTxnDialog extends StatefulWidget {
  const _AddTxnDialog({
    required this.view,
    required this.now,
    this.autoFocusAmount = false,
  });

  final LedgerView view;
  final DateTime now;
  final bool autoFocusAmount;

  @override
  State<_AddTxnDialog> createState() => _AddTxnDialogState();
}

class _AddTxnDialogState extends State<_AddTxnDialog> {
  static const _newAccount = '__new__';

  final _formKey = GlobalKey<FormState>();
  final _amountFocus = FocusNode();
  final _amountController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _accountController = TextEditingController();

  late final List<Account> _accounts = [...widget.view.accounts]
    ..sort((a, b) => a.displayName.compareTo(b.displayName));
  late final bool _startsWithAccount = _accounts.isNotEmpty;
  late String _accountId = _startsWithAccount
      ? _accounts.first.id
      : _newAccount;
  late DateTime _occurredAt = widget.now;
  FlowKind _flow = FlowKind.expense;
  Direction _direction = Direction.outflow;
  String? _categoryId;
  bool _reimbursable = false;
  String? _reimbursableParty;
  bool _reimbursablePartyIsNew = false;

  bool _transferNeedsRepay = false;
  late String _transferFromId;
  late String _transferToId;

  bool get _customAccount => _accountId == _newAccount;

  Account? get _selectedAccount =>
      _accounts.where((account) => account.id == _accountId).firstOrNull;

  bool get _canTransfer => _accounts.length >= 2;

  CategoryKind get _categoryKind =>
      _flow == FlowKind.income ? CategoryKind.income : CategoryKind.expense;

  String get _categoryLabel =>
      widget.view.categories.pathOf(_categoryId) ?? '未分类';

  String _dateLabel(DateTime at) {
    final today = DateTime(widget.now.year, widget.now.month, widget.now.day);
    final day = DateTime(at.year, at.month, at.day);
    if (day == today) return '今天';
    if (day == today.subtract(const Duration(days: 1))) return '昨天';
    final month = at.month.toString().padLeft(2, '0');
    final date = at.day.toString().padLeft(2, '0');
    return '${at.year}-$month-$date';
  }

  void _setFlow(FlowKind flow) {
    setState(() {
      _flow = flow;
      if (flow == FlowKind.transfer) {
        _categoryId = null;
        return;
      }
      final kind = flow == FlowKind.income
          ? CategoryKind.income
          : CategoryKind.expense;
      final selected = widget.view.categories.byId(_categoryId);
      if (selected != null && selected.kind != kind) _categoryId = null;
      if (flow != FlowKind.expense) {
        _reimbursable = false;
        _reimbursableParty = null;
        _reimbursablePartyIsNew = false;
      }
    });
  }

  Future<void> _toggleReimbursable(bool value) async {
    if (!value) {
      setState(() {
        _reimbursable = false;
        _reimbursableParty = null;
        _reimbursablePartyIsNew = false;
      });
      return;
    }
    await _pickReimbursableParty();
  }

  Future<void> _pickReimbursableParty() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final selection = await showPartyPicker(
      context,
      view: widget.view,
      initial: _reimbursableParty,
    );
    if (selection == null || !mounted) return;
    setState(() {
      _reimbursable = true;
      _reimbursableParty = selection.name;
      _reimbursablePartyIsNew = selection.isNew;
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.autoFocusAmount) {
        _amountFocus.requestFocus();
      } else {
        FocusManager.instance.primaryFocus?.unfocus();
      }
    });
    if (_accounts.isEmpty) {
      _accountController.text = '现金';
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
    return showModalBottomSheet<DateTime>(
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

  DropdownMenuItem<String> _accountMenuItem(Account account) =>
      DropdownMenuItem(
        value: account.id,
        child: Row(
          children: [
            Icon(accountIconOf(account.type), size: 18),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                account.displayName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      );

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final money = Money.tryParse(_amountController.text);
    if (money == null || money.cents <= 0) return;

    final isTransfer = _flow == FlowKind.transfer;
    if (_reimbursable &&
        (_reimbursableParty == null || _reimbursableParty!.trim().isEmpty)) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('请选择待收对象')));
      return;
    }
    final hint = isTransfer
        ? _accountHintOf(_transferToId)
        : _customAccount
        ? _accountController.text.trim()
        : _accountHintOf(_accountId);

    ManualTransferInput? transfer;
    if (isTransfer) {
      if (!_canTransfer || _transferFromId == _transferToId) return;
      transfer = ManualTransferInput(
        fromAccountHint: _accountHintOf(_transferFromId),
        toAccountHint: _accountHintOf(_transferToId),
        amountCents: money.cents,
        needsRepay: _transferNeedsRepay,
      );
    }

    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.of(context).pop(
      ManualTxnInput(
        accountHint: hint,
        amountCents: money.cents,
        flow: _flow,
        direction: _direction,
        occurredAt: _occurredAt,
        description: _descriptionController.text.trim(),
        categoryId: isTransfer ? null : _categoryId,
        reimbursableParty: _reimbursable ? _reimbursableParty : null,
        reimbursablePartyIsNew: _reimbursablePartyIsNew,
        transfer: transfer,
      ),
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
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.9,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text('记一笔', style: theme.textTheme.titleLarge),
                  ),
                  IconButton(
                    onPressed: _close,
                    tooltip: '关闭',
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Form(
                  key: _formKey,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SegmentedButton<FlowKind>(
                        showSelectedIcon: false,
                        style: const ButtonStyle(
                          visualDensity: VisualDensity.compact,
                          padding: WidgetStatePropertyAll(
                            EdgeInsets.symmetric(horizontal: 6),
                          ),
                        ),
                        segments: [
                          const ButtonSegment(
                            value: FlowKind.expense,
                            label: Text('支出'),
                          ),
                          const ButtonSegment(
                            value: FlowKind.income,
                            label: Text('收入'),
                          ),
                          const ButtonSegment(
                            value: FlowKind.excluded,
                            label: Text('不计入'),
                          ),
                          ButtonSegment(
                            value: FlowKind.transfer,
                            enabled: _canTransfer,
                            label: const Text('资金转移'),
                          ),
                        ],
                        selected: {_flow},
                        onSelectionChanged: (selection) =>
                            _setFlow(selection.first),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          ActionChip(
                            avatar: const Icon(Icons.calendar_today, size: 15),
                            label: Text(_dateLabel(_occurredAt)),
                            onPressed: _pickDate,
                          ),
                          const SizedBox(width: 8),
                          ActionChip(
                            avatar: const Icon(Icons.schedule, size: 15),
                            label: Text(_timeLabel(_occurredAt)),
                            onPressed: _pickTime,
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _amountController,
                        focusNode: _amountFocus,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        textInputAction: TextInputAction.next,
                        decoration: InputDecoration(
                          labelText: _flow == FlowKind.transfer
                              ? '转移金额（元）'
                              : '金额（元）',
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
                      ),
                      if (_flow == FlowKind.excluded) ...[
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Text('这笔钱是', style: theme.textTheme.bodySmall),
                            const SizedBox(width: 12),
                            SegmentedButton<Direction>(
                              showSelectedIcon: false,
                              segments: const [
                                ButtonSegment(
                                  value: Direction.outflow,
                                  label: Text('转出'),
                                ),
                                ButtonSegment(
                                  value: Direction.inflow,
                                  label: Text('转入'),
                                ),
                              ],
                              selected: {_direction},
                              onSelectionChanged: (selection) =>
                                  setState(() => _direction = selection.first),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '不计入收支，但余额会按方向变动。',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                      if (_flow != FlowKind.transfer) ...[
                        const SizedBox(height: 16),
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
                      ],
                      const SizedBox(height: 12),
                      if (_flow == FlowKind.transfer) ...[
                        DropdownButtonFormField<String>(
                          initialValue: _transferFromId,
                          isExpanded: true,
                          menuMaxHeight: accountMenuMaxHeight,
                          decoration: const InputDecoration(labelText: '转出账户'),
                          items: [
                            for (final account in _accounts)
                              _accountMenuItem(account),
                          ],
                          onChanged: (value) {
                            if (value == null) return;
                            setState(() => _transferFromId = value);
                          },
                          validator: (value) =>
                              value == _transferToId ? '不能与转入账户相同' : null,
                        ),
                        const SizedBox(height: 8),
                        DropdownButtonFormField<String>(
                          initialValue: _transferToId,
                          isExpanded: true,
                          menuMaxHeight: accountMenuMaxHeight,
                          decoration: const InputDecoration(labelText: '转入账户'),
                          items: [
                            for (final account in _accounts)
                              _accountMenuItem(account),
                          ],
                          onChanged: (value) {
                            if (value == null) return;
                            setState(() => _transferToId = value);
                          },
                          validator: (value) =>
                              value == _transferFromId ? '不能与转出账户相同' : null,
                        ),
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          controlAffinity: ListTileControlAffinity.leading,
                          title: const Text('需要补回'),
                          subtitle: const Text('之后要把这笔钱补回转出账户'),
                          value: _transferNeedsRepay,
                          onChanged: (value) => setState(
                            () => _transferNeedsRepay = value ?? false,
                          ),
                        ),
                        if (_transferNeedsRepay) _repayHint(theme),
                      ] else if (_accounts.isEmpty) ...[
                        TextFormField(
                          controller: _accountController,
                          decoration: const InputDecoration(
                            labelText: '账户',
                            hintText: '例如 现金、招商银行储蓄卡(1234)',
                          ),
                          validator: (value) =>
                              (value ?? '').trim().isEmpty ? '请输入账户名称' : null,
                        ),
                      ] else ...[
                        DropdownButtonFormField<String>(
                          initialValue: _accountId,
                          isExpanded: true,
                          menuMaxHeight: accountMenuMaxHeight,
                          decoration: const InputDecoration(labelText: '账户'),
                          items: [
                            for (final account in _accounts)
                              _accountMenuItem(account),
                            const DropdownMenuItem(
                              value: _newAccount,
                              child: Text('其他（手动输入）'),
                            ),
                          ],
                          onChanged: (value) {
                            if (value == null) return;
                            setState(() => _accountId = value);
                          },
                        ),
                        if (!_customAccount &&
                            _selectedAccount?.isLiability == true)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              '这笔支出会计入该账户的待还',
                              style: theme.textTheme.bodySmall,
                            ),
                          ),
                        if (_customAccount) ...[
                          const SizedBox(height: 12),
                          TextFormField(
                            controller: _accountController,
                            decoration: const InputDecoration(
                              labelText: '账户名称',
                              hintText: '例如 现金、招商银行储蓄卡(1234)',
                            ),
                            validator: (value) =>
                                (value ?? '').trim().isEmpty ? '请输入账户名称' : null,
                          ),
                        ],
                      ],
                      if (_flow == FlowKind.expense) ...[
                        CheckboxListTile(
                          key: const ValueKey('txn-reimbursable'),
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          controlAffinity: ListTileControlAffinity.leading,
                          title: const Text('待收（垫付）'),
                          subtitle: const Text('之后向对方收回；垫付期间不计个人支出'),
                          value: _reimbursable,
                          onChanged: (value) =>
                              _toggleReimbursable(value ?? false),
                        ),
                        if (_reimbursable)
                          Row(
                            children: [
                              Text('待收对象', style: theme.textTheme.bodySmall),
                              const Spacer(),
                              TextButton.icon(
                                key: const ValueKey('txn-reimbursable-party'),
                                onPressed: _pickReimbursableParty,
                                icon: const Icon(
                                  Icons.person_outline,
                                  size: 16,
                                ),
                                label: Text(_reimbursableParty ?? '选择'),
                              ),
                            ],
                          ),
                      ],
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _descriptionController,
                        textInputAction: TextInputAction.done,
                        decoration: const InputDecoration(
                          labelText: '说明（可选）',
                          hintText: '例如 午饭、朋友代付',
                        ),
                        onFieldSubmitted: (_) => _submit(),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
              child: Row(
                children: [
                  TextButton(onPressed: _close, child: const Text('取消')),
                  const Spacer(),
                  FilledButton.icon(
                    onPressed: _submit,
                    icon: const Icon(Icons.check, size: 18),
                    label: const Text('保存流水'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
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
