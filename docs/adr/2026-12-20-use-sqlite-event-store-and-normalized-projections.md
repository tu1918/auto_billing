# ADR-2026-12-20：使用 SQLite 事件账本与正规化状态投影

- 状态：已接受
- 日期：2026-12-20
- 关联计划：`docs/superpowers/plans/2026-12-20-sqlite-event-store-normalized-projection.md`
- 关联设计：`docs/state-projection-architecture.md`

## 背景

当前事实写入保存在 `op_log.jsonl`，核心状态投影保存在另一个 `projection.sqlite3`。这条链路存在三个结构性问题：

1. 一次业务写入跨越事件日志和投影两个文件，事件提交成功而投影更新失败时会留下短暂甚至持久的落后状态。
2. 投影表保存整份 JSON 快照，不能直接用索引、Join 和聚合承载正规化查询。
3. `RawPurged` 通过物理改写 `RawCaptured` 的原文完成脱敏，与“事件只追加”的最终目标冲突。

本 ADR 固化目标存储的权威边界、事务边界、重建规则、原文保留期规则、结算路径语义以及迁移和备份策略。它是后续分阶段实施的上位决策；具体表结构以计划和迁移代码为准。

## 决策

### 1. `events` 是唯一权威事实源

- 权威账本事实只存在于 `events`。`seq` 是全局重放顺序，`events.id` 是稳定事件身份。
- `txn_current`、`plan_current`、`plan_settlement_current` 等业务表都是可丢弃、可重建的读模型。
- 投影可以从 `events` 全量重建，但投影表不能被反向当作事实源来修复或补写事件。
- UI、Widget、页面控制器和 Application 用例不得直接写投影表；投影规则保持为纯 Dart 领域函数，SQLite 只负责事务、持久化和查询。
- 普通业务路径不得 `UPDATE` 或 `DELETE` `events`。最终形态由数据库触发器拒绝这两类操作。

由此形成两条硬约束：

```text
events.max(seq) == projection_meta.applied_op_seq  // 投影 ready 时
rebuild(events) == incrementalApply(events)         // 同一 projectionVersion 下
```

### 2. 目标形态是单个 `ledger.sqlite3`

目标数据库同时包含事件、批次、原文引用、投影元数据和正规化投影表。事件与核心状态投影通过同一个 SQLite 事务提交，普通业务写入不再先写 JSONL、再更新另一个数据库。

分阶段迁移期间允许保留旧 `op_log.jsonl` 和 `projection.sqlite3` 以支持兼容、核对和回退，但同一进程只能有一个权威读取路径，禁止同时向 JSONL 和 SQLite 双写。旧文件完成使命后退役，不能继续参与运行时事实读取。

### 3. 事件批次和连续序号由存储层强制校验

一次业务写入产生的全部事件属于同一批次，必须整体提交或整体回滚。存储层在写入前校验以下不变量：

- `first_seq == base_seq + 1`；
- `last_seq - first_seq + 1 == op_count`；
- 实际插入的事件数与 `op_count` 相同；
- 批次内 `seq` 连续且与全局 `events.max(seq)` 衔接；
- `events.id` 全局唯一；
- 空批次不创建 `event_batches` 记录。

核心投影也属于该事务。投影失败时，事件批次和本批全部事件一并回滚，业务命令明确失败。

### 4. 正规化投影采用版本化自动重建

`projection_version` 表示领域读模型语义版本，不是 SQLite 物理结构版本。以下变化必须提升 `projection_version`：

- 读模型字段的含义或计算口径变化；
- 增量投影与全量重建的状态机变化；
- 投影持久化结构发生无法仅靠 schema migration 等价转换的变化。

以下变化提升 `schema_version`，不提升 `projection_version`：

- 新增索引、表或辅助元数据；
- 不改变业务语义的列类型、约束或迁移脚本变化；
- 启用触发器、WAL 等物理存储能力。

SQLite schema migration 必须按 `schema_version` 顺序执行、可重复检测且写入 `schema_meta`；遇到未知的更高版本时失败关闭，不能猜测结构继续写入。

`projection_meta.projection_version` 与当前代码不一致、`applied_op_seq != events.max(seq)`、`status != ready` 或投影校验失败时，都不把现有投影当作可信结果。恢复流程为：

1. 将状态标记为 `rebuilding`；
2. 从 `events` 按 `seq` 读取并交给纯 Dart projectors 全量重建；
3. 在同一事务中替换投影表并写入 `applied_op_seq`、`projection_version` 和 `ready`；
4. 重建失败则保留或写入 `invalid`，禁止核心读路径继续使用旧表。

重建期间 UI 必须等待核心投影就绪或显示重建/失败状态，不得把旧投影作为最终核算结果展示。设计上优先等待一致性，而不是用可见的旧金额换取短暂可用性。

### 5. 结算路径采用不可变历史快照

`PlanSettlementConfirmed.path` 记录结算发生时的归属，不是节点的当前祖先链。现有领域实现和回归测试已经固定了这一业务口径：

- `planSettlementPath` 在结算时快照节点及其全部祖先；
- `test/application/plan_funding_test.dart` 的“结算之后移动节点，已经发生的结算不跟着搬家”验证节点移动后旧父节点仍保留该笔已发生金额；
- 没有路径快照的旧结算只在首次迁移/补算时按事发时的树补齐，补齐后同样冻结；不能随着未来节点移动重算。

因此，目标 schema 中：

- `plan_node_closure` 只表达计划节点的**当前**树结构，用于当前树查询和汇总，节点移动时重建受影响关系；
- 结算历史归属使用不可变的 `plan_settlement_path_nodes(settlement_id, node_id, ...)` 存储，作为 `PlanSettlementConfirmed.path` 的正规化投影；
- `PlanBudgetNodeMoved` 只更新 `plan_current` 和 `plan_node_closure`，不得更新已经确认结算的路径；
- `PlanFundingSettlementRevoked` 只改变结算的当前有效状态，不删除其历史路径；重放需要知道这笔结算曾经归属过哪些节点。

这条规则避免把历史结算按当前计划树重新归属，也避免不同报表因节点移动而追溯性改写已发生金额。`plan_node_closure` 不能替代历史路径表。

### 6. 原文拆到 `raw_payloads`，最终不改写事件

最终形态中，`RawCaptured` 事件只保存 `rawId`、`payloadHash`、来源、采集时间和长度等事实元数据；可清理的采集原文与可变 meta 存在 `raw_payloads`。

`RawPurged` 的最终语义是：追加脱敏/清理事实事件，并在同一事务中把对应 `raw_payloads.payload`、`raw_payloads.meta` 置空、写入 `purged_at`、保留 `payload_hash`。该操作不 `UPDATE`、不 `DELETE` `events`，不改变事件数量、`seq` 或批次边界。重放遇到已清理原文时按既有业务语义跳过原文内容，同时保留解析结果和哈希；导出不得重新写出已清理原文。

原文拆分完成前，过渡实现若仍需脱敏 `events.payload`，只允许由保留期维护路径执行，并满足全部条件：

- 只替换 `events.payload` 中被标记为敏感的原文内容；
- 不改变 `seq`、`id`、`batch_id`、`kind`、`device_id`、`recorded_at`、格式版本或批次计数；
- 在 `event_redactions` 记录 `seq`、原因、执行时间、旧 payload hash 和新 payload hash；
- 普通业务写路径不得调用 rewrite；
- Phase 4 完成后启用 `events` UPDATE/DELETE 拒绝触发器，删除这一过渡能力。

### 7. 备份与恢复以 `ledger.sqlite3` 为准

迁移完成后，用户备份的对象从 `op_log.jsonl + projection.sqlite3` 改为 `ledger.sqlite3`。备份前应暂停写入，并通过 WAL checkpoint 或 SQLite online backup 生成一致快照；禁止在可能仍有未 checkpoint 事务时裸复制主文件。

恢复是“替换本地数据库”的语义，不与本机现有数据合并。恢复后必须依次执行：

1. `PRAGMA integrity_check`；
2. 校验 `schema_version` 和存储格式版本；
3. 校验事件 `seq`、批次边界、事件数量和 id 唯一性；
4. 按需重建投影并核对 `applied_op_seq` 与 `projection_version`。

任一步失败都进入禁止写入的错误状态并提示用户恢复可用备份，不能带着损坏或版本不兼容的数据库继续启动业务写入。备份中的投影用于缩短启动，不作为恢复真实性的唯一依据。

### 8. JSONL 保留为导出、审计和迁移格式

运行时事实源切换到 SQLite 后，JSONL 不再承担主存储职责，但保留为可交换、可审阅格式：

- 导出按 `events.seq` 读取事实，并按原批次边界组装兼容 JSONL；
- 未清理原文从 `raw_payloads` 合入导出结果；
- 已清理原文只输出清理后的 payload、状态与保留的 hash；
- 导出文件必须能被导入器再次导入，且事件身份、顺序、批次和业务结果等价；
- 任何导出不得因为投影可读而跳过权威事件。

### 9. JSONL 迁移失败时保持原文件可用并禁止双写

首次从 JSONL 迁移到 `ledger.sqlite3` 时，先写入独立的新数据库并验证，不先删除或改写源文件。导入校验至少覆盖格式版本、batch base 连续、全局 seq 连续、op 总数、幂等 batch key 与 event id 唯一性。不支持的格式版本和未知 op kind 明确失败，不静默跳过。

迁移成功后：

- bootstrap 原子切换到 SQLite 权威路径；
- 将 `op_log.jsonl` 重命名为 `op_log.jsonl.migrated` 保留，不在成功当刻删除；
- 旧 `projection.sqlite3` 不作为事实源导入，核心投影从事件重建；
- 重复启动通过迁移标记和事件幂等键识别已完成状态，禁止重复导入。

迁移失败时：

- `op_log.jsonl` 保持原样且继续可作为只读回退依据；
- 不把未完成或未校验的 `ledger.sqlite3` 投入业务写入；
- 记录明确诊断，保留可恢复的导入阶段或清理后从源文件重试；
- 禁止同时向 JSONL 和 SQLite 双写来“抵消”失败。

只有用户确认迁移结果后，才按数据清理/备份策略删除 `.migrated` 文件。

### 10. 本计划不实现多设备合并

本计划只解决单机本地账本的存储、投影和恢复。`events`、`seq` 与批次约束为未来同步保留清晰边界，但不在本阶段定义设备间冲突合并、因果合并或远端收敛协议。备份恢复也是整库替换，不做多设备合并。

## 结果与代价

### 正面结果

- 核心写入与核心投影强一致，不再依赖“下次启动再修投影”。
- 读取可以直接使用正规化表、索引和 Join，无需每次都 fold 全量事件。
- 投影损坏或规则升级时仍可从权威事件恢复。
- 历史结算归属、当前计划树和可清理原文有各自的明确存储，不再混用语义。
- 备份只有一个权威数据库，迁移失败有可验证的回退路径。

### 代价与约束

- 需要维护增量投影与全量重建两条入口，并用等价性测试防止规则分叉。
- schema migration 与 projection version 必须分别管理，不能以删库重建代替物理迁移。
- 投影重建期间核心页面需要等待或显示错误，不接受展示可能错误的旧金额。
- 在 Phase 4 完成前，保留期仍存在受控改写事件 payload 的过渡复杂度，必须有审计和后续删除该能力的明确步骤。

## 不变量清单

后续实现和测试至少验证以下不变量：

1. 单次业务写入的全部事件与核心投影同事务提交或回滚。
2. `events.seq` 连续；批次首尾区间和数量与事件行一致；事件 id 唯一。
3. 投影为 `ready` 时，`applied_op_seq == events.max(seq)`。
4. `projection_version` 变化可从事件自动重建；失败时状态为 `invalid` 且禁止可信读取。
5. `rebuild(events)` 与逐步 `apply` 的最终状态等价。
6. 节点移动不改变已确认结算的历史路径；当前树关系由 closure 单独维护。
7. 最终 RawPurged 只清空 `raw_payloads` 的内容并保留 hash，不修改 `events`。
8. 最终 `events` 的 UPDATE/DELETE 被数据库拒绝。
9. JSONL 导出可再次导入；已清理原文不会重新出现在导出中。
10. 备份恢复执行完整性与版本校验；失败时禁止写入，且不执行多设备合并。
