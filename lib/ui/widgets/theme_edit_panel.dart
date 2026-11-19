import 'package:flutter/material.dart';

import '../../domain/theme/image_resource.dart';
import '../../domain/theme/theme_tokens.dart';
import '../../ports/device_bridge.dart';
import '../theme/ledger_theme.dart';
import '../theme/theme_edit_session.dart';
import 'ledger_glass_surface.dart';
import 'theme_component_controls.dart';

const _imageKinds = {
  ThemeComponentKind.appBar,
  ThemeComponentKind.assetsCard,
  ThemeComponentKind.card,
  ThemeComponentKind.reportCard,
  ThemeComponentKind.accountRow,
  ThemeComponentKind.txnRow,
};

const _inPlaceKinds = [
  ThemeComponentKind.appBar,
  ThemeComponentKind.assetsCard,
  ThemeComponentKind.card,
  ThemeComponentKind.reportCard,
  ThemeComponentKind.accountRow,
  ThemeComponentKind.txnRow,
  ThemeComponentKind.navigation,
];

/// 编辑态底部面板：未选中时给类别入口；选中后先给背景图、背景色、毛玻璃，
/// 其余字段收在“更多”里。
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
  bool _advanced = false;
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
    session.updateStyle(
      kind,
      style,
      coalesceKey: '${kind.name}-$_stroke',
    );
  }

  Future<void> _pickImage(ThemeComponentKind kind) async {
    try {
      final bytes = await widget.device.pickBackgroundImage();
      if (bytes == null || !mounted) return;
      if (bytes.length > _maxImageBytes) {
        _message('组件背景图超过 4MB');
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
    return LedgerGlassSurface(
      color: theme.colorScheme.surfaceContainerLow,
      radius: context.ledgerShapes.panel,
      opacity: 0.98,
      blurSigma: 16,
      border: Border.all(color: theme.colorScheme.outlineVariant),
      child: Material(
        type: MaterialType.transparency,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.46,
          ),
          child: selected == null
              ? _kindPicker(theme)
              : _controls(theme, selected),
        ),
      ),
    );
  }

  Widget _kindPicker(ThemeData theme) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('点一下页面上的组件', style: theme.textTheme.titleSmall),
          const SizedBox(height: 4),
          Text(
            '也可以从下面直接选一类；改的是全应用同类组件。',
            style: theme.settingsCaption,
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final kind in _inPlaceKinds)
                ActionChip(
                  avatar: Icon(_iconOf(kind), size: 16),
                  label: Text(componentKindLabels[kind] ?? kind.name),
                  onPressed: () => session.select(kind),
                ),
            ],
          ),
        ],
      ),
    );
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
            showAdvanced: _advanced,
            onChanged: _changed,
            keyPrefix: 'theme-edit',
          ),
          const SizedBox(height: 4),
          TextButton.icon(
            onPressed: () => setState(() => _advanced = !_advanced),
            icon: Icon(
              _advanced ? Icons.expand_less : Icons.tune,
              size: 18,
            ),
            label: Text(_advanced ? '收起更多' : '更多设置'),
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
              Text(
                '铺满这一类组件的表面',
                style: theme.settingsCaption,
              ),
            ],
          ),
        ),
        TextButton(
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
    final styles = session.editingBrightness == Brightness.dark
        ? session.draft.tokens.darkComponentStyles
        : session.draft.tokens.lightComponentStyles;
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
