# 计划规则三页、托盘重构与垫付预算占用设计

- 日期：2026-12-22
- 状态：已实施（2026-12-22）
- 范围：规划页删除、底部托盘规则、计划规则按收入 / 分配 / 债务往来三页归类、垫付占用分配预算
- 关联：
  - `docs/superpowers/specs/2026-12-22-income-allocation-lens-design.md`（收入预期 / 分配口径）
  - `docs/accounting-model.md`（应收不是收入、资产置换口径）
  - `lib/domain/model/tray_page.dart`、`lib/ui/pages/home_page.dart`
  - `lib/domain/model/plan_semantics.dart`、`lib/domain/model/plan_recurrence.dart`、`lib/domain/model/plan_budget.dart`

## 1. 结论

1. **删除规划页**：规划不再是独立展示页。原来规划页承担的支出试算并入创建 / 编辑支出计划时
   的计算器入口（`ExpensePlanEditorPage` 顶部「算一下能花多少」）；智能还款计划入口移到
   债务往来页；其余总览、收入预期 / 分配计划视角卡、想做的支出草稿、计划实例、收支日历不在
   独立页面展示。
2. **计划规则按三页管理**：收入、分配、债务往来。三页只管理**规则**（定义、额度、周期、
   分类、期间、账期等），不管理生成出来的期次、结算记录和实际流水。
3. **托盘规则**：
   - 默认托盘：首页、收入、分配、往来。
   - 首页常驻且不可移除；首页之外的展示页都可以在页面右上角「更多操作」里加入 / 移出托盘。
   - 托盘只剩首页时隐藏托盘，把「记一笔」圆钮居中显示。
4. **垫付占用分配预算**：垫付是实际占用某一块预算的。生成待收 / 报销垫付时可以关联一条要占用
   的分配预算；对应预算按 `原预算 − 垫付金额 = 实际预算` 展示，进度条末端用灰色段表示垫付占用；
   报销到账 / 核销后按金额释放。

## 2. 分类结果（四段）

### 2.1 收入（规则）

| 规则 | 现有对象 / 入口 | 覆盖内容 |
|---|---|---|
| 周期收入规则 | `PlanRecurrenceRule`（inflow，非 `savingPlan`、非 `usage=due`） | 固定工资、奖金 / 绩效、补贴 / 津贴、租金、利息、分红、理财收益、副业 / 经营、稿费、养老金 / 赡养费 |
| 一次性收入计划 | `PlanBudgetNode`（inflow，`usage=detail / subPlan`，非攒钱） | 年终奖、退税、卖闲置、红包礼金等预计会来的一笔钱 |
| 收入目标 / 收入预算 | `PlanBudgetNode`（inflow，`usage=budget`，非攒钱） | 收入目标、收入分配容器 |

**不算收入**：报销 / 待回笼（资产置换，进债务往来）、退款（冲减支出）、借入（进债务往来）、
账户互转与理财赎回本金（转移不是收入）。实际到账流水不是规则。

### 2.2 分配（规则）

| 规则 | 现有对象 / 入口 | 覆盖内容 |
|---|---|---|
| 攒钱计划 | `PlanBudgetNode` / `PlanSemantics`（goal、`savingPlan`、`periodicSaveCents`、`servesBudgetId`），周期储蓄规则（inflow + `savingPlan`） | 有目标攒钱（目标日 / 目标金额）、无目标按月存、伴生攒钱计划 |
| 支出预算 | `PlanBudgetNode`（outflow，`usage=budget`，结转策略、日均节奏） | 总预算、类目预算、子预算，日 / 周 / 月 / 年 / 自定义周期 |
| 支出计划 / 支出目标 | `PlanBudgetNode`（outflow，`usage=goal`）与 `ExpensePlanEditorPage` | 定额度做预算或定目标金额攒一笔支出、明细与子计划、提前留存 |
| 周期支出规则 | `PlanRecurrenceRule`（outflow，非 `usage=due`） | 房租、订阅、保费、水电、通讯、学费、健身等 |
| 其他活动经费 | 上述支出预算 / 支出计划里不挂类目的独立经费 | 旅游、聚会、活动经费等 |

**不算规则**：预算调拨记录、想做的支出草稿、预算修订历史、实际流水。

### 2.3 债务往来（规则）

| 规则 | 现有对象 / 入口 | 覆盖内容 |
|---|---|---|
| 往来对象 | `Party` | 公司、个人、保险等对象簿 |
| 应收 / 待收规则与排期 | `createPartySchedule`、`usage=due` + `counterpartyId` | 报销预计到账、借出款回收（一次性 / 周期） |
| 应付 / 待还规则与排期 | 同上 | 借入款还款、代垫款归还（一次性 / 周期） |
| 智能还款 / 账期规则 | `SmartRepaymentPlanProfile` | 花呗、抖音月付、京东白条、信用卡的出账日、还款日、出账日归属当期 / 下期 |

**不算规则**：欠条、垫付、借入 / 借出、收付款流水是事实，留在对象详情与首页作为记录 / 结算，
不混进规则列表。

### 2.4 不进这三个页的东西

- 物化出来的期次节点、计划实例（`SpendingPlanInstance`）
- 原规划页的可支配卡、收入预期、分配计划汇总、计划实例、收支日历、想做的支出草稿
- 「想做的支出」草稿；支出计算器（挪进创建 / 编辑支出计划）
- 结算记录、预算调拨、归档、真实流水
- 老 `RecurringRule` / `FutureFlow` / `PlanSpec` 只保留读路径兼容，不单独建页

## 3. 页面与托盘

### 3.1 页面

- 删除 `PlanningOverviewPage` 及托盘页签 `planning`；原托盘页签 `plans`、`recurring` 合并进
  收入 / 分配页，不再单独存在。
- 新增 `IncomeRulesView`（收入）与 `AllocationRulesView`（分配），复用统一计划树
  `PlanBudgetView`、语义 `PlanSemanticsView`、周期 `PlanRecurrenceView` 读取，不新增第二套状态。
- `PartyManagementView`（债务往来）保留；智能还款计划入口改为本页「更多操作」里的动作。
- 收入和分配的创建入口：
  - 收入：新建收入计划（`PlanEditorPage`）、新建周期收入（`RecurringEventEditorPage` 默认收入）。
  - 分配：新建支出计划（`ExpensePlanEditorPage`）、新建攒钱计划（`PlanEditorPage`）、
    新建周期支出（`RecurringEventEditorPage` 默认支出）。
- 分配页的支出预算节点按预算卡展示进度（含垫付占用灰段）；点开进入对应编辑器。
- 同一张卡里父子计划的进度条各自独立：父计划与每个子计划都在自己那一行下方画自己的
  进度条（按层级缩进），父计划不替子计划汇总，也没有卡片底部公共的一条；
  父子统一样式：进度条右侧只写「¥ 已发生 / ¥ 额度」，日期行只写期间，不挂类型标签。
- 计划详情摘要卡：期间一行、总额一行，下面用同款进度条（金额标签可点，进对应流水）；
  「收入已扩充预算」等说明放在进度条下方，不再夹在金额与进度之间。

### 3.2 托盘

- `TrayPage = { home, income, allocation, debts, accounts, settings }`；
  `permanent = [home]`；`pinnable = [income, allocation, debts, accounts, settings]`；
  默认配置 `{income, allocation, debts}`。
- 偏好里区分「从未配置」（读默认）与「配置为空集」（只剩首页，不回落默认）。
  旧版本存的 `planning / plans / recurring` 迁移为：保留 `debts / accounts / settings`，
  补上 `income / allocation`，并保证 `debts` 默认加入。
- 首页外的每个托盘页右上角「更多操作」都带「加入托盘 / 移出托盘」勾选项；
  非托盘独立页（如从「我的」进入）用同一套 `PageMoreMenuItems`。
- 托盘只剩首页时：不渲染 `GlassTabBar`，在底部居中显示「记一笔」圆钮（`tray-action`）。
  隐藏托盘后页面底部留白收窄，不保留托盘占位。

## 4. 垫付占用分配预算

### 4.1 数据

- `Borrowed` op 增加可选 `budgetId`：这笔待收 / 垫付占用的分配预算节点 id；空表示不占用。
  旧记录缺省为空，不迁移。
- `Borrow.budgetId` 暴露给视图。
- `AdvanceUseCase.markReimbursable` 与 `createReceivable` 接受 `budgetId`；
  待还（`createPayable`）不占用预算。
- 占用金额 = 该垫付当前未结余额 `outstandingCents`：报销到账（`repaidCents`）或核销
  （`writtenOffCents`）后自动减少 / 释放；未报销差额继续占用。
- 占用归属期间 = 垫付发生日（`borrowedAt`）落在预算周期内的部分；跨期垫付不挪到下期。

### 4.2 派生

- `BudgetEnvelope` 增加 `advanceOccupiedCents` 与占用明细 `advanceOccupations`
  （borrowId / 对象 / 金额），默认 0 / 空。
- `compatibleBudgetView`（统一节点）与 `deriveBudgetView` / `deriveBudgetViewForRange`
  （旧预算）都按上述口径汇总占用。
- 派生口径：
  - `actualBudgetCents = effectiveAllocatedCents - advanceOccupiedCents`（实际预算）
  - `spendableCents`、`availableCents`、`freeAfterCommittedCents` 都扣掉占用；
  - `progress` 以扣掉占用后的实际预算为分母；
  - 垫付不计入 `actualCents`（资产置换口径不变），只占用额度。

### 4.3 界面

- 创建待收 / 标记可报销垫付时提供「占用预算（可选）」选择器，候选为当前有效的支出预算节点；
  不选则不占用。
- 预算进度条（首页预算脚、分配页预算卡）：
  - 文案按 `原预算 − 垫付金额 = 实际预算` 展示；
  - 进度条末端用灰色段表示垫付占用（长度 = 占用 / 原预算）；
  - 有占用时展示「垫付占用」指标与占用明细入口（跳往来对象详情）。
- 垫付 / 报销本身仍归债务往来，不计入收入，不改变收支口径。

## 5. 不变量

1. 首页永远在托盘里；其余页面可以全部移出，移空后只剩首页且托盘隐藏。
2. 生成物（期次、实例、流水、结算、调拨、草稿）不进三页规则列表。
3. 应收 / 待回笼不算收入；退款不算收入；借入不算收入。
4. 垫付占用不改变 `actualCents`（不把资产置换算成支出），只改变实际预算与可用额度。
5. 未关联预算的垫付（`budgetId == null`）不影响任何预算，原有用例数值不变。
6. 删除规划页不删除任何事件，历史记录只在对应规则 / 对象 / 流水里读取。

## 6. 改动清单

### 6.1 模型与偏好

- `lib/domain/model/tray_page.dart`：新枚举、默认托盘、`resolveTrayPages`。
- `lib/ports/ui_prefs.dart`、`lib/infra/store/file_ui_prefs_store.dart`、
  `lib/application/usecases/ui_prefs.dart`：托盘偏好可空（未配置）、旧值迁移、保存空集。
- `lib/domain/theme/theme_tokens.dart`：`ThemePageKind` 增加 `income`、`allocation`（旧值保留兼容）。

### 6.2 首页与页面

- `lib/ui/pages/home_page.dart`：移除规划页签与规划页相关状态（范围药丸、可支配卡联动、
  收起进度、创建计划入口），接入收入 / 分配页签；托盘仅首页时隐藏托盘并居中「记一笔」；
  债务往来「更多操作」增加智能还款计划。
- 新增 `lib/ui/pages/income_rules_page.dart`、`lib/ui/pages/allocation_rules_page.dart`。
- `lib/ui/pages/my_page.dart`：计划管理 / 周期管理入口改为收入 / 分配 / 债务往来 / 账户管理。
- 删除 `lib/ui/pages/planning_overview_page.dart`。

### 6.3 垫付占用

- `lib/domain/model/op.dart`、`lib/domain/model/ledger_view.dart`、`lib/domain/derive.dart`：
  `Borrowed.budgetId` 链路。
- `lib/application/usecases/advances.dart`：接收并写入 `budgetId`。
- `lib/domain/model/budget_view.dart`、`lib/domain/derive_budget.dart`、
  `lib/domain/plan_budget_compatibility.dart`、`lib/application/session/ledger_session.dart`：
  占用派生与实际预算口径。
- `lib/ui/widgets/txn_edit_sheets.dart`、`lib/ui/widgets/add_open_item_dialog.dart`、
  `lib/ui/pages/open_items_page.dart`、`lib/ui/pages/party_detail_page.dart`、
  `lib/ui/widgets/budget_pace_bar.dart`、`lib/ui/pages/budget_page.dart`、
  `lib/ui/pages/home_page.dart`、分配页：选择占用预算、灰色进度段、占用指标与明细。

### 6.4 测试与验收

- 新增单测：托盘默认 / 空集 / 迁移、分类分组（收入 / 分配 / 债务 / 排除项）、
  垫付占用派生与实际预算口径、归还后释放。
- 更新受影响的页面测试（规划页删除、托盘页签改名）。
- `flutter analyze` 不新增 error / warning；`flutter test` 全绿；
  iPhone 17 模拟器验收托盘、三页规则与预算灰条。

## 7. 实施记录（2026-12-22）

- 托盘：`TrayPage` 改为 `home / income / allocation / debts / accounts / settings`，默认
  `{income, allocation, debts}`；偏好区分未配置（null 读默认）与显式空集，旧 `trayPages`
  自动迁移到 `trayPagesV2`；托盘只剩首页时隐藏 `GlassTabBar`，底部居中显示「记一笔」圆钮。
- 规划页：删除 `lib/ui/pages/planning_overview_page.dart` 及规划页签、时间范围药丸、可支配卡、
  收入预期 / 分配计划视角卡、想做的支出草稿、计划实例、明细浮层与旧计划丢弃入口；支出计算器
  保留在支出计划编辑器内（首页旧工具入口仍可打开计算器）；智能还款计划入口移到债务往来
  「更多操作」；「我的」入口改为收入 / 分配 / 债务往来 / 账户管理 / 设置。
- 规则三页：新增 `lib/ui/pages/rule_management_page.dart`（`PlanRulesView` 以及独立
  `IncomeRulesPage` / `AllocationRulesPage`）。收入页只列周期收入与非攒钱流入规则；分配页列
  攒钱计划（含周期储蓄）、支出预算 / 支出计划（预算节点带进度条）、周期支出规则；债务往来沿用
  `PartyManagementView`；物化期次、结算记录与流水不进规则列表。
- 垫付占用：`Borrowed.budgetId` → `Borrow.budgetId` → `BudgetEnvelope.advanceOccupiedCents` /
  `advanceOccupations`；实际预算 = 原预算 − 垫付占用，`spendableCents` / `availableCents` /
  `freeAfterCommittedCents` 同步扣减；占用按当前未结余额计，到账 / 核销后自动释放。垫付标记与
  新建待收对话框可选占用预算；预算进度条末端画灰色占用段，并展示原预算公式。
- 验收：`flutter analyze` 无新增 error / warning；`flutter test` 全绿（1984 通过，8 跳过）；
  iPhone 17 模拟器集成测试 `integration_test/rule_pages_tour_test.dart` 通过：默认托盘四页、
  收入 / 分配 / 往来页面可打开、逐一移出托盘后只剩首页隐藏托盘且记一笔居中、从「我的」加回托盘。
