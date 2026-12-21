// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../widgets/ledger_app_bar.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/ledger_list_tile.dart';

/// 「我的」：把原来散在托盘与设置里的管理入口收拢到一页。
final class MyPage extends StatelessWidget {
  const MyPage({
    super.key,
    required this.onOpenPlans,
    required this.onOpenDebts,
    required this.onOpenRecurring,
    required this.onOpenAccounts,
    required this.onOpenSettings,
    this.showAccounts = true,
  });

  final VoidCallback onOpenPlans;
  final VoidCallback onOpenDebts;
  final VoidCallback onOpenRecurring;
  final VoidCallback onOpenAccounts;
  final VoidCallback onOpenSettings;
  final bool showAccounts;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget entry({
      required Key key,
      required IconData icon,
      required String title,
      required String subtitle,
      required VoidCallback onTap,
    }) => LedgerListTile(
      key: key,
      leading: Icon(icon, color: theme.colorScheme.primary),
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.chevron_right),
      onTap: onTap,
    );
    final entries = <Widget>[
      entry(
        key: const ValueKey('my-plans'),
        icon: Icons.assignment_outlined,
        title: '计划管理',
        subtitle: '收入计划、支出计划分开管理',
        onTap: onOpenPlans,
      ),
      entry(
        key: const ValueKey('my-debts'),
        icon: Icons.handshake_outlined,
        title: '债务往来',
        subtitle: '往来对象，按债权 / 债务 / 无债切换',
        onTap: onOpenDebts,
      ),
      entry(
        key: const ValueKey('my-recurring'),
        icon: Icons.event_repeat_outlined,
        title: '周期管理',
        subtitle: '工资、房租、订阅等重复收支',
        onTap: onOpenRecurring,
      ),
      if (showAccounts)
        entry(
          key: const ValueKey('my-accounts'),
          icon: Icons.account_balance_wallet_outlined,
          title: '账户管理',
          subtitle: '总资产、账户与待补回',
          onTap: onOpenAccounts,
        ),
      entry(
        key: const ValueKey('my-settings'),
        icon: Icons.settings_outlined,
        title: '设置',
        subtitle: '外观、自动记账、数据与隐私',
        onTap: onOpenSettings,
      ),
    ];
    return Scaffold(
      key: const ValueKey('my-page'),
      appBar: const LedgerAppBar(title: Text('我的')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 40),
        children: [
          Text(
            '管理计划、往来对象与周期；每一页右上角的「更多操作」可以把这一页加入常驻托盘。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          LedgerGlassCard(
            child: Column(
              children: [
                for (final (index, tile) in entries.indexed) ...[
                  if (index > 0)
                    Divider(
                      height: 1,
                      indent: 18,
                      endIndent: 14,
                      color: theme.colorScheme.outlineVariant.withValues(
                        alpha: 0.4,
                      ),
                    ),
                  tile,
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
