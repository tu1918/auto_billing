import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/ledger_view.dart';

final class HomePage extends StatelessWidget {
  const HomePage({
    super.key,
    required this.view,
    required this.opCount,
    required this.dataDirectory,
    this.onImport,
    this.onManageAccounts,
  });

  final LedgerView view;
  final int opCount;
  final String dataDirectory;
  final VoidCallback? onImport;
  final VoidCallback? onManageAccounts;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('流水账本'),
        actions: [
          if (onManageAccounts != null)
            IconButton(
              onPressed: onManageAccounts,
              tooltip: '账户认领',
              icon: const Icon(Icons.account_balance_wallet_outlined),
            ),
          if (onImport != null)
            IconButton(
              onPressed: onImport,
              tooltip: '导入账单',
              icon: const Icon(Icons.file_download_outlined),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          _AssetsCard(view: view),
          const SizedBox(height: 16),
          if (view.accounts.isEmpty)
            _EmptyAccountsCard(onImport: onImport)
          else
            _AccountsCard(
              view: view,
              onManageAccounts: onManageAccounts,
            ),
          const SizedBox(height: 24),
          Text('op 记录 $opCount 条', style: theme.textTheme.labelMedium),
          const SizedBox(height: 8),
          Text('数据目录', style: theme.textTheme.labelMedium),
          SelectableText(
            dataDirectory,
            style: theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
          ),
        ],
      ),
    );
  }
}

class _AssetsCard extends StatelessWidget {
  const _AssetsCard({required this.view});

  final LedgerView view;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('总资产', style: theme.textTheme.labelLarge),
            const SizedBox(height: 8),
            Text(
              '¥ ${Money(view.assetsCents)}',
              style: theme.textTheme.headlineMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              '只算认领过的现金、银行卡、理财与小荷包；花呗和信用卡是负债，不计入。',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyAccountsCard extends StatelessWidget {
  const _EmptyAccountsCard({required this.onImport});

  final VoidCallback? onImport;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('账本已就绪', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(
              '当前设备上还没有账户和流水。可以先导入微信/支付宝账单：'
              '在 App 里申请导出并发送到你的邮箱，再把邮箱配置进来。',
              style: theme.textTheme.bodyMedium,
            ),
            if (onImport != null) ...[
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: onImport,
                icon: const Icon(Icons.file_download_outlined),
                label: const Text('导入账单'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _AccountsCard extends StatelessWidget {
  const _AccountsCard({required this.view, required this.onManageAccounts});

  final LedgerView view;
  final VoidCallback? onManageAccounts;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final unclaimed =
        view.accounts.where((account) => !account.claimed).length;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (final account in view.accounts)
            ListTile(
              title: Text(account.displayName),
              subtitle: Text(_subtitle(account)),
              trailing: Text(
                _balance(account),
                style: theme.textTheme.titleMedium,
              ),
              onTap: !account.claimed ? onManageAccounts : null,
            ),
          if (unclaimed > 0 && onManageAccounts != null)
            ListTile(
              leading: const Icon(Icons.verified_user_outlined),
              title: Text('$unclaimed 个账户待认领'),
              subtitle: const Text('设好期初余额后才会计入总资产'),
              trailing: const Icon(Icons.chevron_right),
              onTap: onManageAccounts,
            ),
          if (view.txns.isNotEmpty)
            ListTile(
              dense: true,
              title: const Text('流水'),
              trailing: Text('${view.txns.length} 笔'),
            ),
        ],
      ),
    );
  }

  String _balance(Account account) {
    final cents = view.balancesCents[account.id] ?? 0;
    if (account.isLiability) {
      return cents <= 0
          ? '负债 ¥ ${Money(cents.abs())}'
          : '余额 ¥ ${Money(cents)}';
    }
    return '¥ ${Money(cents)}';
  }

  String _subtitle(Account account) {
    if (account.isLiability) {
      return account.claimed ? '负债 · 不计入总资产' : '未认领 · 不计入总资产';
    }
    if (!account.claimed) return '未认领 · 不计入总资产';
    if (account.isInvestment) return '净投入口径，不是市值';
    return '已认领';
  }
}
