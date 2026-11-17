import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/account_prefs.dart';
import '../../domain/app_defaults.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/parser/page_extension.dart';
import '../theme/ledger_theme.dart';
import 'ledger_glass_card.dart';

/// 设置里的「按应用设置默认账户」：没识别到账户的流水先按这里的账户显示，
/// 用户读过之后才落账户锁并计入余额。
final class AppDefaultsCard extends StatefulWidget {
  const AppDefaultsCard({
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
  State<AppDefaultsCard> createState() => _AppDefaultsCardState();
}

class _AppDefaultsCardState extends State<AppDefaultsCard> {
  Map<String, String> _defaults = const {};
  bool _busy = false;
  bool _expanded = false;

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
    final colors = theme.colorScheme;
    final entries = appDefaultEntries(widget.extensions);
    final accounts = widget.session.view.accounts.toList()
      ..sort((a, b) => a.displayName.compareTo(b.displayName));
    final accountById = {for (final account in accounts) account.id: account};

    return LedgerGlassCard(
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            borderRadius: context.ledgerShapes.chipRadius,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
              child: Row(
                children: [
                  Icon(Icons.apps_outlined, size: 20, color: colors.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '按应用设置默认账户',
                          style: theme.settingsCardTitle,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '未识别账户的流水先记到这里。',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.settingsCaption,
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    _expanded ? Icons.expand_less : Icons.expand_more,
                    color: colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: 4),
                ],
              ),
            ),
          ),
          if (_expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Column(
                children: [
                  if (_busy) const LinearProgressIndicator(minHeight: 2),
                  for (final entry in entries)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text(entry.label, style: theme.settingsItemTitle),
                      subtitle: Text(
                        entry.packages.join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.settingsCaption,
                      ),
                      trailing: PopupMenuButton<String>(
                        key: ValueKey('app-default-${entry.key}'),
                        tooltip: '选择默认账户',
                        enabled: !_busy,
                        constraints: const BoxConstraints(
                          minWidth: 200,
                          maxWidth: 320,
                          maxHeight: accountMenuMaxHeight,
                        ),
                        onSelected: (value) =>
                            _setDefault(entry, value.isEmpty ? null : value),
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
                                selected: _defaults[entry.key] == account.id,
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
