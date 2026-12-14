import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../application/capture/capture_commit_gateway.dart';
import '../../application/capture/capture_runner.dart';
import '../../application/usecases/bill_archive.dart';
import '../../application/usecases/bill_passwords.dart';
import '../../application/usecases/capture_events.dart';
import '../../application/usecases/import_from_mailbox.dart';
import '../../application/usecases/import_local_bills.dart';
import '../../application/usecases/mail_settings.dart';
import '../../application/usecases/ui_prefs.dart';
import '../../core/mail_account.dart';
import '../../core/mail_provider.dart';
import '../../domain/model/ledger_view.dart';
import '../../ports/bill_inbox.dart';
import '../../ports/billing_watcher.dart';
import '../../ports/mailbox.dart';
import '../../ports/password_ball.dart';
import '../ledger_reveal.dart';
import '../widgets/ledger_controls.dart';
import '../widgets/mail_account_sheet.dart';
import 'bill_archive_page.dart';
import 'password_book_page.dart';
import '../theme/ledger_theme.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/ledger_list_tile.dart';
import '../widgets/ledger_app_bar.dart';
import '../widgets/ledger_selection_page.dart';
import '../theme/page_themes.dart';
import '../widgets/ledger_form_dialog.dart';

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
    this.localBills,
  });

  final MailSettingsUseCase settings;
  final ImportFromMailboxUseCase importer;

  /// 由组合根注入，保证「几分钟前」在测试里可复现。
  final DateTime Function() now;

  /// 解压密码相关开关；不传时用默认值，只影响当前页面。
  final UiPrefsUseCase? prefs;

  /// 没有悬浮球的平台传 null。
  final PasswordBall? passwordBall;

  /// 解析成功后的导入历史；不传时隐藏入口。
  final BillArchive? archive;

  /// 解压码管理入口；不传时隐藏。
  final BillPasswords? billPasswords;

  /// 回到导入页时先 drain 一次采集，自动解压的结果才能立即看到。
  final CaptureRunner? capture;

  /// 文件管理器与系统分享两条本地导入路径。
  final ImportLocalBillsUseCase? localBills;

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
  int _rangeDays = MailSettings.defaultRangeDays;
  bool _rangeCustom = false;
  bool _loading = true;
  bool _busy = false;
  bool _localImporting = false;
  bool _inboxExpanded = true;
  bool _autoRecognize = true;
  bool _ballSupported = true;
  bool _ballHintDismissed = false;
  WatcherStatus? _pageStatus;
  String? _parsingId;
  String? _error;
  StreamSubscription<CaptureCommit>? _captureSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _autoRecognize = widget.prefs?.autoRecognizePasswords ?? _autoRecognize;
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
    if (state == AppLifecycleState.resumed) {
      unawaited(_refreshAfterResume());
      unawaited(_syncSharedBills());
    }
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
    try {
      final supported = await widget.passwordBall?.isSupported();
      if (supported != null) _ballSupported = supported;
    } catch (_) {
      // 读不到能力时按支持处理，开关保持可用。
    }
    if (!mounted) return;
    if (settings != null) _fillForm(settings);
    setState(() {
      _saved = settings;
      _bills = bills;
      _inboxExpanded = bills.any((bill) => !bill.isParsed);
      _loading = false;
      _error = error;
      _autoRecognize =
          nativeBall ?? widget.prefs?.autoRecognizePasswords ?? _autoRecognize;
    });
    unawaited(_refreshCaptureStatus());
    unawaited(_syncSharedBills(showMessage: false));
  }

  /// 悬浮球能不能出现取决于服务是否真的连上；开关本身看不出来。
  Future<void> _refreshCaptureStatus() async {
    final runner = widget.capture;
    if (runner == null) return;
    final overview = await runner.status();
    if (!mounted) return;
    final page = overview.watchers
        .where((item) => item.source == TxnSource.page)
        .firstOrNull;
    setState(() {
      _pageStatus = page;
      if (page?.running == true) _ballHintDismissed = false;
    });
  }

  /// 长按悬浮球会直接改原生开关，回到前台时要把界面上的开关拉回来。
  Future<void> _syncAutoRecognize() async {
    bool? native;
    try {
      native = await widget.passwordBall?.isEnabled();
    } catch (_) {
      return;
    }
    if (native == null) return;
    try {
      await widget.prefs?.setAutoRecognizePasswords(native);
    } catch (_) {
      // 偏好落盘失败时仍按原生侧显示。
    }
    if (!mounted || native == _autoRecognize) return;
    setState(() => _autoRecognize = native!);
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
    await _syncAutoRecognize();
    await _refreshCaptureStatus();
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

  Future<void> _syncSharedBills({bool showMessage = true}) async {
    final local = widget.localBills;
    if (local == null) return;
    try {
      final report = await local.syncShared();
      if (!mounted || report.received == 0) return;
      await widget.archive?.load();
      await _refreshBills();
      if (!mounted || !showMessage || report.message.isEmpty) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(report.message)));
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = '导入分享的账单失败：$error');
    }
  }

  Future<void> _pickLocalBill() async {
    final local = widget.localBills;
    if (local == null || _localImporting) return;
    setState(() {
      _localImporting = true;
      _error = null;
    });
    try {
      final report = await local.pickAndImport();
      if (!mounted) return;
      await widget.archive?.load();
      await _refreshBills();
      if (!mounted || report.cancelled || report.message.isEmpty) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(report.message)));
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = '读取本地账单失败：$error');
    } finally {
      if (mounted) setState(() => _localImporting = false);
    }
  }

  Future<void> _setAutoRecognize(bool value) async {
    final previous = _autoRecognize;
    setState(() {
      _autoRecognize = value;
      if (value) _ballHintDismissed = false;
    });
    try {
      await widget.prefs?.setAutoRecognizePasswords(value);
      final issue = await widget.passwordBall?.setEnabled(value);
      if (issue != null) {
        if (!mounted) return;
        _showBallIssue(issue);
      }
      unawaited(_refreshCaptureStatus());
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

  void _showBallIssue(PasswordBallIssue issue) {
    final message = switch (issue) {
      PasswordBallIssue.serviceNotRunning => '悬浮球没出现：无障碍服务未运行',
      PasswordBallIssue.unsupportedSdk => '悬浮球不可用：系统需要 Android 14 及以上',
      PasswordBallIssue.addFailed => '悬浮球没出现：系统拒绝了悬浮窗',
    };
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        action: issue == PasswordBallIssue.serviceNotRunning
            ? SnackBarAction(
                label: '去开启',
                onPressed: () => unawaited(_openAccessibility()),
              )
            : null,
      ),
    );
  }

  Future<void> _openAccessibility() async {
    try {
      await widget.capture?.registry
          .bySource(TxnSource.page)
          ?.requestPermission();
    } catch (_) {
      // 打不开系统设置时不影响页面。
    }
  }

  Future<void> _openArchive() async {
    final archive = widget.archive;
    if (archive == null) return;
    final reveal = await Navigator.of(context).push<LedgerReveal>(
      MaterialPageRoute<LedgerReveal>(
        builder: (_) => BillArchivePage(archive: archive),
      ),
    );
    if (!mounted) return;
    await archive.load();
    if (!mounted) return;
    if (reveal != null) {
      // 导入历史要求去流水页对账：把导入页一起关掉，结果交给首页。
      Navigator.of(context).pop(reveal);
      return;
    }
    setState(() {});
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
    _rangeDays = settings.rangeDays;
    _rangeCustom = settings.rangeCustom || !settings.isPresetRange;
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
        rangeDays: _rangeDays.clamp(1, MailSettings.maxRangeDays),
        rangeCustom: _rangeCustom,
      );
      await widget.settings.save(settings);
      if (!mounted) return;
      setState(() {
        _saved = settings;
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
        // 有新文件时才重新决定展开状态；重复获取不动用户当前的折叠。
        if (report.fetched > 0) {
          _inboxExpanded = report.bills.any((bill) => !bill.isParsed);
        }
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

    final value = await showLedgerDialog<String>(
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
      if (result.status == BillParseStatus.parsed &&
          result.pending > 0 &&
          mounted) {
        final go = await showLedgerDialog<bool>(
          context: context,
          builder: (context) => LedgerFormDialog(
            title: Text('还有 ${result.pending} 条待对账'),
            confirmLabel: '去对账',
            onConfirm: () => Navigator.of(context).pop(true),
            cancelLabel: '稍后',
            child: const Text('这批账单里有拿不准的流水，去对账可以逐条合并、删除或确认。'),
          ),
        );
        if (go == true && mounted) {
          Navigator.of(context)
              .pop(const LedgerReveal(txnIds: {}, reconcileLatest: true));
          return null;
        }
      }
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

  Future<void> _openAccountSheet() async {
    final current = _saved;
    if (current == null) return;
    final result = await showMailAccountSheet(
      context,
      initial: current,
      verify: widget.importer.verify,
      save: widget.settings.save,
      clear: widget.settings.clear,
    );
    if (!mounted || result == null) return;

    if (result.cleared) {
      _email.clear();
      _password.clear();
      _host.clear();
      setState(() {
        _saved = null;
        _report = null;
        _error = null;
      });
      return;
    }

    final saved = result.settings;
    if (saved == null) return;
    _fillForm(saved);
    setState(() {
      _saved = saved;
      _report = null;
    });
  }

  Future<void> _showAutoRecognizeHelp() => showLedgerDialog<void>(
    context: context,
    builder: (context) => LedgerFormDialog(
      title: const Text('自动识别解压密码'),
      confirmLabel: '知道了',
      showCancel: false,
      onConfirm: () => Navigator.of(context).pop(),
      child: const Text(
        '开启后，任何界面都会显示一个「码」悬浮球。\n\n'
        '账单需要解压时，在微信 / 支付宝里点一下悬浮球识别页面上的解压码；'
        '长按悬浮球 1 秒可关闭。\n\n'
        '悬浮球需要 Android 14 及以上；系统版本过低时开关不可用。\n\n'
        '解压码只用于在本机解压账单。',
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final ordered = [..._bills]
      ..sort((a, b) {
        final byTime = b.receivedAt.compareTo(a.receivedAt);
        if (byTime != 0) return byTime;
        return a.fileName.compareTo(b.fileName);
      });

    return Scaffold(
      appBar: const LedgerAppBar(title: Text('导入账单')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 40),
              children: [
                if (_error != null) ...[
                  _ErrorCard(message: _error!),
                  const SizedBox(height: 12),
                ],
                if (widget.localBills != null) ...[
                  _buildLocalImport(context),
                  const SizedBox(height: 12),
                ],
                if (_saved == null)
                  _buildForm(context)
                else
                  _buildConfigured(context),
                if (defaultTargetPlatform == TargetPlatform.android) ...[
                  const SizedBox(height: 12),
                  _buildPasswordSettings(context),
                ],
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
                  LedgerGlassCard(
                    child: LedgerListTile(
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

  /// 邮箱服务商进入独立选择页（规范 §7）：选择即写入并自动返回。
  Future<void> _pickProvider(BuildContext context) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => LedgerSelectionPage<String>(
          title: '邮箱服务商',
          currentValue: _providerId,
          onSelected: (value) async {
            if (!mounted) return false;
            setState(() => _providerId = value);
            return true;
          },
          options: [
            for (final preset in mailProviderPresets)
              LedgerSelectionOption(
                value: preset.id,
                label: preset.label,
                description: preset.setupHint,
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildForm(BuildContext context) {
    final theme = Theme.of(context);
    final provider = mailProviderById(_providerId);
    return LedgerGlassCard(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('邮箱配置', style: theme.textTheme.titleLarge),
            const SizedBox(height: 4),
            Text('授权码不经过任何第三方，无泄露风险。', style: theme.textTheme.bodySmall),
            const SizedBox(height: 16),
            InkWell(
              key: const ValueKey('import-provider-field'),
              onTap: _busy ? null : () => _pickProvider(context),
              borderRadius: context.ledgerShapes.circular(8),
              child: InputDecorator(
                decoration: const InputDecoration(labelText: '邮箱服务商'),
                child: Row(
                  children: [
                    Expanded(child: Text(provider.label)),
                    const Icon(Icons.chevron_right, size: 20),
                  ],
                ),
              ),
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
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _busy ? null : _saveAndVerify,
              child: Text(_busy ? '正在连接…' : '测试连接并保存'),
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

  Widget _buildLocalImport(BuildContext context) {
    final theme = Theme.of(context);
    return LedgerGlassCard(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('本地账单', style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              '支持微信、支付宝等导出的 CSV、XLSX、ZIP、PDF。'
              '也可以在系统分享面板里把账单直接分享给寄己记。',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              key: const ValueKey('import-local-bill'),
              onPressed: _busy || _localImporting ? null : _pickLocalBill,
              icon: _localImporting
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.folder_open_outlined),
              label: Text(_localImporting ? '正在导入…' : '从文件中选择'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildConfigured(BuildContext context) {
    final settings = _saved;
    if (settings == null) return const SizedBox.shrink();
    final provider = settings.account.provider;
    return LedgerGlassCard(
      child: Column(
        children: [
          LedgerListTile(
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
                  onPressed: _busy ? null : _openAccountSheet,
                  child: const Text('修改'),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Text(
              '新账单会自动导入；压缩包先用已有解压码试解，失败的可逐份手动解析。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          if (_busy) const LinearProgressIndicator(),
        ],
      ),
    );
  }

  Widget _buildPasswordSettings(BuildContext context) {
    final theme = Theme.of(context);
    final page = _pageStatus;
    final blocked = _autoRecognize && page != null && !page.running;
    final hint = !_ballSupported
        ? '当前系统低于 Android 14，悬浮球不可用'
        : blocked
        ? (page.permissionGranted
              ? '悬浮球未显示：无障碍服务未运行，点此去开启'
              : '悬浮球未显示：需要开启无障碍服务，点此去开启')
        : null;
    return LedgerGlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LedgerListTile(
            leading: const Icon(Icons.touch_app_outlined),
            title: const Text('自动识别解压密码'),
            onTap: _ballSupported
                ? () => _setAutoRecognize(!_autoRecognize)
                : null,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: '这是什么',
                  onPressed: _showAutoRecognizeHelp,
                  icon: const Icon(Icons.help_outline),
                ),
                LedgerSwitch(
                  value: _ballSupported && _autoRecognize,
                  onChanged: _ballSupported ? _setAutoRecognize : null,
                ),
              ],
            ),
          ),
          if (hint != null && !_ballHintDismissed)
            InkWell(
              onTap: blocked ? () => unawaited(_openAccessibility()) : null,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Row(
                  children: [
                    Icon(
                      Icons.warning_amber_rounded,
                      size: 16,
                      color: theme.colorScheme.error,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        hint,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('ball-hint-dismiss'),
                      onPressed: () =>
                          setState(() => _ballHintDismissed = true),
                      tooltip: '本次不再提示',
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 28,
                        minHeight: 28,
                      ),
                      icon: Icon(
                        Icons.close,
                        size: 16,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildFetchReport(BuildContext context, BillFetchReport report) {
    final theme = Theme.of(context);
    return LedgerGlassCard(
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
                          '${_saved?.rangeDays ?? MailSettings.defaultRangeDays} 天的账单候选邮件。'
                          '请确认账单邮件已发送到 ${_saved?.account.username ?? '配置的邮箱'}。'
                    : '扫描了 ${report.mailboxCount} 个文件夹、${report.messageCount} 封候选邮件，'
                          '但没有识别到微信/支付宝/京东/美团/抖音的账单附件。',
                style: theme.textTheme.bodyMedium,
              )
            else
              Text(
                report.fetched == 0
                    ? '这次没有新账单；已获取过的文件不会重复收取。'
                    : '新账单已自动导入；需要密码的压缩包会先用已有解压码试解，其余可逐份手动解析。',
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
                    LedgerListTile(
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
    // 已解析的账单已经进导入历史，外面只留还没处理完的。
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
    final archiveCount = widget.archive?.entries.length ?? 0;
    return LedgerGlassCard(
      child: Column(
        children: [
          InkWell(
            onTap: () => setState(() => _inboxExpanded = !_inboxExpanded),
            borderRadius: context.ledgerShapes.chipRadius,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
              child: Row(
                children: [
                  Icon(
                    Icons.inbox_outlined,
                    size: 20,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('未处理的账单', style: theme.textTheme.titleMedium),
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
                          '查看导入历史'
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
            '${bill.attachmentPurged ? ' · 原始附件已按保留期清理' : ''}'
            '${bill.message == null || bill.message == '原始附件已按保留期清理' ? '' : ' · ${bill.message}'}',
      BillInboxState.failed => bill.message ?? '解析失败',
      BillInboxState.pending => bill.message ?? '待解析',
    };
    final isProblem = bill.state == BillInboxState.failed;

    return LedgerListTile(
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
      borderRadius: context.ledgerShapes.circular(999),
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
  Widget build(BuildContext context) => LedgerFormDialog(
    title: Text(widget.title),
    confirmLabel: '解析',
    onConfirm: () => Navigator.of(context).pop(_controller.text.trim()),
    child: Column(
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
        Text(
          '每次导出的密码可能不同。没有密码的账单可以直接解析。',
          style: TextStyle(fontSize: context.ledgerType(12)),
        ),
      ],
    ),
  );
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return LedgerGlassCard(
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
