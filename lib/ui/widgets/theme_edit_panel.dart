import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../domain/theme/image_resource.dart';
import '../../domain/theme/theme_tokens.dart';
import '../../ports/device_bridge.dart';
import '../theme/ledger_theme.dart';
import '../theme/theme_edit_session.dart';
import 'image_crop_dialog.dart';
import 'theme_component_controls.dart';

const _imageKinds = {
  ThemeComponentKind.appBar,
  ThemeComponentKind.assetsCard,
  ThemeComponentKind.card,
  ThemeComponentKind.reportCard,
  ThemeComponentKind.accountRow,
  ThemeComponentKind.txnRow,
};

const _pageLabels = {
  ThemePageKind.transactions: '流水',
  ThemePageKind.accounts: '账户',
  ThemePageKind.reports: '报表',
  ThemePageKind.settings: '设置',
};

const _presetSeeds = [
  0xFF123E35,
  0xFF3557A8,
  0xFF7B4DAB,
  0xFFB3472E,
  0xFF2E6E4E,
  0xFF8A6D3B,
  0xFF37474F,
  0xFF5D4037,
];

/// 编辑态底部面板：未选中时给「本页」卡片（种子色、本页与全局背景、重置）；
/// 选中后先给背景图、背景色、毛玻璃，其余字段收在“更多”里。
final class ThemeEditPanel extends StatefulWidget {
  const ThemeEditPanel({
    super.key,
    required this.session,
    required this.device,
  });

  final ThemeEditSession session;
  final DeviceBridge device;

  @override
  State<ThemeEditPanel> createState() => _ThemeEditPanelState();
}

class _ThemeEditPanelState extends State<ThemeEditPanel> {
  int _stroke = 0;
  DateTime _lastChange = DateTime.fromMillisecondsSinceEpoch(0);

  static const _maxImageBytes = 4 * 1024 * 1024;

  ThemeEditSession get session => widget.session;

  void _changed(ThemeComponentStyle style) {
    final kind = session.selected;
    if (kind == null) return;
    final now = DateTime.now();
    if (now.difference(_lastChange) > const Duration(milliseconds: 400)) {
      _stroke++;
    }
    _lastChange = now;
    session.updateStyle(kind, style, coalesceKey: '${kind.name}-$_stroke');
  }

  Future<void> _pickImage(ThemeComponentKind kind) async {
    try {
      final picked = await widget.device.pickBackgroundImage();
      if (picked == null || !mounted) return;
      if (picked.length > _maxImageBytes) {
        _message('组件背景图超过 4MB');
        return;
      }
      if (backgroundResourceName(picked) == null) {
        _message('只支持 PNG / JPG / WebP');
        return;
      }
      final bytes = await _cropComponentImage(picked, kind);
      if (bytes == null || !mounted) return;
      if (bytes.length > _maxImageBytes) {
        _message('裁切后的组件背景图超过 4MB');
        return;
      }
      final resource = backgroundResourceName(bytes);
      if (resource == null) {
        _message('只支持 PNG / JPG / WebP');
        return;
      }
      final extension = resource.split('.').last;
      session.setComponentImage(kind, bytes, '${kind.name}.$extension');
    } catch (error) {
      _message('选择图片失败：$error');
    }
  }

  void _message(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final selected = session.selected;
    return Material(
      type: MaterialType.transparency,
      child: selected == null ? _pageCard(theme) : _controls(theme, selected),
    );
  }

  Widget _pageCard(ThemeData theme) {
    final page = session.page;
    final tokens = session.draft.tokens;
    final palette = session.editingBrightness == Brightness.dark
        ? tokens.dark
        : tokens.light;
    final currentSeed =
        (session.editingBrightness == Brightness.dark
            ? tokens.pages[page]?.darkSeed
            : tokens.pages[page]?.lightSeed) ??
        palette?.seed;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '本页：${_pageLabels[page]}',
                  style: theme.textTheme.titleMedium,
                ),
              ),
              TextButton(
                key: const ValueKey('theme-page-reset'),
                onPressed: session.pageHasOverrides
                    ? session.resetPageOverrides
                    : null,
                child: const Text('重置本页'),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text('种子色只影响这一页', style: theme.settingsCaption),
          const SizedBox(height: 8),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              for (var i = 0; i < _presetSeeds.length; i++)
                _SeedSwatch(
                  key: ValueKey('theme-page-seed-$i'),
                  color: _presetSeeds[i],
                  selected: currentSeed == _presetSeeds[i],
                  onTap: () => session.updatePageSeed(_presetSeeds[i]),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text('背景在设置页「应用背景」里单独配置', style: theme.settingsCaption),
        ],
      ),
    );
  }

  Future<Uint8List?> _cropComponentImage(
    Uint8List bytes,
    ThemeComponentKind kind,
  ) async {
    final resource = '${kind.name}.png';
    final result = await showDialog<Uint8List>(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.transparent,
      builder: (_) => ImageCropDialog(
        bytes: bytes,
        aspectRatio: _componentAspect(kind),
        // 取景框贴住组件长按时的真实位置，预览也只亮这一块。
        anchorRect: session.selectionRect,
        maxBytes: _maxImageBytes,
        onPreview: (preview) =>
            session.previewComponentImage(kind, preview, resource),
        onPreviewDismissed: session.clearBackgroundPreview,
      ),
    );
    session.clearBackgroundPreview();
    return result;
  }

  /// 组件取景按它当前在屏幕上的实际比例；拿不到时退回常见形状。
  double _componentAspect(ThemeComponentKind kind) {
    final size = session.selectionSize;
    if (size != null) return size.width / size.height;
    return switch (kind) {
      ThemeComponentKind.appBar => 4,
      ThemeComponentKind.assetsCard ||
      ThemeComponentKind.card ||
      ThemeComponentKind.reportCard => 2,
      _ => 4,
    };
  }

  Widget _controls(ThemeData theme, ThemeComponentKind kind) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(_iconOf(kind), size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  componentKindLabels[kind] ?? kind.name,
                  style: theme.textTheme.titleMedium,
                ),
              ),
              IconButton(
                tooltip: '恢复此组件',
                onPressed: () => session.resetKind(kind),
                icon: const Icon(Icons.restart_alt, size: 20),
              ),
              IconButton(
                tooltip: '收起',
                onPressed: () => session.select(null),
                icon: const Icon(Icons.close, size: 20),
              ),
            ],
          ),
          if (_imageKinds.contains(kind)) ...[
            const SizedBox(height: 4),
            _imageRow(theme, kind),
          ],
          const SizedBox(height: 6),
          ThemeComponentControls(
            kind: kind,
            style: _styleOf(kind),
            tokens: session.draft.tokens,
            onChanged: _changed,
            keyPrefix: 'theme-edit',
          ),
        ],
      ),
    );
  }

  Widget _imageRow(ThemeData theme, ThemeComponentKind kind) {
    final bytes = session.draft.componentImageBytes[kind];
    final provider = context.ledgerComponentImage(kind);
    final preview = bytes != null
        ? Image.memory(bytes, fit: BoxFit.cover)
        : provider != null
        ? Image(image: provider, fit: BoxFit.cover)
        : ColoredBox(
            color: theme.colorScheme.surfaceContainerHighest,
            child: Icon(
              Icons.image_outlined,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          );
    return Row(
      children: [
        ClipRRect(
          borderRadius: context.ledgerShapes.circular(10),
          child: SizedBox(width: 64, height: 44, child: preview),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('背景图', style: theme.textTheme.labelLarge),
              Text('铺满这一类组件的表面', style: theme.settingsCaption),
            ],
          ),
        ),
        TextButton(
          key: ValueKey('theme-image-pick-${kind.name}'),
          onPressed: () => _pickImage(kind),
          child: Text(bytes == null && provider == null ? '选择' : '更换'),
        ),
        if (bytes != null || provider != null)
          IconButton(
            tooltip: '清除背景图',
            onPressed: () => session.clearComponentImage(kind),
            icon: const Icon(Icons.delete_outline, size: 20),
          ),
      ],
    );
  }

  ThemeComponentStyle _styleOf(ThemeComponentKind kind) {
    // 控件要显示用户当前看到的样式：页面级组件取「页面覆盖合并全局」。
    final resolved = session.draft.tokens.resolveForPage(session.page);
    final styles = session.editingBrightness == Brightness.dark
        ? resolved.darkComponentStyles
        : resolved.lightComponentStyles;
    return styles[kind] ?? const ThemeComponentStyle();
  }

  IconData _iconOf(ThemeComponentKind kind) => switch (kind) {
    ThemeComponentKind.appBar => Icons.web_asset,
    ThemeComponentKind.assetsCard => Icons.account_balance_wallet_outlined,
    ThemeComponentKind.card => Icons.dashboard_outlined,
    ThemeComponentKind.reportCard => Icons.insights_outlined,
    ThemeComponentKind.accountRow => Icons.list_alt,
    ThemeComponentKind.txnRow => Icons.receipt_long_outlined,
    ThemeComponentKind.navigation => Icons.space_dashboard_outlined,
    _ => Icons.widgets_outlined,
  };
}

final class _SeedSwatch extends StatelessWidget {
  const _SeedSwatch({
    super.key,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final int color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      customBorder: const CircleBorder(),
      child: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: Color(color),
          shape: BoxShape.circle,
          border: Border.all(
            color: selected ? colors.tertiary : colors.outlineVariant,
            width: selected ? 3 : 1,
          ),
        ),
        child: selected
            ? Icon(Icons.check, size: 18, color: colors.onTertiary)
            : null,
      ),
    );
  }
}
