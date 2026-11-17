import 'dart:async';

import 'package:flutter/material.dart';

import '../../application/capture/capture_runner.dart';
import '../../application/usecases/ui_prefs.dart';
import '../../domain/model/ledger_view.dart';
import '../theme/ledger_theme.dart';

/// 页面识别没就绪时的首页提示。
///
/// 只看页面来源自己的状态，不用另外读设置：`permissionGranted` 是系统授权，
/// `running` 是服务真的连上了。系统更新、被 ROM 清理、用户主动关闭都会让
/// 后两者对不上，而设置页里的开关看起来仍然是开的。
final class PageCaptureAlertCard extends StatefulWidget {
  const PageCaptureAlertCard({
    super.key,
    required this.runner,
    required this.onEnable,
    this.prefs,
    this.onOpenSettings,
    this.dismissed = false,
    this.onDismiss,
  });

  final CaptureRunner runner;

  /// 打开系统无障碍页，由用户自己把服务打开。
  final VoidCallback onEnable;

  /// 页面文字读取与截图识别开关；不传时按已开启处理。
  final UiPrefsUseCase? prefs;
  final VoidCallback? onOpenSettings;

  /// 由上层保存的“本次会话不再提示”，切页签或重建后仍然生效。
  final bool dismissed;
  final VoidCallback? onDismiss;

  @override
  State<PageCaptureAlertCard> createState() => _PageCaptureAlertCardState();
}

enum _AlertKind { none, permissionMissing, pageReadOff, notRunning }

class _PageCaptureAlertCardState extends State<PageCaptureAlertCard>
    with WidgetsBindingObserver {
  _AlertKind _kind = _AlertKind.none;

  /// 用户点「稍后处理」后本次会话不再打扰，下次启动重新检查。
  bool _dismissed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_check());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 从系统设置回来时状态可能刚变，回前台重新读一次。
    if (state == AppLifecycleState.resumed) unawaited(_check());
  }

  Future<void> _check() async {
    final overview = await widget.runner.status();
    final page = overview.watchers
        .where((item) => item.source == TxnSource.page)
        .firstOrNull;
    final kind = page == null
        ? _AlertKind.none
        : !page.permissionGranted
        ? _AlertKind.permissionMissing
        : !(widget.prefs?.pageReadEnabled ?? true)
        ? _AlertKind.pageReadOff
        : page.running
        ? _AlertKind.none
        : _AlertKind.notRunning;
    if (!mounted || kind == _kind) return;
    setState(() => _kind = kind);
  }

  @override
  Widget build(BuildContext context) {
    if (_kind == _AlertKind.none || _dismissed || widget.dismissed) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final message = switch (_kind) {
      _AlertKind.permissionMissing => '页面识别已关闭，自动记账不会生效',
      _AlertKind.pageReadOff => '页面文字读取已关闭，自动记账不会生效',
      _AlertKind.notRunning => '页面识别未在运行，自动记账已暂停',
      _AlertKind.none => '',
    };
    final action = _kind == _AlertKind.pageReadOff ? widget.onOpenSettings : widget.onEnable;
    final foreground = colors.onErrorContainer;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Material(
        color: colors.errorContainer,
        borderRadius: context.ledgerShapes.tileRadius,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
          child: Row(
            children: [
              Icon(Icons.visibility_off_outlined, size: 20, color: foreground),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  message,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: foreground,
                  ),
                ),
              ),
              TextButton(
                onPressed: action,
                style: TextButton.styleFrom(foregroundColor: foreground),
                child: Text(
                  _kind == _AlertKind.pageReadOff ? '去设置' : '开启',
                ),
              ),
              IconButton(
                onPressed: () {
                  setState(() => _dismissed = true);
                  widget.onDismiss?.call();
                },
                tooltip: '稍后处理',
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.close, size: 18, color: foreground),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
