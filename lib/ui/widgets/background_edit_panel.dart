import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../domain/theme/image_resource.dart';
import '../../domain/theme/theme_tokens.dart';
import '../../ports/device_bridge.dart';
import '../theme/image_palette_io.dart';
import '../theme/ledger_theme.dart';
import '../theme/theme_edit_session.dart';
import 'color_field.dart';
import 'image_crop_dialog.dart';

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
  });

  final ThemeEditSession session;
  final DeviceBridge device;

  @override
  State<BackgroundEditPanel> createState() => _BackgroundEditPanelState();
}

class _BackgroundEditPanelState extends State<BackgroundEditPanel> {
  static const _maxImageBytes = 4 * 1024 * 1024;

  ThemeEditSession get session => widget.session;

  Future<Uint8List?> _crop(Uint8List bytes, {ThemePageKind? page}) async {
    final size = MediaQuery.sizeOf(context);
    final aspect = size.width > 0 && size.height > 0
        ? size.width / size.height
        : 0.5;
    final resource = page == null ? 'background.png' : '${page.name}.png';
    final result = await showDialog<Uint8List>(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.transparent,
      builder: (_) => ImageCropDialog(
        bytes: bytes,
        aspectRatio: aspect,
        maxBytes: _maxImageBytes,
        onPreview: (preview) => page == null
            ? session.previewGlobalBackground(preview, resource)
            : session.previewPageBackground(page, preview, resource),
        onPreviewDismissed: session.clearBackgroundPreview,
      ),
    );
    session.clearBackgroundPreview();
    return result;
  }

  Future<Uint8List?> _pickCropped({ThemePageKind? page}) async {
    try {
      final picked = await widget.device.pickBackgroundImage();
      if (picked == null || !mounted) return null;
      if (picked.length > _maxImageBytes) {
        _message('背景图超过 4MB');
        return null;
      }
      if (backgroundResourceName(picked) == null) {
        _message('只支持 PNG / JPG / WebP');
        return null;
      }
      final cropped = await _crop(picked, page: page);
      if (cropped == null || !mounted) return null;
      if (cropped.length > _maxImageBytes) {
        _message('裁切后的背景图超过 4MB');
        return null;
      }
      return backgroundResourceName(cropped) == null ? null : cropped;
    } catch (error) {
      _message('选择图片失败：$error');
      return null;
    }
  }

  Future<void> _pickGlobalImage() async {
    final bytes = await _pickCropped();
    if (bytes == null || !mounted) return;
    session.setBackgroundImage(bytes, 'background.png');
    final colors = await imagePaletteFromBytes(bytes);
    if (colors.isEmpty || !mounted) return;
    await _askAutoPalette(colors.first);
  }

  /// 应用背景换纯色：写入后问一次要不要按这个颜色重算整套配色。
  Future<void> _setGlobalColor(int color) async {
    session.setBackgroundColor(color);
    await _askAutoPalette(color);
  }

  /// 背景变了以后询问是否按背景主色自动配色；当前种子已经是它就不再问。
  Future<void> _askAutoPalette(int argb) async {
    if (!mounted) return;
    final tokens = session.draft.tokens;
    if (argb == tokens.light?.seed && argb == tokens.dark?.seed) return;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('按背景自动配色？'),
        content: Text(
          '用背景主色 ${colorHex(argb)} 重算整套颜色；'
          '组件上单独设置的颜色会被清空。',
        ),
        actions: [
          TextButton(
            key: const ValueKey('background-auto-color-keep'),
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('保持当前配色'),
          ),
          FilledButton(
            key: const ValueKey('background-auto-color-apply'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('自动配色'),
          ),
        ],
      ),
    );
    if (accepted != true || !mounted) return;
    session.applyBackgroundSeed(argb);
    _message('已按背景重设整套配色');
  }

  Future<void> _pickPageImage(ThemePageKind page) async {
    final bytes = await _pickCropped(page: page);
    if (bytes == null || !mounted) return;
    session.setPageBackgroundImage(page, bytes, '${page.name}.png');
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
                unawaited(_setGlobalColor(_globalColor(tokens)));
              } else {
                final bytes = session.draft.backgroundBytes;
                if (bytes != null) {
                  session.setBackgroundImage(bytes, 'background.png');
                } else {
                  _pickGlobalImage();
                }
              }
            },
          ),
          const SizedBox(height: 8),
          if (globalHasImage)
            _imageRow(
              key: const ValueKey('background-global-image'),
              bytes: session.draft.backgroundBytes,
              onPick: _pickGlobalImage,
              onClear: session.clearBackgroundImage,
            )
          else
            _colorRow(
              key: const ValueKey('background-global-color'),
              value: tokens.background?.color,
              fallback: _globalColor(tokens),
              onChanged: (color) => unawaited(_setGlobalColor(color)),
            ),
          const SizedBox(height: 16),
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
                    _pickPageImage(page);
                  }
              }
            },
          ),
          const SizedBox(height: 8),
          if (pageHasImage)
            _imageRow(
              key: const ValueKey('background-page-image'),
              bytes: session.draft.pageBackgroundBytes[page],
              onPick: () => _pickPageImage(page),
              onClear: () => session.clearPageBackgroundImage(page),
            )
          else if (pageSolid)
            _colorRow(
              key: const ValueKey('background-page-color'),
              value: tokens.pages[page]?.background?.color,
              fallback: _pageColor(tokens, page),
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
    required ValueChanged<int> onChanged,
  }) {
    final theme = Theme.of(context);
    final color = value == null ? null : Color(value);
    return InkWell(
      key: key,
      borderRadius: context.ledgerShapes.circular(12),
      onTap: () async {
        final choice = await showColorPickerDialog(
          context,
          title: '背景颜色',
          initial: value ?? fallback,
          showPresets: false,
        );
        if (choice == null || !choice.confirmed) return;
        onChanged(choice.color ?? fallback);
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
