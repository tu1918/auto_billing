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

const roles = '''
{
  "schema": 1,
  "id": "roles",
  "name": "角色",
  "version": 1,
  "light": {"seed": "#123E35"},
  "typography": {"titleSize": 17, "bodySize": 17, "captionSize": 13},
  "components": {
    "appBarCenterTitle": true,
    "buttonMinHeight": 50,
    "buttonPaddingX": 20,
    "buttonPaddingY": 14,
    "pageTransitions": "cupertino",
    "controlStyle": "cupertino"
  },
  "effects": {
    "navigationSurfaceOpacity": 0.94,
    "navigationBlurSigma": 10
  }
}
''';

void main() {
  budgetBarTokenTests();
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
      () => parseThemeTokens('{"schema":1,"id":"up","name":"x","version":1}'),
      throwsA(isA<ThemeTokensError>()),
    );
  });

  test('至少提供一套明暗调色板', () {
    expect(
      () => parseThemeTokens('{"schema":1,"id":"bad","name":"x","version":1}'),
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

  test('调色板可以覆盖常用 ColorScheme 角色', () {
    const roles = '''
{
  "schema": 1,
  "id": "roles",
  "name": "角色",
  "version": 1,
  "light": {
    "seed": "#123E35",
    "surface": "#F4F6F2",
    "onSurface": "#17231F",
    "onSurfaceVariant": "#58665F",
    "outline": "#7A8981",
    "surfaceContainerHighest": "#D7E1D9",
    "primary": "#123E35",
    "onPrimary": "#FFFFFF"
  }
}
''';
    final tokens = parseThemeTokens(roles);
    expect(tokens.light!.onSurfaceVariant, 0xFF58665F);
    expect(tokens.light!.outline, 0xFF7A8981);
    expect(tokens.light!.surfaceContainerHighest, 0xFFD7E1D9);
    expect(tokens.light!.onPrimary, 0xFFFFFFFF);
    final again = parseThemeTokens(jsonEncode(themeTokensToJson(tokens)));
    expect(again.light!.outline, 0xFF7A8981);
    expect(again.light!.onPrimary, 0xFFFFFFFF);
  });

  test('调色板里的未知字段整份拒绝', () {
    expect(
      () => parseThemeTokens(
        '{"schema":1,"id":"x","name":"x","version":1,'
        '"light":{"seed":"#123E35","foo":"#FFFFFF"}}',
      ),
      throwsA(isA<ThemeTokensError>()),
    );
  });

  test('扩展形状、字体与效果 token 可以解析并往返', () {
    const extended = '''
{
  "schema": 1,
  "id": "ext",
  "name": "扩展",
  "version": 1,
  "light": {"seed": "#123E35"},
  "shape": {
    "buttonRadius": 10,
    "cardRadius": 18,
    "dialogRadius": 22,
    "sheetRadius": 26,
    "inputRadius": 11,
    "tileRadius": 15,
    "chipRadius": 9,
    "navigationRadius": 30,
    "snackbarRadius": 13,
    "fabRadius": 26,
    "panelRadius": 23,
    "smallRadius": 5,
    "scale": 1.2
  },
  "typography": {
    "fontFamily": "Noto Sans SC",
    "fontFamilyFallback": ["sans-serif", "system-ui"],
    "displayWeight": 700,
    "headlineWeight": 700,
    "titleWeight": 600,
    "bodyWeight": 400,
    "labelWeight": 500
  },
  "effects": {
    "surfaceOpacity": 0.82,
    "blurSigma": 18,
    "shadowOpacity": 0.2,
    "shadowBlur": 24,
    "shadowOffsetY": 8
  }
}
''';
    final tokens = parseThemeTokens(extended);
    expect(tokens.shape.inputRadius, 11);
    expect(tokens.shape.scale, 1.2);
    expect(tokens.typography!.fontFamily, 'Noto Sans SC');
    expect(tokens.typography!.fontFamilyFallback, ['sans-serif', 'system-ui']);
    expect(tokens.typography!.titleWeight, 600);
    expect(tokens.effects!.surfaceOpacity, 0.82);
    expect(tokens.effects!.blurSigma, 18);

    final again = parseThemeTokens(jsonEncode(themeTokensToJson(tokens)));
    expect(again.shape.tileRadius, 15);
    expect(again.typography!.labelWeight, 500);
    expect(again.effects!.shadowOffsetY, 8);
  });

  test('字体、效果与形状越界整份拒绝', () {
    const extended = '''
{
  "schema": 1,
  "id": "ext",
  "name": "扩展",
  "version": 1,
  "light": {"seed": "#123E35"},
  "shape": {"scale": 1.2},
  "typography": {"titleWeight": 600},
  "effects": {"blurSigma": 18}
}
''';
    expect(
      () => parseThemeTokens(
        extended.replaceFirst('"blurSigma": 18', '"blurSigma": 100'),
      ),
      throwsA(isA<ThemeTokensError>()),
    );
    expect(
      () => parseThemeTokens(
        extended.replaceFirst('"titleWeight": 600', '"titleWeight": 450'),
      ),
      throwsA(isA<ThemeTokensError>()),
    );
    expect(
      () =>
          parseThemeTokens(extended.replaceFirst('"scale": 1.2', '"scale": 3')),
      throwsA(isA<ThemeTokensError>()),
    );
    expect(
      () => parseThemeTokens(
        extended.replaceFirst(
          '"typography": {"titleWeight": 600}',
          '"typography": {"unknown": 1}',
        ),
      ),
      throwsA(isA<ThemeTokensError>()),
    );
  });

  test('品牌色可以覆盖并往返', () {
    const brand = '''
{
  "schema": 1,
  "id": "brand",
  "name": "品牌",
  "version": 1,
  "light": {"seed": "#123E35"},
  "brand": {"wechat": "#00AA00", "douyin": "#000000"}
}
''';
    final tokens = parseThemeTokens(brand);
    expect(tokens.brand!.wechat, 0xFF00AA00);
    expect(tokens.brand!.douyin, 0xFF000000);
    expect(tokens.brand!.alipay, isNull);

    final again = parseThemeTokens(jsonEncode(themeTokensToJson(tokens)));
    expect(again.brand!.wechat, 0xFF00AA00);
    expect(again.brand!.douyin, 0xFF000000);
  });

  test('品牌色未知字段整份拒绝', () {
    expect(
      () => parseThemeTokens(
        '{"schema":1,"id":"x","name":"x","version":1,'
        '"light":{"seed":"#123E35"},'
        '"brand":{"wechat":"#00AA00","unknown":"#000000"}}',
      ),
      throwsA(isA<ThemeTokensError>()),
    );
  });

  test('排版角色、组件形态与导航效果可以解析并序列化', () {
    final tokens = parseThemeTokens(roles);
    expect(tokens.typography!.titleSize, 17);
    expect(tokens.typography!.bodySize, 17);
    expect(tokens.typography!.captionSize, 13);
    expect(tokens.components!.appBarCenterTitle, isTrue);
    expect(tokens.components!.buttonMinHeight, 50);
    expect(tokens.components!.pageTransitions, ThemePageTransitions.cupertino);
    expect(tokens.components!.controlStyle, ThemeControlStyle.cupertino);
    expect(tokens.effects!.navigationSurfaceOpacity, 0.94);
    expect(tokens.effects!.navigationBlurSigma, 10);

    final again = parseThemeTokens(jsonEncode(themeTokensToJson(tokens)));
    expect(again.typography!.titleSize, 17);
    expect(again.typography!.bodySize, 17);
    expect(again.components!.appBarCenterTitle, isTrue);
    expect(again.components!.pageTransitions, ThemePageTransitions.cupertino);
    expect(again.components!.controlStyle, ThemeControlStyle.cupertino);
    expect(again.effects!.navigationSurfaceOpacity, 0.94);
  });

  test('托盘玻璃预设可以按主题 JSON 覆盖并往返', () {
    const glass = '''
{
  "schema": 6,
  "id": "glass",
  "name": "玻璃",
  "version": 1,
  "light": {"seed": "#123E35"},
  "trayGlass": {
    "regular": {"opacity": 0.9, "blur": 6, "saturation": 1.2},
    "liquid": {
      "clear": {"opacity": 0.12, "refraction": 0.3, "frost": 1},
      "standard": {"dispersion": 0.2, "highlight": 1.1},
      "rich": {"opacity": 0.5, "refraction": 0.9, "saturation": 2.4}
    }
  }
}
''';
    final tokens = parseThemeTokens(glass);
    expect(tokens.trayGlass!.regular!.opacity, 0.9);
    expect(tokens.trayGlass!.regular!.blur, 6);
    expect(tokens.trayGlass!.regular!.saturation, 1.2);
    expect(tokens.trayGlass!.clear.refraction, 0.3);
    expect(tokens.trayGlass!.clear.frost, 1);
    expect(tokens.trayGlass!.standard.dispersion, 0.2);
    expect(tokens.trayGlass!.standard.highlight, 1.1);
    expect(tokens.trayGlass!.rich.opacity, 0.5);

    final again = parseThemeTokens(jsonEncode(themeTokensToJson(tokens)));
    expect(again.trayGlass!.regular!.blur, 6);
    expect(again.trayGlass!.clear.frost, 1);
    expect(again.trayGlass!.standard.dispersion, 0.2);
    expect(again.trayGlass!.rich.saturation, 2.4);
  });

  test('液态玻璃强度在三档锚点之间插值', () {
    const glass = '''
    {
      "schema": 6,
      "id": "glass-strength",
      "name": "玻璃强度",
      "version": 1,
      "light": {"seed": "#123E35"},
      "trayGlass": {
        "liquid": {
          "clear": {"opacity": 0.12, "refraction": 0.3, "frost": 1},
          "standard": {"opacity": 0.24, "refraction": 0.5, "frost": 5},
          "rich": {"opacity": 0.48, "refraction": 0.9, "frost": 9}
        }
      }
    }
''';
    final tray = parseThemeTokens(glass).trayGlass!;
    expect(tray.liquidAtStrength(0).opacity, 0.12);
    expect(tray.liquidAtStrength(0.25).opacity, closeTo(0.18, 0.001));
    expect(tray.liquidAtStrength(0.5).opacity, 0.24);
    expect(tray.liquidAtStrength(0.75).opacity, closeTo(0.36, 0.001));
    expect(tray.liquidAtStrength(1).opacity, 0.48);
    expect(tray.liquidAtStrength(1.4).opacity, 0.48);
  });

  test('托盘玻璃未知字段与越界参数整份拒绝', () {
    const glass = '''
{
  "schema": 6,
  "id": "glass",
  "name": "玻璃",
  "version": 1,
  "light": {"seed": "#123E35"},
  "trayGlass": {
    "regular": {"opacity": 0.9},
    "liquid": {"clear": {"refraction": 0.4}}
  }
}
''';
    expect(
      () => parseThemeTokens(
        glass.replaceFirst('"opacity": 0.9', '"opacity": 0.1'),
      ),
      throwsA(isA<ThemeTokensError>()),
    );
    expect(
      () => parseThemeTokens(
        glass.replaceFirst('"refraction": 0.4', '"refraction": 2'),
      ),
      throwsA(isA<ThemeTokensError>()),
    );
    expect(
      () => parseThemeTokens(
        glass.replaceFirst(
          '"regular": {"opacity": 0.9}',
          '"regular": {"unknown": 1}',
        ),
      ),
      throwsA(isA<ThemeTokensError>()),
    );
  });

  test('越界字号、未知转场与越界导航模糊整份拒绝', () {
    expect(
      () => parseThemeTokens(
        roles.replaceFirst('"titleSize": 17', '"titleSize": 4'),
      ),
      throwsA(isA<ThemeTokensError>()),
    );
    expect(
      () => parseThemeTokens(
        roles.replaceFirst(
          '"appBarCenterTitle": true',
          '"appBarCenterTitle": "yes"',
        ),
      ),
      throwsA(isA<ThemeTokensError>()),
    );
    expect(
      () => parseThemeTokens(roles.replaceFirst('"cupertino"', '"fade"')),
      throwsA(isA<ThemeTokensError>()),
    );
    expect(
      () => parseThemeTokens(
        roles.replaceFirst(
          '"navigationBlurSigma": 10',
          '"navigationBlurSigma": 50',
        ),
      ),
      throwsA(isA<ThemeTokensError>()),
    );
  });

  test('主题包字体文件名必须留在包内且是 ttf/otf', () {
    const withFont = '''
{
  "schema": 1,
  "id": "fonted",
  "name": "字体",
  "version": 1,
  "light": {"seed": "#123E35"},
  "typography": {"fontFamily": "Sans", "fontFile": "Sans-Regular.otf"}
}
''';
    expect(parseThemeTokens(withFont).typography!.fontFile, 'Sans-Regular.otf');
    expect(
      () => parseThemeTokens(
        withFont.replaceFirst('Sans-Regular.otf', '../evil.ttf'),
      ),
      throwsA(isA<ThemeTokensError>()),
    );
    expect(
      () => parseThemeTokens(
        withFont.replaceFirst('Sans-Regular.otf', 'font.exe'),
      ),
      throwsA(isA<ThemeTokensError>()),
    );
  });

  test('旧包 shell 字段解析后丢弃，间距 token 照常往返', () {
    const shellTheme = '''
{
  "schema": 1,
  "id": "shell-test",
  "name": "骨架",
  "version": 1,
  "light": {"seed": "#123E35"},
  "spacing": {"pagePadding": 18, "sectionGap": 22, "cardPadding": 14, "itemGap": 10, "scale": 1.1},
  "components": {"shell": "compact", "controlStyle": "cupertino"}
}
''';
    final tokens = parseThemeTokens(shellTheme);
    expect(tokens.components!.controlStyle, ThemeControlStyle.cupertino);
    expect(tokens.spacing!.pagePadding, 18);
    expect(tokens.spacing!.scale, 1.1);
    final encoded = jsonEncode(themeTokensToJson(tokens));
    expect(encoded, isNot(contains('"shell"')));
    final again = parseThemeTokens(encoded);
    expect(again.spacing!.sectionGap, 22);
    expect(again.spacing!.scale, 1.1);
  });

  test('未知 shell 与越界间距整份拒绝', () {
    const shellTheme = '''
{
  "schema": 1,
  "id": "shell-test",
  "name": "骨架",
  "version": 1,
  "light": {"seed": "#123E35"},
  "spacing": {"pagePadding": 18, "scale": 1.1},
  "components": {"shell": "compact"}
}
''';
    expect(
      () => parseThemeTokens(shellTheme.replaceFirst('"compact"', '"drawer"')),
      throwsA(isA<ThemeTokensError>()),
    );
    expect(
      () => parseThemeTokens(
        shellTheme.replaceFirst('"pagePadding": 18', '"pagePadding": 80'),
      ),
      throwsA(isA<ThemeTokensError>()),
    );
    expect(
      () => parseThemeTokens(
        shellTheme.replaceFirst('"scale": 1.1', '"scale": 0.5'),
      ),
      throwsA(isA<ThemeTokensError>()),
    );
  });

  test('自定义背景底色与卡片最大宽度可以解析并往返', () {
    const custom = '''
{
  "schema": 1,
  "id": "custom-bg",
  "name": "自定义背景",
  "version": 1,
  "light": {"seed": "#123E35"},
  "spacing": {"pagePadding": 20, "cardMaxWidth": 360},
  "background": {"motif": "deep-whale", "opacity": 0.8, "color": "#112233", "accent": "#445566"}
}
''';
    final tokens = parseThemeTokens(custom);
    expect(tokens.spacing!.cardMaxWidth, 360);
    expect(tokens.background!.color, 0xFF112233);
    expect(tokens.background!.accent, 0xFF445566);

    final again = parseThemeTokens(jsonEncode(themeTokensToJson(tokens)));
    expect(again.spacing!.cardMaxWidth, 360);
    expect(again.background!.color, 0xFF112233);
    expect(again.background!.accent, 0xFF445566);

    expect(
      () => parseThemeTokens(
        custom.replaceFirst('"cardMaxWidth": 360', '"cardMaxWidth": 800'),
      ),
      throwsA(isA<ThemeTokensError>()),
    );
    expect(
      () => parseThemeTokens(custom.replaceFirst('#112233', '#123')),
      throwsA(isA<ThemeTokensError>()),
    );
  });

  test('背景 motif 可以解析、往返，未知 motif 与越界透明度整份拒绝', () {
    const themed = '''
{
  "schema": 1,
  "id": "deep",
  "name": "深海",
  "version": 1,
  "light": {"seed": "#4D6BFE"},
  "background": {"motif": "deep-whale", "opacity": 0.9}
}
''';
    final tokens = parseThemeTokens(themed);
    expect(tokens.background!.motif, ThemeMotif.deepWhale);
    expect(tokens.background!.opacity, 0.9);

    final again = parseThemeTokens(jsonEncode(themeTokensToJson(tokens)));
    expect(again.background!.motif, ThemeMotif.deepWhale);
    expect(again.background!.opacity, 0.9);

    expect(
      () => parseThemeTokens(themed.replaceFirst('deep-whale', 'aquarium')),
      throwsA(isA<ThemeTokensError>()),
    );
    expect(
      () => parseThemeTokens(themed.replaceFirst('0.9', '1.5')),
      throwsA(isA<ThemeTokensError>()),
    );
    expect(
      () => parseThemeTokens(
        themed.replaceFirst('"opacity": 0.9', '"opacity": 0.9, "image": "x"'),
      ),
      throwsA(isA<ThemeTokensError>()),
    );
  });

  test('背景渐变强度可以解析、往返，越界值整份拒绝', () {
    const gradient = '''
{
  "schema": 2,
  "id": "gradient",
  "name": "渐变",
  "version": 1,
  "light": {"seed": "#123E35"},
  "background": {"opacity": 0.8, "color": "#112233", "accent": "#445566", "gradientStrength": 0.4}
}
''';
    final tokens = parseThemeTokens(gradient);
    expect(tokens.background!.gradientStrength, 0.4);

    final again = parseThemeTokens(jsonEncode(themeTokensToJson(tokens)));
    expect(again.background!.gradientStrength, 0.4);
    expect(again.background!.opacity, 0.8);

    expect(
      () => parseThemeTokens(
        gradient.replaceFirst(
          '"gradientStrength": 0.4',
          '"gradientStrength": 1.4',
        ),
      ),
      throwsA(isA<ThemeTokensError>()),
    );
    expect(
      parseThemeTokens('''{
        "schema": 2, "id": "plain", "name": "平", "version": 1,
        "light": {"seed": "#123E35"},
        "background": {"color": "#112233"}
      }''').background!.gradientStrength,
      1,
    );
  });

  test('背景支持毛玻璃模糊并随主题包往返', () {
    const source = '''
{
  "schema": 5,
  "id": "frosted-background",
  "name": "磨砂背景",
  "version": 1,
  "light": {"seed": "#123E35"},
  "background": {"color": "#112233", "opacity": 0.65, "blur": 18}
}
''';
    final tokens = parseThemeTokens(source);

    expect(tokens.background!.opacity, 0.65);
    expect(tokens.background!.blur, 18);
    final again = parseThemeTokens(jsonEncode(themeTokensToJson(tokens)));
    expect(again.background!.opacity, 0.65);
    expect(again.background!.blur, 18);
    expect(
      () => parseThemeTokens(source.replaceFirst('"blur": 18', '"blur": 41')),
      throwsA(isA<ThemeTokensError>()),
    );
  });

  test('组件背景图文件名可以解析、往返，非法组件与文件名整份拒绝', () {
    const text = '''
{
  "schema": 2,
  "id": "component-images",
  "name": "组件图",
  "version": 1,
  "light": {"seed": "#123E35"},
  "componentImages": {"card": "card.png", "listTile": "listTile.webp"}
}
''';
    final tokens = parseThemeTokens(text);
    expect(tokens.componentImages[ThemeComponentKind.card], 'card.png');
    expect(
      tokens.componentImages[ThemeComponentKind.listTile],
      'listTile.webp',
    );

    final again = parseThemeTokens(jsonEncode(themeTokensToJson(tokens)));
    expect(again.componentImages[ThemeComponentKind.card], 'card.png');
    expect(again.componentImages[ThemeComponentKind.listTile], 'listTile.webp');

    expect(
      () => parseThemeTokens(
        text.replaceFirst('"card": "card.png"', '"money": "money.png"'),
      ),
      throwsA(isA<ThemeTokensError>()),
    );
    expect(
      () => parseThemeTokens(text.replaceFirst('"card.png"', '"button.png"')),
      throwsA(isA<ThemeTokensError>()),
    );
    expect(
      () => parseThemeTokens(text.replaceFirst('"card.png"', '"../card.png"')),
      throwsA(isA<ThemeTokensError>()),
    );
  });

  const stylesSample = '''
{
  "schema": 2,
  "id": "styled",
  "name": "逐组件",
  "version": 1,
  "light": {"seed": "#123E35"},
  "dark": {"seed": "#9BD4BD"},
  "componentStyles": {
    "light": {
      "card": {"background": "#112233", "radius": 30, "opacity": 0.7, "border": "#445566", "borderWidth": 1},
      "button": {"height": 56, "paddingX": 24, "fontSize": 15, "fontWeight": 600}
    },
    "dark": {
      "card": {"background": "#101820", "radius": 22},
      "money": {"foreground": "#F2F6F2", "fontSize": 40, "fontWeight": 800}
    }
  },
  "background": {
    "image": "background.png",
    "imageFit": "contain",
    "imageOpacity": 0.9,
    "scrim": "#101820",
    "scrimOpacity": 0.35
  }
}
''';

  test('schema 2 解析亮/暗两套组件样式与背景图字段', () {
    final tokens = parseThemeTokens(stylesSample);
    expect(tokens.lightComponentStyles[ThemeComponentKind.card]!.radius, 30);
    expect(tokens.lightComponentStyles[ThemeComponentKind.card]!.opacity, 0.7);
    expect(tokens.lightComponentStyles[ThemeComponentKind.button]!.height, 56);
    expect(tokens.darkComponentStyles[ThemeComponentKind.card]!.radius, 22);
    expect(
      tokens.darkComponentStyles[ThemeComponentKind.money]!.fontWeight,
      800,
    );
    expect(tokens.lightComponentStyles[ThemeComponentKind.money], isNull);
    expect(tokens.background!.image, 'background.png');
    expect(tokens.background!.imageFit, ThemeImageFit.contain);
    expect(tokens.background!.imageOpacity, 0.9);
    expect(tokens.background!.scrim, 0xFF101820);
    expect(tokens.background!.scrimOpacity, 0.35);
  });

  test('组件样式序列化后再解析保持一致', () {
    final again = parseThemeTokens(
      jsonEncode(themeTokensToJson(parseThemeTokens(stylesSample))),
    );
    expect(again.lightComponentStyles[ThemeComponentKind.card]!.radius, 30);
    expect(again.darkComponentStyles[ThemeComponentKind.money]!.fontSize, 40);
    expect(again.background!.imageFit, ThemeImageFit.contain);
  });

  test('schema 1 主题包继续可用且新字段为空', () {
    final tokens = parseThemeTokens('''{
      "schema": 1, "id": "old", "name": "旧包", "version": 1,
      "light": {"seed": "#123E35"}
    }''');
    expect(tokens.lightComponentStyles, isEmpty);
    expect(tokens.darkComponentStyles, isEmpty);
    expect(tokens.background?.image, isNull);
  });

  test('未知组件、组件不允许的字段、越界值整份拒绝', () {
    final base = jsonDecode(stylesSample) as Map<String, Object?>;
    final styles = base['componentStyles']! as Map<String, Object?>;

    Map<String, Object?> withLight(Map<String, Object?> style) => {
      ...base,
      'componentStyles': {...styles, 'light': style},
    };

    expect(
      () => parseThemeTokens(
        jsonEncode(
          withLight({
            'unknown': {'radius': 10},
          }),
        ),
      ),
      throwsA(isA<ThemeTokensError>()),
    );
    expect(
      () => parseThemeTokens(
        jsonEncode(
          withLight({
            'appBar': {'paddingX': 10},
          }),
        ),
      ),
      throwsA(isA<ThemeTokensError>()),
    );
    expect(
      () => parseThemeTokens(
        jsonEncode(
          withLight({
            'card': {'radius': 99},
          }),
        ),
      ),
      throwsA(isA<ThemeTokensError>()),
    );
    expect(
      () => parseThemeTokens(
        jsonEncode(
          withLight({
            'money': {'fontWeight': 650},
          }),
        ),
      ),
      throwsA(isA<ThemeTokensError>()),
    );
  });

  test('背景图缺省字段与非法图片配置', () {
    final tokens = parseThemeTokens('''{
      "schema": 2, "id": "img", "name": "图", "version": 1,
      "light": {"seed": "#123E35"},
      "background": {"image": "background.webp"}
    }''');
    expect(tokens.background!.imageFit, ThemeImageFit.cover);
    expect(tokens.background!.imageOpacity, 1);
    expect(tokens.background!.scrimOpacity, 0.45);

    expect(
      () => parseThemeTokens('''{
        "schema": 2, "id": "bad", "name": "坏图", "version": 1,
        "light": {"seed": "#123E35"},
        "background": {"image": "../evil.png"}
      }'''),
      throwsA(isA<ThemeTokensError>()),
    );
    expect(
      () => parseThemeTokens('''{
        "schema": 2, "id": "bad2", "name": "坏图", "version": 1,
        "light": {"seed": "#123E35"},
        "background": {"imageFit": "cover"}
      }'''),
      throwsA(isA<ThemeTokensError>()),
    );
    expect(
      () => parseThemeTokens('''{
        "schema": 7, "id": "future", "name": "未来", "version": 1,
        "light": {"seed": "#123E35"}
      }'''),
      throwsA(isA<ThemeTokensError>()),
    );
  });

  test('schema 3 新组件可解析，schema 2 旧样式迁移到拆分后的类别', () {
    final v3 = parseThemeTokens('''{
      "schema": 3, "id": "split", "name": "拆分", "version": 1,
      "light": {"seed": "#123E35"},
      "componentStyles": {
        "light": {
          "assetsCard": {"background": "#111111", "blur": 6},
          "reportCard": {"radius": 18},
          "accountRow": {"foreground": "#EEEEEE"},
          "txnRow": {"radius": 12}
        }
      },
      "componentImages": {
        "reportCard": "reportCard.png",
        "txnRow": "txnRow.jpg"
      }
    }''');
    expect(v3.lightComponentStyles[ThemeComponentKind.assetsCard]?.blur, 6);
    expect(v3.lightComponentStyles[ThemeComponentKind.reportCard]?.radius, 18);
    expect(
      v3.lightComponentStyles[ThemeComponentKind.accountRow]?.foreground,
      0xFFEEEEEE,
    );
    expect(v3.componentImages[ThemeComponentKind.txnRow], 'txnRow.jpg');
    expect(themeTokensToJson(v3)['schema'], ThemeTokens.schema);

    final v2 = parseThemeTokens('''{
      "schema": 2, "id": "legacy", "name": "旧包", "version": 1,
      "light": {"seed": "#123E35"},
      "componentStyles": {
        "light": {
          "card": {"radius": 30},
          "listTile": {"radius": 14}
        }
      }
    }''');
    expect(v2.lightComponentStyles[ThemeComponentKind.reportCard]?.radius, 30);
    expect(v2.lightComponentStyles[ThemeComponentKind.accountRow]?.radius, 30);
    expect(v2.lightComponentStyles[ThemeComponentKind.txnRow]?.radius, 14);
  });

  group('pages 页面覆盖段', () {
    const base = '''
{
  "schema": 4, "id": "paged", "name": "分页", "version": 1,
  "light": {"seed": "#123E35"}, "dark": {"seed": "#9BD4BD"},
  "componentStyles": {"light": {"card": {"radius": 30}}},
  "pages": {
    "reports": {
      "light": {"seed": "#3557A8"},
      "background": {"image": "reports.png"},
      "componentStyles": {"light": {"card": {"radius": 12}, "reportCard": {"background": "#FF0000"}}}
    }
  }
}
''';
    test('schema 4 解析 pages 并合并覆盖', () {
      final tokens = parseThemeTokens(base);
      expect(ThemeTokens.schema, 6);
      expect(tokens.hasPageOverrides(ThemePageKind.reports), isTrue);
      expect(tokens.hasPageOverrides(ThemePageKind.transactions), isFalse);
      final merged = tokens.resolveForPage(ThemePageKind.reports);
      expect(merged.light!.seed, 0xFF3557A8);
      expect(merged.background?.image, 'reports.png'); // 整段替换
      expect(merged.lightComponentStyles[ThemeComponentKind.card]!.radius, 12);
      expect(
        merged.lightComponentStyles[ThemeComponentKind.reportCard]!.background,
        0xFFFF0000,
      );
      // 未覆盖页面与全局完全一致
      final plain = tokens.resolveForPage(ThemePageKind.transactions);
      expect(plain.light!.seed, tokens.light!.seed);
      expect(plain.lightComponentStyles[ThemeComponentKind.card]!.radius, 30);
      expect(plain.background, isNull);
      // 原始 tokens 不被合并污染
      expect(tokens.light!.seed, 0xFF123E35);
      expect(tokens.lightComponentStyles[ThemeComponentKind.card]!.radius, 30);
    });

    test('页面段声明 background 时整段替换全局，未声明沿用全局', () {
      final withGlobal = parseThemeTokens(
        base.replaceFirst(
          '"light": {"seed": "#123E35"}, "dark": {"seed": "#9BD4BD"},',
          '"light": {"seed": "#123E35"}, "dark": {"seed": "#9BD4BD"},'
              ' "background": {"color": "#101418"},',
        ),
      );
      expect(
        withGlobal.resolveForPage(ThemePageKind.reports).background?.image,
        'reports.png',
      );
      expect(
        withGlobal.resolveForPage(ThemePageKind.reports).background?.color,
        isNull,
      ); // 整段替换：全局 color 不渗入
      expect(
        withGlobal.resolveForPage(ThemePageKind.settings).background?.color,
        0xFF101418,
      ); // 未声明页面沿用全局
    });

    test('replacePageComponentStyle / withPageSeed / withoutPage', () {
      final tokens = parseThemeTokens(base);
      final seeded = tokens.withPageSeed(
        ThemePageKind.transactions,
        0xFF112233,
        dark: false,
      );
      expect(seeded.pages[ThemePageKind.transactions]!.lightSeed, 0xFF112233);
      final styled = seeded.replacePageComponentStyle(
        ThemePageKind.transactions,
        ThemeComponentKind.txnRow,
        const ThemeComponentStyle(radius: 8),
        dark: false,
      );
      expect(
        styled
            .resolveForPage(ThemePageKind.transactions)
            .lightComponentStyles[ThemeComponentKind.txnRow]!
            .radius,
        8,
      );
      final cleared = styled.replacePageComponentStyle(
        ThemePageKind.transactions,
        ThemeComponentKind.txnRow,
        const ThemeComponentStyle(),
        dark: false,
      );
      expect(
        cleared
            .resolveForPage(ThemePageKind.transactions)
            .lightComponentStyles[ThemeComponentKind.txnRow],
        isNull,
      );
      final wiped = styled.withoutPage(ThemePageKind.transactions);
      expect(wiped.hasPageOverrides(ThemePageKind.transactions), isFalse);
      expect(
        tokens
            .withoutPage(ThemePageKind.settings)
            .pages
            .containsKey(ThemePageKind.settings),
        isFalse,
      );
    });

    test('toJson 往回读保留 pages，空 pages 不写键', () {
      final tokens = parseThemeTokens(base);
      final json = themeTokensToJson(tokens);
      final again = parseThemeTokens(jsonEncode(json));
      expect(
        again
            .resolveForPage(ThemePageKind.reports)
            .lightComponentStyles[ThemeComponentKind.reportCard]!
            .background,
        0xFFFF0000,
      );
      expect(
        again.resolveForPage(ThemePageKind.reports).light!.seed,
        0xFF3557A8,
      );
      expect(
        again.resolveForPage(ThemePageKind.reports).background?.image,
        'reports.png',
      );
      final bare = parseThemeTokens('''
{"schema": 3, "id": "old", "name": "旧包", "version": 1, "light": {"seed": "#123E35"}}
''');
      expect(themeTokensToJson(bare).containsKey('pages'), isFalse);
      for (final page in ThemePageKind.values) {
        expect(bare.hasPageOverrides(page), isFalse);
      }
    });

    test('未知页名、多余键与页面段里的 appBar/navigation 整份拒绝', () {
      expect(
        () => parseThemeTokens(base.replaceFirst('"reports"', '"hidden"')),
        throwsA(isA<ThemeTokensError>()),
      );
      expect(
        () => parseThemeTokens('''
{"schema": 4, "id": "bad", "name": "坏", "version": 1,
 "light": {"seed": "#123E35"},
 "pages": {"reports": {"light": {"seed": "#112233", "primary": "#333333"}}}}
'''),
        throwsA(isA<ThemeTokensError>()),
      );
      for (final kind in ['appBar', 'navigation']) {
        expect(
          () => parseThemeTokens('''
{"schema": 4, "id": "bad2", "name": "坏", "version": 1,
 "light": {"seed": "#123E35"},
 "pages": {"reports": {"componentStyles": {"light": {"$kind": {"radius": 10}}}}}}
'''),
          throwsA(isA<ThemeTokensError>()),
        );
      }
    });
  });
}

void budgetBarTokenTests() {
  test('budgetBar 段解析与往返', () {
    final json = '''
{
  "schema": 1,
  "id": "budget-bar",
  "name": "节奏条",
  "version": 1,
  "light": {"seed": "#123E35"},
  "budgetBar": {
    "spentFixed": "#3B82C4",
    "leftFixed": "#E8ECEF",
    "spentBuffer": "#D9A441",
    "leftBuffer": "#4C9A6A"
  }
}
''';
    final tokens = parseThemeTokens(json);
    final bar = tokens.budgetBar!;
    expect(bar.spentFixed, 0xFF3B82C4);
    expect(bar.leftFixed, 0xFFE8ECEF);
    expect(bar.spentBuffer, 0xFFD9A441);
    expect(bar.leftBuffer, 0xFF4C9A6A);

    final roundTrip = themeTokensToJson(tokens);
    expect(roundTrip['budgetBar'], isA<Map>());
    final reparsed = parseThemeTokens(jsonEncode(roundTrip));
    expect(reparsed.budgetBar!.spentFixed, 0xFF3B82C4);
    expect(reparsed.budgetBar!.leftBuffer, 0xFF4C9A6A);
  });

  test('budgetBar 缺省与部分覆盖', () {
    final partial = parseThemeTokens('''
{
  "schema": 1,
  "id": "budget-bar-partial",
  "name": "部分",
  "version": 1,
  "light": {"seed": "#123E35"},
  "budgetBar": {"spentFixed": "#111111"}
}
''');
    expect(partial.budgetBar!.spentFixed, 0xFF111111);
    expect(partial.budgetBar!.leftFixed, isNull);

    // 段里所有键都是可选的，但未知键要拒绝。
    expect(
      () => parseThemeTokens('''
{
  "schema": 1,
  "id": "budget-bar-bad",
  "name": "坏",
  "version": 1,
  "light": {"seed": "#123E35"},
  "budgetBar": {"unknown": "#111111"}
}
'''),
      throwsA(isA<ThemeTokensError>()),
    );
    expect(
      () => parseThemeTokens('''
{
  "schema": 1,
  "id": "budget-bar-badcolor",
  "name": "坏色",
  "version": 1,
  "light": {"seed": "#123E35"},
  "budgetBar": {"spentFixed": "red"}
}
'''),
      throwsA(isA<ThemeTokensError>()),
    );

    // 不带 budgetBar 段时为 null，主题走内置配色。
    final legacy = parseThemeTokens(sample);
    expect(legacy.budgetBar, isNull);
  });
}
