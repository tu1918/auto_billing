# 手动改状态、合并疑似同一笔与手动添加流水 设计

- 日期：2026-11-10
- 状态：已定稿（自动模式下按默认决策开工，决策见 §6）
- 范围：流水视图的手工编辑入口
- 关联：`docs/architecture.md` §3 / §4 / §15，`docs/superpowers/specs/2026-11-08-m2-txn-list-and-balance-calibration-design.md`

## 1. 为什么做

自动派生已经把通知、短信、账单、支付页面合成流水，但用户仍会遇到三件只能由人判断的事：

- 分类错了。一笔真实支出被关键词判成转账，或一笔还款被算进支出。用户需要直接说「这笔是支出 / 收入 / 不计入」。
- 同额同账户的两条流水，可能是同一笔被读了两遍，也可能是两笔真实交易。账本现在只报「疑似同一笔」，没有合并或拒绝的入口。
- 现金、朋友代付、平台没记住的消费，账本里根本没有证据。用户需要一个补记入口。

三件事都只写证据层（op_log），派生结果照常重算。

## 2. 目标与非目标

**目标**

- 流水行提供「修改状态」菜单：支出 / 收入 / 不计入，立即生效，跨重启保留。
- 「疑似同一笔」在相关流水行上显示 chip；点开候选列表，可以「合并为一笔」或「不是同一笔」。
- 首页底部正中提供 `+` 按钮，手动添加一条流水：金额、支出 / 收入 / 不计入、时间、账户、说明。
- 手动改的状态优先于自动分类与自动合并（用户决定覆盖推断）。
- 全部变更只追加 op，派生层可重放。

**非目标**

- 不做删除流水（`TxnDeleted` 已有证据类型，但本期不给入口）。
- 不做编辑金额、时间、账户（金额错了先改状态或补一笔反向流水）。
- 不做撤销 / 编辑历史（op 只追加，改错再点一次正确的状态）。
- 不把「已退款 / 已关闭」做成手动状态；它们继续来自账单证据。
- 不做批量修改、搜索、按账户筛选。

## 3. 领域模型

### 3.1 状态 = 收支类型 `FlowKind`

`FlowKind` 增加 `excluded`（不计入）。菜单只暴露三种：

| 菜单 | FlowKind | 计入收入 | 计入支出 | 影响余额 |
|---|---|---|---|---|
| 支出 | `expense` | 否 | 是 | 是（按方向） |
| 收入 | `income` | 是 | 否 | 是（按方向） |
| 不计入 | `excluded` | 否 | 否 | 是（按方向） |

余额始终由 `direction` 决定，与 `flow` 无关；`excluded` 只影响收支统计与展示（中性色、不加正负号、标签「不计入」）。

### 3.2 修改状态复用 `FieldLocked`

不新增 op。写 `FieldLocked(txnId, field: 'flow', value: FlowKind.name)`。

派生顺序：分类 → 自动合并 → 转账配对 → 用户字段锁。字段锁最后生效，所以能推翻自动分类与自动配对给出的「转账」。转账分组 id 保留，但展示与统计听用户的。

字段锁跟随合并后的 survivor：用户锁在被吸收成员上的字段，重映射到 survivor；survivor 自己的锁优先。为此把 `FieldLocked` 的收集从「边遍历边写 map」改为「先保留有序列表，合并结果出来后再映射」，保证「最后一次决定生效」。

### 3.3 合并 / 拒绝疑似同一笔

新增两条证据：

```dart
TxnMergeConfirmed(txnIds)   // 这些流水是同一笔，合并
TxnMergeRejected(txnIds)    // 这些流水不是同一笔，不要再提示
```

`mergeTxns` 接受 `confirmedGroups` 与 `rejectedIds`，按组决策：

1. 组内有人被确认合并，且成员账户、金额、方向一致 → 合并（即使自动规则判为 ambiguous）。
2. 组内有人被拒绝 → 原样保留，不产生「疑似同一笔」。
3. 其他情况沿用现有规则。

金额 / 账户 / 方向不一致的强键冲突组不合并：合并会丢掉一条证据，界面也只给「不是同一笔」。确认合并仍要求成员满足同账户、同金额、同方向。

合并结果沿用现有 `_mergeGroup`：survivor 是组内最早一条，来源与平台取并集，时间 / 商户 / 描述按显式程度取。

### 3.4 手动添加流水

新增证据 `TxnAdded`：

```dart
TxnAdded(accountHint, occurredAt, amountCents, direction, flow, counterparty, description)
```

派生为一条 `Txn`：

- `id = 'manual:<opId>'`，来源 `{manual}`，平台 `{manual}`，状态 `ok`。
- `flow` 只能是 `expense` / `income` / `excluded`；`income` 强制 `inflow`，`expense` 强制 `outflow`，`excluded` 用用户选的方向（默认流出）。
- 账户按 `canonicalAccountHint` 归一；账户不存在时建一个未认领账户（不计入资产，和现有「待认领」规则一致）。
- 余额口径不变：发生时间早于最近一次校准的时刻时，这笔钱已包含在期初余额里，不再重复累加。

不复用 `AdjustmentAdded`：它表达「余额校准」，没有方向、账户名以外的分类信息，也没有来源标记；手动流水需要完整的一笔交易。

## 4. 界面

- **流水行**：金额右侧一个 `⋮` 菜单，第一行是禁用的标题「修改状态」，下面三项 支出 / 收入 / 不计入，当前状态打勾。写失败用 SnackBar 报错并保持原样。
- **疑似同一笔 chip**：候选组内每条流水的副标题下显示 `ActionChip('疑似同一笔')`；点击打开候选列表（底部弹层），列出每条的日期时间、对方 / 说明、账户、金额与来源；底部「合并为一笔」（组内账户金额方向一致时可用）与「不是同一笔」。
- **`+` 按钮**：`Scaffold` 的 `FloatingActionButtonLocation.centerFloat`，tooltip「添加流水」，流水页与账户页都可见（从哪一页补记都是同一件事）。对话框字段：金额、支出 / 收入 / 不计入（分段按钮）、不计入时的转入 / 转出、时间（默认现在，可改日期与时间）、账户（已有账户下拉，可切到手动输入新账户名）、说明（可选）。
- 账户详情页复用 `TxnDaySection`，不传回调，所以没有菜单与 chip。

## 5. 组件

- `lib/domain/model/ledger_view.dart`：`FlowKind.excluded`。
- `lib/domain/model/op.dart`：`TxnAdded`、`TxnMergeConfirmed`、`TxnMergeRejected`。
- `lib/domain/rules/dedupe.dart`：合并 / 拒绝决策。
- `lib/domain/derive.dart`：收集新证据、字段锁重映射、手动流水、`excluded`。
- `lib/application/usecases/set_txn_flow.dart`
- `lib/application/usecases/merge_txns.dart`（确认与拒绝两个用例）
- `lib/application/usecases/add_txn.dart`
- `lib/ui/widgets/merge_candidate_sheet.dart`
- `lib/ui/widgets/add_txn_dialog.dart`
- `lib/ui/widgets/txn_day_section.dart`：菜单、chip、`excluded` 展示。
- `lib/ui/widgets/txns_view.dart`：候选组映射与回调。
- `lib/ui/pages/home_page.dart`：`+` 按钮与写操作编排。

## 6. 默认决策（自动模式下由实现者代选）

1. 「修改状态」只有 支出 / 收入 / 不计入 三项；转账、理财申赎等仍由自动分类给出，用户想覆盖时选「不计入」。
2. `excluded` 不改方向，余额照旧按方向变动；它只退出收支统计。
3. 「合并为一笔」要求组内账户、金额、方向一致；强键冲突（同单号不同金额）只允许拒绝。
4. 合并后保留组内最早一条的 id，来源与平台取并集，不给用户选 survivor。
5. 拒绝记录按组内全部 id 写入；之后同一组再来新证据，仍然不再提示。
6. 手动流水的账户不存在时自动建未认领账户，不自动认领、不自动计入资产。
7. 手动流水的金额恒为正数，方向由状态决定；不计入时由用户选转入 / 转出。
8. 手动流水不进入解析与合并，也不参与「疑似同一笔」。
9. 修改状态立即写入并重算，不做二次确认；同一个菜单再点一次别的状态即覆盖。
10. 菜单与 chip 只在流水页出现；账户详情页保持只读。
11. 新增 op 只增不改：`opFormatVersion` 不变，旧账本不需要迁移。

## 7. 验证

```bash
flutter analyze
flutter test
```

- Domain：字段锁把支出改成不计入后退出收支统计；字段锁跟随合并后的 survivor；确认合并把 ambiguous 组塌缩为一笔并合并来源；拒绝后不再产生待确认；金额冲突组拒绝合并；手动流水计入余额与收支，未认领账户自动出现。
- Application：四个用例各写一条预期 op，视图立即更新。
- UI：行内菜单改状态；chip 打开候选列表并回调合并 / 拒绝；`+` 按钮打开对话框并写入；`excluded` 显示中性色与「不计入」。
