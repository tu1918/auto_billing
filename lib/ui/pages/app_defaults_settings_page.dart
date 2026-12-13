import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/account_prefs.dart';
import '../../domain/app_defaults.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/parser/page_extension.dart';
import '../theme/ledger_theme.dart';
import '../widgets/ledger_app_bar.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/ledger_list_tile.dart';
import '../widgets/ledger_dropdown.dart';

/// 按应用设置默认账户：未识别到账户时先按这里的账户展示待确认流水。
final class AppDefaultsSettingsPage extends StatefulWidget {
  const AppDefaultsSettingsPage({
    super.key,
    required this.session,
    required this.prefs,
    this.extensions = const [],
    this.onChanged,
  });

  final LedgerSession session;
  final AccountPrefsUseCase prefs;
  final List<PageExtension> extensions;
  final VoidCallback? onChanged;

  @override
  State<AppDefaultsSettingsPage> createState() =>
      _AppDefaultsSettingsPageState();
}

class _AppDefaultsSettingsPageState extends State<AppDefaultsSettingsPage> {
  Map<String, String> _defaults = const {};
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final defaults = await widget.prefs.loadAppDefaults();
    if (mounted) setState(() => _defaults = defaults);
  }

  Future<void> _setDefault(AppDefaultEntry entry, String? accountId) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final defaults = await widget.prefs.setAppDefault(entry.key, accountId);
      await widget.session.setAppDefaults(defaults);
      if (!mounted) return;
      setState(() => _defaults = defaults);
      widget.onChanged?.call();
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              accountId == null
                  ? '「${entry.label}」恢复内置默认账户'
                  : '「${entry.label}」的默认账户已更新',
            ),
          ),
        );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('保存默认账户失败：$error')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final spacing = context.ledgerSpacing;
    final entries = appDefaultEntries(widget.extensions);
    final accounts = widget.session.view.accounts.toList()
      ..sort((a, b) => a.displayName.compareTo(b.displayName));
    final accountById = {for (final account in accounts) account.id: account};

    return Scaffold(
      appBar: const LedgerAppBar(title: Text('按应用设置默认账户')),
      body: ListView(
        key: const ValueKey('app-defaults-settings-list'),
        padding: EdgeInsets.fromLTRB(
          spacing.pagePadding,
          8,
          spacing.pagePadding,
          32,
        ),
        children: [
          LedgerGlassCard(
            child: entries.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      '暂无可配置应用。',
                      style: theme.settingsCaption,
                      textAlign: TextAlign.center,
                    ),
                  )
                : Column(
                    children: [
                      if (_busy) const LinearProgressIndicator(minHeight: 2),
                      for (final entry in entries) ...[
                        LedgerListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                          ),
                          dense: true,
                          title: Text(
                            entry.label,
                            style: theme.settingsItemTitle,
                          ),
                          trailing: LedgerPopupMenu<String>(
                            key: ValueKey('app-default-${entry.key}'),
                            tooltip: '选择默认账户',
                            enabled: !_busy,
                            onSelected: (value) => _setDefault(
                              entry,
                              value.isEmpty ? null : value,
                            ),
                            itemBuilder: (context) => [
                              PopupMenuItem(
                                value: '',
                                child: _accountMenuItem(
                                  theme,
                                  selected: !_defaults.containsKey(entry.key),
                                  label: '使用内置默认（${entry.builtinAccount}）',
                                ),
                              ),
                              for (final account in accounts)
                                PopupMenuItem(
                                  value: account.id,
                                  child: _accountMenuItem(
                                    theme,
                                    selected:
                                        _defaults[entry.key] == account.id,
                                    label: account.displayName,
                                    trailing: account.claimed
                                        ? null
                                        : Text(
                                            '未注册',
                                            style: theme.settingsCaption,
                                          ),
                                  ),
                                ),
                            ],
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  _accountLabelOf(
                                    entry,
                                    _defaults[entry.key],
                                    accountById,
                                  ),
                                  style: theme.settingsItemTitle,
                                ),
                                const SizedBox(width: 2),
                                const Icon(Icons.arrow_drop_down, size: 20),
                              ],
                            ),
                          ),
                        ),
                        if (entry != entries.last) const Divider(height: 1),
                      ],
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _accountMenuItem(
    ThemeData theme, {
    required bool selected,
    required String label,
    Widget? trailing,
  }) {
    return Row(
      children: [
        SizedBox(
          width: 24,
          child: selected ? const Icon(Icons.check, size: 18) : null,
        ),
        Expanded(child: Text(label)),
        ?trailing,
      ],
    );
  }
}

String _accountLabelOf(
  AppDefaultEntry entry,
  String? configuredId,
  Map<String, Account> accountById,
) {
  if (configuredId == null || configuredId.isEmpty) {
    return '内置：${entry.builtinAccount}';
  }
  return accountById[configuredId]?.displayName ??
      configuredId.replaceFirst('acct:', '');
}
