import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../domain/theme/theme_tokens.dart';
import '../../ports/device_bridge.dart';
import '../theme/image_palette_io.dart';
import '../theme/ledger_theme.dart';
import '../theme/theme_edit_session.dart';
import 'color_field.dart';
import 'theme_image_picker.dart';

const _pageLabels = {
  ThemePageKind.transactions: '流水',
  ThemePageKind.accounts: '账户',
  ThemePageKind.reports: '报表',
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
  });

  final ThemeEditSession session;
  final DeviceBridge device;

  /// 当前页签可视区域在屏幕上的矩形；页面背景按它取景与预览。
  final Rect? Function()? pageViewport;

  @override
  State<BackgroundEditPanel> createState() => _BackgroundEditPanelState();
}

class _BackgroundEditPanelState extends State<BackgroundEditPanel> {
  ThemeEditSession get session => widget.session;

  bool _autoPalette = false;
  int? _suggestedSeed;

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
    final tokens = session.draft.tokens;
    if (argb == tokens.light?.seed && argb == tokens.dark?.seed) return;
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
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('应用背景', style: theme.textTheme.titleSmall),
          const SizedBox(height: 2),
          Text('所有页面共用的底图或底色；页面单独设置后以页面为准', style: theme.settingsCaption),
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
          const SizedBox(height: 4),
          SwitchListTile.adaptive(
            key: const ValueKey('background-auto-palette'),
            contentPadding: EdgeInsets.zero,
            value: _autoPalette,
            onChanged: (value) => unawaited(_setAutoPalette(value)),
            title: Text('配色跟随背景', style: theme.settingsItemTitle),
            subtitle: Text(
              '用背景主色重算整套颜色；组件自定义颜色会被清空',
              style: theme.settingsCaption,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            '页面背景 · ${_pageLabels[page]}',
            style: theme.textTheme.titleSmall,
          ),
          const SizedBox(height: 2),
          Text('只影响这一页；左右滑动上方页面可切换', style: theme.settingsCaption),
          const SizedBox(height: 8),
          _modeBar(
            key: const ValueKey('background-page-modes'),
            value: pageHasImage
                ? _FillMode.image
                : pageSolid
                ? _FillMode.solid
                : _FillMode.follow,
            values: const [_FillMode.follow, _FillMode.solid, _FillMode.image],
            labelOf: (mode) => switch (mode) {
              _FillMode.follow => '跟随',
              _FillMode.solid => '纯色',
              _FillMode.image => '图片',
            },
            onChanged: (mode) {
              switch (mode) {
                case _FillMode.follow:
                  session.clearPageBackgroundImage(page);
                case _FillMode.solid:
                  session.setPageBackgroundColor(
                    page,
                    _pageColor(tokens, page),
                  );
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
          if (pageHasImage)
            _imageRow(
              key: const ValueKey('background-page-image'),
              bytes: session.draft.pageBackgroundBytes[page],
              onPick: () => unawaited(_pickPageImage(page)),
              onClear: () => session.clearPageBackgroundImage(page),
            )
          else if (pageSolid)
            _colorRow(
              key: const ValueKey('background-page-color'),
              value: tokens.pages[page]?.background?.color,
              fallback: _pageColor(tokens, page),
              onPreview: (color) =>
                  session.previewPageBackgroundColor(page, color),
              onChanged: (color) => session.setPageBackgroundColor(page, color),
            )
          else
            Text('沿用应用背景', style: theme.settingsCaption),
        ],
      ),
    );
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
