# Quiet Ledger UI Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 在不改变账本业务逻辑的前提下，交付具有统一视觉识别、稳定移动导航和更清晰操作路径的 Flutter UI/UX。

**Architecture:** 新增一个集中 Material 主题和少量纯展示组件，现有 `HomePage` 继续组合 `TxnsView` / `AccountsView` 并调用原用例。流水、账户与手动记账只改变展示和交互，不改变 `LedgerSession`、DTO 或写入接口。

**Tech Stack:** Flutter Material 3、Dart、flutter_test；不新增依赖。

**Spec:** `docs/superpowers/specs/2026-11-13-quiet-ledger-ui-design.md`

## Global Constraints

- 只改展示层；不改领域规则、用例接口、数据格式与采集逻辑。
- 使用设计文档指定的 6 色系统、20px 页面边距和 12/20/28px 圆角层级。
- 金额启用 `tabularFigures`，状态不得只依赖颜色。
- 保留现有来源、待确认、转账、理财与负债口径。
- 主按钮统一「记一笔」与「保存流水」，账户添加是独立入口。
- 不新增状态管理、导航、图标或字体依赖；不执行 git commit。

## Review Focus

- 空账本与筛选无结果是不同状态：前者引导导入/记一笔，后者清除筛选；由任务 3 测试。
- 隐藏金额必须同时遮住首页资产和本月收支，但不改变数据；由任务 2 测试。
- 360dp 窄屏与长账户名不得造成横向溢出；由任务 2、4 测试。
- 底部导航切换后「记一笔」语义保持稳定，账户添加入口仍可达；由任务 2 测试。
- 手动记账的收入、支出、不计入和附带资金转移仍产生原有输入；由任务 5 回归测试。

---

### Task 1: 集中主题与基础展示规范

**Files:**
- Create: `lib/ui/theme/ledger_theme.dart`
- Modify: `lib/app/app.dart`
- Test: `test/app/app_navigation_test.dart`

**Interfaces:**
- Produces: `ThemeData buildLedgerTheme(Brightness brightness)` 与 `LedgerColors` 静态色板，供全部 UI 使用。

- [ ] 在 app 测试中加入主题断言：scaffold 背景为 `#F4F6F2`，primary 为 `#123E35`，并确认启动页正常。
- [ ] 运行 `flutter test test/app/app_navigation_test.dart`，确认新增断言因旧主题失败。
- [ ] 实现 light/dark `ColorScheme`、文字层级、金额数字特征，以及 AppBar、Card、InputDecoration、Button、Chip、Dialog、BottomSheet、SnackBar、TabBar 主题；接入 `MaterialApp.theme` / `darkTheme`。
- [ ] 运行同一测试并 `flutter analyze lib/ui/theme/ledger_theme.dart lib/app/app.dart`，确认通过。

### Task 2: 首页资产、待办与稳定底部导航

**Files:**
- Modify: `lib/ui/pages/home_page.dart`
- Create: `lib/ui/widgets/ledger_money_text.dart`
- Test: `test/ui/home_page_test.dart`
- Test: `test/app/app_navigation_test.dart`

**Interfaces:**
- Consumes: `buildLedgerTheme`、`LedgerColors`、现有 `LedgerView`。
- Produces: `LedgerMoneyText` 金额展示组件；首页待办点击回调切换到流水并展开对应候选，不新增业务接口。

- [ ] 更新/新增测试：底部仍有 `Tab` 流水和账户；两个页面都显示「记一笔」；账户页有「添加账户」；点眼睛后资产与本月金额显示 `¥ ••••••`；有待确认时显示待办摘要。
- [ ] 运行首页测试，确认因旧 AppBar Tab、动态添加按钮和缺少隐藏功能而失败。
- [ ] 将 TabBar 移到底部并做 28px 容器；中央 FAB 固定记一笔，账户页提供添加账户。资产区改为深绿封面，显示总资产、本月收支、隐私切换与本地保存说明。
- [ ] 从 `view.pending` 生成待确认数量与可访问入口；空状态保留导入能力。确保调试、导入、设置和刷新逻辑原样可用。
- [ ] 运行 `flutter test test/ui/home_page_test.dart test/app/app_navigation_test.dart`，确认通过并修复窄屏溢出。

### Task 3: 流水账脊、快速筛选与可执行空状态

**Files:**
- Modify: `lib/ui/widgets/txns_view.dart`
- Modify: `lib/ui/widgets/txn_day_section.dart`
- Test: `test/ui/txns_view_test.dart`
- Test: `test/ui/home_page_test.dart`

**Interfaces:**
- Consumes: `LedgerMoneyText`、现有 `Txn` 分组/折叠函数及回调。
- Produces: 可选 `onAddTxn`、`onImport` 展示回调；不改变 `TxnDisplayEntry` 公共逻辑。

- [ ] 添加测试：常用时间范围直接可见；平台筛选默认收起；无结果有「清除筛选」；空账本有导入/记一笔；日期与流水账脊存在且业务菜单仍可用。
- [ ] 运行流水测试，确认新增交互失败。
- [ ] 将摘要改为笔数、收入、支出三个清晰区域；常用时间 chips 外置，平台/自定义进入筛选面板。重构日期头与流水行，加入时间、细账脊、对齐金额与克制平台批注。
- [ ] 给空状态接入首页动作；保留所有详情、合并、路径、状态和来源信息。
- [ ] 运行 `flutter test test/ui/txns_view_test.dart test/ui/home_page_test.dart`，确认通过。

### Task 4: 账户总览、认领路径与详情视觉统一

**Files:**
- Modify: `lib/ui/widgets/accounts_view.dart`
- Modify: `lib/ui/pages/account_detail_page.dart`
- Modify: `lib/ui/pages/account_management_page.dart`
- Test: `test/ui/accounts_view_test.dart`
- Test: `test/ui/account_detail_page_test.dart`
- Test: `test/ui/account_management_page_test.dart`

**Interfaces:**
- Consumes: 集中主题、金额组件和现有 claim/merge 用例。

- [ ] 更新测试：账户页显示资产摘要与待认领优先级；「添加账户」「管理」「认领/校准」可达；长名称和 360dp 不溢出。
- [ ] 运行账户测试，确认新摘要断言失败。
- [ ] 用总览替代长说明卡，待认领分区优先，账户行突出余额并保留类型、校准和欠条状态；统一账户详情余额封面、管理页与空状态。
- [ ] 运行上述三个测试文件，确认通过。

### Task 5: 记一笔底部弹层与全局表单反馈

**Files:**
- Modify: `lib/ui/widgets/add_txn_dialog.dart`
- Modify: `lib/ui/widgets/txn_detail_sheet.dart`
- Modify: `lib/ui/pages/import_page.dart`
- Modify: `lib/ui/pages/settings_page.dart`
- Test: `test/ui/home_page_test.dart`
- Test: `test/ui/txn_detail_sheet_test.dart`
- Test: `test/ui/import_page_test.dart`

**Interfaces:**
- Consumes: `ManualTxnInput` / `ManualTransferInput` 保持原签名；现有导入和设置功能不变。

- [ ] 更新测试：从「记一笔」打开底部弹层，主按钮为「保存流水」，资金转移位于「更多选项」；验证原金额、账户、日期和转移输入仍正确。
- [ ] 运行首页与详情测试，确认旧 AlertDialog 交互失败。
- [ ] 将添加流水改为 `showModalBottomSheet`，按类型、金额、账户、说明、日期时间排序；高级转移折叠。统一详情、导入、设置的标题、间距和状态反馈，不触碰业务流程。
- [ ] 运行 `flutter test test/ui/home_page_test.dart test/ui/txn_detail_sheet_test.dart test/ui/import_page_test.dart`，确认通过。

### Task 6: 全量验证与最终视觉检查

**Files:**
- Modify: `README.md`（仅更新已改变的 UI 使用说明）

- [ ] 运行 `dart format` 格式化所有改动的 Dart 文件。
- [ ] 运行 `flutter analyze`，预期 `No issues found!`。
- [ ] 运行完整 `flutter test`，预期全部通过；若有既存无关失败，记录而不修改业务代码。
- [ ] 运行可用的 Flutter 设备/截图验收首页、账户与记一笔；若 SDK 或设备不可用，明确记录未完成的视觉验收。
- [ ] 更新 README 中首页导航、筛选和手动记账说明，检查 `git status`，删除验证产生的非必要文件。
