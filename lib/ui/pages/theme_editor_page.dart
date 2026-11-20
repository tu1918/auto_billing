import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../application/usecases/theme_extensions.dart';
import '../../domain/theme/image_resource.dart';
import '../../domain/theme/theme_tokens.dart';
import '../../ports/device_bridge.dart';
import '../theme/image_palette_io.dart';
import '../theme/ledger_theme.dart';
import '../widgets/color_field.dart';
import '../widgets/ledger_backdrop.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/ledger_glass_surface.dart';
import '../widgets/settings_control_rows.dart';
import '../widgets/theme_component_controls.dart';
import '../widgets/ledger_list_tile.dart';
import '../widgets/ledger_app_bar.dart';

/// 应用内的主题编辑器：常用项直接可调，细节收在「高级选项」里。
/// 每个组件直接在经典场景中点选调整，不再跳单独的预览页。
final class ThemeEditorPage extends StatefulWidget {
  const ThemeEditorPage({
    super.key,
    required this.service,
    required this.device,
    required this.onSelected,
    this.currentId,
  });

  final ThemeExtensionService service;
  final DeviceBridge device;
  final Future<bool> Function(String? id) onSelected;
  final String? currentId;

  @override
  State<ThemeEditorPage> createState() => _ThemeEditorPageState();
}

enum _SceneMode { home, overlays }

class _ThemeEditorPageState extends State<ThemeEditorPage> {
  late ThemeTokens _draft = _initialDraft();
  late final TextEditingController _name;
  late final TextEditingController _fontFamily;
  late final TextEditingController _fontFallback;
  Brightness _previewBrightness = Brightness.light;
  bool _saving = false;
  bool _advanced = false;
  ThemeComponentKind? _selected = ThemeComponentKind.card;
  bool _selectedBackground = false;
  _SceneMode _sceneMode = _SceneMode.home;
  late String? _backgroundPath = widget.service.backgroundPathOf(
    widget.currentId,
  );
  Uint8List? _backgroundBytes;
  final Map<ThemeComponentKind, Uint8List> _componentImageBytes = {};
  List<int> _paletteCandidates = const [];

  static const _customId = 'custom';
  static const _maxBackgroundBytes = 4 * 1024 * 1024;

  ThemeTokens _initialDraft() {
    final source = widget.service.tokensOf(widget.currentId);
    final light = source?.light ?? const ThemePalette(seed: 0xFF123E35);
    final dark = source?.dark ?? const ThemePalette(seed: 0xFF9BD4BD);
    return ThemeTokens(
      id: _customId,
      name: source?.name ?? '我的主题',
      version: 1,
      author: source?.author,
      license: source?.license,
      light: light,
      dark: dark,
      shape: source?.shape ?? const ThemeShape(),
      spacing: source?.spacing ?? const ThemeSpacing(),
      // 新建的自定义包不带字体文件，避免引用原主题里不存在的字体。
      typography: source?.typography?.copyWith(clearFontFile: true),
      components: source?.components ?? const ThemeComponents(),
      effects: source?.effects ?? const ThemeEffects(),
      background: source?.background ?? const ThemeBackground(),
      brand: source?.brand,
      textScale: source?.textScale ?? 1.0,
      lightComponentStyles: source?.lightComponentStyles ?? const {},
      darkComponentStyles: source?.darkComponentStyles ?? const {},
      componentImages: source?.componentImages ?? const {},
    );
  }

  @override
  void initState() {
    super.initState();
    final path = _backgroundPath;
    if (path != null) {
      try {
        _backgroundBytes = File(path).readAsBytesSync();
      } on Object {
        _backgroundPath = null;
        final background = _draft.background;
        if (background != null && background.image != null) {
          _draft = _draft.copyWith(
            background: background.copyWith(clearImage: true, clearScrim: true),
          );
        }
      }
    }
    final componentPaths = widget.service.componentImagePathsOf(
      widget.currentId,
    );
    for (final entry in componentPaths.entries) {
      try {
        _componentImageBytes[entry.key] = File(entry.value).readAsBytesSync();
      } on Object {
        // 文件不在时保持缺失，下面把声明一起清掉，避免保存报错。
      }
    }
    final declared = Map<ThemeComponentKind, String>.of(_draft.componentImages);
    declared.removeWhere((kind, _) => !_componentImageBytes.containsKey(kind));
    if (declared.length != _draft.componentImages.length) {
      _draft = _draft.copyWith(componentImages: declared);
    }
    _name = TextEditingController(text: _draft.name);
    _fontFamily = TextEditingController(
      text: _draft.typography?.fontFamily ?? '',
    );
    _fontFallback = TextEditingController(
      text: _draft.typography?.fontFamilyFallback.join(', ') ?? '',
    );
  }

  @override
  void dispose() {
    _name.dispose();
    _fontFamily.dispose();
    _fontFallback.dispose();
    super.dispose();
  }

  bool get _dark => _previewBrightness == Brightness.dark;

  void _update(ThemeTokens next) => setState(() => _draft = next);

  Future<void> _save() async {
    if (_saving) return;
    final name = _name.text.trim();
    if (name.length > 32) {
      _message('主题名称最多 32 个字');
      return;
    }
    setState(() => _saving = true);
    final tokens = _draft.copyWith(
      id: _customId,
      name: name.isEmpty ? '我的主题' : name,
      version: 1 + (widget.service.tokensOf(_customId)?.version ?? 0),
      typography: _typography(),
    );
    try {
      final result = await widget.service.importTheme(
        jsonEncode(themeTokensToJson(tokens)),
        backgroundImage: _backgroundBytes,
        componentImages: _componentImageBytes,
      );
      if (result.error != null) {
        _message('保存失败：${result.error}');
        return;
      }
      final applied = await widget.onSelected(_customId);
      if (!applied) {
        _message('主题已保存，但应用失败');
        return;
      }
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      _message('保存失败：$error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  ThemeTypography? _typography() {
    final current = _draft.typography;
    if (current == null) return null;
    final family = _fontFamily.text.trim();
    final fallback = _fontFallback.text
        .split(',')
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty)
        .toList();
    return current.copyWith(
      fontFamily: family.isEmpty ? null : family,
      clearFontFamily: family.isEmpty,
      fontFamilyFallback: fallback,
    );
  }

  void _message(String text) {
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _pickBackground() async {
    try {
      final bytes = await widget.device.pickBackgroundImage();
      if (bytes == null || !mounted) return;
      if (bytes.length > _maxBackgroundBytes) {
        _message('背景图超过 4MB');
        return;
      }
      final resource = backgroundResourceName(bytes);
      if (resource == null) {
        _message('只支持 PNG / JPG / WebP');
        return;
      }
      setState(() {
        _backgroundBytes = bytes;
        _backgroundPath = null;
        final background = _draft.background ?? const ThemeBackground();
        _draft = _draft.copyWith(
          background: background.copyWith(image: resource),
        );
      });
      final colors = await imagePaletteFromBytes(bytes);
      if (!mounted) return;
      setState(() => _paletteCandidates = colors);
      if (colors.isEmpty) {
        _message('这张图取不到主色，仍可使用背景图');
      } else {
        _applyImageSeed(colors.first);
        _message('已按图片配色重设整套颜色，组件级颜色覆盖已清空');
      }
    } catch (error) {
      _message('选择图片失败：$error');
    }
  }

  void _applyImageSeed(int color) {
    setState(() {
      _draft = _draft.copyWith(
        light: ThemePalette(seed: color),
        dark: ThemePalette(seed: color),
        lightComponentStyles: _withoutColors(_draft.lightComponentStyles),
        darkComponentStyles: _withoutColors(_draft.darkComponentStyles),
      );
    });
  }

  /// 组件级颜色跟着新配色走；圆角、间距、字号等非颜色字段保留。
  Map<ThemeComponentKind, ThemeComponentStyle> _withoutColors(
    Map<ThemeComponentKind, ThemeComponentStyle> styles,
  ) {
    final next = <ThemeComponentKind, ThemeComponentStyle>{};
    for (final entry in styles.entries) {
      final style = entry.value.copyWith(
        clear: const {'background', 'foreground', 'border'},
      );
      if (!style.isEmpty) next[entry.key] = style;
    }
    return next;
  }

  void _clearBackground() {
    setState(() {
      _backgroundBytes = null;
      _backgroundPath = null;
      _paletteCandidates = const [];
      final background = _draft.background ?? const ThemeBackground();
      _draft = _draft.copyWith(
        background: background.copyWith(clearImage: true, clearScrim: true),
      );
    });
  }

  static const _imageKinds = {
    ThemeComponentKind.card,
    ThemeComponentKind.button,
    ThemeComponentKind.listTile,
    ThemeComponentKind.navigation,
  };

  Future<void> _pickComponentImage(ThemeComponentKind kind) async {
    try {
      final bytes = await widget.device.pickBackgroundImage();
      if (bytes == null || !mounted) return;
      if (bytes.length > _maxBackgroundBytes) {
        _message('组件背景图超过 4MB');
        return;
      }
      final resource = backgroundResourceName(bytes);
      if (resource == null) {
        _message('只支持 PNG / JPG / WebP');
        return;
      }
      final extension = resource.split('.').last;
      setState(() {
        _componentImageBytes[kind] = bytes;
        final next = Map<ThemeComponentKind, String>.of(_draft.componentImages);
        next[kind] = '${kind.name}.$extension';
        _draft = _draft.copyWith(componentImages: next);
      });
    } catch (error) {
      _message('选择图片失败：$error');
    }
  }

  void _clearComponentImage(ThemeComponentKind kind) {
    setState(() {
      _componentImageBytes.remove(kind);
      final next = Map<ThemeComponentKind, String>.of(_draft.componentImages)
        ..remove(kind);
      _draft = _draft.copyWith(componentImages: next);
    });
  }

  void _setSeed(int color) {
    final light = (_draft.light ?? ThemePalette(seed: color)).copyWith(
      seed: color,
    );
    final dark = (_draft.dark ?? ThemePalette(seed: color)).copyWith(
      seed: color,
    );
    _update(_draft.copyWith(light: light, dark: dark));
  }

  Widget _backgroundPreview(ThemeData theme) {
    final bytes = _backgroundBytes;
    final path = _backgroundPath;
    final Widget image;
    if (bytes != null) {
      image = Image.memory(bytes, fit: BoxFit.cover);
    } else if (path != null) {
      image = Image.file(File(path), fit: BoxFit.cover);
    } else {
      image = ColoredBox(
        color: theme.colorScheme.surfaceContainerHigh,
        child: Center(
          child: Icon(
            Icons.image_outlined,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }
    return ClipRRect(
      borderRadius: context.ledgerShapes.panelRadius,
      child: SizedBox(height: 118, width: double.infinity, child: image),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final spacing = context.ledgerSpacing;
    final caption = theme.settingsCaption?.copyWith(
      fontSize: context.ledgerType(12),
    );
    return Scaffold(
      backgroundColor: theme.colorScheme.surface,
      appBar: LedgerAppBar(
        title: const Text('自定义主题'),
        actions: [
          TextButton(
            key: const ValueKey('theme-editor-save'),
            onPressed: _saving ? null : _save,
            child: Text(_saving ? '保存中…' : '保存并应用'),
          ),
        ],
      ),
      body: ListView(
        key: const ValueKey('theme-editor-list'),
        padding: EdgeInsets.fromLTRB(
          spacing.pagePadding,
          8,
          spacing.pagePadding,
          32,
        ),
        children: [
          _layoutCard(theme, spacing),
          const SizedBox(height: 12),
          LedgerGlassCard(
            child: Padding(
              padding: EdgeInsets.all(spacing.cardPadding),
              child: TextField(
                key: const ValueKey('theme-editor-name'),
                controller: _name,
                decoration: const InputDecoration(labelText: '主题名称'),
                maxLength: 32,
              ),
            ),
          ),
          _sceneCard(theme, spacing),
          _SectionCard(
            id: 'background',
            title: '背景',
            subtitle: _draft.background?.image == null
                ? '没有图片时使用底色与渐变。'
                : '图片铺在页面后面，卡片使用自己的底色。',
            child: _backgroundControls(theme, showPreview: true),
          ),
          _SectionCard(
            id: 'effects',
            title: '外观',
            subtitle: '主色、卡片透明度、毛玻璃与阴影。',
            child: Column(
              children: [
                ColorField(
                  key: const ValueKey('theme-editor-seed'),
                  label: '主题色',
                  value: _draft.light?.seed,
                  caption: '按钮、标签和选中态由它生成',
                  onChanged: (value) {
                    if (value != null) _setSeed(value);
                  },
                ),
                SliderRow(
                  key: const ValueKey('theme-editor-surface-opacity'),
                  label: '卡片透明度',
                  value: _draft.effects?.surfaceOpacity ?? 1,
                  min: 0.2,
                  max: 1,
                  divisions: 16,
                  format: (value) => '${(value * 100).round()}%',
                  onChanged: (value) => _updateEffects(
                    (effects) => effects.copyWith(surfaceOpacity: value),
                  ),
                ),
                SliderRow(
                  key: const ValueKey('theme-editor-blur'),
                  label: '毛玻璃模糊',
                  value: _draft.effects?.blurSigma ?? 0,
                  min: 0,
                  max: 40,
                  divisions: 40,
                  onChanged: (value) => _updateEffects(
                    (effects) => effects.copyWith(blurSigma: value),
                  ),
                ),
                SliderRow(
                  key: const ValueKey('theme-editor-shadow-opacity'),
                  label: '阴影强度',
                  value: _draft.effects?.shadowOpacity ?? 0,
                  min: 0,
                  max: 1,
                  divisions: 20,
                  format: (value) => '${(value * 100).round()}%',
                  onChanged: (value) => _updateEffects(
                    (effects) => effects.copyWith(
                      shadowOpacity: value,
                      // 第一次拖动时给一个能看见的模糊，避免强度亮了却没有阴影。
                      shadowBlur: effects.shadowBlur == 0 && value > 0
                          ? 12
                          : effects.shadowBlur,
                    ),
                  ),
                ),
                if (_advanced) ...[
                  SliderRow(
                    label: '阴影模糊',
                    value: _draft.effects?.shadowBlur ?? 0,
                    min: 0,
                    max: 40,
                    divisions: 40,
                    onChanged: (value) => _updateEffects(
                      (effects) => effects.copyWith(shadowBlur: value),
                    ),
                  ),
                  SliderRow(
                    label: '阴影纵向偏移',
                    value: _draft.effects?.shadowOffsetY ?? 0,
                    min: -20,
                    max: 20,
                    divisions: 40,
                    onChanged: (value) => _updateEffects(
                      (effects) => effects.copyWith(shadowOffsetY: value),
                    ),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('底部导航单独设置'),
                    subtitle: const Text('关闭时继承上方透明度与模糊'),
                    value: _draft.effects?.navigationSurfaceOpacity != null,
                    onChanged: (value) {
                      _updateEffects(
                        (effects) => value
                            ? effects.copyWith(
                                navigationSurfaceOpacity:
                                    effects.surfaceOpacity,
                                navigationBlurSigma: effects.blurSigma,
                              )
                            : effects.copyWith(
                                clearNavigationSurfaceOpacity: true,
                                clearNavigationBlurSigma: true,
                              ),
                      );
                    },
                  ),
                  if (_draft.effects?.navigationSurfaceOpacity != null) ...[
                    SliderRow(
                      label: '导航透明度',
                      value: _draft.effects!.navigationSurfaceOpacity ?? 1,
                      min: 0.2,
                      max: 1,
                      divisions: 16,
                      format: (value) => '${(value * 100).round()}%',
                      onChanged: (value) => _updateEffects(
                        (effects) =>
                            effects.copyWith(navigationSurfaceOpacity: value),
                      ),
                    ),
                    SliderRow(
                      label: '导航模糊',
                      value: _draft.effects!.navigationBlurSigma ?? 0,
                      min: 0,
                      max: 40,
                      divisions: 40,
                      onChanged: (value) => _updateEffects(
                        (effects) =>
                            effects.copyWith(navigationBlurSigma: value),
                      ),
                    ),
                  ],
                ],
              ],
            ),
          ),
          _SectionCard(
            id: 'typography',
            title: '字体',
            subtitle: '留空时使用系统字体。',
            child: Column(
              children: [
                TextField(
                  key: const ValueKey('theme-editor-font'),
                  controller: _fontFamily,
                  decoration: const InputDecoration(
                    labelText: '字体名',
                    hintText: '例如 Noto Sans SC',
                  ),
                  onChanged: (text) {
                    final typography =
                        _draft.typography ?? const ThemeTypography();
                    _update(
                      _draft.copyWith(
                        typography: text.trim().isEmpty
                            ? typography.copyWith(clearFontFamily: true)
                            : typography.copyWith(fontFamily: text.trim()),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 10),
                SliderRow(
                  key: const ValueKey('theme-editor-text-scale'),
                  label: '全局字号',
                  value: _draft.textScale,
                  min: 0.85,
                  max: 1.3,
                  divisions: 45,
                  format: (value) => value.toStringAsFixed(2),
                  onChanged: (value) =>
                      _update(_draft.copyWith(textScale: value)),
                ),
                SliderRow(
                  label: '金额字号',
                  value: _draft.typography?.displaySize ?? 34,
                  min: 8,
                  max: 72,
                  divisions: 64,
                  onChanged: (value) => _updateTypography(
                    (typography) => typography.copyWith(displaySize: value),
                  ),
                ),
                SliderRow(
                  label: '正文字号',
                  value: _draft.typography?.bodySize ?? 14,
                  min: 8,
                  max: 72,
                  divisions: 64,
                  onChanged: (value) => _updateTypography(
                    (typography) => typography.copyWith(bodySize: value),
                  ),
                ),
                if (_advanced) ...[
                  const SizedBox(height: 6),
                  TextField(
                    key: const ValueKey('theme-editor-font-fallback'),
                    controller: _fontFallback,
                    decoration: const InputDecoration(
                      labelText: '字体回退链',
                      hintText: '用英文逗号分隔，例如 sans-serif, system-ui',
                    ),
                    onChanged: (text) {
                      final typography =
                          _draft.typography ?? const ThemeTypography();
                      _update(
                        _draft.copyWith(
                          typography: typography.copyWith(
                            fontFamilyFallback: text
                                .split(',')
                                .map((item) => item.trim())
                                .where((item) => item.isNotEmpty)
                                .toList(),
                          ),
                        ),
                      );
                    },
                  ),
                  WeightDropdown(
                    label: '金额 / 大标题字重',
                    value: _draft.typography?.displayWeight ?? 700,
                    onChanged: (value) => _updateTypography(
                      (typography) => typography.copyWith(displayWeight: value),
                    ),
                  ),
                  WeightDropdown(
                    label: '页面标题字重',
                    value: _draft.typography?.headlineWeight ?? 700,
                    onChanged: (value) => _updateTypography(
                      (typography) =>
                          typography.copyWith(headlineWeight: value),
                    ),
                  ),
                  WeightDropdown(
                    label: '卡片标题字重',
                    value: _draft.typography?.titleWeight ?? 700,
                    onChanged: (value) => _updateTypography(
                      (typography) => typography.copyWith(titleWeight: value),
                    ),
                  ),
                  WeightDropdown(
                    label: '正文字重',
                    value: _draft.typography?.bodyWeight ?? 400,
                    onChanged: (value) => _updateTypography(
                      (typography) => typography.copyWith(bodyWeight: value),
                    ),
                  ),
                  WeightDropdown(
                    label: '标签字重',
                    value: _draft.typography?.labelWeight ?? 600,
                    onChanged: (value) => _updateTypography(
                      (typography) => typography.copyWith(labelWeight: value),
                    ),
                  ),
                  SliderRow(
                    label: '标题字号',
                    value: _draft.typography?.titleSize ?? 21,
                    min: 8,
                    max: 72,
                    divisions: 64,
                    onChanged: (value) => _updateTypography(
                      (typography) => typography.copyWith(titleSize: value),
                    ),
                  ),
                  SliderRow(
                    label: '次级标题',
                    value: _draft.typography?.subtitleSize ?? 16,
                    min: 8,
                    max: 72,
                    divisions: 64,
                    onChanged: (value) => _updateTypography(
                      (typography) => typography.copyWith(subtitleSize: value),
                    ),
                  ),
                  SliderRow(
                    label: '说明字号',
                    value: _draft.typography?.captionSize ?? 12,
                    min: 8,
                    max: 72,
                    divisions: 64,
                    onChanged: (value) => _updateTypography(
                      (typography) => typography.copyWith(captionSize: value),
                    ),
                  ),
                  SliderRow(
                    label: '标签字号',
                    value: _draft.typography?.labelSize ?? 14,
                    min: 8,
                    max: 72,
                    divisions: 64,
                    onChanged: (value) => _updateTypography(
                      (typography) => typography.copyWith(labelSize: value),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
          LedgerGlassCard(
            child: SwitchListTile(
              key: const ValueKey('theme-editor-advanced-switch'),
              contentPadding: EdgeInsets.symmetric(
                horizontal: spacing.cardPadding,
                vertical: 4,
              ),
              title: const Text('高级选项'),
              subtitle: Text('配色、圆角、间距与品牌色', style: caption),
              value: _advanced,
              onChanged: (value) => setState(() => _advanced = value),
            ),
          ),
          if (_advanced) ...[
            _SectionCard(
              id: 'palette',
              title: '配色细节',
              subtitle: '逐项覆盖颜色，通常不需要改。',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _CollapsibleSection(
                    headerKey: const ValueKey('theme-editor-palette-light'),
                    title: '亮色配色',
                    subtitle: '缺省角色由种子色生成。',
                    titleStyle: theme.settingsItemTitle,
                    child: _paletteEditor(_draft.light!, isDark: false),
                  ),
                  _CollapsibleSection(
                    headerKey: const ValueKey('theme-editor-palette-dark'),
                    title: '暗色配色',
                    subtitle: '暗色模式使用这一组。',
                    titleStyle: theme.settingsItemTitle,
                    child: _paletteEditor(_draft.dark!, isDark: true),
                  ),
                ],
              ),
            ),
            _SectionCard(
              id: 'radius',
              title: '圆角',
              subtitle: '每个组件独立可调，倍率会乘到全部圆角。',
              child: Column(
                children: [
                  _radiusRow('按钮', _draft.shape.buttonRadius, (shape, value) {
                    return shape.copyWith(buttonRadius: value);
                  }),
                  _radiusRow('卡片', _draft.shape.cardRadius, (shape, value) {
                    return shape.copyWith(cardRadius: value);
                  }),
                  _radiusRow('对话框', _draft.shape.dialogRadius, (shape, value) {
                    return shape.copyWith(dialogRadius: value);
                  }),
                  _radiusRow('弹层', _draft.shape.sheetRadius, (shape, value) {
                    return shape.copyWith(sheetRadius: value);
                  }),
                  _radiusRow('输入框', _draft.shape.inputRadius, (shape, value) {
                    return shape.copyWith(inputRadius: value);
                  }),
                  _radiusRow('列表项', _draft.shape.tileRadius, (shape, value) {
                    return shape.copyWith(tileRadius: value);
                  }),
                  _radiusRow('标签', _draft.shape.chipRadius, (shape, value) {
                    return shape.copyWith(chipRadius: value);
                  }),
                  _radiusRow('导航', _draft.shape.navigationRadius, (
                    shape,
                    value,
                  ) {
                    return shape.copyWith(navigationRadius: value);
                  }),
                  _radiusRow('提示条', _draft.shape.snackbarRadius, (
                    shape,
                    value,
                  ) {
                    return shape.copyWith(snackbarRadius: value);
                  }),
                  _radiusRow('加号', _draft.shape.fabRadius, (shape, value) {
                    return shape.copyWith(fabRadius: value);
                  }),
                  _radiusRow('面板', _draft.shape.panelRadius, (shape, value) {
                    return shape.copyWith(panelRadius: value);
                  }),
                  _radiusRow('小圆角', _draft.shape.smallRadius, (shape, value) {
                    return shape.copyWith(smallRadius: value);
                  }),
                  SliderRow(
                    label: '全局倍率',
                    value: _draft.shape.scale,
                    min: 0.5,
                    max: 2,
                    divisions: 30,
                    format: (value) => value.toStringAsFixed(2),
                    onChanged: (value) => _update(
                      _draft.copyWith(
                        shape: _draft.shape.copyWith(scale: value),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            _SectionCard(
              id: 'spacing',
              title: '间距与卡片宽度',
              subtitle: '页面留白与卡片宽度。',
              child: Column(
                children: [
                  SliderRow(
                    label: '页面留白',
                    value: _draft.spacing?.pagePadding ?? 20,
                    min: 8,
                    max: 40,
                    divisions: 32,
                    format: (value) => value.toStringAsFixed(0),
                    onChanged: (value) => _updateSpacing(
                      (spacing) => spacing.copyWith(pagePadding: value),
                    ),
                  ),
                  SliderRow(
                    label: '分组间距',
                    value: _draft.spacing?.sectionGap ?? 24,
                    min: 8,
                    max: 48,
                    divisions: 40,
                    format: (value) => value.toStringAsFixed(0),
                    onChanged: (value) => _updateSpacing(
                      (spacing) => spacing.copyWith(sectionGap: value),
                    ),
                  ),
                  SliderRow(
                    label: '卡片内边距',
                    value: _draft.spacing?.cardPadding ?? 16,
                    min: 8,
                    max: 32,
                    divisions: 24,
                    format: (value) => value.toStringAsFixed(0),
                    onChanged: (value) => _updateSpacing(
                      (spacing) => spacing.copyWith(cardPadding: value),
                    ),
                  ),
                  SliderRow(
                    label: '条目间距',
                    value: _draft.spacing?.itemGap ?? 12,
                    min: 4,
                    max: 28,
                    divisions: 24,
                    format: (value) => value.toStringAsFixed(0),
                    onChanged: (value) => _updateSpacing(
                      (spacing) => spacing.copyWith(itemGap: value),
                    ),
                  ),
                  SliderRow(
                    label: '间距倍率',
                    value: _draft.spacing?.scale ?? 1,
                    min: 0.8,
                    max: 1.25,
                    divisions: 18,
                    format: (value) => value.toStringAsFixed(2),
                    onChanged: (value) => _updateSpacing(
                      (spacing) => spacing.copyWith(scale: value),
                    ),
                  ),
                  SliderRow(
                    label: '卡片最大宽度',
                    value: _draft.spacing?.cardMaxWidth ?? 0,
                    min: 0,
                    max: 600,
                    divisions: 60,
                    format: (value) =>
                        value <= 0 ? '铺满' : '${value.toStringAsFixed(0)}px',
                    onChanged: (value) => _updateSpacing(
                      (spacing) => spacing.copyWith(cardMaxWidth: value),
                    ),
                  ),
                ],
              ),
            ),
            _SectionCard(
              id: 'layout',
              title: '布局与控件',
              subtitle: '转场、开关风格与顶栏标题。',
              child: Column(
                children: [
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('顶栏标题居中'),
                    value: _draft.components?.appBarCenterTitle ?? false,
                    onChanged: (value) => _updateComponents(
                      (components) =>
                          components.copyWith(appBarCenterTitle: value),
                    ),
                  ),
                  SliderRow(
                    label: '按钮最小高度',
                    value: _draft.components?.buttonMinHeight ?? 48,
                    min: 32,
                    max: 72,
                    divisions: 40,
                    onChanged: (value) => _updateComponents(
                      (components) =>
                          components.copyWith(buttonMinHeight: value),
                    ),
                  ),
                  SliderRow(
                    label: '按钮横向内边距',
                    value: _draft.components?.buttonPaddingX ?? 20,
                    min: 8,
                    max: 40,
                    divisions: 32,
                    onChanged: (value) => _updateComponents(
                      (components) =>
                          components.copyWith(buttonPaddingX: value),
                    ),
                  ),
                  SliderRow(
                    label: '按钮纵向内边距',
                    value: _draft.components?.buttonPaddingY ?? 13,
                    min: 6,
                    max: 28,
                    divisions: 22,
                    onChanged: (value) => _updateComponents(
                      (components) =>
                          components.copyWith(buttonPaddingY: value),
                    ),
                  ),
                  DropdownRow<ThemePageTransitions>(
                    label: '页面转场',
                    value:
                        _draft.components?.pageTransitions ??
                        ThemePageTransitions.material,
                    items: const {
                      ThemePageTransitions.material: 'Material',
                      ThemePageTransitions.cupertino: 'Cupertino',
                    },
                    onChanged: (value) => _updateComponents(
                      (components) =>
                          components.copyWith(pageTransitions: value),
                    ),
                  ),
                  DropdownRow<ThemeControlStyle>(
                    label: '开关风格',
                    value:
                        _draft.components?.controlStyle ??
                        ThemeControlStyle.material,
                    items: const {
                      ThemeControlStyle.material: 'Material',
                      ThemeControlStyle.cupertino: 'Cupertino',
                    },
                    onChanged: (value) => _updateComponents(
                      (components) => components.copyWith(controlStyle: value),
                    ),
                  ),
                ],
              ),
            ),
            _SectionCard(
              id: 'brand',
              title: '平台品牌色',
              subtitle: '各平台的识别色。',
              child: Column(
                children: [
                  _brandColor('微信', 'wechat'),
                  _brandColor('支付宝', 'alipay'),
                  _brandColor('京东', 'jd'),
                  _brandColor('美团', 'meituan'),
                  _brandColor('抖音', 'douyin'),
                ],
              ),
            ),
          ],
          const SizedBox(height: 20),
          FilledButton.icon(
            key: const ValueKey('theme-editor-save-bottom'),
            onPressed: _saving ? null : _save,
            icon: const Icon(Icons.save_outlined),
            label: Text(_saving ? '正在保存…' : '保存并应用'),
          ),
          const SizedBox(height: 10),
          Text('保存后生成本机主题包并立即应用。', style: caption),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------- 顶部布局

  Widget _layoutCard(ThemeData theme, LedgerSpacing spacing) {
    final shell = _draft.components?.shell ?? ThemeShell.ledger;
    final caption = theme.settingsCaption?.copyWith(
      fontSize: context.ledgerType(12),
    );
    return LedgerGlassCard(
      child: Padding(
        padding: EdgeInsets.all(spacing.cardPadding),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('页面布局', style: theme.settingsItemTitle),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final option in const [
                  (ThemeShell.ledger, '底部托盘'),
                  (ThemeShell.compact, '顶部页签'),
                  (ThemeShell.ios, '底部页签'),
                ])
                  ChoiceChip(
                    key: ValueKey('theme-editor-shell-${option.$1.name}'),
                    label: Text(option.$2, style: caption),
                    selected: shell == option.$1,
                    showCheckmark: false,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => _updateComponents(
                      (components) => components.copyWith(shell: option.$1),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------- 背景控件

  Widget _backgroundControls(ThemeData theme, {required bool showPreview}) {
    final hasImage = _draft.background?.image != null;
    final caption = theme.settingsCaption?.copyWith(
      fontSize: context.ledgerType(12),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showPreview) ...[
          _backgroundPreview(theme),
          const SizedBox(height: 10),
        ],
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                key: const ValueKey('theme-editor-background-pick'),
                onPressed: _pickBackground,
                icon: const Icon(Icons.add_photo_alternate_outlined),
                label: Text(hasImage ? '更换图片' : '选择图片'),
              ),
            ),
            if (hasImage) ...[
              const SizedBox(width: 8),
              TextButton(
                key: const ValueKey('theme-editor-background-clear'),
                onPressed: _clearBackground,
                child: const Text('清除'),
              ),
            ],
          ],
        ),
        if (_paletteCandidates.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text('从图片取色', style: caption),
          const SizedBox(height: 6),
          Wrap(
            key: const ValueKey('theme-editor-background-palette'),
            spacing: 10,
            runSpacing: 8,
            children: [
              for (var i = 0; i < _paletteCandidates.length; i++)
                InkWell(
                  key: ValueKey('theme-editor-background-swatch-$i'),
                  borderRadius: context.ledgerShapes.circular(18),
                  onTap: () => _applyImageSeed(_paletteCandidates[i]),
                  child: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: Color(_paletteCandidates[i]),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: theme.colorScheme.outlineVariant,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
        if (hasImage) ...[
          const SizedBox(height: 10),
          SliderRow(
            key: const ValueKey('theme-editor-background-opacity'),
            label: '图片透明度',
            value: _draft.background?.imageOpacity ?? 1,
            min: 0,
            max: 1,
            divisions: 20,
            format: (value) => '${(value * 100).round()}%',
            onChanged: (value) => _updateBackground(
              (background) => background.copyWith(imageOpacity: value),
            ),
          ),
          if (_advanced) ...[
            DropdownButtonFormField<ThemeImageFit>(
              key: const ValueKey('theme-editor-background-fit'),
              initialValue: _draft.background?.imageFit ?? ThemeImageFit.cover,
              decoration: const InputDecoration(labelText: '图片铺法'),
              items: const [
                DropdownMenuItem(
                  value: ThemeImageFit.cover,
                  child: Text('铺满裁切'),
                ),
                DropdownMenuItem(
                  value: ThemeImageFit.contain,
                  child: Text('完整显示'),
                ),
              ],
              onChanged: (value) {
                if (value == null) return;
                _updateBackground(
                  (background) => background.copyWith(imageFit: value),
                );
              },
            ),
            SliderRow(
              key: const ValueKey('theme-editor-background-scrim-opacity'),
              label: '遮罩浓度',
              value: _draft.background?.scrimOpacity ?? 0.45,
              min: 0,
              max: 1,
              divisions: 20,
              format: (value) => '${(value * 100).round()}%',
              onChanged: (value) => _updateBackground(
                (background) => background.copyWith(scrimOpacity: value),
              ),
            ),
            ColorField(
              label: '遮罩色',
              value: _draft.background?.scrim,
              allowClear: true,
              caption: '跟随主题表面色',
              onChanged: (value) => _updateBackground(
                (background) => value == null
                    ? background.copyWith(clearScrim: true)
                    : background.copyWith(scrim: value),
              ),
            ),
          ],
        ] else ...[
          const SizedBox(height: 8),
          ColorField(
            label: '背景色',
            value: _draft.background?.color,
            allowClear: true,
            caption: '跟随主题表面色',
            onChanged: (value) => _updateBackground(
              (background) => value == null
                  ? background.copyWith(clearColor: true)
                  : background.copyWith(color: value),
            ),
          ),
          SliderRow(
            key: const ValueKey('theme-editor-background-opacity'),
            label: '背景透明度',
            value: _draft.background?.opacity ?? 1,
            min: 0,
            max: 1,
            divisions: 20,
            format: (value) => '${(value * 100).round()}%',
            onChanged: (value) => _updateBackground(
              (background) => background.copyWith(opacity: value),
            ),
          ),
          if (_advanced) ...[
            SliderRow(
              label: '渐变强度',
              value: _draft.background?.gradientStrength ?? 1,
              min: 0,
              max: 1,
              divisions: 20,
              format: (value) => '${(value * 100).round()}%',
              onChanged: (value) => _updateBackground(
                (background) => background.copyWith(gradientStrength: value),
              ),
            ),
            ColorField(
              label: '渐变收尾色',
              value: _draft.background?.accent,
              allowClear: true,
              caption: '跟随背景色',
              onChanged: (value) => _updateBackground(
                (background) => value == null
                    ? background.copyWith(clearAccent: true)
                    : background.copyWith(accent: value),
              ),
            ),
          ],
        ],
      ],
    );
  }

  // ---------------------------------------------------------------- 经典场景

  Widget _sceneCard(ThemeData theme, LedgerSpacing spacing) {
    final selected = _selected;
    final caption = theme.settingsCaption?.copyWith(
      fontSize: context.ledgerType(12),
    );
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: LedgerGlassCard(
        child: Padding(
          padding: EdgeInsets.all(spacing.cardPadding),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Text('预览式编辑', style: theme.settingsCardTitle),
                  const Spacer(),
                  Text('点组件直接调整', style: caption),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  SegmentedButton<Brightness>(
                    showSelectedIcon: false,
                    style: const ButtonStyle(
                      visualDensity: VisualDensity.compact,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    segments: const [
                      ButtonSegment(value: Brightness.light, label: Text('亮色')),
                      ButtonSegment(value: Brightness.dark, label: Text('暗色')),
                    ],
                    selected: {_previewBrightness},
                    onSelectionChanged: (selection) =>
                        setState(() => _previewBrightness = selection.first),
                  ),
                  const Spacer(),
                  SegmentedButton<_SceneMode>(
                    showSelectedIcon: false,
                    style: const ButtonStyle(
                      visualDensity: VisualDensity.compact,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    segments: const [
                      ButtonSegment(value: _SceneMode.home, label: Text('首页')),
                      ButtonSegment(
                        value: _SceneMode.overlays,
                        label: Text('弹层'),
                      ),
                    ],
                    selected: {_sceneMode},
                    onSelectionChanged: (selection) =>
                        setState(() => _sceneMode = selection.first),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              _ScenePreview(
                tokens: _draft,
                brightness: _previewBrightness,
                backgroundImageBytes: _backgroundBytes,
                componentImageBytes: _componentImageBytes,
                selected: _selectedBackground ? null : selected,
                backgroundSelected: _selectedBackground,
                mode: _sceneMode,
                onSelect: (kind) => setState(() {
                  _selected = _selected == kind ? null : kind;
                  _selectedBackground = false;
                }),
                onSelectBackground: () => setState(() {
                  _selected = null;
                  _selectedBackground = true;
                }),
              ),
              const SizedBox(height: 10),
              if (_selectedBackground)
                _backgroundPanel(theme, spacing)
              else if (selected == null)
                Text('点组件，或点空白处调整背景。', style: caption)
              else
                _componentPanel(theme, spacing, selected),
            ],
          ),
        ),
      ),
    );
  }

  Widget _backgroundPanel(ThemeData theme, LedgerSpacing spacing) {
    return Material(
      key: const ValueKey('theme-editor-background-panel'),
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
      borderRadius: context.ledgerShapes.circular(14),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primary,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('调整 · 背景', style: theme.settingsItemTitle),
                ),
                TextButton(
                  key: const ValueKey('theme-editor-background-reset'),
                  onPressed: () => setState(() {
                    _backgroundBytes = null;
                    _backgroundPath = null;
                    _paletteCandidates = const [];
                    _draft = _draft.copyWith(
                      background: const ThemeBackground(),
                    );
                  }),
                  child: const Text('恢复默认'),
                ),
                IconButton(
                  key: const ValueKey('theme-editor-background-close'),
                  tooltip: '关闭',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => setState(() => _selectedBackground = false),
                  icon: const Icon(Icons.close, size: 18),
                ),
              ],
            ),
            _backgroundControls(theme, showPreview: false),
          ],
        ),
      ),
    );
  }

  Widget _componentPanel(
    ThemeData theme,
    LedgerSpacing spacing,
    ThemeComponentKind kind,
  ) {
    final style = _componentStyle(kind);
    return Material(
      key: const ValueKey('theme-editor-component-panel'),
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
      borderRadius: context.ledgerShapes.circular(14),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primary,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '调整 · ${componentKindLabels[kind]}',
                    style: theme.settingsItemTitle,
                  ),
                ),
                TextButton(
                  key: const ValueKey('theme-editor-component-reset'),
                  onPressed: () => setState(() {
                    _draft = _draft.replaceComponentStyle(
                      kind,
                      null,
                      dark: _dark,
                    );
                  }),
                  child: const Text('恢复默认'),
                ),
                IconButton(
                  key: const ValueKey('theme-editor-component-close'),
                  tooltip: '关闭',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => setState(() {
                    _selected = null;
                    _selectedBackground = false;
                  }),
                  icon: const Icon(Icons.close, size: 18),
                ),
              ],
            ),
            if (_imageKinds.contains(kind)) ...[
              _componentImageRow(theme, kind),
              const SizedBox(height: 6),
              Divider(height: 1, color: theme.colorScheme.outlineVariant),
              const SizedBox(height: 6),
            ],
            ThemeComponentControls(
              kind: kind,
              style: style,
              tokens: _draft,
              showAdvanced: _advanced,
              onChanged: (next) => setState(() {
                _draft = _draft.replaceComponentStyle(kind, next, dark: _dark);
              }),
            ),
          ],
        ),
      ),
    );
  }

  Widget _componentImageRow(ThemeData theme, ThemeComponentKind kind) {
    final bytes = _componentImageBytes[kind];
    final caption = theme.settingsCaption?.copyWith(
      fontSize: context.ledgerType(12),
    );
    return Row(
      children: [
        ClipRRect(
          borderRadius: context.ledgerShapes.circular(8),
          child: SizedBox(
            width: 54,
            height: 32,
            child: bytes == null
                ? ColoredBox(
                    color: theme.colorScheme.surfaceContainerHigh,
                    child: Icon(
                      Icons.image_outlined,
                      size: 16,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  )
                : Image.memory(bytes, fit: BoxFit.cover),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('背景图', style: theme.settingsItemTitle),
              Text(bytes == null ? '铺在底色之上' : '按组件尺寸裁切', style: caption),
            ],
          ),
        ),
        TextButton(
          key: ValueKey('theme-editor-component-${kind.name}-image-pick'),
          onPressed: () => _pickComponentImage(kind),
          child: Text(bytes == null ? '选择' : '更换'),
        ),
        if (bytes != null)
          IconButton(
            key: ValueKey('theme-editor-component-${kind.name}-image-clear'),
            tooltip: '清除背景图',
            visualDensity: VisualDensity.compact,
            onPressed: () => _clearComponentImage(kind),
            icon: const Icon(Icons.close, size: 16),
          ),
      ],
    );
  }

  ThemeComponentStyle _componentStyle(ThemeComponentKind kind) {
    final styles = _dark
        ? _draft.darkComponentStyles
        : _draft.lightComponentStyles;
    return styles[kind] ?? const ThemeComponentStyle();
  }

  // ------------------------------------------------------------- 编辑辅助

  void _updateBackground(ThemeBackground Function(ThemeBackground) change) {
    final background = _draft.background ?? const ThemeBackground();
    _update(_draft.copyWith(background: change(background)));
  }

  void _updateEffects(ThemeEffects Function(ThemeEffects effects) change) {
    final effects = _draft.effects ?? const ThemeEffects();
    _update(_draft.copyWith(effects: change(effects)));
  }

  void _updateSpacing(ThemeSpacing Function(ThemeSpacing spacing) change) {
    final spacing = _draft.spacing ?? const ThemeSpacing();
    _update(_draft.copyWith(spacing: change(spacing)));
  }

  void _updateTypography(
    ThemeTypography Function(ThemeTypography typography) change,
  ) {
    final typography = _draft.typography ?? const ThemeTypography();
    _update(_draft.copyWith(typography: change(typography)));
  }

  void _updateComponents(
    ThemeComponents Function(ThemeComponents components) change,
  ) {
    final components = _draft.components ?? const ThemeComponents();
    _update(_draft.copyWith(components: change(components)));
  }

  Widget _radiusRow(
    String label,
    double value,
    ThemeShape Function(ThemeShape shape, double value) change,
  ) => SliderRow(
    label: label,
    value: value,
    min: 0,
    max: 48,
    divisions: 48,
    onChanged: (next) =>
        _update(_draft.copyWith(shape: change(_draft.shape, next))),
  );

  Widget _paletteEditor(ThemePalette palette, {required bool isDark}) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ColorField(
          label: '种子色',
          value: palette.seed,
          onChanged: (value) {
            if (value == null) return;
            _setPalette(isDark, palette.copyWith(seed: value));
          },
        ),
        for (final group in _paletteGroups()) ...[
          const SizedBox(height: 6),
          _CollapsibleSection(
            headerKey: ValueKey('theme-editor-palette-${group.id}'),
            title: group.title,
            titleStyle: theme.settingsItemTitle,
            headerPadding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final spec in group.specs)
                  ColorField(
                    label: spec.label,
                    value: spec.read(palette),
                    allowClear: true,
                    onChanged: (value) =>
                        _setPalette(isDark, spec.write(palette, value)),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  void _setPalette(bool isDark, ThemePalette palette) {
    _update(
      isDark ? _draft.copyWith(dark: palette) : _draft.copyWith(light: palette),
    );
  }

  Widget _brandColor(String label, String key) {
    final brand = _draft.brand ?? const ThemeBrandColors();
    int? value() => switch (key) {
      'wechat' => brand.wechat,
      'alipay' => brand.alipay,
      'jd' => brand.jd,
      'meituan' => brand.meituan,
      _ => brand.douyin,
    };
    ThemeBrandColors next(int? color) => switch (key) {
      'wechat' =>
        color == null
            ? brand.copyWith(clear: const {'wechat'})
            : brand.copyWith(wechat: color),
      'alipay' =>
        color == null
            ? brand.copyWith(clear: const {'alipay'})
            : brand.copyWith(alipay: color),
      'jd' =>
        color == null
            ? brand.copyWith(clear: const {'jd'})
            : brand.copyWith(jd: color),
      'meituan' =>
        color == null
            ? brand.copyWith(clear: const {'meituan'})
            : brand.copyWith(meituan: color),
      _ =>
        color == null
            ? brand.copyWith(clear: const {'douyin'})
            : brand.copyWith(douyin: color),
    };
    return ColorField(
      label: label,
      value: value(),
      allowClear: true,
      onChanged: (color) => _update(_draft.copyWith(brand: next(color))),
    );
  }
}

// --------------------------------------------------------------- 经典场景

final class _ScenePreview extends StatelessWidget {
  const _ScenePreview({
    required this.tokens,
    required this.brightness,
    required this.backgroundImageBytes,
    required this.componentImageBytes,
    required this.selected,
    required this.backgroundSelected,
    required this.mode,
    required this.onSelect,
    required this.onSelectBackground,
  });

  final ThemeTokens tokens;
  final Brightness brightness;
  final Uint8List? backgroundImageBytes;
  final Map<ThemeComponentKind, Uint8List> componentImageBytes;
  final ThemeComponentKind? selected;
  final bool backgroundSelected;
  final _SceneMode mode;
  final ValueChanged<ThemeComponentKind> onSelect;
  final VoidCallback onSelectBackground;

  static const _width = 360.0;
  static const _height = 580.0;

  @override
  Widget build(BuildContext context) {
    final previewTheme = buildLedgerThemeWithBackground(
      brightness,
      tokens,
      null,
      backgroundImageBytes: backgroundImageBytes,
      componentImageBytes: componentImageBytes,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = (constraints.maxWidth / _width).clamp(0.0, 1.0);
        return Center(
          child: SizedBox(
            width: _width * scale,
            height: _height * scale,
            child: ClipRRect(
              borderRadius: context.ledgerShapes.panelRadius,
              child: FittedBox(
                fit: BoxFit.contain,
                child: SizedBox(
                  width: _width,
                  height: _height,
                  child: Theme(
                    data: previewTheme,
                    child: Builder(builder: _buildScene),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildScene(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final shell = context.ledgerComponents.shell;
    final base = theme.scaffoldBackgroundColor;
    return Stack(
      children: [
        Positioned.fill(
          child: ColoredBox(
            color: base == Colors.transparent ? colors.surface : base,
          ),
        ),
        const Positioned.fill(child: LedgerBackdrop(child: SizedBox.expand())),
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onSelectBackground,
          ),
        ),
        Positioned.fill(
          child: Column(
            children: [
              _sceneAppBar(context, shell),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _sceneAsset(context),
                      const SizedBox(height: 10),
                      _sceneTile(
                        context,
                        '微信 · 午餐',
                        '-¥25.00',
                        Icons.chat_bubble_outline,
                      ),
                      const SizedBox(height: 6),
                      _sceneTile(
                        context,
                        '支付宝 · 地铁',
                        '-¥4.00',
                        Icons.directions_subway_outlined,
                      ),
                      const SizedBox(height: 10),
                      _sceneChips(context),
                      const SizedBox(height: 10),
                      _sceneInput(context),
                      const SizedBox(height: 10),
                      _sceneButton(context),
                      const Spacer(),
                      _sceneTotal(context),
                      const SizedBox(height: 14),
                    ],
                  ),
                ),
              ),
              if (shell == ThemeShell.compact)
                const SizedBox(height: 12)
              else
                _sceneBottomBar(context, shell),
            ],
          ),
        ),
        if (mode == _SceneMode.overlays) ...[
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {},
              child: ColoredBox(
                color: theme.colorScheme.scrim.withValues(alpha: 0.38),
              ),
            ),
          ),
          _sceneDialog(context),
          _sceneSheet(context),
        ],
        if (backgroundSelected && mode == _SceneMode.home)
          Positioned.fill(
            child: IgnorePointer(
              child: Container(
                margin: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  border: Border.all(color: colors.tertiary, width: 1.5),
                  borderRadius: context.ledgerShapes.circular(12),
                ),
                child: const Align(
                  alignment: Alignment.topLeft,
                  child: _SceneBadge(label: '背景'),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _sceneAppBar(BuildContext context, ThemeShell shell) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final appBar = theme.appBarTheme;
    return _SceneTarget(
      kind: ThemeComponentKind.appBar,
      selected: selected == ThemeComponentKind.appBar,
      onSelect: () => onSelect(ThemeComponentKind.appBar),
      child: Container(
        color: appBar.backgroundColor ?? colors.surface,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: appBar.toolbarHeight ?? 56,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        '账本',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style:
                            appBar.titleTextStyle ?? theme.textTheme.titleLarge,
                      ),
                    ),
                    const Spacer(),
                    Icon(
                      Icons.search,
                      size: 18,
                      color: appBar.foregroundColor ?? colors.onSurface,
                    ),
                    const SizedBox(width: 10),
                    Icon(
                      Icons.more_horiz,
                      size: 18,
                      color: appBar.foregroundColor ?? colors.onSurface,
                    ),
                  ],
                ),
              ),
            ),
            if (shell == ThemeShell.compact) _sceneTopTabs(context),
          ],
        ),
      ),
    );
  }

  Widget _sceneTopTabs(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final tab = theme.tabBarTheme;
    final labels = const ['流水', '账户', '报表', '设置'];
    return Container(
      height: 38,
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: colors.outlineVariant, width: 1),
        ),
      ),
      child: Row(
        children: [
          for (var i = 0; i < labels.length; i++)
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    labels[i],
                    style: (i == 0 ? tab.labelStyle : tab.unselectedLabelStyle)
                        ?.copyWith(
                          color: i == 0
                              ? (tab.labelColor ?? colors.primary)
                              : (tab.unselectedLabelColor ??
                                    colors.onSurfaceVariant),
                        ),
                  ),
                  const SizedBox(height: 4),
                  Container(
                    height: 2,
                    width: 18,
                    decoration: BoxDecoration(
                      color: i == 0 ? colors.primary : null,
                      borderRadius: context.ledgerShapes.exact(1),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _sceneAsset(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return _SceneTarget(
      kind: ThemeComponentKind.card,
      selected: selected == ThemeComponentKind.card,
      onSelect: () => onSelect(ThemeComponentKind.card),
      child: LedgerGlassCard(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Row(
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('本月支出', style: theme.textTheme.bodySmall),
                  const SizedBox(height: 2),
                  Text(
                    '¥ 1,280.00',
                    style: theme.textTheme.titleLarge,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
              const Spacer(),
              Icon(Icons.trending_down, size: 18, color: colors.primary),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sceneTile(
    BuildContext context,
    String title,
    String amount,
    IconData icon,
  ) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final listTheme = theme.listTileTheme;
    final textColor = listTheme.textColor ?? colors.onSurface;
    final tileRadius = listTheme.shape is RoundedRectangleBorder
        ? _radiusValue(listTheme.shape, context.ledgerShapes.tile)
        : context.ledgerShapes.tile;
    return _SceneTarget(
      kind: ThemeComponentKind.listTile,
      selected: selected == ThemeComponentKind.listTile,
      onSelect: () => onSelect(ThemeComponentKind.listTile),
      child: Material(
        color: listTheme.tileColor ?? Colors.transparent,
        borderRadius: context.ledgerShapes.exact(tileRadius),
        clipBehavior: Clip.antiAlias,
        child: LedgerListTile(
          dense: true,
          visualDensity: VisualDensity.compact,
          contentPadding: listTheme.contentPadding,
          leading: Icon(
            icon,
            size: 18,
            color: listTheme.iconColor ?? colors.onSurfaceVariant,
          ),
          title: Text(
            title,
            style: theme.textTheme.bodyMedium?.copyWith(color: textColor),
          ),
          trailing: Text(
            amount,
            style: theme.textTheme.bodyMedium?.copyWith(color: textColor),
          ),
        ),
      ),
    );
  }

  Widget _sceneChips(BuildContext context) {
    return _SceneTarget(
      kind: ThemeComponentKind.chip,
      selected: selected == ThemeComponentKind.chip,
      onSelect: () => onSelect(ThemeComponentKind.chip),
      child: const Align(
        alignment: Alignment.centerLeft,
        child: Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            Chip(
              label: Text('餐饮'),
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            Chip(
              label: Text('交通'),
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ],
        ),
      ),
    );
  }

  Widget _sceneInput(BuildContext context) {
    return _SceneTarget(
      kind: ThemeComponentKind.input,
      selected: selected == ThemeComponentKind.input,
      onSelect: () => onSelect(ThemeComponentKind.input),
      child: const IgnorePointer(
        child: TextField(
          readOnly: true,
          showCursor: false,
          enableInteractiveSelection: false,
          decoration: InputDecoration(hintText: '写一笔备注', isDense: true),
        ),
      ),
    );
  }

  Widget _sceneButton(BuildContext context) {
    return _SceneTarget(
      kind: ThemeComponentKind.button,
      selected: selected == ThemeComponentKind.button,
      onSelect: () => onSelect(ThemeComponentKind.button),
      child: Align(
        alignment: Alignment.centerLeft,
        child: FilledButton(onPressed: () {}, child: const Text('记一笔')),
      ),
    );
  }

  Widget _sceneTotal(BuildContext context) {
    final theme = Theme.of(context);
    return _SceneTarget(
      kind: ThemeComponentKind.money,
      selected: selected == ThemeComponentKind.money,
      onSelect: () => onSelect(ThemeComponentKind.money),
      child: Row(
        children: [
          Text('合计', style: theme.textTheme.bodySmall),
          const Spacer(),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text('¥ 1,280.00', style: ledgerMoneyStyle(context)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sceneBottomBar(BuildContext context, ThemeShell shell) {
    if (shell == ThemeShell.ios) return _sceneIosTabs(context);
    return _sceneNavigation(context);
  }

  Widget _sceneIosTabs(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final navStyle = context.ledgerComponentStyle(
      ThemeComponentKind.navigation,
    );
    final background = navStyle?.background == null
        ? colors.surfaceContainerLowest
        : Color(navStyle!.background!);
    final image = context.ledgerComponentImage(ThemeComponentKind.navigation);
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 0, 0, 8),
      child: _SceneTarget(
        kind: ThemeComponentKind.navigation,
        selected: selected == ThemeComponentKind.navigation,
        onSelect: () => onSelect(ThemeComponentKind.navigation),
        child: Container(
          height: navStyle?.height ?? 54,
          decoration: BoxDecoration(
            color: background,
            image: image == null
                ? null
                : DecorationImage(
                    image: image,
                    fit: BoxFit.cover,
                    opacity: (navStyle?.opacity ?? 1).clamp(0, 1),
                  ),
            border: Border(
              top: BorderSide(color: colors.outlineVariant, width: 1),
            ),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            children: [
              _navTab(
                context,
                Icons.receipt_long_outlined,
                '流水',
                selectedTab: true,
              ),
              _navTab(context, Icons.account_balance_wallet_outlined, '账户'),
              _navTab(context, Icons.insights_outlined, '报表'),
              _navTab(context, Icons.settings_outlined, '设置'),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sceneNavigation(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final shapes = context.ledgerShapes;
    final navStyle = context.ledgerComponentStyle(
      ThemeComponentKind.navigation,
    );
    final color = navStyle?.background == null
        ? colors.surfaceContainerLowest
        : Color(navStyle!.background!);
    final radius = navStyle?.radius == null
        ? shapes.navigation
        : navStyle!.radius! * shapes.scale;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: _SceneTarget(
        kind: ThemeComponentKind.navigation,
        selected: selected == ThemeComponentKind.navigation,
        onSelect: () => onSelect(ThemeComponentKind.navigation),
        child: LedgerGlassSurface(
          navigation: true,
          color: color,
          radius: radius,
          opacity: navStyle?.opacity,
          blurSigma: navStyle?.blur,
          image: context.ledgerComponentImage(ThemeComponentKind.navigation),
          border: Border.all(color: colors.outlineVariant),
          padding: const EdgeInsets.all(4),
          child: Row(
            children: [
              _navTab(
                context,
                Icons.receipt_long_outlined,
                '流水',
                selectedTab: true,
              ),
              _navTab(context, Icons.account_balance_wallet_outlined, '账户'),
              _navTab(context, Icons.insights_outlined, '报表'),
              _navTab(context, Icons.settings_outlined, '设置'),
            ],
          ),
        ),
      ),
    );
  }

  Widget _navTab(
    BuildContext context,
    IconData icon,
    String label, {
    bool selectedTab = false,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final navStyle = context.ledgerComponentStyle(
      ThemeComponentKind.navigation,
    );
    final color = navStyle?.foreground == null
        ? (selectedTab ? colors.primary : colors.onSurfaceVariant)
        : Color(navStyle!.foreground!);
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: navStyle?.iconSize ?? 20, color: color),
            const SizedBox(height: 2),
            Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                fontSize: navStyle?.fontSize ?? 10,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sceneDialog(BuildContext context) {
    final theme = Theme.of(context);
    final radius = _shapeBorderRadius(
      theme.dialogTheme.shape,
      context.ledgerShapes.dialogRadius,
    );
    return Positioned(
      left: 46,
      right: 46,
      top: 156,
      child: _SceneTarget(
        kind: ThemeComponentKind.dialog,
        selected: selected == ThemeComponentKind.dialog,
        onSelect: () => onSelect(ThemeComponentKind.dialog),
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 16, 12, 8),
          decoration: BoxDecoration(
            color:
                theme.dialogTheme.backgroundColor ?? theme.colorScheme.surface,
            borderRadius: radius,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '删除这条流水？',
                style:
                    theme.dialogTheme.titleTextStyle ??
                    theme.textTheme.titleLarge,
              ),
              const SizedBox(height: 6),
              Text(
                '删除后无法恢复。',
                style:
                    theme.dialogTheme.contentTextStyle ??
                    theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 4),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(onPressed: () {}, child: const Text('取消')),
                  const SizedBox(width: 4),
                  FilledButton(onPressed: () {}, child: const Text('删除')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sceneSheet(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final radius = _shapeBorderRadius(
      theme.bottomSheetTheme.shape,
      context.ledgerShapes.sheetRadius,
    );
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: _SceneTarget(
        kind: ThemeComponentKind.sheet,
        selected: selected == ThemeComponentKind.sheet,
        onSelect: () => onSelect(ThemeComponentKind.sheet),
        child: Container(
          height: 158,
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 14),
          decoration: BoxDecoration(
            color: theme.bottomSheetTheme.backgroundColor ?? colors.surface,
            borderRadius: radius,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colors.outlineVariant,
                    borderRadius: context.ledgerShapes.exact(2),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text('记一笔', style: theme.textTheme.titleMedium),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Text('¥ 25.00', style: theme.textTheme.bodyMedium),
                  ),
                  FilledButton(onPressed: () {}, child: const Text('保存')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

final class _SceneTarget extends StatelessWidget {
  const _SceneTarget({
    required this.kind,
    required this.selected,
    required this.onSelect,
    required this.child,
  });

  final ThemeComponentKind kind;
  final bool selected;
  final VoidCallback onSelect;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final accent = colors.tertiary;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        child,
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onSelect,
          ),
        ),
        if (selected) ...[
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border.all(color: accent, width: 1.5),
                  borderRadius: context.ledgerShapes.circular(10),
                ),
              ),
            ),
          ),
          Positioned(
            left: 4,
            top: 4,
            child: IgnorePointer(
              child: _SceneBadge(label: componentKindLabels[kind] ?? kind.name),
            ),
          ),
        ],
      ],
    );
  }
}

final class _SceneBadge extends StatelessWidget {
  const _SceneBadge({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: theme.colorScheme.tertiary,
        borderRadius: context.ledgerShapes.circular(4),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: context.ledgerType(9),
          height: 1.2,
          fontWeight: FontWeight.w600,
          color: theme.colorScheme.onTertiary,
        ),
      ),
    );
  }
}

double _radiusValue(ShapeBorder? shape, double fallback) {
  if (shape is RoundedRectangleBorder) {
    final radius = shape.borderRadius;
    if (radius is BorderRadius) return radius.topLeft.x;
  }
  return fallback;
}

BorderRadius _shapeBorderRadius(ShapeBorder? shape, BorderRadius fallback) {
  if (shape is RoundedRectangleBorder) {
    final radius = shape.borderRadius;
    if (radius is BorderRadius) return radius;
  }
  return fallback;
}

// --------------------------------------------------------------- 编辑分组

final class _PaletteSpec {
  const _PaletteSpec(this.label, this.read, this.write);

  final String label;
  final int? Function(ThemePalette palette) read;
  final ThemePalette Function(ThemePalette palette, int? value) write;
}

final class _PaletteGroup {
  const _PaletteGroup(this.id, this.title, this.specs);

  final String id;
  final String title;
  final List<_PaletteSpec> specs;
}

/// 配色按作用对象分组：先主色，再依次是次要色、表面、文字与状态色。
List<_PaletteGroup> _paletteGroups() => [
  _PaletteGroup('primary', '主色 · 按钮与选中态', [
    _PaletteSpec(
      '主色',
      (palette) => palette.primary,
      (palette, value) => palette.copyWith(
        primary: value,
        clear: value == null ? const {'primary'} : const {},
      ),
    ),
    _PaletteSpec(
      '主色前景',
      (palette) => palette.onPrimary,
      (palette, value) => palette.copyWith(
        onPrimary: value,
        clear: value == null ? const {'onPrimary'} : const {},
      ),
    ),
    _PaletteSpec(
      '主色容器',
      (palette) => palette.primaryContainer,
      (palette, value) => palette.copyWith(
        primaryContainer: value,
        clear: value == null ? const {'primaryContainer'} : const {},
      ),
    ),
    _PaletteSpec(
      '主色容器前景',
      (palette) => palette.onPrimaryContainer,
      (palette, value) => palette.copyWith(
        onPrimaryContainer: value,
        clear: value == null ? const {'onPrimaryContainer'} : const {},
      ),
    ),
  ]),
  _PaletteGroup('secondary', '次要色系', [
    _PaletteSpec(
      '次要色',
      (palette) => palette.secondary,
      (palette, value) => palette.copyWith(
        secondary: value,
        clear: value == null ? const {'secondary'} : const {},
      ),
    ),
    _PaletteSpec(
      '次要色前景',
      (palette) => palette.onSecondary,
      (palette, value) => palette.copyWith(
        onSecondary: value,
        clear: value == null ? const {'onSecondary'} : const {},
      ),
    ),
    _PaletteSpec(
      '次要容器',
      (palette) => palette.secondaryContainer,
      (palette, value) => palette.copyWith(
        secondaryContainer: value,
        clear: value == null ? const {'secondaryContainer'} : const {},
      ),
    ),
    _PaletteSpec(
      '次要容器前景',
      (palette) => palette.onSecondaryContainer,
      (palette, value) => palette.copyWith(
        onSecondaryContainer: value,
        clear: value == null ? const {'onSecondaryContainer'} : const {},
      ),
    ),
  ]),
  _PaletteGroup('tertiary', '第三色系', [
    _PaletteSpec(
      '第三色',
      (palette) => palette.tertiary,
      (palette, value) => palette.copyWith(
        tertiary: value,
        clear: value == null ? const {'tertiary'} : const {},
      ),
    ),
    _PaletteSpec(
      '第三色前景',
      (palette) => palette.onTertiary,
      (palette, value) => palette.copyWith(
        onTertiary: value,
        clear: value == null ? const {'onTertiary'} : const {},
      ),
    ),
    _PaletteSpec(
      '第三容器',
      (palette) => palette.tertiaryContainer,
      (palette, value) => palette.copyWith(
        tertiaryContainer: value,
        clear: value == null ? const {'tertiaryContainer'} : const {},
      ),
    ),
    _PaletteSpec(
      '第三容器前景',
      (palette) => palette.onTertiaryContainer,
      (palette, value) => palette.copyWith(
        onTertiaryContainer: value,
        clear: value == null ? const {'onTertiaryContainer'} : const {},
      ),
    ),
  ]),
  _PaletteGroup('surface', '表面与容器', [
    _PaletteSpec(
      '页面表面',
      (palette) => palette.surface,
      (palette, value) => palette.copyWith(
        surface: value,
        clear: value == null ? const {'surface'} : const {},
      ),
    ),
    _PaletteSpec(
      '暗表面',
      (palette) => palette.surfaceDim,
      (palette, value) => palette.copyWith(
        surfaceDim: value,
        clear: value == null ? const {'surfaceDim'} : const {},
      ),
    ),
    _PaletteSpec(
      '亮表面',
      (palette) => palette.surfaceBright,
      (palette, value) => palette.copyWith(
        surfaceBright: value,
        clear: value == null ? const {'surfaceBright'} : const {},
      ),
    ),
    _PaletteSpec(
      '容器最低层',
      (palette) => palette.surfaceContainerLowest,
      (palette, value) => palette.copyWith(
        surfaceContainerLowest: value,
        clear: value == null ? const {'surfaceContainerLowest'} : const {},
      ),
    ),
    _PaletteSpec(
      '容器低层',
      (palette) => palette.surfaceContainerLow,
      (palette, value) => palette.copyWith(
        surfaceContainerLow: value,
        clear: value == null ? const {'surfaceContainerLow'} : const {},
      ),
    ),
    _PaletteSpec(
      '容器层',
      (palette) => palette.surfaceContainer,
      (palette, value) => palette.copyWith(
        surfaceContainer: value,
        clear: value == null ? const {'surfaceContainer'} : const {},
      ),
    ),
    _PaletteSpec(
      '容器高层',
      (palette) => palette.surfaceContainerHigh,
      (palette, value) => palette.copyWith(
        surfaceContainerHigh: value,
        clear: value == null ? const {'surfaceContainerHigh'} : const {},
      ),
    ),
    _PaletteSpec(
      '容器最高层',
      (palette) => palette.surfaceContainerHighest,
      (palette, value) => palette.copyWith(
        surfaceContainerHighest: value,
        clear: value == null ? const {'surfaceContainerHighest'} : const {},
      ),
    ),
  ]),
  _PaletteGroup('text', '文字', [
    _PaletteSpec(
      '表面文字',
      (palette) => palette.onSurface,
      (palette, value) => palette.copyWith(
        onSurface: value,
        clear: value == null ? const {'onSurface'} : const {},
      ),
    ),
    _PaletteSpec(
      '次要文字',
      (palette) => palette.onSurfaceVariant,
      (palette, value) => palette.copyWith(
        onSurfaceVariant: value,
        clear: value == null ? const {'onSurfaceVariant'} : const {},
      ),
    ),
  ]),
  _PaletteGroup('outline', '描边与阴影', [
    _PaletteSpec(
      '描边',
      (palette) => palette.outline,
      (palette, value) => palette.copyWith(
        outline: value,
        clear: value == null ? const {'outline'} : const {},
      ),
    ),
    _PaletteSpec(
      '浅描边',
      (palette) => palette.outlineVariant,
      (palette, value) => palette.copyWith(
        outlineVariant: value,
        clear: value == null ? const {'outlineVariant'} : const {},
      ),
    ),
    _PaletteSpec(
      '阴影色',
      (palette) => palette.shadow,
      (palette, value) => palette.copyWith(
        shadow: value,
        clear: value == null ? const {'shadow'} : const {},
      ),
    ),
    _PaletteSpec(
      '遮罩色',
      (palette) => palette.scrim,
      (palette, value) => palette.copyWith(
        scrim: value,
        clear: value == null ? const {'scrim'} : const {},
      ),
    ),
  ]),
  _PaletteGroup('inverse', '反色', [
    _PaletteSpec(
      '反色表面',
      (palette) => palette.inverseSurface,
      (palette, value) => palette.copyWith(
        inverseSurface: value,
        clear: value == null ? const {'inverseSurface'} : const {},
      ),
    ),
    _PaletteSpec(
      '反色文字',
      (palette) => palette.onInverseSurface,
      (palette, value) => palette.copyWith(
        onInverseSurface: value,
        clear: value == null ? const {'onInverseSurface'} : const {},
      ),
    ),
    _PaletteSpec(
      '反色主色',
      (palette) => palette.inversePrimary,
      (palette, value) => palette.copyWith(
        inversePrimary: value,
        clear: value == null ? const {'inversePrimary'} : const {},
      ),
    ),
  ]),
  _PaletteGroup('status', '状态色', [
    _PaletteSpec(
      '错误色',
      (palette) => palette.error,
      (palette, value) => palette.copyWith(
        error: value,
        clear: value == null ? const {'error'} : const {},
      ),
    ),
    _PaletteSpec(
      '错误色前景',
      (palette) => palette.onError,
      (palette, value) => palette.copyWith(
        onError: value,
        clear: value == null ? const {'onError'} : const {},
      ),
    ),
    _PaletteSpec(
      '错误容器',
      (palette) => palette.errorContainer,
      (palette, value) => palette.copyWith(
        errorContainer: value,
        clear: value == null ? const {'errorContainer'} : const {},
      ),
    ),
    _PaletteSpec(
      '错误容器前景',
      (palette) => palette.onErrorContainer,
      (palette, value) => palette.copyWith(
        onErrorContainer: value,
        clear: value == null ? const {'onErrorContainer'} : const {},
      ),
    ),
  ]),
];

/// 可收起的标题行：编辑器的分组和配色里的对象分组共用。
final class _CollapsibleSection extends StatefulWidget {
  const _CollapsibleSection({
    required this.headerKey,
    required this.title,
    required this.child,
    this.subtitle,
    this.titleStyle,
    this.headerPadding = const EdgeInsets.symmetric(vertical: 12),
  });

  final Key headerKey;
  final String title;
  final String? subtitle;
  final TextStyle? titleStyle;
  final EdgeInsetsGeometry headerPadding;
  final Widget child;

  @override
  State<_CollapsibleSection> createState() => _CollapsibleSectionState();
}

class _CollapsibleSectionState extends State<_CollapsibleSection> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          key: widget.headerKey,
          onTap: () => setState(() => _expanded = !_expanded),
          child: Padding(
            padding: widget.headerPadding,
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.title,
                        style: widget.titleStyle ?? theme.settingsCardTitle,
                      ),
                      if (widget.subtitle != null && _expanded) ...[
                        const SizedBox(height: 4),
                        Text(
                          widget.subtitle!,
                          style: theme.settingsCaption?.copyWith(
                            fontSize: context.ledgerType(12),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  _expanded ? Icons.expand_less : Icons.expand_more,
                  size: 20,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
        if (_expanded) widget.child,
      ],
    );
  }
}

/// 编辑器分组：默认收起，点标题才展开，避免十几个分组同时铺满一屏。
final class _SectionCard extends StatelessWidget {
  const _SectionCard({
    required this.id,
    required this.title,
    required this.child,
    this.subtitle,
  });

  final String id;
  final String title;
  final String? subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final spacing = context.ledgerSpacing;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: LedgerGlassCard(
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: spacing.cardPadding),
          child: _CollapsibleSection(
            headerKey: ValueKey('theme-editor-section-$id'),
            title: title,
            subtitle: subtitle,
            headerPadding: EdgeInsets.symmetric(vertical: spacing.cardPadding),
            child: Padding(
              padding: EdgeInsets.only(bottom: spacing.cardPadding),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}
