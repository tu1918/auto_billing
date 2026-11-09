# 资金路径与手动对账 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 先补齐“手动改状态 + 手动合并/拒绝”的最小闭环，再引入 L0 订单 / L1 支付单 / L2 资金腿的路径模型和候选匹配。

**Architecture:** 第一期保持 `Txn` 作为 L2 腿，新增用户决定 op（`FieldLocked` 扩展、`TxnLinked`、`TxnLinkRejected`），把 `mergeTxns` 改成一对一并为歧义生成 pending 候选；第二期给 `TxnDraft`/`Txn` 增加层标记和 `matchTime`，由 `matchPaths` 派生 `PaymentPath`，歧义路径继续由用户选。

**Tech Stack:** Dart / Flutter、现有 `flutter_test`、无新增依赖。

**Spec:** `docs/superpowers/specs/2026-11-08-payment-path-model-design.md`

## Global Constraints

- 金额一律整数分，禁止浮点。
- `lib/domain` 保持纯 Dart：禁止 `package:flutter/*`、`dart:io`、`drift`、网络与插件。
- 用户决定只写 op；`derive` 必须可重放、结果只由证据与配置决定。
- 不新增第三方依赖。
- 每个任务结束跑 `flutter test` 与 `flutter analyze`，必须通过。
- 第一期完成后应可独立上线；第二期不得破坏第一期的 op 与测试。

## Review Focus

- 两笔等额支付、只找到一笔支付记录：不得自动塌缩成一笔；必须生成 `mergeCandidate` 候选，由用户选。
- 手动 flow/status 必须在重放和后续自动合并后仍然生效，不能被自动分类覆盖。
- 一对一合并：1 条账单 + 2 条同额通知不得变成 1 条。
- 美团/支付宝同一笔消费：账户、金额、时间对得上就合并；对不上就标候选，不得静默重复计支出。
- 旧 op / 旧 `TxnDraft` JSON 没有新字段时仍能加载，默认 `layer = leg`。

---

## Phase 1：手动改状态 + 手动合并（优先上线）

### Task 1: 让 `FieldLocked` 覆盖 flow / status

**Files:**
- Modify: `lib/domain/model/ledger_view.dart`
- Modify: `lib/domain/derive.dart`
- Test: `test/domain/derive_test.dart`

**Interfaces:**
- Consumes: `FieldLocked(txnId, field, value)` from `lib/domain/model/op.dart`。
- Produces: `Txn.flowLocked`（`bool`，默认 `false`）；`Txn.copyWith(..., bool clearGroupId = false)`。
- `derive` 在自动分类、配对、分组之后应用 `flow` / `status`；最终 flow 不是 `transfer` 的组失效。

- [ ] **Step 1: 写失败测试 `D-20 手动 flow 覆盖自动分类`**

```dart
test('D-20 手动 flow 覆盖自动分类', () {
  final evidence = fold([
    Parsed(
      id: 'p1', deviceId: 'dev', recordedAt: t,
      rawId: 'r1', parserVersion: 1,
      drafts: [draft(amount: 1200, direction: Direction.outflow, row: 0)],
      issues: const [],
    ),
    FieldLocked(
      id: 'l1', deviceId: 'dev', recordedAt: t,
      txnId: 'txn:r1:0', field: 'flow', value: 'transfer',
    ),
  ]);
  final view = derive(evidence);
  expect(view.txns.single.flow, FlowKind.transfer);
  expect(view.txns.single.flowLocked, isTrue);
  expect(view.expenseCents(DateTime(2026, 11)), 0);
});
```

- [ ] **Step 2: 跑测试确认失败**

Run: `flutter test test/domain/derive_test.dart --plain-name 'D-20 手动 flow 覆盖自动分类'`
Expected: FAIL，`flow` 仍是 `expense` 或 `flowLocked` 不存在。

- [ ] **Step 3: 实现**

在 `Txn` 增加 `final bool flowLocked;`（构造函数默认 `false`），`copyWith` 透传。
在 `withCorrections` 中读取 `patch['flow']` / `patch['status']`，用 `FlowKind.values.byName` / `TxnStatus.values.byName` 解析；`flowLocked: flowText != null || txn.flowLocked`。

- [ ] **Step 4: 跑测试确认通过**

Run: `flutter test test/domain/derive_test.dart --plain-name 'D-20 手动 flow 覆盖自动分类'`
Expected: PASS。

- [ ] **Step 5: 写失败测试 `D-21 手动 status 覆盖` 与 `D-22 手动 flow 使自动转账组失效`**

`D-21`：同一笔流水写 `FieldLocked(field: 'status', value: 'closed')`，断言 `view.txns.single.isClosed`。

`D-22`：两条草稿 `零钱 outflow 10000 description '提现'` 与 `招商银行储蓄卡(1234) inflow 10000 description '微信零钱提现'` 自动配对；再写一条 `FieldLocked(txnId: 'txn:r1:0', field: 'flow', value: 'expense')`。断言：

```dart
expect(view.groups, isEmpty);
expect(view.expenseCents(DateTime(2026, 11)), 10000);
expect(view.txns.firstWhere((t) => t.id == 'txn:r1:0').groupId, isNull);
```

- [ ] **Step 6: 实现组失效**

在 `txns` 构建完成后：

```dart
final finalById = {for (final txn in txns) txn.id: txn};
final validGroups = <TransferGroup>[];
for (final group in groups) {
  final members = group.txnIds.map((id) => finalById[id]).whereType<Txn>().toList();
  if (members.length == group.txnIds.length &&
      members.every((txn) => txn.flow == FlowKind.transfer)) {
    validGroups.add(group);
  } else {
    for (final id in group.txnIds) {
      final txn = finalById[id];
      if (txn != null) finalById[id] = txn.copyWith(clearGroupId: true);
    }
  }
}
```

返回 `txns: finalById.values.toList()..sort(...)` 与 `groups: validGroups`。

- [ ] **Step 7: 跑测试并提交**

Run: `flutter test test/domain/derive_test.dart`
Expected: PASS。

```bash
git add lib/domain/model/ledger_view.dart lib/domain/derive.dart test/domain/derive_test.dart
git commit -m "feat: let manual flow and status override derived txn fields"
```

---

### Task 2: `SetTxnFlowUseCase`

**Files:**
- Create: `lib/application/usecases/set_txn_flow.dart`
- Test: `test/application/set_txn_flow_test.dart`

**Interfaces:**
- Consumes: `LedgerSession`、`FieldLocked`、`FlowKind`。
- Produces:

```dart
final class SetTxnFlowUseCase {
  const SetTxnFlowUseCase({required this.session});
  final LedgerSession session;
  Future<void> call({required String txnId, required FlowKind flow});
}
```

- [ ] **Step 1: 写失败测试**

```dart
test('手动把一笔支出改成资金调度', () async {
  final session = await importedSession();
  final txn = session.view.txns.firstWhere((t) => t.flow == FlowKind.expense);
  await SetTxnFlowUseCase(session: session)(txnId: txn.id, flow: FlowKind.transfer);
  final updated = session.view.txns.firstWhere((t) => t.id == txn.id);
  expect(updated.flow, FlowKind.transfer);
  expect(updated.flowLocked, isTrue);
  expect(session.evidence.decisions.whereType<FieldLocked>(), hasLength(1));
});

test('不存在的流水拒绝写入', () async {
  final session = await importedSession();
  await expectLater(
    SetTxnFlowUseCase(session: session)(txnId: 'nope', flow: FlowKind.transfer),
    throwsArgumentError,
  );
});
```

复用 `test/application/claim_account_test.dart` 的 `FixedClock`、`SeqIdGen`、`importedSession()` 写法。

- [ ] **Step 2: 跑测试确认失败**

Run: `flutter test test/application/set_txn_flow_test.dart`
Expected: FAIL，`set_txn_flow.dart` 不存在。

- [ ] **Step 3: 实现**

`call` 先检查 `session.view.txns.any((txn) => txn.id == txnId)`，不存在则 `throw ArgumentError('流水不存在')`；然后 `session.run` 追加：

```dart
FieldLocked(
  id: id, deviceId: tx.deviceId, recordedAt: now,
  txnId: txnId, field: 'flow', value: flow.name,
)
```

- [ ] **Step 4: 跑测试并提交**

Run: `flutter test test/application/set_txn_flow_test.dart`
Expected: PASS。

```bash
git add lib/application/usecases/set_txn_flow.dart test/application/set_txn_flow_test.dart
git commit -m "feat: add set txn flow use case"
```

---

### Task 3: `mergeTxns` 改一对一 + 歧义候选

**Files:**
- Modify: `lib/domain/derivation_config.dart`
- Modify: `lib/domain/rules/dedupe.dart`
- Modify: `lib/domain/model/ledger_view.dart`
- Modify: `lib/domain/derive.dart`
- Test: `test/domain/dedupe_test.dart`

**Interfaces:**
- Consumes: `Txn`、`TxnSource`、`DerivationConfig`。
- Produces:

```dart
final class MergeOutcome {
  const MergeOutcome({required this.txns, required this.pending});
  final List<Txn> txns;
  final List<PendingItem> pending;
}

Txn mergeTxnGroup(List<Txn> txns);

MergeOutcome mergeTxns(
  List<Txn> txns, {
  DerivationConfig config = const DerivationConfig(),
  Set<String> rejectedLinks = const {},
});
```

`DerivationConfig` 新增：

```dart
this.notifyMergeWindow = const Duration(minutes: 10),
this.marketplaceMergeWindow = const Duration(days: 5),
this.smsMergeWindow = const Duration(days: 5),
this.ambiguityMargin = const Duration(minutes: 1),
```

`PendingKind` 新增 `mergeCandidate`；`PendingItem` 新增 `final List<String> candidateTxnIds;`（默认 `const []`）。

- [ ] **Step 1: 写失败测试 `U-07 多笔等额不塌缩`**

```dart
test('U-07 多笔等额不塌缩', () {
  final merged = mergeTxns([
    txn(id: 'csv1', amount: 1200, at: t0, source: TxnSource.csv),
    txn(id: 'n1', amount: 1200, at: t0, source: TxnSource.notify),
    txn(id: 'n2', amount: 1200, at: t0, source: TxnSource.notify),
  ]);
  expect(merged.txns, hasLength(3));
  expect(
    merged.pending.where((p) => p.kind == PendingKind.mergeCandidate),
    hasLength(1),
  );
  expect(
    merged.pending.single.candidateTxnIds,
    containsAll(<String>['csv1', 'n1', 'n2']),
  );
});
```

- [ ] **Step 2: 跑测试确认失败**

Run: `flutter test test/domain/dedupe_test.dart --plain-name 'U-07 多笔等额不塌缩'`
Expected: FAIL，当前实现会把两条通知都吸收进 `csv1`，只剩 1 条。

- [ ] **Step 3: 写其余失败测试**

`U-08 一对一合并最近的一条`：`csv1` 在 `t0`，`n1` 在 `t0+1m`，`n2` 在 `t0+5m`；断言 `merged.txns` 长度为 2，且有一条 `sources == {csv, notify}`。

`U-09 平台订单 5 天窗口`：`csv1` 在 `t0`，`m1` 在 `t0+2d`，`source: TxnSource.marketplace`；断言合并为 1 条。

`U-10 强键跨窗口合并`：两条不同来源、`externalId` 都是 `'order-1'`，时间差 1 天；断言合并为 1 条。

`U-11 拒绝链路不合并`：`mergeTxns([...], rejectedLinks: {'n1'})`，断言不合并。

- [ ] **Step 4: 实现一对一**

按优先级降序、时间升序排序；用 `used` 集合保证每条流水最多参与一次。对每个 primary，按来源收集候选（同账户、同方向、同金额、未被拒绝、优先级更低），每个来源最多选一条：

- 同 `externalId` 且非空：强键，直接合并，不受窗口限制。
- 否则用该来源的窗口：`notifyMergeWindow` / `marketplaceMergeWindow` / `smsMergeWindow` / 默认 `mergeWindow`。
- 候选唯一：合并。
- 候选多个：按时间距离排序；若 `secondGap - bestGap > ambiguityMargin` 合并最近一条；否则不合并，生成 `PendingItem(kind: mergeCandidate, txnId: primary.id, message: '疑似同一笔：N 条等额流水', candidateTxnIds: [primary.id, ...候选 ids])`。

合并用 `mergeTxnGroup([primary, candidate])`；survivor 取优先级最高、时间最早、id 最小的一条。

- [ ] **Step 5: 接入 `derive`**

```dart
final mergeResult = mergeTxns(rawTxns, config: config);
final merged = mergeResult.txns;
...
pending: <PendingItem>[
  ...mergeResult.pending,
  ...
]
```

- [ ] **Step 6: 跑测试并提交**

Run: `flutter test test/domain/dedupe_test.dart test/domain/derive_test.dart`
Expected: PASS。

```bash
git add lib/domain/derivation_config.dart lib/domain/rules/dedupe.dart lib/domain/model/ledger_view.dart lib/domain/derive.dart test/domain/dedupe_test.dart
git commit -m "feat: make merge one-to-one and surface equal-amount candidates"
```

---

### Task 4: `TxnLinked` / `TxnLinkRejected` + `LinkTxnsUseCase`

**Files:**
- Modify: `lib/domain/model/op.dart`
- Modify: `lib/domain/derive.dart`
- Create: `lib/application/usecases/link_txns.dart`
- Test: `test/domain/op_test.dart`, `test/domain/derive_test.dart`, `test/application/link_txns_test.dart`

**Interfaces:**
- Consumes: `Op`、`mergeTxnGroup`、`TransferGroup`。
- Produces:

```dart
enum TxnLinkKind { samePayment, duplicate, transfer }

final class TxnLinked extends Op {
  const TxnLinked({
    required super.id, required super.deviceId, required super.recordedAt,
    required this.txnIds, required this.linkKind,
  });
  final List<String> txnIds;
  final TxnLinkKind linkKind;
}

final class TxnLinkRejected extends Op {
  const TxnLinkRejected({
    required super.id, required super.deviceId, required super.recordedAt,
    required this.txnIds, required this.linkKind,
  });
  final List<String> txnIds;
  final TxnLinkKind linkKind;
}

final class LinkTxnsUseCase {
  const LinkTxnsUseCase({required this.session});
  final LedgerSession session;
  Future<void> confirm({required List<String> txnIds, required TxnLinkKind kind});
  Future<void> reject({required List<String> txnIds, required TxnLinkKind kind});
}
```

- [ ] **Step 1: 写 op JSON 往返测试 `O-05`**

在 `allOps()` 里加入 `TxnLinked` 与 `TxnLinkRejected`，断言 `Op.fromJson(op.toJson()).toJson() == op.toJson()`；同步把 `O-01` 里硬编码的 `hasLength(10)` 改成当前 op 数量（Task 10 还会再加两种）。

- [ ] **Step 2: 跑测试确认失败**

Run: `flutter test test/domain/op_test.dart --plain-name 'O-01'`
Expected: FAIL，未知 kind / 类不存在。

- [ ] **Step 3: 实现 op**

在 `OpKind` 增加 `txnLinked`、`txnLinkRejected`；在 `Op.fromJson` 增加两个 case；`fields()` 写 `txnIds` 与 `linkKind.name`；`fromJson` 用 `TxnLinkKind.values.byName`。

- [ ] **Step 4: 写 `derive` 测试 `D-30` / `D-31` / `D-32`**

`D-30 手动合并两笔同额消费`：两条同向 1200 的流水 + `TxnLinked(linkKind: samePayment)`；断言 `view.txns` 只剩 1 条，`expenseCents` 为 1200。

`D-31 手动标记转账`：一出一入 10000、不同账户 + `TxnLinked(linkKind: transfer)`；断言 `view.groups` 有 1 组、confidence 1.0、`expenseCents` 为 0。

`D-32 手动拒绝后不自动合并`：CSV + 通知同额同向，加 `TxnLinkRejected(linkKind: samePayment)`；断言 `view.txns` 为 2 条。

- [ ] **Step 5: 在 `derive` 应用链路**

顺序：

1. 收集 `confirmedLinks`、`rejectedTxnIds`（`TxnLinkRejected` + 现有 `TransferRejected`）。
2. `mergeTxns(rawTxns, config: config, rejectedLinks: rejectedTxnIds)`。
3. 应用 `samePayment` / `duplicate`：按证据顺序，用 `mergeTxnGroup` 合并成员，survivor 替换原位置；如果成员已被前一条链路吸收，跳过该链路。
4. 分类、自动配对。
5. 应用 `transfer`：创建 `TransferGroup(confidence: 1.0)`，成员 flow 设为 `transfer`；移除包含这些成员的其他组。
6. 应用 `FieldLocked`。
7. 校验组（Task 1 的逻辑）。

- [ ] **Step 6: 写 use case 测试并实现**

`confirm` / `reject` 校验：

- `txnIds.length >= 2`，且都在 `session.view.txns` 中。
- `transfer`：恰好 2 条、金额相等、方向相反、账户不同。
- `samePayment` / `duplicate`：方向相同、金额相等。

不满足抛 `ArgumentError`；满足追加对应 op。

- [ ] **Step 7: 跑测试并提交**

Run: `flutter test test/domain/op_test.dart test/domain/derive_test.dart test/application/link_txns_test.dart`
Expected: PASS。

```bash
git add lib/domain/model/op.dart lib/domain/derive.dart lib/application/usecases/link_txns.dart test/domain/op_test.dart test/domain/derive_test.dart test/application/link_txns_test.dart
git commit -m "feat: add manual txn link and reject decisions"
```

---

### Task 5: 流水右侧“修改状态”菜单

**Files:**
- Modify: `lib/ui/widgets/txn_day_section.dart`
- Modify: `lib/ui/widgets/txns_view.dart`
- Modify: `lib/ui/pages/home_page.dart`
- Modify: `test/ui/home_page_test.dart`
- Test: `test/ui/txns_view_test.dart`

**Interfaces:**
- Produces: `TxnsView.onSetFlow` / `TxnDaySection.onSetFlow`：

```dart
final Future<void> Function(String txnId, FlowKind flow)? onSetFlow;
```

- [ ] **Step 1: 写失败 widget 测试**

```dart
testWidgets('流水右侧可以手动改成资金调度', (tester) async {
  FlowKind? picked;
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: TxnsView(
        view: sampleView(),
        now: now,
        onSetFlow: (txnId, flow) async => picked = flow,
      ),
    ),
  ));
  await tester.tap(find.byTooltip('修改状态').first);
  await tester.pumpAndSettle();
  await tester.tap(find.text('资金调度'));
  await tester.pumpAndSettle();
  expect(picked, FlowKind.transfer);
});
```

- [ ] **Step 2: 跑测试确认失败**

Run: `flutter test test/ui/txns_view_test.dart --plain-name '流水右侧可以手动改成资金调度'`
Expected: FAIL，找不到 tooltip 或参数不存在。

- [ ] **Step 3: 实现菜单**

`_TxnTile` 的 `trailing` 改成 `Row(mainAxisSize: MainAxisSize.min, children: [金额, PopupMenuButton])`。菜单项固定为：支出、收入、资金调度、理财申购、理财赎回、收益。`flowLocked` 时图标用 `Icons.lock`，否则 `Icons.more_vert`。

- [ ] **Step 4: 接线 `HomePage`**

`HomePage` 增加 `final SetTxnFlowUseCase setFlow;`，传给 `TxnsView`：

```dart
onSetFlow: (txnId, flow) async {
  await widget.setFlow(txnId: txnId, flow: flow);
  _refresh();
},
```

- [ ] **Step 5: 跑测试并提交**

Run: `flutter test test/ui/txns_view_test.dart`
Expected: PASS。

```bash
git add lib/ui/widgets/txn_day_section.dart lib/ui/widgets/txns_view.dart lib/ui/pages/home_page.dart test/ui/txns_view_test.dart
git commit -m "feat: add manual flow menu to txn rows"
```

---

### Task 6: 疑似同一笔的 chip 与候选列表

**Files:**
- Create: `lib/ui/widgets/txn_candidate_sheet.dart`
- Modify: `lib/ui/widgets/txn_day_section.dart`
- Modify: `lib/ui/widgets/txns_view.dart`
- Test: `test/ui/txns_view_test.dart`

**Interfaces:**
- Produces:

```dart
Future<void> showTxnCandidateSheet(
  BuildContext context, {
  required LedgerView view,
  required List<String> txnIds,
  required Future<void> Function(List<String> txnIds, TxnLinkKind kind) onLink,
  required Future<void> Function(List<String> txnIds) onReject,
});
```

- [ ] **Step 1: 写失败 widget 测试**

构造一个 `LedgerView`，`pending` 里有一条：

```dart
PendingItem(
  kind: PendingKind.mergeCandidate,
  txnId: 'txn:r1:0',
  message: '疑似同一笔',
  candidateTxnIds: const ['txn:r1:0', 'txn:r1:1'],
)
```

断言流水行出现“疑似同一笔”；点击后出现“合并为一笔”“不是同一笔”“稍后”；点“合并为一笔”后回调 `kind == TxnLinkKind.samePayment`。

- [ ] **Step 2: 跑测试确认失败**

Run: `flutter test test/ui/txns_view_test.dart --plain-name '疑似同一笔'`
Expected: FAIL。

- [ ] **Step 3: 实现 chip**

`TxnsView` 从 `view.pending` 构建：

```dart
final mergeGroups = <String, List<String>>{};
for (final item in view.pending.where((p) => p.kind == PendingKind.mergeCandidate)) {
  for (final id in item.candidateTxnIds) {
    mergeGroups.putIfAbsent(id, () => item.candidateTxnIds);
  }
}
```

传给 `TxnDaySection`。`_TxnTile` 的 subtitle 改成 `Column`，在详情文本下方加 `ActionChip(label: Text('疑似同一笔'), onPressed: ...)`。

- [ ] **Step 4: 实现候选 sheet**

`showModalBottomSheet` 列出候选流水的对方、金额、时间、账户、来源。规则：

- 全部同向：显示“合并为一笔” → `TxnLinkKind.samePayment`；“不是同一笔” → `onReject`。
- 存在反向：显示“标为资金调度” → `TxnLinkKind.transfer`；“不是同一笔” → `onReject`。
- 永远显示“稍后” → 关闭。

- [ ] **Step 5: 接线 `HomePage`**

增加 `final LinkTxnsUseCase linkTxns;`，把 `onLink` / `onReject` 传到 `TxnsView`，完成后 `_refresh()`。

- [ ] **Step 6: 跑测试并提交**

Run: `flutter test test/ui/txns_view_test.dart`
Expected: PASS。

```bash
git add lib/ui/widgets/txn_candidate_sheet.dart lib/ui/widgets/txn_day_section.dart lib/ui/widgets/txns_view.dart lib/ui/pages/home_page.dart test/ui/txns_view_test.dart
git commit -m "feat: show equal-amount merge candidates for manual choice"
```

---

### Task 7: 组合根接线与回归

**Files:**
- Modify: `lib/app/bootstrap.dart`
- Modify: `lib/app/app.dart`
- Modify: `test/app/app_navigation_test.dart`
- Modify: `test/ui/home_page_test.dart`
- Test: `test/app/app_navigation_test.dart`

**Interfaces:**
- `BootData` 增加：

```dart
final SetTxnFlowUseCase setTxnFlow;
final LinkTxnsUseCase linkTxns;
```

- [ ] **Step 1: 更新 `BootData` 与测试构造**

在 `bootstrap()` 里：

```dart
setTxnFlow: SetTxnFlowUseCase(session: session),
linkTxns: LinkTxnsUseCase(session: session),
```

同步更新 `test/app/app_navigation_test.dart` 里的 `BootData(...)`，以及 `test/ui/home_page_test.dart` 里的 `HomePage(...)` 构造。

- [ ] **Step 2: 传给 `HomePage`**

`app.dart` 的 `HomePage(...)` 增加 `setFlow: data.setTxnFlow`、`linkTxns: data.linkTxns`。

- [ ] **Step 3: 跑全量测试与静态检查**

Run: `flutter test`
Expected: 全部 PASS。

Run: `flutter analyze`
Expected: `No issues found!`

- [ ] **Step 4: 提交**

```bash
git add lib/app/bootstrap.dart lib/app/app.dart test/app/app_navigation_test.dart
git commit -m "feat: wire manual reconciliation use cases into app"
```

---

## Phase 2：三层路径模型

### Task 8: 给 `TxnDraft` / `Txn` 增加层标记与 `matchTime`

**Files:**
- Modify: `lib/domain/model/draft.dart`
- Modify: `lib/domain/model/ledger_view.dart`
- Modify: `lib/domain/derive.dart`
- Modify: `lib/domain/parser/meituan_csv.dart`
- Modify: `lib/domain/parser/jd_csv.dart`
- Modify: `lib/domain/parser/alipay_csv.dart`
- Modify: `lib/domain/parser/wechat_csv.dart`
- Modify: `lib/domain/parser/pouch_csv.dart`
- Modify: `lib/domain/parser/sms.dart`
- Modify: `lib/domain/parser/notify.dart`
- Test: `test/domain/meituan_csv_test.dart`, `test/domain/alipay_csv_test.dart`, `test/domain/op_test.dart`

**Interfaces:**
- Produces:

```dart
enum PaymentLayer { order, payment, leg }

TxnDraft({
  ...,
  this.layer = PaymentLayer.leg,
  this.matchTime,
  this.parentExternalId,
  this.channel,
});

Txn({
  ...,
  this.layer = PaymentLayer.leg,
  this.matchTime,
  this.parentExternalId,
  this.channel,
});

DateTime get effectiveMatchTime => matchTime ?? occurredAt;
```

- [ ] **Step 1: 写失败测试**

`meituan_csv_test.dart` 断言解析出的 draft：

```dart
expect(draft.layer, PaymentLayer.order);
expect(draft.matchTime, DateTime.parse('<交易创建时间>')); // 不是交易成功时间
```

`alipay_csv_test.dart`：

```dart
expect(draft.layer, PaymentLayer.payment);
expect(draft.channel, 'alipay');
```

`op_test.dart`：构造旧 JSON（没有 `layer`），`TxnDraft.fromJson` 后 `layer == PaymentLayer.leg`。

- [ ] **Step 2: 跑测试确认失败**

Run: `flutter test test/domain/meituan_csv_test.dart test/domain/alipay_csv_test.dart test/domain/op_test.dart`
Expected: FAIL，字段不存在。

- [ ] **Step 3: 实现字段与 JSON 兼容**

`toJson` 写新字段；`fromJson` 用默认值兼容旧数据：

```dart
layer: PaymentLayer.values.byName(json['layer'] as String? ?? 'leg'),
matchTime: json['matchTime'] == null ? null : DateTime.parse(json['matchTime']! as String),
parentExternalId: json['parentExternalId'] as String?,
channel: json['channel'] as String?,
```

`derive` 从 draft 复制到 `Txn`；同时给 `Txn.copyWith`、`dedupe.dart` 的 `_merge`、`withCorrections`、小荷包补腿与 `AdjustmentAdded` 的手工 `Txn(...)` 补上新字段，避免复制路径丢层信息。

- [ ] **Step 4: 给解析器标注层**

- 美团：`layer: PaymentLayer.order`，`matchTime` 取 `交易创建时间`（缺失回退 `occurredAt`）。
- 京东：`layer: PaymentLayer.order`。
- 支付宝 / 微信：`layer: PaymentLayer.payment`，`channel: 'alipay'` / `'wechat'`。
- 小荷包 / 银行短信：`layer: PaymentLayer.leg`。
- 通知：`layer: PaymentLayer.payment`，`channel` 按 `CaptureKind`。

- [ ] **Step 5: 跑测试并提交**

Run: `flutter test test/domain/meituan_csv_test.dart test/domain/alipay_csv_test.dart test/domain/op_test.dart`
Expected: PASS。

```bash
git add lib/domain/model/draft.dart lib/domain/model/ledger_view.dart lib/domain/derive.dart lib/domain/parser test/domain
git commit -m "feat: tag txn drafts with payment layer and match time"
```

---

### Task 9: `PaymentPath` 与 `matchPaths`

**Files:**
- Create: `lib/domain/model/payment_path.dart`
- Create: `lib/domain/rules/path_matching.dart`
- Modify: `lib/domain/model/ledger_view.dart`
- Modify: `lib/domain/derive.dart`
- Test: `test/domain/path_matching_test.dart`

**Interfaces:**
- Produces:

```dart
enum PathState { complete, missingOrder, missingPayment, missingLeg, ambiguous }

final class PaymentPath {
  const PaymentPath({
    required this.id,
    this.orderTxnId,
    this.paymentTxnId,
    this.legTxnId,
    required this.state,
    required this.confidence,
  });
  final String id;
  final String? orderTxnId;
  final String? paymentTxnId;
  final String? legTxnId;
  final PathState state;
  final double confidence;
}

final class PathMatchResult {
  const PathMatchResult({required this.paths, required this.pending});
  final List<PaymentPath> paths;
  final List<PendingItem> pending;
}

PathMatchResult matchPaths(List<Txn> txns, DerivationConfig config);
```

`LedgerView` 增加 `final List<PaymentPath> paths;`（默认 `const []`）。`PendingKind` 增加 `pathCandidate`；`PendingItem` 增加 `final List<List<String>> candidatePaths;`（默认 `const []`，每个元素是一条候选路径的 txn id 列表）。

- [ ] **Step 1: 写失败测试**

`PM-01 完整路径`：order、payment、leg 同金额、时间接近；断言一条 `PathState.complete`，三个 id 都对上。

`PM-02 缺一条腿`：order + payment，无 leg；断言 `PathState.missingLeg`。

`PM-03 两笔等额 + 一条支付`：两个 order 同额，一个 payment；断言 `pending` 有 `pathCandidate`，候选包含两个 order，不自动选。

`PM-04 强键`：order 与 payment 的 `parentExternalId` 相同，时间差超过窗口仍匹配。

`PM-05 一条支付不能配两条腿`：一个 payment、两条同额 leg；断言只生成一条路径，另一条 leg 进入 pending 或单独路径。

- [ ] **Step 2: 跑测试确认失败**

Run: `flutter test test/domain/path_matching_test.dart`
Expected: FAIL，文件不存在。

- [ ] **Step 3: 实现层间匹配**

`matchPaths`：

1. 按 `layer` 分组。
2. `_matchLayer(upper, lower)`：同金额、`effectiveMatchTime` 在窗口内、`parentExternalId` 强键优先；每条 upper 最多一个 lower，每条 lower 最多一个 upper。
3. 多候选且分不出高低：生成 `PendingItem(kind: pathCandidate, candidatePaths: [[upperId, lowerId], ...])`，不建路径。
4. 用 order→payment、payment→leg 的匹配结果拼路径；没有上家的 payment/leg 生成 `missingOrder`/`missingPayment` 路径；没有下家的 order/payment 生成 `missingPayment`/`missingLeg` 路径。
5. `confidence` 取各边分数的乘积或最小值（实现里固定为匹配边数 / 总层数）。

- [ ] **Step 4: 接入 `derive`**

`derive` 在 `txns` 排序后调用 `matchPaths(txns, config)`，把 `paths` 和 `pending` 放进 `LedgerView`。

- [ ] **Step 5: 跑测试并提交**

Run: `flutter test test/domain/path_matching_test.dart test/domain/derive_test.dart`
Expected: PASS。

```bash
git add lib/domain/model/payment_path.dart lib/domain/rules/path_matching.dart lib/domain/model/ledger_view.dart lib/domain/derive.dart test/domain/path_matching_test.dart
git commit -m "feat: derive payment paths across order payment and leg layers"
```

---

### Task 10: 路径候选确认（op + UI）

**Files:**
- Modify: `lib/domain/model/op.dart`
- Modify: `lib/domain/rules/path_matching.dart`
- Modify: `lib/domain/derive.dart`
- Create: `lib/application/usecases/link_paths.dart`
- Create: `lib/ui/widgets/payment_path_sheet.dart`
- Modify: `lib/ui/widgets/txns_view.dart`
- Modify: `lib/ui/widgets/txn_day_section.dart`
- Modify: `lib/app/bootstrap.dart`
- Modify: `lib/app/app.dart`
- Modify: `test/app/app_navigation_test.dart`
- Modify: `test/ui/home_page_test.dart`
- Test: `test/domain/op_test.dart`, `test/domain/path_matching_test.dart`, `test/application/link_paths_test.dart`, `test/ui/txns_view_test.dart`

**Interfaces:**
- Produces:

```dart
final class PathLinked extends Op {
  const PathLinked({
    required super.id, required super.deviceId, required super.recordedAt,
    this.orderTxnId, this.paymentTxnId, this.legTxnId,
  });
  final String? orderTxnId;
  final String? paymentTxnId;
  final String? legTxnId;
}

final class PathRejected extends Op {
  const PathRejected({
    required super.id, required super.deviceId, required super.recordedAt,
    required this.txnIds,
  });
  final List<String> txnIds;
}

final class LinkPathsUseCase {
  const LinkPathsUseCase({required this.session});
  final LedgerSession session;
  Future<void> confirm({required List<String> txnIds});
  Future<void> reject({required List<String> txnIds});
}

Future<void> showPaymentPathSheet(
  BuildContext context, {
  required LedgerView view,
  required List<List<String>> candidatePaths,
  required Future<void> Function(List<String> txnIds) onConfirm,
  required Future<void> Function(List<String> txnIds) onReject,
});
```

- [ ] **Step 1: 写 op 与 use case 失败测试**

`O-06`：`PathLinked` / `PathRejected` JSON 往返；同步把 `O-01` 的硬编码 op 数量改成当前值。

`LP-01`：`LinkPathsUseCase.confirm(txnIds: ['o1', 'p1', 'l1'])` 写入一条 `PathLinked`；`session.evidence.decisions` 包含它，且三个层 id 分别落在 `orderTxnId` / `paymentTxnId` / `legTxnId`。

`LP-02`：不存在的 txn id、或 `txnIds` 为空时抛 `ArgumentError`。

- [ ] **Step 2: 跑测试确认失败**

Run: `flutter test test/domain/op_test.dart --plain-name 'O-01'` 与 `flutter test test/application/link_paths_test.dart`
Expected: FAIL。

- [ ] **Step 3: 实现 op 与 use case**

`OpKind` 增加 `pathLinked`、`pathRejected`；`Op.fromJson` 增加两个 case；`fields()` 写 `orderTxnId` / `paymentTxnId` / `legTxnId` 或 `txnIds`。
`LinkPathsUseCase` 校验 `txnIds` 非空、每条存在、按 `Txn.layer` 归类（同一层最多一条）；`confirm` 追加 `PathLinked`，`reject` 追加 `PathRejected`。

- [ ] **Step 4: 在 `matchPaths` / `derive` 应用路径决定**

`matchPaths` 增加参数 `Set<String> rejectedTxnIds = const {}` 与 `List<PathLinked> confirmedPaths = const []`：

- 自动匹配时跳过 `rejectedTxnIds` 里的组合。
- 确认路径优先：移除任何与确认路径共享 txn 的自动路径，再加入确认路径（`confidence: 1.0`，state 按缺层计算）。
- `derive` 从 `evidence.decisions` 收集 `PathLinked` / `PathRejected` 并传入。

- [ ] **Step 5: 写路径候选 widget 测试**

构造有 `PendingItem(kind: pathCandidate, candidatePaths: [[order1, payment1], [order2, payment1]])` 的 `LedgerView`；断言流水行出现“路径待确认”；点开后看到两条候选路径；选中第一条，点“确认这条路径”，断言回调收到 `[order1, payment1]`。再断言“不是同一笔”触发 `onReject`。

- [ ] **Step 6: 实现 sheet**

`showPaymentPathSheet` 用 `showModalBottomSheet`，每条候选路径按 `layer` 顺序显示金额、时间、对方、层标记；用户单选一条后点“确认这条路径”；“不是同一笔”把所有候选 txn id 交给 `onReject`；“稍后”关闭。

- [ ] **Step 7: 接线与测试**

`BootData` 增加 `final LinkPathsUseCase linkPaths;`，`bootstrap()` 实例化，`app.dart` 传给 `HomePage`；`HomePage` 把 `onConfirm` / `onReject` 传给 `TxnsView`。同步更新 `test/app/app_navigation_test.dart` 与 `test/ui/home_page_test.dart`。

Run: `flutter test test/domain/op_test.dart test/domain/path_matching_test.dart test/application/link_paths_test.dart test/ui/txns_view_test.dart`
Expected: PASS。

```bash
git add lib/domain/model/op.dart lib/domain/rules/path_matching.dart lib/domain/derive.dart lib/application/usecases/link_paths.dart lib/ui/widgets/payment_path_sheet.dart lib/ui/widgets/txns_view.dart lib/ui/widgets/txn_day_section.dart test
git commit -m "feat: let users confirm or reject ambiguous payment paths"
```

---

## 后续（不在本计划内）

- **路径口径的收支统计切换**：`PaymentPath.recognizedTxnId`（payment > leg > 用户确认的 order），`expenseCents` / `incomeCents` 按识别节点各算一次；歧义路径暂不计入，等用户确认。
- **路径视图**：把一条路径的订单、支付单、资金腿放在同一张明细里展示，而不是只散落在流水列表。
- **拆付 / 合付 / 批量结算**：显式 split/merge 组，金额守恒；第一期只标待确认。
- **退款反向路径**：把退款挂回原路径，冲减支出而不是计收入。

## Self-Review

- Spec coverage: 手动改状态（Task 1-2、5）、手动合并/拒绝（Task 3-4、6）、一对一去重（Task 3）、层标记与路径（Task 8-9）、路径确认 op 与候选 UI（Task 10）。统计口径切换明确列为后续，符合设计文档 §6。
- Step scan: 每个任务都有失败测试、实现、通过测试和提交；未写完整实现代码。
- Type consistency: `TxnLinkKind` 在 Task 4 定义，Task 6 使用；`MergeOutcome` 在 Task 3 定义，Task 4 使用；`PaymentLayer` 在 Task 8 定义，Task 9 使用。
- Review Focus: 每个风险点都对应测试（U-07、D-20、D-22、D-30、D-32、PM-03、op 旧 JSON）。
- Proportion: 计划比设计文档长，但主要是测试断言和接口签名，没有替实现者写完整函数体。
