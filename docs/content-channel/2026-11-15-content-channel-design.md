# 内容通道设计：免费功能 + 付费外观

- 日期：2026-11-15
- 状态：待评审
- 关联计划：
  - `docs/content-channel/2026-11-15-theme-packs.md`
  - `docs/content-channel/2026-11-15-rule-pack-feed.md`

---

## 1. 背景与目标

产品定位是本地离线自动记账。自动记账能力本身是用户信任的基础，不参与付费；可变现的只有外观。目标不是做一个交易市场，而是建立一个**低维护成本、能随时间累积**的内容通道：

- 外观包可以外部创作、导入、分享，一次性付费，不做鉴权。
- 页面适配规则可以热更新，不依赖发版。
- 分发走静态文件，不引入服务端、账号、订单或遥测。

## 2. 已定决策

1. **自动记账永久免费。** 不做功能门控，不因为未付费降低采集、解析、合并能力。
2. **只卖外观。** 主题包一次性买断，价格区间 ¥6~18；可选年度“支持包”，只包含新主题，不锁功能。
3. **允许分享。** 主题包不加密、不签名、不做授权校验。付费文案是“持续更新 + 支持作者 + 省去自己找”，不承诺独占。
4. **不做账号、市场、抽成、订单系统。** 站外收款（爱发电 / Gumroad）交付文件；App 只负责导入。
5. **内容即数据。** 主题和页面适配都是 JSON（主题可再带一个字体文件），不引入脚本运行时，不允许内容包发起网络请求。
6. **静态分发。** 客户端从 CDN / Pages 拉一个 `index.json` 和若干包文件；只下载，不上传。
7. **完整性用 sha256，不用签名。** 目的只是防止下载损坏和半份写入，不承担防篡改或授权职责。
8. **网络可关闭。** 默认不联网；用户显式开启后才检查更新。

## 3. 主题包格式

文件：`themes/<id>.json`，schema 1，单文件上限 32 KB，未知字段整份拒绝。

需要自带字体的主题用 zip：根目录放 `theme.json`，再放一个由 `typography.fontFile` 指定的 `.ttf` / `.otf`。导入后 JSON 仍按 32 KB 校验，字体单独落到应用私有目录；字体上限 8 MB，整个包上限 12 MB。纯 JSON 主题继续兼容，没有字体时行为不变。

```json
{
  "schema": 1,
  "id": "ink-wash",
  "name": "水墨",
  "version": 1,
  "author": "tutu",
  "license": "CC-BY-NC-4.0",
  "light": {
    "seed": "#123E35",
    "surface": "#F4F6F2",
    "onSurface": "#17231F",
    "tertiary": "#9A681C",
    "error": "#B6543E"
  },
  "dark": {
    "seed": "#9BD4BD",
    "surface": "#111915",
    "onSurface": "#E2E9E4",
    "tertiary": "#E0B97E",
    "error": "#FFB4A5"
  },
  "shape": {
    "buttonRadius": 12,
    "cardRadius": 20,
    "dialogRadius": 24,
    "sheetRadius": 28,
    "inputRadius": 12,
    "tileRadius": 16,
    "chipRadius": 12,
    "navigationRadius": 28,
    "snackbarRadius": 14,
    "fabRadius": 28,
    "panelRadius": 24,
    "smallRadius": 6,
    "scale": 1.0
  },
  "typography": {
    "fontFamily": "Noto Sans SC",
    "fontFamilyFallback": ["sans-serif"],
    "titleWeight": 600,
    "bodyWeight": 400,
    "labelWeight": 600
  },
  "effects": {
    "surfaceOpacity": 1.0,
    "blurSigma": 0.0,
    "shadowOpacity": 0.0,
    "shadowBlur": 0.0,
    "shadowOffsetY": 0.0
  },
  "background": {
    "motif": "deep-whale",
    "opacity": 0.9
  },
  "brand": {
    "wechat": "#07C160",
    "alipay": "#1677FF",
    "jd": "#E1251B",
    "meituan": "#FFB300",
    "douyin": "#161823"
  },
  "textScale": 1.0
}
```

约束：

| 字段 | 规则 |
|---|---|
| `id` | `^[a-z0-9][a-z0-9._-]{0,63}$`，与页面适配文件一致 |
| `name` | 1~32 字符 |
| `version` | 1~100000 |
| `author` / `license` | 可省略，最长 64 字符 |
| `light` / `dark` | 至少提供一套；缺失的另一套回退内置调色板 |
| 调色板颜色 | 只接受 `#RRGGBB`，不接受 3 位、颜色名或 alpha |
| 调色板角色 | `seed` 必填；其余角色可选，覆盖 `ColorScheme` 同名字段 |
| `shape.*Radius` | 0~48 |
| `shape.scale` | 0.5~2.0，乘到所有圆角上 |
| `spacing.pagePadding` | 8~40 |
| `spacing.sectionGap` | 8~48 |
| `spacing.cardPadding` | 8~32 |
| `spacing.itemGap` | 4~28 |
| `spacing.scale` | 0.8~1.25，乘到上述间距并驱动 Material visualDensity |
| `typography.*Weight` | 100~900 的整百数 |
| `typography.fontFamily` | 可省略，最长 64 字符 |
| `typography.fontFamilyFallback` | 最多 4 项，每项 1~64 字符 |
| `typography.fontFile` | 可省略；包内 `.ttf` / `.otf` 文件名，不允许路径 |
| `typography.*Size` | 8~72；display / title / subtitle / body / caption / label 六个角色 |
| `components.appBarCenterTitle` | 布尔值 |
| `components.buttonMinHeight` | 32~72 |
| `components.buttonPaddingX` / `buttonPaddingY` | 8~40 / 6~28 |
| `components.pageTransitions` | `material` 或 `cupertino` |
| `components.controlStyle` | `material` 或 `cupertino` |
| `components.shell` | `ledger`（底部托盘）、`compact`（顶部页签）、`ios`（Cupertino 底栏）；shell 必须编译进应用 |
| `effects.surfaceOpacity` | 0.2~1.0 |
| `effects.blurSigma` / `shadowBlur` | 0~40 |
| `effects.shadowOpacity` | 0~1 |
| `effects.shadowOffsetY` | -20~20 |
| `effects.navigationSurfaceOpacity` | 0.2~1.0；只作用于底部导航栏，省略时继承全局值 |
| `effects.navigationBlurSigma` | 0~40；只作用于底部导航栏，省略时继承全局值 |
| `background.motif` | `none` 或 `deep-whale`；背景装饰必须编译进应用，主题不能携带图片或代码 |
| `background.opacity` | 0~1；背景装饰的整层透明度 |
| `brand.*` | 微信 / 支付宝 / 京东 / 美团 / 抖音的 `#RRGGBB` 覆盖，可省略 |
| `textScale` | 0.85~1.3 |

可选调色板角色：`primary`、`onPrimary`、`primaryContainer`、`onPrimaryContainer`、`secondary`、`onSecondary`、`secondaryContainer`、`onSecondaryContainer`、`tertiary`、`onTertiary`、`tertiaryContainer`、`onTertiaryContainer`、`error`、`onError`、`errorContainer`、`onErrorContainer`、`surface`、`onSurface`、`onSurfaceVariant`、`surfaceDim`、`surfaceBright`、`surfaceContainerLowest`、`surfaceContainerLow`、`surfaceContainer`、`surfaceContainerHigh`、`surfaceContainerHighest`、`outline`、`outlineVariant`、`inverseSurface`、`onInverseSurface`、`inversePrimary`、`shadow`、`scrim`。

效果说明：

- `surfaceOpacity` 让卡片、对话框、输入框、AppBar、bottom sheet 变成半透明。
- `blurSigma > 0` 时，首页资产卡和底栏托盘使用 `BackdropFilter` 做毛玻璃；普通 `Card` 不强制加模糊，避免一次性替换所有卡片。
- `navigationSurfaceOpacity` / `navigationBlurSigma` 只作用于底部导航栏，用来做“导航栏半透明、内容区不透明”，省略时继承全局效果。
- `shadowOpacity` / `shadowBlur` / `shadowOffsetY` 作用于毛玻璃表面；卡片同时使用 Material elevation 近似阴影。
- `background.motif` 在内容区铺一层编译进应用的装饰（目前是 `deep-whale`：深海渐变、蕾丝花边、鲸鱼娘剪影）；`ledger` 骨架下底部托盘同时出现蕾丝滚边。装饰只读取当前调色板，不加载外部图片。
- 默认值都是“关闭”，因此不传 token 时外观与当前像素一致。

默认外观（不选任何主题包）继续由 `buildLedgerTheme()` 的代码配色提供，保证与当前像素一致。主题包只做覆盖：以 `seed` 生成完整 `ColorScheme`，再用 `surface` / `onSurface` / `tertiary` / `error` 覆盖。

页面骨架（shell）由应用内置，主题只能选择，不能新增。`ledger` 是当前的底部托盘加中间记一笔；`compact` 把四个页签移到 AppBar 下方并改用浮动记一笔；`ios` 使用 Cupertino 底栏，记一笔收进 AppBar。

内置主题各对应一个 shell，并且都提供明暗两套调色板：

| shell | 内置主题 | 风格 |
|---|---|---|
| `ledger` | 纸白 · 托盘 | 暖纸色、大圆角、宽松间距、22 号标题 |
| `ledger` | DeepSeek 鲸鱼娘 · 深海女仆 | 深海蓝、半透明毛玻璃、蕾丝托盘、鲸鱼娘背景 |
| `compact` | 夜墨 · 顶栏 | 锐利圆角、紧凑间距、38 号金额、顶部页签 |
| `ios` | iOS 原生 · 底栏 | 系统蓝、17 号正文、Cupertino 控件与底栏 |

主题包可以携带字体文件，但只支持随包导入的 `.ttf` / `.otf`；不做网络字体、系统字体替换或按控件单独指定字体。字体注册使用主题 id 命名空间，避免不同主题互相覆盖；字体版权由主题作者与使用者负责，应用不内置或分发第三方字体。运行时字体不会卸载，同一主题 id 替换字体后需重启应用生效。

v1 不支持的项：逐组件任意样式、动画、布局改动。它们会把“内容即数据”变成“内容即代码”。

## 4. 页面适配包格式

沿用现有 `assets/pages/*.json` 的 schema，只增加一个传输字段：

```json
"match": {
  "package": "com.tencent.mm",
  "activityContains": [".remittance."],
  "ocrActivityContains": [".remittance."]
}
```

- `ocrActivityContains`：无障碍树为空的页面，按 Activity 子串触发截图 OCR。
- 内置 `page_rules.dart` 里的 OCR 列表保留为兜底；适配文件声明的项并入传输层，二者取并集。
- 不新增可执行字段。金额、方向、账户、时间等仍只允许声明式规则。

## 5. 分发格式

`index.json`：

```json
{
  "schema": 1,
  "revision": 3,
  "packs": [
    {
      "kind": "page",
      "id": "alipay.cashier",
      "version": 4,
      "minApiVersion": 1,
      "url": "packs/pages/alipay.cashier.json",
      "sha256": "…64 位十六进制…"
    },
    {
      "kind": "theme",
      "id": "ink-wash",
      "version": 2,
      "minApiVersion": 1,
      "url": "packs/themes/ink-wash.json",
      "sha256": "…"
    }
  ]
}
```

- `url` 相对 `index.json` 解析，必须是 https 且同源。
- `minApiVersion` 默认 1；客户端高于自身 `contentApiVersion` 的包直接跳过，避免旧客户端吃新 schema。
- 索引解析忽略未知字段，方便以后扩展；包文件仍严格拒绝未知字段。
- 已安装版本记录在 `<support>/content_feed_state.json`，只记录成功写入的版本。
- 下载失败、哈希不符、校验失败都不写盘、不推进版本。

## 6. 信任与隐私

- 主题包和规则包都可以被任意转发；这是明确接受的结果。
- 内容包没有网络能力，规则解析器也不执行内容里的代码。
- 检查更新只发送 GET：`index.json` 和包文件；不带账号、设备号、账本内容或统计参数。
- 页面样本继续由现有 `PageSample` 在本地收集，只在用户主动导出诊断时带出。

## 7. 非目标

- 不做 WebView / CSS 主题，不重写界面。
- 不内置或分发第三方字体；主题自带的字体只从用户导入的包读取。
- 不做账号、登录、授权凭证、恢复购买服务端。
- 不做创作者市场、审核后台、自动分账。
- 不做遥测、崩溃上报、自动上传页面样本。
- 不做 APK 自动更新；内容更新只覆盖规则与主题。

## 8. 成功指标

按季度看三个数：

1. **无需发版的适配数**：这个季度有多少页面/账单适配只通过规则包上线。
2. **自然新增用户**：商店与社区带来的新增，而不是靠版本更新提醒。
3. **付费外观购买数**：弱指标，只用来判断“支持型付费”是否成立，不作为主目标。

前两个在涨，说明通道在复利；只有第三个涨而前两个不涨，说明是短期销量，不是资产。
