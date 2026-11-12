import 'package:flutter/material.dart';

import '../../application/usecases/claim_account.dart';
import '../../core/money.dart';
import '../../domain/model/draft.dart';
import 'account_visuals.dart';

typedef NewAccount = ({String name, AccountType type, int cents});

/// 录入一个只有余额、还没在账单里出现过的账户。取消返回 null。
Future<NewAccount?> showAddAccountDialog(BuildContext context) {
  return showDialog<NewAccount>(
    context: context,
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
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _balanceController = TextEditingController();
  AccountType _type = AccountType.wechatWallet;

  @override
  void dispose() {
    _nameController.dispose();
    _balanceController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('添加账户'),
      content: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextFormField(
                controller: _nameController,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: '账户名称',
                  hintText: '例如 零钱通',
                ),
                validator: (value) =>
                    (value ?? '').trim().isEmpty ? '请输入账户名称' : null,
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<AccountType>(
                initialValue: _type,
                isExpanded: true,
                decoration: const InputDecoration(labelText: '账户类型'),
                items: [
                  for (final type in AccountType.values)
                    DropdownMenuItem(
                      value: type,
                      child: Text(accountTypeLabel(type)),
                    ),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => _type = value);
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _balanceController,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                  signed: true,
                ),
                decoration: const InputDecoration(
                  labelText: '当前余额（元）',
                  hintText: '例如 1234.56',
                ),
                validator: (value) => Money.tryParse(value ?? '') == null
                    ? '请输入有效金额，例如 1234.56'
                    : null,
              ),
              const SizedBox(height: 12),
              Text(
                '名称尽量与账单里的支付方式一致，例如「零钱」「零钱通」'
                '「招商银行储蓄卡(1234)」，否则之后导入可能识别成两个账户。'
                '已经分成两个账户时，可以用「合并」把它们并回来。',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () {
            if (!(_formKey.currentState?.validate() ?? false)) return;
            final money = Money.tryParse(_balanceController.text);
            if (money == null) return;
            Navigator.of(context).pop((
              name: _nameController.text.trim(),
              type: _type,
              cents: money.cents,
            ));
          },
          child: const Text('添加'),
        ),
      ],
    );
  }
}
