# 预算的周期规则化：预算特殊性、预算列表与历史迁移

- 日期：2027-01-02
- 状态：已实施
- 关联：`2026-12-16-plan-model-unification-design.md`、`2026-12-22-plan-rule-pages-tray-design.md`
- 涉及：`lib/ui/pages/rule_management_page.dart`、`lib/application/usecases/plan_recurrence.dart`、`lib/application/usecases/plan_migration.dart`、`lib/ui/adapters/plan_tree_adapter.dart`

## 1. 结论

上一轮把「支出预算的设置」改成周期生成的规则（`PlanRecurrenceRule`，`defaults.usage = budget`）。
底层确实是周期计划，但**预算不是普通的周期收支计划**：把它继续放进「周期支出规则」的
列表路径里读，结果是新建的预算只在周期支出规则里变成一条规则行，「支出预算」列表是空的；
跨月后当期期次没有物化，预算也会消失；上一版留下的一次性预算节点也不再有规则。

本轮按预算自己的特殊性把读侧、跨期与历史数据补齐：

1. 预算规则的**当期期次**就是当期预算卡：留在「支出预算」列表；预算规则不再出现在
   「周期支出规则 / 周期收入规则」里。
2. 读列表前把预算规则截至今天的期次**按需物化**（`materializeBudgetOccurrencesThrough`），
   跨月后当期预算照常出现；启动时也做一次。
3. 上一版留下的**一次性支出预算节点**迁成**预算周期规则**：原节点记为第 0 期，规则按
   期间推断出的标准周期继续产出后面的期次。
4. 父预算是**额度上限**：新增子预算只能从父预算里分出来，**父预算总额不变**；额度不够
   就拒绝，不允许把父预算「追加」撑大（普通计划仍保留按追加扩大的旧行为）。

## 2. 预算的特殊性

| | 周期收支（`usage = detail`） | 预算（`usage = budget`） |
| --- | --- | --- |
| 节点是什么 | 一笔将在该日发生的支出 / 收入 | 该周期内可花的**额度上限** |
| 每期的范围 | 期次当天（start = end） | **整个预算周期**（start..end） |
| 进度怎么读 | 已结算 / 应付额 | `BudgetEnvelope`：已用 / 实际预算，另有已承诺、预计、今日可用、结转、垫付占用、调拨 |
| 用户看到什么 | 一条规则 + 多期 | 一条预算的**当期预算卡**（不按「期次」列出） |
| 能不能往下拆 | 明细挂在期次下 | 子预算 / 明细从总额里分出来，父预算总额不变 |
| 所在列表 | 「周期支出规则」 | 「支出预算」 |

由此推出的读侧规则：

- 预算规则物化出来的期次节点不能一律从列表里排除：**当期**那一期（`budgetNow.envelopes`
  里的 planId）要留作「支出预算」的预算卡。
- 预算规则的**其它期次**（过去 / 下一期）与其他规则的期次照常隐藏，避免一个预算刷成多张卡。
- 预算规则不是「周期支出规则」：`_rules` 的过滤里排除 `defaults.usage == budget`，收入页同理。
- 预算的额度只在**当期**：`budgetNow` 只认覆盖今天的信封，所以跨月必须把当期期次先物化。

## 3. 预算列表

- `_occurrenceNodeIds`（`rule_management_page.dart`）：对 `defaults.usage == PlanUsage.budget`
  的规则跳过「当期期次」，其余期次仍然整棵子树隐藏。
- `_allocationBody.expenseRules` / `_incomeBody.rules` 排除预算规则。
- `PlanRecurrenceUseCase.materializeBudgetOccurrencesThrough(day)`：遍历 `activeRules` 里
  `usage == budget` 的规则，逐条 `materialize(throughDay: day)`；按 key 去重，重复调用无副作用。
- `PlanRulesView.initState` 的 post-frame 调用它（物化出数后 `setState`）；`bootstrap` 在
  迁移 / 清理之后也调用一次，保证首页预算进度读到的 `budgetNow` 也是当期。

## 4. 历史数据迁移

上一版「支出预算」写的是**一次性** `PlanBudgetNode`（`usage = budget`，没有规则）。本轮在
`PlanMigrationUseCase.migrate()` 里补一段幂等迁移：

- 候选：根节点（`parentId == null`）、语义 `usage` 为 `budget`（无语义记录按默认 budget 读）、
  未封存、不是任何规则的期次节点。
- 从 `node.period` 推断标准周期（`start == end` → day；+6 天 → week；+1/3/12 个月减一天
  → month / quarter / year），`interval = 1`、`anchorDate = period.start`。
- 用 `PlanRecurrenceRuleCreated` 建规则（title / direction / amount / ownAmount / defaults 从
  原节点与语义拷过去），再用 `PlanRecurrenceMaterialized` 把**原节点**记成第 0 期
  （key 与 `planRecurrenceSlots` 的 key 相同：`<ruleId>:<yyyy-mm-dd>`），不重建节点、不动结算。
- 写 `PlanMigrationLinkRecorded(sourceKind: budgetNode, sourceId: 原节点 id, targetId: ruleId)`，
  重跑直接跳过；随后 `materialize(throughDay: today)` 生成当期期次。
- 推断不了周期（无结束日 / 非标准期间）记 `pendingReason`，不猜。
- 已封存（`planBudgetLifecycleOn(now).closedNodeIds`）的不迁。

旧 `BudgetPlan`（`BudgetEnvelope`）的迁移不变；它的结果本来就是预算规则。

## 5. 父预算与子预算

- 新增子预算（`addSubPlan`）先 `makeRoomInParent`，再从自己负责的部分让出，仍不足时从
  「剩余额度」子预算让出；之后 `_splitRemainderAsSubPlan` 把剩下的额度做成
  「剩余额度」子预算，父预算 `ownAmountCents = 0`，每一分钱都落在有名字的子预算上。
- **父预算总额不变**：`makeRoomInParent` 对 `usage == budget` 的父节点不再走「追加扩大根计划」。
  可让出的额度 = 自己负责 + 「剩余额度」子预算，不够就 `ArgumentError` 拒绝；普通计划
  （`usage != budget`）保留原有按追加扩大的行为（原有测试仍通过）。
- 树不变量不变：`amount == own + allocatedByParent`，`diagnosePlanBudget` 为空。

## 6. 用例

- `test/ui/budget_rule_list_test.dart`：当期预算卡出现在「支出预算」列表；预算规则不再作为
  周期支出规则行重复出现；跨月后打开分配页自动物化当期预算并显示。
- `test/application/budget_node_recurrence_migration_test.dart`：旧一次性预算节点迁成预算规则
  （原节点当第 0 期、幂等）；迁移后跨月能接着物化当期预算。
- `test/ui/plan_subplan_remainder_test.dart` 新增：子预算超过父预算剩余额度时拒绝，父预算总额不变。
