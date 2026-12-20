# SQLite 事件存储与正规化读模型实施计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 把现有 `op_log.jsonl` + JSON 快照投影演进为单 SQLite 账本数据库：SQLite 事件表作为权威、全局有序、可重放事实源；正规化业务状态表作为高效读模型；核心事件写入与投影更新共享同一 SQLite 事务。

**Architecture:**

```text
ledger.sqlite3
├── schema_meta
├── event_batches
├── events                 // 权威事实，逻辑/最终物理 append-only
├── raw_payloads           // 采集原文独立存储，可按保留期清理
├── projection_meta
├── txn_current            // 流水正规化读模型
├── plan_current           // 计划节点正规化读模型
├── plan_settlement_current
└── plan_node_closure      // 计划树路径/祖先关系，避免 stale path
```

- `events` 是账本权威事实源。
- `*_current` 是可丢弃读模型，必须能从 `events` 全量重建。
- UI / Widget / 页面控制器不得直接写投影表。
- 领域层不依赖 SQLite；投影规则保持在纯 Dart 领域函数中。
- 核心业务状态投影与事件写入放在同一 SQLite 事务中。
- JSONL 不再作为运行时主存储，但继续作为用户导出、审计和迁移格式。
- 备份/恢复语义最终以 `ledger.sqlite3` 为准，不做多设备合并。

**Tech Stack:** Flutter、Dart、SQLite、现有只追加事件账本模型、纯领域派生/投影函数、注入时钟与 ID 的 `LedgerSession`、`flutter analyze`、`flutter test`。

**Baseline:**
- 起点：`master @ 78cdc75`。
- 基线确认时间：2026-12-20。
- 工作区干净，与 `origin/master` 同步。
- 实施时不得直接在 master 开发；每个可提交阶段使用独立 worktree / 分支。
- 已由 GLM-5.4 子代理完成方案审计；关键调整已并入本计划。

**Related:**
- `docs/state-projection-architecture.md`
- `docs/architecture.md`
- `lib/infra/store/file_store.dart`
- `lib/infra/store/sqlite_projection_store.dart`
- `lib/domain/projection/ledger_projection.dart`
- `lib/application/session/ledger_session.dart`

---

## 1. 审计结论摘要

本计划采纳 GLM-5.4 审计中的以下结论：

1. 可以放弃 JSONL 作为运行时主存储，但不能放弃事件模型。
2. SQLite 事件表与正规化投影表放在同一个数据库是合理目标。
3. 核心投影可以与事件写入放在同一事务中；复杂报表视图允许按需重建。
4. 当前 `RawPurged` 会物理重写 `RawCaptured` 原文，因此不能立刻宣称 `events` 严格物理 append-only。
5. 当前 `LedgerSession.run()` 在 append 成功后仍然调用 `load()` 并全量 fold / derive；只迁移存储不会解决读性能问题。
6. 当前 `LedgerStateProjection.apply()` 尚未完整接入写入链路，投影实际是从派生结果 seed 后全量重写。
7. 不能用 SQL 重写一套业务规则；SQL 只负责持久化和查询，投影状态机必须保持纯 Dart 并可与全量重建做等价测试。
8. `ProjectedPlanSettlement.path` 不能盲目平铺成 SQL 列。必须先确认它是“结算时的历史归属”还是“当前计划树归属”，否则计划节点移动后会产生 stale path。

---

## 2. 全局约束

- 单次业务写入产生的一批 Op 要么整体落库，要么整体不落库。
- `events.seq` 是全局重放顺序，必须连续。
- `event_batches.first_seq` 必须等于 `base_seq + 1`。
- `event_batches.last_seq - first_seq + 1` 必须等于批次 Op 数量。
- 同一 `events.id` 不得重复。
- 普通业务路径禁止 UPDATE / DELETE `events`。
- 保留期脱敏在最终形态只允许清理 `raw_payloads`，不允许改写 `events`。
- 投影失败时，核心写入事务必须整体回滚。
- `projection_meta.applied_op_seq` 必须等于 `events.max(seq)`。
- `projection_version` 变化时必须全量重建投影。
- 投影损坏或落后时禁止当作可信读模型。
- 领域与 Application 层不得 import `package:sqlite3`。
- Infrastructure 可以依赖 SQLite，但不得绕过领域规则直接修改业务状态。
- 金额始终使用整数分。
- 所有迁移和导入必须可重复执行，且不得重复导入同一批 JSONL。
- 不在本计划内实现多设备合并协议。

---

## 3. 现状问题

### 3.1 投影还不是正规化业务表

当前 SQLite 投影表是 JSON 快照：

```sql
projected_txns(id, payload)
projected_plans(id, payload)
projected_settlements(id, payload)
```

`SqliteProjectionStore.save()` 先 DELETE 三张表，再全量 INSERT。它不能有效支持 Join、索引、聚合和传统业务查询。

### 3.2 写入后仍然全量重放

当前写入链路近似为：

```text
append ops
→ load()
→ readAll()
→ fold(all ops)
→ derive all views
→ rebuild views
```

因此只把 `op_log.jsonl` 换成 SQLite 并不能解决频繁全量计算。

### 3.3 RawPurged 与严格 append-only 冲突

当前保留期流程是：

```text
追加 RawPurged 墓碑
→ rewriteStore()
→ 物理替换 RawCaptured 中的原文 payload/meta
```

这要求把采集原文最终拆到 `raw_payloads`，否则事件表只能先保持“逻辑 append-only + 受控脱敏例外”。

### 3.4 结算路径可能过期

`ProjectedPlanSettlement.path` 是结算时计算并保存的节点路径。计划节点移动后，如果继续把该字段当作当前归属，会出现错误统计。

---

## 4. 目标数据库 Schema

### 4.1 schema 元数据

```sql
CREATE TABLE schema_meta (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL
);
```

初始 key：

- `schema_version`
- `storage_format_version`
- `created_at`
- `migrated_from`

### 4.2 事件批次

```sql
CREATE TABLE event_batches (
  id TEXT PRIMARY KEY,
  base_seq INTEGER NOT NULL,
  first_seq INTEGER NOT NULL,
  last_seq INTEGER NOT NULL,
  op_count INTEGER NOT NULL,
  format_version INTEGER NOT NULL,
  recorded_at TEXT NOT NULL,
  CHECK (last_seq - first_seq + 1 = op_count),
  CHECK (first_seq = base_seq + 1)
);
```

### 4.3 事件表

```sql
CREATE TABLE events (
  seq INTEGER PRIMARY KEY,
  id TEXT NOT NULL UNIQUE,
  batch_id TEXT NOT NULL REFERENCES event_batches(id),
  kind TEXT NOT NULL,
  device_id TEXT NOT NULL,
  recorded_at TEXT NOT NULL,
  format_version INTEGER NOT NULL,
  payload TEXT NOT NULL CHECK (json_valid(payload))
);

CREATE INDEX idx_events_kind ON events(kind);
CREATE INDEX idx_events_recorded_at ON events(recorded_at);
CREATE INDEX idx_events_device_id ON events(device_id);
```

说明：

- `payload` 继续使用 JSON 序列化事件字段。
- JSON 是事件 payload 格式，不再要求 JSONL 文件作为主存储。
- Phase 4 完成前，不启用严格 `BEFORE UPDATE` / `BEFORE DELETE` 拒绝触发器。

### 4.4 原文独立表

```sql
CREATE TABLE raw_payloads (
  raw_id TEXT PRIMARY KEY,
  source TEXT NOT NULL,
  captured_at TEXT NOT NULL,
  payload TEXT,
  meta TEXT,
  payload_hash TEXT NOT NULL,
  purged_at TEXT,
  FOREIGN KEY (raw_id) REFERENCES events(id)
);

CREATE INDEX idx_raw_payloads_purged_at ON raw_payloads(purged_at);
```

清理后：

- `payload = NULL`
- `meta = NULL`
- `purged_at` 写入清理时间
- `payload_hash` 保留

### 4.5 投影元数据

```sql
CREATE TABLE projection_meta (
  singleton INTEGER PRIMARY KEY CHECK (singleton = 1),
  applied_op_seq INTEGER NOT NULL,
  projection_version INTEGER NOT NULL,
  status TEXT NOT NULL CHECK (status IN ('ready', 'rebuilding', 'invalid'))
);
```

### 4.6 核心读模型

```sql
CREATE TABLE txn_current (
  id TEXT PRIMARY KEY,
  account_id TEXT,
  amount_cents INTEGER NOT NULL,
  direction TEXT NOT NULL,
  flow TEXT NOT NULL,
  status TEXT NOT NULL,
  occurred_at TEXT NOT NULL,
  recorded_at TEXT NOT NULL,
  lifecycle TEXT NOT NULL,
  deleted_at TEXT,
  survivor_txn_id TEXT
);

CREATE INDEX idx_txn_current_account ON txn_current(account_id);
CREATE INDEX idx_txn_current_occurred ON txn_current(occurred_at);
CREATE INDEX idx_txn_current_lifecycle ON txn_current(lifecycle);
```

```sql
CREATE TABLE plan_current (
  id TEXT PRIMARY KEY,
  parent_id TEXT,
  title TEXT NOT NULL,
  direction TEXT NOT NULL,
  amount_cents INTEGER NOT NULL,
  period_start TEXT NOT NULL,
  period_end TEXT NOT NULL,
  lifecycle TEXT NOT NULL,
  FOREIGN KEY (parent_id) REFERENCES plan_current(id)
);

CREATE INDEX idx_plan_current_parent ON plan_current(parent_id);
CREATE INDEX idx_plan_current_period ON plan_current(period_start, period_end);
CREATE INDEX idx_plan_current_lifecycle ON plan_current(lifecycle);
```

```sql
CREATE TABLE plan_settlement_current (
  id TEXT PRIMARY KEY,
  plan_id TEXT NOT NULL,
  txn_id TEXT NOT NULL,
  amount_cents INTEGER NOT NULL,
  kind TEXT NOT NULL,
  occurred_at TEXT NOT NULL,
  recorded_at TEXT NOT NULL,
  status TEXT NOT NULL,
  FOREIGN KEY (plan_id) REFERENCES plan_current(id),
  FOREIGN KEY (txn_id) REFERENCES txn_current(id)
);

CREATE INDEX idx_plan_settlement_plan ON plan_settlement_current(plan_id);
CREATE INDEX idx_plan_settlement_txn ON plan_settlement_current(txn_id);
CREATE INDEX idx_plan_settlement_status ON plan_settlement_current(status);
```

计划树关系不直接保存在 settlement 上，而是使用 closure：

```sql
CREATE TABLE plan_node_closure (
  ancestor_id TEXT NOT NULL,
  descendant_id TEXT NOT NULL,
  depth INTEGER NOT NULL,
  PRIMARY KEY (ancestor_id, descendant_id),
  FOREIGN KEY (ancestor_id) REFERENCES plan_current(id),
  FOREIGN KEY (descendant_id) REFERENCES plan_current(id)
);

CREATE INDEX idx_plan_closure_descendant
  ON plan_node_closure(descendant_id, depth);
```

### 4.7 受控重写审计表，过渡期使用

如果 Phase 4 前仍需物理脱敏 `events.payload`，必须记录：

```sql
CREATE TABLE event_redactions (
  seq INTEGER PRIMARY KEY,
  reason TEXT NOT NULL,
  performed_at TEXT NOT NULL,
  old_payload_hash TEXT NOT NULL,
  new_payload_hash TEXT NOT NULL
);
```

约束：

- 只允许保留期维护路径写入。
- `seq`、事件 id、批次边界、op 数量不得改变。
- 不允许删除事件行。
- 不允许改变 `kind`、`device_id`、`recorded_at`。

---

## 5. 写入事务模型

目标写入链路：

```text
UseCase
→ LedgerTx 生成一批 Op
→ BEGIN IMMEDIATE

1. 校验 events.max(seq) == base
2. INSERT event_batches
3. INSERT events
4. 应用纯 Dart 增量投影规则
5. UPSERT txn_current / plan_current / plan_settlement_current / plan_node_closure
6. UPDATE projection_meta.applied_op_seq

COMMIT
```

失败时：

```text
ROLLBACK
```

任何一步失败都不得留下半批事件或半更新投影。

### 5.1 端口设计方向

为了避免 Application 依赖 SQLite，新增稳定端口，例如：

```dart
abstract interface class TransactionalLedgerStorage {
  Future<int> version();
  Future<List<Op>> readAll();

  Future<AppendOutcome> append(
    List<Op> ops, {
    required int base,
    required LedgerProjectionBatch projection,
  });

  Future<LedgerStateProjection?> loadProjection();
  Future<void> replaceProjection(LedgerStateProjection projection);
  Future<void> clearProjection();
}
```

`LedgerProjectionBatch` 是领域层可序列化的投影变更结果，不包含 SQLite 类型。

旧 `LedgerStore` / `ProjectionStore` 可在过渡期保留，但 bootstrap 最终只注入同一个事务化存储实现。

### 5.2 复杂报表视图

不要把所有派生视图都塞进写事务：

| 类型 | 策略 |
|---|---|
| 核心业务状态 | 同事务强一致 |
| 简单流水/计划查询 | 优先读正规化投影 |
| 复杂报表视图 | 允许短暂 stale，按需或后台重建 |
| 审计视图 | 从 `events` 查询或按需重放 |

---

## 6. 读取与恢复模型

### 6.1 正常启动

```text
读取 projection_meta
→ 读取 events.max(seq)
→ 比较 applied_op_seq
→ 比较 projection_version
→ 一致：直接加载投影
→ 不一致：标记 rebuilding，从 events 重建
```

### 6.2 显式 reload

保留调试和解析规则升级能力：

```text
readAll events
→ fold / derive
→ rebuild projection
```

### 6.3 投影损坏

```text
projection_meta.status = invalid
→ 从 events 重建
→ 校验结果
→ projection_meta.status = ready
```

启动时如果投影状态是 `invalid`，不得把投影作为最终核算结果。

---

## 7. 分阶段实施

---

## Phase 0: ADR 与不变量确认

**Goal:** 先固化架构决策和争议点，再改存储。

**Branch:** `codex/sqlite-storage-adr`

### Task 0.1: 编写架构决策记录

**Files:**
- Create: `docs/adr/2026-12-20-use-sqlite-event-store-and-normalized-projections.md`

- [ ] **Step 1:** 明确 `events` 是唯一权威事实源，投影可丢弃、可重建。
- [ ] **Step 2:** 明确单 SQLite 数据库为目标形态。
- [ ] **Step 3:** 明确 RawPurged 最终语义：只清理 `raw_payloads`，不改写 `events`。
- [ ] **Step 4:** 明确过渡期允许受控 `events.payload` 脱敏的条件和审计要求。
- [ ] **Step 5:** 明确备份从 `op_log.jsonl + projection.sqlite3` 改为 `ledger.sqlite3`。
- [ ] **Step 6:** 明确 JSONL 导出由 `events` 与 `raw_payloads` 生成。
- [ ] **Step 7:** 明确迁移失败回退方式。
- [ ] **Step 8:** 明确本计划不做多设备合并。

### Task 0.2: 确认 settlement path 语义

**Files:**
- Modify: `docs/adr/2026-12-20-use-sqlite-event-store-and-normalized-projections.md`
- Test / Review: `test/application/plan_budget_tree_test.dart`
- Test / Review: `test/domain/plan_budget_rules_test.dart`

- [ ] **Step 1:** 检查现有计划节点移动行为和测试，确认移动后旧结算是否应保留历史路径。
- [ ] **Step 2:** 如果 `path` 是历史归属，设计不可变历史路径存储，不允许随节点移动更新。
- [ ] **Step 3:** 如果 `path` 是当前归属，设计 `plan_node_closure` 并在节点移动时重建受影响路径。
- [ ] **Step 4:** 在 ADR 中写死选择，禁止实现阶段隐式改变业务口径。

### Task 0.3: 确认投影版本与重建策略

**Files:**
- Modify: `lib/domain/projection/ledger_projection.dart`
- Modify: `docs/adr/2026-12-20-use-sqlite-event-store-and-normalized-projections.md`

- [ ] **Step 1:** 保持 `LedgerStateProjection.projectionVersion` 作为读模型语义版本。
- [ ] **Step 2:** 定义新增表结构时的 schema migration 规则。
- [ ] **Step 3:** 定义投影版本不匹配时的自动重建行为。
- [ ] **Step 4:** 定义投影重建期间 UI 是否允许读取旧投影或必须等待。

**Phase 验收:**
- [ ] ADR 完成。
- [ ] 所有不变量可被后续测试验证。
- [ ] 不新增 error / warning。
- [ ] `flutter test` 全绿。

---

## Phase 1: SQLite 事件存储兼容层

**Goal:** 用 SQLite 事件表替代 JSONL 运行时存储，但保持现有投影行为不变。

**Branch:** `codex/sqlite-event-store`

### Task 1.1: 建立 SQLite schema 和迁移框架

**Files:**
- Create: `lib/infra/store/sqlite_schema.dart`
- Create: `lib/infra/store/sqlite_event_store.dart`
- Test: `test/infra/sqlite_event_store_test.dart`

**Interfaces:**

```dart
final class SqliteEventStore implements LedgerStore {
  SqliteEventStore({required File file});
}
```

- [ ] **Step 1:** 创建 `schema_meta` 并写入 `schema_version = 1`。
- [ ] **Step 2:** 创建 `event_batches` 和 `events`。
- [ ] **Step 3:** 开启 WAL 和外键约束。
- [ ] **Step 4:** 在重复打开数据库时验证 schema 版本，不兼容时抛出明确 `StoreFailure`。
- [ ] **Step 5:** 写测试覆盖重复打开不会重复建表或重复迁移。

### Task 1.2: 实现 version / readAll / append

**Files:**
- Modify: `lib/infra/store/sqlite_event_store.dart`
- Test: `test/infra/sqlite_event_store_test.dart`

**Interfaces:**

```dart
abstract interface class LedgerStore {
  Future<int> version();
  Future<List<Op>> readAll();
  Future<AppendResult> append(List<Op> ops, {required int base});
  Future<void> rewrite(List<Op> ops);
}
```

- [ ] **Step 1:** 实现内存缓存与 SQLite 一致的 `version()`。
- [ ] **Step 2:** 实现按 `seq` 排序的 `readAll()`，并把 payload 解析为 `Op`。
- [ ] **Step 3:** 实现 append 前校验 `events.max(seq) == base`。
- [ ] **Step 4:** 在单个事务中插入 `event_batches` 与整批 `events`。
- [ ] **Step 5:** 任一插入失败时回滚，不得留下半批事件。
- [ ] **Step 6:** 空 append 不新增 batch。
- [ ] **Step 7:** 写 FileStore / SqliteEventStore 契约测试，确保 `readAll()` 与 `version()` 等价。
- [ ] **Step 8:** 写 base 冲突、重复 id、非法 JSON payload、事务回滚测试。

### Task 1.3: 实现 JSONL 导入

**Files:**
- Modify: `lib/infra/store/sqlite_event_store.dart`
- Create: `lib/infra/store/op_log_importer.dart`
- Test: `test/infra/op_log_importer_test.dart`

- [ ] **Step 1:** 支持 `op_log.jsonl` 存在且 `ledger.sqlite3` 无事件时自动导入。
- [ ] **Step 2:** 逐行解析现有 JSONL batch，保留原批次边界。
- [ ] **Step 3:** 校验每个 batch 的 `format` 和 `base` 连续。
- [ ] **Step 4:** 展平 ops 并分配连续 `seq`。
- [ ] **Step 5:** 单事务或可恢复分批事务导入。
- [ ] **Step 6:** 导入后校验 op 总数、`max(seq)`、batch 数量、事件 id 唯一性。
- [ ] **Step 7:** 导入成功后将 `op_log.jsonl` 重命名为 `op_log.jsonl.migrated`，不立即删除。
- [ ] **Step 8:** 测试空文件、半行截断、坏 JSON、base 不连续、重复 id、重复启动导入。

### Task 1.4: 过渡期 rewrite 兼容

**Files:**
- Modify: `lib/infra/store/sqlite_event_store.dart`
- Modify: `lib/application/usecases/retention.dart`
- Test: `test/application/retention_test.dart`

- [ ] **Step 1:** 保留现有 RawPurged 物理脱敏语义。
- [ ] **Step 2:** 允许 rewrite 只替换 `events.payload`。
- [ ] **Step 3:** 保持 `seq`、`id`、batch 边界、op 数量、`kind`、`device_id`、`recorded_at` 不变。
- [ ] **Step 4:** 写入 `event_redactions` 审计记录。
- [ ] **Step 5:** 禁止普通业务路径调用 rewrite。
- [ ] **Step 6:** 测试清理后原文不再出现，但 hash、解析结果、流水、事件数量不变。

### Task 1.5: bootstrap 切换与回归

**Files:**
- Modify: `lib/app/bootstrap.dart`
- Modify: `lib/infra/privacy/file_local_data.dart`
- Test: `test/app/bootstrap_storage_migration_test.dart`

- [ ] **Step 1:** bootstrap 根据存储状态选择 FileStore 或 SqliteEventStore。
- [ ] **Step 2:** 同一进程只允许一个权威存储，禁止同时向 JSONL 和 SQLite 双写。
- [ ] **Step 3:** 迁移未完成或校验失败时禁止写入。
- [ ] **Step 4:** 现有投影库 `projection.sqlite3` 在本阶段暂不迁移，行为保持不变。
- [ ] **Step 5:** 验证诊断导出描述与真实存储一致。

**Phase 验收:**
- [ ] 旧 JSONL 导入后 `readAll()` 与 FileStore 一致。
- [ ] `version()` 与原 op 数量一致。
- [ ] 坏数据导入有明确失败路径，不会静默丢事件。
- [ ] RawPurged 回归通过。
- [ ] `flutter analyze` 不新增 error / warning。
- [ ] `flutter test` 全绿。
- [ ] 如果设置页 / 导出文案受影响，执行 `tool/install_ios_simulator.sh` 并在 iPhone 17 模拟器验收。

---

## Phase 2: 正规化核心投影

**Goal:** 把 JSON 快照投影改成可查询、可 Join、可索引的正规化业务表。

**Branch:** `codex/normalized-sqlite-projection`

### Task 2.1: 建立投影 schema

**Files:**
- Modify: `lib/infra/store/sqlite_schema.dart`
- Modify: `lib/infra/store/sqlite_event_store.dart`
- Test: `test/infra/sqlite_projection_schema_test.dart`

- [ ] **Step 1:** 新增 `projection_meta`。
- [ ] **Step 2:** 新增 `txn_current`。
- [ ] **Step 3:** 新增 `plan_current`。
- [ ] **Step 4:** 新增 `plan_settlement_current`。
- [ ] **Step 5:** 新增 `plan_node_closure`。
- [ ] **Step 6:** 创建任务列表中定义的全部索引。
- [ ] **Step 7:** schema version 提升，并写迁移测试。
- [ ] **Step 8:** 废弃旧 `projection.sqlite3`，新投影直接从 `events` 重建。

### Task 2.2: 抽出纯 Dart 投影规则

**Files:**
- Modify: `lib/domain/projection/ledger_projection.dart`
- Create: `lib/domain/projection/ledger_projection_projector.dart`
- Test: `test/domain/ledger_projection_projector_test.dart`

**Interfaces:**

```dart
abstract interface class LedgerProjector {
  LedgerProjectionBatch applyAll(List<Op> ops);
  LedgerProjectionBatch apply(Op op);
  LedgerStateProjection rebuild(List<Op> ops);
}
```

- [ ] **Step 1:** 禁止投影规则依赖 SQLite、Flutter、dart:io。
- [ ] **Step 2:** 保持投影规则可同步执行，I/O 由 Infrastructure 负责。
- [ ] **Step 3:** 将现有 `ProjectedTxn` / `ProjectedPlan` / `ProjectedPlanSettlement` 映射到目标宽表字段。
- [ ] **Step 4:** 实现 rebuild 与 incremental apply 两个入口。
- [ ] **Step 5:** 对随机 op 序列做属性测试：`rebuild(events)` 与 `incrementalApply(events)` 结果一致。
- [ ] **Step 6:** 明确未知 op 的处理：默认不改变核心投影，并保留测试证明。

### Task 2.3: 实现 SQL 投影持久化

**Files:**
- Modify: `lib/infra/store/sqlite_projection_writer.dart`（新建）
- Modify: `lib/infra/store/sqlite_event_store.dart`
- Test: `test/infra/sqlite_projection_writer_test.dart`

- [ ] **Step 1:** 将 `LedgerProjectionBatch` 写入 `txn_current`。
- [ ] **Step 2:** 将计划节点写入 `plan_current`。
- [ ] **Step 3:** 将结算写入 `plan_settlement_current`。
- [ ] **Step 4:** 根据已确认语义维护计划树 closure 或不可变历史路径。
- [ ] **Step 5:** 更新 `projection_meta.applied_op_seq`。
- [ ] **Step 6:** 更新 `projection_meta.projection_version`。
- [ ] **Step 7:** 写入失败时抛出明确异常，供上层事务回滚。
- [ ] **Step 8:** 测试重复写入同一 seq 是幂等的。

### Task 2.4: 从 events 全量重建投影

**Files:**
- Modify: `lib/infra/store/sqlite_event_store.dart`
- Modify: `lib/application/session/ledger_session.dart`
- Test: `test/application/ledger_projection_rebuild_test.dart`

- [ ] **Step 1:** 读取全部 `events.payload` 并解析为 `Op`。
- [ ] **Step 2:** 用纯 Dart projector 从零重建核心投影。
- [ ] **Step 3:** 在事务中清空旧投影表并写入新投影。
- [ ] **Step 4:** 重建成功后设置 `projection_meta.status = ready`。
- [ ] **Step 5:** 重建失败时保持 `invalid`，禁止把旧投影当最终结果。
- [ ] **Step 6:** `projection_version` 不匹配时自动触发重建。
- [ ] **Step 7:** `applied_op_seq` 落后时自动增量补齐或安全重建。
- [ ] **Step 8:** 对比旧 JSONL 导入后的流水、计划、结算金额与现有视图一致。

### Task 2.5: 核心查询迁移

**Files:**
- Modify: `lib/application/queries/projection_queries.dart`
- Modify: `lib/application/queries/plan_queries.dart`
- Test: `test/application/plan_budget_tree_test.dart`
- Test: `test/ui/plan_node_detail_test.dart`
- Test: `test/ui/plan_actual_transactions_page_test.dart`

- [ ] **Step 1:** 优先从正规化投影加载流水生命周期。
- [ ] **Step 2:** 优先从正规化投影加载计划节点状态。
- [ ] **Step 3:** 优先从正规化投影加载有效计划结算。
- [ ] **Step 4:** 删除对 JSON payload 表的运行时读取。
- [ ] **Step 5:** 保持 SQL 查询结果与领域查询函数等价。
- [ ] **Step 6:** 不让 UI 直接查询 SQLite。

**Phase 验收:**
- [ ] 旧数据迁移后流水、计划、结算金额一致。
- [ ] 删除 / 恢复 / 合并 / 拆分流水的投影状态正确。
- [ ] 计划创建、修订、关闭、重开、移动、结算、撤销行为正确。
- [ ] `rebuild == incremental` 属性测试通过。
- [ ] `projection_version` 不匹配时自动重建。
- [ ] `flutter analyze` 不新增 error / warning。
- [ ] `flutter test` 全绿。
- [ ] iPhone 17 模拟器验收首页流水、流水详情、计划列表、计划详情、计划资金进度。

---

## Phase 3: 事件与核心投影同事务写入

**Goal:** 消除事件成功但投影落后的中间态，并去掉普通写入后的全量重放。

**Branch:** `codex/transactional-ledger-storage`

### Task 3.1: 定义事务化存储端口

**Files:**
- Modify: `lib/ports/ledger_store.dart`
- Modify: `lib/ports/projection_store.dart`
- Create: `lib/ports/transactional_ledger_storage.dart`
- Test: `test/application/transactional_ledger_storage_contract_test.dart`

**Interfaces:**

```dart
abstract interface class TransactionalLedgerStorage {
  Future<int> version();
  Future<List<Op>> readAll();
  Future<AppendOutcome> append(
    List<Op> ops, {
    required int base,
    required LedgerProjectionBatch projection,
  });
  Future<LedgerStateProjection?> loadProjection();
  Future<void> replaceProjection(LedgerStateProjection projection);
  Future<void> clearProjection();
}
```

- [ ] **Step 1:** 定义领域层可使用的投影批次类型，不包含 SQLite 类型。
- [ ] **Step 2:** 保持旧 `LedgerStore` / `ProjectionStore` 在迁移期可用。
- [ ] **Step 3:** 定义 Fake 事务化存储，用于 Application 测试。
- [ ] **Step 4:** 定义事件成功但投影失败必须整体回滚的契约。

### Task 3.2: 在写入前计算投影变更

**Files:**
- Modify: `lib/application/session/ledger_session.dart`
- Modify: `lib/domain/projection/ledger_projection_projector.dart`
- Test: `test/application/ledger_session_transactional_projection_test.dart`

- [ ] **Step 1:** `LedgerTx` 生成 Op 后，先对当前投影执行纯 Dart `apply(op)`。
- [ ] **Step 2:** 校验投影规则拒绝的写入不得产生事件。
- [ ] **Step 3:** 生成 `LedgerProjectionBatch`。
- [ ] **Step 4:** 把事件与投影批次一起提交给事务化存储。
- [ ] **Step 5:** 事务提交成功后更新 `LedgerSession` 内存投影。
- [ ] **Step 6:** 禁止在事务外二次 apply 同一批事件。

### Task 3.3: SQLite 实现同事务 append

**Files:**
- Modify: `lib/infra/store/sqlite_event_store.dart`
- Modify: `lib/infra/store/sqlite_projection_writer.dart`
- Test: `test/infra/sqlite_transactional_append_test.dart`

- [ ] **Step 1:** `BEGIN IMMEDIATE`。
- [ ] **Step 2:** 校验 base。
- [ ] **Step 3:** 插入事件批次。
- [ ] **Step 4:** 写入投影批次。
- [ ] **Step 5:** 更新 projection meta。
- [ ] **Step 6:** COMMIT。
- [ ] **Step 7:** 任一 SQL 步骤失败则 ROLLBACK。
- [ ] **Step 8:** 测试模拟投影写入失败后事件不存在。
- [ ] **Step 9:** 测试进程中断后无半批事件。

### Task 3.4: 去掉普通写入后的全量 load

**Files:**
- Modify: `lib/application/session/ledger_session.dart`
- Test: `test/application/ledger_session_incremental_write_test.dart`

- [ ] **Step 1:** append 成功后不再调用 `readAll()`。
- [ ] **Step 2:** append 成功后不再全量 fold。
- [ ] **Step 3:** append 成功后不再全量重建核心投影。
- [ ] **Step 4:** 更新可直接从核心投影读取的视图。
- [ ] **Step 5:** 暂无法增量维护的复杂报表视图显式标记需要派生刷新。
- [ ] **Step 6:** 保留 `reload()` 作为显式全量重放入口。
- [ ] **Step 7:** 增加测试证明普通写入不触发 `readAll()`。
- [ ] **Step 8:** 增加基准记录迁移前后普通写入耗时与启动耗时。

### Task 3.5: 投影失败与恢复

**Files:**
- Modify: `lib/application/session/ledger_session.dart`
- Modify: `lib/infra/store/sqlite_event_store.dart`
- Test: `test/application/ledger_projection_failure_recovery_test.dart`

- [ ] **Step 1:** 投影失败时返回明确失败，不提交事件。
- [ ] **Step 2:** 投影版本不匹配时自动重建。
- [ ] **Step 3:** 投影落后时先补齐或重建。
- [ ] **Step 4:** 投影损坏时禁止把当前表当可信读模型。
- [ ] **Step 5:** 提供显式 rebuild 投影的调试 / 维护入口。
- [ ] **Step 6:** 重建完成后重新执行一致性校验。

**Phase 验收:**
- [ ] 普通写入不再触发 `readAll()`。
- [ ] 事件和核心投影同事务一致。
- [ ] 投影失败时业务命令失败且无事件残留。
- [ ] 多 op 批次投影等价于逐个 apply。
- [ ] 现有 Application / UI 测试全绿。
- [ ] `flutter analyze` 不新增 error / warning。
- [ ] `flutter test` 全绿。
- [ ] iPhone 17 模拟器验收新增、修改、删除、恢复流水和计划结算链路。

---

## Phase 4: 原文拆出事件，启用严格 append-only

**Goal:** 让 `events` 不再保存可清理原文，最终启用物理不可变保护。

**Branch:** `codex/raw-payload-store`

### Task 4.1: 新增 raw_payloads schema

**Files:**
- Modify: `lib/infra/store/sqlite_schema.dart`
- Modify: `lib/domain/model/op.dart`
- Test: `test/infra/raw_payload_store_test.dart`

- [ ] **Step 1:** 创建 `raw_payloads`。
- [ ] **Step 2:** schema version 提升。
- [ ] **Step 3:** 新增 `RawPayloadStore` 端口。
- [ ] **Step 4:** 定义读取原文、读取 meta、清理原文的接口。
- [ ] **Step 5:** schema migration 时把现有 `RawCaptured.payload` / `meta` 拆到 `raw_payloads`。

### Task 4.2: RawCaptured 事件瘦身

**Files:**
- Modify: `lib/domain/model/op.dart`
- Modify: `lib/domain/fold.dart`
- Modify: `lib/application/usecases/replay_parsed.dart`
- Test: `test/domain/fold_raw_payload_test.dart`
- Test: `test/application/replay_parsed_test.dart`

- [ ] **Step 1:** 新事件 payload 只保留 `rawId`、`payloadHash`、来源、时间、payload 字节数等事实。
- [ ] **Step 2:** fold / parser replay 通过端口读取原文。
- [ ] **Step 3:** 旧事件兼容读取逻辑只在迁移器中存在，不在新 fold 中永久分叉。
- [ ] **Step 4:** 原文缺失且未清理时 fold 返回明确证据损坏。
- [ ] **Step 5:** 原文已清理时按现有语义跳过原文，但保留解析结果和哈希。
- [ ] **Step 6:** 测试事件 payload 中不再包含原文。

### Task 4.3: RawPurged 只清理 raw_payloads

**Files:**
- Modify: `lib/application/usecases/retention.dart`
- Modify: `lib/infra/store/sqlite_event_store.dart`
- Test: `test/application/retention_raw_payload_test.dart`

- [ ] **Step 1:** 追加 `RawPurged` 事件。
- [ ] **Step 2:** 在同一事务中把 `raw_payloads.payload` 与 `meta` 置空。
- [ ] **Step 3:** 写入 `purged_at`。
- [ ] **Step 4:** 保留 `payload_hash`。
- [ ] **Step 5:** 不再 UPDATE `events`。
- [ ] **Step 6:** 保持 op 数量、seq、批次边界不变。
- [ ] **Step 7:** 导出文件不含已清理原文。

### Task 4.4: 启用 events 物理保护

**Files:**
- Modify: `lib/infra/store/sqlite_schema.dart`
- Test: `test/infra/sqlite_event_append_only_test.dart`

- [ ] **Step 1:** 添加 `events_no_update` 触发器。
- [ ] **Step 2:** 添加 `events_no_delete` 触发器。
- [ ] **Step 3:** schema version 提升。
- [ ] **Step 4:** 测试 UPDATE / DELETE 被拒绝。
- [ ] **Step 5:** 确认保留期路径不再触发 UPDATE / DELETE `events`。
- [ ] **Step 6:** 更新文档，移除“受控重写事件”的过渡描述。

**Phase 验收:**
- [ ] 清理后 DB 中没有原文。
- [ ] hash 保留。
- [ ] fold / derive / replay 行为不变。
- [ ] `events` UPDATE / DELETE 被数据库拒绝。
- [ ] 导出 JSONL 不含已清理原文。
- [ ] `flutter analyze` 不新增 error / warning。
- [ ] `flutter test` 全绿。
- [ ] iPhone 17 模拟器验收采集入库、流水展示、保留期清理提示和导出文案。

---

## Phase 5: 退役 JSONL 运行时主存储

**Goal:** JSONL 只作为导入、导出和审计格式。

**Branch:** `codex/retire-jsonl-runtime`

### Task 5.1: 导出从 SQLite 生成

**Files:**
- Modify: `lib/infra/privacy/file_local_data.dart`
- Modify: `lib/ui/pages/data_management_settings_page.dart`
- Test: `test/application/export_ledger_jsonl_test.dart`
- Test: `test/ui/data_management_settings_page_test.dart`

- [ ] **Step 1:** 导出器从 `events.seq` 顺序读取事件。
- [ ] **Step 2:** fold 原始批次边界，生成兼容现有格式的 JSONL。
- [ ] **Step 3:** 未清理原文从 `raw_payloads` 合入导出事件。
- [ ] **Step 4:** 已清理原文保持脱敏后的 payload / hash。
- [ ] **Step 5:** 导出文件可被导入器再次导入。
- [ ] **Step 6:** 设置页文案改为“完整账本事件 JSONL 导出”。
- [ ] **Step 7:** 更新隐私说明。

### Task 5.2: 移除 JSONL 运行时读写

**Files:**
- Modify: `lib/app/bootstrap.dart`
- Modify: `lib/infra/store/file_store.dart`
- Test: `test/app/bootstrap_storage_migration_test.dart`

- [ ] **Step 1:** 运行时只注入 SQLite 事务化存储。
- [ ] **Step 2:** FileStore 只保留为测试和迁移工具，不再是 bootstrap 默认实现。
- [ ] **Step 3:** 迁移成功且用户确认前不删除 `op_log.jsonl.migrated`。
- [ ] **Step 4:** 设置页提供迁移状态说明。
- [ ] **Step 5:** 损坏或版本不兼容的 SQLite 禁止写入。
- [ ] **Step 6:** 验证清除本机数据会安全删除 SQLite 主文件、WAL、SHM 和已迁移 JSONL。

### Task 5.3: 备份与恢复

**Files:**
- Modify: `lib/infra/backup/`
- Modify: `lib/ui/pages/data_management_settings_page.dart`
- Test: `test/infra/ledger_sqlite_backup_test.dart`

- [ ] **Step 1:** 备份前暂停写入。
- [ ] **Step 2:** 使用 WAL checkpoint 或 SQLite online backup 生成一致备份。
- [ ] **Step 3:** 恢复使用替换本地数据库语义。
- [ ] **Step 4:** 恢复后执行 `PRAGMA integrity_check`。
- [ ] **Step 5:** 恢复后校验 schema version、事件 seq、batch 连续性。
- [ ] **Step 6:** 恢复后按需重建投影。
- [ ] **Step 7:** 校验失败时禁止写入并提示恢复备份。
- [ ] **Step 8:** 明确恢复不做多设备合并。

**Phase 验收:**
- [ ] 运行时不再读写 `op_log.jsonl`。
- [ ] 导出 JSONL 再导入等价。
- [ ] 备份恢复后事件、投影和 UI 数据一致。
- [ ] WAL 场景备份不丢最后事务。
- [ ] `flutter analyze` 不新增 error / warning。
- [ ] `flutter test` 全绿。
- [ ] iPhone 17 模拟器验收数据导出、导入/恢复提示、清除数据和账本主页面。

---

## 8. 必补测试矩阵

### 8.1 存储契约

- [ ] FileStore 与 SqliteEventStore 对同一 ops 的 `readAll()` 一致。
- [ ] FileStore 与 SqliteEventStore 的 `version()` 一致。
- [ ] append base 正确时成功。
- [ ] append base 冲突时拒绝。
- [ ] empty append 不产生新批次。
- [ ] 事件 payload round-trip 后 `Op` 等价。

### 8.2 JSONL 迁移

- [ ] 正常 JSONL 导入。
- [ ] 空文件导入。
- [ ] 半行截断导入。
- [ ] 坏 JSON 行失败。
- [ ] base 不连续失败。
- [ ] 重复 event id 失败。
- [ ] 未知 op kind 有明确行为。
- [ ] 重复启动不重复导入。
- [ ] 导入后 seq、batch、op 总数一致。

### 8.3 事务原子性

- [ ] 事件成功、投影失败 → 全部回滚。
- [ ] 事件失败 → 投影不变。
- [ ] 多 op 批次中途失败 → 无事件落库。
- [ ] 模拟进程中断 → 无半批事件。
- [ ] projection meta 与 `events.max(seq)` 一致。

### 8.4 投影一致性

- [ ] `rebuild(events) == incrementalApply(events)`。
- [ ] 删除 / 恢复流水。
- [ ] 合并 / 拆分流水。
- [ ] 计划创建 / 修订 / 关闭 / 重开 / 删除。
- [ ] 计划节点移动。
- [ ] 计划结算确认 / 撤销。
- [ ] `projection_version` 变化触发重建。
- [ ] `projection_meta.status = invalid` 时禁止误读。

### 8.5 保留期

- [ ] RawPurged 后原文清理。
- [ ] payload hash 保留。
- [ ] fold / derive 结果不变。
- [ ] op 数量不变。
- [ ] seq 和 batch 边界不变。
- [ ] 导出不含已清理原文。
- [ ] replay 跳过已清理 raw。

### 8.6 备份恢复

- [ ] SQLite 备份后事件和投影一致。
- [ ] WAL 场景备份不丢最后事务。
- [ ] 恢复后 `integrity_check` 通过。
- [ ] JSONL 导出再导入等价。
- [ ] 恢复后投影可重建。

### 8.7 性能

- [ ] 普通写入不触发 `readAll()`。
- [ ] 启动有效投影时避免全量 fold。
- [ ] 记录重建投影耗时。
- [ ] 记录迁移前后启动耗时。
- [ ] 记录迁移前后普通写入耗时。

---

## 9. 风险与控制

| 风险 | 影响 | 控制 |
|---|---|---|
| RawPurged 与 append-only 冲突 | 保留期功能破坏或事件模型定义矛盾 | 先使用受控 rewrite 审计；Phase 4 拆出 raw 后启用严格触发器 |
| 只换文件不换读路径 | 读性能没有提升 | Phase 3 明确去掉普通写入后的 `load()` |
| SQL 重写业务规则 | 出现第二套口径 | 投影状态机保持纯 Dart，SQL 只持久化 |
| settlement path stale | 计划金额统计错误 | Phase 0 先定义语义，再用 closure 或不可变历史路径 |
| SQLite 文件损坏 | 本地账本不可用 | WAL checkpoint / backup / integrity_check / JSONL 导出兜底 |
| 迁移重复执行 | 重复事件 | 迁移状态与 schema_meta 标记，导入前校验非空 |
| 投影 bug | 当前状态错误 | 投影可全量重建，并做 `rebuild == incremental` 属性测试 |
| 旧 projection.sqlite3 残留 | 用户误解数据源 | 明确废弃，清除数据时一并处理 |
| 备份复制 WAL 不一致 | 最后事务丢失 | 使用 checkpoint 或 online backup，不裸拷贝正在写入文件 |

---

## 10. 提交与验收流程

每个 Phase 独立分支和独立提交：

1. 新建独立 worktree / 分支。
2. 只修改当前任务需要的文件。
3. 先写失败测试，再实现最小行为。
4. 每个任务完成后运行定向测试。
5. 每个 Phase 完成后运行：

```bash
flutter analyze
flutter test
```

判定标准：

- `flutter analyze` 不新增 error / warning。
- `flutter test` 全绿。
- 历史 info 提示不顺手清理。

涉及 UI / 数据展示 / 导出入口 / 设置页文案的阶段，必须执行：

```bash
tool/install_ios_simulator.sh
open /tmp/ios-sim-iPhone-17.png
```

模拟器验收至少覆盖：

- 首页流水列表；
- 流水详情；
- 计划列表；
- 计划详情；
- 计划资金进度；
- 数据管理 / 导出页面；
- 深浅色下关键页面无溢出或异常。

提交信息使用中文 + Conventional Commits，例如：

```text
docs(adr): 确定 SQLite 事件存储与投影边界
feat(storage): 新增 SQLite 事件存储兼容层
feat(projection): 建立正规化流水与计划读模型
feat(storage): 事件与核心投影同事务提交
feat(capture): 采集原文迁移到独立保留期存储
refactor(export): 从 SQLite 生成账本 JSONL 导出
```

---

## 11. 最终推荐

推荐执行本计划的目标架构：

```text
单 SQLite 账本数据库
├── events：权威事实源，可重放
├── raw_payloads：原文独立保留期存储
└── projections：正规化业务状态读模型
```

推荐排序：

1. 先写 ADR，明确 RawPurged、settlement path、备份和迁移回退。
2. 先做 SQLite 事件存储兼容层。
3. 再做正规化投影。
4. 再做事件与核心投影同事务。
5. 再拆 raw payload，启用严格 append-only。
6. 最后退役 JSONL 运行时主存储，保留 JSONL 导出。
