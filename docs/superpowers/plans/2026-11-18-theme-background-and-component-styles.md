# 背景图与逐组件样式 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 主题背景支持导入图片并从图片生成主题色；每个组件的外观可以按亮/暗两套独立配置，并随主题包导出导入，保证所见即所得。

**Architecture:** 领域层扩展主题 token（schema 2、亮/暗两套 `componentStyles`、`background.image`），纯 Dart 实现图片取色；UI 主题层把组件覆盖落到 Material 子主题与自定义控件；infra 主题包仓库把背景图作为 zip 资源保存与导出；编辑器提供背景图选择、候选色与逐组件设置页。

**Tech Stack:** Flutter Material 3、Dart、`dart:ui` 图片解码、`archive` 主题 zip、`flutter_test`。不新增依赖。

**Spec:** `docs/superpowers/specs/2026-11-18-theme-background-and-component-styles-design.md`

## Global Constraints

- `schema` 升到 2，解析器接受 1 和 2；导出一律写 2。
- 未知顶层字段、未知组件 id、组件不允许的字段、越界数值整份拒绝；错误走 `ThemeTokensError`。
- 组件 id 固定为：`appBar`、`card`、`button`、`chip`、`navigation`、`input`、`dialog`、`sheet`、`listTile`、`money`。
- 组件样式分 `componentStyles.light` / `componentStyles.dark` 两套，缺省跟随全局 token。
- `blur` 只开放给 `card` 与 `navigation`；其他组件出现该字段即拒绝。
- 背景图文件名只允许 `background.png` / `background.jpg` / `background.jpeg` / `background.webp`；JSON-only 主题包声明图片时拒绝导入。
- 背景图上限 4MB；主题包上限 12MB；字体上限 8MB。
- 有背景图时图片优先，`background.color` / `accent` / `motif` 只作为图片缺失时的回退。
- `money` 组件覆盖只在调用点未显式传 `size` / `color` / `weight` 时生效。
- 加号 `FabSettings` 不进入主题包，也不进入 `componentStyles`。
- `lib/domain` 与 `lib/ports` 不 import `package:flutter/*` 或 `dart:io`（由 `test/boundary/imports_test.dart` 守卫）；图片解码留在 UI 层，取色算法留在 domain。
- 不引入新依赖；图片选择走现有 `DeviceBridge` + Android `ACTION_OPEN_DOCUMENT`。
- Flutter 用绝对路径 `/home/tutu/flutter/bin/flutter`。
- 每个任务只 `git add` 本任务文件；仓库里已有的未提交改动（`TODO.md`、`lib/domain/parser/notify.dart`、`test/domain/notify_test.dart`、`docs/samples/wechat-renewal-notify.md`）不要纳入提交。

## Review Focus

1. **schema 1 旧主题包外观不变。** 解析器接受旧包后，`componentStyles` 为空、`background.image` 为 null，不传新字段时 `buildLedgerTheme` 输出必须与当前一致；测试放在 Task 1 与 Task 3。
2. **亮/暗组件样式不能串台。** `light` 下改卡片颜色不能影响 `dark`；测试放在 Task 1 与 Task 3。
3. **一个组件的覆盖不能泄漏到别的组件。** 改 `card.radius` 不能改变按钮或标签；测试放在 Task 3、Task 4。
4. **背景图缺失或损坏时不能崩溃、不能导出坏包。** 运行时回落渐变/表面色；导出时图片缺失直接失败；测试放在 Task 6、Task 7。
5. **金额主题色不能压掉调用点显式颜色。** 资产卡深色面板上的白色金额必须保持白色；测试放在 Task 3。

---

## File Structure

**新增：**

- `lib/domain/theme/image_resource.dart`：按文件头识别 PNG/JPEG/WebP，返回主题包资源名。纯 Dart。
- `lib/domain/theme/image_palette.dart`：RGBA 像素取主色。纯 Dart。
- `lib/ui/theme/image_palette_io.dart`：用 `dart:ui` 解码图片并调用 domain 取色。
- `lib/ui/widgets/settings_control_rows.dart`：编辑器共用的滑块行、下拉行、字重行。
- `lib/ui/pages/component_style_page.dart`：单个组件的外观设置页。
- `test/domain/image_resource_test.dart`
- `test/domain/image_palette_test.dart`
- `test/fixtures/test_images.dart`：测试用 1x1 PNG/JPEG/WebP 字节。
- `test/ui/component_styles_apply_test.dart`
- `test/ui/background_image_test.dart`
- `test/ui/theme_editor_background_test.dart`
- `test/ui/component_style_page_test.dart`
- `test/ui/theme_pack_wysiwyg_test.dart`

**修改：**

- `lib/domain/theme/theme_tokens.dart`：schema 2、`ThemeComponentStyle`、`componentStyles`、背景图字段与校验。
- `lib/ui/theme/ledger_theme.dart`：`LedgerComponentStyles` 扩展、组件覆盖落到子主题、背景图参数、透明 scaffold、金额样式优先级。
- `lib/ui/widgets/ledger_backdrop.dart`：图片背景层与回退。
- `lib/ui/widgets/ledger_glass_surface.dart`：可选的 `opacity` / `blurSigma`。
- `lib/ui/widgets/ledger_glass_card.dart`：读取 `card` 覆盖。
- `lib/ui/pages/home_page.dart`：顶栏高度、托盘与 iOS 页签读取 `appBar` / `navigation`；有图时不再重复包背景。
- `lib/app/app.dart`：全局背景层与 `backgroundImagePath` 接线。
- `lib/ui/pages/theme_pack_page.dart`：编辑器传入 `DeviceBridge`；预览传背景路径。
- `lib/ui/pages/theme_editor_page.dart`：背景图与取色、组件样式列表、保存走 `importTheme`。
- `lib/ports/theme_extensions.dart`：`ThemeEntry.backgroundPath`、`importTheme`。
- `lib/application/usecases/theme_extensions.dart`：`importTheme`、`backgroundPathOf`。
- `lib/infra/theme/theme_extension_store.dart`：背景图落盘、zip 导入导出、删除与校验。
- `lib/ports/device_bridge.dart`、`lib/infra/device/android_device_bridge.dart`、`lib/infra/device/unsupported_device_bridge.dart`：`pickBackgroundImage`。
- `android/app/src/main/kotlin/com/tuxjie/flowledger/MainActivity.kt`：`image/*` 选择器。
- 测试替身：`test/ui/fake_device_bridge.dart` 与所有 `implements ThemeExtensionRepository` 的 fake。

---

### Task 1: 主题 token schema 2、组件样式与背景图字段

**Files:**
- Modify: `lib/domain/theme/theme_tokens.dart`
- Test: `test/domain/theme_tokens_test.dart`

**Interfaces:**
- Produces:
  - `enum ThemeComponentKind { appBar, card, button, chip, navigation, input, dialog, sheet, listTile, money }`
  - `enum ThemeImageFit { cover, contain }`
  - `final class ThemeComponentStyle`，可空字段：`int? background, foreground, border; double? borderWidth, radius, opacity, blur, height, paddingX, paddingY, fontSize, iconSize; int? fontWeight`；另有 `bool get isEmpty`、`int get overrideCount`、`ThemeComponentStyle copyWith({..., Set<String> clear = const {}})`。
  - `ThemeTokens.lightComponentStyles`、`ThemeTokens.darkComponentStyles`，类型 `Map<ThemeComponentKind, ThemeComponentStyle>`，默认 `const {}`。
  - `ThemeTokens replaceComponentStyle(ThemeComponentKind kind, ThemeComponentStyle? style, {required bool dark})`：返回替换/删除单个组件覆盖的新 token，便于编辑器与局部预览使用。
  - `ThemeBackground.image`（`String?`）、`imageFit`（`ThemeImageFit`，默认 `cover`）、`imageOpacity`（默认 1）、`scrim`（`int?`）、`scrimOpacity`（默认 0.45）。
  - `ThemeTokens.schema == 2`、`ThemeTokens.minSchema == 1`。
  - `themeTokensToJson` 输出 `"componentStyles": {"light": ..., "dark": ...}` 与 `background.image/imageFit/imageOpacity/scrim/scrimOpacity`，省略空值与默认值。
- Consumes: 现有 `ThemeTokens`、`ThemePalette`、`ThemeShape`、`ThemeSpacing`、`ThemeTypography`、`ThemeComponents`、`ThemeEffects`、`ThemeBackground`。

- [ ] **Step 1: 写失败测试**

在 `test/domain/theme_tokens_test.dart` 追加：

```dart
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
  expect(tokens.darkComponentStyles[ThemeComponentKind.money]!.fontWeight, 800);
  expect(tokens.lightComponentStyles[ThemeComponentKind.money], isNull);
  expect(tokens.background!.image, 'background.png');
  expect(tokens.background!.imageFit, ThemeImageFit.contain);
  expect(tokens.background!.imageOpacity, 0.9);
  expect(tokens.background!.scrim, 0xFF101820);
  expect(tokens.background!.scrimOpacity, 0.35);
});

test('组件样式序列化后再解析保持一致', () {
  final again = parseThemeTokens(jsonEncode(themeTokensToJson(parseThemeTokens(stylesSample))));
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
    'componentStyles': {
      ...styles,
      'light': style,
    },
  };

  expect(
    () => parseThemeTokens(jsonEncode(withLight({'unknown': {'radius': 10}}))),
    throwsA(isA<ThemeTokensError>()),
  );
  expect(
    () => parseThemeTokens(jsonEncode(withLight({'appBar': {'blur': 10}}))),
    throwsA(isA<ThemeTokensError>()),
  );
  expect(
    () => parseThemeTokens(jsonEncode(withLight({'card': {'radius': 99}}))),
    throwsA(isA<ThemeTokensError>()),
  );
  expect(
    () => parseThemeTokens(jsonEncode(withLight({'money': {'fontWeight': 650}}))),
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
      "schema": 3, "id": "future", "name": "未来", "version": 1,
      "light": {"seed": "#123E35"}
    }'''),
    throwsA(isA<ThemeTokensError>()),
  );
});
```

- [ ] **Step 2: 运行测试，确认失败**

Run: `/home/tutu/flutter/bin/flutter test test/domain/theme_tokens_test.dart`
Expected: FAIL，`ThemeComponentKind` / `ThemeComponentStyle` / `ThemeImageFit` 未定义，schema 2 被拒。

- [ ] **Step 3: 实现模型、解析与序列化**

实现要点：

- `ThemeTokens.schema = 2`、`minSchema = 1`；接受 `map['schema']` 为 1 或 2。
- `_tokenFields` 增加 `componentStyles`；`_backgroundFields` 增加 `image`、`imageFit`、`imageOpacity`、`scrim`、`scrimOpacity`。
- `componentStyles` 必须是对象，只允许 `light` / `dark`；每个值必须是对象，只允许上表组件 id；每个组件值按 Task 的字段白名单校验。
- 数值范围：`borderWidth` 0~8、`radius` 0~48、`opacity` 0.2~1、`blur` 0~40、`height` 24~120、`paddingX`/`paddingY` 0~48、`fontSize` 8~72、`fontWeight` 100~900 整百、`iconSize` 8~48。
- 背景图：`image` 必须匹配 `^background\.(png|jpg|jpeg|webp)$`；`imageFit` 只接受 `cover` / `contain`；`imageOpacity`、`scrimOpacity` 0~1；`scrim` 是颜色。出现 `imageFit` / `imageOpacity` / `scrim` / `scrimOpacity` 但没有 `image` 时拒绝。
- `ThemeComponentStyle.isEmpty` 为所有可空字段均为 null；`overrideCount` 为 null 字段个数。
- `themeTokensToJson` 省略空 map、空字段与默认值；`componentStyles` 两套都为空时不输出。
- `ThemeTokens.copyWith` 增加 `lightComponentStyles`、`darkComponentStyles`；`replaceComponentStyle` 空样式时删除对应 key；`ThemeBackground.copyWith` 增加图片字段与 `clear` 支持。

- [ ] **Step 4: 运行测试**

Run: `/home/tutu/flutter/bin/flutter test test/domain/theme_tokens_test.dart`
Expected: PASS。

- [ ] **Step 5: 提交**

```bash
git add lib/domain/theme/theme_tokens.dart test/domain/theme_tokens_test.dart
git commit -m "feat(theme): add schema 2 component styles and background image tokens"
```

---

### Task 2: 图片资源识别与主色提取

**Files:**
- Create: `lib/domain/theme/image_resource.dart`
- Create: `lib/domain/theme/image_palette.dart`
- Test: `test/domain/image_resource_test.dart`
- Test: `test/domain/image_palette_test.dart`
- Test: `test/fixtures/test_images.dart`

**Interfaces:**
- Produces:
  - `String? backgroundResourceName(Uint8List bytes)`：识别 PNG/JPEG/WebP，返回 `background.png` / `background.jpg` / `background.webp`；其他返回 null。
  - `List<int> dominantImageColors(Uint8List rgba, {required int width, required int height, int maxColors = 5})`：返回 ARGB 颜色，最多 `maxColors` 个，按主次排序；没有可用像素时返回空列表。
- Consumes: 无，纯 Dart。

- [ ] **Step 1: 写失败测试与测试图片**

`test/fixtures/test_images.dart`：

```dart
import 'dart:convert';
import 'dart:typed_data';

/// 1x1 透明/纯色 PNG 与最小文件头，供单元测试识别与渲染。
final onePixelPng = Uint8List.fromList(base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAFgwJ/lK3b9wAAAABJRU5ErkJggg==',
));

Uint8List pngHeader() => Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0,
]);

Uint8List jpegHeader() => Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0, 0]);

Uint8List webpHeader() => Uint8List.fromList([
  0x52, 0x49, 0x46, 0x46, 0, 0, 0, 0, 0x57, 0x45, 0x42, 0x50,
]);

Uint8List rgbaOf(List<List<int>> pixels) {
  final bytes = BytesBuilder();
  for (final pixel in pixels) {
    bytes.add([pixel[0], pixel[1], pixel[2], pixel.length > 3 ? pixel[3] : 255]);
  }
  return bytes.toBytes();
}
```

`test/domain/image_resource_test.dart`：

```dart
test('按文件头识别主题包背景图资源名', () {
  expect(backgroundResourceName(pngHeader()), 'background.png');
  expect(backgroundResourceName(jpegHeader()), 'background.jpg');
  expect(backgroundResourceName(webpHeader()), 'background.webp');
  expect(backgroundResourceName(Uint8List.fromList([1, 2, 3])), isNull);
});
```

`test/domain/image_palette_test.dart`：

```dart
test('纯色图片的首选色就是该颜色', () {
  final rgba = rgbaOf(List.generate(100, (_) => [255, 0, 0]));
  final colors = dominantImageColors(rgba, width: 10, height: 10);
  expect(colors.first, 0xFFFF0000);
});

test('双主色图片返回两个候选且不重复', () {
  final rgba = rgbaOf([
    ...List.generate(50, (_) => [255, 0, 0]),
    ...List.generate(50, (_) => [0, 0, 255]),
  ]);
  final colors = dominantImageColors(rgba, width: 10, height: 10);
  expect(colors.length, 2);
  expect(colors.toSet().length, 2);
  expect(colors, containsAll([0xFFFF0000, 0xFF0000FF]));
});

test('全白、全黑与透明像素不产生候选', () {
  expect(
    dominantImageColors(rgbaOf(List.generate(10, (_) => [255, 255, 255])), width: 10, height: 1),
    isEmpty,
  );
  expect(
    dominantImageColors(rgbaOf(List.generate(10, (_) => [0, 0, 0])), width: 10, height: 1),
    isEmpty,
  );
  expect(
    dominantImageColors(rgbaOf(List.generate(10, (_) => [255, 0, 0, 0])), width: 10, height: 1),
    isEmpty,
  );
});

test('同一输入稳定返回同一顺序', () {
  final rgba = rgbaOf([
    ...List.generate(30, (_) => [10, 120, 200]),
    ...List.generate(20, (_) => [200, 40, 40]),
    ...List.generate(10, (_) => [20, 200, 80]),
  ]);
  expect(
    dominantImageColors(rgba, width: 60, height: 1),
    dominantImageColors(rgba, width: 60, height: 1),
  );
});
```

- [ ] **Step 2: 运行测试，确认失败**

Run: `/home/tutu/flutter/bin/flutter test test/domain/image_resource_test.dart test/domain/image_palette_test.dart`
Expected: FAIL，文件不存在。

- [ ] **Step 3: 实现识别与取色**

`backgroundResourceName`：
- PNG：前 8 字节为 `89 50 4E 47 0D 0A 1A 0A`。
- JPEG：前 3 字节 `FF D8 FF`。
- WebP：前 4 字节 `RIFF`，第 8~11 字节 `WEBP`。

`dominantImageColors` 算法：

```
for each 4-byte pixel:
  a < 128 -> skip
  r,g,b 归一化
  三通道都 > 0.96 或都 < 0.06 -> skip
  bin = (r>>3)<<10 | (g>>3)<<5 | (b>>3)
  累计 count、sumR、sumG、sumB
score = count * (0.5 + (max-min)/max)
按 score 降序
贪心选择：与已选颜色 RGB 欧氏距离平方 < 48*48 的桶跳过
每个选中桶取平均色，输出 0xFF000000 | rgb
最多 maxColors 个
```

- [ ] **Step 4: 运行测试**

Run: `/home/tutu/flutter/bin/flutter test test/domain/image_resource_test.dart test/domain/image_palette_test.dart`
Expected: PASS。

- [ ] **Step 5: 提交**

```bash
git add lib/domain/theme/image_resource.dart lib/domain/theme/image_palette.dart \
  test/domain/image_resource_test.dart test/domain/image_palette_test.dart \
  test/fixtures/test_images.dart
git commit -m "feat(theme): add image resource sniffing and palette extraction"
```

---

### Task 3: 组件覆盖落到 Material 子主题与金额样式

**Files:**
- Modify: `lib/ui/theme/ledger_theme.dart`
- Test: `test/ui/component_styles_apply_test.dart`

**Interfaces:**
- Consumes: Task 1 的 `ThemeComponentKind`、`ThemeComponentStyle`、`ThemeTokens.lightComponentStyles` / `darkComponentStyles`。
- Produces:
  - `final class LedgerComponentStyles extends ThemeExtension<LedgerComponentStyles>`，字段 `final Map<ThemeComponentKind, ThemeComponentStyle> styles`，方法 `ThemeComponentStyle? operator [](ThemeComponentKind kind)`。
  - `extension LedgerThemeContext` 增加 `LedgerComponentStyles get ledgerComponentStyles` 与 `ThemeComponentStyle? ledgerComponentStyle(ThemeComponentKind kind)`。
  - `buildLedgerTheme` 把组件覆盖写进 `appBarTheme`、`cardTheme`、`filledButtonTheme`、`outlinedButtonTheme`、`textButtonTheme`、`chipTheme`、`inputDecorationTheme`、`dialogTheme`、`bottomSheetTheme`、`listTileTheme`，并挂上 `LedgerComponentStyles`。
  - `ledgerMoneyStyle(BuildContext context, {double? size, Color? color, FontWeight? weight})`：`size`/`color`/`weight` 显式传入优先，否则取 `money` 覆盖，最后回退现有默认。

- [ ] **Step 1: 写失败测试**

`test/ui/component_styles_apply_test.dart`：

```dart
const sample = '''
{
  "schema": 2,
  "id": "styles",
  "name": "组件",
  "version": 1,
  "light": {
    "seed": "#123E35",
    "surface": "#F4F6F2",
    "onSurface": "#17231F"
  },
  "dark": {"seed": "#9BD4BD"},
  "componentStyles": {
    "light": {
      "appBar": {"background": "#101820", "foreground": "#F2F6F2", "opacity": 0.9, "height": 64, "fontSize": 22, "fontWeight": 700},
      "card": {"background": "#112233", "border": "#445566", "borderWidth": 2, "radius": 30, "opacity": 0.7, "blur": 8},
      "button": {"background": "#7FD4B4", "foreground": "#06231B", "radius": 14, "height": 56, "paddingX": 24, "paddingY": 16, "fontSize": 15, "fontWeight": 600},
      "chip": {"background": "#22303D", "foreground": "#CFE3DA", "radius": 10, "paddingX": 12, "fontSize": 13},
      "input": {"background": "#1B2632", "border": "#3A4A58", "borderWidth": 1, "radius": 12, "paddingX": 14, "paddingY": 12},
      "dialog": {"background": "#17222D", "foreground": "#EDF4F0", "radius": 24, "opacity": 0.96, "paddingX": 20, "paddingY": 18},
      "sheet": {"background": "#141F29", "radius": 28, "opacity": 0.98},
      "listTile": {"background": "#1A2530", "foreground": "#E6EFEA", "radius": 14, "opacity": 0.9, "paddingX": 12},
      "money": {"foreground": "#AA0000", "fontSize": 40, "fontWeight": 800}
    },
    "dark": {
      "card": {"background": "#101820", "radius": 22}
    }
  }
}
''';

test('组件覆盖落到对应子主题且不串台', () {
  final theme = buildLedgerTheme(Brightness.light, parseThemeTokens(sample));

  expect(theme.appBarTheme.backgroundColor, const Color(0xFF101820).withValues(alpha: 0.9));
  expect(theme.appBarTheme.foregroundColor, const Color(0xFFF2F6F2));
  expect(theme.appBarTheme.toolbarHeight, 64);
  expect(theme.appBarTheme.titleTextStyle?.fontSize, 22);
  expect(theme.appBarTheme.titleTextStyle?.fontWeight, FontWeight.w700);

  final cardShape = theme.cardTheme.shape! as RoundedRectangleBorder;
  expect(cardShape.borderRadius, BorderRadius.circular(30));
  final cardSide = cardShape.side;
  expect(cardSide.color, const Color(0xFF445566));
  expect(cardSide.width, 2);

  final button = theme.filledButtonTheme.style!;
  expect(button.minimumSize!.resolve({}), const Size(48, 56));
  expect(button.padding!.resolve({}), const EdgeInsets.symmetric(horizontal: 24, vertical: 16));
  expect(
    (button.shape!.resolve({})! as RoundedRectangleBorder).borderRadius,
    BorderRadius.circular(14),
    reason: '卡片圆角 30 不能泄漏到按钮',
  );

  expect(theme.chipTheme.backgroundColor, const Color(0xFF22303D));
  expect(theme.inputDecorationTheme.fillColor, const Color(0xFF1B2632));
  expect(theme.dialogTheme.backgroundColor, const Color(0xFF17222D));
  expect(theme.bottomSheetTheme.backgroundColor, const Color(0xFF141F29));
  expect(theme.listTileTheme.textColor, const Color(0xFFE6EFEA));
});

test('亮/暗两套组件样式互不影响', () {
  final tokens = parseThemeTokens(sample);
  final dark = buildLedgerTheme(Brightness.dark, tokens);
  final darkCard = dark.cardTheme.shape! as RoundedRectangleBorder;
  expect(darkCard.borderRadius, BorderRadius.circular(22));
  expect(dark.appBarTheme.backgroundColor, isNot(const Color(0xFF101820)));
});

test('旧全局按钮尺寸是缺省基准，组件覆盖存在时优先', () {
  const legacy = '''
{
  "schema": 2, "id": "legacy-button", "name": "旧按钮", "version": 1,
  "light": {"seed": "#123E35"},
  "components": {"buttonMinHeight": 40, "buttonPaddingX": 18, "buttonPaddingY": 10}
}
''';
  final inherited = buildLedgerTheme(Brightness.light, parseThemeTokens(legacy));
  expect(inherited.filledButtonTheme.style!.minimumSize!.resolve({}), const Size(48, 40));
  expect(inherited.filledButtonTheme.style!.padding!.resolve({}),
      const EdgeInsets.symmetric(horizontal: 18, vertical: 10));

  const overridden = '''
{
  "schema": 2, "id": "override-button", "name": "新按钮", "version": 1,
  "light": {"seed": "#123E35"},
  "components": {"buttonMinHeight": 40},
  "componentStyles": {"light": {"button": {"height": 56}}}
}
''';
  final theme = buildLedgerTheme(Brightness.light, parseThemeTokens(overridden));
  expect(theme.filledButtonTheme.style!.minimumSize!.resolve({}), const Size(48, 56));
});

test('schema 1 主题包仍产出默认主题外观', () {
  const v1 = '''
{
  "schema": 1, "id": "v1", "name": "旧包", "version": 1,
  "light": {"seed": "#123E35"}
}
''';
  final theme = buildLedgerTheme(Brightness.light, parseThemeTokens(v1));
  expect(theme.extension<LedgerComponentStyles>()!.styles, isEmpty);
  expect(theme.scaffoldBackgroundColor, isNot(Colors.transparent));
});

test('金额样式只在调用点未传值时生效', () async {
  final theme = buildLedgerTheme(Brightness.light, parseThemeTokens(sample));
  late TextStyle themed;
  late TextStyle explicit;
  await tester.pumpWidget(MaterialApp(
    theme: theme,
    home: Builder(
      builder: (context) {
        themed = ledgerMoneyStyle(context);
        explicit = ledgerMoneyStyle(context, size: 18, color: Colors.white, weight: FontWeight.w600);
        return const SizedBox();
      },
    ),
  ));
  expect(themed.fontSize, 40);
  expect(themed.color, const Color(0xFFAA0000));
  expect(themed.fontWeight, FontWeight.w800);
  expect(explicit.fontSize, 18);
  expect(explicit.color, Colors.white);
  expect(explicit.fontWeight, FontWeight.w600);
});
```

- [ ] **Step 2: 运行测试，确认失败**

Run: `/home/tutu/flutter/bin/flutter test test/ui/component_styles_apply_test.dart`
Expected: FAIL，`LedgerComponentStyles` 不存在，子主题仍是默认值。

- [ ] **Step 3: 实现扩展与子主题覆盖**

实现要点：

- 从 `tokens?.lightComponentStyles ?? const {}` 或 `darkComponentStyles` 取当前亮度一套；用 `ThemeComponentKind` 取组件。
- 颜色透明化：`Color(value).withValues(alpha: opacity ?? 1)`。
- 圆角统一乘 `tokens?.shape.scale ?? 1`，与 `LedgerShapes.from` 一致。
- `fontWeight` 转 `FontWeight.values[value ~/ 100 - 1]`。
- `appBarTheme`：`backgroundColor`、`foregroundColor`、`toolbarHeight`、`titleTextStyle`（基于现有 `text.titleLarge` 覆盖 `fontSize` / `fontWeight`）。
- `cardTheme`：`color`、`shape`（radius + `BorderSide`）、其余保持现有。
- 按钮主题：三个按钮都使用 `styleFrom`；`minimumSize: Size(48, height)`；`padding`；`shape`；`textStyle`；背景/前景颜色；`OutlinedButton` 的 `side`。
- `chipTheme`：`backgroundColor`、`labelStyle`（color + fontSize）、`side`、`shape`、`padding`。
- `inputDecorationTheme`：`fillColor`、`contentPadding`、`border` / `enabledBorder` / `focusedBorder` 的 radius 与 side。
- `dialogTheme` / `bottomSheetTheme`：背景、`titleTextStyle` / `contentTextStyle`（dialog）、`shape`、`padding`。
- `listTileTheme`：`tileColor`、`textColor`、`iconColor`、`shape`、`contentPadding`。
- `extensions` 增加 `LedgerComponentStyles(styles: styles)`。
- `ledgerMoneyStyle` 默认 `weight` 改为 `null`；解析优先级按 Interfaces。`fontSize` 仍走 `context.ledgerType(...)`。

- [ ] **Step 4: 运行测试**

Run: `/home/tutu/flutter/bin/flutter test test/ui/component_styles_apply_test.dart`
Expected: PASS。

- [ ] **Step 5: 提交**

```bash
git add lib/ui/theme/ledger_theme.dart test/ui/component_styles_apply_test.dart
git commit -m "feat(theme): apply per-component styles to Material themes"
```

---

### Task 4: 卡片表面读取 `card` 覆盖

**Files:**
- Modify: `lib/ui/widgets/ledger_glass_surface.dart`
- Modify: `lib/ui/widgets/ledger_glass_card.dart`
- Test: `test/ui/ledger_glass_card_test.dart`

**Interfaces:**
- Consumes: Task 3 的 `context.ledgerComponentStyle(ThemeComponentKind.card)`。
- Produces:
  - `LedgerGlassSurface` 增加可选 `double? opacity`、`double? blurSigma`；为空时沿用现有 `LedgerEffects`（含 `navigation` 分支）。
  - `LedgerGlassCard` 在 `card` 有覆盖时优先使用覆盖颜色、圆角、透明度、模糊、边框；无覆盖时行为不变。

- [ ] **Step 1: 写失败测试**

在 `test/ui/ledger_glass_card_test.dart` 追加：

```dart
const _styledCard = '''
{
  "schema": 2,
  "id": "styled-card",
  "name": "卡片",
  "version": 1,
  "light": {"seed": "#123E35"},
  "componentStyles": {
    "light": {
      "card": {"background": "#112233", "radius": 30, "opacity": 0.6, "blur": 8, "border": "#445566", "borderWidth": 2}
    }
  }
}
''';

testWidgets('卡片覆盖决定颜色、圆角、透明度、模糊与边框', (tester) async {
  final theme = buildLedgerTheme(Brightness.light, parseThemeTokens(_styledCard));
  await tester.pumpWidget(MaterialApp(
    theme: theme,
    home: const Scaffold(body: LedgerGlassCard(child: Text('内容'))),
  ));
  await tester.pumpAndSettle();

  final surface = tester.widget<LedgerGlassSurface>(find.byType(LedgerGlassSurface));
  expect(surface.color, const Color(0xFF112233));
  expect(surface.radius, 30);
  expect(surface.opacity, 0.6);
  expect(surface.blurSigma, 8);
  expect(find.byType(BackdropFilter), findsOneWidget);
});
```

- [ ] **Step 2: 运行测试，确认失败**

Run: `/home/tutu/flutter/bin/flutter test test/ui/ledger_glass_card_test.dart`
Expected: FAIL，`LedgerGlassSurface` 没有 `opacity` / `blurSigma` 参数，卡片仍走默认白卡。

- [ ] **Step 3: 实现覆盖**

实现要点：

- `LedgerGlassSurface` 用 `opacity ?? (navigation ? effects.navigationSurfaceOpacity : effects.surfaceOpacity)` 和 `blurSigma ?? (navigation ? effects.navigationBlurSigma : effects.blurSigma)`。
- `LedgerGlassCard.build` 先取 `final cardStyle = context.ledgerComponentStyle(ThemeComponentKind.card);`。
- `hasOverride = cardStyle != null && !cardStyle.isEmpty`。
- 走玻璃路径的条件改为：`hasOverride && (cardStyle.opacity != null || cardStyle.blur != null)`，或现有的全局 glass 条件。
- 覆盖值：`resolved = cardStyle?.background == null ? 现有默认 : Color(cardStyle!.background!)`；`radius = cardStyle?.radius == null ? shapes.card : cardStyle!.radius! * shapes.scale`（`shapes.card` 已经乘过 scale，只有覆盖值需要再乘）；`border` 用 `Border.all(color, width)`；`opacity` / `blurSigma` 传进 `LedgerGlassSurface`。
- 没有覆盖时保持现有分支与返回结构。

- [ ] **Step 4: 运行测试与现有卡片回归**

Run: `/home/tutu/flutter/bin/flutter test test/ui/ledger_glass_card_test.dart test/ui/ledger_glass_surface_test.dart`
Expected: PASS。

- [ ] **Step 5: 提交**

```bash
git add lib/ui/widgets/ledger_glass_surface.dart lib/ui/widgets/ledger_glass_card.dart \
  test/ui/ledger_glass_card_test.dart
git commit -m "feat(theme): let card surface honor component overrides"
```

---

### Task 5: 顶栏与底部导航读取组件覆盖

**Files:**
- Modify: `lib/ui/pages/home_page.dart`
- Test: `test/ui/home_page_test.dart`

**Interfaces:**
- Consumes: Task 3 的 `context.ledgerComponentStyle(ThemeComponentKind.appBar)` / `navigation`。
- Produces:
  - 首页 `_buildAppBar` 的 `toolbarHeight` 使用 `appBar.height`，缺省保持 `ledger ? 72 : 60`。
  - 托盘使用 `navigation.height`、`background`、`opacity`、`blur`、`radius`、`iconSize`、`fontSize`；缺省保持现有值。
  - iOS 页签使用 `navigation.height`、`background`、`foreground`、`opacity`、`iconSize`、`fontSize`；缺省保持现有值。

- [ ] **Step 1: 写失败测试**

在 `test/ui/home_page_test.dart` 追加：

```dart
testWidgets('托盘页签读取 navigation 覆盖', (tester) async {
  const theme = '''
{
  "schema": 2,
  "id": "nav-styled",
  "name": "导航",
  "version": 1,
  "light": {"seed": "#123E35"},
  "componentStyles": {
    "light": {
      "appBar": {"height": 64},
      "navigation": {"background": "#112233", "opacity": 0.8, "radius": 20, "height": 96, "iconSize": 26, "fontSize": 13}
    }
  }
}
''';
  final session = await sessionWith(sampleOps());
  await pumpHome(
    tester,
    session,
    theme: buildLedgerTheme(Brightness.light, parseThemeTokens(theme)),
  );

  final bar = tester.widget<BottomAppBar>(find.byType(BottomAppBar));
  expect(bar.height, 96);
  final appBar = tester.widget<AppBar>(find.byType(AppBar));
  expect(appBar.toolbarHeight, 64);
  final surface = tester.widget<LedgerGlassSurface>(
    find.descendant(of: find.byType(BottomAppBar), matching: find.byType(LedgerGlassSurface)),
  );
  expect(surface.color, const Color(0xFF112233));
  expect(surface.opacity, 0.8);
  expect(surface.radius, 20);
  expect(find.byIcon(Icons.receipt_long_outlined), findsOneWidget);
  final icon = tester.widget<Icon>(find.byIcon(Icons.receipt_long_outlined));
  expect(icon.size, 26);
});
```

`LedgerGlassSurface` 需要 import；如果测试文件没有，补 `import 'package:flowledger/ui/widgets/ledger_glass_surface.dart';`。

- [ ] **Step 2: 运行测试，确认失败**

Run: `/home/tutu/flutter/bin/flutter test test/ui/home_page_test.dart`
Expected: FAIL，托盘高度仍是 `82 * spacing.scale`，颜色仍是默认 surface。

- [ ] **Step 3: 实现首页读取**

实现要点：

- `_buildAppBar`：`final appBarStyle = context.ledgerComponentStyle(ThemeComponentKind.appBar);`，`toolbarHeight: appBarStyle?.height ?? (ledger ? 72 : 60)`。
- `_buildTray`：取 `navigation` 覆盖；`height` 直接用覆盖值（不再乘 spacing.scale），缺省保持 `82 * spacing.scale`；`color` 缺省 `colors.surfaceContainerLowest`；`radius` 缺省 `context.ledgerShapes.navigation`；把 `opacity` / `blurSigma` 传给 `LedgerGlassSurface`。
- `_TrayTab` 增加 `double? iconSize`、`double? fontSize`、`Color? foreground` 参数；图标大小与标签字号按覆盖值（字号仍走 `context.ledgerType`）。未选中颜色缺省仍用 `onSurfaceVariant`；选中态保持主色。
- `_buildIosTabs`：`height`、`activeColor` / `inactiveColor`、`backgroundColor` 按覆盖值；`BottomNavigationBarItem` 的图标改为动态构造并设置 `size`；用 `CupertinoTheme` 包装并复制 `tabLabelTextStyle` 来应用 `fontSize`（没有覆盖时不包）。
- `navigation.foreground` 同时用于托盘未选中文字/图标与 iOS 的 active/inactive 基准色；未设置的字段保持现状。

- [ ] **Step 4: 运行测试与三套骨架回归**

Run: `/home/tutu/flutter/bin/flutter test test/ui/home_page_test.dart test/ui/ios_theme_test.dart`
Expected: PASS。

- [ ] **Step 5: 提交**

```bash
git add lib/ui/pages/home_page.dart test/ui/home_page_test.dart
git commit -m "feat(theme): honor app bar and navigation component overrides"
```

---

### Task 6: 主题包仓库支持背景图资源

**Files:**
- Modify: `lib/ports/theme_extensions.dart`
- Modify: `lib/application/usecases/theme_extensions.dart`
- Modify: `lib/infra/theme/theme_extension_store.dart`
- Modify: `test/application/theme_extensions_test.dart`
- Modify: `test/ui/theme_editor_page_test.dart`
- Modify: `test/ui/theme_pack_page_test.dart`
- Modify: `test/ui/settings_page_test.dart`
- Test: `test/infra/theme_extension_store_test.dart`

**Interfaces:**
- Consumes: Task 1 的 `ThemeBackground.image`；Task 2 的 `backgroundResourceName`。
- Produces:
  - `ThemeEntry.backgroundPath`：`String?`，导入主题的背景图在本机的绝对路径。
  - `ThemeExtensionRepository.importTheme(String text, {Uint8List? backgroundImage})`。
  - `ThemeExtensionService.importTheme(String text, {Uint8List? backgroundImage})`、`String? backgroundPathOf(String? id)`。
  - 存储约定：运行时文件 `<support>/themes/<id>_bg.png|jpg|webp`；私有 JSON 里写包内资源名 `background.<ext>`。

- [ ] **Step 1: 写失败测试**

在 `test/infra/theme_extension_store_test.dart` 追加：

```dart
test('导入带背景图的主题后落盘、导出 zip 再导回', () async {
  final dir = await Directory.systemTemp.createTemp('theme-bg');
  addTearDown(() => dir.delete(recursive: true));
  final store = ThemeExtensionStore(directory: dir, bundle: _MemoryBundle(const {}), builtinAssets: const []);

  final text = '''
{
  "schema": 2, "id": "bg", "name": "带图", "version": 1,
  "light": {"seed": "#123E35"},
  "background": {"image": "background.png"}
}
''';
  final result = await store.importTheme(text, backgroundImage: pngHeader());
  expect(result.error, isNull);
  final entry = (await store.load()).entries.single;
  expect(entry.backgroundPath, isNotNull);
  expect(File(entry.backgroundPath!).existsSync(), isTrue);

  final exported = await store.exportFile('bg', '${dir.path}/out');
  expect(exported, endsWith('.zip'));
  final archive = ZipDecoder().decodeBytes(File(exported!).readAsBytesSync());
  expect(archive.files.map((f) => f.name), contains('background.png'));

  final reopened = ThemeExtensionStore(directory: Directory('${dir.path}/other'), bundle: _MemoryBundle(const {}), builtinAssets: const []);
  final imported = await reopened.importPack(File(exported).readAsBytesSync());
  expect(imported.error, isNull);
  expect((await reopened.load()).entries.single.backgroundPath, isNotNull);
});

test('JSON-only 和 zip 缺图都拒绝，删除会清掉背景文件', () async {
  final dir = await Directory.systemTemp.createTemp('theme-bg-errors');
  addTearDown(() => dir.delete(recursive: true));
  final store = ThemeExtensionStore(directory: dir, bundle: _MemoryBundle(const {}), builtinAssets: const []);
  final text = '''
{
  "schema": 2, "id": "bg2", "name": "带图", "version": 1,
  "light": {"seed": "#123E35"},
  "background": {"image": "background.png"}
}
''';
  expect((await store.importTheme(text)).error, isNotNull);

  final result = await store.importTheme(text, backgroundImage: pngHeader());
  expect(result.error, isNull);
  final path = (await store.load()).entries.single.backgroundPath!;
  await store.deleteImported('bg2');
  expect(File(path).existsSync(), isFalse);
});

test('背景图超过 4MB、magic 与扩展名不符、声明与字节不一致都拒绝', () async {
  final dir = await Directory.systemTemp.createTemp('theme-bg-limits');
  addTearDown(() => dir.delete(recursive: true));
  final store = ThemeExtensionStore(directory: dir, bundle: _MemoryBundle(const {}), builtinAssets: const []);

  final oversized = Uint8List(4 * 1024 * 1024 + 1)..setRange(0, 8, pngHeader());
  expect((await store.importTheme(_bgText('big', 'background.png'), backgroundImage: oversized)).error, isNotNull);

  expect((await store.importTheme(_bgText('wrong', 'background.jpg'), backgroundImage: pngHeader())).error, isNotNull);

  const withoutImage = '''
{
  "schema": 2, "id": "undeclared", "name": "未声明", "version": 1,
  "light": {"seed": "#123E35"}
}
''';
  expect((await store.importTheme(withoutImage, backgroundImage: pngHeader())).error, isNotNull);
});

test('zip 里多个 theme.json 被拒', () async {
  final dir = await Directory.systemTemp.createTemp('theme-bg-duplicate');
  addTearDown(() => dir.delete(recursive: true));
  final store = ThemeExtensionStore(directory: dir, bundle: _MemoryBundle(const {}), builtinAssets: const []);
  final archive = Archive()
    ..addFile(ArchiveFile.string('theme.json', _bgText('dup', 'background.png')))
    ..addFile(ArchiveFile.string('theme.json', _bgText('dup', 'background.png')));
  final result = await store.importPack(ZipEncoder().encodeBytes(archive));
  expect(result.error, isNotNull);
});
```

测试文件里补 helper：

```dart
String _bgText(String id, String image) => '''
{
  "schema": 2, "id": "$id", "name": "$id", "version": 1,
  "light": {"seed": "#123E35"},
  "background": {"image": "$image"}
}
''';
```

补 import：`dart:io`、`dart:typed_data`、`package:archive/archive.dart`、`../fixtures/test_images.dart`。`_MemoryBundle` 沿用该测试文件已有实现。

- [ ] **Step 2: 运行测试，确认失败**

Run: `/home/tutu/flutter/bin/flutter test test/infra/theme_extension_store_test.dart`
Expected: FAIL，`importTheme` / `backgroundPath` 未定义。

- [ ] **Step 3: 实现端口、服务与存储**

实现要点：

- `ThemeEntry` 构造增加可选 `this.backgroundPath`。
- `ThemeExtensionRepository` 增加 `importTheme`；`importText` 保留，实现为 `importTheme(text)`。
- `ThemeExtensionService.importTheme` 转发并更新 `_catalog`；`backgroundPathOf(id)` 返回 `entryOf(id)?.backgroundPath`。
- 所有 fake repository 补 `importTheme`：`Future<ThemeImport> importTheme(String text, {Uint8List? backgroundImage}) => importText(text);`。
- Store：
  - `importTheme` 先解析 token；若 `background.image != null && backgroundImage == null` → 错误「带背景图的主题请导入 zip 主题包」；若 `backgroundImage != null`，用 `backgroundResourceName` 校验并必须等于 token 的 `background.image`，大小 ≤ 4MB。
  - `_writeTheme` 增加 `Uint8List? backgroundBytes`：写 `<id>_bg.<ext>`（临时文件 + rename），删除其他扩展名的旧图；没有背景时删除旧的 `<id>_bg.*`。
  - `importPack`：zip 里若 token 声明图片，按名字找 `background.<ext>`，校验 size/magic；`theme.json` / 图片 / 字体条目重名视为损坏包；解出后写图片再写 JSON。
  - `load` 解析后填 `backgroundPath: _backgroundPathFor(tokens)`。
  - `deleteImported` 删除所有 `<id>_bg.*`。
  - `exportFile`：token 声明图片时读取运行时文件，缺失返回 null；zip 增加 `background.<ext>`，与字体共存。
- 沿用现有 zip 大小上限 12MB；图片上限 4MB 单独判断。

- [ ] **Step 4: 运行存储与服务测试**

Run: `/home/tutu/flutter/bin/flutter test test/infra/theme_extension_store_test.dart test/application/theme_extensions_test.dart`
Expected: PASS。

- [ ] **Step 5: 更新其余 fake 并跑主题相关 UI 回归**

Run: `/home/tutu/flutter/bin/flutter test test/ui/theme_editor_page_test.dart test/ui/theme_pack_page_test.dart test/ui/settings_page_test.dart`
Expected: PASS。

- [ ] **Step 6: 提交**

```bash
git add lib/ports/theme_extensions.dart lib/application/usecases/theme_extensions.dart \
  lib/infra/theme/theme_extension_store.dart test/infra/theme_extension_store_test.dart \
  test/application/theme_extensions_test.dart test/ui/theme_editor_page_test.dart \
  test/ui/theme_pack_page_test.dart test/ui/settings_page_test.dart
git commit -m "feat(theme): store and export background images with theme packs"
```

---

### Task 7: 平台图片选择通道

**Files:**
- Modify: `lib/ports/device_bridge.dart`
- Modify: `lib/infra/device/android_device_bridge.dart`
- Modify: `lib/infra/device/unsupported_device_bridge.dart`
- Modify: `test/ui/fake_device_bridge.dart`
- Create: `test/ui/device_bridge_test.dart`
- Modify: `android/app/src/main/kotlin/com/tuxjie/flowledger/MainActivity.kt`

**Interfaces:**
- Produces: `Future<Uint8List?> pickBackgroundImage()`：取消或平台不支持返回 null；Android 读取上限 4MB；失败抛平台错误。
- Consumes: 现有 `MethodChannel('flowledger/capture')` 与 `ACTION_OPEN_DOCUMENT` 模式。

- [ ] **Step 1: 写失败测试**

在 `test/ui/fake_device_bridge.dart` 增加：

```dart
Uint8List? pickedBackgroundImage;
int pickBackgroundImageCount = 0;

@override
Future<Uint8List?> pickBackgroundImage() async {
  pickBackgroundImageCount++;
  return pickedBackgroundImage;
}
```

新建 `test/ui/device_bridge_test.dart`：

```dart
test('假设备端口返回注入的背景图字节', () async {
  final device = FakeDeviceBridge()..pickedBackgroundImage = onePixelPng;
  expect(await device.pickBackgroundImage(), onePixelPng);
  expect(device.pickBackgroundImageCount, 1);
});

test('不支持的平台返回 null', () async {
  expect(await UnsupportedDeviceBridge().pickBackgroundImage(), isNull);
});
```

- [ ] **Step 2: 运行测试，确认失败**

Run: `/home/tutu/flutter/bin/flutter test test/ui/device_bridge_test.dart`
Expected: FAIL，`pickBackgroundImage` 未定义。

- [ ] **Step 3: 实现端口与 Android 通道**

Dart：

- `DeviceBridge` 增加 `Future<Uint8List?> pickBackgroundImage();`。
- `AndroidDeviceBridge`：`_captureChannel.invokeMethod<Uint8List>('pickBackgroundImage')`。
- `UnsupportedDeviceBridge`：`async => null`。

Kotlin（`MainActivity.kt`）：

- 增加 `private var pendingBackgroundResult: MethodChannel.Result? = null`。
- `"pickBackgroundImage" -> pickBackgroundImage(result)`。
- `pickBackgroundImage` 复用 `pickThemePack` 结构：busy 检查、`ACTION_OPEN_DOCUMENT`、`addCategory(CATEGORY_OPENABLE)`、`type = "image/*"`、`putExtra(EXTRA_MIME_TYPES, arrayOf("image/png", "image/jpeg", "image/webp"))`、`startActivityForResult(intent, PICK_BACKGROUND_REQUEST)`。
- `onActivityResult` 增加 `PICK_BACKGROUND_REQUEST -> finishPickBackgroundImage(...)`。
- `finishPickBackgroundImage`：读取字节，超过 `MAX_BACKGROUND_BYTES = 4 * 1024 * 1024` 抛「背景图超过 4MB」；成功 `result.success(bytes)`；失败记 `capture.theme_background_pick_failed` 并 `result.error("pick_failed", ...)`。
- 常量：`PICK_BACKGROUND_REQUEST = 1006`、`MAX_BACKGROUND_BYTES = 4 * 1024 * 1024`。

- [ ] **Step 4: 运行 Dart 侧测试与静态检查**

Run: `/home/tutu/flutter/bin/flutter test test/ui/device_bridge_test.dart && /home/tutu/flutter/bin/flutter analyze lib/ports lib/infra/device test/ui/fake_device_bridge.dart test/ui/device_bridge_test.dart`
Expected: PASS；Android 编译由 Task 11 的回归覆盖。

- [ ] **Step 5: 提交**

```bash
git add lib/ports/device_bridge.dart lib/infra/device/android_device_bridge.dart \
  lib/infra/device/unsupported_device_bridge.dart test/ui/fake_device_bridge.dart \
  test/ui/device_bridge_test.dart \
  android/app/src/main/kotlin/com/tuxjie/flowledger/MainActivity.kt
git commit -m "feat(theme): add background image picker channel"
```

---

### Task 8: 背景图运行时渲染与全局背景

**Files:**
- Modify: `lib/ui/theme/ledger_theme.dart`
- Modify: `lib/ui/widgets/ledger_backdrop.dart`
- Modify: `lib/ui/pages/home_page.dart`
- Modify: `lib/ui/pages/theme_pack_page.dart`
- Modify: `lib/app/app.dart`
- Test: `test/ui/background_image_test.dart`

**Interfaces:**
- Consumes: Task 1 的背景图 token；Task 6 的 `ThemeExtensionService.backgroundPathOf`。
- Produces:
  - `LedgerMotif` 增加 `String? imagePath`、`Uint8List? imageBytes`、`ThemeImageFit imageFit`、`double imageOpacity`、`Color? scrim`、`double scrimOpacity`；`bool get hasImage`。
  - `buildLedgerThemeWithBackground(Brightness brightness, ThemeTokens? tokens, String? fontFamily, {String? backgroundImagePath, Uint8List? backgroundImageBytes})`；`buildLedgerTheme` 的现有位置参数保持不变。
  - 有图时 `scaffoldBackgroundColor == Colors.transparent`。
  - `LedgerBackdrop` 有图时只画图片 + 遮罩，key 为 `ledger-backdrop-image`；文件缺失回落到渐变/表面色。
  - `app.dart` 在 `MaterialApp.builder` 中包一层 `LedgerBackdrop`；首页有图时不再自己包。

- [ ] **Step 1: 写失败测试**

`test/ui/background_image_test.dart`：

```dart
testWidgets('有背景图时 motif 暴露图片、scaffold 透明并渲染图片层', (tester) async {
  final tokens = parseThemeTokens('''
{
  "schema": 2, "id": "bg", "name": "图", "version": 1,
  "light": {"seed": "#123E35"},
  "background": {"image": "background.png", "imageFit": "contain", "imageOpacity": 0.8, "scrim": "#101820", "scrimOpacity": 0.3}
}
''');
  final theme = buildLedgerThemeWithBackground(Brightness.light, tokens, null, backgroundImageBytes: onePixelPng);
  expect(theme.scaffoldBackgroundColor, Colors.transparent);

  await tester.pumpWidget(MaterialApp(
    theme: theme,
    home: const Scaffold(body: LedgerBackdrop(child: Text('内容'))),
  ));
  await tester.pumpAndSettle();

  expect(find.byKey(const ValueKey('ledger-backdrop-image')), findsOneWidget);
  expect(find.text('内容'), findsOneWidget);
  final image = tester.widget<Image>(find.byKey(const ValueKey('ledger-backdrop-image')));
  expect(image.fit, BoxFit.contain);
  expect(
    tester.widget<Opacity>(find.byKey(const ValueKey('ledger-backdrop-image-opacity'))).opacity,
    0.8,
  );
});

testWidgets('背景图缺失时回落到渐变且不崩溃', (tester) async {
  final theme = buildLedgerTheme(
    Brightness.light,
    parseThemeTokens('''{
      "schema": 2, "id": "bg2", "name": "图", "version": 1,
      "light": {"seed": "#123E35"},
      "background": {"image": "background.png", "color": "#112233", "accent": "#445566"}
    }'''),
    null,
    backgroundImagePath: '/definitely/missing/background.png',
  );
  await tester.pumpWidget(MaterialApp(
    theme: theme,
    home: const Scaffold(body: LedgerBackdrop(child: Text('回退'))),
  ));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('ledger-backdrop')), findsOneWidget);
  expect(find.text('回退'), findsOneWidget);
});

testWidgets('没有背景图时不改变现有背景行为', (tester) async {
  final theme = buildLedgerTheme();
  expect(theme.scaffoldBackgroundColor, isNot(Colors.transparent));
});
```

测试文件 import：`package:flutter/material.dart`、`package:flutter_test/flutter_test.dart`、`package:flowledger/domain/theme/theme_tokens.dart`、`package:flowledger/ui/theme/ledger_theme.dart`、`package:flowledger/ui/widgets/ledger_backdrop.dart`、`../fixtures/test_images.dart`。文件与图片路径的测试用 `tester.runAsync` 或临时目录创建真实文件。

- [ ] **Step 2: 运行测试，确认失败**

Run: `/home/tutu/flutter/bin/flutter test test/ui/background_image_test.dart`
Expected: FAIL，`backgroundImageBytes` 参数与 `ledger-backdrop-image` 不存在。

- [ ] **Step 3: 实现背景层与接线**

实现要点：

- `LedgerMotif.from(background, {String? imagePath, Uint8List? imageBytes})` 或新增构造工厂；`buildLedgerTheme` 把参数传进去。
- `scaffoldBackgroundColor`：有图时 `Colors.transparent`；否则保持 `tokens?.background?.color == null ? colors.surface : Color(...)`。
- `LedgerBackdrop`：
  - `hasImage` 时返回 `Stack`：`Positioned.fill(RepaintBoundary(Opacity(key: 'ledger-backdrop-image-opacity', opacity: imageOpacity, child: Image...)))` + 遮罩 `Container(color: (scrim ?? Theme.of(context).colorScheme.surface).withValues(alpha: scrimOpacity))` + child。
  - 图片源：`imageBytes != null` 用 `Image.memory`，否则 `Image.file(File(imagePath))`；`fit` 用 `imageFit` 映射；`errorBuilder` 返回 `_CustomBackdropPainter` 的渐变。
  - 没有图片时保持现有 motif / 自定义渐变路径与 key `ledger-backdrop`。
- `app.dart`：
  - State 增加 `String? _backgroundPath`；`_load` 成功后 `_backgroundPath = data.themePacks?.backgroundPathOf(data.uiPrefs.themeId)`；`_changeThemePack` 同步更新。
  - `buildLedgerTheme(..., backgroundImagePath: _backgroundPath)` 两处。
  - `MaterialApp.builder`：`if (!context.ledgerMotif.hasImage) return child ?? const SizedBox.shrink(); return LedgerBackdrop(child: child ?? const SizedBox.shrink());`。
- `home_page.dart`：`final hasImage = context.ledgerMotif.hasImage;`，`hasImage ? content : LedgerBackdrop(child: content)`，避免双重绘制。
- `theme_pack_page.dart` 预览：`buildLedgerTheme(brightness, tokens, fontFamily, backgroundImagePath: entry?.backgroundPath)`，并在预览 pane 保存 image fit/opacity 的 token 生效。
- 全局背景会让所有路由透出当前主题图片；主题包页与编辑器的 `Scaffold` 显式设置 `backgroundColor: Theme.of(context).colorScheme.surface`，避免设置页被背景图穿透，草稿背景只在预览卡里出现。

- [ ] **Step 4: 运行背景测试与现有主题回归**

Run: `/home/tutu/flutter/bin/flutter test test/ui/background_image_test.dart test/ui/deep_whale_theme_test.dart test/ui/ios_theme_test.dart test/ui/theme_pack_page_test.dart`
Expected: PASS。

- [ ] **Step 5: 提交**

```bash
git add lib/ui/theme/ledger_theme.dart lib/ui/widgets/ledger_backdrop.dart \
  lib/ui/pages/home_page.dart lib/ui/pages/theme_pack_page.dart lib/app/app.dart \
  test/ui/background_image_test.dart
git commit -m "feat(theme): render imported background image across the app"
```

---

### Task 9: 编辑器背景图与自动取色

**Files:**
- Create: `lib/ui/theme/image_palette_io.dart`
- Modify: `lib/ui/pages/theme_editor_page.dart`
- Modify: `lib/ui/pages/theme_pack_page.dart`
- Test: `test/ui/theme_editor_background_test.dart`

**Interfaces:**
- Produces:
  - `Future<List<int>> imagePaletteFromBytes(Uint8List bytes)`：解码失败返回空列表；成功返回 `dominantImageColors` 的结果。
  - `ThemeEditorPage` 构造增加 `required DeviceBridge device`。
- Consumes: Task 2 的 `backgroundResourceName` / `dominantImageColors`；Task 6 的 `ThemeExtensionService.importTheme` / `backgroundPathOf`；Task 7 的 `pickBackgroundImage`。

- [ ] **Step 1: 写失败测试**

`test/ui/theme_editor_background_test.dart`：

```dart
testWidgets('选择图片后出现候选色，保存时把图片字节交给主题服务', (tester) async {
  final repository = RecordingThemeRepository();
  final service = ThemeExtensionService(store: repository);
  await service.load();
  final device = FakeDeviceBridge()..pickedBackgroundImage = onePixelPng;

  await tester.pumpWidget(MaterialApp(
    theme: buildLedgerTheme(),
    home: ThemePackPage(
      service: service,
      device: device,
      onSelected: (_) async => true,
    ),
  ));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('theme-pack-custom')));
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(const ValueKey('theme-editor-background-pick')));
  await tester.pumpAndSettle();

  expect(device.pickBackgroundImageCount, 1);
  expect(find.byKey(const ValueKey('theme-editor-background-palette')), findsOneWidget);
  expect(find.byKey(const ValueKey('theme-editor-background-swatch-0')), findsOneWidget);

  await tester.tap(find.byKey(const ValueKey('theme-editor-save')));
  await tester.pumpAndSettle();

  expect(repository.backgroundImage, onePixelPng);
  final tokens = parseThemeTokens(repository.importedText!);
  expect(tokens.background!.image, 'background.png');
});

testWidgets('清除背景图后保存不再携带图片', (tester) async {
  final repository = RecordingThemeRepository();
  final service = ThemeExtensionService(store: repository);
  await service.load();
  final device = FakeDeviceBridge()..pickedBackgroundImage = onePixelPng;

  await tester.pumpWidget(MaterialApp(
    theme: buildLedgerTheme(),
    home: ThemePackPage(service: service, device: device, onSelected: (_) async => true),
  ));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('theme-pack-custom')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('theme-editor-background-pick')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('theme-editor-background-clear')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('theme-editor-save')));
  await tester.pumpAndSettle();

  expect(repository.backgroundImage, isNull);
  expect(parseThemeTokens(repository.importedText!).background?.image, isNull);
});
```

该测试文件需要的 import：`dart:convert`、`dart:typed_data`、`package:flutter/material.dart`、`package:flutter_test/flutter_test.dart`、`package:flowledger/application/usecases/theme_extensions.dart`、`package:flowledger/domain/theme/theme_tokens.dart`、`package:flowledger/ports/theme_extensions.dart`、`package:flowledger/ui/pages/theme_pack_page.dart`、`package:flowledger/ui/theme/ledger_theme.dart`、`../fixtures/test_images.dart`、`fake_device_bridge.dart`。

`RecordingThemeRepository` 放在该测试文件，字段 `String? importedText`、`Uint8List? backgroundImage`；`importTheme(text, {backgroundImage})` 记录两者并返回 `ThemeImport(catalog: catalog, id: parseThemeTokens(text).id)`；其余端口方法返回空目录/空结果。

- [ ] **Step 2: 运行测试，确认失败**

Run: `/home/tutu/flutter/bin/flutter test test/ui/theme_editor_background_test.dart`
Expected: FAIL，编辑器没有图片入口，`ThemeEditorPage` 缺少 `device`。

- [ ] **Step 3: 实现解码、取色与编辑器**

实现要点：

- `image_palette_io.dart`：
  ```dart
  Future<List<int>> imagePaletteFromBytes(Uint8List bytes) async {
    try {
      final codec = await ui.instantiateImageCodec(bytes, targetWidth: 96);
      final frame = await codec.getNextFrame();
      final data = await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
      final width = frame.image.width;
      final height = frame.image.height;
      final colors = data == null
          ? const <int>[]
          : dominantImageColors(data.buffer.asUint8List(), width: width, height: height);
      frame.image.dispose();
      return colors;
    } on Object {
      return const [];
    }
  }
  ```
- `ThemeEditorPage`：
  - 构造增加 `required this.device`；`ThemePackPage._openEditor` 传入 `widget.device`；测试里的直接构造补 `FakeDeviceBridge()`。
  - State 增加 `Uint8List? _backgroundBytes`、`String? _backgroundPath`（当前主题已有图的路径）、`List<int> _paletteCandidates = const []`。
  - 背景卡：缩略图区（有字节用 `Image.memory`，只有路径用 `Image.file`，否则占位）、`选择图片` / `更换图片` / `清除` 按钮、候选色块列表、`imageFit` 下拉、`imageOpacity` / `scrimOpacity` 滑块、`scrim` 颜色选择。
  - 选图：`device.pickBackgroundImage()` → 校验 `backgroundResourceName` 与 4MB → 写入 `_backgroundBytes` 与草稿 `background.image` → `imagePaletteFromBytes` → 有候选时自动应用第一个；候选为空时提示「这张图取不到主色，仍可使用背景图」并保留图片。
  - `_applyImageSeed(int color)`：`_draft.copyWith(light: ThemePalette(seed: color), dark: ThemePalette(seed: color))`；界面提示「已按图片主色重设配色，原有逐项颜色被清空」。
  - 清除：`_backgroundBytes = null`、`_backgroundPath = null`、`background.copyWith(clearImage: true)`。
  - 保存：`service.importTheme(jsonEncode(themeTokensToJson(tokens)), backgroundImage: _backgroundBytes)`。
  - 预览：`buildLedgerTheme(brightness, tokens, null, backgroundImageBytes: _backgroundBytes, backgroundImagePath: _backgroundBytes == null ? _backgroundPath : null)`。
  - Key：`theme-editor-background-pick`、`theme-editor-background-clear`、`theme-editor-background-palette`、`theme-editor-background-swatch-$index`、`theme-editor-background-fit`、`theme-editor-background-opacity`、`theme-editor-background-scrim-opacity`。

- [ ] **Step 4: 运行测试**

Run: `/home/tutu/flutter/bin/flutter test test/ui/theme_editor_background_test.dart test/ui/theme_editor_page_test.dart`
Expected: PASS。

- [ ] **Step 5: 提交**

```bash
git add lib/ui/theme/image_palette_io.dart lib/ui/pages/theme_editor_page.dart \
  lib/ui/pages/theme_pack_page.dart test/ui/theme_editor_background_test.dart \
  test/ui/theme_editor_page_test.dart
git commit -m "feat(theme): import background image and derive palette in editor"
```

---

### Task 10: 逐组件设置页与编辑器入口

**Files:**
- Create: `lib/ui/widgets/settings_control_rows.dart`
- Create: `lib/ui/pages/component_style_page.dart`
- Modify: `lib/ui/pages/theme_editor_page.dart`
- Test: `test/ui/component_style_page_test.dart`
- Test: `test/ui/theme_editor_page_test.dart`

**Interfaces:**
- Produces:
  - `SliderRow({required String label, required double value, required double min, required double max, required int divisions, required ValueChanged<double> onChanged, String Function(double)? format, VoidCallback? onReset, bool following = false})`。
  - `DropdownRow<T>({required String label, required T value, required Map<T, String> items, required ValueChanged<T> onChanged, VoidCallback? onReset, bool following = false})`。
  - `WeightDropdown({required String label, required int value, required ValueChanged<int> onChanged, VoidCallback? onReset, bool following = false})`。
  - `ComponentStylePage({required ThemeComponentKind kind, required ThemeComponentStyle style, required ThemeTokens tokens, required bool dark})`，通过 `Navigator.pop<ThemeComponentStyle?>(...)` 返回新样式；null 表示取消。
- Consumes: Task 1 的模型；Task 3 的 `buildLedgerTheme`；现有 `ColorField`。

- [ ] **Step 1: 写失败测试**

`test/ui/component_style_page_test.dart`：

```dart
testWidgets('卡片设置页修改圆角并清除单项覆盖', (tester) async {
  final tokens = parseThemeTokens('''
{
  "schema": 2, "id": "draft", "name": "草稿", "version": 1,
  "light": {"seed": "#123E35"},
  "componentStyles": {"light": {"card": {"radius": 22, "opacity": 0.8}}}
}
''');
  ThemeComponentStyle? result;
  await tester.pumpWidget(MaterialApp(
    theme: buildLedgerTheme(Brightness.light, tokens),
    home: Builder(
      builder: (context) => TextButton(
        onPressed: () async {
          result = await Navigator.of(context).push<ThemeComponentStyle?>(
            MaterialPageRoute(
              builder: (_) => ComponentStylePage(
                kind: ThemeComponentKind.card,
                style: tokens.lightComponentStyles[ThemeComponentKind.card]!,
                tokens: tokens,
                dark: false,
              ),
            ),
          );
        },
        child: const Text('打开'),
      ),
    ),
  ));
  await tester.tap(find.text('打开'));
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(const ValueKey('component-style-reset-card-radius')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('component-style-done')));
  await tester.pumpAndSettle();

  expect(result!.radius, isNull);
  expect(result!.opacity, 0.8);
});
```

在 `test/ui/theme_editor_page_test.dart` 追加：

```dart
testWidgets('组件样式入口保存到主题包的对应亮度', (tester) async {
  final repository = _FakeRepository();
  final service = ThemeExtensionService(store: repository);
  await service.load();

  await tester.pumpWidget(MaterialApp(
    theme: buildLedgerTheme(),
    home: ThemePackPage(
      service: service,
      device: FakeDeviceBridge(),
      onSelected: (_) async => true,
    ),
  ));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('theme-pack-custom')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('theme-editor-component-card')));
  await tester.pumpAndSettle();

  await tester.drag(
    find.byKey(const ValueKey('component-style-card-opacity')),
    const Offset(-60, 0),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('component-style-done')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('theme-editor-save')));
  await tester.pumpAndSettle();

  final tokens = parseThemeTokens(repository.importedText!);
  expect(tokens.lightComponentStyles[ThemeComponentKind.card]!.opacity, isNotNull);
  expect(tokens.darkComponentStyles[ThemeComponentKind.card], isNull);
});
```

- [ ] **Step 2: 运行测试，确认失败**

Run: `/home/tutu/flutter/bin/flutter test test/ui/component_style_page_test.dart`
Expected: FAIL，页面不存在。

- [ ] **Step 3: 抽出共用控制行并实现设置页**

实现要点：

- 把 `theme_editor_page.dart` 里的私有 `_SliderRow`、`_DropdownRow`、`_WeightDropdown` 移到 `settings_control_rows.dart`，改成公开类；支持 `onReset` 与 `following`（显示「跟随主题」小标签与重置按钮）。`theme_editor_page.dart` 改为 import 新文件并删除私有类。
- `ComponentStylePage`：
  - `StatefulWidget`，本地 `_draft = widget.style`。
  - 顶部预览：`Theme(data: buildLedgerTheme(widget.dark ? Brightness.dark : Brightness.light, widget.tokens.replaceComponentStyle(widget.kind, _draft, dark: widget.dark)), child: _Preview(kind))`。
  - 字段按组件 id 生成（上表）；每行 `following = 对应字段为 null`，`value` 用「当前覆盖 ?? 全局/内置默认」；`onChanged` 写入 `copyWith`，`onReset` 用 `copyWith(clear: {'字段名'})`。
  - 跟随状态的显示值：圆角取 `context.ledgerShapes`、颜色取 `Theme.of(context).colorScheme`、按钮尺寸取 `tokens.components`，其余用 spec 默认值（appBar 56、chip 12、input 12、dialog 24、sheet 28、money 34、opacity 1、blur 0）。滑块未改动前不写覆盖。
  - 文案：颜色/滑块/下拉的 label 用设计文档字段中文名；底部 `TextButton`「恢复此组件默认」清空全部字段；底部 `FilledButton`「完成」`Navigator.pop(_draft)`。
  - Key：`component-style-done`、`component-style-reset`、`component-style-reset-<kind>-<field>`、`component-style-<kind>-<field>`。
- `theme_editor_page.dart`：
  - 「组件」卡保留布局项，标题改为「布局与控件」。
  - 新增「组件样式」`_SectionCard`：10 个 `ListTile`，key `theme-editor-component-<kind>`，副标题显示当前亮度覆盖项数或「跟随主题」。
  - 点击 push `ComponentStylePage`，返回值用 `_draft.replaceComponentStyle(kind, style, dark: _previewBrightness == Brightness.dark)` 写回（跟随 `_previewBrightness`）。
  - 列表显示当前亮度的覆盖数；切换预览亮度后 `setState` 刷新。

- [ ] **Step 4: 运行测试与编辑器回归**

Run: `/home/tutu/flutter/bin/flutter test test/ui/component_style_page_test.dart test/ui/theme_editor_page_test.dart test/ui/theme_editor_background_test.dart`
Expected: PASS。

- [ ] **Step 5: 提交**

```bash
git add lib/ui/widgets/settings_control_rows.dart lib/ui/pages/component_style_page.dart \
  lib/ui/pages/theme_editor_page.dart test/ui/component_style_page_test.dart \
  test/ui/theme_editor_page_test.dart
git commit -m "feat(theme): add per-component style editor"
```

---

### Task 11: 端到端所见即所得与全量回归

**Files:**
- Test: `test/ui/theme_pack_wysiwyg_test.dart`
- Modify: any test broken by constructor or signature changes.

**Interfaces:**
- Consumes: all previous tasks.

- [ ] **Step 1: 写集成测试**

`test/ui/theme_pack_wysiwyg_test.dart`：

```dart
test('导出再导入后 token、组件样式与背景图一致', () async {
  final root = await Directory.systemTemp.createTemp('theme-wysiwyg');
  addTearDown(() => root.delete(recursive: true));

  final source = ThemeExtensionStore(
    directory: Directory('${root.path}/source'),
    bundle: _MemoryBundle(const {}),
    builtinAssets: const [],
  );
  const text = '''
{
  "schema": 2, "id": "wysiwyg", "name": "所见即所得", "version": 1,
  "light": {"seed": "#123E35"},
  "dark": {"seed": "#9BD4BD"},
  "componentStyles": {
    "light": {"card": {"radius": 30, "opacity": 0.7}, "money": {"fontSize": 40}},
    "dark": {"card": {"radius": 22}, "money": {"fontSize": 38}}
  },
  "background": {"image": "background.png", "imageFit": "contain", "scrimOpacity": 0.3}
}
''';
  expect((await source.importTheme(text, backgroundImage: pngHeader())).error, isNull);
  final exported = await source.exportFile('wysiwyg', '${root.path}/export');
  expect(exported, isNotNull);

  final target = ThemeExtensionStore(
    directory: Directory('${root.path}/target'),
    bundle: _MemoryBundle(const {}),
    builtinAssets: const [],
  );
  expect((await target.importPack(File(exported!).readAsBytesSync())).error, isNull);

  final entry = (await target.load()).entries.single;
  final tokens = entry.tokens!;
  expect(tokens.lightComponentStyles[ThemeComponentKind.card]!.radius, 30);
  expect(tokens.darkComponentStyles[ThemeComponentKind.card]!.radius, 22);
  expect(tokens.background!.imageFit, ThemeImageFit.contain);
  expect(entry.backgroundPath, isNotNull);
  expect(File(entry.backgroundPath!).existsSync(), isTrue);

  final light = buildLedgerThemeWithBackground(Brightness.light, tokens, null, backgroundImagePath: entry.backgroundPath);
  final dark = buildLedgerThemeWithBackground(Brightness.dark, tokens, null, backgroundImagePath: entry.backgroundPath);
  expect((light.cardTheme.shape! as RoundedRectangleBorder).borderRadius, BorderRadius.circular(30));
  expect((dark.cardTheme.shape! as RoundedRectangleBorder).borderRadius, BorderRadius.circular(22));
  expect(light.scaffoldBackgroundColor, Colors.transparent);
});
```

- [ ] **Step 2: 运行集成测试**

Run: `/home/tutu/flutter/bin/flutter test test/ui/theme_pack_wysiwyg_test.dart`
Expected: PASS。

- [ ] **Step 3: 全量测试与静态检查**

Run: `/home/tutu/flutter/bin/flutter test`
Expected: PASS。

Run: `/home/tutu/flutter/bin/flutter analyze`
Expected: No issues found。

- [ ] **Step 4: 检查临时文件**

Run: `git status --short`
Expected: 只出现本任务与前面任务的预期文件；不出现测试生成的日志或图片。若有，删除后再提交。

- [ ] **Step 5: 提交**

```bash
git add test/ui/theme_pack_wysiwyg_test.dart
git commit -m "test(theme): cover theme pack background and component wysiwyg"
```
