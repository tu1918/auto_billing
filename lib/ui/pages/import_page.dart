import 'dart:async';

import 'package:flutter/material.dart';

import '../../application/capture/capture_commit_gateway.dart';
import '../../application/capture/capture_runner.dart';
import '../../application/usecases/bill_archive.dart';
import '../../application/usecases/bill_import.dart';
import '../../application/usecases/import_local_bills.dart';
import '../../ports/bill_inbox.dart';
import '../ledger_reveal.dart';
import 'bill_export_guide_page.dart';
import '../theme/page_themes.dart';
import '../theme/ledger_theme.dart';
import '../theme/brand_colors.dart';
import '../widgets/bill_archive_list.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/settings_badge_icon.dart';
import '../widgets/ledger_list_tile.dart';
import '../widgets/ledger_section_header.dart';
import '../widgets/ledger_app_bar.dart';
import '../widgets/ledger_form_dialog.dart';

final class ImportPage extends StatefulWidget {
  const ImportPage({
    super.key,
    required this.importer,
    this.now = DateTime.now,
    this.archive,
    this.capture,
    this.localBills,
  });

  final BillImportUseCase importer;

  /// 由组合根注入，保证「几分钟前」在测试里可复现。
  final DateTime Function() now;

  /// 解析成功后的导入历史；不传时隐藏入口。
  final BillArchive? archive;

  /// 回到导入页时先 drain 一次采集，自动解压的结果才能立即看到。
  final CaptureRunner? capture;

  /// 文件管理器与系统分享两条本地导入路径。
  final ImportLocalBillsUseCase? localBills;

  @override
  State<ImportPage> createState() => _ImportPageState();
}

class _ImportPageState extends State<ImportPage> with WidgetsBindingObserver {
  List<InboxBill> _bills = const [];
  bool _loading = true;
  bool _localImporting = false;
  String? _parsingId;
  String? _error;
  StreamSubscription<CaptureCommit>? _captureSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _captureSub = widget.capture?.reports.listen((_) {
      unawaited(_refreshBills());
    });
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _captureSub?.cancel();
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
    var bills = <InboxBill>[];
    String? error;
    try {
      bills = await widget.importer.listBills();
    } catch (failure) {
      error = '读取已获取的账单失败：$failure';
    }
    await widget.archive?.load();
    if (!mounted) return;
    setState(() {
      _bills = bills;
      _loading = false;
      _error = error;
    });
    unawaited(_syncSharedBills(showMessage: false));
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

  Future<void> _syncSharedBills({bool showMessage = true}) async {
    final local = widget.localBills;
    if (local == null) return;
    try {
      final report = await local.syncShared();
      if (!mounted || report.received == 0) return;
      await widget.archive?.load();
      await _refreshBills();
      if (!mounted) return;
      if (showMessage && report.message.isNotEmpty) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(report.message)));
      }
      await _askPendingPasswords();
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
      if (!mounted) return;
      // 先放开按钮再问解压码：弹窗期间按钮不能还停在「正在导入…」。
      setState(() => _localImporting = false);
      if (!report.cancelled && report.message.isNotEmpty) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(report.message)));
      }
      await _askPendingPasswords();
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = '读取本地账单失败：$error');
    } finally {
      if (mounted && _localImporting) {
        setState(() => _localImporting = false);
      }
    }
  }

  /// 导入历史里点「去流水页对账」：把导入页一起关掉，结果交给首页。
  void _revealHistory(Set<String> txnIds) {
    if (txnIds.isEmpty) return;
    Navigator.of(context).pop(LedgerReveal(txnIds: txnIds));
  }

  /// 刚选进来的账单还等着解压码时直接问，不用先去列表里找一行再点「解析」。
  Future<void> _askPendingPasswords() async {
    for (final bill in _sortedBills()) {
      if (!mounted) return;
      if (bill.isParsed) continue;
      await _askPassword(bill);
    }
  }

  List<InboxBill> _sortedBills() => [..._bills]
    ..sort((a, b) {
      final byTime = b.receivedAt.compareTo(a.receivedAt);
      if (byTime != 0) return byTime;
      return a.fileName.compareTo(b.fileName);
    });

  Future<void> _openGuide(BillExportGuideSource source) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => BillExportGuidePage(source: source),
      ),
    );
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

  @override
  Widget build(BuildContext context) {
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
                  const LedgerSectionHeader('导出教程'),
                  _buildExportGuides(context),
                ],
                if (widget.archive != null ||
                    _bills.any((b) => !b.isParsed)) ...[
                  const LedgerSectionHeader('导入历史'),
                  _buildHistory(context),
                ],
              ],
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
              '也可以在系统分享面板里把账单或支付截图直接分享给寄己记；'
              '截图只在本机识别，图片不保存。',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  key: const ValueKey('import-local-bill'),
                  onPressed: _localImporting ? null : _pickLocalBill,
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
          ],
        ),
      ),
    );
  }

  /// 微信 / 支付宝的导出指引入口，照设置页的分组行样式单独放一张卡片。
  Widget _buildExportGuides(BuildContext context) {
    final theme = Theme.of(context);
    return LedgerGlassCard(
      child: Column(
        children: [
          LedgerListTile(
            key: const ValueKey('open-wechat-guide'),
            leading: const SettingsBadgeIcon(
              Icons.description_outlined,
              BrandColors.wechat,
            ),
            title: Text('微信怎么导出账单', style: theme.settingsCardTitle),
            trailing: const Icon(Icons.chevron_right),
            dense: true,
            onTap: () => _openGuide(BillExportGuideSource.wechat),
          ),
          Divider(
            height: 1,
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
          ),
          LedgerListTile(
            key: const ValueKey('open-alipay-guide'),
            leading: const SettingsBadgeIcon(
              Icons.receipt_long_outlined,
              BrandColors.alipay,
            ),
            title: Text('支付宝怎么导出账单', style: theme.settingsCardTitle),
            trailing: const Icon(Icons.chevron_right),
            dense: true,
            onTap: () => _openGuide(BillExportGuideSource.alipay),
          ),
        ],
      ),
    );
  }

  /// 导入历史卡片：缺解压码、解析失败的账单排在最上面，下面是归档记录。
  Widget _buildHistory(BuildContext context) {
    final theme = Theme.of(context);
    final pending = [
      for (final bill in _sortedBills())
        if (!bill.isParsed) bill,
    ];
    final archive = widget.archive;
    return LedgerGlassCard(
      key: const ValueKey('import-history-card'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (pending.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final bill in pending)
                    _InboxTile(
                      bill: bill,
                      now: widget.now(),
                      parsing: _parsingId == bill.id,
                      onPassword: _parsingId != null
                          ? null
                          : () => _askPassword(bill),
                    ),
                ],
              ),
            ),
            if (archive != null)
              Divider(
                height: 1,
                color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
              ),
          ],
          if (archive != null)
            BillArchiveList(
              archive: archive,
              onReveal: _revealHistory,
              onChanged: () => setState(() {}),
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
