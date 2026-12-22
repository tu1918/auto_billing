import 'package:flutter/material.dart';

import '../../domain/theme/image_resource.dart';
import '../../domain/theme/theme_tokens.dart';
import '../../ports/device_bridge.dart';
import '../theme/ledger_theme.dart';
import '../theme/theme_edit_session.dart';
import 'color_field.dart';
import 'page_toolbar.dart';
import 'theme_component_controls.dart';
import 'theme_image_picker.dart';

const _imageKinds = {
  ThemeComponentKind.appBar,
  ThemeComponentKind.assetsCard,
  ThemeComponentKind.card,
  ThemeComponentKind.reportCard,
  ThemeComponentKind.accountRow,
  ThemeComponentKind.txnRow,
};

/// 报表并入流水页后不再是可编辑的独立页面。
const _pageLabels = {
  ThemePageKind.home: '首页',
  ThemePageKind.transactions: '流水',
  ThemePageKind.accounts: '账户',
  ThemePageKind.planning: '规划',
  ThemePageKind.settings: '设置',
  ThemePageKind.plans: '计划管理',
  ThemePageKind.debts: '债务往来',
  ThemePageKind.recurring: '周期管理',
  ThemePageKind.income: '收入',
  ThemePageKind.allocation: '分配',
};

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
    final bytes = await pickAndCropThemeImage(
      context: context,
      device: widget.device,
      session: session,
      label: '组件背景图',
      aspectRatio: _componentAspect(kind),
      anchorRect: session.selectionRect,
      onRawPreview: (image, source) =>
          session.previewComponentImageRaw(kind, image, source),
      onMessage: _message,
    );
    if (bytes == null || !mounted) return;
    final resource = backgroundResourceName(bytes);
    if (resource == null) {
      _message('只支持 PNG / JPG / WebP');
      return;
    }
    final extension = resource.split('.').last;
    session.setComponentImage(kind, bytes, '${kind.name}.$extension');
  }

  void _message(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _pickPageSeed(int initial) async {
    final choice = await showColorPickerDialog(
      context,
      title: '本页种子色',
      initial: initial,
      showPresets: false,
    );
    if (!mounted || choice == null || !choice.confirmed) return;
    final color = choice.color;
    if (color != null) session.updatePageSeed(color);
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
          _seedCustomizer(theme, currentSeed),
          const SizedBox(height: 6),
          Text('背景在设置页「应用背景」里单独配置', style: theme.settingsCaption),
        ],
      ),
    );
  }

  Widget _seedCustomizer(ThemeData theme, int? currentSeed) {
    final color = currentSeed ?? 0xFF123E35;
    final radius = context.ledgerShapes.circular(14);
    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      borderRadius: radius,
      child: InkWell(
        key: const ValueKey('theme-page-seed-custom'),
        borderRadius: radius,
        onTap: () => _pickPageSeed(color),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: Color(color),
                  shape: BoxShape.circle,
                  border: Border.all(color: theme.colorScheme.outlineVariant),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('自定义种子色', style: theme.textTheme.labelLarge),
                    Text('拖动色盘、使用吸管，或输入 HEX', style: theme.settingsCaption),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(colorHex(color), style: theme.settingsCaption),
              const SizedBox(width: 4),
              const Icon(Icons.chevron_right, size: 18),
            ],
          ),
        ),
      ),
    );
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
    final actionExtent = PageToolbar.itemExtentOf(context);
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
                constraints: BoxConstraints.tightFor(
                  width: actionExtent,
                  height: actionExtent,
                ),
                padding: EdgeInsets.zero,
                onPressed: () => session.resetKind(kind),
                icon: Icon(
                  Icons.restart_alt,
                  size: PageToolbar.iconSizeOf(context),
                ),
              ),
              IconButton(
                tooltip: '收起',
                constraints: BoxConstraints.tightFor(
                  width: actionExtent,
                  height: actionExtent,
                ),
                padding: EdgeInsets.zero,
                onPressed: () => session.select(null),
                icon: Icon(
                  Icons.close,
                  size: PageToolbar.iconSizeOf(context),
                ),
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
