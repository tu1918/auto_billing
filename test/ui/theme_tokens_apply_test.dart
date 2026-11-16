import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';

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
  test('不传 token 时保持现有配色', () {
    expect(buildLedgerTheme().colorScheme.primary, const Color(0xFF123E35));
    expect(
      buildLedgerTheme(Brightness.dark).colorScheme.surface,
      const Color(0xFF111915),
    );
  });

  test('token 覆盖 surface/onSurface 与卡片圆角', () {
    final tokens = parseThemeTokens(sample);
    final theme = buildLedgerTheme(Brightness.light, tokens);
    expect(theme.colorScheme.surface, const Color(0xFFF4F6F2));
    expect(theme.colorScheme.onSurface, const Color(0xFF17231F));
    final shape = theme.cardTheme.shape! as RoundedRectangleBorder;
    expect(shape.borderRadius, BorderRadius.circular(18));
  });

  test('只提供亮色包时，暗色模式回退内置暗色调色板', () {
    final theme = buildLedgerTheme(Brightness.dark, parseThemeTokens(sample));
    expect(theme.brightness, Brightness.dark);
    expect(theme.colorScheme.surface, const Color(0xFF111915));
  });

  test('textScale 缩放整套文字', () {
    final plain = buildLedgerTheme();
    final scaled = buildLedgerTheme(Brightness.light, parseThemeTokens(sample));
    expect(
      scaled.textTheme.titleLarge!.fontSize,
      closeTo(plain.textTheme.titleLarge!.fontSize! * 1.05, 0.001),
    );
    final localized = ThemeData.localize(scaled, scaled.typography.englishLike);
    expect(localized.textTheme.bodyMedium!.fontSize, closeTo(14 * 1.05, 0.001));
  });
}
