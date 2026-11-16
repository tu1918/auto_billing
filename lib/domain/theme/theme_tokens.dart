import 'dart:convert';

/// 主题包格式错误。坏文件整份拒绝，不带着半套配色上线。
final class ThemeTokensError implements Exception {
  const ThemeTokensError(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 外部主题包的声明式 token。颜色存 ARGB int，纯 Dart，不依赖 Flutter。
final class ThemeTokens {
  const ThemeTokens({
    required this.id,
    required this.name,
    required this.version,
    this.author,
    this.license,
    this.light,
    this.dark,
    this.shape = const ThemeShape(),
    this.textScale = 1.0,
  });

  static const schema = 1;
  static const maxBytes = 32 * 1024;
  static const maxVersion = 100000;

  final String id;
  final String name;
  final int version;
  final String? author;
  final String? license;
  final ThemePalette? light;
  final ThemePalette? dark;
  final ThemeShape shape;
  final double textScale;
}

final class ThemePalette {
  const ThemePalette({
    required this.seed,
    this.surface,
    this.onSurface,
    this.tertiary,
    this.error,
  });

  final int seed;
  final int? surface;
  final int? onSurface;
  final int? tertiary;
  final int? error;
}

final class ThemeShape {
  const ThemeShape({
    this.buttonRadius = 12,
    this.cardRadius = 20,
    this.dialogRadius = 24,
    this.sheetRadius = 28,
  });

  final double buttonRadius;
  final double cardRadius;
  final double dialogRadius;
  final double sheetRadius;
}

const _tokenFields = {
  'schema',
  'id',
  'name',
  'version',
  'author',
  'license',
  'light',
  'dark',
  'shape',
  'textScale',
};
const _paletteFields = {'seed', 'surface', 'onSurface', 'tertiary', 'error'};
const _shapeFields = {
  'buttonRadius',
  'cardRadius',
  'dialogRadius',
  'sheetRadius',
};

final _idPattern = RegExp(r'^[a-z0-9][a-z0-9._-]{0,63}$');
final _colorPattern = RegExp(r'^#[0-9a-fA-F]{6}$');

ThemeTokens parseThemeTokens(String source) {
  if (utf8.encode(source).length > ThemeTokens.maxBytes) {
    throw const ThemeTokensError('主题文件超过 32KB');
  }
  final Object? decoded;
  try {
    decoded = jsonDecode(source);
  } on FormatException catch (error) {
    throw ThemeTokensError('JSON 解析失败：${error.message}');
  }
  final map = _expectMap(decoded, '根节点');
  _rejectUnknown(map, _tokenFields, '根节点');

  if (map['schema'] != ThemeTokens.schema) {
    throw const ThemeTokensError('不支持的 schema');
  }

  final id = _expectString(map, 'id', '根节点');
  if (!_idPattern.hasMatch(id)) {
    throw const ThemeTokensError('id 只能包含小写字母、数字、点、下划线和连字符');
  }

  final name = _expectString(map, 'name', '根节点').trim();
  if (name.isEmpty || name.length > 32) {
    throw const ThemeTokensError('name 长度必须是 1~32');
  }

  final version = map['version'];
  if (version is! int || version < 1 || version > ThemeTokens.maxVersion) {
    throw const ThemeTokensError('version 必须是 1~100000 的整数');
  }

  final light = _parsePalette(map['light'], 'light');
  final dark = _parsePalette(map['dark'], 'dark');
  if (light == null && dark == null) {
    throw const ThemeTokensError('light 与 dark 至少提供一套');
  }

  return ThemeTokens(
    id: id,
    name: name,
    version: version,
    author: _optionalText(map, 'author'),
    license: _optionalText(map, 'license'),
    light: light,
    dark: dark,
    shape: _parseShape(map['shape']),
    textScale: _parseTextScale(map['textScale']),
  );
}

Map<String, Object?> themeTokensToJson(ThemeTokens tokens) => {
  'schema': ThemeTokens.schema,
  'id': tokens.id,
  'name': tokens.name,
  'version': tokens.version,
  if (tokens.author != null) 'author': tokens.author,
  if (tokens.license != null) 'license': tokens.license,
  if (tokens.light != null) 'light': _paletteToJson(tokens.light!),
  if (tokens.dark != null) 'dark': _paletteToJson(tokens.dark!),
  'shape': {
    'buttonRadius': tokens.shape.buttonRadius,
    'cardRadius': tokens.shape.cardRadius,
    'dialogRadius': tokens.shape.dialogRadius,
    'sheetRadius': tokens.shape.sheetRadius,
  },
  'textScale': tokens.textScale,
};

Map<String, Object?> _paletteToJson(ThemePalette palette) => {
  'seed': _colorToJson(palette.seed),
  if (palette.surface != null) 'surface': _colorToJson(palette.surface!),
  if (palette.onSurface != null) 'onSurface': _colorToJson(palette.onSurface!),
  if (palette.tertiary != null) 'tertiary': _colorToJson(palette.tertiary!),
  if (palette.error != null) 'error': _colorToJson(palette.error!),
};

String _colorToJson(int color) {
  final rgb = (color & 0xFFFFFF).toRadixString(16).padLeft(6, '0');
  return '#${rgb.toUpperCase()}';
}

ThemePalette? _parsePalette(Object? value, String where) {
  if (value == null) return null;
  final map = _expectMap(value, where);
  _rejectUnknown(map, _paletteFields, where);
  final seed = map['seed'];
  if (seed == null) {
    throw ThemeTokensError('$where.seed 不能为空');
  }
  return ThemePalette(
    seed: _parseColor(seed, '$where.seed'),
    surface: _optionalColor(map, 'surface', where),
    onSurface: _optionalColor(map, 'onSurface', where),
    tertiary: _optionalColor(map, 'tertiary', where),
    error: _optionalColor(map, 'error', where),
  );
}

ThemeShape _parseShape(Object? value) {
  if (value == null) return const ThemeShape();
  final map = _expectMap(value, 'shape');
  _rejectUnknown(map, _shapeFields, 'shape');
  double radius(String key, double fallback) {
    final value = map[key];
    if (value == null) return fallback;
    if (value is! num) {
      throw ThemeTokensError('shape.$key 必须是数字');
    }
    final radius = value.toDouble();
    if (radius < 0 || radius > 48) {
      throw ThemeTokensError('shape.$key 必须在 0~48 之间');
    }
    return radius;
  }

  return ThemeShape(
    buttonRadius: radius('buttonRadius', 12),
    cardRadius: radius('cardRadius', 20),
    dialogRadius: radius('dialogRadius', 24),
    sheetRadius: radius('sheetRadius', 28),
  );
}

double _parseTextScale(Object? value) {
  if (value == null) return 1;
  if (value is! num) {
    throw const ThemeTokensError('textScale 必须是数字');
  }
  final scale = value.toDouble();
  if (scale < 0.85 || scale > 1.3) {
    throw const ThemeTokensError('textScale 必须在 0.85~1.3 之间');
  }
  return scale;
}

String? _optionalText(Map<String, Object?> map, String key) {
  final value = map[key];
  if (value == null) return null;
  if (value is! String) {
    throw ThemeTokensError('$key 必须是字符串');
  }
  final trimmed = value.trim();
  if (trimmed.isEmpty) return null;
  if (trimmed.length > 64) {
    throw ThemeTokensError('$key 最长 64 个字符');
  }
  return trimmed;
}

int? _optionalColor(Map<String, Object?> map, String key, String where) {
  final value = map[key];
  if (value == null) return null;
  return _parseColor(value, '$where.$key');
}

int _parseColor(Object? value, String where) {
  if (value is! String || !_colorPattern.hasMatch(value)) {
    throw ThemeTokensError('$where 必须是 #RRGGBB');
  }
  return 0xFF000000 | int.parse(value.substring(1), radix: 16);
}

String _expectString(Map<String, Object?> map, String key, String where) {
  final value = map[key];
  if (value is! String) {
    throw ThemeTokensError('$where.$key 必须是字符串');
  }
  return value;
}

Map<String, Object?> _expectMap(Object? value, String where) {
  if (value is Map<String, dynamic>) return value;
  throw ThemeTokensError('$where 必须是对象');
}

void _rejectUnknown(
  Map<String, Object?> map,
  Set<String> allowed,
  String where,
) {
  for (final key in map.keys) {
    if (!allowed.contains(key)) {
      throw ThemeTokensError('$where 含未知字段 $key');
    }
  }
}
