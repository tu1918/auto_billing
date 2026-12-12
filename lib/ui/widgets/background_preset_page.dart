import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../domain/theme/theme_tokens.dart';
import '../../ports/device_bridge.dart';
import '../theme/image_palette_io.dart';
import '../theme/ledger_theme.dart';
import '../theme/page_themes.dart';
import '../theme/theme_edit_session.dart';
import 'color_field.dart';
import 'ledger_controls.dart';
import 'ledger_glass_adaptation.dart';
import 'theme_image_picker.dart';

const _pageLabels = {
  ThemePageKind.home: '首页',
  ThemePageKind.transactions: '流水',
  ThemePageKind.accounts: '账户',
  ThemePageKind.reports: '报表',
  ThemePageKind.planning: '规划',
  ThemePageKind.settings: '设置',
};

enum _FillMode { follow, solid, image }

enum _ApplyTarget {
  all('全部页面'),
  home('首页'),
  transactions('流水'),
  accounts('账户'),
  reports('报表'),
  planning('规划'),
  settings('设置');

  const _ApplyTarget(this.label);

  final String label;
}

final class _BackgroundPreset {
  const _BackgroundPreset({
    required this.id,
    required this.label,
    required this.background,
    this.imageBytes,
  });

  final String id;
  final String label;

  /// null 表示跟随当前主题配色，不画自定义背景层。
  final ThemeBackground? background;
  final Uint8List? imageBytes;

  _BackgroundPreset copyWith({
    String? label,
    ThemeBackground? background,
    Uint8List? imageBytes,
    bool clearBackground = false,
    bool clearImageBytes = false,
  }) => _BackgroundPreset(
    id: id,
    label: label ?? this.label,
    background: clearBackground ? null : background ?? this.background,
    imageBytes: clearImageBytes ? null : imageBytes ?? this.imageBytes,
  );
}

/// 独立的背景预设设置页：左右滑动切换预设，应用时再选择目标范围。
/// 预设只存在于本次编辑会话；应用后仍写入现有主题 JSON 字段。
final class BackgroundPresetPage extends StatefulWidget {
  const BackgroundPresetPage({
    super.key,
    required this.session,
    required this.device,
    this.onCancel,
    this.onConfirm,
    this.saving = false,
    this.onPageSelected,
  });

  final ThemeEditSession session;
  final DeviceBridge device;
  final VoidCallback? onCancel;
  final VoidCallback? onConfirm;
  final bool saving;
  final ValueChanged<ThemePageKind>? onPageSelected;

  @override
  State<BackgroundPresetPage> createState() => _BackgroundPresetPageState();
}

class _BackgroundPresetPageState extends State<BackgroundPresetPage> {
  late List<_BackgroundPreset> _presets;
  late bool _autoPalette = true;
  late final PageController _pageController = PageController();
  int _pageIndex = 0;

  @override
  void initState() {
    super.initState();
    _presets = _initialPresets();
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  List<_BackgroundPreset> _initialPresets() {
    final tokens = widget.session.draft.tokens;
    final presets = <_BackgroundPreset>[];
    if (tokens.background != null ||
        widget.session.draft.backgroundBytes != null) {
      presets.add(
        _BackgroundPreset(
          id: 'preset-current',
          label: '预设 1',
          background: tokens.background,
          imageBytes: widget.session.draft.backgroundBytes,
        ),
      );
    }
    for (final page in ThemePageKind.values) {
      final background = tokens.pages[page]?.background;
      if (background == null) continue;
      presets.add(
        _BackgroundPreset(
          id: 'preset-page-${page.name}',
          label: '${_pageLabels[page]}背景',
          background: background,
          imageBytes: widget.session.draft.pageBackgroundBytes[page],
        ),
      );
    }
    return presets.isNotEmpty
        ? presets
        : [
            _BackgroundPreset(
              id: 'preset-current',
              label: '预设 1',
              background: ThemeBackground(color: _fallbackSeed(tokens)),
            ),
          ];
  }

  _BackgroundPreset get _selectedPreset =>
      _presets[_pageIndex.clamp(0, _presets.length - 1)];

  int _fallbackSeed(ThemeTokens tokens) =>
      tokens.light?.seed ?? Theme.of(context).colorScheme.surface.toARGB32();

  Uint8List? _imageBytes(_BackgroundPreset preset) {
    if (preset.imageBytes != null) return preset.imageBytes;
    final draft = widget.session.draft;
    if (preset.background?.image == draft.tokens.background?.image) {
      return draft.backgroundBytes;
    }
    for (final page in ThemePageKind.values) {
      if (preset.background?.image ==
          draft.tokens.pages[page]?.background?.image) {
        return draft.pageBackgroundBytes[page];
      }
    }
    return null;
  }

  void _updatePreset(int index, _BackgroundPreset preset) {
    setState(() {
      _presets = [
        for (var i = 0; i < _presets.length; i++)
          if (i == index) preset else _presets[i],
      ];
    });
  }

  void _addPreset() {
    final source = _selectedPreset;
    var index = _presets.length + 1;
    while (_presets.any((preset) => preset.id == 'preset-$index')) {
      index++;
    }
    final preset = _BackgroundPreset(
      id: 'preset-$index',
      label: '预设 $index',
      background: source.background,
      imageBytes: source.imageBytes,
    );
    final pageIndex = _presets.length;
    setState(() {
      _presets.add(preset);
    });
    unawaited(
      _pageController.animateToPage(
        pageIndex,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  void _removePreset() {
    if (_presets.length <= 1) return;
    final index = _pageIndex.clamp(0, _presets.length - 1);
    final nextIndex = index >= _presets.length - 1 ? index - 1 : index + 1;
    setState(() => _presets.removeAt(index));
    unawaited(
      _pageController.animateToPage(
        nextIndex,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  Future<void> _openWallpaperEditor() async {
    final index = _pageIndex.clamp(0, _presets.length - 1);
    final preset = _presets[index];
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _BackgroundWallpaperPage(
          preset: preset,
          device: widget.device,
          session: widget.session,
          fallbackSeed: _fallbackSeed(widget.session.draft.tokens),
          onChanged: (next) => _updatePreset(index, next),
        ),
      ),
    );
  }

  Future<void> _applyAndConfirm() async {
    final target = await showLedgerModalBottomSheet<_ApplyTarget>(
      context: context,
      isScrollControlled: true,
      builder: (context) {
        final theme = Theme.of(context);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 12, 4, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.only(left: 16, bottom: 6),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text('应用到', style: theme.textTheme.titleMedium),
                  ),
                ),
                for (final target in _ApplyTarget.values)
                  ListTile(
                    leading: Icon(
                      target == _ApplyTarget.all
                          ? Icons.select_all
                          : Icons.tab_rounded,
                    ),
                    title: Text(target.label),
                    onTap: () => Navigator.of(context).pop(target),
                  ),
              ],
            ),
          ),
        );
      },
    );
    if (target == null || !mounted) return;
    final preset = _selectedPreset;
    final bytes = _imageBytes(preset);
    if (target == _ApplyTarget.all) {
      widget.session.setBackground(
        preset.background,
        imageBytes: bytes,
        clearPageBackgrounds: true,
      );
    } else {
      final page = switch (target) {
        _ApplyTarget.home => ThemePageKind.home,
        _ApplyTarget.transactions => ThemePageKind.transactions,
        _ApplyTarget.accounts => ThemePageKind.accounts,
        _ApplyTarget.reports => ThemePageKind.reports,
        _ApplyTarget.planning => ThemePageKind.planning,
        _ApplyTarget.settings => ThemePageKind.settings,
        _ApplyTarget.all => throw StateError('unreachable'),
      };
      widget.session.setPageBackground(
        page,
        preset.background,
        imageBytes: bytes,
      );
      widget.onPageSelected?.call(page);
    }
    if (_autoPalette && preset.background != null && mounted) {
      final seed = await _seedFor(preset);
      if (seed != null && mounted) widget.session.applyBackgroundSeed(seed);
    }
    if (!mounted) return;
    widget.onConfirm?.call();
  }

  Future<int?> _seedFor(_BackgroundPreset preset) async {
    if (preset.background?.color case final color?) return color;
    final bytes = _imageBytes(preset);
    if (bytes != null && mounted) {
      final colors = await imagePaletteFromBytes(bytes);
      if (colors.isNotEmpty) return colors.first;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('背景预设'),
        leading: IconButton(
          tooltip: '取消',
          onPressed: widget.saving ? null : widget.onCancel,
          icon: const Icon(Icons.close_rounded),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton(
              key: const ValueKey('background-apply'),
              onPressed: widget.saving
                  ? null
                  : () => unawaited(_applyAndConfirm()),
              child: Text(widget.saving ? '保存中…' : '应用'),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: PageView.builder(
                key: const ValueKey('background-preset-pages'),
                controller: _pageController,
                itemCount: _presets.length,
                onPageChanged: (index) => setState(() => _pageIndex = index),
                itemBuilder: (context, index) {
                  final preset = _presets[index];
                  return Padding(
                    key: ValueKey('background-preset-${preset.id}'),
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                    child: _PresetPreview(
                      preset: preset,
                      imageBytes: _imageBytes(preset),
                      fallbackSeed: _fallbackSeed(widget.session.draft.tokens),
                      onOpenWallpaper: () => unawaited(_openWallpaperEditor()),
                    ),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var i = 0; i < _presets.length; i++)
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      margin: const EdgeInsets.symmetric(horizontal: 4),
                      width: i == _pageIndex ? 20 : 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: i == _pageIndex
                            ? theme.colorScheme.primary
                            : theme.colorScheme.surfaceContainerHighest,
                        borderRadius: context.ledgerShapes.circular(999),
                      ),
                    ),
                ],
              ),
            ),
            Card(
              margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Column(
                  children: [
                    LedgerSwitchListTile(
                      key: const ValueKey('background-auto-palette'),
                      contentPadding: const EdgeInsets.fromLTRB(12, 2, 8, 2),
                      value: _autoPalette,
                      onChanged: (value) =>
                          setState(() => _autoPalette = value),
                      title: Text('配色随背景更新', style: theme.settingsItemTitle),
                      subtitle: Text(
                        '应用时按背景主色重算整套配色。',
                        style: theme.settingsCaption,
                      ),
                    ),
                    Divider(height: 1, color: theme.colorScheme.outlineVariant),
                    Row(
                      children: [
                        TextButton.icon(
                          key: const ValueKey('background-preset-add'),
                          onPressed: _addPreset,
                          icon: const Icon(Icons.add_rounded, size: 18),
                          label: const Text('新增预设'),
                        ),
                        const Spacer(),
                        TextButton.icon(
                          key: const ValueKey('background-preset-remove'),
                          onPressed: _presets.length <= 1
                              ? null
                              : _removePreset,
                          icon: const Icon(Icons.delete_outline, size: 18),
                          label: const Text('删除'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

final class _PresetPreview extends StatelessWidget {
  const _PresetPreview({
    required this.preset,
    required this.imageBytes,
    required this.fallbackSeed,
    required this.onOpenWallpaper,
  });

  final _BackgroundPreset preset;
  final Uint8List? imageBytes;
  final int fallbackSeed;
  final VoidCallback onOpenWallpaper;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final background = preset.background;
    final mode = background == null
        ? _FillMode.follow
        : background.image == null
        ? _FillMode.solid
        : _FillMode.image;
    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      borderRadius: context.ledgerShapes.circular(24),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (mode == _FillMode.image && imageBytes != null)
            Image.memory(imageBytes!, fit: BoxFit.cover)
          else
            ColoredBox(
              color: mode == _FillMode.solid
                  ? Color(background?.color ?? fallbackSeed)
                  : theme.colorScheme.surfaceContainer,
              child: mode == _FillMode.follow
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.palette_outlined,
                            size: 36,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                          const SizedBox(height: 8),
                          Text('跟随主题配色', style: theme.settingsCaption),
                        ],
                      ),
                    )
                  : null,
            ),
          Positioned.fill(
            child: Center(
              child: FilledButton.tonalIcon(
                key: const ValueKey('background-open-wallpaper'),
                onPressed: onOpenWallpaper,
                icon: Icon(
                  mode == _FillMode.image
                      ? Icons.tune_rounded
                      : Icons.add_photo_alternate_outlined,
                ),
                label: Text(mode == _FillMode.image ? '壁纸设置' : '添加壁纸'),
              ),
            ),
          ),
          Positioned(
            left: 12,
            top: 12,
            child: _PreviewBadge(label: preset.label),
          ),
          Positioned(
            left: 12,
            bottom: 12,
            child: _PreviewBadge(label: _summary(preset, mode)),
          ),
        ],
      ),
    );
  }

  String _summary(_BackgroundPreset preset, _FillMode mode) => switch (mode) {
    _FillMode.follow => '跟随主题',
    _FillMode.image =>
      '图片 · 透明度 ${(preset.background!.opacity * 100).round()}%',
    _FillMode.solid =>
      '纯色 ${colorHex(preset.background!.color ?? fallbackSeed)}',
  };
}

final class _PreviewBadge extends StatelessWidget {
  const _PreviewBadge({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface.withValues(alpha: 0.82),
        borderRadius: context.ledgerShapes.circular(999),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.settingsCaption,
      ),
    );
  }
}

/// 单个预设的壁纸设置页；改动只回写当前编辑会话里的预设，
/// 直到外层点「应用」才进入主题草稿。
final class _BackgroundWallpaperPage extends StatefulWidget {
  const _BackgroundWallpaperPage({
    required this.preset,
    required this.device,
    required this.session,
    required this.fallbackSeed,
    required this.onChanged,
  });

  final _BackgroundPreset preset;
  final DeviceBridge device;
  final ThemeEditSession session;
  final int fallbackSeed;
  final ValueChanged<_BackgroundPreset> onChanged;

  @override
  State<_BackgroundWallpaperPage> createState() =>
      _BackgroundWallpaperPageState();
}

class _BackgroundWallpaperPageState extends State<_BackgroundWallpaperPage> {
  late _BackgroundPreset _preset = widget.preset;

  _FillMode get _mode {
    final background = _preset.background;
    if (background == null) return _FillMode.follow;
    return background.image == null ? _FillMode.solid : _FillMode.image;
  }

  void _save(_BackgroundPreset next) {
    setState(() => _preset = next);
    widget.onChanged(next);
  }

  void _setMode(_FillMode mode) {
    switch (mode) {
      case _FillMode.follow:
        _save(_preset.copyWith(clearBackground: true, clearImageBytes: true));
      case _FillMode.solid:
        _save(
          _preset.copyWith(
            background: (_preset.background ?? const ThemeBackground())
                .copyWith(
                  color: _preset.background?.color ?? widget.fallbackSeed,
                  clearImage: true,
                  clearScrim: true,
                  clearAccent: true,
                  motif: ThemeMotif.none,
                ),
            clearImageBytes: true,
          ),
        );
      case _FillMode.image:
        final bytes = _preset.imageBytes;
        if (bytes != null) {
          _setImage(bytes);
        } else {
          unawaited(_pickImage());
        }
    }
  }

  void _setImage(Uint8List bytes) {
    _save(
      _preset.copyWith(
        background: (_preset.background ?? const ThemeBackground()).copyWith(
          image: 'background.png',
          clearScrim: true,
        ),
        imageBytes: bytes,
      ),
    );
  }

  Future<void> _pickImage() async {
    final size = MediaQuery.sizeOf(context);
    final bytes = await pickAndCropThemeImage(
      context: context,
      device: widget.device,
      session: widget.session,
      label: '背景图',
      aspectRatio: size.width / size.height,
      anchorRect: Offset.zero & size,
      onMessage: (message) {
        if (!mounted) return;
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(message)));
      },
    );
    if (bytes == null || !mounted) return;
    _setImage(bytes);
  }

  Future<void> _pickColor() async {
    final initial = _preset.background?.color ?? widget.fallbackSeed;
    final choice = await showLiveColorPickerSheet(
      context,
      title: '背景颜色',
      initial: initial,
    );
    if (choice == null || !choice.confirmed || !mounted) return;
    _save(
      _preset.copyWith(
        background: (_preset.background ?? const ThemeBackground()).copyWith(
          color: choice.color ?? initial,
          clearImage: true,
          clearScrim: true,
          clearAccent: true,
          motif: ThemeMotif.none,
        ),
        clearImageBytes: true,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final background = _preset.background;
    return Scaffold(
      appBar: AppBar(
        title: Text('${_preset.label} · 壁纸设置'),
        actions: [
          TextButton(
            key: const ValueKey('wallpaper-settings-done'),
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('完成'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          ClipRRect(
            borderRadius: context.ledgerShapes.circular(22),
            child: SizedBox(
              key: const ValueKey('wallpaper-settings-preview'),
              height: 240,
              child: _WallpaperPreview(
                preset: _preset,
                imageBytes: _preset.imageBytes,
                fallbackSeed: widget.fallbackSeed,
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text('背景内容', style: theme.settingsSection),
          const SizedBox(height: 8),
          SegmentedButton<_FillMode>(
            key: const ValueKey('background-preset-modes'),
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: _FillMode.follow, label: Text('跟随主题')),
              ButtonSegment(value: _FillMode.solid, label: Text('纯色')),
              ButtonSegment(value: _FillMode.image, label: Text('图片')),
            ],
            selected: {_mode},
            onSelectionChanged: (selection) => _setMode(selection.first),
          ),
          const SizedBox(height: 12),
          if (_mode == _FillMode.image)
            _imageRow(
              key: const ValueKey('background-preset-image'),
              bytes: _preset.imageBytes,
              onPick: () => unawaited(_pickImage()),
              onClear: () => _save(
                _preset.copyWith(
                  background: (background ?? const ThemeBackground()).copyWith(
                    clearImage: true,
                    clearScrim: true,
                  ),
                  clearImageBytes: true,
                ),
              ),
            )
          else if (_mode == _FillMode.solid)
            InkWell(
              key: const ValueKey('background-preset-color'),
              borderRadius: context.ledgerShapes.circular(12),
              onTap: () => unawaited(_pickColor()),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: [
                    Container(
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(
                        color: Color(background?.color ?? widget.fallbackSeed),
                        borderRadius: context.ledgerShapes.circular(8),
                        border: Border.all(
                          color: theme.colorScheme.outlineVariant,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      background?.color == null
                          ? '选择颜色'
                          : colorHex(background!.color!),
                      style: theme.settingsItemTitle,
                    ),
                    const Spacer(),
                    Icon(
                      Icons.chevron_right,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            )
          else
            Text('不画自定义背景，应用后回到当前主题配色。', style: theme.settingsCaption),
          if (background != null) ...[
            const SizedBox(height: 12),
            Text('背景效果', style: theme.settingsSection),
            _GlassSliderRow(
              key: const ValueKey('background-preset-opacity'),
              label: '透明度',
              value: background.opacity,
              min: 0.1,
              max: 1,
              divisions: 18,
              format: (value) => '${(value * 100).round()}%',
              onChanged: (value) => _save(
                _preset.copyWith(
                  background: _preset.background?.copyWith(opacity: value),
                ),
              ),
            ),
            _GlassSliderRow(
              key: const ValueKey('background-preset-blur'),
              label: '毛玻璃模糊',
              value: background.blur,
              min: 0,
              max: 40,
              divisions: 40,
              format: (value) => '${value.round()}',
              onChanged: (value) => _save(
                _preset.copyWith(
                  background: _preset.background?.copyWith(blur: value),
                ),
              ),
            ),
          ],
        ],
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
        TextButton(onPressed: onPick, child: const Text('更换')),
        IconButton(
          tooltip: '清除背景图',
          onPressed: onClear,
          icon: const Icon(Icons.delete_outline, size: 20),
        ),
      ],
    );
  }
}

/// 壁纸编辑顶部的所见即所得预览：背景按预览框等比放大裁切，
/// 叠加简化内容层，便于在调整透明度 / 模糊时同时看清内容可读性。
final class _WallpaperPreview extends StatelessWidget {
  const _WallpaperPreview({
    required this.preset,
    required this.imageBytes,
    required this.fallbackSeed,
  });

  final _BackgroundPreset preset;
  final Uint8List? imageBytes;
  final int fallbackSeed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final background = preset.background;
    final mode = background == null
        ? _FillMode.follow
        : background.image == null
        ? _FillMode.solid
        : _FillMode.image;
    final opacity = (background?.opacity ?? 1).clamp(0.0, 1.0).toDouble();
    final blur = (background?.blur ?? 0).clamp(0.0, 40.0).toDouble();

    Widget backdrop = mode == _FillMode.image && imageBytes != null
        ? Image.memory(imageBytes!, fit: BoxFit.cover)
        : ColoredBox(
            color: mode == _FillMode.solid
                ? Color(background?.color ?? fallbackSeed)
                : theme.colorScheme.surfaceContainer,
          );

    Widget layer = RepaintBoundary(child: backdrop);
    if (blur > 0) {
      layer = ImageFiltered(
        imageFilter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur),
        child: layer,
      );
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        Opacity(
          opacity: opacity,
          child: ClipRect(child: layer),
        ),
        const _WallpaperContentPreview(),
      ],
    );
  }
}

/// 只代表“内容层”的静态占位；真实内容不会被背景透明度连带变淡。
final class _WallpaperContentPreview extends StatelessWidget {
  const _WallpaperContentPreview();

  static const _weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final now = DateTime.now();
    final date = '${now.month}月${now.day}日${_weekdays[now.weekday - 1]}';
    final time =
        '${now.hour.toString().padLeft(2, '0')}:'
        '${now.minute.toString().padLeft(2, '0')}';
    final colors = theme.colorScheme;
    final shapes = context.ledgerShapes;
    final line = colors.onPrimary.withValues(alpha: 0.62);
    final text = colors.onPrimary.withValues(alpha: 0.92);

    return IgnorePointer(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
        child: Align(
          alignment: Alignment.topCenter,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                height: 32,
                width: double.infinity,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  border: Border.all(color: line),
                  borderRadius: shapes.circular(999),
                ),
                child: Text(
                  date,
                  maxLines: 1,
                  style: TextStyle(
                    color: text,
                    fontSize: context.ledgerType(15),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Container(
                height: 84,
                width: double.infinity,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  border: Border.all(color: line),
                  borderRadius: shapes.circular(18),
                ),
                child: Text(
                  time,
                  maxLines: 1,
                  style: TextStyle(
                    color: text,
                    fontSize: context.ledgerType(42),
                    height: 1,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Container(
                height: 58,
                width: double.infinity,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  border: Border.all(color: line),
                  borderRadius: shapes.circular(18),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.add_circle_outline_rounded,
                      size: 18,
                      color: text,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '添加小组件',
                      style: TextStyle(
                        color: text,
                        fontSize: context.ledgerType(14),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 与全局玻璃档位一致的滑杆；液态档使用完整光学效果，常规档降级为低成本表面。
final class _GlassSliderRow extends StatelessWidget {
  const _GlassSliderRow({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onChanged,
    this.format,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final ValueChanged<double> onChanged;
  final String Function(double value)? format;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final caption = theme.settingsCaption?.copyWith(
      fontSize: context.ledgerType(12),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(
            flex: 2,
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: caption,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            flex: 5,
            child: GlassSlider(
              value: value.clamp(min, max),
              min: min,
              max: max,
              divisions: divisions,
              label: label,
              semanticFormatterCallback: format,
              activeColor: theme.colorScheme.primary,
              inactiveColor: theme.colorScheme.surfaceContainerHighest,
              thumbColor: theme.colorScheme.surfaceBright,
              trackHeight: 5,
              thumbRadius: 10,
              quality: ledgerGlassQualityOf(context),
              useOwnLayer: ledgerUsesLiquidGlass(context),
              settings: ledgerGlassSettingsOf(
                context,
                tint: theme.colorScheme.primary,
                opaqueRegular: false,
              ),
              onChanged: onChanged,
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 40,
            child: Text(
              format?.call(value) ?? value.toStringAsFixed(0),
              style: caption,
              textAlign: TextAlign.end,
            ),
          ),
        ],
      ),
    );
  }
}
