import 'package:flutter/material.dart';

import '../../application/capture/capture_runner.dart';
import '../../domain/model/ledger_view.dart';
import '../../ports/billing_watcher.dart';

/// 采集状态卡：权限入口、待写入数量、立即采集与诊断导出。
/// 没有任何来源在运行时默认展开；有来源运行后自动收成一行。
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
      if (!_autoExpanded) {
        _autoExpanded = true;
        _expanded = widget.startExpanded || !status.anyRunning;
      } else if (!widget.startExpanded &&
          status.anyRunning &&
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final overview = _status;
    final notificationsOn = _permissionOf(overview, TxnSource.notify);
    final smsOn = _permissionOf(overview, TxnSource.sms);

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
                          _summary(
                            notificationsOn,
                            smsOn,
                            overview?.pending ?? 0,
                          ),
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  if (!_expanded && !(overview?.anyRunning ?? false))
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
                    '微信 / 支付宝的支付通知与银行短信会先落到本机采集队列，'
                    '再解析成流水。解析失败的原文也会保留，方便回查格式。',
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                  _permissionRow(
                    icon: notificationsOn
                        ? Icons.check_circle_outline
                        : Icons.error_outline,
                    color: notificationsOn ? colors.primary : colors.error,
                    title: '通知读取',
                    value: notificationsOn ? '已开启' : '未开启',
                    action: notificationsOn
                        ? null
                        : TextButton(
                            onPressed: () => _requestPermission(
                              TxnSource.notify,
                            ),
                            child: const Text('去开启'),
                          ),
                  ),
                  _permissionRow(
                    icon: smsOn
                        ? Icons.check_circle_outline
                        : Icons.error_outline,
                    color: smsOn ? colors.primary : colors.error,
                    title: '短信接收',
                    value: smsOn ? '已授权' : '未授权',
                    action: smsOn
                        ? null
                        : TextButton(
                            onPressed: () => _requestPermission(TxnSource.sms),
                            child: const Text('去授权'),
                          ),
                  ),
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
                        icon: const Icon(Icons.ios_share, size: 18),
                        label: const Text('导出诊断'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '采集日志只存在本机；「导出诊断」会把采集日志、账本日志与解析包一起交给你保存。',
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

  Future<void> _requestPermission(TxnSource source) async {
    await widget.runner.registry.bySource(source)?.requestPermission();
  }

  bool _permissionOf(CaptureOverview? overview, TxnSource source) {
    for (final item in overview?.watchers ?? const <WatcherStatus>[]) {
      if (item.source == source) return item.permissionGranted;
    }
    return false;
  }

  String _summary(bool notificationsOn, bool smsOn, int pending) {
    final parts = [
      notificationsOn ? '通知已开启' : '通知未开启',
      smsOn ? '短信已授权' : '短信未授权',
      if (pending > 0) '$pending 条待写入',
    ];
    return parts.join(' · ');
  }

  Widget _permissionRow({
    required IconData icon,
    required Color color,
    required String title,
    required String value,
    required Widget? action,
  }) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: 8),
        Text(title, style: theme.textTheme.bodyMedium),
        const SizedBox(width: 8),
        Text(value, style: theme.textTheme.bodySmall?.copyWith(color: color)),
        const Spacer(),
        ?action,
      ],
    );
  }
}
