# 背景图与逐组件样式 · 设计

- 日期：2026-11-18
- 状态：待评审
- 关联：`docs/content-channel/2026-11-15-theme-packs.md`、`lib/domain/theme/theme_tokens.dart`、`lib/ui/theme/ledger_theme.dart`、`lib/ui/pages/theme_editor_page.dart`

## 1. 目标与已定选择

两条需求：

1. 主题背景支持导入图片，并从图片自动生成主题色。
2. 每个组件的配置支持独立配置，像「记一笔加号」那样各自有设置入口。

已经定下的方向：

- **组件配置写进主题包**（方案 B）。主题包是唯一事实来源，导出、导入、预览、应用看到的是同一份配置。
- **背景图运行时只存本机**（方案 C）：图片落在应用私有目录，不依赖网络。
- **主题包确保所见即所得**。这是最高优先级：为了让分享出去的主题包在另一台设备上还原背景图，导出 zip 时把背景图一起打包，导入时解出到本机私有目录。C 的「只存本机」指运行时不从网络取图，不指图片不能随包分享。

## 2. 非目标

- 不做在线主题市场、账号、云同步。
- 不做图片裁剪、滤镜、重新编码；只接受原图并等比铺满。
- 不把「记一笔加号」迁进主题包。它涉及拖动位置与按屏幕摆放，继续由 `FabSettings` 管理；本设计只保证它的颜色/尺寸默认值能被主题覆盖时不被破坏。
- 不做任意组件的新增、删除或排序；组件集合固定，只开放外观项。
- 不改账本、采集、解析与合并逻辑。

## 3. 现状与要动的地方

- 主题包 schema 1 是单个 JSON，≤32KB；可选 zip 里带 `theme.json` + 一个字体文件。
- `ThemeBackground` 只有 `motif`、`opacity`、`color`、`accent`，注释明确「主题不能携带图片」。
- 背景只在首页与预览里由 `LedgerBackdrop` 绘制；`scaffoldBackgroundColor` 由 `background.color` 决定。
- 组件外观目前大部分是全局一套：`ThemeComponents` 管骨架、控件风格、按钮尺寸；圆角在 `ThemeShape` 里按组件分项；间距、字体、效果仍是全局值。
- 真正独立的组件只有加号：`FabSettings` 存在 `ui_prefs.json`，页面是 `fab_settings_page.dart`。
- 图片选择没有现成通道；`DeviceBridge` 只有 `pickJsonFile`、`pickThemePack`。Android 侧用 `ACTION_OPEN_DOCUMENT`，新增一个 `image/*` 入口即可。解码用 Flutter 自带的 `dart:ui`，不新增依赖。

## 4. 主题包格式 v2

`schema` 升到 2；解析器同时接受 1 和 2，导出一律写 2。旧包没有新字段时按默认值处理。

### 4.1 `background` 扩展

```json
"background": {
  "motif": "none",
  "opacity": 0.9,
  "color": "#1A2431",
  "accent": "#2C3E55",
  "image": "background.jpg",
  "imageFit": "cover",
  "imageOpacity": 1.0,
  "scrim": "#101820",
  "scrimOpacity": 0.45
}
```

- `image`：固定为 `background.png` / `background.jpg` / `background.jpeg` / `background.webp`，不允许任意文件名与路径。
- `imageFit`：`cover`（默认）或 `contain`。
- `imageOpacity`：0~1，默认 1；整张图片的透明度。
- `scrim`：覆盖在图片上的遮罩色；缺省时用当前亮/暗调色板的 `surface`。
- `scrimOpacity`：0~1，默认 0.45；提高文字可读性。
- **有图时 `color` / `accent` / `motif` 只作为「图片缺失」时的回退**，不叠在图上。现有 `_CustomBackdropPainter` 与 `_DeepWhalePainter` 都画不透明底色，叠上去会把图片盖住；图片存在时直接跳过这两个 painter，只画图片 + 遮罩。
- 图片资源只存在于 zip 包内；JSON-only 导入若声明 `background.image`，整份拒绝并提示「带背景图的主题请导入 zip 主题包」。

### 4.2 `componentStyles`

新增顶层字段，**按亮/暗两套分别存**（主题本来就有两套调色板，组件颜色也必须分开；否则亮色下调深的卡片会跟着压到暗色界面）。两套都可选，但至少提供一套。

```json
"componentStyles": {
  "light": {
    "appBar": { "background": "#F6F3EC", "foreground": "#1F2A24", "opacity": 0.92, "height": 64 },
    "card": { "background": "#FFFDF7", "radius": 22, "opacity": 0.9, "blur": 0, "border": "#D8D1C2", "borderWidth": 1 },
    "button": { "background": "#2F5D4E", "foreground": "#FFFFFF", "radius": 14, "height": 52, "fontSize": 15 },
    "chip": { "background": "#E4EAE4", "foreground": "#24342C", "radius": 10 },
    "navigation": { "background": "#FFFDF7", "foreground": "#1F2A24", "opacity": 0.94, "blur": 20, "height": 78, "iconSize": 24 },
    "input": { "background": "#F1EDE3", "border": "#D8D1C2", "borderWidth": 1, "radius": 12, "opacity": 1 },
    "dialog": { "background": "#FFFDF7", "foreground": "#1F2A24", "radius": 24, "opacity": 0.98 },
    "sheet": { "background": "#FFFDF7", "radius": 28, "opacity": 1 },
    "listTile": { "background": "#FFFDF7", "foreground": "#1F2A24", "radius": 14, "opacity": 1 },
    "money": { "foreground": "#1F2A24", "fontSize": 36, "fontWeight": 800 }
  },
  "dark": {
    "appBar": { "background": "#0E141B", "foreground": "#F2F6F2", "opacity": 0.9, "height": 64 },
    "card": { "background": "#16202B", "radius": 22, "opacity": 0.82, "blur": 12, "border": "#33414F", "borderWidth": 1 },
    "button": { "background": "#7FD4B4", "foreground": "#06231B", "radius": 14, "height": 52, "fontSize": 15 },
    "chip": { "background": "#22303D", "foreground": "#CFE3DA", "radius": 10 },
    "navigation": { "background": "#101A24", "foreground": "#EAF3EE", "opacity": 0.86, "blur": 20, "height": 78, "iconSize": 24 },
    "input": { "background": "#1B2632", "border": "#3A4A58", "borderWidth": 1, "radius": 12, "opacity": 1 },
    "dialog": { "background": "#17222D", "foreground": "#EDF4F0", "radius": 24, "opacity": 0.96 },
    "sheet": { "background": "#141F29", "radius": 28, "opacity": 0.98 },
    "listTile": { "background": "#1A2530", "foreground": "#E6EFEA", "radius": 14, "opacity": 0.9 },
    "money": { "foreground": "#F2F6F2", "fontSize": 38, "fontWeight": 800 }
  }
}
```

只写用户改过的字段，其余跟随该亮度的主题全局值。

组件 id 固定为：`appBar`、`card`、`button`、`chip`、`navigation`、`input`、`dialog`、`sheet`、`listTile`、`money`。

每个组件允许的字段（**未知字段整份拒绝**，与现有主题包策略一致）。`blur` 只开放给已有毛玻璃实现路径的 `card` 与 `navigation`；`appBar` / `dialog` / `sheet` 冒然给真模糊需要替换全项目弹层调用点，本版不做，因此也不接受该字段：

| 组件 | 字段 |
|---|---|
| `appBar` | `background` `foreground` `opacity` `height` `fontSize` `fontWeight` |
| `card` | `background` `border` `borderWidth` `radius` `opacity` `blur` |
| `button` | `background` `foreground` `border` `borderWidth` `radius` `opacity` `height` `paddingX` `paddingY` `fontSize` `fontWeight` |
| `chip` | `background` `foreground` `border` `borderWidth` `radius` `opacity` `paddingX` `paddingY` `fontSize` |
| `navigation` | `background` `foreground` `opacity` `blur` `radius` `height` `iconSize` `fontSize` |
| `input` | `background` `border` `borderWidth` `radius` `opacity` `paddingX` `paddingY` |
| `dialog` | `background` `foreground` `border` `borderWidth` `radius` `opacity` `paddingX` `paddingY` |
| `sheet` | `background` `border` `borderWidth` `radius` `opacity` `paddingX` `paddingY` |
| `listTile` | `background` `foreground` `radius` `opacity` `paddingX` `paddingY` |
| `money` | `foreground` `fontSize` `fontWeight` |

`sheet` 不开放 `foreground`：`BottomSheetThemeData` 没有文字颜色入口，保留会变成「写了不生效」的字段；弹层正文继续跟随全局文字色。

取值校验：

- 颜色 `#RRGGBB`；`borderWidth` 0~8；`radius` 0~48；`opacity` 0.2~1；`blur` 0~40。
- `height` 24~120；`paddingX`/`paddingY` 0~48；`fontSize` 8~72；`fontWeight` 100~900 且为整百；`iconSize` 8~48。
- 未列出的字段即使值合法也拒绝，避免出现「写了但没生效」的配置。

### 4.3 兼容与校验

- `schema: 1`：`componentStyles` 缺省为空，`background.image` 不存在；行为与当前完全一致。
- `schema: 2`：允许新增字段。未知顶层字段、未知组件 id、未知组件字段整份拒绝。
- `themeTokensToJson` 输出 `schema: 2`；内置主题 JSON 暂不强制改写，仍以 1 加载。
- `ThemeTokens.schema` 改为 2，另增 `minSchema = 1`；解析范围 `1..2`。

## 5. 组件样式模型与应用

### 5.1 模型

`lib/domain/theme/theme_tokens.dart` 新增：

```dart
enum ThemeComponentKind {
  appBar, card, button, chip, navigation,
  input, dialog, sheet, listTile, money,
}

final class ThemeComponentStyle {
  final int? background;
  final int? foreground;
  final int? border;
  final double? borderWidth;
  final double? radius;
  final double? opacity;
  final double? blur;
  final double? height;
  final double? paddingX;
  final double? paddingY;
  final double? fontSize;
  final int? fontWeight;
  final double? iconSize;
  // 只做「给出即覆盖」；null 表示跟随主题。
}

final class ThemeTokens {
  // ...
  final Map<ThemeComponentKind, ThemeComponentStyle>? lightStyles;
  final Map<ThemeComponentKind, ThemeComponentStyle>? darkStyles;

  Map<ThemeComponentKind, ThemeComponentStyle> stylesFor(Brightness b) => ...
}
```

`ThemeComponents`、`ThemeShape`、`ThemeSpacing`、`ThemeTypography`、`ThemeEffects` 全部保留，作为全局基准。组件覆盖的优先级：

**当前亮度的组件级字段 > 全局 token > 内置默认**。

`componentStyles.light` 与 `componentStyles.dark` 分别对应明暗两套；`buildLedgerTheme(brightness, ...)` 只读对应的一套。

### 5.2 与现有全局组件项的关系

现有「组件」卡里的 `shell`、`pageTransitions`、`controlStyle`、`appBarCenterTitle` 是行为/布局项，不属于外观，**保留为独立的「布局与控件」卡**，不进 `componentStyles`。`appBarCenterTitle` 继续由 `ThemeComponents` 控制。

`ThemeComponents.buttonMinHeight` / `buttonPaddingX` / `buttonPaddingY` 与新的 `button.height` / `paddingX` / `paddingY` 表达同一件事，处理方式：

- 解析旧包时，旧的全局值照常作为 `button` 的缺省基准。
- 新的组件级字段一旦出现，**组件级优先**，旧字段被忽略。
- 编辑器只写新的 `button.height` / `paddingX` / `paddingY`；旧字段不再出现在编辑界面，只作为兼容读取。
- 其余组件不存在这种重复字段。

### 5.3 运行时映射

`buildLedgerTheme` 增加一个 `LedgerComponentStyles` ThemeExtension，保存每个组件的已解析值，供自定义控件读取；同时把能落到 Material 子主题的字段直接写进 `ThemeData`：

| 组件 | 落点 |
|---|---|
| `appBar` | `AppBarTheme`；首页 `_buildAppBar` 的 `toolbarHeight`、标题字号/字重 |
| `card` | `CardTheme` + `LedgerGlassCard` |
| `button` | `FilledButtonTheme`、`OutlinedButtonTheme`、`TextButtonTheme` |
| `chip` | `ChipTheme` |
| `navigation` | 首页底部托盘、`CupertinoTabBar`、`LedgerGlassSurface(navigation: true)` |
| `input` | `InputDecorationTheme` |
| `dialog` | `DialogTheme` |
| `sheet` | `BottomSheetThemeData` |
| `listTile` | `ListTileThemeData` |
| `money` | `ledgerMoneyStyle()` |

透明度与背景色统一按「最终颜色 = 颜色 × opacity」处理；`blur` 只在 `card` 与 `navigation` 上真正走 `BackdropFilter`，这两个组件 `opacity` 为 1 且 `blur` 为 0 时不加模糊层。`appBar` / `dialog` / `sheet` 不接受 `blur` 字段，避免出现「写了但没效果」的配置。

`LedgerGlassCard` 当前读全局 `LedgerEffects`/`LedgerShapes`。改为先取当前亮度的 `card` 组件样式：有 `background`/`opacity`/`blur`/`radius`/`border` 任一覆盖时按覆盖值渲染，其余字段继续跟随全局；没有任何覆盖时行为不变。

`money` 只影响 `ledgerMoneyStyle` 生成的金额文本，不影响普通正文。优先级固定为：

**调用点显式传参 > 组件 `money` 覆盖 > 全局字阶 > 内置默认**。

因此资产卡这类深色面板上显式指定 `color: onPrimary` 的金额不会被主题改坏；只有没传 `size` / `color` / `weight` 的金额文本才吃 `money` 覆盖。

### 5.4 编辑入口

主题编辑器保留「布局与控件」卡（骨架、转场、开关风格、顶栏标题居中），并在它下面新增「组件样式」列表：

- 10 行，每行显示组件名、当前亮度的覆盖项数或「跟随主题」、右侧箭头。
- 列表跟随编辑器顶部的亮/暗预览切换：在亮色下编辑写入 `componentStyles.light`，暗色下写入 `componentStyles.dark`。
- 点击进入新的 `ComponentStylePage`：顶部是该组件的实时预览，下面只出现该组件支持的字段。
- 每个字段都有「跟随主题」状态；用户改动后写入覆盖，旁边的重置按钮清除该项。页面底部提供「恢复此组件默认」。
- 所有改动先写进编辑器草稿，点「保存并应用」才生成主题包；与现有编辑器的保存语义一致。

## 6. 背景图管线

### 6.1 导入

- 主题编辑器「背景」卡新增：当前缩略图（无图时占位）、「选择图片」/「更换图片」、「清除」。
- 同卡出现四个可调项，全部可重置为默认：铺法 `imageFit`（覆盖/完整显示）、图片透明度 `imageOpacity`、遮罩色 `scrim`（可清空，清空时用调色板 `surface`）、遮罩浓度 `scrimOpacity`。遮罩是图片上保证文字可读的唯一手段，不能只允许手写 JSON。
- `DeviceBridge` 新增 `Future<Uint8List?> pickBackgroundImage()`；Android 用 `ACTION_OPEN_DOCUMENT`，`type = "image/*"`，读取上限 4MB；取消返回 null，桌面/iOS 桩返回 null。
- `ThemeEditorPage` 目前只拿到 `ThemeExtensionService`，需要由 `ThemePackPage` 额外注入 `DeviceBridge`（它已经持有）。
- Dart 侧按文件头判断格式：PNG、JPEG、WebP；其他格式提示「只支持 PNG / JPG / WebP」。
- 选图后立即解码出候选色并写入编辑器草稿；图片字节留在内存里用于预览，点保存时才落盘。

### 6.2 从图片取色

- 解码：`ui.instantiateImageCodec(bytes, targetWidth: 96)` → 取一帧 → `toByteData(rawRgba)`，然后释放 `ui.Image`。解码失败给出提示，不改动现有主题。
- 取色算法放在 `lib/domain/theme/image_palette.dart`，纯 Dart，只接收 RGBA 字节、宽高与候选数：
  - 跳过透明像素、接近纯白（三通道均 > 0.96）与接近纯黑（均 < 0.06）的像素，避免边框与留白抢主色。
  - 按每通道 5 bit 做直方图，按 `像素数 × (0.5 + 饱和度)` 排序。
  - 依次取与已选颜色 RGB 距离 ≥ 48 的桶，最多 5 个，桶内取平均色。
  - 没有可用颜色时回落到全部像素的平均色，再回落到当前种子色。
- 界面展示 5 个候选色块；第一个自动选中并应用到明暗两套调色板的 `seed`。
- **应用候选色时清空明暗两套调色板里的逐项颜色覆盖**，只保留 `seed`，否则旧的 `primary`/`surface` 会盖住新生成的配色。界面文案明确写出这一点；用户之后仍可逐项手调。
- 用户可以「重新取色」或继续手调种子色。

### 6.3 渲染

- `LedgerMotif` 扩展增加 `imagePath`、`imageBytes`、`imageFit`、`imageOpacity`、`scrim`、`scrimOpacity`。
- `buildLedgerTheme` 保持现有位置参数不变；新增同签名的伴生函数承载背景图参数（Dart 不允许可选位置参数与命名参数并存）：
  ```dart
  ThemeData buildLedgerThemeWithBackground(
    Brightness brightness,
    ThemeTokens? tokens,
    String? runtimeFontFamily, {
    String? backgroundImagePath,
    Uint8List? backgroundImageBytes,
  })
  ```
  路径给正式运行时，字节给编辑器实时预览；两者同时存在时字节优先。
- `LedgerBackdrop` 绘制顺序：有图片时只画图片（`Image.file` / `Image.memory`，`BoxFit` 按 token）→ 遮罩色 → 页面内容；`motif` 与自定义渐变被跳过，作为图片缺失时的回退。没有图片时才走原来的 motif / 渐变路径。图片读不到（文件被删、路径失效）时静默回落到渐变/表面色，并在诊断里记一次。
- 当存在背景图时，`scaffoldBackgroundColor` 设为透明，`MaterialApp.builder` 用 `LedgerBackdrop` 包住整个路由树，让所有页面都能看到背景；首页在检测到图片时不再自己再包一层，避免双重绘制与遮罩叠加。
- 没有背景图时保持现状：首页与预览用 `LedgerBackdrop` 画 motif/渐变，其他页面用 `surface`。
- 主题包预览、编辑器预览、实际应用共用同一个 `buildLedgerTheme` 和同一个背景路径解析，保证三者一致。

### 6.4 存储与分享

- 运行时资源：`<support>/themes/<id>_bg.<ext>`，写入用临时文件 + rename。
- 私有主题 JSON 里 `background.image` 固定写 `background.<ext>`（包内资源名），读取时按 id 映射到 `<id>_bg.<ext>`，因此主题包可改名分享、落在任意设备都能解析。
- 导出：有背景图时生成 zip，含 `theme.json`、可选字体、`background.<ext>`；背景文件缺失时导出失败并提示，不生成「缺图」的包。
- 导入 zip：按 token 声明找 `background.<ext>`，校验存在、≤4MB、magic 与扩展名一致；解出到 `<id>_bg.<ext>` 后再写 JSON，失败不留下半份主题。
- 删除主题时同时删除 `<id>_bg.*` 与字体文件。
- zip 内重名条目（`theme.json`、`background.*`、字体）视为损坏包，整份拒绝。
- 包上限保持 12MB；背景图上限 4MB，字体上限 8MB。

## 7. 错误与边界

| 情况 | 处理 |
|---|---|
| 图片超过 4MB、格式不支持、解码失败 | 提示原因，保留现有主题与背景 |
| JSON-only 包声明背景图 | 拒绝导入，提示用 zip |
| zip 缺背景图/字体、magic 不符、条目重名 | 整份拒绝，不落盘 |
| 背景文件运行时丢失 | 回落到渐变/表面色，不崩溃；诊断记一次 |
| 组件字段越界、未知组件或字段 | 整份拒绝，提示具体字段 |
| 导出时背景文件丢失 | 导出失败并提示，不静默丢图 |
| 旧的 schema 1 主题包 | 正常加载；`componentStyles` 为空，`background.image` 为 null |
| 主题包删除 | 删除 JSON、字体与背景图 |

## 8. 测试

- Domain：
  - schema 1/2 解析、v1 兼容、未知组件/字段/越界拒绝。
  - `componentStyles` 序列化后再解析保持一致；空覆盖不写进 JSON。
  - `background.image` 文件名白名单与 JSON-only 约束。
  - `image_palette`：纯色、双主色、全白/全黑回落、候选去重，固定输入得到固定输出。
- Infra：
  - zip 带背景图导入后文件存在、`ThemeEntry.backgroundPath` 正确。
  - 导出 zip 含 `background.*`；重新导入后 token 与图片一致。
  - 缺图、超限、magic 不符、重复条目被拒；删除主题清掉图片。
- UI：
  - 编辑器选图 → 出现候选色 → 应用候选清空颜色覆盖 → 保存时把图片字节交给服务。
  - `ComponentStylePage` 修改字段、重置单项、恢复默认；保存后主题包包含覆盖。
  - 每个组件覆盖至少一条断言：顶栏高度/颜色、卡片圆角/透明度、按钮、标签、导航、输入框、弹窗、底栏、列表项、金额。
  - 背景图在预览、首页、全局 `MaterialApp.builder` 下都能渲染；无图时现有行为不变。
- 边界：`lib/domain` 仍不 import Flutter；图片解码留在 UI 层，取色算法留在 domain。
- 回归：现有主题包、`FabSettings`、首页三套骨架（托盘/紧凑/iOS）测试全部通过。

## 9. 所见即所得的验收口径

1. 主题包预览、应用后的首页、应用后的其他页面使用同一份 token 与同一张背景图。
2. 导出再导入同一主题包，`ThemeTokens` 的每个字段与背景图一致。
3. 组件覆盖落到实际控件：改 `card.radius` 只影响卡片，改 `button.height` 只影响按钮，其余组件不变。
4. schema 1 主题包在 v2 代码下外观与当前完全一致。

## 10. 实施拆分（给计划的输入）

1. Domain：schema 2、`ThemeComponentStyle`、`componentStyles` 解析/序列化/校验、`background.image` 字段。
2. Domain：`image_palette.dart` 取色算法与测试。
3. UI 主题：`LedgerComponentStyles` 扩展、`buildLedgerTheme` 落 Material 子主题、`LedgerGlassCard` 读取卡片覆盖、导航托盘与金额文本接入。
4. UI 背景：`LedgerMotif` 图片字段、`LedgerBackdrop` 图片层、`app.dart` 全局背景与透明 Scaffold。
5. Infra/端口：`ThemeEntry.backgroundPath`、`importTheme`、背景图落盘/导出/删除、zip 校验。
6. 平台：`DeviceBridge.pickBackgroundImage()` 与 Android `image/*` 选择器。
7. 编辑器：背景图选择、候选色、自动应用到明暗 seed。
8. 编辑器：组件样式列表与 `ComponentStylePage`；共用控制行组件。
9. 测试与回归：上述 Domain/Infra/UI/边界用例，三套骨架与现有主题包回归。

## 11. 假设与委派

- **背景图随主题包分享**：这是「所见即所得」的必要条件；运行时仍只读本机私有目录。
- **组件样式分亮/暗两套**：主题本来就有两套调色板，组件颜色不能共用一套；编辑器跟随亮/暗预览切换写入对应一套。
- **加号不迁进主题包**：位置与可见性依赖设备屏幕，继续由 `FabSettings` 管理；组件列表不含 `fab`。
- **布局与控件项留在独立卡片**：`shell`、`pageTransitions`、`controlStyle`、`appBarCenterTitle` 不是外观覆盖，继续由 `ThemeComponents` 控制；旧按钮尺寸字段只读兼容，新组件级字段优先。
- **有背景图时图片优先**：`background.color` / `accent` / `motif` 只作为图片缺失时的回退，不叠在图上。
- **`blur` 只给 `card` 与 `navigation`**：其余组件不接受该字段，避免「写了没效果」。
- **`money` 调用点显式参数优先**：主题的金额样式只在调用点没传值时才生效，避免深色面板上的金额被改坏。
- **组件集合与字段按上表固定**，不开放布局/显隐/排序；「位置」只保留给加号。
- **取色算法不引第三方依赖**，用 `dart:ui` 解码 + 纯 Dart 直方图。
- **应用候选色会清空逐项颜色覆盖**，保证「从图片生成主题色」真的生效。
- **schema 升到 2 但仍接受 1**，内置主题文件暂不改写。
- **包上限维持 12MB**，背景图 4MB；不做压缩或重新编码。
- **界面文案与字段标签由实现者按现有 `settingsCaption` 风格补齐**。
