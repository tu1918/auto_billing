import 'package:flutter/material.dart';

import '../../ports/device_bridge.dart';
import '../theme/ledger_theme.dart';
import '../theme/theme_edit_session.dart';
import 'theme_edit_chrome.dart';
import 'theme_edit_panel.dart';

/// 外观编辑的下托盘：可拖动调整高度，顶部是编辑工具条，
/// 内容按当前选中项展示组件配置或页面背景。
///
/// 面板通过 [GlobalKey] 固定在同一个子树里，收起 / 展开时只换位置，
/// 不销毁内部状态（例如背景自动配色开关）。
final class ThemeEditTray extends StatefulWidget {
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
    this.compact = false,
    this.onToggleCompact,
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

  /// 收起态只保留工具条，页面完整露出。
  final bool compact;

  final VoidCallback? onToggleCompact;

  @override
  State<ThemeEditTray> createState() => _ThemeEditTrayState();
}

class _ThemeEditTrayState extends State<ThemeEditTray> {
  final _panelKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final chrome = Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 2),
      child: ThemeEditChrome(
        session: widget.session,
        onCancel: widget.onCancel,
        onConfirm: widget.onConfirm,
        saving: widget.saving,
      ),
    );
    final handle = Semantics(
      label: widget.compact ? '展开编辑面板' : '拖动调整面板高度，点按收起编辑面板',
      button: true,
      child: GestureDetector(
        key: const ValueKey('theme-edit-tray-handle'),
        behavior: HitTestBehavior.opaque,
        onTap: widget.onToggleCompact,
        onVerticalDragUpdate: (details) => widget.onDragBy(details.delta.dy),
        onVerticalDragEnd: (_) => widget.onDragEnd(),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colors.onSurfaceVariant.withValues(alpha: 0.4),
                    borderRadius: context.ledgerShapes.exact(2),
                  ),
                ),
                const SizedBox(width: 6),
                AnimatedRotation(
                  turns: widget.compact ? 0.5 : 0,
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  child: Icon(
                    Icons.keyboard_arrow_down,
                    size: 16,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    final body = widget.compact
        ? SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                handle,
                chrome,
                SizedBox(
                  height: 0,
                  width: double.infinity,
                  child: Offstage(offstage: true, child: _panel()),
                ),
              ],
            ),
          )
        : SizedBox(
            height: widget.height,
            child: Column(
              children: [
                handle,
                chrome,
                Expanded(child: SafeArea(top: false, child: _panel())),
              ],
            ),
          );

    return AnimatedSize(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      alignment: Alignment.bottomCenter,
      clipBehavior: Clip.hardEdge,
      child: Material(
        key: ValueKey(
          widget.compact ? 'theme-edit-tray-compact' : 'theme-edit-tray',
        ),
        color: colors.surfaceContainerHigh,
        elevation: 14,
        shadowColor: colors.shadow.withValues(alpha: 0.28),
        borderRadius: context.ledgerShapes.sheetRadius,
        clipBehavior: Clip.antiAlias,
        child: body,
      ),
    );
  }

  Widget _panel() => KeyedSubtree(
    key: _panelKey,
    child:
        widget.panel ??
        ThemeEditPanel(session: widget.session, device: widget.device),
  );
}
