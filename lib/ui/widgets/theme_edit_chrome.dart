import 'package:flutter/material.dart';

import '../theme/theme_edit_session.dart';
import 'ledger_glass_surface.dart';

/// 预览态顶部工具条：取消 / 亮暗 / 撤销重做 / 确认。
/// 页签切换交给底部缩略图。
final class ThemeEditChrome extends StatelessWidget {
  const ThemeEditChrome({
    super.key,
    required this.session,
    required this.onCancel,
    required this.onConfirm,
    required this.saving,
  });

  final ThemeEditSession session;
  final VoidCallback onCancel;
  final VoidCallback onConfirm;
  final bool saving;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Material(
      type: MaterialType.transparency,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
        child: LedgerGlassSurface(
          color: colors.surfaceContainerHigh,
          radius: 18,
          opacity: 0.96,
          blurSigma: 18,
          border: Border.all(color: colors.outlineVariant),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Row(
            children: [
              TextButton(
                onPressed: saving ? null : onCancel,
                child: const Text('取消'),
              ),
              Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          key: const ValueKey('theme-edit-background'),
                          tooltip: '应用背景',
                          onPressed: session.selected == null
                              ? null
                              : () => session.select(null),
                          icon: const Icon(Icons.wallpaper_outlined, size: 20),
                        ),
                        IconButton(
                          tooltip: session.editingBrightness == Brightness.dark
                              ? '切到亮色'
                              : '切到暗色',
                          onPressed: session.switchBrightness,
                          icon: Icon(
                            session.editingBrightness == Brightness.dark
                                ? Icons.light_mode_outlined
                                : Icons.dark_mode_outlined,
                            size: 20,
                          ),
                        ),
                        IconButton(
                          tooltip: '撤销',
                          onPressed: session.canUndo ? session.undo : null,
                          icon: const Icon(Icons.undo, size: 20),
                        ),
                        IconButton(
                          tooltip: '重做',
                          onPressed: session.canRedo ? session.redo : null,
                          icon: const Icon(Icons.redo, size: 20),
                        ),
                        FilledButton(
                          onPressed: saving ? null : onConfirm,
                          child: Text(saving ? '保存中…' : '确认'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
