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

/// 应用内的主题编辑器：所有 token 都可以从界面调整，保存为 id=`custom`
/// 的主题包，随后交给启动时的主题管线加载与应用。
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

class _ThemeEditorPageState extends State<ThemeEditorPage> {
  late ThemeTokens _draft = _initialDraft();
  late final TextEditingController _name;
  late final TextEditingController _fontFamily;
  late final TextEditingController _fontFallback;
  Brightness _previewBrightness = Brightness.light;
  bool _saving = false;
  late String? _backgroundPath = widget.service.backgroundPathOf(
    widget.currentId,
  );
  Uint8List? _backgroundBytes;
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
      }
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
        _message('已按图片主色重设配色，原有逐项颜色被清空');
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
      );
    });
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
      child: SizedBox(height: 110, width: double.infinity, child: image),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final spacing = context.ledgerSpacing;
    return Scaffold(
      backgroundColor: theme.colorScheme.surface,
      appBar: AppBar(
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
          const SizedBox(height: 12),
          _EditorPreview(
            tokens: _draft,
            backgroundImageBytes: _backgroundBytes,
            brightness: _previewBrightness,
            onBrightnessChanged: (value) =>
                setState(() => _previewBrightness = value),
          ),
          const SizedBox(height: 12),
          _SectionCard(
            title: '配色 · 亮色',
            subtitle: '色块为具体覆盖；显示“自动”时由种子色生成。',
            child: _paletteEditor(_draft.light!, isDark: false),
          ),
          _SectionCard(
            title: '配色 · 暗色',
            subtitle: '暗色模式使用这一组；缺省角色同样由种子生成。',
            child: _paletteEditor(_draft.dark!, isDark: true),
          ),
          _SectionCard(
            title: '背景',
            subtitle: '可导入一张图片；图片存在时优先显示，底色与纹样只作为缺图回退。',
            child: Column(
              children: [
                _backgroundPreview(theme),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        key: const ValueKey('theme-editor-background-pick'),
                        onPressed: _pickBackground,
                        icon: const Icon(Icons.add_photo_alternate_outlined),
                        label: Text(
                          _draft.background?.image == null ? '选择图片' : '更换图片',
                        ),
                      ),
                    ),
                    if (_draft.background?.image != null) ...[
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
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text('从图片取色', style: theme.settingsItemTitle),
                  ),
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
                if (_draft.background?.image != null) ...[
                  const SizedBox(height: 12),
                  DropdownButtonFormField<ThemeImageFit>(
                    key: const ValueKey('theme-editor-background-fit'),
                    initialValue:
                        _draft.background?.imageFit ?? ThemeImageFit.cover,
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
                      final background =
                          _draft.background ?? const ThemeBackground();
                      _update(
                        _draft.copyWith(
                          background: background.copyWith(imageFit: value),
                        ),
                      );
                    },
                  ),
                  _SliderRow(
                    key: const ValueKey('theme-editor-background-opacity'),
                    label: '图片透明度',
                    value: _draft.background?.imageOpacity ?? 1,
                    min: 0,
                    max: 1,
                    divisions: 20,
                    format: (value) => '${(value * 100).round()}%',
                    onChanged: (value) {
                      final background =
                          _draft.background ?? const ThemeBackground();
                      _update(
                        _draft.copyWith(
                          background: background.copyWith(imageOpacity: value),
                        ),
                      );
                    },
                  ),
                  _SliderRow(
                    key: const ValueKey(
                      'theme-editor-background-scrim-opacity',
                    ),
                    label: '遮罩浓度',
                    value: _draft.background?.scrimOpacity ?? 0.45,
                    min: 0,
                    max: 1,
                    divisions: 20,
                    format: (value) => '${(value * 100).round()}%',
                    onChanged: (value) {
                      final background =
                          _draft.background ?? const ThemeBackground();
                      _update(
                        _draft.copyWith(
                          background: background.copyWith(scrimOpacity: value),
                        ),
                      );
                    },
                  ),
                  ColorField(
                    label: '遮罩色',
                    value: _draft.background?.scrim,
                    allowClear: true,
                    caption: '未设置时使用调色板 surface',
                    onChanged: (value) {
                      final background =
                          _draft.background ?? const ThemeBackground();
                      _update(
                        _draft.copyWith(
                          background: value == null
                              ? background.copyWith(clearScrim: true)
                              : background.copyWith(scrim: value),
                        ),
                      );
                    },
                  ),
                ],
                DropdownButtonFormField<ThemeMotif>(
                  initialValue: _draft.background?.motif ?? ThemeMotif.none,
                  decoration: const InputDecoration(labelText: '背景纹样'),
                  items: const [
                    DropdownMenuItem(
                      value: ThemeMotif.none,
                      child: Text('纯色 / 渐变'),
                    ),
                    DropdownMenuItem(
                      value: ThemeMotif.deepWhale,
                      child: Text('深海鲸鱼娘'),
                    ),
                  ],
                  onChanged: (value) => _update(
                    _draft.copyWith(
                      background: (_draft.background ?? const ThemeBackground())
                          .copyWith(motif: value),
                    ),
                  ),
                ),
                _SliderRow(
                  label: '纹样透明度',
                  value: _draft.background?.opacity ?? 1,
                  min: 0,
                  max: 1,
                  divisions: 20,
                  format: (value) => '${(value * 100).round()}%',
                  onChanged: (value) => _update(
                    _draft.copyWith(
                      background: (_draft.background ?? const ThemeBackground())
                          .copyWith(opacity: value),
                    ),
                  ),
                ),
                ColorField(
                  label: '背景底色',
                  value: _draft.background?.color,
                  allowClear: true,
                  caption: '未设置时使用调色板 surface',
                  onChanged: (value) {
                    final background =
                        _draft.background ?? const ThemeBackground();
                    _update(
                      _draft.copyWith(
                        background: value == null
                            ? background.copyWith(clearColor: true)
                            : background.copyWith(color: value),
                      ),
                    );
                  },
                ),
                ColorField(
                  label: '渐变收尾色',
                  value: _draft.background?.accent,
                  allowClear: true,
                  caption: '未设置时跟随背景底色',
                  onChanged: (value) {
                    final background =
                        _draft.background ?? const ThemeBackground();
                    _update(
                      _draft.copyWith(
                        background: value == null
                            ? background.copyWith(clearAccent: true)
                            : background.copyWith(accent: value),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
          _SectionCard(
            title: '圆角',
            subtitle: '每个组件的圆角独立可调，scale 会再乘到所有圆角上。',
            child: Column(
              children: [
                _SliderRow(
                  label: '按钮',
                  value: _draft.shape.buttonRadius,
                  min: 0,
                  max: 48,
                  divisions: 48,
                  onChanged: (value) => _update(
                    _draft.copyWith(
                      shape: _draft.shape.copyWith(buttonRadius: value),
                    ),
                  ),
                ),
                _SliderRow(
                  label: '卡片',
                  value: _draft.shape.cardRadius,
                  min: 0,
                  max: 48,
                  divisions: 48,
                  onChanged: (value) => _update(
                    _draft.copyWith(
                      shape: _draft.shape.copyWith(cardRadius: value),
                    ),
                  ),
                ),
                _SliderRow(
                  label: '对话框',
                  value: _draft.shape.dialogRadius,
                  min: 0,
                  max: 48,
                  divisions: 48,
                  onChanged: (value) => _update(
                    _draft.copyWith(
                      shape: _draft.shape.copyWith(dialogRadius: value),
                    ),
                  ),
                ),
                _SliderRow(
                  label: '弹层',
                  value: _draft.shape.sheetRadius,
                  min: 0,
                  max: 48,
                  divisions: 48,
                  onChanged: (value) => _update(
                    _draft.copyWith(
                      shape: _draft.shape.copyWith(sheetRadius: value),
                    ),
                  ),
                ),
                _SliderRow(
                  label: '输入框',
                  value: _draft.shape.inputRadius,
                  min: 0,
                  max: 48,
                  divisions: 48,
                  onChanged: (value) => _update(
                    _draft.copyWith(
                      shape: _draft.shape.copyWith(inputRadius: value),
                    ),
                  ),
                ),
                _SliderRow(
                  label: '列表项',
                  value: _draft.shape.tileRadius,
                  min: 0,
                  max: 48,
                  divisions: 48,
                  onChanged: (value) => _update(
                    _draft.copyWith(
                      shape: _draft.shape.copyWith(tileRadius: value),
                    ),
                  ),
                ),
                _SliderRow(
                  label: '标签',
                  value: _draft.shape.chipRadius,
                  min: 0,
                  max: 48,
                  divisions: 48,
                  onChanged: (value) => _update(
                    _draft.copyWith(
                      shape: _draft.shape.copyWith(chipRadius: value),
                    ),
                  ),
                ),
                _SliderRow(
                  label: '导航',
                  value: _draft.shape.navigationRadius,
                  min: 0,
                  max: 48,
                  divisions: 48,
                  onChanged: (value) => _update(
                    _draft.copyWith(
                      shape: _draft.shape.copyWith(navigationRadius: value),
                    ),
                  ),
                ),
                _SliderRow(
                  label: '提示条',
                  value: _draft.shape.snackbarRadius,
                  min: 0,
                  max: 48,
                  divisions: 48,
                  onChanged: (value) => _update(
                    _draft.copyWith(
                      shape: _draft.shape.copyWith(snackbarRadius: value),
                    ),
                  ),
                ),
                _SliderRow(
                  label: '加号',
                  value: _draft.shape.fabRadius,
                  min: 0,
                  max: 48,
                  divisions: 48,
                  onChanged: (value) => _update(
                    _draft.copyWith(
                      shape: _draft.shape.copyWith(fabRadius: value),
                    ),
                  ),
                ),
                _SliderRow(
                  label: '面板',
                  value: _draft.shape.panelRadius,
                  min: 0,
                  max: 48,
                  divisions: 48,
                  onChanged: (value) => _update(
                    _draft.copyWith(
                      shape: _draft.shape.copyWith(panelRadius: value),
                    ),
                  ),
                ),
                _SliderRow(
                  label: '小圆角',
                  value: _draft.shape.smallRadius,
                  min: 0,
                  max: 48,
                  divisions: 48,
                  onChanged: (value) => _update(
                    _draft.copyWith(
                      shape: _draft.shape.copyWith(smallRadius: value),
                    ),
                  ),
                ),
                _SliderRow(
                  label: '全局倍率',
                  value: _draft.shape.scale,
                  min: 0.5,
                  max: 2,
                  divisions: 30,
                  format: (value) => value.toStringAsFixed(2),
                  onChanged: (value) => _update(
                    _draft.copyWith(shape: _draft.shape.copyWith(scale: value)),
                  ),
                ),
              ],
            ),
          ),
          _SectionCard(
            title: '间距与卡片宽度',
            subtitle: 'pagePadding 决定页面留白，cardMaxWidth 直接限制卡片最大宽度。',
            child: Column(
              children: [
                _SliderRow(
                  label: '页面留白',
                  value: _draft.spacing?.pagePadding ?? 20,
                  min: 8,
                  max: 40,
                  divisions: 32,
                  format: (value) => value.toStringAsFixed(0),
                  onChanged: (value) => _update(
                    _draft.copyWith(
                      spacing: (_draft.spacing ?? const ThemeSpacing())
                          .copyWith(pagePadding: value),
                    ),
                  ),
                ),
                _SliderRow(
                  label: '分组间距',
                  value: _draft.spacing?.sectionGap ?? 24,
                  min: 8,
                  max: 48,
                  divisions: 40,
                  format: (value) => value.toStringAsFixed(0),
                  onChanged: (value) => _update(
                    _draft.copyWith(
                      spacing: (_draft.spacing ?? const ThemeSpacing())
                          .copyWith(sectionGap: value),
                    ),
                  ),
                ),
                _SliderRow(
                  label: '卡片内边距',
                  value: _draft.spacing?.cardPadding ?? 16,
                  min: 8,
                  max: 32,
                  divisions: 24,
                  format: (value) => value.toStringAsFixed(0),
                  onChanged: (value) => _update(
                    _draft.copyWith(
                      spacing: (_draft.spacing ?? const ThemeSpacing())
                          .copyWith(cardPadding: value),
                    ),
                  ),
                ),
                _SliderRow(
                  label: '条目间距',
                  value: _draft.spacing?.itemGap ?? 12,
                  min: 4,
                  max: 28,
                  divisions: 24,
                  format: (value) => value.toStringAsFixed(0),
                  onChanged: (value) => _update(
                    _draft.copyWith(
                      spacing: (_draft.spacing ?? const ThemeSpacing())
                          .copyWith(itemGap: value),
                    ),
                  ),
                ),
                _SliderRow(
                  label: '间距倍率',
                  value: _draft.spacing?.scale ?? 1,
                  min: 0.8,
                  max: 1.25,
                  divisions: 18,
                  format: (value) => value.toStringAsFixed(2),
                  onChanged: (value) => _update(
                    _draft.copyWith(
                      spacing: (_draft.spacing ?? const ThemeSpacing())
                          .copyWith(scale: value),
                    ),
                  ),
                ),
                _SliderRow(
                  label: '卡片最大宽度',
                  value: _draft.spacing?.cardMaxWidth ?? 0,
                  min: 0,
                  max: 600,
                  divisions: 60,
                  format: (value) =>
                      value <= 0 ? '铺满' : '${value.toStringAsFixed(0)}px',
                  onChanged: (value) => _update(
                    _draft.copyWith(
                      spacing: (_draft.spacing ?? const ThemeSpacing())
                          .copyWith(cardMaxWidth: value),
                    ),
                  ),
                ),
              ],
            ),
          ),
          _SectionCard(
            title: '字体与字号',
            subtitle: '字体名留空时使用系统字体；字号按 Material 角色设置。',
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
                const SizedBox(height: 12),
                _WeightDropdown(
                  label: '金额 / 大标题字重',
                  value: _draft.typography?.displayWeight ?? 700,
                  onChanged: (value) => _updateTypography(
                    (typography) => typography.copyWith(displayWeight: value),
                  ),
                ),
                _WeightDropdown(
                  label: '页面标题字重',
                  value: _draft.typography?.headlineWeight ?? 700,
                  onChanged: (value) => _updateTypography(
                    (typography) => typography.copyWith(headlineWeight: value),
                  ),
                ),
                _WeightDropdown(
                  label: '卡片标题字重',
                  value: _draft.typography?.titleWeight ?? 700,
                  onChanged: (value) => _updateTypography(
                    (typography) => typography.copyWith(titleWeight: value),
                  ),
                ),
                _WeightDropdown(
                  label: '正文字重',
                  value: _draft.typography?.bodyWeight ?? 400,
                  onChanged: (value) => _updateTypography(
                    (typography) => typography.copyWith(bodyWeight: value),
                  ),
                ),
                _WeightDropdown(
                  label: '标签字重',
                  value: _draft.typography?.labelWeight ?? 600,
                  onChanged: (value) => _updateTypography(
                    (typography) => typography.copyWith(labelWeight: value),
                  ),
                ),
                _SliderRow(
                  label: '金额字号',
                  value: _draft.typography?.displaySize ?? 34,
                  min: 8,
                  max: 72,
                  divisions: 64,
                  onChanged: (value) => _updateTypography(
                    (typography) => typography.copyWith(displaySize: value),
                  ),
                ),
                _SliderRow(
                  label: '标题字号',
                  value: _draft.typography?.titleSize ?? 21,
                  min: 8,
                  max: 72,
                  divisions: 64,
                  onChanged: (value) => _updateTypography(
                    (typography) => typography.copyWith(titleSize: value),
                  ),
                ),
                _SliderRow(
                  label: '次级标题',
                  value: _draft.typography?.subtitleSize ?? 16,
                  min: 8,
                  max: 72,
                  divisions: 64,
                  onChanged: (value) => _updateTypography(
                    (typography) => typography.copyWith(subtitleSize: value),
                  ),
                ),
                _SliderRow(
                  label: '正文字号',
                  value: _draft.typography?.bodySize ?? 14,
                  min: 8,
                  max: 72,
                  divisions: 64,
                  onChanged: (value) => _updateTypography(
                    (typography) => typography.copyWith(bodySize: value),
                  ),
                ),
                _SliderRow(
                  label: '说明字号',
                  value: _draft.typography?.captionSize ?? 12,
                  min: 8,
                  max: 72,
                  divisions: 64,
                  onChanged: (value) => _updateTypography(
                    (typography) => typography.copyWith(captionSize: value),
                  ),
                ),
                _SliderRow(
                  label: '标签字号',
                  value: _draft.typography?.labelSize ?? 14,
                  min: 8,
                  max: 72,
                  divisions: 64,
                  onChanged: (value) => _updateTypography(
                    (typography) => typography.copyWith(labelSize: value),
                  ),
                ),
                _SliderRow(
                  label: '全局字号倍率',
                  value: _draft.textScale,
                  min: 0.85,
                  max: 1.3,
                  divisions: 45,
                  format: (value) => value.toStringAsFixed(2),
                  onChanged: (value) =>
                      _update(_draft.copyWith(textScale: value)),
                ),
              ],
            ),
          ),
          _SectionCard(
            title: '组件',
            subtitle: '顶栏、按钮尺寸与开关控件风格。',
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
                _SliderRow(
                  label: '按钮最小高度',
                  value: _draft.components?.buttonMinHeight ?? 48,
                  min: 32,
                  max: 72,
                  divisions: 40,
                  onChanged: (value) => _updateComponents(
                    (components) => components.copyWith(buttonMinHeight: value),
                  ),
                ),
                _SliderRow(
                  label: '按钮横向内边距',
                  value: _draft.components?.buttonPaddingX ?? 20,
                  min: 8,
                  max: 40,
                  divisions: 32,
                  onChanged: (value) => _updateComponents(
                    (components) => components.copyWith(buttonPaddingX: value),
                  ),
                ),
                _SliderRow(
                  label: '按钮纵向内边距',
                  value: _draft.components?.buttonPaddingY ?? 13,
                  min: 6,
                  max: 28,
                  divisions: 22,
                  onChanged: (value) => _updateComponents(
                    (components) => components.copyWith(buttonPaddingY: value),
                  ),
                ),
                _DropdownRow<ThemePageTransitions>(
                  label: '页面转场',
                  value:
                      _draft.components?.pageTransitions ??
                      ThemePageTransitions.material,
                  items: const {
                    ThemePageTransitions.material: 'Material',
                    ThemePageTransitions.cupertino: 'Cupertino',
                  },
                  onChanged: (value) => _updateComponents(
                    (components) => components.copyWith(pageTransitions: value),
                  ),
                ),
                _DropdownRow<ThemeControlStyle>(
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
                _DropdownRow<ThemeShell>(
                  label: '页面骨架',
                  value: _draft.components?.shell ?? ThemeShell.ledger,
                  items: const {
                    ThemeShell.ledger: '底部托盘',
                    ThemeShell.compact: '顶部页签',
                    ThemeShell.ios: 'iOS 页签',
                  },
                  onChanged: (value) => _updateComponents(
                    (components) => components.copyWith(shell: value),
                  ),
                ),
              ],
            ),
          ),
          _SectionCard(
            title: '表面效果',
            subtitle: '透明度、毛玻璃与阴影。',
            child: Column(
              children: [
                _SliderRow(
                  label: '表面透明度',
                  value: _draft.effects?.surfaceOpacity ?? 1,
                  min: 0.2,
                  max: 1,
                  divisions: 16,
                  format: (value) => '${(value * 100).round()}%',
                  onChanged: (value) => _updateEffects(
                    (effects) => effects.copyWith(surfaceOpacity: value),
                  ),
                ),
                _SliderRow(
                  label: '毛玻璃模糊',
                  value: _draft.effects?.blurSigma ?? 0,
                  min: 0,
                  max: 40,
                  divisions: 40,
                  onChanged: (value) => _updateEffects(
                    (effects) => effects.copyWith(blurSigma: value),
                  ),
                ),
                _SliderRow(
                  label: '阴影强度',
                  value: _draft.effects?.shadowOpacity ?? 0,
                  min: 0,
                  max: 1,
                  divisions: 20,
                  format: (value) => '${(value * 100).round()}%',
                  onChanged: (value) => _updateEffects(
                    (effects) => effects.copyWith(shadowOpacity: value),
                  ),
                ),
                _SliderRow(
                  label: '阴影模糊',
                  value: _draft.effects?.shadowBlur ?? 0,
                  min: 0,
                  max: 40,
                  divisions: 40,
                  onChanged: (value) => _updateEffects(
                    (effects) => effects.copyWith(shadowBlur: value),
                  ),
                ),
                _SliderRow(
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
                  subtitle: const Text('关闭时继承全局透明度与模糊'),
                  value: _draft.effects?.navigationSurfaceOpacity != null,
                  onChanged: (value) {
                    _updateEffects(
                      (effects) => value
                          ? effects.copyWith(
                              navigationSurfaceOpacity: effects.surfaceOpacity,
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
                  _SliderRow(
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
                  _SliderRow(
                    label: '导航模糊',
                    value: _draft.effects!.navigationBlurSigma ?? 0,
                    min: 0,
                    max: 40,
                    divisions: 40,
                    onChanged: (value) => _updateEffects(
                      (effects) => effects.copyWith(navigationBlurSigma: value),
                    ),
                  ),
                ],
              ],
            ),
          ),
          _SectionCard(
            title: '平台品牌色',
            subtitle: '微信、支付宝、京东、美团、抖音的识别色。',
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
          const SizedBox(height: 20),
          FilledButton.icon(
            key: const ValueKey('theme-editor-save-bottom'),
            onPressed: _saving ? null : _save,
            icon: const Icon(Icons.save_outlined),
            label: Text(_saving ? '正在保存…' : '保存并应用'),
          ),
          const SizedBox(height: 10),
          Text(
            '保存后会生成一份本机主题包并立即应用；之后仍可在主题包里预览、分享或删除。',
            style: theme.settingsCaption,
          ),
        ],
      ),
    );
  }

  Widget _paletteEditor(ThemePalette palette, {required bool isDark}) {
    final specs = _paletteSpecs();
    return Column(
      children: [
        ColorField(
          label: '种子色',
          value: palette.seed,
          onChanged: (value) {
            if (value == null) return;
            _setPalette(isDark, palette.copyWith(seed: value));
          },
        ),
        for (final spec in specs)
          ColorField(
            label: spec.label,
            value: spec.read(palette),
            allowClear: true,
            onChanged: (value) =>
                _setPalette(isDark, spec.write(palette, value)),
          ),
      ],
    );
  }

  void _setPalette(bool isDark, ThemePalette palette) {
    _update(
      isDark ? _draft.copyWith(dark: palette) : _draft.copyWith(light: palette),
    );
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

  void _updateEffects(ThemeEffects Function(ThemeEffects effects) change) {
    final effects = _draft.effects ?? const ThemeEffects();
    _update(_draft.copyWith(effects: change(effects)));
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

final class _PaletteSpec {
  const _PaletteSpec(this.label, this.read, this.write);

  final String label;
  final int? Function(ThemePalette palette) read;
  final ThemePalette Function(ThemePalette palette, int? value) write;
}

List<_PaletteSpec> _paletteSpecs() => [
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
  _PaletteSpec(
    '页面表面',
    (palette) => palette.surface,
    (palette, value) => palette.copyWith(
      surface: value,
      clear: value == null ? const {'surface'} : const {},
    ),
  ),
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
];

final class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.title, required this.child, this.subtitle});

  final String title;
  final String? subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final spacing = context.ledgerSpacing;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: LedgerGlassCard(
        child: Padding(
          padding: EdgeInsets.all(spacing.cardPadding),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: theme.settingsCardTitle),
              if (subtitle != null) ...[
                const SizedBox(height: 4),
                Text(subtitle!, style: theme.settingsCaption),
              ],
              const SizedBox(height: 10),
              child,
            ],
          ),
        ),
      ),
    );
  }
}

final class _SliderRow extends StatelessWidget {
  const _SliderRow({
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
    return Row(
      children: [
        SizedBox(width: 112, child: Text(label, style: theme.settingsCaption)),
        Expanded(
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            divisions: divisions,
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 56,
          child: Text(
            format?.call(value) ?? value.toStringAsFixed(0),
            style: theme.settingsCaption,
            textAlign: TextAlign.end,
          ),
        ),
      ],
    );
  }
}

final class _WeightDropdown extends StatelessWidget {
  const _WeightDropdown({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => _DropdownRow<int>(
    label: label,
    value: value,
    items: const {
      100: '100',
      200: '200',
      300: '300',
      400: '400',
      500: '500',
      600: '600',
      700: '700',
      800: '800',
      900: '900',
    },
    onChanged: onChanged,
  );
}

final class _DropdownRow<T> extends StatelessWidget {
  const _DropdownRow({
    required this.label,
    required this.value,
    required this.items,
    required this.onChanged,
  });

  final String label;
  final T value;
  final Map<T, String> items;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: Theme.of(context).settingsCaption),
          ),
          DropdownButton<T>(
            value: value,
            items: [
              for (final entry in items.entries)
                DropdownMenuItem(value: entry.key, child: Text(entry.value)),
            ],
            onChanged: (next) {
              if (next != null) onChanged(next);
            },
          ),
        ],
      ),
    );
  }
}

final class _EditorPreview extends StatelessWidget {
  const _EditorPreview({
    required this.tokens,
    required this.backgroundImageBytes,
    required this.brightness,
    required this.onBrightnessChanged,
  });

  final ThemeTokens tokens;
  final Uint8List? backgroundImageBytes;
  final Brightness brightness;
  final ValueChanged<Brightness> onBrightnessChanged;

  @override
  Widget build(BuildContext context) {
    return LedgerGlassCard(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text('实时预览', style: Theme.of(context).settingsCardTitle),
                const Spacer(),
                SegmentedButton<Brightness>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: Brightness.light, label: Text('亮色')),
                    ButtonSegment(value: Brightness.dark, label: Text('暗色')),
                  ],
                  selected: {brightness},
                  onSelectionChanged: (selection) =>
                      onBrightnessChanged(selection.first),
                ),
              ],
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: context.ledgerShapes.panelRadius,
              child: Theme(
                data: buildLedgerThemeWithBackground(
                  brightness,
                  tokens,
                  null,
                  backgroundImageBytes: backgroundImageBytes,
                ),
                child: Builder(
                  builder: (context) {
                    final theme = Theme.of(context);
                    final shapes = context.ledgerShapes;
                    return SizedBox(
                      height: 260,
                      child: LedgerBackdrop(
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Container(
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  color: theme.colorScheme.primary,
                                  borderRadius: shapes.panelRadius,
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '总资产',
                                      style: theme.textTheme.labelLarge
                                          ?.copyWith(
                                            color: theme.colorScheme.onPrimary
                                                .withValues(alpha: 0.72),
                                          ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      '¥ 128.00',
                                      style: ledgerMoneyStyle(
                                        context,
                                        color: theme.colorScheme.onPrimary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 10),
                              Card(
                                child: Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: Row(
                                    children: [
                                      Text(
                                        '微信 · 午餐',
                                        style: theme.textTheme.bodyMedium,
                                      ),
                                      const Spacer(),
                                      Text(
                                        '-¥ 25.00',
                                        style: theme.textTheme.bodyMedium
                                            ?.copyWith(
                                              color:
                                                  theme.colorScheme.onSurface,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              const Spacer(),
                              Row(
                                children: [
                                  FilledButton(
                                    onPressed: () {},
                                    child: const Text('记一笔'),
                                  ),
                                  const SizedBox(width: 8),
                                  const Chip(label: Text('餐饮')),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
