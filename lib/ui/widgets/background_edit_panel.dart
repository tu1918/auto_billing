import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../domain/theme/theme_tokens.dart';
import '../../ports/device_bridge.dart';
import '../theme/image_palette_io.dart';
import '../theme/ledger_theme.dart';
import '../theme/theme_edit_session.dart';
import 'color_field.dart';
import 'ledger_controls.dart';
import 'ledger_dropdown.dart';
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

/// 背景编辑面板：先编辑一组会话内的背景预设，再选择应用范围。
/// 预设不新增主题 JSON 结构；应用后仍写入现有全局 / 页面背景字段。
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

  /// 应用到某一页后同步切换真实首页页签。
  final ValueChanged<ThemePageKind>? onPageSelected;

  @override
  State<BackgroundEditPanel> createState() => _BackgroundEditPanelState();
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

  /// null 表示“跟随主题”，应用后清掉对应范围的自定义背景。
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

enum _FillMode { follow, solid, image }

enum _ApplyTarget {
  all('全部'),
  home('首页'),
  transactions('流水'),
  accounts('账户'),
  reports('报表'),
  planning('规划'),
  settings('设置');

  const _ApplyTarget(this.label);

  final String label;
}

class _BackgroundEditPanelState extends State<BackgroundEditPanel> {
  ThemeEditSession get session => widget.session;

  late List<_BackgroundPreset> _presets;
  late String _selectedPresetId;
  _ApplyTarget _applyTarget = _ApplyTarget.all;
  bool _autoPalette = false;
  int? _suggestedSeed;

  @override
  void initState() {
    super.initState();
    _presets = _initialPresets();
    _selectedPresetId = _presets.first.id;
  }

  List<_BackgroundPreset> _initialPresets() {
    final tokens = session.draft.tokens;
    final presets = <_BackgroundPreset>[];
    if (tokens.background != null || session.draft.backgroundBytes != null) {
      presets.add(
        _BackgroundPreset(
          id: 'preset-current',
          label: '预设 1',
          background: tokens.background,
          imageBytes: session.draft.backgroundBytes,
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
          imageBytes: session.draft.pageBackgroundBytes[page],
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
      _presets.firstWhere((preset) => preset.id == _selectedPresetId);

  int _fallbackSeed(ThemeTokens tokens) =>
      tokens.light?.seed ?? Theme.of(context).colorScheme.surface.toARGB32();

  ThemeBackground _emptySolid(ThemeTokens tokens) =>
      ThemeBackground(color: _fallbackSeed(tokens));

  Rect _screenRect() => Offset.zero & MediaQuery.sizeOf(context);

  void _updateSelected(_BackgroundPreset next) {
    setState(() {
      _presets = [
        for (final preset in _presets)
          if (preset.id == next.id) next else preset,
      ];
    });
  }

  void _setMode(_FillMode mode) {
    final preset = _selectedPreset;
    final tokens = session.draft.tokens;
    switch (mode) {
      case _FillMode.follow:
        _updateSelected(
          preset.copyWith(clearBackground: true, clearImageBytes: true),
        );
      case _FillMode.solid:
        final color = preset.background?.color ?? _fallbackSeed(tokens);
        _updateSelected(
          preset.copyWith(
            background: (preset.background ?? _emptySolid(tokens)).copyWith(
              color: color,
              clearImage: true,
              clearScrim: true,
              clearAccent: true,
              motif: ThemeMotif.none,
            ),
            clearImageBytes: true,
          ),
        );
      case _FillMode.image:
        final bytes = _imageBytes(preset);
        if (bytes != null) {
          _setPresetImage(preset, bytes);
        } else {
          unawaited(_pickPresetImage(preset));
        }
    }
  }

  void _setPresetImage(_BackgroundPreset preset, Uint8List bytes) {
    final tokens = session.draft.tokens;
    _updateSelected(
      preset.copyWith(
        background: (preset.background ?? _emptySolid(tokens)).copyWith(
          image: 'background.png',
          clearScrim: true,
        ),
        imageBytes: bytes,
      ),
    );
  }

  Future<void> _pickPresetImage(_BackgroundPreset preset) async {
    final rect = _screenRect();
    final bytes = await pickAndCropThemeImage(
      context: context,
      device: widget.device,
      session: session,
      label: '背景图',
      aspectRatio: rect.width / rect.height,
      anchorRect: rect,
      onMessage: _message,
    );
    if (bytes == null || !mounted) return;
    _setPresetImage(preset, bytes);
    final colors = await imagePaletteFromBytes(bytes);
    if (colors.isNotEmpty && mounted) _suggestedSeed = colors.first;
  }

  Future<void> _pickPresetColor(_BackgroundPreset preset) async {
    final tokens = session.draft.tokens;
    final initial = preset.background?.color ?? _fallbackSeed(tokens);
    final choice = await showLiveColorPickerSheet(
      context,
      title: '背景颜色',
      initial: initial,
    );
    if (choice == null || !choice.confirmed || !mounted) return;
    final color = choice.color ?? initial;
    _suggestedSeed = color;
    _updateSelected(
      preset.copyWith(
        background: (preset.background ?? _emptySolid(tokens)).copyWith(
          color: color,
          clearImage: true,
          clearScrim: true,
          clearAccent: true,
          motif: ThemeMotif.none,
        ),
        clearImageBytes: true,
      ),
    );
  }

  void _updateEffect(
    _BackgroundPreset preset, {
    double? opacity,
    double? blur,
  }) {
    final tokens = session.draft.tokens;
    final background = preset.background ?? _emptySolid(tokens);
    _updateSelected(
      preset.copyWith(
        background: background.copyWith(opacity: opacity, blur: blur),
      ),
    );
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
    setState(() {
      _presets.add(preset);
      _selectedPresetId = preset.id;
    });
  }

  void _removePreset() {
    if (_presets.length <= 1) return;
    final index = _presets.indexWhere(
      (preset) => preset.id == _selectedPresetId,
    );
    setState(() {
      _presets.removeAt(index);
      _selectedPresetId = _presets[index.clamp(0, _presets.length - 1)].id;
    });
  }

  Uint8List? _imageBytes(_BackgroundPreset preset) {
    if (preset.imageBytes != null) return preset.imageBytes;
    if (preset.background?.image == session.draft.tokens.background?.image) {
      return session.draft.backgroundBytes;
    }
    for (final page in ThemePageKind.values) {
      if (preset.background?.image ==
          session.draft.tokens.pages[page]?.background?.image) {
        return session.draft.pageBackgroundBytes[page];
      }
    }
    return null;
  }

  Future<int?> _seedFor(_BackgroundPreset preset) async {
    if (preset.background?.color case final color?) return color;
    final bytes = _imageBytes(preset);
    if (bytes != null && mounted) {
      final colors = await imagePaletteFromBytes(bytes);
      if (colors.isNotEmpty) return colors.first;
    }
    return _suggestedSeed;
  }

  Future<void> _applyPreset() async {
    final preset = _selectedPreset;
    final target = _applyTarget;
    final bytes = _imageBytes(preset);
    if (target == _ApplyTarget.all) {
      session.setBackground(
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
      session.setPageBackground(page, preset.background, imageBytes: bytes);
      widget.onPageSelected?.call(page);
    }
    if (_autoPalette && preset.background != null && mounted) {
      final seed = await _seedFor(preset);
      if (seed != null && mounted) {
        session.applyBackgroundSeed(seed);
        _message('已按背景主色重设整套配色');
      }
    }
    if (!mounted) return;
    _message('已应用到${target == _ApplyTarget.all ? '全部页面' : target.label}页');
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
    final preset = _selectedPreset;
    final mode = _modeOf(preset);
    final background = preset.background;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text('背景预设', style: theme.settingsItemTitle),
              const Spacer(),
              IconButton(
                key: const ValueKey('background-preset-add'),
                tooltip: '新建预设',
                onPressed: _addPreset,
                icon: const Icon(Icons.add_circle_outline, size: 20),
              ),
              IconButton(
                key: const ValueKey('background-preset-remove'),
                tooltip: '删除预设',
                onPressed: _presets.length <= 1 ? null : _removePreset,
                icon: const Icon(Icons.remove_circle_outline, size: 20),
              ),
            ],
          ),
          _choiceChips<_BackgroundPreset>(
            key: const ValueKey('background-presets'),
            value: preset,
            values: _presets,
            labelOf: (preset) => preset.label,
            onChanged: (preset) =>
                setState(() => _selectedPresetId = preset.id),
          ),
          Padding(
            key: const ValueKey('background-effect-summary'),
            padding: const EdgeInsets.only(top: 8, bottom: 2),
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
                    _presetSummary(preset),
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
          Text('背景内容', style: theme.settingsSection),
          _modeBar(
            key: const ValueKey('background-preset-modes'),
            value: mode,
            values: _FillMode.values,
            labelOf: (mode) => switch (mode) {
              _FillMode.follow => '跟随主题',
              _FillMode.solid => '纯色',
              _FillMode.image => '图片',
            },
            onChanged: _setMode,
          ),
          const SizedBox(height: 8),
          if (mode == _FillMode.image)
            _imageRow(
              key: const ValueKey('background-preset-image'),
              bytes: _imageBytes(preset),
              onPick: () => unawaited(_pickPresetImage(preset)),
              onClear: () => _updateSelected(
                preset.copyWith(
                  background: (background ?? _emptySolid(session.draft.tokens))
                      .copyWith(clearImage: true, clearScrim: true),
                  clearImageBytes: true,
                ),
              ),
            )
          else if (mode == _FillMode.solid)
            _colorRow(
              key: const ValueKey('background-preset-color'),
              value: background?.color,
              fallback: _fallbackSeed(session.draft.tokens),
            )
          else
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest,
                borderRadius: context.ledgerShapes.circular(12),
              ),
              child: Text('不画自定义背景，应用后回到当前主题配色。', style: theme.settingsCaption),
            ),
          ...[if (background != null) _effectControls(background: background)],
          const SizedBox(height: 12),
          LedgerSwitchListTile(
            key: const ValueKey('background-auto-palette'),
            contentPadding: EdgeInsets.zero,
            value: _autoPalette,
            onChanged: (value) => setState(() => _autoPalette = value),
            title: Text('配色随背景更新', style: theme.settingsItemTitle),
            subtitle: Text(
              '应用预设时按背景主色重算整套配色；已单独改过的颜色会被覆盖。',
              style: theme.settingsCaption,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Text('应用到', style: theme.settingsItemTitle),
              const SizedBox(width: 10),
              Expanded(
                child: LedgerSelect<_ApplyTarget>(
                  controlKey: const ValueKey('background-apply-target'),
                  initialValue: _applyTarget,
                  items: [
                    for (final target in _ApplyTarget.values)
                      DropdownMenuItem<_ApplyTarget>(
                        value: target,
                        child: Text(target.label),
                      ),
                  ],
                  onChanged: (target) {
                    if (target != null) {
                      setState(() => _applyTarget = target);
                    }
                  },
                ),
              ),
              const SizedBox(width: 10),
              FilledButton.icon(
                key: const ValueKey('background-apply'),
                onPressed: _applyPreset,
                icon: const Icon(Icons.check_rounded, size: 18),
                label: const Text('应用'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _effectControls({required ThemeBackground background}) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('背景效果', style: theme.settingsSection),
          SliderRow(
            key: const ValueKey('background-preset-opacity'),
            label: '透明度',
            value: background.opacity,
            min: 0.1,
            max: 1,
            divisions: 18,
            format: (value) => '${(value * 100).round()}%',
            onChanged: (value) =>
                _updateEffect(_selectedPreset, opacity: value),
          ),
          SliderRow(
            key: const ValueKey('background-preset-blur'),
            label: '毛玻璃模糊',
            value: background.blur,
            min: 0,
            max: 40,
            divisions: 40,
            format: (value) => '${value.round()}',
            onChanged: (value) => _updateEffect(_selectedPreset, blur: value),
          ),
        ],
      ),
    );
  }

  _FillMode _modeOf(_BackgroundPreset preset) {
    final background = preset.background;
    if (background == null) return _FillMode.follow;
    return background.image == null ? _FillMode.solid : _FillMode.image;
  }

  String _presetSummary(_BackgroundPreset preset) {
    final background = preset.background;
    if (background == null) return '当前预设：跟随主题配色';
    final effect =
        '透明度 ${(background.opacity * 100).round()}% · 模糊 ${background.blur.round()}';
    if (background.image != null) return '当前预设：图片背景 · $effect';
    final color = background.color;
    return color == null
        ? '当前预设：独立背景 · $effect'
        : '当前预设：纯色 ${colorHex(color)} · $effect';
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
              final compact = label.length <= 2;
              return ChoiceChip(
                label: SizedBox(
                  width: compact ? shortLabelMinWidth : null,
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                  ),
                ),
                selected: item == value,
                showCheckmark: false,
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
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

  Widget _colorRow({Key? key, required int? value, required int fallback}) {
    final theme = Theme.of(context);
    final color = value == null ? null : Color(value);
    return InkWell(
      key: key,
      borderRadius: context.ledgerShapes.circular(12),
      onTap: () => unawaited(_pickPresetColor(_selectedPreset)),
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
