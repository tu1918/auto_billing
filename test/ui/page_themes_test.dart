import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/theme/page_themes.dart';

void main() {
  test('页面种子改变主色，未覆盖页面与全局一致且实例内记忆化', () {
    final tokens = parseThemeTokens('''
{
  "schema": 4, "id": "paged", "name": "分页", "version": 1,
  "light": {"seed": "#123E35"},
  "pages": {"reports": {"light": {"seed": "#3557A8"}}}
}
''');
    final themes = LedgerPageThemes(tokens: tokens);
    final reports = themes.themeFor(ThemePageKind.reports, Brightness.light);
    final txns = themes.themeFor(ThemePageKind.transactions, Brightness.light);
    expect(
      reports.colorScheme.primary.toARGB32(),
      isNot(txns.colorScheme.primary.toARGB32()),
    );
    expect(
      themes.themeFor(ThemePageKind.reports, Brightness.light),
      same(reports),
    );
  });

  test('全局调色板带显式角色时，页面种子仍改变该页主色', () {
    final tokens = parseThemeTokens('''
{
  "schema": 4, "id": "paged-explicit", "name": "分页显式", "version": 1,
  "light": {"seed": "#123E35", "primary": "#123E35"},
  "pages": {"reports": {"light": {"seed": "#3557A8"}}}
}
''');
    final themes = LedgerPageThemes(tokens: tokens);
    final reports = themes.themeFor(ThemePageKind.reports, Brightness.light);
    final txns = themes.themeFor(ThemePageKind.transactions, Brightness.light);

    expect(reports.colorScheme.primary, isNot(txns.colorScheme.primary));
  });

  test('页面声明背景图时 themeFor 用页面背景参数，未声明用全局', () {
    final tokens = parseThemeTokens('''
{
  "schema": 4, "id": "pagedbg", "name": "分页背景", "version": 1,
  "light": {"seed": "#123E35"},
  "background": {"image": "background.png"},
  "pages": {"reports": {"background": {"image": "reports.png"}}}
}
''');
    final themes = LedgerPageThemes(
      tokens: tokens,
      backgroundImagePath: '/tmp/global.png',
      pageBackgroundPaths: {ThemePageKind.reports: '/tmp/reports.png'},
    );
    final reports = themes.themeFor(ThemePageKind.reports, Brightness.light);
    final settings = themes.themeFor(ThemePageKind.settings, Brightness.light);
    expect(
      (reports.extension<LedgerMotif>() as LedgerMotif).imagePath,
      '/tmp/reports.png',
    );
    expect(
      (settings.extension<LedgerMotif>() as LedgerMotif).imagePath,
      '/tmp/global.png',
    ); // 未声明页面背景：沿用全局背景参数
  });

  test('无 token 时忽略页面，直接全局构建', () {
    final themes = LedgerPageThemes();
    final theme = themes.themeFor(ThemePageKind.reports, Brightness.dark);
    expect(theme.brightness, Brightness.dark);
  });
}
