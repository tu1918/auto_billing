# 状态投影读模型改造设计

- 日期：2026-12-20
- 状态：已实现（Phase 0–4 核心链路）
- 关联文档：`docs/architecture.md`、`docs/accounting-model.md`
- 触发问题：已关联计划的支出被删除后，流水读模型不再统计该支出，但计划资金读模型仍继续统计对应结算。

---

## 0. 实施记录（2026-12-20）

核心链路已按本设计落地：

- **Phase 0**：`derivePlanFundingView` 现在跟踪 `TxnDeleted` / `TxnRestored`，已删除流水不再计入有效计划结算；恢复流水后未显式撤销的结算恢复统计。
- **Phase 1 / 2**：新增 `LedgerStateProjection`，维护流水生命周期、计划生命周期和计划结算状态；`LedgerSession` 缓存 `PlanBudgetView`、`PlanFundingView` 与核心投影，`LedgerTx` 可读取投影快照。
- **Phase 3**：新增 `ProjectionStore` Port 与 `SqliteProjectionStore`，以 SQLite 表持久化 `projection_meta`、`projected_txns`、`projected_plans`、`projected_settlements`。启动时按 `applied_op_seq` 校验恢复；不一致则从事件日志重建。
- **Phase 4**：新增 `ProjectionQueries` 统一查询入口；计划进度、计划详情与关联计划候选已切换到投影有效收支口径。

op_log 与 SQLite 投影仍是两个物理文件。写入顺序是先提交 op_log，再更新投影；投影失败或版本落后时，下次启动按 op_log 重建，不允许把落后投影当作权威状态。

---

## 1. 结论

保留现有追加式事件日志，作为账本事实与审计的权威来源；同时把读取侧改造成显式的**业务状态投影**。

目标不是把事件日志整体替换成传统业务表，而是引入传统业务系统常见的读模型：

```text
业务写入
  → 追加 op_log 事实
  → 同一事务边界内更新状态投影
  → UI / 报表 / 核算查询状态投影
```

改造完成后，流水、计划、预算、账户等业务实体应有可直查的当前状态与历史版本；跨实体金额核算应通过状态表 Join 或读模型聚合完成，不应依赖每次临时重放事件。

这份设计修订 `docs/architecture.md` §5、§16 中「暂不建投影表」的取舍。原判断主要基于两万笔以内流水派生的性能成本；当前问题已经不是性能，而是业务状态越来越多后，纯内存派生视图难以表达和维护跨实体状态。

---

## 2. 当前架构与问题

### 2.1 现状

当前核心链路是：

```text
op_log.jsonl
  → fold(all ops) → Evidence
  → derive(Evidence, config) → LedgerView / PlanningView / PlanFundingView
  → UI 读取派生视图
```

`LedgerSession` 是唯一写入口。每次写入后重新读取全部 op，全量 fold 与 derive。业务状态只存在于内存派生视图，没有独立、可持久化、可查询的状态模型。

### 2.2 已暴露的问题

以计划资金为例：

1. 流水关联计划时，写入 `PlanFundingSettlementConfirmed`，其中包含 `ledgerTxnId`。
2. 用户删除流水时，追加 `TxnDeleted`。
3. 流水派生视图会忽略已删除流水。
4. 计划资金派生视图只处理 `PlanFundingSettlementRevoked`，不检查 `ledgerTxnId` 是否已删除。
5. 结果是已删除支出仍占用计划金额。

这不是缺少关联 id。结算事件已经记录了 `ledgerTxnId`，问题是两个派生视图没有统一的业务状态口径。

### 2.3 架构上的原因

现有读模型偏「报表视图」，不是「业务状态投影」：

- `LedgerView` 主要回答流水列表、余额、分组；
- `PlanFundingView` 主要回答计划资金进度；
- 二者之间没有明确的实体生命周期关系；
- 多个 getter 仍可能重复 derive；
- 每次写入全量重放，状态更新成本随事件量增长；
- 新增跨实体口径时，必须在多个 derive 函数里手工保持一致。

---

## 3. 目标与非目标

### 3.1 目标

1. 每个核心业务实体都有明确的当前状态：
   - 账户；
   - 流水；
   - 转账；
   - 对方；
   - 分类；
   - 借款 / 垫付；
   - 预算与计划；
   - 计划期次；
   - 计划资金安排；
   - 计划结算；
   - 智能还款计划。
2. 支持两类时间口径：
   - **业务时间**：金额发生在哪天、归属哪个月；
   - **系统时间 / 账本时间**：这条状态从哪个 op 开始生效。
3. 已删除、已撤销、已合并、已恢复等状态不依赖「物理删除数据」表达。
4. 事件日志仍可全量重建状态投影。
5. 计划结算与流水生命周期可以在读模型中显式关联。
6. 降低 UI 与报表对临时重放的依赖。
7. 为后续 SQLite 持久化、更复杂报表和多实体查询打基础。

### 3.2 非目标

1. 不放弃追加式事件日志。
2. 不把状态表变成新的权威写入源。
3. 不做通用 EAV 表。
4. 不在第一阶段立刻引入 SQLite。
5. 不一次性替换全部派生视图。
6. 不把 Drift 生成的类型直接漏进 Domain。
7. 不在本设计中扩展多设备合并协议；状态投影只属于本机读模型。

---

## 4. 总体架构

### 4.1 目标分层

```text
┌────────────────────────────────────────────┐
│ Presentation                               │
│ UI 只读查询模型，不直接改状态表              │
├────────────────────────────────────────────┤
│ Application / LedgerSession                │
│ 唯一写入口；串行事务；协调事件与状态投影       │
├────────────────────────────────────────────┤
│ Domain                                     │
│ 纯 Dart 状态投影规则、实体状态机、核算规则     │
├────────────────────────────────────────────┤
│ Ports                                      │
│ EventStore / ProjectionStore / QueryStore   │
├────────────────────────────────────────────┤
│ Infrastructure                             │
│ op_log、内存投影、SQLite / Drift 投影        │
└────────────────────────────────────────────┘
```

依赖方向保持不变：Domain 不依赖 Flutter、SQLite、Drift、文件系统。

### 4.2 核心数据流

写入时：

```text
UseCase
  → LedgerTx 校验当前投影状态
  → 生成一批 Op
  → op_log append
  → Projection apply(batch)
  → 新投影暴露给 UI
```

重建时：

```text
read all ops
  → fold Evidence
  → reset Projection
  → replay all ops
  → 校验 appliedSeq / evidenceHash
  → 提供读模型
```

事件日志与状态投影的版本必须一致：

```text
projection.appliedSeq == evidence.lastSeq
```

不一致时禁止把投影当作可信读模型，必须重建。

---

## 5. 状态投影模型

### 5.1 采用「当前宽表 + 版本历史」

不建一张通用大表，而是按聚合建宽表：

| 层级 | 表 | 说明 |
|---|---|---|
| 投影元数据 | `projection_meta` | 记录已应用 op 序号、证据哈希、投影版本、配置版本 |
| 流水 | `txn_current` / `txn_versions` | 当前状态与版本历史 |
| 账户 | `account_current` / `account_versions` | 登记状态、类型、合并关系 |
| 对方 / 分类 | `party_current` / `category_current` | 基础资料与归档状态 |
| 转账 | `transfer_current` | 转账两侧、配对状态、补回状态 |
| 借款 / 垫付 | `borrow_current` | 名义金额、已收 / 已还、损失、结束状态 |
| 计划 | `plan_current` / `plan_versions` | 计划方向、金额、周期、生命周期 |
| 计划期次 | `plan_occurrence_current` | 单个期次的待办、确认、取消状态 |
| 计划结算 | `plan_settlement_current` | 与流水的显式关联和生效状态 |
| 资金安排 | `fund_reservation_current` / `income_coverage_current` | 预留、覆盖、释放状态 |
| 预算转移 | `budget_transfer_current` | 预算之间的调整事实与生效状态 |

「宽表」指实体主要字段平铺在一行里，便于查询和核算；不表示把所有实体塞进同一张表。

### 5.2 投影元数据

```sql
projection_meta (
  name               TEXT PRIMARY KEY,
  applied_op_seq     INTEGER NOT NULL,
  evidence_hash      TEXT NOT NULL,
  projection_version INTEGER NOT NULL,
  config_version     TEXT NOT NULL,
  status             TEXT NOT NULL -- ready / rebuilding / invalid
)
```

规则：

- `projection_version` 变化时，投影必须全量重建。
- `config_version` 影响派生口径；变化时需要重建受影响投影。
- `status != ready` 时，UI 只能读旧投影并明确提示，不能把结果当作最终核算结果。
- 状态投影不是备份对象；备份仍以 op_log 为准。

### 5.3 流水当前表

```sql
txn_current (
  id                 TEXT PRIMARY KEY,
  account_id         TEXT NOT NULL,
  counter_account_id TEXT,
  raw_id             TEXT,
  party_id           TEXT,
  category_id        TEXT,
  borrow_id          TEXT,
  transfer_group_id  TEXT,
  amount_cents       INTEGER NOT NULL,
  flow               TEXT NOT NULL,       -- income / expense / transfer
  direction          TEXT NOT NULL,
  status             TEXT NOT NULL,       -- pending / ok / excluded / ...
  occurred_at        INTEGER NOT NULL,
  recorded_at        INTEGER NOT NULL,
  first_op_seq       INTEGER NOT NULL,
  last_op_seq        INTEGER NOT NULL,
  deleted_at         INTEGER,
  restored_at        INTEGER,
  merge_state        TEXT,
  survivor_txn_id    TEXT,
  review_state       TEXT
)
```

要点：

- 删除流水不删除行，而是写 `deleted_at`。
- 恢复流水清空删除标记，`id` 不变。
- 合并不伪造原流水消失，而是记录 `merge_state` 与 `survivor_txn_id`。
- 计划结算不直接冗余流水删除状态；查询时通过 `txn_id` Join 判断。

### 5.4 流水版本历史

```sql
txn_versions (
  txn_id          TEXT NOT NULL,
  from_op_seq     INTEGER NOT NULL,
  to_op_seq       INTEGER,
  account_id      TEXT NOT NULL,
  amount_cents    INTEGER NOT NULL,
  flow            TEXT NOT NULL,
  direction       TEXT NOT NULL,
  status          TEXT NOT NULL,
  occurred_at     INTEGER NOT NULL,
  category_id     TEXT,
  party_id        TEXT,
  deleted_at      INTEGER,
  is_current      INTEGER NOT NULL,
  PRIMARY KEY (txn_id, from_op_seq)
)
```

查询口径：

- 当前状态：`to_op_seq IS NULL` 或 `is_current = 1`。
- 某个账本版本的状态：`from_op_seq <= :seq AND (to_op_seq IS NULL OR :seq < to_op_seq)`。
- 报表仍按 `occurred_at` 归期；系统时间只用于解释状态何时变化。

### 5.5 计划结算当前表

```sql
plan_settlement_current (
  id             TEXT PRIMARY KEY,
  plan_node_id   TEXT NOT NULL,
  txn_id         TEXT NOT NULL,
  amount_cents   INTEGER NOT NULL,
  kind           TEXT NOT NULL, -- incomeReceived / expensePaid
  status         TEXT NOT NULL, -- active / revoked / superseded
  occurred_at    INTEGER NOT NULL,
  recorded_at    INTEGER NOT NULL,
  first_op_seq   INTEGER NOT NULL,
  last_op_seq    INTEGER NOT NULL,
  path_snapshot  TEXT
)
```

有效占用金额不等于 `status = active` 一件事，而是跨实体口径：

```text
settlement.status == active
AND linked txn 仍然未删除
AND settlement 金额仍然有效
```

因此查询形如：

```sql
SELECT COALESCE(SUM(s.amount_cents), 0)
FROM plan_settlement_current AS s
JOIN txn_current AS t ON t.id = s.txn_id
WHERE s.plan_node_id = :planNodeId
  AND s.status = 'active'
  AND t.deleted_at IS NULL;
```

这意味着：

- `TxnDeleted` 不需要补写 `PlanFundingSettlementRevoked`；
- `TxnRestored` 后，同一个 `txn_id` 的原结算可以自动恢复统计；
- 显式撤销仍然由 `PlanFundingSettlementRevoked` 表达；
- 计划删除、计划暂停等是否影响占用，需要在对应投影规则中单独定义，不能靠偶然的 derive 行为决定。

---

## 6. 关键状态语义

### 6.1 删除与恢复

- `TxnDeleted` 是软删除墓碑。
- `txn_current.deleted_at` 有值时，流水统计和有效计划结算都应忽略它。
- `TxnRestored` 清除删除状态，关联结算自动回到可统计状态。
- 如果用户在删除前已经显式取消关联，恢复流水不会恢复已被显式撤销的结算。

### 6.2 合并与拆分

- 合并结果保留证据，不物理覆盖原流水。
- 被合并流水进入 `merged / absorbed` 状态，并记录 survivor id。
- 结算、转账、借款等跨实体引用必须按 survivor id 重映射，或者在查询层通过状态图解析。
- 拆分后需要重建或恢复可引用的流水状态，并重新校验外部引用金额。

这项语义需要单独设计回归用例，尤其是「结算引用被合并方」的历史数据。

### 6.3 计划生命周期

- `plan_current.status` 明确表达 `active / paused / closed / deleted`。
- 计划删除不改变已发生流水和结算证据，但会改变列表展示与未来期次生成。
- 计划暂停、结束、删除对资金占用、待补金额、逾期统计的影响必须在投影规则中固化。

### 6.4 计划结算

- `PlanFundingSettlementConfirmed` 创建或追加结算。
- `PlanFundingSettlementRevoked` 显式撤销结算。
- 结算状态与流水生命周期分开保存。
- 有效金额由查询模型计算，不在事件层改写历史。

### 6.5 原文清理

现有保留期清理会重写 op_log 中的原始正文，但 op 数量与批次边界不变。状态投影应支持：

1. 全量重读改写后的 op_log；
2. 重建投影；
3. 校验 `appliedSeq` 不变；
4. 校验实体状态不变，只允许 raw 相关字段被清理。

---

## 7. 投影接口设计

Domain 内保留纯函数投影规则，Infrastructure 负责落库。

```dart
final class OpEnvelope {
  final int seq;
  final String opId;
  final DateTime recordedAt;
}

abstract interface class StateProjection {
  int get appliedSeq;
  String get projectionVersion;

  Future<void> reset(List<Op> ops);
  Future<void> apply(List<OpEnvelopeOp> batch);
}
```

具体投影拆分为多个领域投影，而不是一个巨大类：

```dart
abstract interface class TxnProjection {
  TxnCurrentView? txnById(String id);
  Future<void> apply(OpEnvelopeOp op);
}

abstract interface class PlanProjection {
  PlanCurrentView? planById(String id);
  Future<void> apply(OpEnvelopeOp op);
}

abstract interface class PlanSettlementProjection {
  int effectivePaidCents(String planNodeId);
  Future<void> apply(OpEnvelopeOp op);
}
```

第一个版本可以先实现内存投影，避免立刻引入数据库依赖：

```text
MemoryProjectionStore
  → Map<String, TxnCurrentState>
  → Map<String, PlanCurrentState>
  → Map<String, PlanSettlementCurrentState>
```

待语义稳定后再把同样规则落到 SQLite。

---

## 8. LedgerSession 改造

### 8.1 写事务

现有 `LedgerTx` 只暴露 `Evidence` 和 `LedgerView`。改造后应增加或替换为：

```dart
final class LedgerTx {
  final Evidence evidence;
  final ProjectionSnapshot projection;
  final int base;
}
```

用例校验状态时读取 `projection`，而不是访问每次会重新 derive 的 getter。

### 8.2 提交流程

```text
run(body):
  1. 取当前投影快照与 op base。
  2. 执行 body，收集 Op builders。
  3. append op_log。
  4. apply 投影。
  5. 更新暴露给外部的读模型。
```

第一阶段 `FileStore` 与内存投影可以继续保持现有串行队列。第二阶段引入 SQLite 后，理想状态是 op_log 与投影表在同一个 SQLite 事务中提交；如果 op_log 仍保留 JSONL，则必须定义崩溃恢复策略：

- op_log 成功、投影失败：下次启动按 op_log 重建；
- 投影落后：禁止查询；
- 不允许投影领先 op_log。

### 8.3 读取接口

短期保持兼容：

```dart
session.view
session.planning
session.planFunding
session.planBudgetView
```

内部逐步改为返回投影快照，减少 UI 与用例层一次性改动的范围。

长期新增更明确的查询模型：

```dart
session.queries.txnById(id);
session.queries.activePlanSettlements(planNodeId);
session.queries.planFundingProgress(planNodeId);
session.queries.txnsForMonth(start, end);
```

---

## 9. 分阶段实施

### Phase 0：先修正确性缺陷

在不改架构的情况下，修复已删除支出仍占用计划金额的问题：

1. `derivePlanFundingView` 或其调用方拿到当前已删除流水集合；
2. 结算的 `ledgerTxnId` 已删除时，不进入有效计划占用；
3. `TxnRestored` 后恢复统计；
4. 增加删除 / 恢复回归测试。

该修复必须先落地，避免等待架构改造期间继续产生错误数据展示。

### Phase 1：内存状态投影

目标：先统一状态语义，不改变用户可见行为。

1. 新增 `projection` 目录，实现流水、计划、计划结算三个核心投影；
2. `LedgerSession.load()` 全量重放时同步构建投影；
3. `LedgerSession.run()` 成功后增量 apply；
4. 保留现有 derive 结果，与投影做 shadow 校验；
5. 为删除、恢复、合并、拆分、计划关联编写属性测试。

退出条件：

- 同一批 op 下，投影状态与现有视图的交集完全一致；
- 现有 `flutter analyze`、`flutter test` 全绿；
- 删除关联计划流水的回归测试稳定通过。

### Phase 2：切换读路径

按领域逐步切换，不一次性替换：

1. `planFunding` 先切换到投影结果；
2. UI 与用例行为保持不变；
3. 观察计划详情、预算进度、流水详情、报表页；
4. 再切换流水列表与计划期次；
5. 最后处理借款、智能还款、预算等复杂视图。

涉及 UI、交互或数据展示的切换必须按仓库流程跑 iPhone 17 模拟器验收。

### Phase 3：持久化投影

在状态语义稳定后引入 SQLite / Drift：

1. 新增 `ProjectionStore` Port；
2. Infrastructure 实现 SQLite schema 与迁移；
3. 首次启动或版本升级时从 op_log 全量重建；
4. 增量事件与投影更新有明确恢复策略；
5. 备份仍导出 op_log，恢复后重建投影；
6. 不把 Drift 实体暴露到 Domain 和 UI。

### Phase 4：报表与查询优化

只有在 Phase 2 / 3 稳定后再做：

- 月度报表直接查询状态表；
- 计划详情减少重复聚合；
- 大账本分页查询；
- 历史版本审计查询；
- 删除复杂或重复的派生 getter。

---

## 10. 测试与验收

### 10.1 不变量

每个阶段都必须守住：

1. **事件权威性**：状态投影可以从全量 op_log 重建。
2. **确定性**：同一 Evidence、同一 projection version、同一 config，重建结果一致。
3. **版本一致**：投影 `appliedSeq` 必须等于事件尾部序号。
4. **软删除一致**：已删除流水不进入流水统计，也不进入有效计划结算。
5. **恢复一致**：恢复流水后，未显式撤销的关联结算恢复统计。
6. **显式撤销优先**：显式撤销的结算不因流水恢复而自动恢复。
7. **投影可丢弃**：删除投影后重启，必须能从 op_log 重建。

### 10.2 必备测试

至少覆盖：

1. 添加支出 → 关联计划 → 删除支出 → 计划占用为 0；
2. 删除支出 → 恢复支出 → 计划占用恢复；
3. 删除支出 → 显式取消关联 → 恢复支出 → 计划占用仍为 0；
4. 支出关联计划 A → 改选计划 B → A 释放、B 占用；
5. 支出合并到另一笔流水后，结算引用能正确解释或重映射；
6. 计划删除、暂停、结束后，有效占用口径稳定；
7. op_log 清理原文后，投影实体状态不变；
8. 投影缺失或版本不匹配时能全量重建。

---

## 11. 风险与控制

| 风险 | 控制方式 |
|---|---|
| 事件视图与状态投影不一致 | Phase 1 shadow 校验；版本不一致时重建 |
| 投影逻辑变成第二套账本 | 投影只读、可重建；op_log 仍是唯一权威事实 |
| 90 多种 Op 一次性建模过重 | 先做流水、计划、计划结算；逐域迁移 |
| SQLite 投影与 JSONL op_log 崩溃窗口 | 定义恢复顺序；投影落后必须重建，不允许投影领先 |
| Drift 类型漏入 Domain / UI | Drift 实体只在 Infrastructure 内转换 |
| 历史数据已有合并、恢复、撤销组合 | 先建回归样本库，不做盲迁移 |
| 改造期间引入 UI 回归 | 读路径按领域切换，UI 改动走模拟器验收 |

---

## 12. 评审决定点

评审时需要确认：

1. 是否接受「保留事件日志 + 增加状态投影」作为长期方向；
2. Phase 1 是否先做内存投影，而不是直接引入 SQLite；
3. `planFunding` 是否作为第一个切换领域；
4. 计划删除、暂停、结束对已发生结算的精确口径；
5. 流水合并时，旧 `ledgerTxnId` 的结算应重映射、跟随 survivor，还是只保留审计不参与统计；
6. SQLite 技术选型是否采用 Drift；
7. 是否同时实现 `txn_versions`，或 Phase 1 只做 `txn_current`。

---

## 13. 推荐

建议采纳「事件日志 + 状态投影」方案，并按 Phase 0 → 3 执行。

近期不直接重写存储，先做两件事：

1. 修复已删除流水仍占用计划金额的读模型缺陷；
2. 建立内存状态投影，把流水、计划、结算的关系显式化。

等状态语义稳定后，再把投影持久化到 SQLite。这样能获得传统业务实体表的可核算性，同时保留账本必需的审计、重放、恢复和证据追溯能力。
