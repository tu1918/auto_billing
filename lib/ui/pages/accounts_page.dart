import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/claim_account.dart';
import '../../core/money.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';

final class AccountsPage extends StatefulWidget {
  const AccountsPage({
    super.key,
    required this.session,
    required this.claim,
  });

  final LedgerSession session;
  final ClaimAccountUseCase claim;

  @override
  State<AccountsPage> createState() => _AccountsPageState();
}

class _AccountsPageState extends State<AccountsPage> {
  bool _busy = false;
  String? _error;

  Future<void> _claim(Account account) async {
    final cents = await showDialog<int>(
      context: context,
      builder: (context) => _ClaimDialog(account: account),
    );
    if (cents == null || !mounted) return;

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.claim(
        accountId: account.id,
        name: account.displayName,
        type: account.type,
        openingBalanceCents: cents,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已更新「${account.displayName}」的期初余额')),
      );
    } catch (error) {
      if (mounted) setState(() => _error = '更新期初余额失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final view = widget.session.view;
    final unclaimed = view.accounts.where((account) => !account.claimed).toList()
      ..sort(_byName);
    final claimed = view.accounts.where((account) => account.claimed).toList()
      ..sort(_byName);

    return Scaffold(
      appBar: AppBar(title: const Text('账户认领')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          if (_busy) const LinearProgressIndicator(),
          if (_error != null) ...[
            _ErrorCard(message: _error!),
            const SizedBox(height: 12),
          ],
          if (view.accounts.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(20),
                child: Text('还没有账户。先在首页导入账单，账户会自动出现在这里。'),
              ),
            ),
          if (unclaimed.isNotEmpty) ...[
            const _SectionHeader(
              title: '待认领',
              caption: '设好期初余额后才会计入总资产',
            ),
            const SizedBox(height: 8),
            for (final account in unclaimed) _accountTile(account),
          ],
          if (claimed.isNotEmpty) ...[
            const SizedBox(height: 8),
            const _SectionHeader(
              title: '已认领',
              caption: '「调整」会以此刻为新的期初时刻重设余额',
            ),
            const SizedBox(height: 8),
            for (final account in claimed) _accountTile(account),
          ],
        ],
      ),
    );
  }

  int _byName(Account a, Account b) => a.displayName.compareTo(b.displayName);

  Widget _accountTile(Account account) => Card(
        margin: const EdgeInsets.only(bottom: 8),
        child: ListTile(
          leading: CircleAvatar(
            child: Icon(_iconOf(account.type)),
          ),
          title: Text(account.displayName),
          subtitle: Text(
            _subtitle(account),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          isThreeLine: true,
          trailing: _busy
              ? const SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : TextButton(
                  onPressed: () => _claim(account),
                  child: Text(account.claimed ? '调整' : '认领'),
                ),
        ),
      );

  String _subtitle(Account account) {
    final type = _typeLabel(account.type);
    final balance = widget.session.view.balancesCents[account.id] ?? 0;
    final amount = Money(account.isLiability ? balance.abs() : balance);

    if (account.isLiability) {
      final label = balance <= 0
          ? '负债 ¥ ${Money(balance.abs())}'
          : '余额 ¥ ${Money(balance)}';
      return account.claimed
          ? '$type · $label · 不计入总资产'
          : '$type · 未认领 · 按流水 $label';
    }
    if (!account.claimed) {
      return '$type · 未认领 · 按流水 ¥ $amount（未设期初）';
    }
    if (account.isInvestment) {
      return '$type · 已认领 · 余额 ¥ $amount（净投入口径，不是市值）';
    }
    return '$type · 已认领 · 余额 ¥ $amount';
  }

  String _typeLabel(AccountType type) => switch (type) {
        AccountType.wechatWallet => '微信零钱',
        AccountType.alipayWallet => '支付宝余额',
        AccountType.bankCard => '银行卡',
        AccountType.creditCard => '信用卡',
        AccountType.huabei => '花呗',
        AccountType.investment => '理财',
        AccountType.savingsPouch => '小荷包',
        AccountType.cash => '现金',
        AccountType.other => '其他',
      };

  IconData _iconOf(AccountType type) => switch (type) {
        AccountType.wechatWallet || AccountType.alipayWallet =>
          Icons.account_balance_wallet_outlined,
        AccountType.bankCard => Icons.credit_card_outlined,
        AccountType.creditCard || AccountType.huabei =>
          Icons.credit_score_outlined,
        AccountType.investment => Icons.trending_up,
        AccountType.savingsPouch => Icons.savings_outlined,
        AccountType.cash => Icons.payments_outlined,
        AccountType.other => Icons.account_balance_outlined,
      };
}

class _ClaimDialog extends StatefulWidget {
  const _ClaimDialog({required this.account});

  final Account account;

  @override
  State<_ClaimDialog> createState() => _ClaimDialogState();
}

class _ClaimDialogState extends State<_ClaimDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _controller = TextEditingController(
    text: widget.account.claimed
        ? Money(widget.account.openingBalanceCents).toString()
        : '',
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final account = widget.account;
    return AlertDialog(
      title: Text(
        account.claimed
            ? '调整「${account.displayName}」的期初'
            : '认领「${account.displayName}」',
      ),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextFormField(
              controller: _controller,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
                signed: true,
              ),
              decoration: InputDecoration(
                labelText: account.isLiability ? '当前欠款（元）' : '当前余额（元）',
                hintText: '例如 1234.56',
              ),
              validator: (value) => Money.tryParse(value ?? '') == null
                  ? '请输入有效金额，例如 1234.56'
                  : null,
            ),
            const SizedBox(height: 12),
            Text(
              account.isLiability
                  ? '负债填负数，例如欠 1000 元填 -1000。花呗和信用卡不计入总资产。'
                  : '填写此刻该账户的实际余额。之前导入的流水已经包含在这个数里，不会再重复计入。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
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
            final money = Money.tryParse(_controller.text);
            if (money == null) return;
            Navigator.of(context).pop(money.cents);
          },
          child: Text(account.claimed ? '保存' : '认领'),
        ),
      ],
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, required this.caption});

  final String title;
  final String caption;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: theme.textTheme.titleMedium),
        const SizedBox(height: 2),
        Text(caption, style: theme.textTheme.bodySmall),
      ],
    );
  }
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      color: colors.errorContainer,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Icon(Icons.error_outline, color: colors.onErrorContainer),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                message,
                style: TextStyle(color: colors.onErrorContainer),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
