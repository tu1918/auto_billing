# 规划效果边界改造 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 让未来收支和专项目标只提出需求，只有明确的资金安排才改变消费额度或可支配资金，并让预算、预测和日历从同一组事实推导。

**Architecture:** 保留现有未来收支、周期规则、专项目标和预算计划，新增事件式资金安排作为需求与资金/预算之间的唯一桥梁。先替换领域推导并保留旧入口的兼容测试，再改创建交互，最后由统一的每日资金视图驱动日历。自动安排不在第一版新增调度器；未来调度器只调用同一个创建安排用例。

**Tech Stack:** Flutter、Dart、现有事件账本 op、纯函数派生、Flutter widget test。

**Spec:** `docs/superpowers/specs/2026-12-15-planning-effects-boundary-design.md`

## Global Constraints

- 不把创建或编辑计划写成预算、账户、预留或实际流水的变更。
- 不删除已经存在的用户事实来简化推导；新规则改变的是以后解释事实的方式。
- 自动行为不得拥有独立写路径。它只能创建与手动操作相同的数据。
- 没有预算上限表示为“不限制”，没有账户数据表示为“未知”，二者都不能用整数零代称。
- 金额继续使用整数分；所有日期按本地自然日，区间继续左闭右开。
- 新领域行为先由无 UI 的派生测试覆盖；账户功能关闭的路径必须单独测试。
- 每个任务完成时测试通过并提交一次；不要等全部改造完成才恢复可运行状态。

---

### Task 1：固定需求没有现状效果的边界

**Files:**
- Create: `test/domain/planning_effects_boundary_test.dart`
- Modify: `lib/domain/model/planning_view.dart`
- Modify: `lib/domain/model/plan_view.dart`
- Test: `test/domain/planning_effects_boundary_test.dart`

**Interfaces:**
- Consumes: 现有 `LedgerSession`、`deriveBudgetView`、`deriveRollingForecast`、`derivePlanView` 和账本 op。
- Produces: 一条可执行的不变量：只改变计划和需求时，所有现状视图逐字段不变。后续任务用同一组测试防止效果重新混进计划。

- [ ] **Step 1：写出失败的关系测试。**

在测试中建立余额、一个支出预算和一笔已发生的支出。依次记录以下快照：创建未来支出、把它加入一个带截止日的支出目标、创建攒钱目标并填写每月留存建议、修改目标日期、关闭目标。每个动作后重新取得账户可用视图、`session.budgetNow` 和当日滚动预测的“已确定资金”部分，断言它们与动作前相等。条件收入单列一个测试，断言它增加预测中的条件项而不增加基础资金的任一层。

- [ ] **Step 2：运行并确认旧行为使测试失败。**

Run: `flutter test test/domain/planning_effects_boundary_test.dart`

Expected: 带留存建议的目标使预算或基础预测发生变化，测试在对应字段处失败。

- [ ] **Step 3：在视图中拆开需求和完成的资金。**

在 `plan_view.dart` 给资金摘要增加 `requiredCents`、`providedByReservationsCents`、`conditionallyProvidedCents` 和 `gapCents`。它们只从显式预留、实际转给目标的收入和目标需求计算。保留现有 `monthlyContributionCents` 字段作为 `suggestedMonthlyCents` 的来源，不在这个模型里把它当成实际提供。`PlanningView` 不再向预算暴露可扣除的 `monthlyContributionCents`。

- [ ] **Step 4：先阻断两条活动效果，保留只读建议。**

在 `deriveBudgetView` 删除“遍历 `planning.fundings` 并从支出预算扣出 `reservedTotal`”的分支；把预算页面原来读取的建议让出额改为只显示在需求旁边。滚动预测不得把目标建议的每月留存加入已确定流出。完整替代由 Task 2 的资金安排提供。

- [ ] **Step 5：重新运行关系测试。**

Run: `flutter test test/domain/planning_effects_boundary_test.dart test/domain/budget_derive_test.dart test/domain/rolling_forecast_test.dart`

Expected: 新关系测试通过；旧测试中把建议当作已发生效果的断言被删除或改成对建议区间的断言。

- [ ] **Step 6：提交。**

```bash
git add lib/domain/model/planning_view.dart lib/domain/model/plan_view.dart lib/domain/derive_budget.dart lib/domain/derive_rolling_forecast.dart test/domain/planning_effects_boundary_test.dart test/domain/budget_derive_test.dart test/domain/rolling_forecast_test.dart
git commit -m "refactor: separate planning demands from financial effects"
```

### Task 2：增加显式资金安排及其账本 op

**Files:**
- Create: `lib/domain/model/funding_allocation.dart`
- Create: `lib/domain/funding_allocation_effects.dart`
- Create: `lib/application/usecases/funding_allocation.dart`
- Modify: `lib/domain/model/op.dart`
- Modify: `lib/domain/model/ledger_view.dart`
- Modify: `lib/domain/derive.dart`
- Test: `test/domain/funding_allocation_test.dart`
- Test: `test/domain/funding_allocation_op_test.dart`
- Test: `test/application/funding_allocation_test.dart`

**Interfaces:**
- Consumes: `LedgerTx.append`、账户事实、`Plan`、`BudgetPlan` 和自然日区间。
- Produces:

```dart
sealed class FundingSource {}
final class SpendingAllowanceSource extends FundingSource {
  const SpendingAllowanceSource(this.budgetPlanId);
  final String budgetPlanId;
}
final class FreeFundsSource extends FundingSource {
  const FreeFundsSource();
}
final class ExpectedIncomeSource extends FundingSource {
  const ExpectedIncomeSource(this.flowId, this.occurrenceDate);
  final String flowId;
  final DateTime occurrenceDate;
}

final class FundingAllocation {
  const FundingAllocation({
    required this.id,
    required this.demandId,
    required this.source,
    required this.amountCents,
    required this.startsOn,
    required this.endsOn,
    required this.revokedFrom,
  });
  final String id;
  final String demandId;
  final FundingSource source;
  final int amountCents;
  final DateTime startsOn;
  final DateTime endsOn;
  final DateTime? revokedFrom;
}
```

- [ ] **Step 1：为来源语义写表驱动测试。**

测试分别固定三条规则：`SpendingAllowanceSource` 只改变所指预算在相交周期中的安排额；`FreeFundsSource` 只增加自由资金预留；`ExpectedIncomeSource` 只增加条件安排。每种来源都断言不创建 `Txn`、不改变账户余额。测试零或负金额、空区间、未知目标、未知来源和从已经到期的周期收回安排均被拒绝。

- [ ] **Step 2：增加两个持久化动作。**

在 `Op` 增加 `FundingAllocationCreated` 和 `FundingAllocationRevoked`。创建保存完整不可变安排；收回只保存 `allocationId` 和生效日，生效日不得早于该安排已经开始的最后一个周期。JSON 往返保留三种来源；未知来源类型反序列化时拒绝整个 op，避免把来自新版本的数据解释成无来源金额。把两个动作接入 fold 和 `LedgerView` 的单向查询，不改旧 op 的编号。

- [ ] **Step 3：实现一个没有政策判断的纯函数归并器。**

`funding_allocation_effects.dart` 输入区间和安排快照，输出三类互不混用的条目：预算周期减额、资金预留和收入安排。有效区间取 `[startsOn, revokedFrom ?? endsOn)`，金额始终是这条安排在整个有效区间上的全额。预算来源的区间必须正好是一条有限支出预算的一个周期；跨几个周期就保存几条安排，归并器不能按月均摊、按天折算或继续向后生成。没有账户来源的资金预留可以让有效区间覆盖一段日期，在释放前始终占用这一笔金额。函数不认识“自动”“目标默认值”或“先扣其他预算”。

- [ ] **Step 4：提供一个原子用例。**

`FundingAllocationUseCase.allocate` 在同一个 `LedgerTx` 中检查来源存在、目标存在、金额和时间，只 append 创建 op。`revoke` 同理只 append 收回 op。消费预算来源必须已设置非空支出上限；当前资金来源不要求有账户；预期收入来源只接受未结收入期次。余额是否足够返回可行性结果，不阻止用户记录一项明确的预留承诺。

- [ ] **Step 5：运行领域和用例测试。**

Run: `flutter test test/domain/funding_allocation_test.dart test/domain/funding_allocation_op_test.dart test/application/funding_allocation_test.dart`

Expected: 全部通过；测试中的账本流水数量在创建和收回安排前后相同。

- [ ] **Step 6：提交。**

```bash
git add lib/domain/model/funding_allocation.dart lib/domain/funding_allocation_effects.dart lib/application/usecases/funding_allocation.dart lib/domain/model/op.dart lib/domain/model/ledger_view.dart lib/domain/derive.dart test/domain/funding_allocation_test.dart test/domain/funding_allocation_op_test.dart test/application/funding_allocation_test.dart
git commit -m "feat: add explicit funding allocations"
```

### Task 3：让预算应用明确减额，而不拥有资金来源

**Files:**
- Modify: `lib/domain/model/budget_view.dart`
- Modify: `lib/domain/derive_budget.dart`
- Modify: `lib/application/session/ledger_session.dart`
- Modify: `lib/ui/pages/budget_page.dart`
- Modify: `lib/ui/widgets/budget_entry_dialog.dart`
- Test: `test/domain/budget_allocation_test.dart`
- Test: `test/ui/budget_page_test.dart`

**Interfaces:**
- Consumes: Task 2 的预算周期减额。
- Produces: `BudgetEnvelope.planAllocatedCents`、`availableBeforePlansCents` 和 `overAllocatedCents`；`spendableCents` 只扣明确分配给这个预算周期的金额。

- [ ] **Step 1：固定三种不同状态。**

写三个预算派生测试。基础额度 1000 且没有安排，消费者额度是 1000；明确设置上限 0，消费者额度是 0 且预算存在；基础额度 1000 安排 1200，基础额度仍为 1000，安排额为 1200，超排为 200，不显示负的 0 可用额度。再写一个测试：普通目标修改期间或建议留存，不改变这三个数。

- [ ] **Step 2：替换预算里的计划耦合。**

删除 `deriveBudgetView` 从 `planning.fundings` 和 `defaultTotalOutflowId` 推导扣减的分支。改为取得 Task 2 的有效预算减额，按 `budgetPlanId` 和预算周期归并。保留预算调拨作为独立来源计入额度；测试一条调拨和一条计划安排同时存在时分别显示，不互相覆盖。

- [ ] **Step 3：保留超排，不截断成零。**

在 `BudgetEnvelope` 以基础额度加结转减计划安排计算 `availableBeforePlansCents`，再计算可消费空间。把旧的 `overReservedCents` 改为明确的 `overAllocatedCents`。进度条在超排时显示“可用额度已经安排完，另有 ¥X 未覆盖”，而不是把安排额缩到基础额度。预算编辑仍可改版本金额；计划安排不会写回版本快照。

- [ ] **Step 4：更新预算页读取方式。**

预算卡分别显示“基础上限”“已为计划安排”“还可消费”。有安排时提供“查看安排”，打开 Task 5 的安排列表；没有安排时不出现“计划让出”暗示。保留手动预算调拨入口，名称仍为“预算调拨”，不把调拨到攒钱目标当作预算调拨。

- [ ] **Step 5：运行预算测试。**

Run: `flutter test test/domain/budget_allocation_test.dart test/domain/budget_derive_test.dart test/domain/budget_transfer_test.dart test/ui/budget_page_test.dart`

Expected: 全部通过，预算中只有资金安排能够形成计划安排额。

- [ ] **Step 6：提交。**

```bash
git add lib/domain/model/budget_view.dart lib/domain/derive_budget.dart lib/application/session/ledger_session.dart lib/ui/pages/budget_page.dart lib/ui/widgets/budget_entry_dialog.dart test/domain/budget_allocation_test.dart test/domain/budget_derive_test.dart test/domain/budget_transfer_test.dart test/ui/budget_page_test.dart
git commit -m "refactor: derive budget reductions from explicit allocations"
```

### Task 4：把“没有上限”和“没有资金数据”变成正常结果

**Files:**
- Create: `lib/domain/model/spending_guidance.dart`
- Create: `lib/domain/derive_spending_guidance.dart`
- Modify: `lib/application/session/ledger_session.dart`
- Modify: `lib/ui/pages/home_page.dart`
- Modify: `lib/ui/widgets/budget_pace_bar.dart`
- Test: `test/domain/spending_guidance_test.dart`
- Test: `test/ui/home_spending_guidance_test.dart`

**Interfaces:**
- Consumes: `BudgetEnvelope`、Task 2 的资金预留、账户派生结果和实际流水。
- Produces:

```dart
enum GuidanceValueState { value, unlimited, unknown }

final class GuidanceValue {
  const GuidanceValue.value(this.cents) : state = GuidanceValueState.value;
  const GuidanceValue.unlimited() : cents = null, state = GuidanceValueState.unlimited;
  const GuidanceValue.unknown() : cents = null, state = GuidanceValueState.unknown;
  final int? cents;
  final GuidanceValueState state;
}

final class SpendingGuidance {
  const SpendingGuidance({
    required this.period,
    required this.totalAllowance,
    required this.categories,
    required this.freeFunds,
    required this.usableNow,
  });
  final BudgetPeriod? period;
  final GuidanceValue totalAllowance;
  final Map<String, GuidanceValue> categories;
  final GuidanceValue freeFunds;
  final GuidanceValue usableNow;
}
```

- [ ] **Step 1：写出并列约束的测试。**

一份没有预算但有已知自由资金的场景，`totalAllowance` 是 `unlimited`，`freeFunds` 是具体金额，`usableNow` 取实际资金约束。有预算而没有账户数据时，前两项仍分别计算，`freeFunds` 是 `unknown`，不能把 `usableNow` 写成预算余额。两者都有时取较小值；任一应为具体值的前置条件缺失时，结果保留未知，不默认零。

- [ ] **Step 2：实现消费指导派生器。**

总支出预算决定总上限；类目预算保留为独立上限。`usableNow` 只在存在总上限且存在可确认资金时计算一个全消费可用数，同时报告是哪一项先到上限。没有总预算时只报告各笔已知约束。资金预留从自由资金扣除一次；预算安排只出现在预算一侧。

- [ ] **Step 3：处理无预算的消费显示。**

把首页预算卡的“没有预算，去创建”改成“消费未设上限”。如果同时有自由资金，仍显示今天实际能用多少；如果没有资金数据，显示“未设置消费上限，可用资金未知”。保留创建入口，但它是可选操作。明确零上限走普通预算条并显示已无可用额度。

- [ ] **Step 4：把预算节奏限制在有限上限上。**

`BudgetPaceBar` 只在预算总额为具体值时显示进度和节奏。`unlimited` 显示约束说明，不画满条或空条；`unknown` 显示缺少哪项数据。资金预留改变自由资金时显示其来源，不把它伪装成预算花费进度。

- [ ] **Step 5：运行派生与界面测试。**

Run: `flutter test test/domain/spending_guidance_test.dart test/domain/budget_pace_test.dart test/ui/home_spending_guidance_test.dart test/ui/budget_pace_bar_test.dart`

Expected: 所有 `unlimited` 和 `unknown` 路径都不包含伪造的零，已知资金和已知预算的同时约束结果正确。

- [ ] **Step 6：提交。**

```bash
git add lib/domain/model/spending_guidance.dart lib/domain/derive_spending_guidance.dart lib/application/session/ledger_session.dart lib/ui/pages/home_page.dart lib/ui/widgets/budget_pace_bar.dart test/domain/spending_guidance_test.dart test/domain/budget_pace_test.dart test/ui/home_spending_guidance_test.dart test/ui/budget_pace_bar_test.dart
git commit -m "feat: distinguish unlimited budgets from unknown funds"
```

### Task 5：把创建的下一步做成可跳过的资金安排

**Files:**
- Create: `lib/ui/widgets/funding_plan_sheet.dart`
- Create: `lib/ui/widgets/funding_source_picker.dart`
- Modify: `lib/ui/widgets/planning_entry_dialog.dart`
- Modify: `lib/ui/pages/plan_detail_page.dart`
- Modify: `lib/ui/widgets/planning_calendar_card.dart`
- Modify: `lib/ui/pages/planning_page.dart`
- Test: `test/ui/funding_plan_sheet_test.dart`
- Test: `test/ui/planning_create_flow_test.dart`

**Interfaces:**
- Consumes: Task 2 的 `FundingAllocationUseCase` 和 Task 4 的消费指导。
- Produces: 一套创建需求与创建安排共用的 sheet；保存需求的结果即使没有安排也成功。

- [ ] **Step 1：先测两步不会合并成一步。**

创建一笔未来支出后选择取消第二步，断言只增加一条未来收支和零条安排，预算与自由资金的测试快照不变。再次进入并用有限总预算安排 300，断言新增一条预算来源安排，预算减少 300，自由资金不变。安排当前资金 300 时做到相反。选择预期收入时只增加条件项。

- [ ] **Step 2：建立安排预览模型。**

`FundingPlanSheet` 在保存前直接调用同一个纯派生归并器生成前后对照，显示预算某周期的可消费额度从多少变多少，或自由资金从多少变多少。没有数值时显示“余额未知”；字段不能为了排版把未知替换为 `¥0`。Sheet 的确认按钮只写调用方提交的来源和金额，不自行修改任何视图。

- [ ] **Step 3：让预算来源要求明确的上限。**

`FundingSourcePicker` 只列有具体支出的预算。选到只有类目上限的预算时，预览只改变该类目，不宣称降低全部消费。没有任何有限预算时，提供“先设置消费上限”和另外两种来源，不能把无限额度减 300 后显示为无限。用户取消创建预算后返回来源选择，已经填写的金额保留在 sheet 状态里。

- [ ] **Step 4：检查现有资金的可行性，不替用户做决定。**

有账户时，来源选择显示扣除已预留后的可用金额。输入超过可用金额允许继续编辑，但预览写明“将预留超过当前可用资金的后 X”，只有用户再次确认才保存。账户功能关闭时显示“可用余额未知，将记为逻辑预留”，不预填一个余额，也不推导每月能攒多少；金额与起止日期由用户填写。

- [ ] **Step 5：从所有创建入口进入同一个第二步。**

未来支出、专项目标及已有支出计划都调用同一个 `FundingPlanSheet`。创建需求成功但安排失败时保留需求并显示失败原因；不撤销需求。安排成功时关闭 sheet 并返回新增安排的标识。普通未来收入不强制经过安排；它在需求详情里提供“指定给一个目标”，走同一个用例。

- [ ] **Step 6：运行交互测试。**

Run: `flutter test test/ui/funding_plan_sheet_test.dart test/ui/planning_create_flow_test.dart test/ui/planning_page_test.dart test/ui/plan_pages_test.dart`

Expected: 四类入口产生相同安排 op；取消、后端拒绝和部分完成都不会制造一项额外效果。

- [ ] **Step 7：提交。**

```bash
git add lib/ui/widgets/funding_plan_sheet.dart lib/ui/widgets/funding_source_picker.dart lib/ui/widgets/planning_entry_dialog.dart lib/ui/pages/plan_detail_page.dart lib/ui/widgets/planning_calendar_card.dart lib/ui/pages/planning_page.dart test/ui/funding_plan_sheet_test.dart test/ui/planning_create_flow_test.dart test/ui/planning_page_test.dart test/ui/plan_pages_test.dart
git commit -m "feat: add an explicit funding step to planning"
```

### Task 6：从账本和安排派生一张可用于日历的资金时间线

**Files:**
- Create: `lib/domain/model/cash_timeline.dart`
- Create: `lib/domain/derive_cash_timeline.dart`
- Modify: `lib/application/session/ledger_session.dart`
- Test: `test/domain/cash_timeline_test.dart`
- Test: `test/domain/cash_timeline_lifecycle_test.dart`

**Interfaces:**
- Consumes: 实际流水、账户数据、资金安排、未来收支和 Task 4 的消费指导。不得调用 UI 的日历条目转换函数。
- Produces: 左闭右开的 `CashTimeline`、按自然日的资金层、条件层，以及带原因和类型的 `TimelineImpact`。每个值带有计算它的输入标识，详情可以反查原因。

- [ ] **Step 1：写出付款不会扣两次的完整生命周期测试。**

今天可用 5000，为 20 日的一笔支出预留 2000。1 日到 19 日自由资金为 3000，基础预测在 20 日付款后为 8000（假设另有余额）而自由资金仍为 8000 中的对应部分；付款关联成功后，安排结束、账户余额减少 2000，自由资金从 3000 变为 1000，不出现先减预留再减整笔支出造成的 1000 之外的额外扣除。取消付款前，安排可以释放，自由资金恢复。

- [ ] **Step 2：为一笔安排建立影响区间，而不是一个标记。**

`CashTimeline` 分别提供 `baseFunds`、`confirmedForecast`、`conditionalForecast` 和 `spendingAllowance`。预算安排只进入相应周期的 `spendingAllowance`，区间覆盖该周期。资金预留进入 `baseFunds` 的扣项，区间从生效日开始到执行、释放或到期。未来未安排支出只进入 `confirmedForecast`；预期收入安排只进入 `conditionalForecast`，基础层不读取它。

- [ ] **Step 3：连接实际付款和预留。**

当实际支出已经通过现有结算证据关联到需求且该需求有当前周期预留时，派生器把付款视为消耗该预留并结束其占用。没有关联证据时，不根据金额和日期猜测哪笔预留被花掉，两者并列展示并提示目标仍未完成。转化关系的测试同时覆盖全部一次和部分付款；部分付款只消耗对应金额，余下预留继续存在。

- [ ] **Step 4：固定预测的分层规则。**

已承诺和普通计划的未来收支都只进入“已确认预测”这一预测层，但各自保留 certainty；固定或预计不因此变成账本事实。待收收入即使在 Task 2 被安排给目标，仍只进入条件层，除非它在测试日期前已经有实际到账事实。事实层在查询日取最近实际结果，不把之后发生的流水倒灌进今天。

- [ ] **Step 5：运行纯领域测试。**

Run: `flutter test test/domain/cash_timeline_test.dart test/domain/cash_timeline_lifecycle_test.dart`

Expected: 通过；测试不创建 widget，逐日快照能直接指出每项变化由哪条事实或安排造成。

- [ ] **Step 6：提交。**

```bash
git add lib/domain/model/cash_timeline.dart lib/domain/derive_cash_timeline.dart lib/application/session/ledger_session.dart test/domain/cash_timeline_test.dart test/domain/cash_timeline_lifecycle_test.dart
git commit -m "feat: derive cash and allowance timelines"
```

### Task 7：用影响区间替换只记发生日的日历卡

**Files:**
- Create: `lib/ui/widgets/cash_timeline_card.dart`
- Create: `lib/ui/widgets/timeline_impact_detail.dart`
- Modify: `lib/ui/pages/home_page.dart`
- Modify: `lib/ui/pages/planning_page.dart`
- Modify: `lib/ui/pages/plan_detail_page.dart`
- Delete: `lib/ui/widgets/planning_calendar_card.dart`
- Test: `test/ui/cash_timeline_card_test.dart`
- Test: `test/ui/planning_calendar_migration_test.dart`

**Interfaces:**
- Consumes: Task 6 的 `CashTimeline`；不再从 `FutureFlow` 直接拼日期条目。
- Produces: 月历上的每日结果和可展开的影响区间。没有草稿时直接显示时间线；编辑草稿通过一个仅叠加到显示层的临时输入进入同一派生器，不另造日历规则。

- [ ] **Step 1：先测月历格里的值来自时间线。**

同一天的月历格同时显示当天可自由支配资金、当天消费上限状态和条件收入提示。没有预算时预算位置写“不限额”；没有账户数据时资金位置写“未知”。打开今天时显示当前事实；打开未来日时明确标为预测。点击实际支出能看到付款前后资金，以及消耗了哪笔预留或为什么未关联。

- [ ] **Step 2：用区间表示不同性质的影响。**

资金预留横跨开始到付款、释放或取消；预算减额横跨对应预算周期；条件收入用与基础资金明显不同的层显示，不填实基础资金曲线。实际付款和收入只作为事实点，后续影响由之后各日的余额表达。区间在同一泳道重叠时允许并列和展开，不把金额相加成一条虚构事件。

- [ ] **Step 3：把首页放在“接下来怎么花”的问题上。**

首页卡顶部给“今天可用”及原因：先到哪一个限制、还剩多少。下方默认展开未来七天的最低自由资金点和最可能触发缺口的区间；其后的计划。点击任一区间使用 `TimelineImpactDetail` 解释它降低消费空间、占用资金还是只是预测。详情里的“调整安排”打开对应安排，不修改原始计划。

- [ ] **Step 4：让编辑预览走同一条派生。**

计划编辑页把未保存草稿表达为临时的需求或安排输入，传给 `deriveCashTimeline`。保存前能看新日期或金额怎样改变未来；它不显示为账本事实。取消编辑后丢弃草稿输入，不调用安排用例。

- [ ] **Step 5：删除旧的单向转换并跑回归。**

移除 `planningCalendarEntriesFromFlows` 和只含金额、日期、颜色的事件模型。迁移现有 widget 测试时保留场景名称，但断言改为时间线上的来源和区间；不要复制旧转换函数以兼容测试。

Run: `flutter test test/ui/cash_timeline_card_test.dart test/ui/planning_calendar_migration_test.dart test/ui/planning_page_test.dart test/ui/home_spending_guidance_test.dart test/ui/plan_pages_test.dart`

Expected: 全部通过；页面不再能从 `FutureFlow` 直接生成脱离预算和资金的时间线。

- [ ] **Step 6：提交。**

```bash
git add lib/ui/widgets/cash_timeline_card.dart lib/ui/widgets/timeline_impact_detail.dart lib/ui/pages/home_page.dart lib/ui/pages/planning_page.dart lib/ui/pages/plan_detail_page.dart lib/ui/widgets/planning_calendar_card.dart test/ui/cash_timeline_card_test.dart test/ui/planning_calendar_migration_test.dart test/ui/planning_page_test.dart test/ui/home_spending_guidance_test.dart test/ui/plan_pages_test.dart
git commit -m "feat: show financial impact intervals in the calendar"
```

### Task 8：为旧目标提供一次可见的转换，并移除旧推导入口

**Files:**
- Create: `lib/domain/legacy_planning_allocation.dart`
- Create: `lib/application/usecases/adopt_legacy_planning_allocation.dart`
- Create: `lib/ui/widgets/legacy_allocation_adoption_sheet.dart`
- Modify: `lib/domain/model/plan.dart`
- Modify: `lib/domain/model/plan_view.dart`
- Modify: `lib/domain/derive_planning.dart`
- Modify: `lib/ui/pages/planning_page.dart`
- Test: `test/domain/legacy_planning_allocation_test.dart`
- Test: `test/application/adopt_legacy_planning_allocation_test.dart`
- Test: `test/ui/legacy_allocation_adoption_test.dart`

**Interfaces:**
- Consumes: 旧目标上的 `sinkingMode`、`fundedByBudgetId`、`periodicSaveCents` 和每月反推结果。
- Produces: 只在迁移读取阶段存在的建议转换列表。用户确认后，每条通过 Task 2 的普通用例创建资金安排；计划字段本身保持可读，作为“希望的安排方式”，不再触发推导。

- [ ] **Step 1：为旧数据写等价但无自动效果的测试。**

构造旧版目标、唯一默认总预算和没有外部提供金额的数据。断言转换建议仍算出原先当时选中的预算和每期金额，便于用户理解旧行为；仅读取建议不改变预算和资金。建议按预算周期逐条列出。确认某周期建议后，只产生该周期的一条普通 `FundingAllocationCreated`，对应预算值的减少量与旧算法逐分一致。拒绝建议或尚未确认的其他周期不产生 op。

- [ ] **Step 2：限制转换的范围，不替用户承诺未来。**

转换列表只包含当前和尚未开始的有限周期，过去周期不回写也不重算为新安排。已结束、已关闭或没有所需有限预算的目标不出自动确认入口；可以显示说明，留待用户以后手动安排。用户一次只确认明确列出的周期，界面显示每个周期的目标、预算、金额和截止日。选择“以后再说”只关闭提示，不写偏好，也不表示永久忽略。

- [ ] **Step 3：把建议读取与运行中推导分开。**

旧目标字段仍在 `PlanSpec` 中并能反序列化。`legacy_planning_allocation.dart` 只把旧规则翻译成建议值，不进入 `deriveBudgetView`、`deriveSpendingGuidance` 或 `deriveCashTimeline`。计划详情把这些值标为“建议”，与已安排金额分开；新创建目标可以记录建议但无须生成转换提示。

- [ ] **Step 4：移除残余隐式入口。**

搜索 `monthlyContributionCents`、`reservedForPlansCents`、`fundedByBudgetId` 和 `defaultTotalOutflowId` 的运行期读取位置，除旧数据转换和只读建议以外全部删除。新增测试在源码层只检查导出接口，不断言具体行号：所有预算和资金时间线的输入中都不存在直接接收 `PlanFunding` 的入口。

- [ ] **Step 5：运行迁移和全量规划回归。**

Run: `flutter test test/domain/legacy_planning_allocation_test.dart test/application/adopt_legacy_planning_allocation_test.dart test/ui/legacy_allocation_adoption_test.dart test/domain test/application`

Expected: 迁移测试通过；只更新计划不再改变任何现实效果，只有确认转换或手动安排才创建 Task 2 的 op。

- [ ] **Step 6：提交并做本阶段验收。**

```bash
git add lib/domain/legacy_planning_allocation.dart lib/application/usecases/adopt_legacy_planning_allocation.dart lib/ui/widgets/legacy_allocation_adoption_sheet.dart lib/domain/model/plan.dart lib/domain/model/plan_view.dart lib/domain/derive_planning.dart lib/ui/pages/planning_page.dart test/domain/legacy_planning_allocation_test.dart test/application/adopt_legacy_planning_allocation_test.dart test/ui/legacy_allocation_adoption_test.dart
git commit -m "feat: adopt legacy plan deductions as explicit allocations"
```

最后运行：

```bash
flutter test
flutter analyze
```

人工验收只用四个场景：创建但不安排、只降低预算、只预留资金、安排后实际付款。每个场景都在首页、预算页、规划页和日历查看同一份结果；任一页面出现与其他页面不同的“今天可花”都视为未完成。
