import 'package:flutter/material.dart';

import '../../application/usecases/import_from_mailbox.dart';
import '../../application/usecases/mail_settings.dart';
import '../../core/mail_account.dart';
import '../../core/mail_provider.dart';
import '../../ports/mailbox.dart';

final class ImportPage extends StatefulWidget {
  const ImportPage({
    super.key,
    required this.settings,
    required this.importer,
  });

  final MailSettingsUseCase settings;
  final ImportFromMailboxUseCase importer;

  @override
  State<ImportPage> createState() => _ImportPageState();
}

class _ImportPageState extends State<ImportPage> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _host = TextEditingController();
  final _wechatZip = TextEditingController();
  final _alipayZip = TextEditingController();
  final _pouchZip = TextEditingController();

  MailSettings? _saved;
  MailImportReport? _report;
  String _providerId = mailProviderPresets.first.id;
  int _rangeDays = 90;
  bool _loading = true;
  bool _editing = false;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _host.dispose();
    _wechatZip.dispose();
    _alipayZip.dispose();
    _pouchZip.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final settings = await widget.settings.load();
      if (!mounted) return;
      if (settings != null) _fillForm(settings);
      setState(() {
        _saved = settings;
        _editing = settings == null;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _editing = true;
        _error = '读取邮箱配置失败：$error';
      });
    }
  }

  void _fillForm(MailSettings settings) {
    final account = settings.account;
    _providerId = account.providerId;
    _host.text = account.host;
    _email.text = account.username;
    _password.text = account.password;
    _rangeDays = MailSettings.allowedRangeDays.contains(settings.rangeDays)
        ? settings.rangeDays
        : 90;
    _wechatZip.text = settings.wechatZipPassword ?? '';
    _alipayZip.text = settings.alipayZipPassword ?? '';
    _pouchZip.text = settings.pouchZipPassword ?? '';
  }

  Future<void> _saveAndVerify() async {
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
      await widget.importer.verify(account);
      final settings = MailSettings(
        account: account,
        rangeDays: _rangeDays,
        wechatZipPassword: _textOrNull(_wechatZip.text),
        alipayZipPassword: _textOrNull(_alipayZip.text),
        pouchZipPassword: _textOrNull(_pouchZip.text),
      );
      await widget.settings.save(settings);
      if (!mounted) return;
      setState(() {
        _saved = settings;
        _editing = false;
        _report = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('邮箱连接成功，配置已保存')),
      );
    } on MailFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (error) {
      if (mounted) setState(() => _error = '连接邮箱失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _fetch() async {
    final settings = _saved;
    if (settings == null) return;

    setState(() {
      _busy = true;
      _error = null;
      _report = null;
    });
    try {
      final report = await widget.importer.call(
        account: settings.account,
        rangeDays: settings.rangeDays,
        wechatZipPassword: settings.wechatZipPassword,
        alipayZipPassword: settings.alipayZipPassword,
        pouchZipPassword: settings.pouchZipPassword,
      );
      if (mounted) setState(() => _report = report);
    } on MailFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (error) {
      if (mounted) setState(() => _error = '收取账单失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _askPassword(MailImportItem item) async {
    final value = await showDialog<String>(
      context: context,
      builder: (_) => _PasswordDialog(title: '${item.sourceLabel}账单解压密码'),
    );
    if (!mounted || value == null || value.isEmpty) return;

    final settings = _saved;
    if (settings == null) return;
    final updated = item.isWechat
        ? settings.copyWith(wechatZipPassword: value)
        : item.isPouch
        ? settings.copyWith(pouchZipPassword: value)
        : settings.copyWith(alipayZipPassword: value);
    try {
      await widget.settings.save(updated);
    } catch (error) {
      if (mounted) setState(() => _error = '保存解压密码失败：$error');
      return;
    }
    if (!mounted) return;
    setState(() => _saved = updated);
    await _fetch();
  }

  Future<void> _clear() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清除邮箱配置'),
        content: const Text('会删除本机保存的邮箱授权码与解压密码，账单和流水不受影响。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('清除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await widget.settings.clear();
    } catch (error) {
      if (mounted) setState(() => _error = '清除配置失败：$error');
      return;
    }
    if (!mounted) return;
    _email.clear();
    _password.clear();
    _host.clear();
    _wechatZip.clear();
    _alipayZip.clear();
    _pouchZip.clear();
    setState(() {
      _saved = null;
      _editing = true;
      _report = null;
      _error = null;
    });
  }

  void _cancelEdit() {
    final settings = _saved;
    if (settings == null) return;
    _fillForm(settings);
    setState(() => _editing = false);
  }

  String? _textOrNull(String value) {
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('导入账单')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
              children: [
                if (_error != null) ...[
                  _ErrorCard(message: _error!),
                  const SizedBox(height: 12),
                ],
                if (_editing) _buildForm(context) else _buildConfigured(context),
                if (_report != null) ...[
                  const SizedBox(height: 16),
                  _buildReport(context, _report!),
                ],
              ],
            ),
    );
  }

  Widget _buildForm(BuildContext context) {
    final theme = Theme.of(context);
    final provider = mailProviderById(_providerId);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('邮箱配置', style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              '只直连你填写的邮箱服务器，不经过任何第三方。授权码只保存在系统加密存储里。',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              initialValue: _providerId,
              decoration: const InputDecoration(labelText: '邮箱服务商'),
              items: [
                for (final preset in mailProviderPresets)
                  DropdownMenuItem(
                    value: preset.id,
                    child: Text(preset.label),
                  ),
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
              obscureText: true,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: '授权码 / 应用专用密码',
              ),
            ),
            const SizedBox(height: 8),
            Text(provider.setupHint, style: theme.textTheme.bodySmall),
            const SizedBox(height: 12),
            DropdownButtonFormField<int>(
              initialValue: _rangeDays,
              decoration: const InputDecoration(labelText: '收取范围'),
              items: [
                for (final days in MailSettings.allowedRangeDays)
                  DropdownMenuItem(
                    value: days,
                    child: Text('最近 $days 天'),
                  ),
              ],
              onChanged: _busy
                  ? null
                  : (value) {
                      if (value != null) setState(() => _rangeDays = value);
                    },
            ),
            const SizedBox(height: 8),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('账单解压密码（可选）'),
              subtitle: const Text('微信、支付宝和小荷包各存一个上次成功的密码'),
              children: [
                TextField(
                  controller: _wechatZip,
                  enabled: !_busy,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: '微信账单解压密码'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _alipayZip,
                  enabled: !_busy,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: '支付宝账单解压密码'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _pouchZip,
                  enabled: !_busy,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: '小荷包明细解压密码'),
                ),
                const SizedBox(height: 8),
                Text(
                  '不知道也可以先留空；导入时提示需要密码再填。',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: FilledButton(
                    onPressed: _busy ? null : _saveAndVerify,
                    child: Text(_busy ? '正在连接…' : '测试连接并保存'),
                  ),
                ),
                if (_saved != null) ...[
                  const SizedBox(width: 8),
                  TextButton(
                    onPressed: _busy ? null : _cancelEdit,
                    child: const Text('取消'),
                  ),
                ],
              ],
            ),
            if (_busy) ...[
              const SizedBox(height: 12),
              const LinearProgressIndicator(),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildConfigured(BuildContext context) {
    final settings = _saved;
    if (settings == null) return const SizedBox.shrink();
    final provider = settings.account.provider;
    return Card(
      child: Column(
        children: [
          ListTile(
            leading: const Icon(Icons.mark_email_unread_outlined),
            title: Text(settings.account.username),
            subtitle: Text('${provider.label} · 最近 ${settings.rangeDays} 天'),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _busy ? null : _fetch,
                    icon: const Icon(Icons.download_outlined),
                    label: Text(_busy ? '正在收取…' : '立即收取账单'),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: _busy ? null : () => setState(() => _editing = true),
                  child: const Text('修改'),
                ),
                IconButton(
                  onPressed: _busy ? null : _clear,
                  tooltip: '清除配置',
                  icon: const Icon(Icons.delete_outline),
                ),
              ],
            ),
          ),
          if (_busy) const LinearProgressIndicator(),
        ],
      ),
    );
  }

  Widget _buildReport(BuildContext context, MailImportReport report) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('收取结果', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(
              '扫描 ${report.mailboxCount} 个文件夹｜${report.messageCount} 封候选邮件',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _Chip(label: '新增 ${report.newTxns} 笔'),
                _Chip(label: '合并 ${report.merged} 笔'),
                if (report.needsPassword > 0)
                  _Chip(label: '需要密码 ${report.needsPassword}'),
                if (report.failed > 0) _Chip(label: '失败 ${report.failed}'),
              ],
            ),
            const SizedBox(height: 12),
            if (report.isEmpty)
              Text(
                report.messageCount == 0
                    ? '扫描了 ${report.mailboxCount} 个邮件文件夹，没有找到最近 '
                        '${_saved?.rangeDays ?? 90} 天的账单候选邮件。'
                        '请确认账单邮件已发送到 ${_saved?.account.username ?? '配置的邮箱'}。'
                    : '扫描了 ${report.mailboxCount} 个文件夹、${report.messageCount} 封候选邮件，'
                        '但没有识别到微信/支付宝的账单附件。',
                style: theme.textTheme.bodyMedium,
              )
            else
              for (final item in report.items) _MailItemTile(
                item: item,
                onPassword: _busy ? null : () => _askPassword(item),
              ),
            if (report.folders.isNotEmpty) ...[
              const SizedBox(height: 8),
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: const Text('扫描详情'),
                subtitle: Text('${report.folders.length} 个文件夹'),
                children: [
                  for (final folder in report.folders)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(folder.path),
                      subtitle: Text(
                        folder.error != null
                            ? folder.error!
                            : '扫描 ${folder.messageCount} 封｜匹配 ${folder.candidateCount} 封'
                                '${folder.candidateSubjects.isEmpty ? '' : '\n${folder.candidateSubjects.take(3).join(' / ')}'}',
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MailItemTile extends StatelessWidget {
  const _MailItemTile({required this.item, required this.onPassword});

  final MailImportItem item;
  final VoidCallback? onPassword;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final report = item.report;
    final detail = switch (item.status) {
      MailImportStatus.imported => report == null
          ? '已导入'
          : report.rejected
              ? '整批被拒：${report.rejectionReason ?? '超过坏行阈值'}'
              : '新增 ${report.newTxns}｜合并 ${report.merged}｜坏行 ${report.issues}',
      MailImportStatus.needsPassword => item.message ?? '需要解压密码',
      MailImportStatus.unsupported => item.message ?? '不是账单附件',
      MailImportStatus.failed => item.message ?? '导入失败',
    };
    final isProblem = item.status != MailImportStatus.imported || item.rejected;

    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        isProblem ? Icons.error_outline : Icons.receipt_long_outlined,
        color: isProblem ? theme.colorScheme.error : null,
      ),
      title: Text(item.fileName),
      subtitle: Text(
        '${item.sourceLabel} · ${_date(item.receivedAt)}\n$detail',
        style: isProblem
            ? theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              )
            : theme.textTheme.bodySmall,
      ),
      isThreeLine: true,
      trailing: item.status == MailImportStatus.needsPassword
          ? TextButton(onPressed: onPassword, child: const Text('输入密码'))
          : null,
    );
  }

  String _date(DateTime date) {
    final month = date.month.toString().padLeft(2, '0');
    final day = date.day.toString().padLeft(2, '0');
    return '${date.year}-$month-$day';
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(label, style: Theme.of(context).textTheme.labelMedium),
      );
}

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog({required this.title});

  final String title;

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: TextField(
          controller: _controller,
          autofocus: true,
          obscureText: true,
          decoration: const InputDecoration(labelText: '解压密码'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
            child: const Text('重试'),
          ),
        ],
      );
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
