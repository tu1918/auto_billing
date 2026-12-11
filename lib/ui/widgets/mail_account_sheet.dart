import 'package:flutter/material.dart';

import '../../core/mail_account.dart';
import '../../core/mail_provider.dart';
import '../../ports/mailbox.dart';
import 'ledger_dropdown.dart';
import '../theme/page_themes.dart';

/// 邮箱配置编辑托盘的结果：保存了新配置，或清空了已保存的配置。
final class MailAccountSheetResult {
  const MailAccountSheetResult.saved(this.settings) : cleared = false;

  const MailAccountSheetResult.cleared() : settings = null, cleared = true;

  final MailSettings? settings;
  final bool cleared;
}

/// 从底部弹出邮箱配置托盘；返回 null 表示直接关掉没有改动。
Future<MailAccountSheetResult?> showMailAccountSheet(
  BuildContext context, {
  required MailSettings initial,
  required Future<void> Function(MailboxAccount account) verify,
  required Future<void> Function(MailSettings settings) save,
  required Future<void> Function() clear,
}) => showLedgerModalBottomSheet<MailAccountSheetResult>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (_) => _MailAccountSheet(
    initial: initial,
    verify: verify,
    save: save,
    clear: clear,
  ),
);

class _MailAccountSheet extends StatefulWidget {
  const _MailAccountSheet({
    required this.initial,
    required this.verify,
    required this.save,
    required this.clear,
  });

  final MailSettings initial;
  final Future<void> Function(MailboxAccount account) verify;
  final Future<void> Function(MailSettings settings) save;
  final Future<void> Function() clear;

  @override
  State<_MailAccountSheet> createState() => _MailAccountSheetState();
}

class _MailAccountSheetState extends State<_MailAccountSheet> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _host = TextEditingController();

  late String _providerId;
  late int _rangeDays;
  late bool _rangeCustom;
  bool _obscurePassword = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final settings = widget.initial;
    _providerId = settings.account.providerId;
    _host.text = settings.account.host;
    _email.text = settings.account.username;
    _password.text = settings.account.password;
    _rangeDays = settings.rangeDays;
    _rangeCustom = settings.rangeCustom || !settings.isPresetRange;
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _host.dispose();
    super.dispose();
  }

  void _setPresetRange(int days) {
    setState(() {
      _rangeDays = days;
      _rangeCustom = false;
    });
  }

  void _selectCustomRange() {
    setState(() => _rangeCustom = true);
  }

  void _setCustomRange(int days) {
    if (!_rangeCustom) return;
    setState(() => _rangeDays = days.clamp(1, MailSettings.maxRangeDays));
  }

  Future<void> _save() async {
    final provider = mailProviderById(_providerId);
    final account = MailboxAccount(
      providerId: provider.id,
      host: provider.isCustom ? _host.text.trim() : provider.host,
      username: _email.text.trim(),
      password: _password.text,
    );
    if (!account.isComplete) {
      setState(() => _error = '请填写完整的邮箱地址、授权码和 IMAP 服务器');
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.verify(account);
      final settings = MailSettings(
        account: account,
        rangeDays: _rangeDays.clamp(1, MailSettings.maxRangeDays),
        rangeCustom: _rangeCustom,
      );
      await widget.save(settings);
      if (!mounted) return;
      Navigator.of(context).pop(MailAccountSheetResult.saved(settings));
    } on MailFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (error) {
      if (mounted) setState(() => _error = '连接邮箱失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _clear() async {
    final confirmed = await showLedgerDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清空邮箱配置'),
        content: const Text('会删除本机保存的邮箱授权码；已获取的账单与流水不受影响。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.clear();
      if (!mounted) return;
      Navigator.of(context).pop(const MailAccountSheetResult.cleared());
    } catch (error) {
      if (mounted) setState(() => _error = '清除配置失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final provider = mailProviderById(_providerId);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('邮箱配置', style: theme.textTheme.titleLarge),
            const SizedBox(height: 4),
            Text('授权码不经过任何第三方，无泄露风险。', style: theme.textTheme.bodySmall),
            const SizedBox(height: 16),
            LedgerSelect<String>(
              initialValue: _providerId,
              decoration: const InputDecoration(labelText: '邮箱服务商'),
              items: [
                for (final preset in mailProviderPresets)
                  DropdownMenuItem(value: preset.id, child: Text(preset.label)),
              ],
              onChanged: _busy
                  ? null
                  : (value) {
                      if (value == null) return;
                      setState(() => _providerId = value);
                    },
            ),
            if (provider.isCustom) ...[
              const SizedBox(height: 12),
              TextField(
                controller: _host,
                enabled: !_busy,
                autocorrect: false,
                decoration: const InputDecoration(
                  labelText: 'IMAP 服务器',
                  hintText: 'imap.example.com',
                ),
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _email,
              enabled: !_busy,
              keyboardType: TextInputType.emailAddress,
              autocorrect: false,
              decoration: const InputDecoration(labelText: '邮箱地址'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _password,
              enabled: !_busy,
              obscureText: _obscurePassword,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: '授权码 / 应用专用密码',
                suffixIcon: IconButton(
                  tooltip: _obscurePassword ? '显示授权码' : '隐藏授权码',
                  onPressed: () =>
                      setState(() => _obscurePassword = !_obscurePassword),
                  icon: Icon(
                    _obscurePassword
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(provider.setupHint, style: theme.textTheme.bodySmall),
            const SizedBox(height: 16),
            Text('收取范围', style: theme.textTheme.labelLarge),
            const SizedBox(height: 8),
            MailRangeField(
              days: _rangeDays,
              custom: _rangeCustom,
              enabled: !_busy,
              onPreset: _setPresetRange,
              onCustom: _selectCustomRange,
              onCustomDays: _setCustomRange,
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ],
            if (_busy) ...[
              const SizedBox(height: 12),
              const LinearProgressIndicator(),
            ],
            const SizedBox(height: 20),
            Row(
              children: [
                TextButton.icon(
                  onPressed: _busy ? null : _clear,
                  style: TextButton.styleFrom(
                    foregroundColor: theme.colorScheme.error,
                  ),
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('清空配置'),
                ),
                const Spacer(),
                FilledButton(
                  onPressed: _busy ? null : _save,
                  child: Text(_busy ? '正在连接…' : '保存'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 收取范围：1 天 / 7 天 / 自定义天数。表单与编辑托盘共用。
class MailRangeField extends StatelessWidget {
  const MailRangeField({
    super.key,
    required this.days,
    required this.custom,
    required this.enabled,
    required this.onPreset,
    required this.onCustom,
    required this.onCustomDays,
  });

  final int days;
  final bool custom;
  final bool enabled;
  final ValueChanged<int> onPreset;
  final VoidCallback onCustom;
  final ValueChanged<int> onCustomDays;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final preset in MailSettings.presetRangeDays)
              ChoiceChip(
                label: Text('$preset 天'),
                selected: !custom && days == preset,
                onSelected: enabled ? (_) => onPreset(preset) : null,
              ),
            ChoiceChip(
              label: const Text('自定义'),
              selected: custom,
              onSelected: enabled ? (_) => onCustom() : null,
            ),
          ],
        ),
        if (custom) ...[
          const SizedBox(height: 8),
          TextFormField(
            initialValue: '$days',
            enabled: enabled,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: '最近多少天',
              suffixText: '天',
            ),
            onChanged: (value) {
              final parsed = int.tryParse(value.trim());
              if (parsed != null && parsed > 0) onCustomDays(parsed);
            },
          ),
        ],
      ],
    );
  }
}
