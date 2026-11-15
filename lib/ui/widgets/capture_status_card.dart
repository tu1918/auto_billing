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
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: overview != null && !allGranted
                                ? colors.error
                                : null,
                          ),
                        ),
                      ],
                    ),
                  ),
                  PopupMenuButton<String>(
                    tooltip: '诊断',
                    enabled: !_busy,
                    icon: Icon(
                      Icons.more_vert,
                      size: 20,
                      color: colors.onSurfaceVariant,
                    ),
                    onSelected: (value) {
                      if (value == 'export') {
                        _exportDiagnostics();
                      } else {
                        _shareDiagnostics();
                      }
                    },
                    itemBuilder: (context) => const [
                      PopupMenuItem(value: 'export', child: Text('导出诊断')),
                      PopupMenuItem(value: 'share', child: Text('分享诊断')),
                    ],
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
                  for (final status
                      in overview?.watchers ?? const <WatcherStatus>[])
                    _sourceRow(status),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: _busy ? null : _poll,
                        icon: const Icon(Icons.refresh, size: 18),
                        label: const Text('立即采集'),
                      ),
                      const SizedBox(width: 4),
                      IconButton(
                        onPressed: _busy ? null : _refresh,
                        tooltip: '刷新状态',
                        icon: const Icon(Icons.sync, size: 18),
                      ),
                    ],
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
            child: Text(
              _labelOf(status.source),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium,
            ),
          ),
          if (status.pending > 0)
            Text(
              '待写入 ${status.pending} 条',
              style: theme.textTheme.labelSmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          if (!granted && watcher != null) ...[
            const SizedBox(width: 4),
            TextButton(
              onPressed: () => watcher.requestPermission(),
              child: const Text('去开启'),
            ),
          ],
        ],
      ),
    );
  }

  String _summary(CaptureOverview? overview) {
    if (overview == null) return '正在读取采集状态';
    final running = overview.watchers.where((item) => item.running).length;
    final pending = overview.pending;
    return '$running/${overview.watchers.length} 已开启'
        '${pending > 0 ? ' · $pending 条待写入' : ''}';
  }
}

String _labelOf(TxnSource source) => switch (source) {
  TxnSource.notify => '通知自动记账',
  TxnSource.sms => '短信自动记账',
  TxnSource.page => '支付页面记账',
  _ => source.name,
};
