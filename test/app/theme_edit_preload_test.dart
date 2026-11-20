import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/app/app.dart';
import 'package:flowledger/domain/theme/theme_tokens.dart';

void main() {
  test('进入编辑只清掉缺文件的页面背景，种子与样式覆盖保留', () {
    final tokens = parseThemeTokens('''
{
  "schema": 4, "id": "t", "name": "测", "version": 1,
  "light": {"seed": "#123E35"},
  "pages": {
    "reports": {"light": {"seed": "#3557A8"}, "componentStyles": {"light": {"card": {"radius": 9}}}},
    "settings": {"background": {"image": "settings.png"}, "light": {"seed": "#112233"}}
  }
}
''');
    final pruned = withoutMissingPageBackgrounds(
      tokens,
      const <ThemePageKind>{ThemePageKind.settings},
    );
    // 设置页有字节：背景与种子都在
    expect(pruned.pages[ThemePageKind.settings]!.background?.image,
        'settings.png');
    // 报表页没有背景图：种子与样式覆盖原样保留
    final reports = pruned.pages[ThemePageKind.reports]!;
    expect(reports.lightSeed, 0xFF3557A8);
    expect(reports.lightComponentStyles[ThemeComponentKind.card]!.radius, 9);

    final missing = withoutMissingPageBackgrounds(
      tokens,
      const <ThemePageKind>{},
    );
    // 声明了背景但文件丢失：只清背景，种子保留
    expect(missing.pages[ThemePageKind.settings]!.background, isNull);
    expect(missing.pages[ThemePageKind.settings]!.lightSeed, 0xFF112233);
    expect(missing.pages[ThemePageKind.reports]!.lightSeed, 0xFF3557A8);
  });
}
