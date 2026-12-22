# 收入预期与分配计划分离设计

- 日期：2026-12-22
- 状态：目标设计，已定口径，待实施
- 适用范围：规划页信息架构、可分配现金口径、应收在规划里的位置、支出计算器入口
- 关联：
  - `docs/accounting-model.md`（报表范围与等式、期间确认、应收与预计损失）
  - `docs/superpowers/specs/2026-12-19-special-account-pool-statistics-design.md`（资金池边界、待收 / 负债特殊账户）
  - `lib/domain/derive_spending_plan.dart`（现有可支配曲线）
  - `lib/ui/pages/planning_overview_page.dart`（现有规划页）

## 1. 结论

1. **规划页拆成两个视角**：`收入预期`（条件）与 `分配计划`（决策）。
   - 收入预期：每月预期工资等确定性收入 + 待回笼债权（如未完成报销）。
   - 分配计划：攒钱计划、债务应还、开支预算。
2. **两个视角共用同一条现金曲线，不新增第二套派生**。现有
   `SpendingPlanView` 已经是这条曲线；本次只做**分类与呈现**，不改可支配金额算法。
3. **应收不是收入，是资产置换**。未完成报销只在到账月作为现金流入计一次；
   垫付当月它作为现金占用已经反映在自由现金池里，不重复扣。
4. **支出计算器作为创建 / 编辑支出计划时的参考入口**：编辑器内可调起，预填当前计划，
   结果可回填额度。规划页「更多操作」入口保留。
5. 命名：分配侧叫「分配计划」，不要再叫「资金分配」——会与现有的
   `PlanFunding`（提前留存 / 蓄水）撞车；优先留存的那套仍叫「安排资金 / 留存」。

## 2. 会计口径

两套恒等式，不能混用。

**存量恒等式**：`资产 = 负债 + 权益`，`Δ权益 = 收入 − 费用`。

垫付 1000 那一刻不是费用，是资产形态转换：

```
现金 −1000，应收 +1000  →  Δ资产 = 0，Δ权益 = 0
```

报销到账那一刻同理：`现金 +1000，应收 −1000 → Δ资产 = 0`。
所以报销本身既不产生收入，也不产生费用；只有报销金额大于垫付的部分
（利息 / 补贴性质）才算收入。这也是 `PlanKind.receivable` 被定义为
「往来的归还腿」而不是 `income` 的原因。

**流量恒等式**：`现金 = 期初 + 流入 − 流出`。

```
垫付月：  现金 −1000   （现金池立即变少，本月可分配额度随之下降）
到账月：  现金 +1000   （届时才可分配）
```

验算（期初现金 5000，月薪 10000，房租 3000，垫付 1000 下月到账）：

```
M   ：现金 5000 + 10000 − 3000 − 1000 = 11000；应收 1000；资产 12000
      权益 5000 + 10000 − 3000 = 12000  ✓
M+1 ：现金 11000 + 10000 + 1000 − 3000 = 19000；应收 0
      权益 12000 + 10000 − 3000 = 19000  ✓
```

两条规则由此得出：

- 应收**只在到账月**作为现金流入计一次；
- 垫付**只在垫付月**作为现金占用扣一次（现金池本身已经扣了）。

只要不在垫付月把应收同时记成收入，就不会重复计算，全程合计为 0。
「降低预算上限」在这里的准确含义是**降低可分配现金**，而不是永久调小消费预算额度：
消费预算（权责发生）口径下，最终由公司承担的 1000 根本不是你的消费；
把它记成消费再在到账月加回来，等于把两套口径搅在一起。

## 3. 现状与差距

| 现状 | 差距 |
|---|---|
| `derive_spending_plan.dart` 把 `PlanKind.income` 与 `PlanKind.receivable` 都归成 `_Kind.income`（`_addScopeFlows` / `_addAccountFlows` 两处） | 曲线算法本身正确（应收在到期日进、垫付已在起点现金池体现），但收入与待回笼分不开，界面无法分别呈现 |
| `SpendingPlanInstance` 只有 `kind = income / expense / saving / transfer` 与 `isBudget` / `isDebt` | 缺 `isReceivable`，无法区分工资与待回笼；缺「分配」侧的三组归属（攒钱 / 债务 / 预算已有标志位可归） |
| 规划页单列：可支配卡 → 想做的支出 → 计划实例 → 全部计划明细 | 没有「收入预期 / 分配计划」两段 |
| 计划管理页按「收入计划 / 支出计划」两页签 | 与规划页口径不统一，但本次不动 |
| 支出计算器只在规划页「更多操作」 | 创建 / 编辑支出计划时调不到 |

## 4. 信息架构

### 4.1 可分配主数（顶部卡，沿用 `_SpendableCard`）

- **本月可分配** = `SpendingPlanView.maxSpendableCents`（曲线最低点，口径不变）。
- 下方一行拆开显示：`确定性流入`　`待回笼（不计入本月）`　`硬性流出`　`分配合计`。
- `分配合计` = 攒钱留存 + 债务应还 + 预算下限（均取本区间内已进曲线的事件）。
- 预警文案沿用：预算按上限花会占用其他预算 / 若硬性支出超收入。

### 4.2 收入预期（条件）

- 确定性收入：`kind = income` 的期次，按 `TimingCertainty` 标注确定 / 大概。
- 待回笼：`isReceivable` 的期次，**单独一行，显示到账月，不进本区间流入合计**。
  未排期的未结应收仍由现有的「没有具体结清时间」提示承接。
- 只读汇总（小计 + 笔数）；逐条明细与临时调金额仍在下方「计划实例」里改。

### 4.3 分配计划（决策）

三组，每组一个小计与占比：

- 攒钱计划（`saving` 事件，`PlanFunding` 的月度留存）
- 债务（`isDebt`，`PlanKind.payable` / 借入待还）
- 开支预算（`isBudget`，`PlanBudgetNode` 的预算下限 / 上限）

「想做的支出」（草稿试算）与「计划实例」保留在分配计划区下方，
`allocation` 合计不含草稿——草稿只影响可分配主数。

### 4.4 支出计算器

- `expense_plan_editor_page` 顶部增加「算一下能花多少」入口，进入
  `SpendingPlanCalculatorPage(initialPlanId: 当前节点)`，返回值回填到目标金额字段。
- 计算器语义不变（反推：假如在某天花 X，看曲线最低点），不是必填步骤。
- 规划页「更多操作」入口保留。

## 5. 改动清单

### 5.1 派生层（不改算法，只加分类）

- `lib/domain/model/spending_plan_view.dart`
  - `SpendingPlanInstance` 增加 `bool isReceivable`；
  - `SpendingPlanView` 增加 `expectedIncomeCents`（仅 `income`）与
    `receivableCents`（仅 `receivable`）、`savingCents`（攒钱月留）、
    `budgetCents`（预算下限占位）与派生 getter `allocationCents`；
    `inflowCents` 仍为确定性收入 + 待回笼之和，保持向后兼容。
- `lib/domain/derive_spending_plan.dart`
  - `_Ev` 增加 `bool isReceivable`，`_addScopeFlows` / `_addAccountFlows` 的
    `PlanKind.receivable` 分支置 `true`；
  - 汇总两个新字段；建 `SpendingPlanInstance` 时带上 `isReceivable`。
- 不改 `_walk`、不改 `maxSpendableCents`、不改 `maxSpendableOn`。

### 5.2 规划页

- `lib/ui/pages/planning_overview_page.dart`
  - `_SpendableCard` 增加收入 / 待回笼 / 分配合计的分行；
  - 在「想做的支出」之前插入两段区块：`收入预期`、`分配计划`（均为只读汇总 + 点进详情）；
  - 分组逻辑抽成 `lib/ui/planning/allocation_groups.dart` 纯函数，便于单测。

### 5.3 计算器入口

- `lib/ui/pages/expense_plan_editor_page.dart` 顶部加「算一下能花多少」按钮；
- `SpendingPlanCalculatorPage` 增加可选回调 `onApplyAmount(int cents)` 与
  「用它作为额度」按钮：点按后回调回填并 pop，不写账本；是否超支都允许回填，由用户决定。

### 5.4 测试

- `test/domain/spending_plan_test.dart` 的 `SP-09`：应收与工资分别统计（`expectedIncomeCents`
  vs `receivableCents`）；垫付只扣当月现金池、不重复计成当月支出；应收在 12 月展示区间
  不出现，放宽到 1 月才出现且标 `isReceivable`。`SP-10`：`allocationCents` 恒等于
  `savingCents + debtRepaymentCents + budgetCents`。
- 新增 `test/ui/planning_income_allocation_test.dart`：`AG-01/AG-02` 分组纯函数，
  `AG-03` 规划页渲染出两块卡片且确定性收入单独成行；草稿不计入分配小计。
- 新增 `test/ui/expense_plan_editor_calculator_test.dart`：`EC-01` 编辑器内调起计算器、
  「用它作为额度」回填预算总额，不写账本。
- 三个原有规划页 widget 测试（`BP-04`、规划页时间范围、支出预算修订删除）因页面变高，
  懒加载列表里原先直接 `ensureVisible` 的目标要改成先滚动到构建出来，已同步调整。

### 5.5 文档

- 本文件；
- 在 `docs/accounting-model.md` 的「期间确认」补一条：应收只在到账期计入现金流入，
  垫付月在现金池体现为占用，不重复。

### 5.6 实施记录（2026-12-22）

- Phase 1–3 已在分支 `codex/income-allocation-lens` 落地。
- 注意 `budgetCents` / `debtRepaymentCents` / `savingCents` 量的是**整个约束窗口**
  （今天起约 12 个月，预算按月滚），不是只在页面选中的区间里；
  页面下方两张区块卡的笔数与金额则取 `view.instances`，是**选中区间**内的口径。
- 支出计算器的「用它作为额度」取 `view.maxSpendableCents`（负值按 0），
  不回填「某天最多能花」那个单日上限。

## 6. 不变量

1. 应收永远不进本期「确定性流入」；到账期只算一次。
2. `inflowCents == expectedIncomeCents + receivableCents`。
3. `maxSpendableCents` 的值与本次改动前逐用例相等（只加分类，不改口径）。
4. 分配计划三组小计之和 ≤ 可分配主数时差额为正；超支时由现有缺口样式标红。

## 7. 实施顺序

- Phase 1：派生分类 + 单测（5.1）。
- Phase 2：规划页两段呈现（5.2）。
- Phase 3：计算器入口与回填（5.3）。

验收：`flutter analyze` 不新增 error / warning；`flutter test` 全绿；
`tool/dev_sim.sh` 在 iPhone 17 模拟器上确认规划页两段与主数、计算器入口。

## 8. 待定

1. 待回笼是否要在顶部主数里显示为负数占用（还是只显示金额、说明「不计入本月」）。
   本稿先按「只显示金额 + 文案」，不改主数。
2. 「分配计划」是否要取代现有「计划管理」页的入口位置。本稿不动计划管理页。