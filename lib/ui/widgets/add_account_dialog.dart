import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/draft.dart';
import '../theme/page_themes.dart';
import 'account_visuals.dart';

/// 账户页底部「添加」的两种对象：
/// - 待收：只建一个可复用的代收对象，钱还没借出去；
/// - 待还：直接建一个负债账户（信用卡 / 花呗 / 他人垫付）。
enum AddAccountKind { receivable, payable }

/// 添加账户弹层收集到的内容。待收只有名称与备注；
/// 待还带负债类型和欠款金额（正数），由调用方写成负的期初余额。
final class AddAccountInput {
  const AddAccountInput._({
    required this.kind,
    required this.name,
    this.note = '',
    this.type,
    this.cents = 0,
  });

  const AddAccountInput.receivable({required String name, String note = ''})
    : this._(kind: AddAccountKind.receivable, name: name, note: note);

  const AddAccountInput.payable({
    required String name,
    required AccountType type,
    required int cents,
  }) : this._(
         kind: AddAccountKind.payable,
         name: name,
         type: type,
         cents: cents,
       );

  final AddAccountKind kind;
  final String name;
  final String note;
  final AccountType? type;

  /// 待还的欠款金额（正数）；待收为 0。
  final int cents;

  bool get isReceivable => kind == AddAccountKind.receivable;
}

/// 录入一个待收对象或信贷账户。取消返回 null。
Future<AddAccountInput?> showAddAccountDialog(BuildContext context) {
  return showLedgerModalBottomSheet<AddAccountInput>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => const _AddAccountDialog(),
  );
}

class _AddAccountDialog extends StatefulWidget {
  const _AddAccountDialog();

  @override
  State<_AddAccountDialog> createState() => _AddAccountDialogState();
}

class _AddAccountDialogState extends State<_AddAccountDialog> {
  /// 只有负债类型会落到「待还」：信用卡、花呗、他人垫付。
  static const _payableTypes = [
    AccountType.creditCard,
    AccountType.huabei,
    AccountType.othersAdvance,
  ];

  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _noteController = TextEditingController();
  final _amountController = TextEditingController();
  AddAccountKind _kind = AddAccountKind.receivable;
  AccountType _type = AccountType.creditCard;

  bool get _payable => _kind == AddAccountKind.payable;

  @override
  void dispose() {
    _nameController.dispose();
    _noteController.dispose();
    _amountController.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final name = _nameController.text.trim();
    if (!_payable) {
      Navigator.of(
        context,
      ).pop(AddAccountInput.receivable(name: name, note: _noteController.text));
      return;
    }
    final money = Money.tryParse(_amountController.text);
    if (money == null || money.cents <= 0) return;
    Navigator.of(
      context,
    ).pop(AddAccountInput.payable(name: name, type: _type, cents: money.cents));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.86,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 12, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text('添加账户', style: theme.textTheme.titleLarge),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    tooltip: '关闭',
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                child: Form(
                  key: _formKey,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SegmentedButton<AddAccountKind>(
                        key: const ValueKey('add-account-kind'),
                        segments: const [
                          ButtonSegment(
                            value: AddAccountKind.receivable,
                            icon: Icon(Icons.badge_outlined),
                            label: Text('待收对象'),
                          ),
                          ButtonSegment(
                            value: AddAccountKind.payable,
                            icon: Icon(Icons.credit_card),
                            label: Text('信贷账户'),
                          ),
                        ],
                        selected: {_kind},
                        onSelectionChanged: (values) =>
                            setState(() => _kind = values.single),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        _payable
                            ? '建一个负债账户，欠款会出现在「待还」里。'
                            : '只建一个代收对象，之后在对象详情里记借出与垫付。',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 16),
                      TextFormField(
                        controller: _nameController,
                        autofocus: true,
                        textInputAction: _payable
                            ? TextInputAction.next
                            : TextInputAction.done,
                        decoration: InputDecoration(
                          labelText: _payable ? '账户名称' : '对象名称',
                          hintText: _payable ? '例如 招行信用卡' : '例如 示例公司',
                          helperText: _payable
                              ? '与账单里的支付方式一致，导入时才不会多出一个账户'
                              : '之后在待收里按这个名字汇总',
                        ),
                        validator: (value) =>
                            (value ?? '').trim().isEmpty ? '请输入名称' : null,
                        onFieldSubmitted: (_) {
                          if (!_payable) _submit();
                        },
                      ),
                      if (_payable) ...[
                        const SizedBox(height: 16),
                        Text('负债类型', style: theme.textTheme.titleSmall),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final type in _payableTypes)
                              ChoiceChip(
                                avatar: Icon(accountIconOf(type), size: 18),
                                label: Text(accountTypeLabel(type)),
                                selected: _type == type,
                                onSelected: (_) => setState(() => _type = type),
                              ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        TextFormField(
                          controller: _amountController,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          textInputAction: TextInputAction.done,
                          decoration: const InputDecoration(
                            labelText: '当前欠款（元）',
                            hintText: '填正数，例如 1234.56',
                            prefixText: '¥ ',
                          ),
                          validator: (value) {
                            final money = Money.tryParse(value ?? '');
                            return money == null || money.cents <= 0
                                ? '请输入大于 0 的欠款金额'
                                : null;
                          },
                          onFieldSubmitted: (_) => _submit(),
                        ),
                      ] else ...[
                        const SizedBox(height: 16),
                        TextFormField(
                          controller: _noteController,
                          textInputAction: TextInputAction.done,
                          decoration: const InputDecoration(
                            labelText: '别称 / 备注（可选）',
                            hintText: '用来帮助搜索',
                          ),
                          onFieldSubmitted: (_) => _submit(),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              child: Row(
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('取消'),
                  ),
                  const Spacer(),
                  FilledButton(
                    key: const ValueKey('add-account-submit'),
                    onPressed: _submit,
                    child: Text(_payable ? '添加账户' : '添加对象'),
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
