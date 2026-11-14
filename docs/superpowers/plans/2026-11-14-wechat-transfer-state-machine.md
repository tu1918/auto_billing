# 微信转账独立状态机 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 把微信转账从 JSON 页面适配里拆出来，用独立状态机处理「我方转出待确认 / 对方确认 / 退还 / 过期」和未确认出账账户；终态事件进入收款/退款两个桶，与待确认桶匹配；退还时生成反向流水并链接原支出。

**Architecture:** 页面先经过新的纯 Dart 解析器 `parseWechatTransferPage`，微信转账通知经过 `parseWechatTransferNotify`，输出状态观察；采集层把它同时写成 `Parsed`（skipped 时为空）和 `WechatTransferEvent` 证据 op。派生层 `resolveWechatTransfers` 用来源 raw 建转账、按转账时间匹配终态事件，输出 `WechatTransferState`（已解析转账 + 未匹配的收款/退款桶）；再由 `derive` 生成 `Txn`（待确认支出、退款反向流入）与 `LedgerView.wechatTransferInbox`。JSON 只继续负责「对方转入已确认」这一类普通页面。

**Tech Stack:** Flutter / Dart 3、现有证据-派生架构（`Op` / `Evidence` / `derive`）、`flutter_test`。

**Spec:** `docs/superpowers/specs/2026-11-14-wechat-transfer-state-machine-design.md`

## Global Constraints

- `opFormatVersion` 保持 `1`；只新增 `OpKind` 与字段，不改旧 op 语义。
- 证据层只追加：解析结果与用户决定都不回写已有 op。
- 不新增第三方依赖；OCR 误字归一化只在 Dart 侧做一次。
- 状态机只作用于微信转账页（`com.tencent.mm` + Activity 含 `.remittance.`）和微信转账终态通知；其他页面/通知走原路径。
- 待确认转账的身份是「转账时间（精确到秒）+ 金额 + 账户 + 对方」；匹配以转账时间为主，不看对方。
- 过期通知按「转账时间 + 24 小时」与通知时刻比对，窗口 30 秒。
- 对方已收款/已退还通知不带对方、金额、单号、转账时间：等待桶唯一才自动；多笔一律靠用户打开详情页，用页面上的转账时间匹配。
- 三个桶是派生视图，不新增 op，也不新增转账相关的 `PendingKind`；通用待处理卡只保留「疑似同一笔」「路径待确认」。
- 支出账户不得默认「零钱」：页面没有明确付款方式/银行卡行时，不生成流水。
- 没有过期事件就不自动把转账标成已退还。
- 退款反向流入与原支出同账户、都 `TxnStatus.refunded`，净额为零；折叠不复用 `TransferGroup`。
- 同一终态同时来自页面和通知时只应用一次，后到的事件视为重复证据消费。
- 历史 raw 不自动重放；旧 `wechat_transfer_out.json` 保留，只服务未重放的历史。
- 测试命令统一用 `flutter test <path>`；提交信息沿用 `feat:` / `fix:` 前缀。

---

## Review Focus

- **对方转入的退还/过期页被记成收入**：页面有金额、有「已退还」，通用解析器最容易在这里生成 inflow；期望是 0 条流水。
- **支出账户被默认成零钱**：出账页只有一行裸「零钱」、没有「付款方式」标签时，期望不静默当成零钱扣款，而是标记推断或进入待确认桶补账户。
- **同秒多笔被自动错配**：同一秒有两笔待确认、金额也相同，一条页面确认事件；期望不自动选，留桶手动选择。
- **无身份通知被瞎猜**：通知只有「已收款」「已过期」，没有对方、金额、转账时间；收款/退还通知在等待桶多笔时必须留桶，提示打开详情页；过期通知仍按 30 秒窗口自动匹配。
- **待对方收款被当成待收款跳过**：出账页只有「待对方收款」时，必须生成待确认支出；「待你收款」才是转入、钱没出去。OCR 漏词时先靠 `capture.event` 看 skipped 原文。
- **桶缩小后通知捡漏**：通知到达时等待桶有多笔、匹配不上；后来页面匹配掉一笔，剩余通知不得改为匹配另一笔。
- **退款后余额仍少一笔**：原支出标 `refunded` 后 `signedDelta` 仍把它算进去，若不生成反向流入，零钱余额会永久少 100 元。
- **页面与通知重复终态**：同一笔转账被页面和通知各确认/退还一次，期望只改一次状态、只生成一条退款腿，第二条不进桶。
- **无金额通知被 Kotlin 闸门丢弃**：只写「对方已收款」的微信通知，期望能产出终态观察，而不是连 raw 都进不来。
- **新旧证据重复记账**：同一 raw 既有旧 JSON 转出 draft、又有状态机事件时，期望只按事件生成一笔。

---

### Task 1: `TxnStatus.pending` 与展示口径

**Files:**
- Modify: `lib/domain/model/draft.dart:4`
- Modify: `lib/domain/model/ledger_view.dart:141-146`
- Modify: `lib/domain/rules/dedupe.dart:436-440`
- Modify: `lib/ui/widgets/txn_day_section.dart:558`
- Modify: `lib/ui/widgets/txn_detail_sheet.dart:757-761`
- Test: `test/domain/pending_status_test.dart`

**Interfaces:**
- Consumes: `Txn`, `LedgerView.balancesCents`, `expenseCents(DateTime month)`。
- Produces: `TxnStatus.pending`，语义为「钱已扣、等对方确认，仍计入支出与余额」。

- [ ] **Step 1: 写失败测试**

```dart
final t0 = DateTime(2026, 11, 14, 10);

TxnDraft pendingDraft({TxnStatus status = TxnStatus.pending}) => TxnDraft(
  accountHint: '零钱', occurredAt: t0, amountCents: 100,
  direction: Direction.outflow, counterparty: '方晶', description: '微信转账',
  externalId: null, status: status, flowHint: FlowHint.none, rowIndex: 0,
);

LedgerView viewOf(List<TxnDraft> drafts, [List<Op> extra = const []]) => derive(fold([
  AccountClaimed(id: 'c', deviceId: 'dev', recordedAt: t0, accountId: 'acct:零钱',
    name: '零钱', type: AccountType.wechatWallet, openingBalanceCents: 1000),
  Parsed(id: 'p', deviceId: 'dev', recordedAt: t0, rawId: 'raw:a', parserVersion: 1,
    drafts: drafts, issues: const []),
  ...extra,
]));

test('T-01 待确认转账计入支出与余额', () {
  final view = viewOf([pendingDraft()]);
  expect(view.expenseCents(DateTime(2026, 11)), 100);
  expect(view.balancesCents['acct:零钱'], 900);
});

test('T-02 合并时待确认状态优先于正常，退款仍最优先', () {
  expect(mergeStatusOf([TxnStatus.ok, TxnStatus.pending]), TxnStatus.pending);
  expect(mergeStatusOf([TxnStatus.pending, TxnStatus.refunded]), TxnStatus.refunded);
});
```

- [ ] **Step 2: 跑测试确认失败**

Run: `flutter test test/domain/pending_status_test.dart`
Expected: 编译失败（`TxnStatus.pending` 与 `mergeStatusForTest` 不存在）。

- [ ] **Step 3: 实现**

- `draft.dart` 的枚举改为 `enum TxnStatus { ok, pending, refunded, closed }`。
- `ledger_view.dart` 的 `isEffective` 注释补一句「`pending` 已扣款，仍算有效」；判定不用改（`!isRefunded && !isClosed`）。
- `dedupe.dart` 把内联状态合并换成 `TxnStatus mergeStatusOf(Iterable<TxnStatus> statuses)`，优先级 `refunded > closed > pending > ok`，并在合并处调用它。
- `txn_day_section.dart` 右下角明细追加 `if (txn.status == TxnStatus.pending) '待对方确认'`。
- `txn_detail_sheet.dart` 的 `_statusLabel` 增加 `TxnStatus.pending => '待对方确认'`。

- [ ] **Step 4: 跑测试确认通过**

Run: `flutter test test/domain/pending_status_test.dart`
Expected: 2 个用例 PASS。

- [ ] **Step 5: 跑受影响回归**

Run: `flutter test test/domain/dedupe_test.dart test/domain/derive_test.dart`
Expected: 全 PASS（新增枚举值让 switch 非穷尽的地方编译失败，逐个补）。

- [ ] **Step 6: 提交**

```bash
git add lib/domain/model/draft.dart lib/domain/model/ledger_view.dart \
  lib/domain/rules/dedupe.dart lib/ui/widgets/txn_day_section.dart \
  lib/ui/widgets/txn_detail_sheet.dart test/domain/pending_status_test.dart
git commit -m "feat: 流水状态新增待对方确认"
```

---

### Task 2: 微信转账页面解析器

**Files:**
- Create: `lib/domain/parser/wechat_transfer.dart`
- Test: `test/domain/wechat_transfer_page_test.dart`

**Interfaces:**
- Consumes: `PaymentPageText`（`packageName` / `activity` / `lines` / `hiddenLines`）、`Money.tryParse`。
- Produces:

```dart
enum WechatTransferDirection { outgoing, incoming }

enum WechatTransferEventKind { intent, initiated, confirmed, refunded, expired }

final class WechatTransferObservation {
  const WechatTransferObservation({
    required this.kind,
    required this.direction,
    required this.occurredAt,
    required this.counterparty,
    this.amountCents,
    this.accountHint,
    this.accountInferred = false,
  });
  final WechatTransferEventKind kind;
  final WechatTransferDirection direction;
  final DateTime occurredAt;
  final String counterparty;
  final int? amountCents;
  final String? accountHint;
  final bool accountInferred;
}

sealed class WechatTransferPageResult { const WechatTransferPageResult(); }
final class NotWechatTransfer extends WechatTransferPageResult { const NotWechatTransfer(); }
final class WechatTransferSkip extends WechatTransferPageResult { const WechatTransferSkip(); }
final class WechatTransferObserve extends WechatTransferPageResult {
  const WechatTransferObserve(this.observation);
  final WechatTransferObservation observation;
}
final class WechatTransferDelegateIncoming extends WechatTransferPageResult {
  const WechatTransferDelegateIncoming();
}

WechatTransferPageResult parseWechatTransferPage(
  PaymentPageText page, {
  required DateTime recordedAt,
});
```

- [ ] **Step 1: 写失败测试（使用真机 OCR 原文）**

```dart
const _activity = 'com.tencent.mm.plugin.remittance.ui.RemittanceDetailUI';
PaymentPageText page(List<String> lines, {String activity = _activity}) =>
    PaymentPageText(packageName: 'com.tencent.mm', activity: activity, lines: lines);
final t0 = DateTime(2026, 11, 14, 10, 30);

test('W-01 出账页「待对方收款」→ initiated，转账时间与推断账户', () {
  final result = parseWechatTransferPage(page(const [
    '转账给 方晶', '1.00', '待对方收款', '零钱', '转账时间', '2026年11月14日 10:05:21', '账单详情',
  ]), recordedAt: t0);
  final observation = (result as WechatTransferObserve).observation;
  expect(observation.kind, WechatTransferEventKind.initiated);
  expect(observation.direction, WechatTransferDirection.outgoing);
  expect(observation.amountCents, 100);
  expect(observation.counterparty, '方晶');
  expect(observation.occurredAt, DateTime(2026, 11, 14, 10, 5, 21));
  expect(observation.accountHint, '零钱');
  expect(observation.accountInferred, isTrue);
});

test('W-02 收款页（含 OCR 误字）→ 交给 JSON', () {
  final result = parseWechatTransferPage(page(const [
    '你己收款,资全已存入零钱', '1.00', '零钱余額', '转账时间',
    '2026年11月14日 09:47:46', '收款时间', '2026年11月14日 09:47:54', '账单详情',
  ]), recordedAt: t0);
  expect(result, isA<WechatTransferDelegateIncoming>());
});

test('W-03 对方转入的待收款 / 已退还 / 已过期 → skip，不生成流水', () {
  for (final lines in [
    ['1.00', '待你收款', '24小时内未领取将退还'],
    ['1.00', '已退还', '零钱'],
    ['1.00', '已过期', '零钱'],
  ]) {
    expect(parseWechatTransferPage(page(lines), recordedAt: t0),
        isA<WechatTransferSkip>());
  }
});

test('W-03b 我方出账的退还 / 过期 → 状态事件，交给状态机生成反向流水', () {
  final refunded = parseWechatTransferPage(page(const [
    '转账给 方晶', '1.00', '已退还', '零钱',
    '转账时间', '2026年11月14日 10:05:21',
  ]), recordedAt: t0) as WechatTransferObserve;
  expect(refunded.observation.kind, WechatTransferEventKind.refunded);
  expect(refunded.observation.occurredAt, DateTime(2026, 11, 14, 10, 5, 21));
  final expired = parseWechatTransferPage(page(const [
    '转账给 方晶', '1.00', '已过期', '零钱',
    '转账时间', '2026年11月14日 10:05:21',
  ]), recordedAt: t0) as WechatTransferObserve;
  expect(expired.observation.kind, WechatTransferEventKind.expired);
});

test('W-04 转账前确认页 → intent，读显式付款方式', () {
  final result = parseWechatTransferPage(page(const [
    '转账给 方晶', '1.00', '付款方式', '零钱通', '添加备注',
  ]), recordedAt: t0);
  final observation = (result as WechatTransferObserve).observation;
  expect(observation.kind, WechatTransferEventKind.intent);
  expect(observation.accountHint, '零钱通');
  expect(observation.accountInferred, isFalse);
  expect(observation.occurredAt, t0);
});

test('W-05 详情页没有金额也给出状态观察', () {
  final result = parseWechatTransferPage(page(const [
    '转账给 方晶', '已收款', '零钱', '转账时间', '2026年11月14日 10:05:21',
  ]), recordedAt: t0);
  final observation = (result as WechatTransferObserve).observation;
  expect(observation.kind, WechatTransferEventKind.confirmed);
  expect(observation.amountCents, isNull);
});

test('W-06 没有账户行 / 非转账页', () {
  final noAccount = parseWechatTransferPage(page(const [
    '转账给 方晶', '1.00', '转账时间', '2026年11月14日 10:05:21',
  ]), recordedAt: t0);
  expect((noAccount as WechatTransferObserve).observation.accountHint, isNull);
  expect(parseWechatTransferPage(page(const ['支付成功', '¥12.00']),
      recordedAt: t0), isA<NotWechatTransfer>());
});

test('W-07 终态页读不到转账时间 → skip，不拿采集时刻冒充', () {
  expect(parseWechatTransferPage(page(const [
    '转账给 方晶', '1.00', '已退还', '零钱',
  ]), recordedAt: t0), isA<WechatTransferSkip>());
});
```

- [ ] **Step 2: 跑测试确认失败**

Run: `flutter test test/domain/wechat_transfer_page_test.dart`
Expected: FAIL，`parseWechatTransferPage` 未定义。

- [ ] **Step 3: 实现 `lib/domain/parser/wechat_transfer.dart`**

判定顺序固定，避免状态词互相打架：

1. 不是 `com.tencent.mm` 或 Activity 不含 `.remittance.` → `NotWechatTransfer`。
2. 先做 OCR 归一化：`你己收款→你已收款`、`己收款→已收款`、`資→资`、`餘→余`、`资全→资金`。
3. 状态词优先级 `过期 > 退还 > 已收款 > 待对方收款 > 待收款`，并按语境分流：
   - 出账语境（页面有「转账给」）：
     - `已过期` / `已过期退回` → `WechatTransferObserve(expired)`；
     - `已退还` / `已退回` → `WechatTransferObserve(refunded)`；
     - `已收款` / `对方已收款` → `WechatTransferObserve(confirmed)`；
     - `待对方收款` → `WechatTransferObserve(initiated)`（钱已经出去了，只是对方没收）；
     - `待你收款` / `待收款` / `未收款` → `WechatTransferSkip`（这是对方转入、钱还没进来，不记账）。
   - 收款语境（无「转账给」）：
     - `已收款` / `收款时间` / `已存入零钱` → `WechatTransferDelegateIncoming`；
     - `待你收款` / `待收款` / `未收款` / `已退还` / `已退回` / `已过期` → `WechatTransferSkip`（退回的钱没进零钱）。
4. 只有 `转账给` 或 `向XX转账`：
   - 页面有 `转账时间` / `创建时间` / `YYYY年…` 时间行 → `initiated`。
   - 否则 → `intent`（转账前确认页），`occurredAt = recordedAt`。
5. 对方名：`转账给\s*[:：]?\s*([^\s，,。<>＞〉|]+)` 的捕获组；取不到时用 `对方`。
6. 金额：`Money.tryParse` 能解析的唯一金额行；`intent` / `initiated` / `refunded` / `expired` 允许为空（详情页可能只显示状态）。
7. 账户：先找标签值 `付款方式|支付方式|到账账户|退还至` 的下一行；没有标签时找唯一一行匹配 `零钱通|零钱|银行|储蓄卡|信用卡` 且不含 `余额` 的行，标记 `accountInferred = true`。`refunded` 时该账户是退款到账账户。
8. 微信转账页面不显示「转账单号」，不解析单号；`transferId` 全部由来源 raw 生成。
9. `confirmed` / `refunded` / `expired` 必须有 `转账时间` / `创建时间` / `YYYY年…` 时间行；读不到返回 `WechatTransferSkip`，不拿采集时刻冒充转账时间（匹配键是转账时间到秒）。

- [ ] **Step 4: 跑测试确认通过**

Run: `flutter test test/domain/wechat_transfer_page_test.dart`
Expected: 8 个用例 PASS。

- [ ] **Step 5: 提交**

```bash
git add lib/domain/parser/wechat_transfer.dart test/domain/wechat_transfer_page_test.dart
git commit -m "feat: 新增微信转账页面状态解析"
```

---

### Task 3: 转账证据 op 与 fold

**Files:**
- Modify: `lib/domain/model/op.dart:7-27`（`OpKind`）、`:54-81`（`fromJson`）
- Modify: `test/domain/op_test.dart`
- Test: `test/domain/wechat_transfer_op_test.dart`

**Interfaces:**
- Consumes: `Op`、`Evidence.apply`。
- Produces（全部在 `lib/domain/model/op.dart`）：

```dart
OpKind.wechatTransferEvent / wechatTransferMatched /
OpKind.wechatTransferAccountAssigned / wechatTransferIgnored

final class WechatTransferEvent extends Op {
  final WechatTransferEventKind kind;
  final WechatTransferDirection direction;
  final int? amountCents;
  final String counterparty;
  final DateTime occurredAt;
  final String? accountHint;
  final bool accountInferred;
  final String sourceRawId;
  final int parserVersion;
}

/// 用户把一条没有身份的状态事件指到某笔待确认转账。
final class WechatTransferMatched extends Op {
  final String sourceRawId;
  final String transferId;
}

/// 用户给某笔转账指定出账账户（含未确认账户的补选）。
final class WechatTransferAccountAssigned extends Op {
  final String transferId;
  final String accountHint;
}

/// 用户放弃一条无法匹配的状态事件。
final class WechatTransferIgnored extends Op {
  final String sourceRawId;
}
```

`WechatTransferEvent` 的可空字段为 `amountCents` / `accountHint`；`accountInferred` 默认 `false`，`fields()` 里省略空值、`fromJson` 用 `as String?` / `as int?` 读回。

- [ ] **Step 1: 写失败测试**

```dart
test('O-01 事件 op 可往返 JSON', () {
  final op = WechatTransferEvent(id: 'op1', deviceId: 'dev', recordedAt: t0,
    kind: WechatTransferEventKind.initiated, direction: WechatTransferDirection.outgoing,
    amountCents: 100, counterparty: '方晶', occurredAt: DateTime(2026, 11, 14, 10, 5),
    accountHint: '零钱', accountInferred: true,
    sourceRawId: 'raw:r1', parserVersion: 1);
  final back = Op.fromJson(op.toJson()) as WechatTransferEvent;
  expect(back.kind, WechatTransferEventKind.initiated);
  expect(back.amountCents, 100);
  expect(back.accountInferred, isTrue);
  expect(back.sourceRawId, 'raw:r1');
});

test('O-02 事件进 decisions，不覆盖 Parsed', () {
  final evidence = fold([
    RawCaptured(id: 'r', deviceId: 'dev', recordedAt: t0, source: CaptureKind.wechatPage,
      payload: '', occurredAt: t0, meta: const {}),
    Parsed(id: 'p', deviceId: 'dev', recordedAt: t0, rawId: 'r', parserVersion: 1,
      drafts: const [], issues: const []),
    WechatTransferEvent(id: 'e', deviceId: 'dev', recordedAt: t0,
      kind: WechatTransferEventKind.initiated, direction: WechatTransferDirection.outgoing,
      amountCents: 100, counterparty: '方晶', occurredAt: t0,
      sourceRawId: 'r', parserVersion: 1),
  ]);
  expect(evidence.decisions.single, isA<WechatTransferEvent>());
  expect(evidence.parsedByRaw['r']!.drafts, isEmpty);
});

test('O-03 三种用户决定都能往返', () {
  for (final op in <Op>[
    WechatTransferMatched(id: 'm', deviceId: 'dev', recordedAt: t0,
      sourceRawId: 'r2', transferId: '100005'),
    WechatTransferAccountAssigned(id: 'a', deviceId: 'dev', recordedAt: t0,
      transferId: '100005', accountHint: '工商银行储蓄卡(5590)'),
    WechatTransferIgnored(id: 'i', deviceId: 'dev', recordedAt: t0, sourceRawId: 'r2'),
  ]) {
    expect(Op.fromJson(op.toJson()).kind, op.kind);
  }
});
```

- [ ] **Step 2: 跑测试确认失败**

Run: `flutter test test/domain/wechat_transfer_op_test.dart`
Expected: FAIL，类不存在。

- [ ] **Step 3: 实现**

按现有 op 写法补四个 `final class`：`kind` getter、`fields()`、`fromJson`（`_time` / 可空字段用 `as String?` / `as int?`）。`OpKind` 追加四个值，`Op.fromJson` 的 `switch` 补四条。`Evidence.apply` 不用改（`default` 已把新 op 放进 `decisions`）。

- [ ] **Step 4: 跑测试确认通过**

Run: `flutter test test/domain/wechat_transfer_op_test.dart test/domain/op_test.dart`
Expected: 全 PASS。

- [ ] **Step 5: 提交**

```bash
git add lib/domain/model/op.dart test/domain/wechat_transfer_op_test.dart test/domain/op_test.dart
git commit -m "feat: 新增微信转账状态证据 op"
```

---

### Task 4: 转账状态解析（派生纯函数）

**Files:**
- Create: `lib/domain/model/wechat_transfer.dart`（`RefundLink` / `WechatTransferView` / `WechatTransferNotice` / `WechatTransferIntent` / `WechatTransferState`，不 import `ledger_view.dart`，避免模型互相依赖）
- Create: `lib/domain/rules/wechat_transfer_state.dart`
- Test: `test/domain/wechat_transfer_state_test.dart`

**Interfaces:**
- Consumes: `Iterable<Op>`（事件 + 用户决定）、`WechatTransferObservation` 的字段。
- Produces:

```dart
final class RefundLink {
  const RefundLink({required this.originalTxnId, required this.refundTxnId});
  final String originalTxnId;
  final String refundTxnId;
}

final class WechatTransferView {
  const WechatTransferView({
    required this.transferId,
    required this.state,          // WechatTransferEventKind.initiated / confirmed / refunded / expired
    required this.amountCents,    // 可空：OCR 可能只读到状态
    required this.occurredAt,
    required this.counterparty,
    required this.sourceRawId,
    this.accountHint,
    this.accountInferred = false,
    this.originalTxnId,
    this.refundTxnId,
  });
  final int? amountCents;
  bool get accountMissing => (accountHint ?? '').isEmpty;
  bool get amountMissing => amountCents == null;
}

/// 一条还没匹配上的终态事件：收款桶与退款桶共用，靠 kind 区分。
final class WechatTransferNotice {
  const WechatTransferNotice({
    required this.kind,           // confirmed / refunded / expired
    required this.sourceRawId,
    required this.recordedAt,
    this.amountCents,
    this.counterparty = '',
    this.candidateTransferIds = const [],
  });
  final WechatTransferEventKind kind;
  final String sourceRawId;
  final DateTime recordedAt;
  final int? amountCents;
  final String counterparty;
  final List<String> candidateTransferIds;
}

final class WechatTransferIntent {
  const WechatTransferIntent({required this.at, required this.counterparty,
    required this.amountCents, this.accountHint});
  final DateTime at;
  final String counterparty;
  final int amountCents;
  final String? accountHint;
}

final class WechatTransferState {
  const WechatTransferState({required this.transfers, required this.received,
    required this.refunded, required this.refunds, required this.intents});
  final List<WechatTransferView> transfers;
  final List<WechatTransferNotice> received;   // 收款桶
  final List<WechatTransferNotice> refunded;   // 退款桶（含过期）
  final List<RefundLink> refunds;
  final List<WechatTransferIntent> intents;
}

const wechatTransferExpiry = Duration(hours: 24);
const wechatTransferExpiryTolerance = Duration(seconds: 30);
const wechatTransferIntentWindow = Duration(minutes: 10);

/// `WechatTransferState` 与视图类同放在 `lib/domain/model/wechat_transfer.dart`，
/// 供 `LedgerView` 直接引用；`resolveWechatTransfers` 在 rules 里实现。
WechatTransferState resolveWechatTransfers(Iterable<Op> decisions);
```

- [ ] **Step 1: 写失败测试**

```dart
WechatTransferEvent event(String raw, WechatTransferEventKind kind, {
  int? amount = 100, String counterparty = '方晶',
  DateTime? at, String? account = '零钱', int recordedOffsetMinutes = 0,
  int recordedOffsetSeconds = 0,
}) => WechatTransferEvent(
  id: raw, deviceId: 'dev', recordedAt: t0.add(Duration(
    minutes: recordedOffsetMinutes, seconds: recordedOffsetSeconds)),
  kind: kind, direction: WechatTransferDirection.outgoing, amountCents: amount,
  counterparty: counterparty, occurredAt: at ?? t0, accountHint: account,
  sourceRawId: raw, parserVersion: 1);

test('S-01 唯一待确认转账被唯一确认事件匹配', () {
  final state = resolveWechatTransfers([
    event('raw:init', WechatTransferEventKind.initiated, at: t0),
    event('raw:confirm', WechatTransferEventKind.confirmed, amount: null, account: null,
      recordedOffsetMinutes: 30),
  ]);
  expect(state.transfers.single.state, WechatTransferEventKind.confirmed);
  expect(state.received, isEmpty);
  expect(state.refunded, isEmpty);
});

test('S-02 同一秒多笔待确认时不自动匹配，事件留在收款桶并带候选', () {
  final state = resolveWechatTransfers([
    event('raw:a', WechatTransferEventKind.initiated, at: t0),
    event('raw:b', WechatTransferEventKind.initiated, at: t0),
    event('raw:c', WechatTransferEventKind.confirmed, amount: null, account: null,
      counterparty: '方晶', recordedOffsetMinutes: 20),
  ]);
  expect(state.transfers.every((t) => t.state == WechatTransferEventKind.initiated), isTrue);
  expect(state.received.single.kind, WechatTransferEventKind.confirmed);
  expect(state.received.single.candidateTransferIds, hasLength(2));
  expect(state.refunded, isEmpty);
});

test('S-03 过期事件按 24 小时 + 30 秒窗口匹配，偏差太大不匹配', () {
  final near = resolveWechatTransfers([
    event('raw:init', WechatTransferEventKind.initiated, at: t0),
    event('raw:exp', WechatTransferEventKind.expired, amount: null, account: null,
      recordedOffsetMinutes: 24 * 60, recordedOffsetSeconds: 20),
  ]);
  expect(near.transfers.single.state, WechatTransferEventKind.expired);
  final far = resolveWechatTransfers([
    event('raw:init', WechatTransferEventKind.initiated, at: t0),
    event('raw:exp', WechatTransferEventKind.expired, amount: null, account: null,
      recordedOffsetMinutes: 12 * 60),
  ]);
  expect(far.transfers.single.state, WechatTransferEventKind.initiated);
});

test('S-04 退还生成退款链接；无过期事件不改状态', () {
  final refunded = resolveWechatTransfers([
    event('raw:init', WechatTransferEventKind.initiated, at: t0),
    event('raw:refund', WechatTransferEventKind.refunded, amount: null, account: null,
      recordedOffsetMinutes: 60),
  ]);
  final link = refunded.refunds.single;
  expect(link.originalTxnId, endsWith(':out'));
  expect(link.refundTxnId, endsWith(':refund'));
  expect(refunded.transfers.single.state, WechatTransferEventKind.refunded);
});

test('S-05 待确认期间可指定账户；未指定账户保留在视图里', () {
  final assigned = resolveWechatTransfers([
    event('raw:init', WechatTransferEventKind.initiated, account: null),
    WechatTransferAccountAssigned(id: 'a', deviceId: 'dev', recordedAt: t0,
        transferId: 'raw:init', accountHint: '零钱通'),
  ]);
  expect(assigned.transfers.single.accountHint, '零钱通');
});

test('S-06 用户匹配与忽略消解桶里的终态事件', () {
  final matched = resolveWechatTransfers([
    event('raw:a', WechatTransferEventKind.initiated, at: t0),
    event('raw:b', WechatTransferEventKind.initiated,
        at: t0.add(const Duration(minutes: 5))),
    event('raw:c', WechatTransferEventKind.confirmed, amount: null, account: null,
        counterparty: '', recordedOffsetMinutes: 20),
    WechatTransferMatched(id: 'm', deviceId: 'dev', recordedAt: t0, sourceRawId: 'raw:c', transferId: 'raw:b'),
  ]);
  expect(matched.received, isEmpty);
  expect(matched.transfers.firstWhere((t) => t.transferId == 'raw:b').state,
      WechatTransferEventKind.confirmed);

  final ignored = resolveWechatTransfers([
    event('raw:init', WechatTransferEventKind.initiated),
    event('raw:x', WechatTransferEventKind.confirmed, amount: 200, account: null,
        counterparty: '', recordedOffsetMinutes: 10),
    WechatTransferIgnored(id: 'i', deviceId: 'dev', recordedAt: t0, sourceRawId: 'raw:x'),
  ]);
  expect(ignored.received, isEmpty);
  expect(ignored.transfers.single.state, WechatTransferEventKind.initiated);
});

test('S-07 零候选终态事件留在对应桶', () {
  final state = resolveWechatTransfers([
    event('raw:refund', WechatTransferEventKind.refunded, amount: 100, account: null),
  ]);
  expect(state.transfers, isEmpty);
  expect(state.refunded.single.sourceRawId, 'raw:refund');
  expect(state.refunded.single.candidateTransferIds, isEmpty);
});

test('S-08 终态先到、发起页后到，桶里的终态自动消费', () {
  final state = resolveWechatTransfers([
    event('raw:refund', WechatTransferEventKind.refunded, amount: 100, account: null),
    event('raw:init', WechatTransferEventKind.initiated, at: t0,
        recordedOffsetMinutes: 30),
  ]);
  expect(state.refunded, isEmpty);
  expect(state.transfers.single.state, WechatTransferEventKind.refunded);
  expect(state.refunds, hasLength(1));
});

test('S-09 发起事件缺金额仍建视图，标记 amountMissing', () {
  final state = resolveWechatTransfers([
    event('raw:init', WechatTransferEventKind.initiated, amount: null),
  ]);
  expect(state.transfers.single.amountCents, isNull);
  expect(state.transfers.single.amountMissing, isTrue);
});

test('S-10 无身份过期通知在多笔待确认里按 30 秒窗口命中唯一一笔', () {
  final state = resolveWechatTransfers([
    event('raw:a', WechatTransferEventKind.initiated, at: t0),
    event('raw:b', WechatTransferEventKind.initiated,
        at: t0.add(const Duration(hours: 1))),
    event('raw:exp', WechatTransferEventKind.expired, amount: null, account: null,
        counterparty: '', recordedOffsetMinutes: 24 * 60, recordedOffsetSeconds: 20),
  ]);
  expect(state.refunded, isEmpty);
  expect(state.transfers.firstWhere((t) => t.transferId == 'raw:a').state,
      WechatTransferEventKind.expired);
  expect(state.transfers.firstWhere((t) => t.transferId == 'raw:b').state,
      WechatTransferEventKind.initiated);
});

test('S-11 无身份收款通知在多笔待确认时留桶', () {
  final state = resolveWechatTransfers([
    event('raw:a', WechatTransferEventKind.initiated, at: t0),
    event('raw:b', WechatTransferEventKind.initiated,
        at: t0.add(const Duration(minutes: 5))),
    event('raw:confirm', WechatTransferEventKind.confirmed, amount: null, account: null,
        counterparty: '', recordedOffsetMinutes: 20),
  ]);
  expect(state.received.single.candidateTransferIds, hasLength(2));
  expect(state.transfers.every((t) => t.state == WechatTransferEventKind.initiated),
      isTrue);
});

test('S-12 新过期通知优先匹配窗口内的待确认转账，而不是当作旧过期重复', () {
  final state = resolveWechatTransfers([
    event('raw:a', WechatTransferEventKind.initiated, at: t0),
    event('raw:a.exp', WechatTransferEventKind.expired, amount: null, account: null,
        counterparty: '', recordedOffsetSeconds: 86402),
    event('raw:b', WechatTransferEventKind.initiated,
        at: t0.add(const Duration(seconds: 60)), recordedOffsetSeconds: 60),
    event('raw:b.exp', WechatTransferEventKind.expired, amount: null, account: null,
        counterparty: '', recordedOffsetSeconds: 86462),
  ]);
  expect(state.refunded, isEmpty);
  expect(state.transfers.firstWhere((t) => t.transferId == 'raw:a').state,
      WechatTransferEventKind.expired);
  expect(state.transfers.firstWhere((t) => t.transferId == 'raw:b').state,
      WechatTransferEventKind.expired);
});

test('S-13 页面匹配后剩余无身份通知不捡漏匹配另一笔', () {
  final state = resolveWechatTransfers([
    event('raw:a', WechatTransferEventKind.initiated, at: t0),
    event('raw:b', WechatTransferEventKind.initiated,
        at: t0.add(const Duration(minutes: 5)), recordedOffsetMinutes: 5),
    event('raw:notify', WechatTransferEventKind.confirmed, amount: null, account: null,
        counterparty: '', recordedOffsetMinutes: 10),
    event('raw:page', WechatTransferEventKind.confirmed, amount: 100, account: null,
        at: t0, recordedOffsetMinutes: 20),
  ]);
  expect(state.transfers.firstWhere((t) => t.transferId == 'raw:a').state,
      WechatTransferEventKind.confirmed);
  expect(state.transfers.firstWhere((t) => t.transferId == 'raw:b').state,
      WechatTransferEventKind.initiated);
  expect(state.received, isEmpty);
});
```

- [ ] **Step 2: 跑测试确认失败**

Run: `flutter test test/domain/wechat_transfer_state_test.dart`
Expected: FAIL，`resolveWechatTransfers` 未定义。

- [ ] **Step 3: 实现**

- `lib/domain/model/wechat_transfer.dart`：`RefundLink`、`WechatTransferView`、`WechatTransferNotice`、`WechatTransferIntent`、`WechatTransferState`（含 `const WechatTransferState.empty()`）；交易 id 统一由 `String wechatTransferTxnId(String transferId, {bool refund = false}) => 'txn:wechat:$transferId:${refund ? 'refund' : 'out'}'` 生成。
- `lib/domain/rules/wechat_transfer_state.dart`：
  1. 从 `decisions` 取出所有 `WechatTransferEvent`，按 `parserVersion` 取每个 `(sourceRawId, kind)` 的最高版本（同一 raw 重放只留最新），再按 `recordedAt`、`id` 排序。
  2. `intent` 事件只收集为 `WechatTransferIntent`，不建转账。先收集所有 `WechatTransferIgnored` 的 `sourceRawId`，建视图与应用状态时都跳过这些 raw（用户放弃的未匹配事件不再反复出现）。
  3. 先由所有未被忽略的 `initiated` 事件建视图（不看时间顺序，避免「通知先到、发起页后到」丢失候选）：`transferId = sourceRawId`；`state = initiated`；`accountHint` / `amountCents` 来自事件，可空。建完后，`accountHint` 为空的转账在最近 10 分钟内找金额与对方一致的 `intent`，命中就填上账户（`accountInferred = false`）。
  4. 再按 `recordedAt` 顺序应用状态事件（`confirmed` / `refunded` / `expired`）：
     - 处理某条事件时，先看它自己的 `sourceRawId` 是否有 `WechatTransferMatched` → 直接指到该 `transferId`，不再走自动候选。
     - 无身份通知（`counterparty` 为空且 `amountCents` 为空）：
       - `expired`：候选 = `initiated` 中 `|occurredAt + 24h − 事件.recordedAt| ≤ 30 秒` 的转账；唯一 → 直接匹配；0 个 → 查重复后进桶；多个 → notice 带上这些候选 id 进退款桶。
       - `confirmed` / `refunded`：候选 = `initiated` 中 `occurredAt ≤ 事件.recordedAt` 的转账；恰好一笔 → 直接匹配；0 笔 → 查重复后进桶；多笔 → notice 带上所有候选 id 进对应桶。
       - 查重复：同终态转账中，过期按 30 秒窗口、收款/退还按 `occurredAt ≤ 通知时刻` 且 25 小时内，恰好一笔 → 视为页面已经处理过的同一事件，直接消费；否则进桶。**不回看**：后续等待桶变少时不再重新匹配这条通知。
     - 页面终态事件：
       - 取与事件 `occurredAt` 同秒（比较前截到秒）的转账；多笔时用事件金额再筛一次，仍不唯一 → notice 带候选 id。
       - 筛到唯一一笔：仍 `initiated` → 应用终态；已处于该终态 → 重复证据消费；既不是待确认也不是同终态 → notice 交人工。
       - 匹配成功时，若桶里有更早、同终态、且转账时间在 25 小时内的未匹配无身份通知，按时间顺序配对消费（同一事件的重复证据）。
     - 被 `WechatTransferIgnored` 的 raw 直接跳过，不进桶。
  5. 应用终态：`confirmed` → 视图 `confirmed`；`refunded` → `refunded`；`expired` → `expired`；后两者都生成 `RefundLink`，UI 用状态区分「已退还」与「已过期退回」。
  6. `WechatTransferAccountAssigned` 覆盖 `accountHint`（`accountInferred = false`）。
  7. 账户或金额缺省的待确认转账只进 `transfers`，不在这里生成流水；补齐入口由 Task 5 的 derive 与 Task 7 的区块暴露。
  8. 返回 `WechatTransferState(transfers, received, refunded, refunds, intents)`。收款桶 = 未匹配的 `confirmed` notice；退款桶 = 未匹配的 `refunded` / `expired` notice，按 `recordedAt` 倒序。

- [ ] **Step 4: 跑测试确认通过**

Run: `flutter test test/domain/wechat_transfer_state_test.dart`
Expected: 13 个用例 PASS。

- [ ] **Step 5: 提交**

```bash
git add lib/domain/model/wechat_transfer.dart lib/domain/rules/wechat_transfer_state.dart \
  test/domain/wechat_transfer_state_test.dart
git commit -m "feat: 微信转账状态解析与退款链接"
```

---

### Task 5: 接入 derive：生成流水与微信转账收件箱

**Files:**
- Modify: `lib/domain/model/ledger_view.dart:271-315`（`LedgerView` 追加 `wechatTransferInbox`）
- Modify: `lib/domain/derive.dart`（`derive` 内、`mergeTxns` 之前插入；不新增 `PendingKind`）
- Test: `test/domain/wechat_transfer_derive_test.dart`

**Interfaces:**
- Consumes: `resolveWechatTransfers` 的 `WechatTransferState`、`wechatTransferTxnId`、`canonicalAccountHint`、`accountIdOf`。
- Produces:
  - `LedgerView.wechatTransferInbox`（`WechatTransferState`，默认 `WechatTransferState.empty()`）
  - `WechatTransferView.accountMissing`（账户未确认）
  - 三个桶的条数直接从 inbox 读取；通用 `pending` 列表不增加任何转账条目。

- [ ] **Step 1: 写失败测试**

```dart
LedgerView viewOf(List<Op> ops) => derive(fold(ops));

final t0 = DateTime(2026, 11, 14, 10, 30);

List<Op> claimedCash() => [
  AccountClaimed(id: 'c', deviceId: 'dev', recordedAt: t0, accountId: 'acct:零钱',
    name: '零钱', type: AccountType.wechatWallet, openingBalanceCents: 1000),
];

WechatTransferEvent initiatedEvent({
  int amount = 100,
  String? account = '零钱',
  String rawId = 'raw:init',
  int recordedOffsetMinutes = 0,
}) => WechatTransferEvent(
  id: rawId, deviceId: 'dev',
  recordedAt: t0.add(Duration(minutes: recordedOffsetMinutes)),
  kind: WechatTransferEventKind.initiated,
  direction: WechatTransferDirection.outgoing, amountCents: amount,
  counterparty: '方晶', occurredAt: t0, accountHint: account,
  sourceRawId: rawId, parserVersion: 1);

WechatTransferEvent refundEvent({String rawId = 'raw:refund', String counterparty = '方晶'}) =>
    WechatTransferEvent(
  id: rawId, deviceId: 'dev',
  recordedAt: t0.add(const Duration(minutes: 60)),
  kind: WechatTransferEventKind.refunded,
  direction: WechatTransferDirection.outgoing, amountCents: null,
  counterparty: counterparty, occurredAt: t0, sourceRawId: rawId, parserVersion: 1);

WechatTransferEvent intentEvent({required String account, DateTime? at}) => WechatTransferEvent(
  id: 'raw:intent', deviceId: 'dev', recordedAt: at ?? t0,
  kind: WechatTransferEventKind.intent,
  direction: WechatTransferDirection.outgoing, amountCents: 100,
  counterparty: '方晶', occurredAt: at ?? t0, accountHint: account,
  sourceRawId: 'raw:intent', parserVersion: 1);

TxnDraft jsonOutDraft() => TxnDraft(
  accountHint: '零钱', occurredAt: t0, amountCents: 100,
  direction: Direction.outflow, counterparty: '方晶', description: '微信转账',
  externalId: null, status: TxnStatus.ok, flowHint: FlowHint.none, rowIndex: 0);

test('D-01 待确认转出计入支出与余额，并进入待确认桶', () {
  final view = viewOf([...claimedCash(), initiatedEvent(amount: 100, account: '零钱')]);
  expect(view.txns.single.status, TxnStatus.pending);
  expect(view.txns.single.flow, FlowKind.expense);
  expect(view.txns.single.accountId, 'acct:零钱');
  expect(view.balancesCents['acct:零钱'], 900);
  expect(view.expenseCents(DateTime(2026, 11)), 100);
  final waiting = view.wechatTransferInbox.transfers.single;
  expect(waiting.transferId, 'raw:init');
  expect(waiting.state, WechatTransferEventKind.initiated);
  expect(waiting.accountMissing, isFalse);
  expect(view.pending, isEmpty);
});

test('D-02 退还生成反向流水，两条都 refunded，净额为零', () {
  final view = viewOf([...claimedCash(), initiatedEvent(amount: 100), refundEvent()]);
  expect(view.txns, hasLength(2));
  expect(view.txns.every((t) => t.isRefunded), isTrue);
  expect(view.balancesCents['acct:零钱'], 1000);
  expect(view.expenseCents(DateTime(2026, 11)), 0);
  expect(view.incomeCents(DateTime(2026, 11)), 0);
  expect(view.wechatTransferInbox.refunds.single.originalTxnId,
      'txn:wechat:raw:init:out');
});

test('D-03 页面没有账户 → 不生成流水，待确认桶标记 accountMissing', () {
  final view = viewOf([...claimedCash(), initiatedEvent(amount: 100, account: null)]);
  expect(view.txns, isEmpty);
  expect(view.wechatTransferInbox.transfers.single.accountMissing, isTrue);
  expect(view.wechatTransferInbox.transfers.single.state,
      WechatTransferEventKind.initiated);
  expect(view.pending, isEmpty);
});

test('D-04 对方转入页没有事件时 derive 不产生流水', () {
  final view = viewOf([
    RawCaptured(id: 'raw:in', deviceId: 'dev', recordedAt: t0, source: CaptureKind.wechatPage,
      payload: '已退还\\n1.00', occurredAt: t0, meta: {'activity': 'com.tencent.mm.plugin.remittance.ui.RemittanceDetailUI'}),
    Parsed(id: 'p', deviceId: 'dev', recordedAt: t0, rawId: 'raw:in', parserVersion: 1,
      drafts: const [], issues: const []),
  ]);
  expect(view.txns, isEmpty);
  expect(view.wechatTransferInbox.transfers, isEmpty);
});

test('D-05 同一 raw 有状态机事件时忽略旧 JSON 转出 draft', () {
  final view = viewOf([
    ...claimedCash(),
    RawCaptured(id: 'raw:init', deviceId: 'dev', recordedAt: t0, source: CaptureKind.wechatPage,
      payload: '', occurredAt: t0, meta: const {}),
    Parsed(id: 'p', deviceId: 'dev', recordedAt: t0, rawId: 'raw:init', parserVersion: 1,
      drafts: [jsonOutDraft()], issues: const []),
    initiatedEvent(amount: 100, account: '零钱', rawId: 'raw:init'),
  ]);
  expect(view.txns.single.id, 'txn:wechat:raw:init:out');
  expect(view.balancesCents['acct:零钱'], 900);
});

test('D-06 意图页的账户进入账户列表但不计资产；10 分钟内发起页借用它', () {
  final view = viewOf([
    intentEvent(at: t0, account: '零钱通'),
    initiatedEvent(amount: 100, account: null, rawId: 'raw:init',
        recordedOffsetMinutes: 2),
  ]);
  expect(view.accounts.map((a) => a.displayName), contains('零钱通'));
  expect(view.accounts.firstWhere((a) => a.displayName == '零钱通').claimed, isFalse);
  expect(view.txns.single.accountId, 'acct:零钱通');
  expect(view.assetsCents, 0);
});

test('D-07 未匹配的退款事件留在退款桶，不生成流水', () {
  final view = viewOf([refundEvent()]);
  expect(view.txns, isEmpty);
  expect(view.wechatTransferInbox.refunded.single.sourceRawId, 'raw:refund');
});

test('D-08 页面与无身份通知重复终态只生成一条退款腿', () {
  final view = viewOf([
    ...claimedCash(),
    initiatedEvent(amount: 100),
    refundEvent(rawId: 'raw:refund-page'),
    refundEvent(rawId: 'raw:refund-notify', counterparty: ''),
  ]);
  expect(view.txns.where((t) => t.direction == Direction.inflow), hasLength(1));
  expect(view.wechatTransferInbox.refunded, isEmpty);
});
```

- [ ] **Step 2: 跑测试确认失败**

Run: `flutter test test/domain/wechat_transfer_derive_test.dart`
Expected: FAIL（`wechatTransferInbox` 不存在）。

- [ ] **Step 3: 实现**

- `LedgerView` 追加 `wechatTransferInbox` 具名参数（默认 `WechatTransferState.empty()`），旧测试不用改构造函数。
- `derive` 中：
  1. 收集 `decision is WechatTransferEvent` 的 `sourceRawId` 到 `transferEventRaws`。
  2. `baseEntries` / `parsedEntries` 过滤 `transferEventRaws.contains(entry.rawId)` 的 drafts —— 同一 raw 的旧 JSON 结果让位给状态机。
  3. 调用 `resolveWechatTransfers(evidence.decisions)`。
  4. 意图事件先注册账户：`accounts.putIfAbsent(resolve(accountIdOf(canonicalAccountHint(i.accountHint!))), () => Account(claimed: false, countsAsAsset: false, …))`。
  5. 对每个 `WechatTransferView`：
     - `accountHint` 为空或 `amountCents` 为空 → 不生成 `Txn`，视图留在待确认组（`accountMissing` / `amountMissing`）。
     - 否则生成 `Txn(id: wechatTransferTxnId(transferId), accountId: resolve(accountIdOf(canonicalAccountHint(hint))), occurredAt: view.occurredAt, amountCents, direction: outflow, counterparty, description: '微信转账', externalId: null, status: pending / ok / refunded, flow: expense, sources: {TxnSource.page}, platforms: {TxnPlatform.wechat}, layer: PaymentLayer.payment, channel: 'wechat', rawId: view.sourceRawId, rowIndex: 0)`，并写 `explicitFlows[id] = FlowKind.expense`。
     - `refunded` / `expired` 时再生成 `direction: inflow, status: refunded, description: '微信转账退还'` 的反向腿，写进 `refunds`；账户缺失的终态转账同样不入账，直到补账户。
  6. **不再向 `pending` 追加任何转账条目**；`LedgerView` 返回 `wechatTransferInbox: state`。
- 生成流水放在 `mergeTxns` 之前（与页面 draft 一起参与合并/分类），退款反向腿的 `externalId` 为空，避免与真实同额流水强键合并。

- [ ] **Step 4: 跑测试确认通过**

Run: `flutter test test/domain/wechat_transfer_derive_test.dart`
Expected: 8 个用例 PASS。

- [ ] **Step 5: 跑全量领域回归**

Run: `flutter test test/domain`
Expected: 全 PASS；`derive_test.dart` / `pairing_test.dart` / `fold_test.dart` 不回归。

- [ ] **Step 6: 提交**

```bash
git add lib/domain/model/ledger_view.dart lib/domain/derive.dart test/domain/wechat_transfer_derive_test.dart
git commit -m "feat: 微信转账状态机接入派生层"
```

---

### Task 6: 接入采集链路（页面 + 通知）

**Files:**
- Modify: `lib/domain/parser/csv_result.dart:3-21`（新增 `wechatTransfer`）
- Create: `lib/domain/parser/wechat_transfer_notify.dart`
- Modify: `lib/application/capture/watcher_parsers.dart:20-55`
- Modify: `lib/application/usecases/capture_events.dart:150-193`
- Modify: `android/app/src/main/kotlin/com/tuxjie/flowledger/capture/NotificationWatcher.kt:108-128`
- Test: `test/application/watcher_parsers_test.dart`
- Test: `test/application/capture_events_test.dart`
- Test: `test/domain/wechat_transfer_notify_test.dart`

**Interfaces:**
- Consumes: `parseWechatTransferPage` 的四类结果、`parseWechatTransferNotify`、`WechatTransferObservation`、`PaymentPageText`。
- Produces:
  - `CsvParseResult.wechatTransfer`（`WechatTransferObservation?`）
  - `parseWechatTransferNotify(String payload, {required DateTime recordedAt})`
  - 一次采集写入 `RawCaptured` + `Parsed`（skipped 时为 0 drafts / 0 issues）+ `WechatTransferEvent`
  - 终态通知只产出 `WechatTransferObservation`，不额外写流水。

- [ ] **Step 1: 写失败测试**

```dart
CapturedEvent pageEvent(List<String> lines, {String id = 'e1'}) => CapturedEvent(
  id: id, kind: CaptureKind.wechatPage, payload: lines.join('\n'),
  occurredAt: t0, meta: const {'package': 'com.tencent.mm',
    'activity': 'com.tencent.mm.plugin.remittance.ui.RemittanceDetailUI'});

test('C-01 出账页 → 空 drafts + 转账观察', () {
  final result = parsePaymentPageEvent(pageEvent(['转账给 方晶', '1.00', '零钱',
    '转账时间', '2026年11月14日 10:05:21', '账单详情']));
  expect(result.drafts, isEmpty);
  expect(result.wechatTransfer!.kind, WechatTransferEventKind.initiated);
});

test('C-02 已退还页 → 0 流水 0 issue，不当收入', () {
  final result = parsePaymentPageEvent(pageEvent(['1.00', '已退还', '零钱']));
  expect(result.drafts, isEmpty);
  expect(result.issues, isEmpty);
});

test('C-03 已确认的对方转入仍交给 JSON', () {
  final result = parsePaymentPageEvent(pageEvent(['你己收款,资全已存入零钱', '1.00',
    '零钱余額', '转账时间', '2026年11月14日 09:47:46', '收款时间',
    '2026年11月14日 09:47:54']));
  expect(result.drafts.single.direction, Direction.inflow);
  expect(result.wechatTransfer, isNull);
});

test('C-04 采集写入事件 op，skipped 页也有 Parsed', () async {
  // 在 capture_events_test.dart 内新增：复用同文件的 emptySession() 与
  // _FakeWatcher(source: TxnSource.page, parser: parsePaymentPageEvent, events: [...])
  // 再经 useCaseWith(session, watcher, diagnostics) 执行一轮。
  // 断言：decisions 里有一条 WechatTransferEvent；raw:e1 的 Parsed 存在。
  expect(session.evidence.decisions.whereType<WechatTransferEvent>(), hasLength(1));
  expect(session.evidence.parsedByRaw['raw:e1']!.drafts, isEmpty);
});

test('C-05 无金额、无对方的转账终态通知 → 终态观察，不生成流水', () {
  final result = parseNotifyEvent(CapturedEvent(
    id: 'n1', kind: CaptureKind.wechatNotify, payload: '微信转账\n对方已收款',
    occurredAt: t0, meta: const {}));
  expect(result.drafts, isEmpty);
  expect(result.issues, isEmpty);
  expect(result.wechatTransfer!.kind, WechatTransferEventKind.confirmed);
  expect(result.wechatTransfer!.counterparty, '');
  expect(result.wechatTransfer!.amountCents, isNull);
  expect(result.wechatTransfer!.occurredAt, t0);
});

test('C-06 普通微信支付通知仍走原解析器', () {
  final result = parseNotifyEvent(CapturedEvent(
    id: 'n2', kind: CaptureKind.wechatNotify,
    payload: '微信支付\n付款成功 ¥12.00', occurredAt: t0, meta: const {}));
  expect(result.wechatTransfer, isNull);
  expect(result.drafts.single.direction, Direction.outflow);
});
```

- [ ] **Step 2: 跑测试确认失败**

Run: `flutter test test/application/watcher_parsers_test.dart test/application/capture_events_test.dart`
Expected: FAIL，`wechatTransfer` 字段与事件写入不存在。

- [ ] **Step 3: 实现**

- `CsvParseResult` 加 `final WechatTransferObservation? wechatTransfer;`（默认 `null`）。
- `parsePaymentPageEvent`：先构造 `PaymentPageText`，`parseWechatTransferPage`：
  - `NotWechatTransfer` / `WechatTransferDelegateIncoming` → 走原适配文件与通用解析器。
  - `WechatTransferSkip` → 返回 `const CsvParseResult()`（0 drafts、0 issues；调用方仍会写 `Parsed`，因此不会落进 `unparsedRaw`）。跳过原因已在现有 `capture.event` 诊断里可见（payload 原文 + `drafts: 0`），不新增日志键。
  - `WechatTransferObserve` → 返回 `CsvParseResult(wechatTransfer: observation)`。
- `lib/domain/parser/wechat_transfer_notify.dart`：只处理 `wechatNotify` 文本。
  - 进入条件：文本含 `微信转账` 且含 `已收款` / `已退还` / `已退回` / `已过期`；含 `待收款` / `待你收款` 或含 `收到转账` / `收款到账` 时返回 `null`（交给通用解析器或直接忽略）。
  - 归一化复用页面解析器的 OCR 词表（`己收款→已收款` 等）；状态优先级 `过期 > 退还 > 已收款`。
  - **不解析对方和金额**：通知不带这些信息，`counterparty = ''`、`amountCents = null`；只保留状态与 `occurredAt = recordedAt`。
  - `direction = outgoing`；返回 `WechatTransferObservation`，`kind` 分别为 `confirmed` / `refunded` / `expired`。
- `parseNotifyEvent`：先调 `parseWechatTransferNotify`；非 `null` 返回 `CsvParseResult(wechatTransfer: observation)`；否则走原 `parseNotify`。
- `CaptureEventsUseCase`：写 `Parsed` 后，若 `parsed.wechatTransfer != null`，追加

```dart
tx.append((id, now) => WechatTransferEvent(
  id: id, deviceId: tx.deviceId, recordedAt: now,
  kind: observation.kind, direction: observation.direction,
  amountCents: observation.amountCents, counterparty: observation.counterparty,
  occurredAt: observation.occurredAt, accountHint: observation.accountHint,
  accountInferred: observation.accountInferred,
  sourceRawId: _rawIdOf(event), parserVersion: item.parserVersion,
));
```

  并在诊断 `capture.event` 里加 `wechatTransfer: observation.kind.name`；`CaptureReport` 无需新增字段。通知来源的 `TxnSource` 由 `CaptureKind` 映射为 `TxnSource.notify`，事件 op 不区分来源，`sourceRawId` 已足够追溯。
- `NotificationWatcher.looksLikePayment`：微信终态转账放行——
  - `text` 含 `微信转账` 且含 `已收款` / `已退还` / `已退回` / `已过期` → 返回 `true`，不要求金额。
  - 其余逻辑不变；`待收款`、`收到转账`、`收款到账` 不放行到状态机（前者不是终态，后两者是转入）。
  - 被拒日志仍保留脱敏预览，便于真机校准文案。

- [ ] **Step 4: 跑测试确认通过**

Run: `flutter test test/application/watcher_parsers_test.dart test/application/capture_events_test.dart test/domain/wechat_transfer_notify_test.dart`
Expected: 全 PASS。

- [ ] **Step 5: 跑采集回归**

Run: `flutter test test/application test/regression`
Expected: 全 PASS。

- [ ] **Step 6: 真机确认通知闸门**

装到真机，产生一笔转账并让对方收款/退还，检查诊断：
- `capture.notification_received` 的 `source=wechatNotify` 里出现转账终态原文；
- 若仍被拒，`capture.notification_ignored` 的 `preview` / `hasAmount` 能看到缺哪条词；
- 通知产生的 `WechatTransferEvent` 在 `capture.event` 诊断里带 `wechatTransfer` 字段。

Kotlin 侧没有单元测试，这一步是闸门改动的唯一验证；拿不到真机样本时保留现有预览日志，不猜测文案。

- [ ] **Step 7: 提交**

```bash
git add lib/domain/parser/csv_result.dart lib/domain/parser/wechat_transfer_notify.dart \
  lib/application/capture/watcher_parsers.dart lib/application/usecases/capture_events.dart \
  android/app/src/main/kotlin/com/tuxjie/flowledger/capture/NotificationWatcher.kt \
  test/application/watcher_parsers_test.dart test/application/capture_events_test.dart \
  test/domain/wechat_transfer_notify_test.dart
git commit -m "feat: 微信转账页面与通知接入状态机采集"
```

---

### Task 7: 用户出口与界面

**Files:**
- Create: `lib/application/usecases/wechat_transfers.dart`
- Create: `lib/ui/widgets/wechat_transfer_sheet.dart`
- Modify: `lib/ui/pages/home_page.dart`（资产卡下方新增独立区块；`_reviewPending` 与 pending 过滤保持只处理 merge/path）
- Modify: `lib/ui/widgets/txns_view.dart:204-232`（退款对折叠）
- Modify: `lib/ui/widgets/txn_day_section.dart:279-330`（`TxnRefundEntry` 与渲染）
- Modify: `lib/ui/widgets/txn_detail_sheet.dart:320-340`（退款关联行）
- Test: `test/application/wechat_transfer_usecases_test.dart`
- Test: `test/ui/wechat_transfer_sheet_test.dart`
- Test: `test/ui/refund_fold_test.dart`

**Interfaces:**
- Consumes: `WechatTransferState`（`transfers` / `received` / `refunded` / `refunds`）、`WechatTransferNotice`、`LedgerView.txns` / `accounts`。
- Produces:

```dart
final class AssignWechatTransferAccountUseCase {
  Future<void> call({required String transferId, required String accountHint});
}
final class MatchWechatTransferUseCase {
  Future<void> call({required String sourceRawId, required String transferId});
}
final class IgnoreWechatTransferUseCase {
  Future<void> call({required String sourceRawId});
}

Future<void> showWechatTransferInboxSheet(
  BuildContext context, {
  required WechatTransferState inbox,
  required Map<String, Txn> txnsById,
  required List<Account> accounts,
  required Future<void> Function(WechatTransferView transfer) onAssignAccount,
  required Future<void> Function(WechatTransferNotice notice) onMatch,
  required Future<void> Function(String sourceRawId) onIgnore,
  required void Function(Txn txn) onTxnTap,
});

Future<String?> showWechatTransferAccountSheet(
  BuildContext context, {
  required WechatTransferView transfer,
  required List<Account> accounts,
});

Future<String?> showWechatTransferMatchSheet(
  BuildContext context, {
  required WechatTransferNotice notice,
  required List<WechatTransferView> candidates,
});
```

- [ ] **Step 1: 写失败测试**

```dart
test('U-01 三个决定各写一条 op', () async {
  await AssignWechatTransferAccountUseCase(session: session)(
      transferId: 'raw:init', accountHint: '零钱通');
  await MatchWechatTransferUseCase(session: session)(
      sourceRawId: 'raw:confirm', transferId: 'raw:init');
  await IgnoreWechatTransferUseCase(session: session)(sourceRawId: 'raw:other');
  expect(session.evidence.decisions.whereType<WechatTransferAccountAssigned>().single.accountHint,
      '零钱通');
  expect(session.evidence.decisions.whereType<WechatTransferMatched>().single.transferId,
      'raw:init');
  expect(session.evidence.decisions.whereType<WechatTransferIgnored>().single.sourceRawId,
      'raw:other');
});

testWidgets('U-02 账户选择面板列出候选账户', (tester) async {
  // pump showWechatTransferAccountSheet，点「零钱通」后返回 '零钱通'
});

testWidgets('U-03 匹配面板：页面同秒多笔列候选；无身份通知只提示打开详情页', (tester) async {
  // 页面事件落桶：两个候选，点选返回其 transferId。
  // 无身份收款/退还通知：不出现候选行，出现「打开转账详情页」提示，只有忽略出口。
});

test('U-04 退款对折叠成一行，展开两条', () {
  final entries = displayTxnEntries([original, refund],
      const {}, refundPairs: {original.id: [original.id, refund.id]});
  expect(entries.single, isA<TxnRefundEntry>());
});

testWidgets('U-05 独立区块显示三个桶的条数，全空时不显示', (tester) async {
  // inbox 为空 → 找不到「微信转账」区块；
  // waiting=2 / received=1 / refunded=1 → 区块同时显示三组条数。
});
```

- [ ] **Step 2: 跑测试确认失败**

Run: `flutter test test/application/wechat_transfer_usecases_test.dart test/ui/wechat_transfer_sheet_test.dart test/ui/refund_fold_test.dart`
Expected: FAIL。

- [ ] **Step 3: 实现**

- usecases 照 `ClaimAccountUseCase` 的写法，`session.run` + `tx.append`。
- `home_page.dart`：
  - 资产卡下方新增 `_WechatTransferCard`，**独立于 `_PendingCard`**。三个桶都为空时不渲染；否则显示「微信转账」标题与三组条数：待处理转账（`transfers` 中 `initiated` / `accountMissing` / `amountMissing`）/ 对方已收款待匹配 / 已退还·过期待匹配。
  - 点卡片打开 `showWechatTransferInboxSheet`，回调分别处理：待确认行点开原支出详情或账户面板；终态行打开匹配面板（候选来自 `notice.candidateTransferIds`，无身份通知不展示对方/金额）；面板里的「都不对，先忽略」调用 `IgnoreWechatTransferUseCase`。
  - 终态行弹层按通知类型分流：
    - 对方已收款/已退还的无身份通知（无对方、无金额）：不列候选，提示「去微信打开对应的转账详情页，按转账时间匹配」，给「忽略」出口。
    - 过期通知落桶时（30 秒窗口内 0 或多笔）：列出窗口内候选，供手动选择。
    - 页面事件同秒多笔落桶时：列出候选（转账时间、金额、对方、账户），供手动选择。
  - `pending` 过滤与 `_reviewPending` **不加入转账分支**，继续只处理 `mergeCandidate` / `pathCandidate`。
  - 账户面板候选：`view.accounts` 已认领账户 + 零钱 / 零钱通 / 银行卡文本输入；选好后调用 `AssignWechatTransferAccountUseCase`。
- `wechat_transfer_sheet.dart`：
  - `showWechatTransferInboxSheet`：底部弹层，三段分组（待确认 / 对方已收款 / 已退还·过期），每段标题带条数；空段不显示；行内展示对方、金额、转账时间（精确到秒）与状态，缺账户的显示「未确认出账账户」，缺金额的显示「金额未识别」并给「忽略」出口；无身份通知行显示「通知未带对方与金额」，收款/退还类不给候选，只提示去微信打开转账详情页。
  - `showWechatTransferAccountSheet` / `showWechatTransferMatchSheet` 沿用 `merge_candidate_sheet.dart` 的样式（标题 + 候选行 + 取消）。
  - 终态行按 `notice.kind` 显示「对方已收款」「已退还」「已过期退回」；候选为空时只给「忽略」出口。
- `txn_day_section.dart`：`displayTxnEntries` 增加可选参数 `Map<String, List<String>> refundPairs = const {}`；完整命中时产出 `TxnRefundEntry(original, refund)`；渲染时标题「微信转账 · 已退还」，副标题「对方未领取，款项已原路退回」，展开显示两条简化行（原支出、退款到账），点原支出仍走 `onTxnTap`。
- `txns_view.dart`：从 `view.wechatTransferInbox.refunds` 构造 `refundPairs`（原 id → [原 id, 退款 id]），传给 `TxnDaySection`，并在 `shownCount` 里用同样参数计数。
- `txn_detail_sheet.dart`：退款关联两条互相显示「关联流水：已退还 / 退款到账」，点击跳转到对方那条。

- [ ] **Step 4: 跑测试确认通过**

Run: `flutter test test/application/wechat_transfer_usecases_test.dart test/ui/wechat_transfer_sheet_test.dart test/ui/refund_fold_test.dart`
Expected: 全 PASS。

- [ ] **Step 5: 跑 UI 回归**

Run: `flutter test test/ui`
Expected: 全 PASS。

- [ ] **Step 6: 提交**

```bash
git add lib/application/usecases/wechat_transfers.dart lib/ui/widgets/wechat_transfer_sheet.dart \
  lib/ui/pages/home_page.dart lib/ui/widgets/txns_view.dart lib/ui/widgets/txn_day_section.dart \
  lib/ui/widgets/txn_detail_sheet.dart test/application/wechat_transfer_usecases_test.dart \
  test/ui/wechat_transfer_sheet_test.dart test/ui/refund_fold_test.dart
git commit -m "feat: 微信转账独立区块与退款折叠界面"
```

---

### Task 8: 显式重放

**Files:**
- Create: `lib/application/usecases/replay_wechat_transfers.dart`
- Modify: `lib/ui/pages/settings_page.dart`（「页面适配」卡下方新增入口）
- Test: `test/application/wechat_transfer_replay_test.dart`

**Interfaces:**
- Consumes: `parseWechatTransferPage`、`LedgerSession`、`wechatTransferParserVersion`。
- Produces:

```dart
const wechatTransferParserVersion = 1;

final class ReplayWechatTransfersUseCase {
  const ReplayWechatTransfersUseCase({required this.session});
  Future<int> call();  // 返回重放的 raw 条数
}
```

- [ ] **Step 1: 写失败测试**

```dart
test('R-01 显式重放给历史转出页补事件，旧 JSON draft 让位', () async {
  // 预置：raw(旧 wechatPage 转出页) + Parsed(旧 JSON 转出 draft，parserVersion 1)
  //       零钱已认领
  await ReplayWechatTransfersUseCase(session: session)();
  final event = session.evidence.decisions.whereType<WechatTransferEvent>().single;
  expect(event.kind, WechatTransferEventKind.initiated);
  expect(session.view.txns.single.id, 'txn:wechat:raw:old:out');
});

test('R-02 非转账页与已是最新事件版本的 raw 不重放', () async {
  expect(await ReplayWechatTransfersUseCase(session: session)(), 0);
});
```

- [ ] **Step 2: 跑测试确认失败**

Run: `flutter test test/application/wechat_transfer_replay_test.dart`
Expected: FAIL。

- [ ] **Step 3: 实现**

- 遍历 `evidence.raws`，筛选 `source == CaptureKind.wechatPage`、`meta['package'] == 'com.tencent.mm'`、`meta['activity']` 含 `.remittance.`。
- 跳过「已是最新」：该 raw 的 `WechatTransferEvent` 最高 `parserVersion >= wechatTransferParserVersion`。
- 对每条重新构造 `CapturedEvent`，调 `parsePaymentPageEvent`（不传 extensions，不依赖运行时载入状态），只取 `result.wechatTransfer`；有观察就追加 `WechatTransferEvent(parserVersion: wechatTransferParserVersion)`，不写 `Parsed`（页面 Parsed 版本由适配文件服务管理，重放不应覆盖它；同一 raw 的旧 draft 由 derive 让位给事件）。
- 设置页入口文案「用状态机重新解析历史微信转账」，说明「历史转出可能变成未确认出账账户，可在微信转账区块补账户」，执行后 `session.reload()` 并提示条数；诊断记 `wechat.transfer_replayed`。

- [ ] **Step 4: 跑测试确认通过**

Run: `flutter test test/application/wechat_transfer_replay_test.dart`
Expected: 2 个用例 PASS。

- [ ] **Step 5: 提交**

```bash
git add lib/application/usecases/replay_wechat_transfers.dart lib/ui/pages/settings_page.dart \
  test/application/wechat_transfer_replay_test.dart
git commit -m "feat: 微信转账显式重放入口"
```

---

### Task 9: 文档与边界测试

**Files:**
- Modify: `docs/architecture.md`（§9 采集链路、§15 业务规则）
- Modify: `docs/page-adaptation.md`（微信转账段、内置文件表）
- Modify: `TODO.md`（P1 自动记账进度）
- Test: `test/boundary/imports_test.dart`

**Interfaces:**
- Consumes: 前面任务的最终行为。

- [ ] **Step 1: 跑边界测试确认现状**

Run: `flutter test test/boundary`
Expected: PASS（若新增的 domain→application 反向依赖会失败，说明实现放错层，先改代码）。

- [ ] **Step 2: 更新文档**

- `architecture.md` §9：微信 `.remittance.` 页面先走 `parseWechatTransferPage`，微信转账终态通知先走 `parseWechatTransferNotify`；skipped 页写空 `Parsed`；状态机事件是证据，三个桶、账户与退款只在派生层生成。
- §15：补「待确认转账已扣款，算支出算余额」「退款必须成对，否则余额少一笔」「没有过期证据不改状态」「页面与通知重复终态只应用一次」。
- `page-adaptation.md`：`wechat_transfer_out.json` 只服务未重放的历史 raw；新页面由状态机负责；意图页借用 `转账给` 成功词与 `.remittance.` OCR 通道，不额外加词表；通知闸门放行「微信转账 + 终态词」的无金额通知。
- `TODO.md`：P1 下补本次落地条目（pending 状态、状态机、三个桶、收款/退款通知、退款链接、账户待定、显式重放）与剩余项（月度账单状态证据、意图页真机校准、转账通知文案校准）。

- [ ] **Step 3: 跑全量测试**

Run: `flutter test`
Expected: 全 PASS。

- [ ] **Step 4: 提交**

```bash
git add docs/architecture.md docs/page-adaptation.md TODO.md
git commit -m "docs: 微信转账状态机落地说明"
```

---

## 自审记录

- 规格覆盖：§4.1 身份（Task 4 来源 raw）、§4.2 转出状态与终态桶（Task 4/5）、§4.3 转入（Task 2/6）、§4.4 账户未知（Task 5/7）、§4.5 意图页（Task 2/5）、§5 证据与视图（Task 3/4/5）、§6 三个桶与匹配（Task 4/7）、§7 采集（Task 6）、§8 展示（Task 7）、§9 重放（Task 8）、§10 测试（各任务）。
- 与设计的三处收敛：op 字段用 `sourceRawId` 指代未匹配事件（重放后 raw 稳定），`WechatTransferMatched` / `WechatTransferIgnored` 因此不依赖易变的 op id；三个桶是 `resolveWechatTransfers` 的返回值，不新增 op 也不新增 `PendingKind`；退款折叠走 `RefundLink` + `TxnRefundEntry`，不复用 `TransferGroup`。
- 未覆盖：月度账单状态证据（§9.2 明确非目标）、转账通知的标题/正文真机样本（按「微信转账 + 终态词」最小放行，靠脱敏预览校准）、意图页 Activity 的真机验收（沿用 `.remittance.`，靠诊断日志收集）。
