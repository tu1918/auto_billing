# 计划预算生命周期与入口收敛实施计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 把已经能够创建的计划预算树补成可持续维护、可以迁移真实页面并最终接入账户结算的一套模型。

**Architecture:** 计划预算仍是唯一写模型。节点保存总额、自己直接负责的额度和时间投影；父节点通过直接子项分配额度，差额自动成为未分配额度。页面只提交领域命令并从统一读模型取数据。周期实例、实际收支、资金预留、覆盖、账户划转和内部借用都在各自领域产生事实，通过节点 ID 关联，不修改预算树来伪造执行结果。

**Tech Stack:** Flutter、Dart、现有只追加事件账本、纯领域派生函数、注入时钟与 ID 的 `LedgerSession`、`flutter test`。

**Spec:**
- `docs/superpowers/specs/2026-12-15-dual-budget-tree-account-model-design.md`
- `docs/superpowers/specs/2026-12-15-plan-budget-creation-convergence-design.md`

## Global Constraints

- 每个计划恰好对应一笔预算，两者始终使用同一个节点 ID。
- 同一方向才允许父子分配；收入额度不能直接分给支出节点。
- 对每个节点始终满足：`总预算 = 自己直接负责 + 直接子项分配之和 + 未分配`。
- 未分配和自己直接负责的额度都不是同一种东西；只有自己直接负责的部分产生计划行为。
- 父节点某日的金额是自己直接部分的投影加上子节点汇总，不能再次投影已经分给子项的钱。
- 子节点期间必须完全位于每个祖先节点的期间内，投影日期必须位于节点期间内。
- 金额始终使用整数分；平摊余数固定由最后一天承接。
- 预算创建、修订、自己负责额度调整和父子重分配均不得改变账户余额、预留、收款或支出。
- 每个改变多个节点的决定只产生一个领域事件；读取者不能看到额度守恒被暂时打破的中间状态。
- 永久重分配、内部借用、账户划转和实际收付是不同事实。本轮不把借用写成普通重分配。
- 页面、Widget 和页面控制器不得直接追加事件，也不得调用按页面命名的旧写用例。
- 先写失败测试，再实现最小行为；每项完成后运行定向测试和相关回归测试，并在消息中说明原因为何允许提交后再提交。

---

## 领域边界

本计划把完整系统分成五个有明确所有者的领域：

| 领域 | 回答的问题 | 拥有的写模型 |
|---|---|---|
| 计划预算 | 钱准备由谁用、用途是什么、何时用 | 节点、额度分配、自己负责部分、投影、关闭和移动 |
| 计划语义 | 谁能分类、从哪个账户付、多久重复一次 | 分类、往来对象、账户偏好、承诺程度及重复规则 |
| 账户与结算 | 钱在哪里、已经承诺给谁、实际是否收到或付出 | 余额、预留、覆盖、划转、到账和支付 |
| 历史与查询 | 当时为什么这样决定，现在完成到哪里 | 不可变决定记录和统一派生查询，不保存第二份事实 |
| 兼容迁移 | 旧计划、目标和预算如何进入统一模型 | 旧事实到统一状态的转换、来源保留和封口检查 |

领域之间只传稳定 ID 与明确命令。计划预算命令不能顺带创建账户事实；账户命令不能改写预算归属，除非用户同时明确提交了对应的预算命令。

## 第一阶段：可维护的预算树

这一阶段完成后，一个节点可以改名、改期间和投影、调整总额，可以在自己和未分配之间移动额度，也可以在直接子项之间划转、收回或追加，同时保持所有树不变量。它是后续历史、页面和账户接入的共同基础。

### Task 1: 明确三种额度并更新执行投影

**Files:**
- Modify: `lib/domain/model/plan_budget.dart`
- Modify: `lib/domain/derive_plan_budget.dart`
- Test: `test/application/plan_budget_lifecycle_test.dart`（新建）
- Test: `test/domain/plan_budget_rules_test.dart`（新建）

**Interfaces:**

```dart
final class PlanBudgetNode {
  PlanBudgetNode({
    required this.id,
    required this.title,
    required this.direction,
    required this.amountCents,
    this.ownAmountCents,
    required this.period,
    this.parentId,
    this.projection,
  });

  final int amountCents;
  final int? ownAmountCents;
}

PlanBudgetView:
  int ownAmountAt(String id)
  int allocatedByParent(String id)
  int availableAt(String id)

PlanBudgetDayView:
  int ownAmountOf(String id)
  int amountOf(String id)
```

- [x] **Step 1:** 为三种合法状态写失败测试：叶子全由自己负责、容器没有自己负责部分、父节点同时有自己负责和子项。另写一个非法测试，让 `own + child allocations > total`。

- [x] **Step 2:** 在 `PlanBudgetNode` 上保存显式的 `ownAmountCents`，在读取视图中计算 `available = total - own - allocated`。对旧事件中缺少该字段的节点采用兼容解释：没有子项时全部由自己负责，有子项时自己负责为零；任何新写入都必须保存显式值。

- [x] **Step 3:** 让日投影只投影 `ownAmountAt(id)`。内部节点返回值是自己直接部分加所有子项汇总；未分配额度不进入日视图。写一个父节点为 100、自己负责 20、两个孩子各有 30、未分配 20 的日期测试；当天总计划只能是父自己加孩子的已经投影部分。

- [x] **Step 4:** 运行计划预算模型、派生和应用层测试，修正旧创建测试，使每个执行叶子明确说自己承担多少。

### Task 2: 保存可修订状态和命令原子性

**Files:**
- Modify: `lib/domain/model/plan_budget.dart`
- Modify: `lib/domain/model/op.dart`
- Modify: `lib/domain/derive_plan_budget.dart`
- Modify: `lib/domain/model/evidence.dart`（仅在新增事件需要处理时）
- Test: `test/application/plan_budget_lifecycle_test.dart`

**Interfaces:**

```dart
final class RevisePlanBudget {
  const RevisePlanBudget({
    required this.nodeId,
    required this.title,
    required this.amountCents,
    required this.period,
    required this.projection,
  });
}

final class PlanBudgetNodeRevised extends Op {
  final PlanBudgetNode node;
}

final class SetPlanBudgetOwnShare {
  const SetPlanBudgetOwnShare({
    required this.nodeId,
    required this.ownAmountCents,
  });
}

final class PlanBudgetOwnShareChanged extends Op {
  final String nodeId;
  final int ownAmountCents;
}
```

- [x] **Step 1:** 写事件往返序列化测试，证明显式自己负责额度不会在保存再读取后变成旧语义。

- [x] **Step 2:** 增加“完整节点修订”和“自己负责额度改变”两个事件。派生按节点 ID 应用最新完整状态，原创建事件仍保留。改变自己负责额度时不生成新节点或第二套预算。

- [x] **Step 3:** 写失败测试覆盖：改名；增加总额后新增部分进入未分配；减少总额低于自己负责加子分配时被拒绝；改为装有子项的期间时被拒绝；改变自己负责额度超出未分配时被拒绝。拒绝后重新读取状态必须与命令前完全相同。

- [x] **Step 4:** 实现 `PlanBudgetUseCase.revise` 和 `setOwnShare`。修订不替用户修改子项或自己负责额度；无法保持不变量时拒绝，并返回具体约束。

### Task 3: 用一个命令重分配直接子项

**Files:**
- Modify: `lib/domain/model/plan_budget.dart`
- Modify: `lib/domain/model/op.dart`
- Modify: `lib/domain/derive_plan_budget.dart`
- Modify: `lib/application/usecases/plan_budget.dart`
- Test: `test/application/plan_budget_lifecycle_test.dart`

**Interfaces:**

```dart
final class PlanBudgetAllocationChange {
  const PlanBudgetAllocationChange({
    required this.childId,
    required this.amountCents,
    this.ownAmountCents,
  });

  final String childId;
  final int amountCents;
  final int? ownAmountCents;
}

final class RebalancePlanBudget {
  const RebalancePlanBudget({
    required this.parentId,
    required this.children,
  });
}

final class PlanBudgetAllocationsRebalanced extends Op {
  final String parentId;
  final List<PlanBudgetNode> children;
}
```

- [x] **Step 1:** 写四个失败场景：两个直接子项之间等额转移；只减少一个子项，差额回到父未分配；只增加一个子项，从父未分配补充；增加超过父未分配。再写非法场景：重复子 ID、非直接子项、零子项和任意新额度非正。

- [x] **Step 2:** 校验所有被改节点都是该父节点的直接子项。用命令中的最终额度构造全部新节点，检查每个新额度及父节点最终的完整守恒关系。不要逐条写入或逐条检查后再提交。

- [x] **Step 3:** 将全部子节点状态放进一个 `PlanBudgetAllocationsRebalanced` 事件。派生一次性替换该批次节点；任何校验失败都不得产生事件。

- [x] **Step 4:** 证明按日投影的节点不能只改额度而使逐日金额之和失配。重分配命令先拒绝这种变更；Task 4 再加入同一次命令里更新投影的能力。

- [x] **Step 5:** 运行计划预算的应用层与派生测试。断言账户账本中的决策、余额和预留没有新增事实。

### Task 4: 原子调整分布和投影，并增加历史诊断

**Files:**
- Modify: `lib/domain/model/plan_budget.dart`
- Modify: `lib/application/usecases/plan_budget.dart`
- Create: `lib/domain/plan_budget_rules.dart`
- Create: `lib/domain/plan_budget_history.dart`
- Modify: `lib/domain/derive_plan_budget.dart`
- Modify: `lib/application/session/ledger_session.dart`
- Test: `test/application/plan_budget_lifecycle_test.dart`
- Test: `test/domain/plan_budget_rules_test.dart`

**Interfaces:**

```dart
final class PlanBudgetAllocationChange {
  const PlanBudgetAllocationChange({
    required this.childId,
    required this.amountCents,
    this.ownAmountCents,
  });

  const PlanBudgetAllocationChange.withProjection({
    required this.childId,
    required this.amountCents,
    this.ownAmountCents,
    required PlanBudgetProjection? projection,
  });

  final int? ownAmountCents;
  final bool changesProjection;
  final PlanBudgetProjection? projection;
}

final class PlanBudgetIssue {
  final String nodeId;
  final PlanBudgetIssueKind kind;
}

List<PlanBudgetIssue> diagnosePlanBudget(PlanBudgetView tree);
List<PlanBudgetHistoryEntry> planBudgetHistory(Evidence evidence, String nodeId);
```

- [x] **Step 1:** 写一个按日投影子项从 60 改到 70，同时把该日金额也增加 10 的失败测试。证明额度和投影在同一个事件中生效，不存在“先改额度导致短暂不等”的可见状态。

- [x] **Step 2:** 让分配变更可以同时携带子项完整的新额度、自己负责额度及新投影；执行统一校验后，仍只写一个分配事件。保留节点原有的标题、方向和期间，移动与期间修订使用别的命令。

- [x] **Step 3:** 实现只读诊断与历史查询。诊断只报告真正破坏不变量或无法执行的状态，不从“未分配”推断错误；历史按决定发生的顺序返回完整快照和事件种类，不另存修改表。

- [x] **Step 4:** 回归现有创建、平摊余数、逐日金额、收入与支出汇总及序列化测试。至此第一阶段可独立交付。

## 第二阶段：统一查询和第一条真实入口

这一阶段选一个会新建具体预算的入口，完整实现“创建、修改、重分配、关闭和展示”。选择哪个页面只影响适配器，不改变本阶段写模型。

### Task 5: 补齐关闭、重新打开和移动

**Files:**
- Modify: `lib/domain/model/plan_budget.dart`
- Create: `lib/domain/plan_budget_lifecycle.dart`
- Modify: `lib/application/usecases/plan_budget.dart`
- Modify: `lib/domain/derive_plan_budget.dart`
- Test: `test/application/plan_budget_lifecycle_test.dart`

**Interfaces:**

```dart
SealPlanBudget(nodeId, effectiveOn)
ReopenPlanBudget(nodeId, effectiveOn)
MovePlanBudget(nodeId, newParentId, effectiveOn)
PlanBudgetView derivePlanBudgetViewOn(Evidence evidence, DateTime day)
PlanBudgetLifecycleView derivePlanBudgetLifecycleView(evidence, day)
```

- [x] 关闭不删除历史、子项或已经发生的实际收支；从生效日起不再形成未来计划，诊断明确区分历史节点和可调度节点。
- [x] 重新打开只恢复未来投影，不重写过去的实际值。
- [x] 移动只连接同一方向的直接父节点，重新检查期间、额度来源和所有祖先约束；改变归属的额度来源必须明确，不能从新父节点未分配额度之外无依据地借入。
- [x] 用一个决定记录一次移动，读取者在同一状态中看到旧父释放和新父占用。

### Task 6: 建立兼容读模型

**Files:**
- Create: `lib/application/queries/planned_activity_query.dart`
- Create: `lib/domain/model/planned_activity_view.dart`
- Modify: `lib/application/session/ledger_session.dart`
- Test: `test/application/planned_activity_query_test.dart`

**Interfaces:**

```dart
List<PlannedActivityItem> plannedActivitiesIn(DateTime from, DateTime to)
PlanBudgetTreeNode planBudgetTree(DateTime on)
```

- [x] 把旧计划、目标和未来流水逐类映射到统一节点的明确规则写进测试：哪些成为根、哪些成为子项、哪些只是账户预测而不得成为预算。
- [x] 查询结果保留旧来源 ID 以便详情跳转和幂等迁移，但展示金额、期间和每日值只从统一状态计算。
- [x] 页面不把各级节点相加；首页取执行部分的日期汇总，规划页取树和分配诊断。
- [x] 不支持无损转换的旧记录进入显式待处理集合，不能悄悄改方向、金额或期间。

### Task 7: 迁移一个真实入口并封口它的写入路径

**Files:**
- Modify: 所选入口的页面控制器和表单适配器
- Modify: `lib/application/usecases/plan_budget.dart`
- Create: `test/architecture/plan_budget_write_boundary_test.dart`
- Test: 所选页面的提交、读取和修改 Widget 测试

- [x] 表单先形成 `CreatePlanBudget` 或修订命令；类目、账户等选择如果尚无对应领域，不得临时塞入事件 JSON。
- [x] 创建、修改和重分配都从页面命令跳到计划预算入口；账户事实由独立入口处理。
- [x] 架构测试禁止该入口依赖旧创建用例或直接构造领域事件。旧用例可为导入保留，但不能再从页面可达。
- [x] 同一个事实从两个表单适配器提交时得到相同的计划预算命令；来源只留在界面状态。

## 第三阶段：计划语义、周期和旧数据迁移

### Task 8: 定义计划语义与其所有权

**Files:**
- Create: `lib/domain/model/plan_semantics.dart`
- Create: `lib/application/usecases/plan_semantics.dart`
- Create: `lib/domain/derive_plan_semantics.dart`
- Test: `test/application/plan_semantics_test.dart`

**Interfaces:**

```dart
ConfigurePlanSemantics(
  nodeId,
  categoryId?,
  counterpartyId?,
  preferredAccountId?,
  commitment,
)
```

- [x] 分类、往来对象、账户偏好和承诺程度是可替换的计划语义，用节点 ID 关联，不复制金额、期间和方向。
- [x] 账户偏好只是付款或收款位置建议，既不预留资金，也不保证届时可用；实际付款账户由结算命令记录。
- [x] 不同创建入口复用同一个语义写入口，表单默认值不可直接变成另一份节点副本。

### Task 9: 周期规则只生成明确实例

**Files:**
- Create: `lib/domain/model/plan_recurrence.dart`
- Create: `lib/application/usecases/plan_recurrence.dart`
- Create: `lib/domain/derive_plan_recurrence.dart`
- Create: `lib/domain/plan_recurrence_schedule.dart`
- Test: `test/application/plan_recurrence_test.dart`

**Interfaces:**

```dart
CreatePlanRecurrence(rule)
RevisePlanRecurrence(ruleId, rule)
StopPlanRecurrence(ruleId, effectiveOn)
MaterializePlanRecurrence(ruleId, throughDay)
```

- [x] 重复规则保存周期、锚点、结束条件和初始预算模板，不伪装成某个无限期间的预算。
- [x] 生成器为每个发生日期创建幂等实例，保留 `seriesId` 和发生序号；重复运行不产生第二个实例。
- [x] 后续单独修改某一期不改变已生成实例，也不改变未来规则，除非用户显式提交对系列规则的修改。
- [x] 闰月、月末、夏令时边界和停止生效日用固定日历日期规则与固定日期测试覆盖；日期运算不使用跨时区时长平移。

### Task 10: 一次性旧数据转换和读取切换

**Files:**
- Create: `lib/application/migration/plan_budget_migration.dart`
- Modify: 统一查询与旧页面可达的读取来源
- Test: `test/application/plan_budget_migration_test.dart`
- Test: 旧页面快照和对应新视图的对照测试

- [x] 迁移前快照旧记录，生成稳定映射表和待处理清单。转换命令记录旧 ID、算法版本及结果节点 ID；重跑不重复创建。
- [ ] 无法确定为计划预算的旧预测留在账户预测域，不能被强制解释成预算。
- [ ] 每个旧对象只有一个迁移所有者；所有旧页面读取该结果。旧写入口封口后移除双写，不保留会默默分叉的第二真相。

## 第四阶段：账户闭环与借用

这一阶段必须先把资金事实建成独立账本，再讨论 UI 的“一键调度”。每一步都可能产生多个领域命令，但每个命令的结果分别保存。

### Task 11: 账户可用额、预留与覆盖

**Files:**
- Create: `lib/domain/model/plan_funding.dart`
- Create: `lib/application/usecases/plan_funding.dart`
- Create: `lib/domain/derive_plan_funding.dart`
- Test: `test/application/plan_funding_test.dart`

**Interfaces:**

```dart
CreatePlanFundingNeed(nodeId, amountCents, dueOn)
ReserveAccountFunds(needId, accountId, amountCents, reservedOn)
ReleaseAccountFunds(reservationId, amountCents, releasedOn)
CoverPlanFundingNeed(needId, inflowNodeId, amountCents, expectedOn)
WithdrawIncomeCoverage(coverageId)
```

- [x] 可用余额扣减已有预留；同一笔预留支付时只消耗一次资金。
- [x] 支出需求可以由多个账户和多项收入来源覆盖，一个账户也可以支持多个用途。
- [x] 覆盖收入带承诺程度和可用日期；预期收入未被当成现有余额。
- [x] 预留只属于账户域。撤销或改变预算分配不会隐式转移预留。

### Task 12: 账户划转、实际到账和付款

**Files:**
- Modify: `lib/domain/model/plan_funding.dart`
- Modify: `lib/application/usecases/plan_funding.dart`
- Modify: `lib/domain/derive_plan_funding.dart`
- Test: `test/application/plan_funding_test.dart`

**Interfaces:**

```dart
PlanFundingUseCase.transferBetweenOwnAccounts(fromAccountId, toAccountId, amountCents, occurredOn)
ConfirmPlanIncomeReceived(nodeId, accountId, amountCents, occurredOn)
ConfirmPlanExpensePaid(nodeId, accountId, amountCents, occurredOn, needId?, reservationId?)
```

- [x] 内部划转只改变两个账户的位置，不增加资产、收入或支出，也不改变预算额度。
- [x] 实际到账和付款可以归属具体执行预算；确认后更新实际进度和账户余额。
- [x] 实际结果与计划投影分开保存。逾期未发生不会自动改写过去投影，超支也不会反向偷偷修改预算，只产生可处理的预算与资金诊断。

### Task 13: 内部借用和归还关系

**Files:**
- Create: `lib/domain/model/internal_loan.dart`
- Create: `lib/application/usecases/internal_loan.dart`
- Create: `lib/domain/derive_internal_loan.dart`
- Test: `test/application/internal_loan_test.dart`

**Interfaces:**

```dart
LendBudgetCapacity(lenderNodeId, borrowerNodeId, amountCents, repayBy)
RepayBorrowedCapacity(loanId, amountCents, on)
ForgiveInternalLoan(loanId, amountCents, on, reason)
```

- [x] 借用单独记录借出、借入和待归还余额；普通重分配没有这项关系。
- [x] 出借和借入各自经过同一父层允许的直接分配命令，借贷关系本身不越过中间父项改写额度。
- [x] 归还可以来自借入方重新获得或归还的额度；冲销保留原因和原关系，不删除历史。
- [x] 到期未归还形成预算容量问题，不自动产生账户转账或收入。

## 第五阶段：完整查询和运营视图

### Task 14: 实际进度、累计计划与资金可行性

**Files:**
- Create: `lib/application/queries/plan_progress_query.dart`
- Create: `lib/application/queries/cash_feasibility_query.dart`
- Create: `lib/application/queries/allocation_change_impact_query.dart`
- Test: `test/application/plan_progress_query_test.dart`
- Test: `test/application/cash_feasibility_query_test.dart`

**Interfaces:**

```dart
PlanProgress progressOf(nodeId, throughDay)
List<DailyPlanValue> dailyAndCumulative(nodeId, from, to)
List<FundingGap> uncoveredFunding(throughDay)
AccountBalanceProjection projectAccount(accountId, throughDay)
AllocationImpact previewAllocation(command)
```

- [x] 进度按收入目标和支出额度分别解释完成、剩余和超出，实际值只来自已经确认的到账与付款。
- [x] 每日值给出投影与实际，累计值明确不从父和子重复求和。
- [x] 缺口同时报告预算不足和届时资金不足，不能把二者合并成一个“余额不够”。
- [x] 预计余额逐账户计算，内部划转只改变来源与目标，预留不与实际付款重复扣减。
- [x] 重分配预览列出直接受影响的子项及其后代，也保留尚未分配和未来覆盖的变化。

### Task 15: 页面接入与端到端验收

**Files:**
- Modify: 规划、预算、首页、详情及资金调度页面
- Create: `test/architecture/plan_budget_dependency_boundary_test.dart`
- Test: 每个入口的创建、编辑、关闭、重分配和刷新测试

- [ ] 规划页编辑结构与额度，首页只展示可执行日计划，预算页调整直接子项，账户页处理独立资金事实。
- [ ] 每个动作在 UI 显示的是统一命令的拒绝原因；页面不预计算后再用另一套规则覆盖校验。
- [ ] 断网恢复、重新打开、导入旧账本和多个页面同时打开时都读取到同一个状态。
- [ ] 架构测试禁止页面直接追加事件、依赖旧创建用例、复制树规则或绕过账户入口修改余额。

## 验收顺序

第一阶段只以领域和应用层测试验收，不要求先完成页面。第二阶段选择一个完整入口，证明新节点能创建、修改和展示后再删该入口的旧写入路径。第三阶段先迁移读模型，再切换写入，最后才删除兼容代码。账户闭环必须另行验收“预算改变不碰账户、账户划转不改预算、实际发生才改变余额”三组反例。任何阶段失败时保留下来的都是可读取的旧状态，不出现半次预算分配或一笔被当成预算的账户流水。
