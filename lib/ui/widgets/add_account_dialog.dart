import 'package:flutter/material.dart';

import '../../application/usecases/claim_account.dart';
import '../../core/money.dart';
import '../../domain/model/draft.dart';
import '../theme/page_themes.dart';
import 'account_visuals.dart';

typedef NewAccount = ({String name, AccountType type, int cents});

/// 录入一个只有余额、还没在账单里出现过的账户。取消返回 null。
Future<NewAccount?> showAddAccountDialog(BuildContext context) {
  return showLedgerModalBottomSheet<NewAccount>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => const _AddAccountDialog(),
  );
}

/// 弹窗录入新账户并写入账本。取消返回 null，成功返回账户名称。
Future<String?> addAccountWithDialog(
  BuildContext context, {
  required ClaimAccountUseCase claim,
}) async {
  final result = await showAddAccountDialog(context);
  if (result == null) return null;
  await claim(
    name: result.name,
    type: result.type,
    openingBalanceCents: result.cents,
  );
  return result.name;
}

class _AddAccountDialog extends StatefulWidget {
  const _AddAccountDialog();

  @override
  State<_AddAccountDialog> createState() => _AddAccountDialogState();
}

class _AddAccountDialogState extends State<_AddAccountDialog> {
  static const _preferredTypes = [
    AccountType.wechatWallet,
    AccountType.alipayWallet,
    AccountType.bankCard,
    AccountType.cash,
    AccountType.savingsPouch,
    AccountType.creditCard,
    AccountType.huabei,
    AccountType.othersAdvance,
    AccountType.investment,
    AccountType.jdWallet,
    AccountType.meituanWallet,
    AccountType.douyinWallet,
    AccountType.other,
  ];

  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _balanceController = TextEditingController();
  AccountType _type = AccountType.wechatWallet;

  String get _balanceHint => switch (_type) {
    AccountType.creditCard ||
    AccountType.huabei ||
    AccountType.othersAdvance => '欠款填负数，例如 -1234.56',
    _ => '只填当前余额，之后的流水会自动加减',
  };

  @override
  void dispose() {
    _nameController.dispose();
    _balanceController.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final money = Money.tryParse(_balanceController.text);
    if (money == null) return;
    Navigator.of(
      context,
    ).pop((name: _nameController.text.trim(), type: _type, cents: money.cents));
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
                      TextFormField(
                        controller: _nameController,
                        autofocus: true,
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(
                          labelText: '账户名称',
                          hintText: '例如 零钱通',
                          helperText: '与账单里的支付方式一致，导入时才不会多出一个账户',
                        ),
                        validator: (value) =>
                            (value ?? '').trim().isEmpty ? '请输入账户名称' : null,
                      ),
                      const SizedBox(height: 16),
                      Text('账户类型', style: theme.textTheme.titleSmall),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final type in [
                            ..._preferredTypes,
                            ...AccountType.values.where(
                              (type) => !_preferredTypes.contains(type),
                            ),
                          ])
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
                        controller: _balanceController,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                          signed: true,
                        ),
                        textInputAction: TextInputAction.done,
                        decoration: const InputDecoration(
                          labelText: '当前余额（元）',
                          hintText: '例如 1234.56',
                        ),
                        validator: (value) =>
                            Money.tryParse(value ?? '') == null
                            ? '请输入有效金额，例如 1234.56'
                            : null,
                        onFieldSubmitted: (_) => _submit(),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _balanceHint,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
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
                  FilledButton(onPressed: _submit, child: const Text('添加')),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
