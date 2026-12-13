import 'package:flutter/material.dart';

import '../../application/capture/capture_runner.dart';
import '../../domain/model/ledger_view.dart';
import '../../ports/billing_watcher.dart';
import '../theme/ledger_theme.dart';
import '../theme/page_themes.dart';
import 'ledger_glass_button.dart';
import 'ledger_glass_card.dart';
import 'ledger_dropdown.dart';
import './ledger_form_dialog.dart';
import '../theme/brand_colors.dart';
import 'settings_badge_icon.dart';

/// 采集状态卡：按来源列出权限、服务连接与待写入数量，并提供刷新状态与诊断导出。
/// 默认收起，标题下用「x/y 未开启」「x/y 未运行」或「已开启」概括。
final class CaptureStatusCard extends StatefulWidget {
  const CaptureStatusCard({
    super.key,
    required this.runner,
    this.startExpanded = false,
    this.embedded = false,
  });

  final CaptureRunner runner;
  final bool startExpanded;

  /// 放进高级设置分组卡时不再自带玻璃卡片背景。
  final bool embedded;

  @override
  State<CaptureStatusCard> createState() => _CaptureStatusCardState();
}

class _CaptureStatusCardState extends State<CaptureStatusCard>
    with WidgetsBindingObserver {
  CaptureOverview? _status;
  bool _busy = false;
  final _reconnecting = <TxnSource>{};
  late bool _expanded = widget.startExpanded;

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
      _poll();
    }
  }

  Future<void> _refresh() async {
    final status = await widget.runner.status();
    if (!mounted) return;
    setState(() => _status = status);
  }

  void _toggle() {
    setState(() => _expanded = !_expanded);
  }

  Future<void> _refreshStatus() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await _refresh();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _poll() async {
    if (_busy) return;
    setState(() => _busy = true);
    await widget.runner.poll();
    await _refresh();
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _reconnect(WatcherStatus status, BillingWatcher watcher) async {
    if (_reconnecting.contains(status.source)) return;
    setState(() => _reconnecting.add(status.source));
    try {
      await watcher.start();
      // requestRebind() 在部分厂商 ROM 上会返回成功但不真正绑定，需要等系统
      // 完成一次连接后再判断，并在失败时给出可操作的恢复入口。
      await Future<void>.delayed(const Duration(milliseconds: 700));
      final latest = await watcher.status();
      if (!mounted) return;
      if (latest.running) {
        await _refresh();
        if (!mounted) return;
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('已重新连接')));
        return;
      }
      final reauthorize = await showLedgerDialog<bool>(
        context: context,
        builder: (context) => LedgerFormDialog(
          title: const Text('自动重连失败'),
          confirmLabel: '去重新授权',
          onConfirm: () => Navigator.of(context).pop(true),
          cancelLabel: '稍后再试',
          child: Text(_reconnectHint(status.source)),
        ),
      );
      if (reauthorize == true) {
        await watcher.requestPermission();
      }
    } finally {
      if (mounted) setState(() => _reconnecting.remove(status.source));
    }
  }

  Future<bool> _confirmDiagnostics() async {
    final confirmed = await showLedgerDialog<bool>(
      context: context,
      builder: (context) => LedgerFormDialog(
        title: const Text('导出诊断包？'),
        confirmLabel: '导出',
        onConfirm: () => Navigator.of(context).pop(true),
        child: const Text(
          '诊断包可能包含：截图与支付页的 OCR 文本、采集日志元数据、解析错误与设备信息。'
          '图片原始数据不会写入诊断日志。请只保存或分享给你信任的人。',
        ),
      ),
    );
    return confirmed ?? false;
  }

  Future<void> _exportDiagnostics() async {
    if (_busy) return;
    if (!await _confirmDiagnostics()) return;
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
    if (!await _confirmDiagnostics()) return;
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
    final content = Column(
      children: [
        InkWell(
          onTap: _toggle,
          borderRadius: context.ledgerShapes.chipRadius,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
            child: Row(
              children: [
                const SettingsBadgeIcon(
                  Icons.radar_outlined,
                  SettingsIconColors.blue,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [Text('自动记账采集', style: theme.settingsCardTitle)],
                  ),
                ),
                LedgerPopupMenu<String>(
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
                const SizedBox(height: 4),
                Align(
                  alignment: Alignment.centerRight,
                  child: LedgerGlassButton(
                    onPressed: _busy ? null : _refreshStatus,
                    height: 38,
                    variant: LedgerGlassButtonVariant.transparent,
                    foregroundColor: colors.primary,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_busy)
                          const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        else
                          const Icon(Icons.refresh, size: 18),
                        const SizedBox(width: 6),
                        Text(_busy ? '刷新中…' : '刷新状态'),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
    if (widget.embedded) return content;
    return LedgerGlassCard(child: content);
  }

  Widget _sourceRow(WatcherStatus status) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final granted = status.permissionGranted;
    final disconnected = granted && !status.running;
    final ready = granted && status.running;
    final unsupported = status.setupHint == SetupHint.none;
    final watcher = widget.runner.registry.bySource(status.source);
    return Padding(
      key: ValueKey('capture-source-${status.source.name}'),
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Icon(
            unsupported
                ? Icons.remove_circle_outline
                : ready
                ? Icons.check_circle_outline
                : Icons.error_outline,
            size: 18,
            color: unsupported
                ? colors.onSurfaceVariant
                : ready
                ? colors.primary
                : colors.error,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _labelOf(status.source),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.settingsItemTitle,
            ),
          ),
          if (status.pending > 0)
            Text('待写入 ${status.pending} 条', style: theme.settingsCaption),
          if (disconnected) ...[
            const SizedBox(width: 6),
            Text('服务未连接', style: theme.settingsCaption),
          ],
          if (status.lastEventAt != null) ...[
            const SizedBox(width: 6),
            Text(
              '最近 ${_shortTime(status.lastEventAt!)}',
              style: theme.settingsCaption,
            ),
          ] else if (unsupported) ...[
            const SizedBox(width: 6),
            Text('不支持', style: theme.settingsCaption),
          ] else if (status.setupHint != null) ...[
            const SizedBox(width: 6),
            Text('未收到事件', style: theme.settingsCaption),
          ],
          if (disconnected && watcher != null) ...[
            const SizedBox(width: 4),
            LedgerGlassButton(
              onPressed: _reconnecting.contains(status.source)
                  ? null
                  : () => _reconnect(status, watcher),
              height: 38,
              variant: LedgerGlassButtonVariant.transparent,
              foregroundColor: colors.primary,
              child: Text(
                _reconnecting.contains(status.source) ? '连接中…' : '重新连接',
              ),
            ),
          ] else if (!granted && !unsupported && watcher != null) ...[
            const SizedBox(width: 4),
            LedgerGlassButton(
              onPressed: () => watcher.requestPermission(),
              height: 38,
              variant: LedgerGlassButtonVariant.transparent,
              foregroundColor: colors.primary,
              child: const Text('去开启'),
            ),
          ],
        ],
      ),
    );
  }
}

String _shortTime(DateTime time) {
  final local = time.toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}';
}

String _labelOf(TxnSource source) => switch (source) {
  TxnSource.notify => '通知自动记账',
  TxnSource.sms => '短信自动记账',
  TxnSource.page => '支付页面记账',
  _ => source.name,
};

String _reconnectHint(TxnSource source) => switch (source) {
  TxnSource.notify => '系统没有恢复通知采集连接。请到“通知使用权”中关闭再开启“寄己记通知采集”。',
  TxnSource.page => '系统没有恢复页面采集连接。请到“无障碍”中关闭再开启“寄己记页面识别”。',
  _ => '系统没有恢复采集连接，请到系统权限设置中关闭再重新开启对应权限。',
};
