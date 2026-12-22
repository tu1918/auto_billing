// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../theme/brand_colors.dart';
import '../theme/ledger_theme.dart';
import '../widgets/ledger_app_bar.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/ledger_list_tile.dart';
import '../widgets/settings_badge_icon.dart';

/// 「我的」：账本管理与应用设置的入口页。
///
/// 版式沿用设置页：同组入口共用一张圆角卡片，单独成项的入口用药丸卡片；
/// 每行只保留图标块、标题与 chevron，不放多余的说明文本。
final class MyPage extends StatelessWidget {
  const MyPage({
    super.key,
    required this.onOpenIncome,
    required this.onOpenAllocation,
    required this.onOpenDebts,
    required this.onOpenAccounts,
    required this.onOpenSettings,
    this.showAccounts = true,
  });

  final VoidCallback onOpenIncome;
  final VoidCallback onOpenAllocation;
  final VoidCallback onOpenDebts;
  final VoidCallback onOpenAccounts;
  final VoidCallback onOpenSettings;
  final bool showAccounts;

  Widget _entry(
    BuildContext context, {
    required Key key,
    required IconData icon,
    required Color color,
    required String title,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    return LedgerListTile(
      key: key,
      leading: SettingsBadgeIcon(icon, color),
      title: Text(title, style: theme.settingsCardTitle),
      trailing: const Icon(Icons.chevron_right),
      dense: true,
      onTap: onTap,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final spacing = context.ledgerSpacing;
    final entries = <Widget>[
      _entry(
        context,
        key: const ValueKey('my-income'),
        icon: Icons.trending_up_outlined,
        color: SettingsIconColors.teal,
        title: '收入',
        onTap: onOpenIncome,
      ),
      _entry(
        context,
        key: const ValueKey('my-allocation'),
        icon: Icons.pie_chart_outline,
        color: SettingsIconColors.purple,
        title: '分配',
        onTap: onOpenAllocation,
      ),
      _entry(
        context,
        key: const ValueKey('my-debts'),
        icon: Icons.handshake_outlined,
        color: SettingsIconColors.orange,
        title: '债务往来',
        onTap: onOpenDebts,
      ),
      if (showAccounts)
        _entry(
          context,
          key: const ValueKey('my-accounts'),
          icon: Icons.account_balance_wallet_outlined,
          color: SettingsIconColors.blue,
          title: '账户管理',
          onTap: onOpenAccounts,
        ),
    ];
    final ledgerRows = <Widget>[];
    for (final (index, entry) in entries.indexed) {
      if (index > 0) {
        ledgerRows.add(
          Divider(
            height: 1,
            indent: 72,
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
          ),
        );
      }
      ledgerRows.add(entry);
    }
    return Scaffold(
      key: const ValueKey('my-page'),
      appBar: const LedgerAppBar(title: Text('我的')),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          spacing.pagePadding,
          8,
          spacing.pagePadding,
          40,
        ),
        children: [
          const _MySectionHeader('账本'),
          LedgerGlassCard(child: Column(children: ledgerRows)),
          const _MySectionHeader('应用'),
          LedgerGlassCard(
            pill: true,
            child: _entry(
              context,
              key: const ValueKey('my-settings'),
              icon: Icons.settings_outlined,
              color: SettingsIconColors.gray,
              title: '设置',
              onTap: onOpenSettings,
            ),
          ),
        ],
      ),
    );
  }
}

class _MySectionHeader extends StatelessWidget {
  const _MySectionHeader(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
      child: Text(title, style: theme.settingsSection),
    );
  }
}
