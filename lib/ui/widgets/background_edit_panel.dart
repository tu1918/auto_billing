import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../domain/theme/theme_tokens.dart';
import '../../ports/device_bridge.dart';
import '../theme/image_palette_io.dart';
import '../theme/ledger_theme.dart';
import '../theme/theme_edit_session.dart';
import 'color_field.dart';
import 'settings_control_rows.dart';
import 'theme_image_picker.dart';

const _pageLabels = {
  ThemePageKind.home: '首页',
  ThemePageKind.transactions: '流水',
  ThemePageKind.accounts: '账户',
  ThemePageKind.reports: '报表',
  ThemePageKind.planning: '规划',
  ThemePageKind.settings: '设置',
};

/// 背景编辑面板：应用背景与当前页背景各自选纯色或图片。
/// 只改背景层，不提供组件样式入口。
final class BackgroundEditPanel extends StatefulWidget {
  const BackgroundEditPanel({
    super.key,
    required this.session,
    required this.device,
    this.pageViewport,
    this.onPageSelected,
  });

  final ThemeEditSession session;
  final DeviceBridge device;

  /// 当前页签可视区域在屏幕上的矩形；页面背景按它取景与预览。
  final Rect? Function()? pageViewport;

  /// 在背景面板里选页时同步切换真实首页页签。
  final ValueChanged<ThemePageKind>? onPageSelected;

  @override
  State<BackgroundEditPanel> createState() => _BackgroundEditPanelState();
}

class _BackgroundEditPanelState extends State<BackgroundEditPanel> {
  ThemeEditSession get session => widget.session;

  bool _autoPalette = false;
  int? _suggestedSeed;
  _BackgroundScope _scope = _BackgroundScope.app;

  Rect _screenRect() => Offset.zero & MediaQuery.sizeOf(context);

  Future<void> _pickGlobalImage() async {
    final rect = _screenRect();
    final bytes = await pickAndCropThemeImage(
      context: context,
      device: widget.device,
      session: session,
      label: '背景图',
      aspectRatio: rect.width / rect.height,
      anchorRect: rect,
      onRawPreview: (image, source) =>
          session.previewGlobalBackgroundRaw(image, source),
      onMessage: _message,
    );
    if (bytes == null || !mounted) return;
    session.setBackgroundImage(bytes, 'background.png');
    final colors = await imagePaletteFromBytes(bytes);
    if (colors.isEmpty || !mounted) return;
    _suggestedSeed = colors.first;
    if (_autoPalette) _applyAutoPalette(colors.first);
  }

  /// 应用背景换纯色：写入后按需用这个颜色重算整套配色。
  void _setGlobalColor(int color) {
    session.setBackgroundColor(color);
    _suggestedSeed = color;
    if (_autoPalette) _applyAutoPalette(color);
  }

  void _applyAutoPalette(int argb) {
    session.applyBackgroundSeed(argb);
    _message('已按背景主色重设整套配色');
  }

  /// 内联开关：开启时立即按当前背景主色重算，之后换背景自动跟随。
  Future<void> _setAutoPalette(bool value) async {
    setState(() => _autoPalette = value);
    if (!value) return;
    var seed = _suggestedSeed;
    if (seed == null) {
      final bytes = session.draft.backgroundBytes;
      if (bytes != null && mounted) {
        final colors = await imagePaletteFromBytes(bytes);
        if (colors.isNotEmpty) seed = colors.first;
      }
    }
    // 取色期间用户可能已经关掉开关或退出编辑。
    if (!mounted || !_autoPalette) return;
    seed ??= _globalColor(session.draft.tokens);
    _suggestedSeed = seed;
    _applyAutoPalette(seed);
  }

  Future<void> _pickPageImage(ThemePageKind page) async {
    final rect = widget.pageViewport?.call();
    final size = rect?.size ?? MediaQuery.sizeOf(context);
    final bytes = await pickAndCropThemeImage(
      context: context,
      device: widget.device,
      session: session,
      label: '背景图',
      aspectRatio: size.width / size.height,
      anchorRect: rect,
      onRawPreview: (image, source) =>
          session.previewPageBackgroundRaw(page, image, source),
      onMessage: _message,
    );
    if (bytes == null || !mounted) return;
    session.setPageBackgroundImage(page, bytes, '${page.name}.png');
  }

  Future<void> _pickColor({
    required int initial,
    required ValueChanged<int> onPreview,
    required ValueChanged<int> onChanged,
  }) async {
    final choice = await showLiveColorPickerSheet(
      context,
      title: '背景颜色',
      initial: initial,
      onPreview: onPreview,
    );
    session.clearBackgroundPreview();
    if (choice == null || !choice.confirmed) return;
    onChanged(choice.color ?? initial);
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
    final tokens = session.draft.tokens;
    final page = session.page;
    final globalHasImage = tokens.background?.image != null;
    final pageBackground = tokens.pages[page]?.background;
    final pageHasImage = pageBackground?.image != null;
    final pageSolid =
        !pageHasImage &&
        pageBackground != null &&
        (pageBackground.color != null ||
            pageBackground.accent != null ||
            pageBackground.motif != ThemeMotif.none);
    final effect = _scope == _BackgroundScope.app
        ? _globalEffect(tokens, globalHasImage: globalHasImage)
        : _pageEffect(page, hasImage: pageHasImage, hasSolid: pageSolid);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text('编辑范围', style: theme.settingsItemTitle),
              const SizedBox(width: 10),
              Expanded(
                child: _choiceChips<_BackgroundScope>(
                  key: const ValueKey('background-scope'),
                  value: _scope,
                  values: _BackgroundScope.values,
                  labelOf: (scope) =>
                      scope == _BackgroundScope.app ? '整个应用' : '当前页面',
                  onChanged: (scope) {
                    setState(() => _scope = scope);
                    if (scope == _BackgroundScope.page) {
                      widget.onPageSelected?.call(session.page);
                    }
                  },
                ),
              ),
            ],
          ),
          Padding(
            key: const ValueKey('background-effect-summary'),
            padding: const EdgeInsets.only(top: 6, bottom: 2),
            child: Row(
              children: [
                Icon(
                  Icons.visibility_outlined,
                  size: 16,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    effect,
                    key: const ValueKey('background-effect-text'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.settingsCaption,
                  ),
                ),
                IconButton(
                  key: const ValueKey('background-preview-full-page'),
                  onPressed: () => session.setChromeCollapsed(true),
                  tooltip: '查看整页',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.fullscreen_rounded, size: 20),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          if (_scope == _BackgroundScope.app)
            _buildGlobalControls(tokens, globalHasImage: globalHasImage)
          else
            _buildPageControls(
              tokens,
              page,
              hasImage: pageHasImage,
              hasSolid: pageSolid,
            ),
        ],
      ),
    );
  }

  Widget _buildGlobalControls(
    ThemeTokens tokens, {
    required bool globalHasImage,
  }) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('应用背景', style: theme.textTheme.titleSmall),
        const SizedBox(height: 2),
        Text('所有页面默认使用。', style: theme.settingsCaption),
        const SizedBox(height: 8),
        _modeBar(
          key: const ValueKey('background-global-modes'),
          value: globalHasImage ? _FillMode.image : _FillMode.solid,
          values: const [_FillMode.solid, _FillMode.image],
          labelOf: (mode) => mode == _FillMode.solid ? '纯色' : '图片',
          onChanged: (mode) {
            if (mode == _FillMode.solid) {
              _setGlobalColor(_globalColor(tokens));
            } else {
              final bytes = session.draft.backgroundBytes;
              if (bytes != null) {
                session.setBackgroundImage(bytes, 'background.png');
              } else {
                unawaited(_pickGlobalImage());
              }
            }
          },
        ),
        const SizedBox(height: 8),
        if (globalHasImage)
          _imageRow(
            key: const ValueKey('background-global-image'),
            bytes: session.draft.backgroundBytes,
            onPick: () => unawaited(_pickGlobalImage()),
            onClear: session.clearBackgroundImage,
          )
        else
          _colorRow(
            key: const ValueKey('background-global-color'),
            value: tokens.background?.color,
            fallback: _globalColor(tokens),
            onPreview: session.previewBackgroundColor,
            onChanged: _setGlobalColor,
          ),
        if (tokens.background != null &&
            (globalHasImage ||
                tokens.background!.color != null ||
                tokens.background!.accent != null ||
                tokens.background!.motif != ThemeMotif.none))
          _effectControls(page: false, background: tokens.background!),
        const SizedBox(height: 4),
        _AutoPaletteTile(
          key: const ValueKey('background-auto-palette'),
          value: _autoPalette,
          onChanged: (value) => unawaited(_setAutoPalette(value)),
          title: Text('配色随背景更新', style: theme.settingsItemTitle),
          subtitle: Text(
            '换背景时调整整套配色；已单独改过的颜色会被覆盖。',
            style: theme.settingsCaption,
          ),
        ),
      ],
    );
  }

  Widget _buildPageControls(
    ThemeTokens tokens,
    ThemePageKind page, {
    required bool hasImage,
    required bool hasSolid,
  }) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Text('页面', style: theme.settingsItemTitle),
            const SizedBox(width: 10),
            Expanded(
              child: _choiceChips<ThemePageKind>(
                key: const ValueKey('background-page-selector'),
                value: page,
                values: ThemePageKind.values,
                labelOf: (item) => _pageLabels[item]!,
                shortLabelMinWidth: 52,
                onChanged: (selected) {
                  session.page = selected;
                  widget.onPageSelected?.call(selected);
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Text('页面背景', style: theme.textTheme.titleSmall),
        const SizedBox(height: 2),
        Text('只改「${_pageLabels[page]}」这一页。', style: theme.settingsCaption),
        const SizedBox(height: 8),
        _modeBar(
          key: const ValueKey('background-page-modes'),
          value: hasImage
              ? _FillMode.image
              : hasSolid
              ? _FillMode.solid
              : _FillMode.follow,
          values: const [_FillMode.follow, _FillMode.solid, _FillMode.image],
          labelOf: (mode) => switch (mode) {
            _FillMode.follow => '跟随应用',
            _FillMode.solid => '纯色',
            _FillMode.image => '图片',
          },
          onChanged: (mode) {
            switch (mode) {
              case _FillMode.follow:
                session.clearPageBackgroundImage(page);
              case _FillMode.solid:
                session.setPageBackgroundColor(page, _pageColor(tokens, page));
              case _FillMode.image:
                final bytes = session.draft.pageBackgroundBytes[page];
                if (bytes != null) {
                  session.setPageBackgroundImage(
                    page,
                    bytes,
                    '${page.name}.png',
                  );
                } else {
                  unawaited(_pickPageImage(page));
                }
            }
          },
        ),
        const SizedBox(height: 8),
        if (hasImage)
          _imageRow(
            key: const ValueKey('background-page-image'),
            bytes: session.draft.pageBackgroundBytes[page],
            onPick: () => unawaited(_pickPageImage(page)),
            onClear: () => session.clearPageBackgroundImage(page),
          )
        else if (hasSolid)
          _colorRow(
            key: const ValueKey('background-page-color'),
            value: tokens.pages[page]?.background?.color,
            fallback: _pageColor(tokens, page),
            onPreview: (color) =>
                session.previewPageBackgroundColor(page, color),
            onChanged: (color) => session.setPageBackgroundColor(page, color),
          )
        else
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest,
              borderRadius: context.ledgerShapes.circular(12),
            ),
            child: Text('此页沿用整个应用的背景。', style: theme.settingsCaption),
          ),
        if (tokens.pages[page]?.background != null && (hasImage || hasSolid))
          _effectControls(
            page: true,
            background: tokens.pages[page]!.background!,
            pageKind: page,
          ),
      ],
    );
  }

  Widget _effectControls({
    required bool page,
    required ThemeBackground background,
    ThemePageKind? pageKind,
  }) {
    final theme = Theme.of(context);
    final prefix = page ? 'background-page' : 'background-global';
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('背景效果', style: theme.settingsSection),
          SliderRow(
            key: ValueKey('$prefix-opacity'),
            label: '透明度',
            value: background.opacity,
            min: 0.1,
            max: 1,
            divisions: 18,
            format: (value) => '${(value * 100).round()}%',
            onChanged: page
                ? (value) => session.setPageBackgroundOpacity(pageKind!, value)
                : session.setBackgroundOpacity,
          ),
          SliderRow(
            key: ValueKey('$prefix-blur'),
            label: '毛玻璃模糊',
            value: background.blur,
            min: 0,
            max: 40,
            divisions: 40,
            format: (value) => '${value.round()}',
            onChanged: page
                ? (value) => session.setPageBackgroundBlur(pageKind!, value)
                : session.setBackgroundBlur,
          ),
        ],
      ),
    );
  }

  Widget _choiceChips<T>({
    required Key key,
    required T value,
    required List<T> values,
    required String Function(T) labelOf,
    double shortLabelMinWidth = 72,
    required ValueChanged<T> onChanged,
  }) {
    final theme = Theme.of(context);
    return Wrap(
      key: key,
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final item in values)
          Builder(
            builder: (context) {
              final label = labelOf(item);
              return ChoiceChip(
                label: ConstrainedBox(
                  constraints: BoxConstraints(
                    minWidth: label.length > 2 ? 88 : shortLabelMinWidth,
                  ),
                  child: Text(label, textAlign: TextAlign.center),
                ),
                selected: item == value,
                showCheckmark: false,
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                labelPadding: const EdgeInsets.symmetric(horizontal: 2),
                padding: const EdgeInsets.symmetric(horizontal: 5),
                backgroundColor: theme.colorScheme.surfaceContainerHighest,
                selectedColor: theme.colorScheme.primary.withValues(
                  alpha: 0.14,
                ),
                side: BorderSide(
                  color: item == value
                      ? theme.colorScheme.primary.withValues(alpha: 0.36)
                      : theme.colorScheme.outlineVariant.withValues(alpha: 0.7),
                ),
                shape: const StadiumBorder(),
                labelStyle: theme.textTheme.labelMedium?.copyWith(
                  color: item == value
                      ? theme.colorScheme.primary
                      : theme.colorScheme.onSurfaceVariant,
                ),
                onSelected: (_) => onChanged(item),
              );
            },
          ),
      ],
    );
  }

  String _globalEffect(ThemeTokens tokens, {required bool globalHasImage}) {
    if (globalHasImage) return '正在预览整个应用：图片背景';
    final color = tokens.background?.color;
    if (color != null) {
      return '正在预览整个应用：纯色 ${colorHex(color)}';
    }
    return '正在预览整个应用：跟随当前主题配色';
  }

  String _pageEffect(
    ThemePageKind page, {
    required bool hasImage,
    required bool hasSolid,
  }) {
    final label = _pageLabels[page]!;
    if (hasImage) return '正在预览$label页：独立图片背景';
    if (hasSolid) {
      final color = session.draft.tokens.pages[page]?.background?.color;
      return color == null
          ? '正在预览$label页：独立页面背景'
          : '正在预览$label页：独立纯色 ${colorHex(color)}';
    }
    return '正在预览$label页：沿用整个应用背景';
  }

  int _globalColor(ThemeTokens tokens) =>
      tokens.background?.color ??
      Theme.of(context).colorScheme.surface.toARGB32();

  int _pageColor(ThemeTokens tokens, ThemePageKind page) {
    final background = tokens.pages[page]?.background;
    return background?.color ??
        tokens.pages[page]?.lightSeed ??
        tokens.light?.seed ??
        Theme.of(context).colorScheme.surface.toARGB32();
  }

  Widget _modeBar<T>({
    Key? key,
    required T value,
    required List<T> values,
    required String Function(T) labelOf,
    required ValueChanged<T> onChanged,
  }) {
    return SegmentedButton<T>(
      key: key,
      showSelectedIcon: false,
      segments: [
        for (final item in values)
          ButtonSegment<T>(value: item, label: Text(labelOf(item))),
      ],
      selected: {value},
      onSelectionChanged: (selection) => onChanged(selection.first),
    );
  }

  Widget _colorRow({
    Key? key,
    required int? value,
    required int fallback,
    required ValueChanged<int> onPreview,
    required ValueChanged<int> onChanged,
  }) {
    final theme = Theme.of(context);
    final color = value == null ? null : Color(value);
    return InkWell(
      key: key,
      borderRadius: context.ledgerShapes.circular(12),
      onTap: () async {
        await _pickColor(
          initial: value ?? fallback,
          onPreview: onPreview,
          onChanged: onChanged,
        );
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: color ?? theme.colorScheme.surfaceContainerHighest,
                borderRadius: context.ledgerShapes.circular(8),
                border: Border.all(color: theme.colorScheme.outlineVariant),
              ),
            ),
            const SizedBox(width: 10),
            Text(
              color == null ? '选择颜色' : colorHex(value!),
              style: theme.settingsItemTitle,
            ),
            const Spacer(),
            Icon(
              Icons.chevron_right,
              size: 20,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }

  Widget _imageRow({
    Key? key,
    required Uint8List? bytes,
    required VoidCallback onPick,
    required VoidCallback onClear,
  }) {
    final theme = Theme.of(context);
    return Row(
      key: key,
      children: [
        ClipRRect(
          borderRadius: context.ledgerShapes.circular(10),
          child: SizedBox(
            width: 64,
            height: 44,
            child: bytes != null
                ? Image.memory(bytes, fit: BoxFit.cover)
                : ColoredBox(
                    color: theme.colorScheme.surfaceContainerHighest,
                    child: Icon(
                      Icons.image_outlined,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(child: Text('已选择图片', style: theme.settingsItemTitle)),
        TextButton(
          key: const ValueKey('background-image-pick'),
          onPressed: onPick,
          child: const Text('更换'),
        ),
        IconButton(
          tooltip: '清除背景图',
          onPressed: onClear,
          icon: const Icon(Icons.delete_outline, size: 20),
        ),
      ],
    );
  }
}

enum _FillMode { follow, solid, image }

enum _BackgroundScope { app, page }

/// 自动配色用原生开关，避免玻璃开关在真机上被焦点/手势层吞掉点击。
final class _AutoPaletteTile extends StatelessWidget {
  const _AutoPaletteTile({
    super.key,
    required this.value,
    required this.onChanged,
    required this.title,
    required this.subtitle,
  });

  final bool value;
  final ValueChanged<bool> onChanged;
  final Widget title;
  final Widget subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final control = Switch.adaptive(
      key: const ValueKey('background-auto-palette-switch'),
      value: value,
      onChanged: onChanged,
      activeTrackColor: colors.primary,
      inactiveTrackColor: colors.surfaceContainerHighest,
      activeThumbColor: colors.onPrimary,
      inactiveThumbColor: colors.surfaceBright,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onChanged(!value),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [title, const SizedBox(height: 2), subtitle],
            ),
          ),
        ),
        const SizedBox(width: 12),
        SizedBox(width: 60, height: 44, child: Center(child: control)),
      ],
    );
  }
}
