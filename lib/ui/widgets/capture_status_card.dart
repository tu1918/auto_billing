import 'package:flutter/material.dart';

import '../../application/capture/capture_runner.dart';
import '../../domain/model/ledger_view.dart';
import '../../ports/billing_watcher.dart';

/// 采集状态卡：按来源列出权限与待写入数量，并提供立即采集与诊断导出。
/// 还有来源没权限时默认展开；所有来源都开启后自动收成一行。
final class CaptureStatusCard extends StatefulWidget {
  const CaptureStatusCard({
    super.key,
    required this.runner,
    this.startExpanded = false,
  });

  final CaptureRunner runner;
  final bool startExpanded;

  @override
  State<CaptureStatusCard> createState() => _CaptureStatusCardState();
}

class _CaptureStatusCardState extends State<CaptureStatusCard>
    with WidgetsBindingObserver {
  CaptureOverview? _status;
  bool _busy = false;
  bool _expanded = false;
  bool _autoExpanded = false;
  bool _touched = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _poll(announce: false);
    }
  }

  Future<void> _refresh() async {
    final status = await widget.runner.status();
    if (!mounted) return;
    setState(() {
      _status = status;
      final allGranted = status.watchers.every(
        (item) => item.permissionGranted,
      );
      if (!_autoExpanded) {
        _autoExpanded = true;
        _expanded = widget.startExpanded || !allGranted;
      } else if (!widget.startExpanded &&
          allGranted &&
          _expanded &&
          !_touched) {
        _expanded = false;
      }
    });
  }

  void _toggle() {
    setState(() {
      _touched = true;
      _expanded = !_expanded;
    });
  }

  Future<void> _poll({bool announce = true}) async {
    if (_busy) return;
    setState(() => _busy = true);
    final report = await widget.runner.poll();
    await _refresh();
    if (!mounted) return;
    setState(() => _busy = false);
    if (!announce) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          report == null
              ? '采集失败，详情已写入诊断日志'
              : report.received == 0
              ? '没有新的采集记录'
              : '已处理 ${report.received} 条，新增 ${report.drafts} 笔流水',
        ),
      ),
    );
  }

  Future<void> _exportDiagnostics() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final ref = await widget.runner.exportDiagnostics();
      final saved = await widget.runner.saveFile(ref.path);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(saved ? '诊断日志已导出' : '诊断已生成，但未保存到所选位置')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('导出诊断失败：$error')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _shareDiagnostics() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final ref = await widget.runner.exportDiagnostics();
      final shared = await widget.runner.shareFile(ref.path);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(shared ? '已打开系统分享' : '分享没有打开，详情已写入诊断日志')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('分享诊断失败：$error')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final overview = _status;
    final allGranted =
        overview != null &&
        overview.watchers.every((item) => item.permissionGranted);

    return Card(
      child: Column(
        children: [
          InkWell(
            onTap: _toggle,
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
              child: Row(
                children: [
                  Icon(Icons.radar_outlined, size: 20, color: colors.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('自动记账采集', style: theme.textTheme.titleSmall),
                        const SizedBox(height: 2),
                        Text(
                          _summary(overview),
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  if (!_expanded && !allGranted)
                    TextButton(
                      onPressed: () {
                        setState(() {
                          _touched = true;
                          _expanded = true;
                        });
                      },
                      child: const Text('开启'),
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
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '微信 / 支付宝的支付通知、银行短信与支付页面会先落到本机采集队列，'
                    '再解析成流水。解析失败的原文也会保留，方便回查格式。',
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                  for (final status
                      in overview?.watchers ?? const <WatcherStatus>[])
                    _sourceRow(status),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: _busy ? null : _poll,
                        icon: const Icon(Icons.refresh, size: 18),
                        label: const Text('立即采集'),
                      ),
                      TextButton.icon(
                        onPressed: _busy ? null : _refresh,
                        icon: const Icon(Icons.sync, size: 18),
                        label: const Text('刷新状态'),
                      ),
                      TextButton.icon(
                        onPressed: _busy ? null : _exportDiagnostics,
                        icon: const Icon(Icons.save_alt, size: 18),
                        label: const Text('导出诊断'),
                      ),
                      TextButton.icon(
                        onPressed: _busy ? null : _shareDiagnostics,
                        icon: const Icon(Icons.ios_share, size: 18),
                        label: const Text('分享诊断'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '采集日志只存在本机；「导出诊断」交给你保存，「分享诊断」直接发给其他应用。',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _sourceRow(WatcherStatus status) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final granted = status.permissionGranted;
    final watcher = widget.runner.registry.bySource(status.source);
    return Padding(
      key: ValueKey('capture-source-${status.source.name}'),
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Icon(
            granted ? Icons.check_circle_outline : Icons.error_outline,
            size: 18,
            color: granted ? colors.primary : colors.error,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _labelOf(status.source),
                  style: theme.textTheme.bodyMedium,
                ),
                Text(
                  granted ? '已开启' : '未开启',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: granted ? colors.primary : colors.error,
                  ),
                ),
              ],
            ),
          ),
          if (status.pending > 0)
            Text(
              '待写入 ${status.pending} 条',
              style: theme.textTheme.labelSmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          if (!granted && watcher != null)
            TextButton(
              onPressed: () => watcher.requestPermission(),
              child: const Text('去开启'),
            ),
        ],
      ),
    );
  }

  String _summary(CaptureOverview? overview) {
    if (overview == null) return '正在读取采集状态';
    final running = overview.watchers.where((item) => item.running).length;
    return '$running/${overview.watchers.length} 个来源已开启 · '
        '${overview.pending} 条待写入';
  }
}

String _labelOf(TxnSource source) => switch (source) {
  TxnSource.notify => '通知自动记账',
  TxnSource.sms => '短信自动记账',
  TxnSource.page => '支付页面记账',
  _ => source.name,
};
