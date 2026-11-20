import 'package:flutter/material.dart';

import '../../ports/device_bridge.dart';
import '../theme/ledger_theme.dart';
import '../theme/theme_edit_session.dart';
import 'theme_edit_chrome.dart';
import 'theme_edit_panel.dart';

/// 外观编辑的下托盘：可拖动调整高度，顶部是编辑工具条，
/// 内容按当前选中项展示组件配置或页面背景。
final class ThemeEditTray extends StatelessWidget {
  const ThemeEditTray({
    super.key,
    required this.session,
    required this.device,
    required this.height,
    required this.onDragBy,
    required this.onDragEnd,
    required this.onCancel,
    required this.onConfirm,
    required this.saving,
    this.panel,
  });

  final ThemeEditSession session;
  final DeviceBridge device;
  final double height;
  final ValueChanged<double> onDragBy;
  final VoidCallback onDragEnd;
  final VoidCallback onCancel;
  final VoidCallback onConfirm;
  final bool saving;

  /// 面板内容；为 null 时是组件配置面板，背景编辑换成背景面板。
  final Widget? panel;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      height: height,
      child: Material(
        color: colors.surfaceContainerHigh,
        elevation: 14,
        shadowColor: colors.shadow.withValues(alpha: 0.28),
        borderRadius: context.ledgerShapes.sheetRadius,
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            Semantics(
              label: '拖动调整面板高度',
              child: GestureDetector(
                key: const ValueKey('theme-edit-tray-handle'),
                behavior: HitTestBehavior.opaque,
                onVerticalDragUpdate: (details) => onDragBy(details.delta.dy),
                onVerticalDragEnd: (_) => onDragEnd(),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: colors.onSurfaceVariant.withValues(alpha: 0.4),
                        borderRadius: context.ledgerShapes.exact(2),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 2),
              child: ThemeEditChrome(
                session: session,
                onCancel: onCancel,
                onConfirm: onConfirm,
                saving: saving,
              ),
            ),
            Expanded(
              child: SafeArea(
                top: false,
                child:
                    panel ??
                    ThemeEditPanel(session: session, device: device),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
