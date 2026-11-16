import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/theme/theme_tokens.dart';

const sample = '''
{
  "schema": 1,
  "id": "ink-wash",
  "name": "水墨",
  "version": 1,
  "light": {"seed": "#123E35", "surface": "#F4F6F2", "onSurface": "#17231F"},
  "dark": {"seed": "#9BD4BD", "surface": "#111915"},
  "shape": {"buttonRadius": 10, "cardRadius": 18, "dialogRadius": 22, "sheetRadius": 26},
  "textScale": 1.05
}
''';

void main() {
  test('完整主题包解析出颜色、圆角与字号', () {
    final tokens = parseThemeTokens(sample);
    expect(tokens.id, 'ink-wash');
    expect(tokens.light!.seed, 0xFF123E35);
    expect(tokens.light!.surface, 0xFFF4F6F2);
    expect(tokens.dark!.onSurface, isNull);
    expect(tokens.shape.cardRadius, 18);
    expect(tokens.textScale, 1.05);
  });

  test('非法颜色、3 位 hex、未知字段、越界圆角整份拒绝', () {
    expect(
      () => parseThemeTokens(sample.replaceFirst('#123E35', '#123')),
      throwsA(isA<ThemeTokensError>()),
    );
    expect(
      () => parseThemeTokens(
        sample.replaceFirst('"schema": 1', '"schema": 1, "foo": 1'),
      ),
      throwsA(isA<ThemeTokensError>()),
    );
    expect(
      () => parseThemeTokens(
        sample.replaceFirst('"cardRadius": 18', '"cardRadius": 100'),
      ),
      throwsA(isA<ThemeTokensError>()),
    );
    expect(
      () => parseThemeTokens(
        '{"schema":1,"id":"up","name":"x","version":1}',
      ),
      throwsA(isA<ThemeTokensError>()),
    );
  });

  test('至少提供一套明暗调色板', () {
    expect(
      () => parseThemeTokens(
        '{"schema":1,"id":"bad","name":"x","version":1}',
      ),
      throwsA(isA<ThemeTokensError>()),
    );
  });

  test('序列化后可以原样解析回来', () {
    final tokens = parseThemeTokens(sample);
    final again = parseThemeTokens(jsonEncode(themeTokensToJson(tokens)));
    expect(again.id, tokens.id);
    expect(again.light!.seed, tokens.light!.seed);
    expect(again.shape.sheetRadius, tokens.shape.sheetRadius);
  });
}
