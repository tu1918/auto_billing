import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../application/capture/capture_runner.dart';
import '../../application/usecases/bill_archive.dart';
import '../../application/usecases/bill_passwords.dart';
import '../../application/usecases/capture_events.dart';
import '../../application/usecases/import_from_mailbox.dart';
import '../../application/usecases/mail_settings.dart';
import '../../application/usecases/ui_prefs.dart';
import '../../core/mail_account.dart';
import '../../core/mail_provider.dart';
import '../../ports/bill_inbox.dart';
import '../../ports/mailbox.dart';
import '../../ports/password_ball.dart';
import 'bill_archive_page.dart';
import 'password_book_page.dart';

final class ImportPage extends StatefulWidget {
  const ImportPage({
    super.key,
    required this.settings,
    required this.importer,
    this.now = DateTime.now,
    this.prefs,
    this.passwordBall,
    this.archive,
    this.billPasswords,
    this.capture,
  });

  final MailSettingsUseCase settings;
  final ImportFromMailboxUseCase importer;

  /// 由组合根注入，保证「几分钟前」在测试里可复现。
  final DateTime Function() now;

  /// 解压密码相关开关；不传时用默认值，只影响当前页面。
  final UiPrefsUseCase? prefs;

  /// 没有悬浮球的平台传 null。
  final PasswordBall? passwordBall;

  /// 解析成功后的历史归档；不传时隐藏入口。
  final BillArchive? archive;

  /// 解压码管理入口；不传时隐藏。
  final BillPasswords? billPasswords;

  /// 回到导入页时先 drain 一次采集，自动解压的结果才能立即看到。
  final CaptureRunner? capture;

  @override
  State<ImportPage> createState() => _ImportPageState();
}

class _ImportPageState extends State<ImportPage> with WidgetsBindingObserver {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _host = TextEditingController();

  MailSettings? _saved;
  BillFetchReport? _report;
  List<InboxBill> _bills = const [];
  String _providerId = mailProviderPresets.first.id;
  int _rangeDays = 90;
  bool _loading = true;
  bool _editing = false;
  bool _busy = false;
  bool _inboxExpanded = true;
  bool _autoRecognize = true;
  bool _autoUnpack = true;
  String? _parsingId;
  String? _error;
  StreamSubscription<CaptureReport>? _captureSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _autoRecognize = widget.prefs?.autoRecognizePasswords ?? _autoRecognize;
    _autoUnpack = widget.prefs?.autoUnpackBills ?? _autoUnpack;
    _captureSub = widget.capture?.reports.listen((_) {
      unawaited(_refreshBills());
    });
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _captureSub?.cancel();
    _email.dispose();
    _password.dispose();
    _host.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_refreshAfterResume());
  }

  Future<void> _load() async {
    MailSettings? settings;
    var bills = <InboxBill>[];
    String? error;
    try {
      settings = await widget.settings.load();
    } catch (failure) {
      error = '读取邮箱配置失败：$failure';
    }
    try {
      bills = await widget.importer.listBills();
    } catch (failure) {
      error = '读取已获取的账单失败：$failure';
    }
    await widget.archive?.load();
    bool? nativeBall;
    try {
      nativeBall = await widget.passwordBall?.isEnabled();
    } catch (_) {
      // 读不到原生开关时沿用偏好文件里的值。
    }
    if (nativeBall != null) {
      try {
        await widget.prefs?.setAutoRecognizePasswords(nativeBall);
      } catch (_) {
        // 偏好落盘失败时仍按原生侧显示开关，下一次操作会再试。
      }
    }
    if (!mounted) return;
    if (settings != null) _fillForm(settings);
    setState(() {
      _saved = settings;
      _bills = bills;
      _editing = settings == null;
      _loading = false;
      _error = error;
      _autoRecognize =
          nativeBall ?? widget.prefs?.autoRecognizePasswords ?? _autoRecognize;
      _autoUnpack = widget.prefs?.autoUnpackBills ?? _autoUnpack;
    });
  }

  /// 在微信 / 支付宝里识别完密码后回到导入页：先补一轮采集，
  /// 再读回账单状态与归档，自动解压的结果不必等下一次轮询。
  Future<void> _refreshAfterResume() async {
    try {
      await widget.capture?.poll();
    } catch (_) {
      // 采集失败由采集状态卡与诊断日志负责，这里只刷新已有数据。
    }
    await widget.archive?.load();
    await _refreshBills();
  }

  Future<void> _refreshBills() async {
    try {
      final bills = await widget.importer.listBills();
      if (!mounted) return;
      setState(() => _bills = bills);
    } catch (_) {
      // 列表读失败时保留上一份；页面上的错误卡负责已有错误的提示。
    }
  }

  Future<void> _setAutoRecognize(bool value) async {
    final previous = _autoRecognize;
    setState(() => _autoRecognize = value);
    try {
      await widget.prefs?.setAutoRecognizePasswords(value);
      await widget.passwordBall?.setEnabled(value);
    } catch (error) {
      if (!mounted) return;
      setState(() => _autoRecognize = previous);
      try {
        await widget.passwordBall?.setEnabled(previous);
      } catch (_) {
        // 回滚失败也只能等下一次启动同步；先把界面恢复成旧值。
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('保存开关失败：$error')));
    }
  }

  Future<void> _setAutoUnpack(bool value) async {
    final previous = _autoUnpack;
    setState(() => _autoUnpack = value);
    try {
      await widget.prefs?.setAutoUnpackBills(value);
    } catch (error) {
      if (!mounted) return;
      setState(() => _autoUnpack = previous);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('保存开关失败：$error')));
    }
  }

  Future<void> _openArchive() async {
    final archive = widget.archive;
    if (archive == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => BillArchivePage(archive: archive),
      ),
    );
    if (!mounted) return;
    await archive.load();
    if (mounted) setState(() {});
  }

  Future<void> _openPasswordBook() async {
    final passwords = widget.billPasswords;
    if (passwords == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PasswordBookPage(passwords: passwords),
      ),
    );
    if (mounted) setState(() {});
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
      final settings = MailSettings(account: account, rangeDays: _rangeDays);
      await widget.settings.save(settings);
      if (!mounted) return;
      setState(() {
        _saved = settings;
        _editing = false;
        _report = null;
      });
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('邮箱连接成功，配置已保存')));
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
      final report = await widget.importer.fetchBills(
        account: settings.account,
        rangeDays: settings.rangeDays,
      );
      if (!mounted) return;
      setState(() {
        _report = report;
        _bills = report.bills;
      });
    } on MailFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (error) {
      if (mounted) setState(() => _error = '获取账单失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _askPassword(InboxBill bill) async {
    // 先用手上已有的码试一次：之前读到的解压码能命中时就不用再让用户输。
    final auto = await _parse(bill);
    if (!mounted || auto?.status == BillParseStatus.parsed) return;

    final value = await showDialog<String>(
      context: context,
      builder: (_) => _PasswordDialog(title: '${bill.sourceLabel}账单解压密码'),
    );
    if (!mounted || value == null) return;
    await _parse(bill, password: value.isEmpty ? null : value);
  }

  Future<BillParseResult?> _parse(InboxBill bill, {String? password}) async {
    setState(() {
      _parsingId = bill.id;
      _error = null;
    });
    try {
      final result = await widget.importer.parseBill(
        bill.id,
        password: password,
      );
      if (result.status == BillParseStatus.parsed) {
        await widget.archive?.load();
      }
      if (!mounted) return null;
      final updated = result.bill;
      setState(() {
        _parsingId = null;
        if (updated != null) {
          _bills = [
            for (final item in _bills)
              if (item.id == updated.id) updated else item,
          ];
        }
        if (result.status == BillParseStatus.failed) {
          _error = result.message;
        }
      });
      if (!mounted) return null;
      final message = switch (result.status) {
        BillParseStatus.parsed =>
          '${bill.sourceLabel}账单已解析：新增 ${result.newTxns} 笔，合并 ${result.merged} 笔',
        BillParseStatus.needsPassword => '${bill.sourceLabel}账单需要解压密码',
        BillParseStatus.failed => result.message ?? '解析失败',
      };
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
      return result;
    } catch (error) {
      if (!mounted) return null;
      setState(() {
        _parsingId = null;
        _error = '解析账单失败：$error';
      });
      return null;
    }
  }

  Future<void> _clear() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清除邮箱配置'),
        content: const Text('会删除本机保存的邮箱授权码；已获取的账单与流水不受影响。'),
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

  @override
  Widget build(BuildContext context) {
    final ordered = [..._bills]
      ..sort((a, b) {
        final byTime = b.receivedAt.compareTo(a.receivedAt);
        if (byTime != 0) return byTime;
        return a.fileName.compareTo(b.fileName);
      });

    return Scaffold(
      appBar: AppBar(title: const Text('导入账单')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 40),
              children: [
                if (_error != null) ...[
                  _ErrorCard(message: _error!),
                  const SizedBox(height: 12),
                ],
                if (_editing)
                  _buildForm(context)
                else
                  _buildConfigured(context),
                const SizedBox(height: 12),
                _buildPasswordSettings(context),
                if (_report != null) ...[
                  const SizedBox(height: 16),
                  _buildFetchReport(context, _report!),
                ],
                if (ordered.isNotEmpty ||
                    (widget.archive?.entries.isNotEmpty ?? false)) ...[
                  const SizedBox(height: 16),
                  _buildInbox(context, ordered),
                ],
                if (widget.billPasswords != null) ...[
                  const SizedBox(height: 12),
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.key_outlined),
                      title: const Text('解压密码'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: _openPasswordBook,
                    ),
                  ),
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
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('邮箱配置', style: theme.textTheme.titleLarge),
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
              obscureText: true,
              autocorrect: false,
              decoration: const InputDecoration(labelText: '授权码 / 应用专用密码'),
            ),
            const SizedBox(height: 8),
            Text(provider.setupHint, style: theme.textTheme.bodySmall),
            const SizedBox(height: 12),
            DropdownButtonFormField<int>(
              initialValue: _rangeDays,
              decoration: const InputDecoration(labelText: '收取范围'),
              items: [
                for (final days in MailSettings.allowedRangeDays)
                  DropdownMenuItem(value: days, child: Text('最近 $days 天')),
              ],
              onChanged: _busy
                  ? null
                  : (value) {
                      if (value != null) setState(() => _rangeDays = value);
                    },
            ),
            const SizedBox(height: 8),
            Text(
              '解压密码不在这里保存：在微信 / 支付宝用「码」悬浮球识别，'
              '或解析时手动填写。',
              style: theme.textTheme.bodySmall,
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
                    label: Text(_busy ? '正在获取…' : '获取账单'),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: _busy
                      ? null
                      : () => setState(() => _editing = true),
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
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Text(
              '只收取账单；识别到解压码后自动解析，也可以逐份手动解析。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          if (_busy) const LinearProgressIndicator(),
        ],
      ),
    );
  }

  Widget _buildPasswordSettings(BuildContext context) {
    return Card(
      child: Column(
        children: [
          if (defaultTargetPlatform == TargetPlatform.android)
            SwitchListTile(
              value: _autoRecognize,
              onChanged: _setAutoRecognize,
              secondary: const Icon(Icons.touch_app_outlined),
              title: const Text('自动识别解压密码'),
              subtitle: const Text('在微信 / 支付宝显示「码」悬浮球，点一下识别，长按 1 秒关闭'),
            ),
          SwitchListTile(
            value: _autoUnpack,
            onChanged: _setAutoUnpack,
            secondary: const Icon(Icons.auto_awesome_outlined),
            title: const Text('自动解压'),
            subtitle: const Text('识别到密码后直接解压对应应用的压缩包；关闭时只记进解压码桶'),
          ),
        ],
      ),
    );
  }

  Widget _buildFetchReport(BuildContext context, BillFetchReport report) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('获取结果', style: theme.textTheme.titleMedium),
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
                _Chip(label: '新获取 ${report.fetched} 份'),
                if (report.existing > 0)
                  _Chip(label: '已有 ${report.existing} 份'),
                if (report.skipped > 0)
                  _Chip(label: '跳过 ${report.skipped} 个非账单附件'),
                _Chip(
                  label:
                      '待解析 ${_bills.where((bill) => bill.isPending).length} 份',
                ),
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
                          '但没有识别到微信/支付宝/京东/美团/抖音的账单附件。',
                style: theme.textTheme.bodyMedium,
              )
            else
              Text(
                report.fetched == 0
                    ? '这次没有新账单；已获取过的文件不会重复收取。'
                    : '新账单已保存在本机。识别到解压码后会自动解析，也可以逐份手动解析。',
                style: theme.textTheme.bodyMedium,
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

  Widget _buildInbox(BuildContext context, List<InboxBill> bills) {
    final theme = Theme.of(context);
    // 已解析的账单已经进历史归档，外面只留还没处理完的。
    final active = [
      for (final bill in bills)
        if (!bill.isParsed) bill,
    ];
    final pending = active.where((bill) => bill.isPending).length;
    final summary = active.isEmpty
        ? '全部已归档'
        : pending == active.length
        ? '待解析 ${active.length} 份'
        : '待处理 ${active.length} 份';
    final pendingLabel = pending == active.length ? '待解析' : '待处理';
    final archiveCount = widget.archive?.entries.length ?? 0;
    return Card(
      child: Column(
        children: [
          InkWell(
            onTap: () => setState(() => _inboxExpanded = !_inboxExpanded),
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('已获取的账单', style: theme.textTheme.titleMedium),
                        const SizedBox(height: 2),
                        Text(summary, style: theme.textTheme.bodySmall),
                      ],
                    ),
                  ),
                  Icon(
                    _inboxExpanded ? Icons.expand_less : Icons.expand_more,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 4),
                ],
              ),
            ),
          ),
          if (_inboxExpanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    active.isEmpty
                        ? '没有待解析的账单，已归档的记录在下面。'
                        : '还有 ${active.length} 份$pendingLabel；'
                              '解析后压缩包与解压码一起归档。',
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 4),
                  for (final bill in active)
                    _InboxTile(
                      bill: bill,
                      now: widget.now(),
                      parsing: _parsingId == bill.id,
                      onPassword: _busy || _parsingId != null
                          ? null
                          : () => _askPassword(bill),
                    ),
                  if (widget.archive != null)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: _openArchive,
                        icon: const Icon(Icons.inventory_2_outlined, size: 18),
                        label: Text(
                          '查看历史压缩包'
                          '${archiveCount > 0 ? '（$archiveCount）' : ''}',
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
}

class _InboxTile extends StatelessWidget {
  const _InboxTile({
    required this.bill,
    required this.now,
    required this.parsing,
    required this.onPassword,
  });

  final InboxBill bill;
  final DateTime now;
  final bool parsing;
  final VoidCallback? onPassword;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final detail = switch (bill.state) {
      BillInboxState.parsed =>
        '已解析 · 新增 ${bill.newTxns} 笔 · 合并 ${bill.merged} 笔'
            '${bill.message == null ? '' : ' · ${bill.message}'}',
      BillInboxState.failed => bill.message ?? '解析失败',
      BillInboxState.pending => bill.message ?? '待解析',
    };
    final isProblem = bill.state == BillInboxState.failed;

    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        switch (bill.state) {
          BillInboxState.parsed => Icons.check_circle_outline,
          BillInboxState.failed => Icons.error_outline,
          BillInboxState.pending => Icons.lock_outline,
        },
        color: isProblem
            ? colors.error
            : bill.state == BillInboxState.parsed
            ? colors.primary
            : null,
      ),
      title: Text(bill.fileName, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        '${bill.sourceLabel} · ${_relativeTime(bill.receivedAt, now)}\n$detail',
        style: isProblem
            ? theme.textTheme.bodySmall?.copyWith(color: colors.error)
            : theme.textTheme.bodySmall,
      ),
      isThreeLine: true,
      trailing: parsing
          ? const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : bill.state == BillInboxState.parsed
          ? null
          : TextButton(
              onPressed: onPassword,
              child: Text(bill.state == BillInboxState.failed ? '重试' : '解析'),
            ),
    );
  }
}

String _relativeTime(DateTime at, DateTime now) {
  final diff = now.difference(at);
  if (diff.isNegative || diff.inMinutes < 1) return '刚刚';
  if (diff.inMinutes < 60) return '${diff.inMinutes} 分钟前';
  if (diff.inHours < 24) return '${diff.inHours} 小时前';
  if (diff.inDays == 1) return '昨天';
  if (diff.inDays < 30) return '${diff.inDays} 天前';
  final month = at.month.toString().padLeft(2, '0');
  final day = at.day.toString().padLeft(2, '0');
  return '${at.year}-$month-$day';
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
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _controller,
          autofocus: true,
          obscureText: true,
          decoration: const InputDecoration(labelText: '解压密码'),
        ),
        const SizedBox(height: 8),
        const Text(
          '每次导出的密码可能不同。没有密码的账单可以直接解析。',
          style: TextStyle(fontSize: 12),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
        child: const Text('解析'),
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
