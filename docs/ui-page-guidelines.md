# 应用页面规范（仓库级）

本文件是 `auto_billing` 页面的仓库级规范，适用于所有主页签、独立子页面、选择页、
表单页以及它们的改动评审。新增或修改页面之前先读本文件；实现细节参考文末列出的
细化文档。

**优先级**：本文件 > [`docs/ios-liquid-glass-settings-design.md`](ios-liquid-glass-settings-design.md)
（材质、设置行、选择行等细节仍可参考该文件，但凡涉及页面外壳、全局布局、页面按钮与
液态玻璃操作层的表述，以本文件为准）。封面/版权说明书等产物文档里的旧信息架构描述
不作为实现依据。

**落地顺序**（先做 1，再做 2，最后收 3）：

1. **统一全局布局**：所有页面接入同一个页面外壳与四层结构（第 1 节）。
2. **统一页面按钮**：页面级操作全部收进液态玻璃操作层，组件与行为对齐首页（第 3 节）。
3. 清理与上述两条冲突的旧实现和旧文档表述。

---

## 1. 全局布局统一

先统一全局布局，再做页面内交互。任何页面都不得自带一套与主壳不同的顶栏、操作按钮层、
背景层或底部留白约定。

### 1.1 页面四层模型（自下而上）

| 层 | 名称 | 承载内容 | 是否使用液态玻璃 |
| --- | --- | --- | --- |
| L0 | 背景层 | 主题底色、背景图、渐变、主题编辑预览 | 否 |
| L1 | 内容层（底部内容页） | 页面标题信息卡、分组卡片、列表、表单、报表、空/错/加载态 | 否（只用普通卡片/实心列表） |
| L2 | 液态玻璃操作层 | 页面级玻璃外壳与主体液态玻璃组件：顶栏模糊材质、返回/入口圆钮、页面工具药丸、更多菜单触发、回顶钮、底部托盘/Tab Bar 与主操作、批量操作条 | 是（唯一允许做玻璃变换动效的层） |
| L3 | 临时浮层 | 对话框、Bottom Sheet、确认框、选择器、主题编辑托盘 | 用包内置浮层组件，不额外嵌套玻璃 |

层间规则：

- **L2 独立于 L1**：操作层必须作为独立层覆盖在内容层之上（Scaffold 的
  `appBar` / `bottomNavigationBar` 槽位，或外层 `Stack` 的独立 `Positioned` 层），
  与内容层隔离。内容页滚动、重建、切换不得改变操作层的组件与形变状态；操作层也不得
  嵌进内容层的滚动视图、卡片或列表项里。
- **内容穿透顶栏**：内容层向上延伸到顶栏与状态栏下方，首屏用
  `contentTopInset = 状态栏高度 + 顶栏高度` 下移；滚动后内容从顶栏模糊材质下穿过。
- **顶栏材质**：L2 顶栏底色是系统级 header 材质（`LedgerAppBar` 内的
  `LedgerGlassSurface`，约 24pt 模糊 + 24% 语义表面色），不是给整条 AppBar 套装饰性
  玻璃；按钮仍是独立的玻璃控件，不嵌进第二条玻璃容器。
- **L3 不进 L2**：弹层内容、弹层内按钮留在 L3；L2 只负责触发它的主体玻璃组件。

### 1.2 统一页面结构

所有页面（根页面、管理页、子页面、选择页、表单页）采用同一竖向结构：

```text
[状态栏安全区]
[顶栏 L2：左（返回/入口）  居中标题  右（页面操作）]
[内容区 L1：contentTopInset 起始，单个纵向滚动视图，左右 pagePadding]
[底部 L2（仅根页面）：托盘 / Tab Bar / 主操作，浮在内容之上]
[L3：按需弹层]
```

硬性规则：

- **统一外壳**：所有页面共用同一套页面外壳 `LedgerPageShell`（`lib/ui/widgets/ledger_page_shell.dart`，主壳在 `lib/ui/pages/home_page.dart` 复用它）；页面只声明标题、
  页面级操作、内容与（根页面的）底部导航，不各自拼 Scaffold 骨架。
- **统一顶栏**：一律 `LedgerAppBar`。标题水平居中（`centerTitle: true`），左侧为返回
  或页面入口，右侧为页面工具；不使用 Material `AppBar` 另起一套，也不使用包内
  `GlassScaffold` + `GlassAppBar.pinned` 作为页面的另一套外壳。
- **根页面共享操作层**：可加入托盘的主页签由统一主壳的 `TabBarView` 承载，顶部工具
  按页签在**主壳**里配置（见 `_buildAppBar` 的 `pinned` / `collapsed`），底部由主壳
  生成托盘。页签内容组件（`TxnsView`、`AccountsView`、`PlanningOverviewPage`、
  `PlanManagementView`、`PartyManagementView`、`RecurringManagementView`、
  `SettingsPage` 等）只输出 L1 内容，**不得自带 Scaffold、AppBar、页面工具栏或底部
  导航**。
- **独立子页面同一外壳**：独立打开的管理页、选择页、表单页、搜索页也使用同一外壳和
  同一套操作层组件；独立打开与作为托盘页内嵌时，内容结构一致。
- **水平对齐**：页面左右边距统一取 `context.ledgerSpacing.pagePadding`（默认 20，
  随主题 `scale` 缩放）。顶栏左缘/右缘、内容卡片、托盘左右内距共用同一套 token；
  顶栏槽位宽由 `PageToolbar.itemExtentOf(context)` 计算，不另写常量。
- **间距 token**：`pagePadding` / `sectionGap` / `cardPadding` / `itemGap` / `scale`
  统一从 `LedgerSpacing`（`lib/ui/theme/ledger_theme.dart`）取，不硬编码。
- **底部留白**：根页面列表末尾必须为底部托盘及安全区留出空间（不低于托盘高度 + 16，
  现行管理页取底部 96，抽外壳后由外壳统一提供）；独立子页面列表末尾统一留出
  安全区 + 24～40；最后一项内容不能被托盘、主操作或安全区遮挡。
- **背景层统一**：所有页面经 L0 背景层渲染（`LedgerBackdrop` / `ThemeEditBackground` /
  页面主题的 `_PageTheme`），页面级背景声明只影响 L0，不影响 L1/L2 的组件与材质。

### 1.3 页面类型

| 类型 | 例子 | 结构要点 |
| --- | --- | --- |
| 根页面（托盘页） | 首页、规划、计划管理、债务往来、周期管理、账户、设置 | 主壳统一承载；顶栏工具在主壳配置；底部托盘 + 页面主操作（首页「记一笔」住进首页格，账户「添加账户」等放 trailing 圆钮） |
| 管理页独立打开 | `PlanManagementPage`、`PartyManagementPage`、`RecurringManagementPage` | 同一外壳 + 返回键；页面级操作走 `PageToolbar`；内容与内嵌版一致 |
| 子页面 | 账户详情、预算、类别、导入、报表、主题包、数据管理等 | 顶栏左侧返回；右上只放本页真正需要的操作；不显示全局底部搜索 |
| 选择页 | `LedgerSelectionPage` 及各单选/多选页 | 完整页面（不是 Bottom Sheet/Popup）；选项列表用不透明分组卡片 + checkmark；单选完成即返回 |
| 表单 / 编辑页 | 新建/编辑计划、记一笔、预算编辑 | 标题说明正在编辑什么；保存/取消属于页面级操作，放操作层（顶栏右侧或底部主操作）；内容区只放字段与卡片 |

### 1.4 当前偏差（统一全局布局时的迁移清单）

以下是规范落地前代码里已知的偏差，改到对应页面时按目标形态迁移，不要继续扩散：

| 位置 | 现状 | 目标 |
| --- | --- | --- |
| 页面外壳 | 主壳、3 个独立管理页（计划 / 债务往来 / 周期管理）、账户管理 / 设置独立路由与选择页已接入共用外壳 `LedgerPageShell`（`lib/ui/widgets/ledger_page_shell.dart`）；其余 30 余个页面仍各自 `Scaffold` | 其余页面继续迁到同一个外壳组件 |
| 独立管理页 | 已迁到操作层 `PageToolbar` + `pageMoreMenuItems`（玻璃药丸触发 + `GlassMenuItem` 菜单，「加入 / 移出托盘」带勾选） | 保持，不再回退到 Material 菜单 |
| 规划页更多操作 | 已改用 `PageToolbar` 的 `collapsed` + `PageTool.smartRepayment`；「创建计划」也住进右侧玻璃药丸（`PageTool.createPlan`） | 保持 |
| 子页面操作按钮 | 预算页、类别页等仍直接用 Material `IconButton`、`FloatingActionButton.extended` 等 | 页面级操作收进 L2，用首页同款玻璃组件与几何 |
| 选择页外壳 | 已接入 `LedgerPageShell` + `LedgerAppBar`，内容仍用 solid 列表 | 保持 |
| 内容边距/顶底留白 | 管理页视图已统一 `pagePadding` 与 `bottomInset`（托盘 96 / 独立页安全区 + 32）；其余页面仍混用 16/20、底部 24/32/40/96/112 | 其余页面继续统一到 `pagePadding`、`contentTopInset` 与底部留白约定 |
| 页级背景 | 统一由 `LedgerPageShell` 的 L0 层（`LedgerBackdrop` + 主题编辑长按层）渲染 | 其余页面接入同一外壳后自动获得 |

---

## 2. 页面内容与样式约定（摘要）

- **内容卡片不用玻璃**：设置分组、身份卡、列表卡、表单卡、报表区块用普通
  surface/卡片（`GlassGroupedSection(surfaceStyle: GlassSurfaceStyle.solid)`、
  默认态 `LedgerGlassCard` 等），页面不得主动给内容卡片加液态玻璃；只有主题包显式
  开启卡片透明度/模糊时才由共用卡片组件统一渲染，不做大面积毛玻璃。
- **文字层级**：页面标题 > 分组标题 > 行标题 > 当前值/副标题 > 说明文字；主标题高
  对比，当前值次级，不靠玻璃和阴影表达层级。
- **金额**：用 `LedgerMoneyText` 等等宽数字组件，整行右对齐，小数位对齐。
- **图标**：设置/管理行左侧图标块（`SettingsBadgeIcon`）属于内容层，不用玻璃；颜色
  按语义稳定取色；破坏性操作直接红字、不用彩色图标块。
- **列表**：分隔线用低对比度 inset separator，分组之间优先留白；列表项可点击时整行
  为命中区；列表项的交互与操作归属见 2.1，卡片的对象边界见 2.2。
- **状态**：空态、加载态、错误态由内容层自行给出，不塞进操作层；操作层按钮的禁用态
  只降低可点击性，**不隐藏按钮、不改变药丸形状**（保持几何稳定，用 `disabledItems`）。
- **无障碍与深色模式**：所有交互目标不小于 44×44pt；支持动态字体；选中状态用
  checkmark/文字而不只靠颜色；高对比度/降低透明度时玻璃退化为常规不透明材质。

### 2.1 列表项交互语义（UI 语言）

列表是**预览**，不是操作台；对项目的操作不在列表行里做。所有项目列表统一遵循同一套
交互语言：

- **整行点击 = 进详情**：列表项只展示识别用摘要（标题、金额、状态、日期、频次等）；
  想看更多或想操作时点整行进详情页。整行都是命中区，不得只靠行内某个小图标/文字
  进详情。
- **列表项不挂操作**：项目右侧不显示「⋮ / ⋯」三点更多操作菜单，也不在行内嵌编辑、
  删除、开关等小按钮；行尾只放预览值（金额等）或 chevron。
- **操作进详情页右上**：对项目自身的操作（编辑、重命名、停止、删除、恢复等）统一
  收进该项目**详情页顶栏右上「更多操作」**——`PageToolbar` 的 `collapsed` 玻璃菜单
  （见 3.4「更多操作」），与首页同款；不用 Material 菜单，也不退回列表行内三点菜单。
- **没有详情页的列表**：选择页选项、纯信息行不适用「点击进详情」，但同样不得在行内
  挂三点菜单；需要的动作放页面级操作层或分组标题操作区。
- **详情页「更多操作」边界**：只放当前项目自身的动作；页面级动作（新建、筛选、批量、
  入口跳转）不进项目菜单。

参照实现：周期管理（列表行内无菜单，整行进 `recurring_rule_detail_page`，编辑 /
停止 / 删除收在详情页右上「更多操作」）、收入与分配（`rule_management_page` 规则 / 节点行
整行进 `recurring_rule_detail_page` / `plan_node_detail_page`）、债务往来
（`party_management_page` 对象行整行进 `party_detail_page`，重命名 / 停用 / 恢复在详情页
右上；排期节点 / 规则行同样只做预览）、收支类型（`categories_page` 大类 / 小类行整行
进 `category_detail_page`，新增小类 / 更换图标 / 改名 / 停用恢复在详情页右上）。
仍带三点菜单或行内操作的列表（`plan_budget_workspace_page`、`plan_funding_page`、
`budget_page`、`plan_detail_page`、`password_book_page`、`app_defaults_settings_page`、
`page_extension_manage_page`、`bill_archive_page` 等）按此迁移。

### 2.2 卡片对象语义（UI 语言）

一张卡片 = 一个对象 / 一个整体；卡片描述的是**同一个对象**（同一条规则、同一次期次、
同一个账户、同一笔往来等）或其**一次聚合**，不把两个无关对象挤进同一张卡。

- **一卡一对象**：卡片内的多行只描述该对象的多个侧面（金额、频率、状态、进度、日期
  等），不是多个对象的并列。反例：把两条无关的周期支出规则合进一张卡展示；正确做法
  是每条规则各占一行 / 各占一卡，或按对象分组各自成卡。
- **对象与实例分离**：模板与它生成的具体期次是不同对象，分开成卡（模板卡 vs 期次卡），
  不在同一张卡里混排两个层级。
- **分组标题只在真正同质时用**：同一分组标题下的多条内容必须是同一类对象；不同对象
  放不同分组/卡片，不靠一张卡强行合并。

---

## 3. 页面按钮规范（液态玻璃操作层）

本节定义所有页面操作按钮的归属、组件与动效边界。「统一与首页」是硬要求：页面级操作
一律复用首页那套组件与行为。

### 3.1 操作层定义

- **液态玻璃操作层（L2）是独立的一层**，覆盖并隔离于底部内容页（L1）。操作层的
  位置由页面外壳提供：顶栏槽位 + 底部托盘槽位（或外层 Stack 的独立浮层位）。
- 按钮不得画在内容页的滚动内容、卡片、列表项里；内容页也不得去控制操作层按钮的
  显隐与形变（只通过页面状态传 `pinned` / `collapsed` / `disabledItems` 等数据）。
- 操作层的重建依赖页面状态，但**形变动画的渲染只发生在操作层自身**，内容层不参与
  动画，也不因动画重建。

### 3.2 这一层管什么、不管什么

**管（主体液态玻璃组件，属于 L2）**：

- 顶栏液态玻璃背景材质（header material）与返回/页面入口圆钮（如首页左上「我的」）；
- 页面工具药丸 `PageToolbar`：`pinned` 常用工具、`collapsed` 收起的「更多操作」触发、
  回顶圆钮、规划页时间范围按钮、`singleGroup` 单颗药丸；
- 由工具药丸触发的玻璃弹层 `GlassPopover`（筛选、时间范围等）与「更多操作」的
  `GlassMenu`；
- 底部托盘 `GlassTabBar.minimizable`、其 trailing 主操作圆钮（账户「添加账户」、设置「主题编辑」）；
  首页激活时首页那一格即「记一笔」（仍是托盘里的一格，点击直接记账），不再另挂 trailing 圆钮；
  批量操作条、页面级主操作按钮。

**不管（小控件，属于 L1 内容层或 L3 浮层）**：

- 卡片、列表、表单内部的按钮与控件：`LedgerGlassButton`、`LedgerListTile` /
  `GlassListTile` 行内按钮、文字按钮、Chip、开关 `GlassSwitch`、滑杆 `GlassSlider`、
  输入框等；
- 对话框、Bottom Sheet、选择页选项、主题编辑面板里的确认/取消/选择控件。

边界规则：**页面级操作 = 主体组件，上收到 L2；内容内操作 = 小控件，留在 L1/L3**。
不允许为了“看起来像首页”把卡片里的小按钮塞进操作层，也不允许把页面级操作降级成
内容区里的 Material 按钮。

### 3.3 变换效果只在这层实现和渲染

- 按钮的**变换效果**——按压膨胀与回弹、液态形变、尺寸/宽度变化、展开与收起、
  出现/消失的淡入淡出与滑入、菜单开合、材质折射变化——**只在液态玻璃操作层（L2）
  实现和渲染**。
- 小控件（L1/L3）不承载液态玻璃变换效果：保持固定形状，使用控件自带/常规的按压反馈
  （或包内常规档），不得复制膨胀、伸缩、形变、玻璃开合动画。
- 内容层不得用整层 `Transform.scale` / `AnimatedScale` 等去模拟操作层按钮的动画；
  禁止“从中心向四周缩放”的顶栏/底栏动效。
- 几何与锚点（与现有首页实现保持一致）：
  - 顶栏按钮统一 44×44pt 命中区（`PageToolbar.itemExtentOf`，默认 scale=1 时图标 20pt、内距 12pt）；
  - 左侧固定左缘、只向右展开（`Alignment.centerLeft`）；
  - 右侧固定右缘、只向左展开（`Alignment.topRight`）；左侧多工具与回顶钮共用同一颗
    玻璃药丸，按压时整颗一起膨胀，不出现相邻玻璃互相压盖；右侧工具拆成多颗药丸时
    共用同一层 `AdaptiveLiquidGlassLayer` 融合：静态仍是各自独立的药丸与分桶间距，
    按压向外撑开后才像底部托盘那样黏连；
  - 底部托盘固定左右锚点（`bottomLeft` / `bottomRight`），底边距离由 `_trayGeometry`
    的 `bottomInset`（安全区与 12pt 呼吸位的 1/4）统一给出；
  - 顶栏标题保持屏幕水平居中；回顶钮与「收起时才出现」的额外项（如规划页时间
    范围按钮）越过同一个滚动阈值后，用同一段 220ms `Curves.easeOutCubic`
    过渡一起展开/收起：淡入 + 缩放，左侧槽宽与药丸宽度同步变化，不随滚动进度
    半透明地挂在顶栏上；
  - Reduce Motion / 高对比度下退化为短淡入淡出与常规材质，不执行液态形变和伸缩。

### 3.4 与首页统一：组件与行为

所有页面的页面级按钮**必须复用首页同一套组件与参数**，不得另写一套：

| 职责 | 统一组件 / 入口 | 说明 |
| --- | --- | --- |
| 顶栏外壳 | `LedgerAppBar`（`lib/ui/widgets/ledger_app_bar.dart`） | 透明 AppBar + header 模糊材质 + 居中标题 + 返回圆钮 |
| 页面工具 | `PageToolbar`（`lib/ui/widgets/page_toolbar.dart`） | `pinned` / `collapsed` / `badgeCounts` / `disabledItems` / `popoverItem` / `singleGroup` |
| 工具药丸 | `GlassButtonGroup.icons` | 材质用 `ledgerTraySurfaceSettingsOf`，质量用 `ledgerGlassQualityOf`（与托盘同源） |
| 更多操作 | `GlassButtonGroupItem.menu` + `GlassMenuItem` | 见下文「更多操作」 |
| 玻璃弹层 | `GlassPopover`（筛选/时间范围等） | 弹层触发器住在工具药丸里，不另起独立玻璃钮 |
| 底部导航 | `GlassTabBar.minimizable` + `GlassTabBarTrailingButton` | 根页面统一托盘；页面主操作放 trailing；首页激活时首页格即「记一笔」，托盘左右对称 |
| 独立圆钮 | `LedgerAppBar` 的 `_CircleGlassButton` | 返回键、单枚工具统一几何 |

行为对齐首页的要点：

- 工具按 `PageToolbar` 的分组规则排：1 项单颗、2 项同组、3 项按 `1 + 2`、4 项按
  `1 + 1 + 2`；`singleGroup: true` 时全部住进同一颗药丸。
- 首页左上固定「我的」入口，右上常用工具为 `txnSearch`、`report`，其余收进
  `collapsed`（`batch`、`notifications`、`editStrips`）；其他页面按自己需要声明
  `pinned` / `collapsed`，但组件与渲染路径不变。
- 不得用 Material 菜单（`PopupMenuButton` / `showMenu`）替代操作层的工具药丸、玻璃弹层与更多操作；页面级按钮也不得用 FAB / `IconButton` 另起一套。需要底部浮层承载的内容留在 L3，由操作层按钮触发。
- 材质参数统一由 `ledgerTraySurfaceSettingsOf` + `ledgerGlassQualityOf` 生成
  （`lib/ui/widgets/ledger_glass_adaptation.dart`），不在单页另调一套视觉参数。
- **「更多操作」的展开和收起**同样必须与首页一致：

  1. 触发按钮由 `PageToolbar` 在 `collapsed` 非空时自动生成，固定为药丸最后一颗；
     图标 `Icons.more_horiz_rounded`，key `page-tool-trigger`，语义标签「更多操作」；
     badge 为 `collapsed` 各项 badge 之和。
  2. 展开/收起用 `GlassButtonGroupItem.menu`（`menuAlignment:
     GlassMenuAlignment.topRight`，`menuWidth: 230`，菜单项 `GlassMenuItem`），
     使用包内置玻璃菜单的展开/收起动效，锚定在触发按钮右上方。
  3. 菜单内容只放当前页面自己的动作；管理页的「加入/移出托盘」固定排在最后并用
     checkmark 表达状态；页面入口与全局设置不放进本页菜单。
  4. 禁用态不改变药丸形状（`disabledItems` / `enabled`），菜单不因禁用项增减而变形。
  5. 迁移目标：`PageMoreMenuButton`（Material `PopupMenuButton`）与规划页的
     `PopupMenuButton` 都替换为上述路径；子页面的独立操作按钮同样收进 `PageToolbar`。

### 3.5 禁止事项

- 在内容层（卡片/列表/滚动视图）直接放页面级操作按钮或玻璃药丸。
- 给小控件（行内按钮、开关、滑杆、弹层按钮等）加按压膨胀、尺寸/形变、玻璃开合等
  变换效果。
- 页面各写一套顶栏操作按钮、菜单、玻璃弹层或自造按钮几何。
- 用 Material 菜单/FAB/IconButton 充当页面级操作层组件。
- 整体中心缩放顶栏/底栏按钮；让按钮动画作用在内容层上。
- 在顶栏整条 AppBar 上套装饰性玻璃，或在玻璃容器里继续嵌套玻璃容器。

---

## 4. 相关文档与代码入口

- 材质、设置页/选择页细节（补充）：[`docs/ios-liquid-glass-settings-design.md`](ios-liquid-glass-settings-design.md)
- 支付结果页识别适配（不同含义的「页面」）：[`docs/page-adaptation.md`](page-adaptation.md)
- 信息架构背景：[`docs/superpowers/specs/2026-12-11-home-planning-ia-design.md`](superpowers/specs/2026-12-11-home-planning-ia-design.md)
- 主题 token：[`theme_tokens.dart`](../lib/domain/theme/theme_tokens.dart)、[`ledger_theme.dart`](../lib/ui/theme/ledger_theme.dart)
- 页面外壳与操作层：`lib/ui/widgets/ledger_page_shell.dart`、`lib/ui/pages/home_page.dart`（`_buildAppBar`、`_buildTray`、
  `_buildBottomBar`）、`lib/ui/widgets/ledger_app_bar.dart`、
  `lib/ui/widgets/page_toolbar.dart`、`lib/ui/widgets/page_more_menu.dart`、
  `lib/ui/widgets/ledger_glass_adaptation.dart`、`lib/ui/widgets/ledger_backdrop.dart`
- 选择页模板：`lib/ui/widgets/ledger_selection_page.dart`

## 5. 验收清单

改动页面时除 AGENTS.md 的 `flutter analyze`、`flutter test`、iPhone 17 模拟器验收外，
逐项确认：

- 页面是否只使用统一外壳：L0 背景 / L1 内容 / L2 操作层 / L3 浮层各在其位；
- 顶栏标题居中、左右槽位对称，左侧返回/入口与右侧工具均为同一套玻璃组件；
- 内容滚动时，首项从 `contentTopInset` 开始，滚动穿透顶栏模糊材质，无内容进入操作层；
- 「更多操作」展开/收起为玻璃菜单动效，与首页一致，无 Material 菜单混入；
- 内容区小控件没有玻璃变换动效，也没有页面级按钮落在内容卡片里；
- 底部托盘/主操作不遮挡最后一项内容，深浅色、大字体、高对比度/降低透明度下降级正常；
- 无障碍命中区不小于 44×44pt，所有页面级按钮有语义标签；
- 列表项整行点击进详情、行内与行尾无三点菜单；项目操作都在详情页右上「更多操作」；
- 一张卡片只承载一个对象/整体，无两个无关对象（如两条无关周期规则）挤在一张卡里。
