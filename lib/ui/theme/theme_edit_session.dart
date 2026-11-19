import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../domain/theme/theme_tokens.dart';

/// 编辑会话里的完整草稿：token 加上还没落盘的图片字节。
final class ThemeDraft {
  const ThemeDraft({
    required this.tokens,
    this.backgroundBytes,
    this.componentImageBytes = const {},
  });

  final ThemeTokens tokens;
  final Uint8List? backgroundBytes;
  final Map<ThemeComponentKind, Uint8List> componentImageBytes;
}

/// 就地主题编辑的会话状态：草稿、撤销/重做、当前选中组件与亮暗同步。
///
/// 颜色按当前主题调色板的角色映射到另一套；找不到足够接近的角色时
/// 回落到 HSL 翻转，保证任何时候都有一套可用的默认值。
final class ThemeEditSession extends ChangeNotifier {
  factory ThemeEditSession({
    required ThemeDraft initial,
    required Brightness editingBrightness,
  }) => ThemeEditSession._(initial, editingBrightness);

  ThemeEditSession._(ThemeDraft initial, this._editingBrightness)
    : _history = [initial];

  final List<ThemeDraft> _history;
  int _index = 0;
  String? _lastCoalesceKey;
  ThemeComponentKind? _selected;
  Brightness _editingBrightness;
  bool _syncBrightness = true;
  final List<_TargetHandle> _targets = [];

  /// 预览态里页面本身被冻结，点击由上层统一命中：
  /// 目标把自己的 [BuildContext] 登记进来，点按位置落在哪个矩形里就选中哪一类。
  void registerTarget(ThemeComponentKind kind, BuildContext context) {
    _targets
      ..removeWhere((handle) => handle.context == context)
      ..add(_TargetHandle(kind, context));
  }

  void unregisterTarget(BuildContext context) {
    _targets.removeWhere((handle) => handle.context == context);
  }

  /// 返回包含 [globalPosition] 的最小目标；都不命中时返回 null。
  ThemeComponentKind? targetAt(Offset globalPosition) {
    ThemeComponentKind? hit;
    var bestArea = double.infinity;
    for (final handle in _targets) {
      final renderObject = handle.context.findRenderObject();
      if (renderObject is! RenderBox ||
          !renderObject.attached ||
          !renderObject.hasSize) {
        continue;
      }
      final rect = renderObject.localToGlobal(Offset.zero) & renderObject.size;
      if (!rect.contains(globalPosition)) continue;
      final area = rect.width * rect.height;
      if (area < bestArea) {
        bestArea = area;
        hit = handle.kind;
      }
    }
    return hit;
  }

  ThemeDraft get draft => _history[_index];
  ThemeComponentKind? get selected => _selected;
  Brightness get editingBrightness => _editingBrightness;
  bool get syncBrightness => _syncBrightness;
  bool get canUndo => _index > 0;
  bool get canRedo => _index < _history.length - 1;
  bool get dirty => _index > 0;

  void select(ThemeComponentKind? kind) {
    if (_selected == kind) return;
    _selected = kind;
    _lastCoalesceKey = null;
    notifyListeners();
  }

  /// 第一次切到另一套亮度后，同步永久关闭。
  void switchBrightness() {
    _editingBrightness = _editingBrightness == Brightness.dark
        ? Brightness.light
        : Brightness.dark;
    _syncBrightness = false;
    _lastCoalesceKey = null;
    notifyListeners();
  }

  void updateStyle(
    ThemeComponentKind kind,
    ThemeComponentStyle style, {
    String? coalesceKey,
  }) {
    var tokens = draft.tokens.replaceComponentStyle(
      kind,
      style,
      dark: _editingBrightness == Brightness.dark,
    );
    if (_syncBrightness) {
      final synced = _syncedStyle(
        style,
        toDark: _editingBrightness != Brightness.dark,
        tokens: draft.tokens,
      );
      tokens = tokens.replaceComponentStyle(
        kind,
        synced,
        dark: _editingBrightness != Brightness.dark,
      );
    }
    _commit(
      ThemeDraft(
        tokens: tokens,
        backgroundBytes: draft.backgroundBytes,
        componentImageBytes: draft.componentImageBytes,
      ),
      coalesceKey: coalesceKey,
    );
  }

  void resetKind(ThemeComponentKind kind) {
    updateStyle(
      kind,
      const ThemeComponentStyle(),
      coalesceKey: 'reset:${kind.name}',
    );
  }

  void setComponentImage(
    ThemeComponentKind kind,
    Uint8List bytes,
    String resource,
  ) {
    final images = Map<ThemeComponentKind, String>.of(
      draft.tokens.componentImages,
    )..[kind] = resource;
    final bytesMap = Map<ThemeComponentKind, Uint8List>.of(
      draft.componentImageBytes,
    )..[kind] = bytes;
    _commit(
      ThemeDraft(
        tokens: draft.tokens.copyWith(componentImages: images),
        backgroundBytes: draft.backgroundBytes,
        componentImageBytes: bytesMap,
      ),
      coalesceKey: 'component.${kind.name}.image',
    );
  }

  void clearComponentImage(ThemeComponentKind kind) {
    final images = Map<ThemeComponentKind, String>.of(
      draft.tokens.componentImages,
    )..remove(kind);
    final bytesMap = Map<ThemeComponentKind, Uint8List>.of(
      draft.componentImageBytes,
    )..remove(kind);
    _commit(
      ThemeDraft(
        tokens: draft.tokens.copyWith(componentImages: images),
        backgroundBytes: draft.backgroundBytes,
        componentImageBytes: bytesMap,
      ),
      coalesceKey: 'component.${kind.name}.image',
    );
  }

  void undo() {
    if (!canUndo) return;
    _index--;
    _lastCoalesceKey = null;
    notifyListeners();
  }

  void redo() {
    if (!canRedo) return;
    _index++;
    _lastCoalesceKey = null;
    notifyListeners();
  }

  void _commit(ThemeDraft next, {String? coalesceKey}) {
    if (coalesceKey != null &&
        coalesceKey == _lastCoalesceKey &&
        _index == _history.length - 1) {
      _history[_index] = next;
    } else {
      _history.removeRange(_index + 1, _history.length);
      _history.add(next);
      _index++;
    }
    _lastCoalesceKey = coalesceKey;
    notifyListeners();
  }

  ThemeComponentStyle _syncedStyle(
    ThemeComponentStyle style, {
    required bool toDark,
    required ThemeTokens tokens,
  }) {
    int? map(int? color, _ColorRole role) => color == null
        ? null
        : _mapColor(color, role: role, toDark: toDark, tokens: tokens);
    return ThemeComponentStyle(
      background: map(style.background, _ColorRole.background),
      foreground: map(style.foreground, _ColorRole.foreground),
      border: map(style.border, _ColorRole.border),
      borderWidth: style.borderWidth,
      radius: style.radius,
      opacity: style.opacity,
      blur: style.blur,
      height: style.height,
      paddingX: style.paddingX,
      paddingY: style.paddingY,
      fontSize: style.fontSize,
      fontWeight: style.fontWeight,
      iconSize: style.iconSize,
    );
  }
}

final class _TargetHandle {
  const _TargetHandle(this.kind, this.context);

  final ThemeComponentKind kind;
  final BuildContext context;
}

enum _ColorRole { background, foreground, border }

final _paletteRoles = <String, int? Function(ThemePalette)>{
  'primary': (p) => p.primary,
  'onPrimary': (p) => p.onPrimary,
  'primaryContainer': (p) => p.primaryContainer,
  'onPrimaryContainer': (p) => p.onPrimaryContainer,
  'secondary': (p) => p.secondary,
  'onSecondary': (p) => p.onSecondary,
  'secondaryContainer': (p) => p.secondaryContainer,
  'onSecondaryContainer': (p) => p.onSecondaryContainer,
  'tertiary': (p) => p.tertiary,
  'onTertiary': (p) => p.onTertiary,
  'tertiaryContainer': (p) => p.tertiaryContainer,
  'onTertiaryContainer': (p) => p.onTertiaryContainer,
  'error': (p) => p.error,
  'onError': (p) => p.onError,
  'errorContainer': (p) => p.errorContainer,
  'onErrorContainer': (p) => p.onErrorContainer,
  'surface': (p) => p.surface,
  'onSurface': (p) => p.onSurface,
  'onSurfaceVariant': (p) => p.onSurfaceVariant,
  'surfaceDim': (p) => p.surfaceDim,
  'surfaceBright': (p) => p.surfaceBright,
  'surfaceContainerLowest': (p) => p.surfaceContainerLowest,
  'surfaceContainerLow': (p) => p.surfaceContainerLow,
  'surfaceContainer': (p) => p.surfaceContainer,
  'surfaceContainerHigh': (p) => p.surfaceContainerHigh,
  'surfaceContainerHighest': (p) => p.surfaceContainerHighest,
  'outline': (p) => p.outline,
  'outlineVariant': (p) => p.outlineVariant,
  'inverseSurface': (p) => p.inverseSurface,
  'onInverseSurface': (p) => p.onInverseSurface,
  'inversePrimary': (p) => p.inversePrimary,
};

int _mapColor(
  int color, {
  required _ColorRole role,
  required bool toDark,
  required ThemeTokens tokens,
}) {
  final source = toDark ? tokens.light : tokens.dark;
  final target = toDark ? tokens.dark : tokens.light;
  if (source != null && target != null) {
    String? bestRole;
    var bestDistance = 1 << 30;
    for (final entry in _paletteRoles.entries) {
      final candidate = entry.value(source);
      if (candidate == null) continue;
      final distance = _rgbDistance(candidate, color);
      if (distance < bestDistance) {
        bestDistance = distance;
        bestRole = entry.key;
      }
    }
    if (bestRole != null && bestDistance <= 96) {
      final mapped = _paletteRoles[bestRole]!(target);
      if (mapped != null) return mapped;
    }
  }
  return _hslMap(color, role: role, toDark: toDark);
}

int _rgbDistance(int a, int b) {
  final ar = (a >> 16) & 0xFF;
  final ag = (a >> 8) & 0xFF;
  final ab = a & 0xFF;
  final br = (b >> 16) & 0xFF;
  final bg = (b >> 8) & 0xFF;
  final bb = b & 0xFF;
  final dr = ar - br;
  final dg = ag - bg;
  final db = ab - bb;
  return dr * dr + dg * dg + db * db;
}

int _hslMap(int color, {required _ColorRole role, required bool toDark}) {
  final hsl = HSLColor.fromColor(Color(color));
  double lightness;
  switch (role) {
    case _ColorRole.foreground:
      lightness = toDark
          ? (0.82 + (1 - hsl.lightness) * 0.12)
          : (0.10 + (1 - hsl.lightness) * 0.18);
    case _ColorRole.background:
    case _ColorRole.border:
      lightness = toDark
          ? (0.10 + (1 - hsl.lightness) * 0.20)
          : (0.90 + hsl.lightness * 0.08);
  }
  return hsl.withLightness(lightness.clamp(0.05, 0.98)).toColor().toARGB32();
}
