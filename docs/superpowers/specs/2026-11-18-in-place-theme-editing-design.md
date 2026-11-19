# 就地主题编辑（捏合进入）· 设计

- 日期：2026-11-18
- 状态：待评审
- 前置：`2026-11-18-theme-background-and-component-styles-design.md`（组件样式与背景图管线，仍在实现中）
- 关联：`lib/domain/theme/theme_tokens.dart`、`lib/ui/theme/ledger_theme.dart`、`lib/app/app.dart`、`lib/ui/pages/home_page.dart`、`lib/ui/pages/theme_editor_page.dart`、`lib/ui/widgets/ledger_glass_card.dart`、`lib/ui/widgets/ledger_list_tile.dart`

## 1. 意图与为什么

现有主题编辑器是一套 360×580 的模拟场景：用户要先知道“卡片”“列表项”这些名字，才能找到要改的东西。普通用户不知道组件叫什么，也不知道改一个会影响哪里。

这次把编辑搬回真实页面：主壳上双指一捏进入编辑态，页面里每类可调区域都亮出来并带名称；用户点他看见的那块东西，底部拉出面板调背景图、背景色、毛玻璃，页面当场变；左右滑看四个页签里的效果；撤销/重做随时可用；左上取消整场还原，右上确认保存。

“同类”按组件类别算：点一张账户行，全应用所有账户行一起变，不是只改这一条。

## 2. 目标 / 非目标 / 反目标

目标：

- 主壳（流水 / 账户 / 报表 / 设置）双指捏合进入编辑态；设置页另给一个“自定义外观”入口，解决手势不可发现的问题。
- 编辑态里可调区域显示轮廓和类别标签；点中后底部面板出现，背景图、背景色、毛玻璃排在最前，其余字段收在“更多”。
- 所有改动实时套到真实页面；预览态用底部页签缩略图翻四个页签。
- 亮/暗两套默认同步：改一套时用默认算法推到另一套；第一次切到另一套后同步关闭，可以单独改。
- 本次会话内撤销/重做；取消不写盘，确认保存成“我的主题”并立即应用。
- 组件类别拆分：标题栏、总资产卡片、报表卡片、账户行、流水行、普通卡片独立成类；报表卡片和账户行不再共用 `card`。
- 组件背景图对可调的面状组件真正生效，不再出现“写了没效果”。

非目标：

- 不做在线主题市场、账号、云同步。
- 不做单实例覆盖；同类全局生效。
- 不做组件增删、排序、布局调整。
- 不在主壳之外的子页面就地编辑；子页面继承样式。
- 不在这次把标签、输入框、金额、对话框、底部弹层的毛玻璃/背景图补齐；它们仍由现有高级编辑器管理。
- 不改账本、采集、解析、合并逻辑。

反目标：

- 维护第二套模拟场景，导致预览与真页面漂移。
- 让用户先学组件名才能编辑。
- 为了“能点”把所有业务按钮都复制一层，造成维护负担。

## 3. 已定选择

以下在对话里已经确认：

- 走方案 A：真页面 + 就地编辑，不做独立预览路由，不改造成模拟场景轮播。
- 所有同类一起变。
- 撤销/重做；左右滑预览四个页签。
- 总资产卡片单独一类；账户页顶部“账户资产”汇总条删除。
- 标题栏可编辑。
- 账户行算独立一类。
- 亮/暗同步：改一套默认推到另一套；另一套第一次被渲染后同步关闭，之后各改各的。

## 4. 现状与约束

- 主题由 `FlowLedgerApp` 在 `MaterialApp.theme` / `darkTheme` 上构建；页面组件通过 `ThemeExtension`（`context.ledgerComponentStyle`、`ledgerComponentImage`、`ledgerEffects`）读取覆盖值。
- `ThemeComponentKind` 现有 10 类（`theme_tokens.dart:14`）；`card` 被 `LedgerGlassCard` 的 50 多个调用点共用；流水行走 `LedgerListTile`，与设置项共用 `listTile`。
- 组件图白名单只有 `card` / `button` / `listTile` / `navigation`（`theme_tokens.dart:926`、`theme_extension_store.dart:13`）。`button` 图通过 `FilledButtonTheme` / `OutlinedButtonTheme` 的 `backgroundBuilder` 渲染（`ledger_theme.dart:241`），**不是没效果**；`card` 图在 `LedgerGlassCard` 里没有读取，需要补。
- `appBar` 只支持颜色、透明度、高度、字号字重；`AppBarTheme` 没有图片和模糊入口，要实现标题栏背景图/毛玻璃必须换成自定义 `PreferredSizeWidget`。
- 首页是四个页签的 `TabBarView`，本身支持左右滑；编辑态可以复用，但底部导航和业务按钮要在编辑态里变成“选中组件”，不能继续执行原动作。
- 主壳页面里还有少量不在卡片里的控件（筛选 chip、报表周期箭头、加号）。编辑态需要统一处理，避免误触发写操作。
- `ThemeEditorPage._initialDraft` 目前没有复制 `lightComponentStyles` / `darkComponentStyles` / `componentImages`（`theme_editor_page.dart:62`）。就地编辑的会话不能重复这个遗漏。
- 现有主题编辑器和 `componentStyles` 管线继续保留，负责字体、全局效果、对话框/弹层等高级项。

## 5. 方案与取舍

### 方案 A：真页面 + 就地编辑（采用）

编辑会话放在 `FlowLedgerApp`，`MaterialApp` 的 `theme` / `darkTheme` 在编辑态改用草稿；共享组件注册可点目标；底部面板改草稿；确认走现有 `importTheme` 保存并应用。

- 优点：所见即所得；主题、背景图、对话框都拿到同一份草稿；复用现有保存/图片管线。
- 代价：每次改动重建 `MaterialApp`（Navigator 状态保留）；要动多个共享组件；要处理编辑态里的点击拦截。

### 方案 B：独立全屏预览路由

捏合后 push 一个全屏路由，用草稿主题重新渲染一份主壳。

- 优点：手势和业务点击天然隔离。
- 代价：主壳依赖 `session`、`uiPrefs` 和大量回调，等于维护第二份页面，容易漂移。不采用。

### 方案 C：改造现有模拟场景

把 360×580 预览扩成四页轮播，加撤销/重做和组件拆分。

- 优点：改动最小。
- 代价：仍是模拟场景，解决不了“普通用户不知道组件”的核心问题。不采用。

## 6. 组件分类

新增 4 个类别，保留原有 10 个：

| 类别 | 键 | 编辑态目标 | 说明 |
|---|---|---|---|
| 标题栏 | `appBar` | 是 | 各页面顶部 AppBar，含首页和子页面 |
| 总资产卡片 | `assetsCard` | 是 | 首页“总资产”面板 |
| 普通卡片 | `card` | 是 | 设置、导入、功能页等非专门分类的卡片 |
| 报表卡片 | `reportCard` | 是 | 报表页的收入/趋势/占比/待收匹配卡 |
| 账户行 | `accountRow` | 是 | 账户页的账户、忽略账户、往来、待转行 |
| 流水行 | `txnRow` | 是 | 流水页和账户详情页的单条流水、转账组、退款组 |
| 列表项 | `listTile` | 否 | 高级编辑器可调；行内不再单独出目标 |
| 底部导航 | `navigation` | 是 | 底部托盘或 iOS 标签栏 |
| 按钮 | `button` | 否 | 高级编辑器 |
| 标签 | `chip` | 否 | 高级编辑器 |
| 输入框 | `input` | 否 | 高级编辑器 |
| 金额 | `money` | 否 | 高级编辑器 |
| 对话框 | `dialog` | 否 | 高级编辑器 |
| 底部弹层 | `sheet` | 否 | 高级编辑器 |

就地目标只有 7 类。原因：

- 按钮、标签、输入框、金额散落在大量 Material 控件里，逐个包一层会侵入过深；现有高级编辑器已经能调。
- 对话框、弹层不常驻屏幕，就地无法点中。
- 卡片里套行时只注册外层目标（账户行、流水行都是“卡片 + 行”作为一个视觉单元），避免嵌套点选。

映射规则：

- `report_page.dart` 里所有 `LedgerGlassCard` 传 `kind: ThemeComponentKind.reportCard`。
- `accounts_view.dart` 的账户、忽略账户、往来、待转行传 `kind: accountRow`，内层 `LedgerListTile` 传 `kind: null`。
- `txn_day_section.dart` 的单条流水、转账组、退款组注册 `txnRow`，内层 `LedgerListTile` 传 `kind: null`。
- `home_page.dart` 的 `_AssetsCard` 注册 `assetsCard`。
- 其余未点名的 `LedgerGlassCard` 保持默认 `card`。
- `LedgerGlassCard` 增加可选 `kind`，默认 `card`；`LedgerListTile` 增加可选 `kind`，默认 `listTile`，传 `null` 表示不注册目标、不读行样式，并让内层 `ListTile` 不再套第二层背景和文字色。

## 7. 就地编辑模型

### 7.1 入口与退出

- `HomePage` 外层加 `PinchToEditDetector`：用 `Listener` 跟踪指针，不用 `GestureDetector`，避免和列表滚动抢手势。两个指针按下后，间距缩小超过初始间距的 15% 即进入；进入时轻触反馈。
- 设置页新增“自定义外观”行，副标题写明“双指捏合也可以进入”，同样进入编辑态。
- 编辑态下左上角“取消”丢弃会话，恢复进入前的主题；右上角“确认”保存并应用。
- 编辑态只在主壳生效；用户从子页面返回主壳后才能捏合。

### 7.2 会话与草稿

新增 `ThemeEditSession extends ChangeNotifier`（放 `lib/ui/theme/theme_edit_session.dart`），由 `FlowLedgerApp` 持有：

```dart
final class ThemeDraft {
  final ThemeTokens tokens;
  final Uint8List? backgroundBytes;
  final Map<ThemeComponentKind, Uint8List> componentImageBytes;
}

final class ThemeEditSession extends ChangeNotifier {
  ThemeDraft get draft;
  ThemeComponentKind? get selected;
  Brightness get editingBrightness;
  bool get syncBrightness;
  bool get canUndo;
  bool get canRedo;

  void select(ThemeComponentKind kind);
  void update(ThemeDraft next, {String? coalesceKey});
  void undo();
  void redo();
  void resetKind(ThemeComponentKind kind);
  void switchBrightness();
}
```

- 草稿初值复制当前主题 token 的全部字段，包括 `lightComponentStyles`、`darkComponentStyles`、`componentImages`；`id` 固定为 `custom`，`name` 沿用现有自定义主题名或“我的主题”。
- 进入时像 `ThemeEditorPage.initState` 一样读取现有背景图与组件图字节；读不到的文件同时清掉声明，避免保存时整份拒绝。
- `typography.fontFile` 清空：`importTheme` 不接受 JSON 里声明的字体文件，现有编辑器也是这么处理的。
- `update` 把变更前的草稿压入 undo 栈并清空 redo 栈；`coalesceKey` 相同的连续更新（例如拖动毛玻璃滑杆）只保留一条撤销记录，直到 key 改变或撤销/重做。
- 图片选择也进草稿：背景图字节放 `backgroundBytes`，组件图放 `componentImageBytes`；清除图片时对应字节移除。
- 图片大小上限沿用 4MB，只接受 PNG / JPEG / WebP。

### 7.3 亮/暗同步

- 会话默认 `syncBrightness = true`，`editingBrightness` 取进入时的实际亮度。
- 同步开启时，每次组件改动写两套：当前亮度写用户选的值，另一套按下面的算法生成。
- 用户第一次点工具条的太阳/月亮切换时，另一套被渲染出来，`syncBrightness` 永久关闭；之后只写当前亮度，两套各改各的。面板上显示一行小字“已停止同步，当前只改亮色/暗色”。
- 同步关闭后不再提供“一键重新同步”，避免把已经单独调过的一套覆盖掉。

默认算法：

- 非颜色字段（`opacity`、`radius`、`blur`、`height`、`fontSize`、`fontWeight`、`iconSize`）原样复制。
- 颜色字段（`background`、`foreground`、`border`）按当前主题的调色板角色映射：
  1. 把源亮度调色板的各个角色（`surface`、`surfaceContainer*`、`primary`、`onPrimary`、`error`、`outline` 等）与用户选的颜色做 RGB 距离比较，取最近的角色。
  2. 用同一角色在另一套调色板里的颜色作为目标值。
  3. 最近距离超过 96，或另一套缺少该角色时，回落到 HSL：保持色相与饱和度，背景/边框按亮度翻转并压到暗面区间，前景色翻到亮面区间。
- `componentImages` 本身不分明暗（一张图两套共用），不做同步。
- 同步结果写入草稿的两套 map；确认时一起写进主题 JSON。

### 7.4 实时预览

- 编辑态由 `FlowLedgerApp` 用草稿构建 `MaterialApp`：
  - `theme` / `darkTheme` 分别用草稿 token 与草稿图片字节/路径构建；
  - `themeMode` 在编辑态强制为 `editingBrightness` 对应的模式，退出后恢复用户偏好；
  - `builder` 里的 `LedgerBackdrop` 自然拿到草稿主题与草稿背景图，换图、清图、切亮暗都立即生效。
- 取消时丢弃会话，`MaterialApp` 回到应用态 token 与用户亮度偏好；确认成功后由 `onThemePackChanged('custom')` 重新加载字体、背景与组件图。
- 编辑态不再用 `HomePage` 局部 `Theme`，避免 `MaterialApp.builder` 的背景层和局部主题各拿一份数据。

### 7.5 编辑态外观与交互

捏合后进入的是“桌面预览态”，视觉参照手机桌面的捏合编辑：整页缩成一张圆角卡片，页面本身冻结，不再响应任何业务点击、滚动或横滑。

- 顶部工具条（`SafeArea` 内）：取消 / 中间标题 / 亮暗切换 / 撤销 / 重做 / 确认。
- 顶部工具条下是一行提示：“点组件调样式，点缩略图换页签”。
- 页面卡片：用 `FittedBox` 把真实主壳（含 AppBar 与底部导航）按可用空间等比缩放到圆角卡片里，阴影与暗色蒙层由预览层提供。
- 底部页签缩略图：四个线框缩略图（流水 / 账户 / 报表 / 设置），点一张调用 `_tabs.animateTo`；选中页用强调色描边。缩略图不做勾选框。
- 底部面板：未选组件时显示“点一下页面上的组件”和 7 个类别 chip；选中组件后替换为编辑面板，标题是类别名，第一排是背景图 + “选择/更换”“清除”，下面依次是背景色、毛玻璃滑杆；“更多”展开其余字段，“恢复此组件”重置。面板右上角 ✕ 收起选择，缩略图重新出现。
- 所有目标在编辑态显示 1.5px 轮廓和左上角小标签；选中的类别用强调色 2px 轮廓。标签文字用 `componentKindLabels`。
- 目标不嵌套出多个标签：`ThemeEditTarget` 用 InheritedWidget 记录“已经在目标内”，内层目标只负责样式，不再画轮廓和注册点击。外层目标负责选中。
- **完整冻结**：页面整棵树包在 `IgnorePointer` 里，业务按钮、列表滚动、`TabBarView` 横滑、底部导航都不再响应；`LedgerFab` 隐藏。
- 点击由预览层统一处理：外层目标把 `BuildContext` 登记到 `ThemeEditSession`，预览层的透明点击层用 `targetAt(globalPosition)` 取“包含该点的最小矩形”并选中；落在空白处则取消选择。这样不依赖目标自己的命中路径，也不会漏出业务动作。
- 底部导航同样注册 `navigation` 目标；切页只走底部缩略图。选中的类别跨页保持。

### 7.6 撤销 / 重做 / 取消 / 确认

- 撤销/重做按钮直接操作会话草稿，页面立即回显。
- 取消：丢弃会话，回到应用当前主题；不写盘、不删已有主题。
- 确认：
  1. 没有改动则直接退出。
  2. `version = 1 + (service.tokensOf('custom')?.version ?? 0)`。
  3. 调 `service.importTheme(jsonEncode(themeTokensToJson(tokens)), backgroundImage: backgroundBytes, componentImages: componentImageBytes)`。
  4. 成功后 `await onThemePackChanged?.call('custom')`；失败保留编辑态并提示。
- 保存语义与现有编辑器一致：覆盖“我的主题”，不新建第二份。

## 8. 主题模型与渲染

### 8.1 schema 与字段

- `ThemeTokens.schema` 升到 3，`minSchema` 保持 1；解析接受 1..3，导出一律写 3。schema 1/2 文件继续可读。
- **旧主题迁移**：解析 schema ≤2 时，在内存里把 `card` 的样式与组件图复制到 `reportCard`、`accountRow`，把 `listTile` 的样式与组件图复制到 `txnRow`。老用户保存一次后写进 schema 3；不保存也不改变现有观感。
- 新类别加入 `_componentKindNames`、`componentKindLabels`、`ThemeComponentControls` 的 switch。
- 新增字段（未列出的字段仍然整份拒绝）：

| 类别 | 字段 |
|---|---|
| `appBar` | `background` `foreground` `opacity` `height` `fontSize` `fontWeight` `blur` `radius` |
| `assetsCard` | `background` `foreground` `border` `borderWidth` `radius` `opacity` `blur` |
| `reportCard` | 同 `card` |
| `accountRow` | `background` `foreground` `border` `borderWidth` `radius` `opacity` `blur` |
| `txnRow` | 同 `accountRow` |

- 行类别不开放 `paddingX` / `paddingY`：行内边距已由页面自己的 `contentPadding` 决定，再暴露会双重内边距。
- `card` 字段不变；`listTile` 增加 `blur`。
- 组件图白名单扩到会渲染的面状类别：`appBar`、`assetsCard`、`card`、`reportCard`、`accountRow`、`txnRow`、`listTile`、`navigation`、`button`。保留 `button`，它已有 `backgroundBuilder` 渲染路径。
- 组件图文件名仍是 `<kind>.<png|jpg|jpeg|webp>`；`theme_extension_store.dart` 里的同名单同步修改，zip 导入/导出的组件图路径按现有逻辑扩展。
- `assetsCard.foreground` 默认 `onPrimary`，所有标题、金额、图标与淡色文字都从它派生；否则用户换成浅背景后金额会看不清。

### 8.2 渲染落点

- 新增 `LedgerComponentSurface`：统一把某一类别的 `background` × `opacity`、`radius`、`border`、`blur`（`BackdropFilter`）和组件图铺到表面上。默认无覆盖时保持现有行为，不额外加模糊层。
- `LedgerGlassCard` 读 `kind` 对应的样式与组件图；`kind == card` 时行为与现在一致。
- `LedgerGlassSurface` 保持现有能力，导航继续走它；`navigation` 增加组件图已有。
- `LedgerListTile` 读 `kind` 对应的背景、透明度、圆角、模糊、组件图和前景色；`kind == null` 时：
  - 不注册目标、不铺第二层背景、不套组件图；
  - 内层 `ListTile` 的 `tileColor` 设为透明，文字/图标颜色交给外层 `DefaultTextStyle` / `IconTheme`，避免和账户行/流水行的前景色打架。
- 账户行/流水行的 `foreground` 由外层 `ThemeEditTarget` 或 `LedgerComponentSurface` 用 `DefaultTextStyle` + `IconTheme` 下发；流水标题这类当前写死颜色（`txn_day_section.dart:949`）的地方改为在没有覆盖时沿用原色、有覆盖时取 `foreground`。收入/支出金额颜色保持语义色，不被 `foreground` 改掉。
- 总资产卡片改为通过 `LedgerComponentSurface` 渲染，默认颜色仍是 `colors.primary`，默认圆角仍是 `panel`，前景色默认 `onPrimary`。
- 标题栏新增 `LedgerAppBar implements PreferredSizeWidget`：
  - 参数覆盖现有 22 处 `AppBar(` 用到的子集：`title`、`actions`、`leading`、`centerTitle`、`bottom`、`toolbarHeight`、`automaticallyImplyLeading`。
  - 无覆盖时渲染与现在完全一致的原生 `AppBar`。
  - 有背景图/模糊/圆角时：`ClipRRect` 包住，`AppBar` 背景透明，`flexibleSpace` 里画图片 + 颜色层 + `BackdropFilter`，`surfaceTintColor` 透明、`elevation` 0。
  - 逐页替换现有 `AppBar(` 调用；首页 `_buildAppBar` 一并替换。
- 流水行、账户行、报表卡片、总资产卡片都由同一套 `LedgerComponentSurface` 取值，保证“改一类，处处一致”。

### 8.3 目标注册

新增 `ThemeEditTarget`（`lib/ui/widgets/theme_edit_target.dart`）：

- 读 `ThemeEditScope.maybeOf(context)`；不在编辑态时直接返回 child，零开销。
- 编辑态：`Stack` = child + 点击层 + 轮廓/标签。
- 用 InheritedWidget 标记“已在目标内”；内层目标不重复画标签，也不抢点击。
- 目标类别由调用方传入；没有 `ThemeEditTarget` 的组件不参与就地编辑。

放置点：

- `LedgerAppBar` 内部注册 `appBar`。
- `LedgerGlassCard` 内部按 `kind` 注册。
- `LedgerListTile` 在 `kind != null` 时注册。
- `LedgerComponentSurface` 在 `assetsCard` / `navigation` / `txnRow` 场景注册，或由调用方包一层 `ThemeEditTarget`。
- 首页 header 里不在 `LedgerGlassCard` 内的卡片（待办、采集提醒、微信转账）包 `ThemeEditTarget(kind: card)`，避免编辑态点出业务页面。

## 9. 账户资产汇总条

- 删除 `accounts_view.dart` 的 `_AccountOverview` 与调用点，账户页不再显示“账户资产”大数字。
- 保留“总负债”“未注册账户”这类不重复的信息，合并为账户数量下的一行说明文字；如果评审认为也不需要，再一并删除。
- 同步修改 `test/ui/accounts_view_test.dart` 中三处 `账户资产` 断言。

## 10. 测试

- Domain：
  - schema 3 解析/序列化；schema 1/2 兼容与旧样式迁移；新类别、新字段、未知字段/越界拒绝。
  - 组件图白名单：新类别可声明，`button` 保留；文件名前缀校验。
- 会话：
  - update/undo/redo/coalesce；图片字节随撤销/重做恢复；取消不产生写盘；确认生成的 JSON 包含新类别与图片字节。
  - 亮暗同步：改亮色后暗色按调色板角色生成；第一次切亮暗后同步关闭；之后只写当前亮度。
- UI：
  - 双指间距缩小进入编辑态；单指滚动不误触发；进入后业务点击不执行。
  - 点 `reportCard` 只改报表卡片，`accountRow`、`txnRow`、`card` 各自独立。
  - 背景图、背景色、毛玻璃改动实时反映到当前页；左右滑后另一页也反映。
  - 撤销/重做；取消恢复；确认后主题被应用到 `FlowLedgerApp`。
  - `LedgerAppBar` 的图/模糊/圆角；无覆盖时与原生一致。
  - 账户页不再出现“账户资产”。
  - 内层 `listTile` 不重复出标签，账户行/流水行只出一层目标。
- 回归：现有 `theme_tokens_test`、`component_styles_apply_test`、`theme_editor_*`、`home_page_test`、`accounts_view_test`、`ledger_glass_card_test` 全部通过。
- 真机：荣耀 Magic4 Pro 上捏合进入、改三类、切亮暗、滑页、撤销/重做、取消、确认；重启后主题仍在。

## 11. 假设与留给实现者的决定

- **会话在应用层**：`FlowLedgerApp` 持有编辑会话，`MaterialApp` 和背景层都吃草稿；这样背景图、亮暗切换、对话框预览都是同一份数据。
- **保存为“我的主题”**：覆盖现有 `custom` 主题，不新建第二份。用户从内置主题进入编辑时，第一次保存会生成自定义副本。
- **编辑态只在主壳**：子页面不支持捏合进入，但会继承标题栏与各类样式。
- **就地目标 7 类**：标题栏、总资产卡片、普通卡片、报表卡片、账户行、流水行、底部导航；其余留在高级编辑器。
- **全局冻结**：捏合后页面只作为预览，不接受任何业务交互；点按统一由目标矩形命中，避免“轮廓能点、业务也能点”。滚动与横滑在预览态关闭。
- **旧主题迁移只发生在解析期**：不重写文件；用户保存时才落成 schema 3。
- **schema 升到 3**：新增类别属于结构性变化；旧版本应用会拒绝 schema 3 文件，这是预期。
- **亮暗同步是一次性的**：第一次切换亮度后永久关闭，不提供重新同步，避免覆盖已经单独调过的一套。
- **行的模糊性能**：流水行允许 `blur`，滑动时可能出现掉帧；实现时用 `RepaintBoundary` 并观察真机，必要时把行的模糊上限降到 24。
- **账户页删汇总条后保留负债/未注册提示**：这两项信息没有别处展示；如果确认不需要，删掉即可。
