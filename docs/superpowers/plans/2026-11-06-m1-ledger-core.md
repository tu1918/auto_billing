# M1 账本内核实施计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 实现一个可以在命令行跑通的账本内核：把微信/支付宝账单 CSV、支付通知、银行短信解析成证据，折叠成证据状态，派生出一份带转账配对与理财分类的流水账，并能输出对账报告。

**Architecture:** 证据层（`Op` 只追加 → `fold` 成 `Evidence`）与派生层（`derive(Evidence, config)` 纯函数算出 `LedgerView`）严格分离；写入全部经过 `LedgerSession` 单写者；M1 只用内存仓储，SQLite 与快照持久化留到 M2。

**Tech Stack:** Flutter/Dart（M1 只用 Dart 部分）、`package:enough_convert`（GBK 解码）、`package:crypto`（诊断包文件指纹）、`package:test`（经 `flutter test` 运行）。

**Spec:** `docs/architecture.md`（分层与数据模型）、`docs/superpowers/specs/2026-11-06-auto-billing-design.md`（产品规则）

## Global Constraints

- 金额一律 `int` 分。**任何地方不得出现 `double` 表示金额**，包括中间变量与测试断言。
- `lib/domain/` 与 `lib/ports/` 禁止 import：`package:flutter/*`、`drift`、`http`、`dart:io`、任何插件、任何 `lib/infra/*`。
- Domain 不得调用 `DateTime.now()`、`Random()`；时间与 ID 由 `Clock` / `IdGen` 注入。
- 解析时**一行都不许静默丢弃**：每行要么产出 `TxnDraft`，要么产出 `ParseIssue`。
- 诊断包只装复现解析失败所需的最小信息，**生成时即脱敏**；导出前必须能原样预览，用户看过再决定发不发。卡号、验证码、对方姓名不得出现在包里。
- 解析器一律带 `verified: false`（尚无真实样本）与列名指纹校验。
- 业务阈值：合并窗口 10 分钟；配对窗口 10 分钟、还款类 2 小时；自动配对 ≥ 0.8，待确认 0.5–0.8，低于 0.5 不配对。
- 坏行阈值：日常导入按比例 20%（分母为数据行）；首次回填按绝对条数 20 条，且需人工确认。
- 证据排序键：`(recordedAt, id)`，`id` 为 UUIDv7 风格时间有序字符串。仓储另维护自增 `rowid` 作为同步游标。
- 时间一律按**本地时区墙钟**存 `DateTime`（不带 UTC 偏移转换），跨月归属按 `occurredAt`。
- 所有面向用户的文案用中文；标识符用英文。
- M1 **不做**：SQLite、快照持久化、加密、UI、通知/短信采集、IMAP、WebDAV、备份、iOS。

## Review Focus

1. **金额解析的边界**：`¥1,234.56`、`-12.00`、`12`、`0.00`、空串、`12.345`、全角数字。用户期望分毫不差，任何一处用浮点或忽略符号都会静默错账。
2. **跨年与跨月**：银行短信只有 `MM-DD HH:mm`，1 月 1 日收到 `12月31日` 的短信必须归到上一年；账单跨年导入时归月必须按发生时间。
3. **转账配对误伤**：同一天、同金额、不同账户的两笔独立消费（各 12 元）不能被自动配成转账，否则收支统计同时少两笔。
4. **重复导入**：同一份账单导入两次；两份账单时间段重叠且有同一笔。期望：不产生重复流水，且报告如实说明合并了什么。
5. **格式漂移**：GBK/UTF-8、BOM、前置说明行、列顺序变化、缺列。期望：报出「格式已变」并保留可读的列名差异，绝不半途写入错账。
6. **诊断包脱敏**：导出包里不得出现完整卡号、验证码、对方姓名；但金额与时间必须保留，否则这个包就失去了诊断价值。

---

## 文件结构

```
pubspec.yaml
analysis_options.yaml
lib/
  core/money.dart                     # 金额值对象与解析
  core/clock.dart                     # Clock / IdGen 接口与实现
  core/failure.dart                   # Failure / Result 类型
  domain/model/op.dart                # Op 家族 + JSON codec
  domain/model/evidence.dart          # Evidence 与 apply
  domain/model/ledger_view.dart       # Account / Txn / TransferGroup / PendingItem / Gap
  domain/model/draft.dart             # TxnDraft / ParseIssue / 枚举
  domain/fold.dart                    # fold()
  domain/derive.dart                  # derive()
  domain/rules/dedupe.dart            # 指纹与同笔判定
  domain/rules/pairing.dart           # 转账匹配与评分
  domain/rules/classify.dart          # flow_kind / 理财分类
  domain/rules/gap.dart               # 漏笔与余额差
  domain/rules/mask.dart              # 敏感信息脱敏
  domain/parser/wechat_csv.dart
  domain/parser/alipay_csv.dart
  domain/parser/notify.dart
  domain/parser/sms.dart
  domain/parser/registry.dart         # ParserRegistry：来源 → 解析器
  ports/ledger_store.dart             # LedgerStore 端口
  application/session/ledger_session.dart
  application/usecases/import_bill.dart
  application/usecases/ingest_capture.dart
  application/views/import_report.dart
  application/diagnostics/diagnostic_bundle.dart  # 诊断包 DTO 与装配（纯函数）
  infra/store/memory_store.dart       # 内存实现
  infra/text/text_decoder.dart        # 编码探测（UTF-8 / GBK / BOM）
  bin/ledger.dart                     # CLI 验收入口
test/
  core/ domain/ application/ boundary/
  fixtures/                           # 微信/支付宝 CSV、通知、短信样本
```

---

### Task 1: 工具链与骨架

**Files:**
- Create: `pubspec.yaml`、`analysis_options.yaml`、`lib/`、`test/`（由 `flutter create` 生成后裁剪）
- Create: `test/boundary/imports_test.dart`
- Delete: `lib/main.dart`、`test/widget_test.dart`

**Interfaces:**
- Produces: 可运行的 `flutter test` 与 `flutter analyze`；`test/boundary/imports_test.dart` 的 `scanForbiddenImports` 供后续所有任务守护分层。

- [x] **Step 1: 安装 Flutter SDK**

```bash
git clone --depth 1 -b stable https://github.com/flutter/flutter.git ~/flutter
~/flutter/bin/flutter --version
```

国内网络加镜像前缀后重试即可：`export PUB_HOSTED_URL=https://pub.flutter-io.cn FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn`。
Expected: 打印 Flutter 版本与 Dart 版本，无报错。把 `~/flutter/bin` 加进 `PATH`（写进 `~/.bashrc`）。

- [x] **Step 2: 在仓库根目录生成工程**

```bash
cd /home/tutu/workspace/tjwj/auto_billing
flutter create --project-name flowledger --org com.flowledger --platforms=android .
flutter pub add enough_convert
```

Expected: 生成 `lib/`、`test/`、`android/`、`pubspec.yaml`。`docs/` 与 `.git/` 不受影响。

- [x] **Step 3: 裁掉模板并验证基线**

删除 `lib/main.dart` 与 `test/widget_test.dart`，把 `analysis_options.yaml` 的 `rules` 设为 `{avoid_print: true, prefer_const_constructors: true}`。

Run: `flutter test`
Expected: `No tests were found` 或 0 failure，退出码 0。

- [x] **Step 4: 写分层守卫测试**

```dart
// test/boundary/imports_test.dart
List<String> scanForbiddenImports(String source, List<String> forbidden) =>
    forbidden.where(source.contains).toList();

void main() {
  const forbidden = ['package:flutter/', 'package:drift/', 'package:http/', 'dart:io', '/infra/'];

  test('扫描器能抓到违规 import', () {
    expect(scanForbiddenImports("import 'package:flutter/material.dart';", forbidden),
        ['package:flutter/']);
  });

  test('lib/domain 与 lib/ports 不含禁用 import', () {
    for (final dir in ['lib/domain', 'lib/ports']) {
      final files = Directory(dir)
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'));
      for (final f in files) {
        expect(scanForbiddenImports(f.readAsStringSync(), forbidden), isEmpty,
            reason: f.path);
      }
    }
  });
}
```

文件顶部需要 `import 'dart:io';` 与 `package:test/test.dart`。`lib/domain`、`lib/ports` 此刻可能为空目录，测试仍然通过——它守的是将来。

- [x] **Step 5: 运行并提交**

Run: `flutter test test/boundary/imports_test.dart`
Expected: 2 tests pass.

```bash
git add -A && git commit -m "chore: flutter 工程骨架与分层守卫测试"
```

---

### Task 2: 金额值对象

**Files:**
- Create: `lib/core/money.dart`
- Test: `test/core/money_test.dart`

**Interfaces:**
- Produces: `final class Money { const Money(this.cents); final int cents; static Money? tryParse(String raw); Money operator +(Money other); Money operator -(Money other); Money abs(); String toString(); }`

- [x] **Step 1: 写失败测试**

```dart
test('解析带货币符号与千分位', () {
  expect(Money.tryParse('¥1,234.56')!.cents, 123456);
  expect(Money.tryParse('1,234.56')!.cents, 123456);
});
test('符号与整数', () {
  expect(Money.tryParse('-12.00')!.cents, -1200);
  expect(Money.tryParse('12')!.cents, 1200);
  expect(Money.tryParse('0.00')!.cents, 0);
});
test('无法解析返回 null', () {
  for (final raw in ['', '¥', '12.345', '1,23.4', 'abc', '１２.００']) {
    expect(Money.tryParse(raw), isNull, reason: raw);
  }
});
test('格式化补两位', () {
  expect(const Money(5).toString(), '0.05');
  expect(const Money(123456).toString(), '1234.56');
  expect(const Money(-5).toString(), '-0.05');
});
```

- [x] **Step 2: 运行确认失败**

Run: `flutter test test/core/money_test.dart`
Expected: FAIL，`Money isn't defined`。

- [x] **Step 3: 实现**

用正则 `^(-)?(?:¥)?(\d{1,3}(?:,\d{3})*|\d+)(?:\.(\d{1,2}))?$` 校验并分组，分位用 `小数*100`，**全程整数运算**。全角数字不匹配即返回 null（不做归一化，账单里不会出现）。

- [x] **Step 4: 运行确认通过**

Run: `flutter test test/core/money_test.dart`
Expected: 4 tests pass.

- [x] **Step 5: 提交**

```bash
git add lib/core/money.dart test/core/money_test.dart
git commit -m "feat(core): 整数分金额值对象"
```

---

### Task 3: Op 模型与序列化

**Files:**
- Create: `lib/domain/model/op.dart`、`lib/domain/model/draft.dart`
- Test: `test/domain/op_test.dart`

**Interfaces:**
- Produces:
  - `enum OpKind { rawCaptured, parsed, fieldLocked, transferConfirmed, transferRejected, accountClaimed, accountMerged, txnDeleted, adjustmentAdded, importBatchRecorded }`
  - `abstract class Op { String get id; String get deviceId; DateTime get recordedAt; OpKind get kind; Map<String, Object?> toJson(); }`
  - `static Op fromJson(Map<String, Object?> json)`，未知 `kind` 抛 `FormatException`
  - `const opFormatVersion = 1`
  - `final class RawCaptured extends Op { final CaptureKind source; final String payload; final DateTime? occurredAt; final Map<String, String> meta; }`（`enum CaptureKind { wechatNotify, alipayNotify, bankSms, csvWechat, csvAlipay }`）
  - `final class Parsed extends Op { final String rawId; final int parserVersion; final List<TxnDraft> drafts; final List<ParseIssue> issues; }`
  - `final class FieldLocked extends Op { final String txnId; final String field; final Object? value; }`
  - `final class TransferConfirmed extends Op { final List<String> txnIds; }`
  - `final class TransferRejected extends Op { final List<String> txnIds; }`
  - `final class AccountClaimed extends Op { final String accountId; final String name; final AccountType type; final int openingBalanceCents; }`
  - `final class AccountMerged extends Op { final String fromAccountId; final String intoAccountId; }`
  - `final class TxnDeleted extends Op { final String txnId; }`
  - `final class AdjustmentAdded extends Op { final String accountId; final int amountCents; final DateTime occurredAt; final String note; }`
  - `final class ImportBatchRecorded extends Op { final String batchId; final CaptureKind source; final DateTime rangeStart; final DateTime rangeEnd; final int rows; final int newTxns; final int merged; final int issues; final String? rejectedReason; }`
  - `final class TxnDraft { final String accountHint; final DateTime occurredAt; final int amountCents; final Direction direction; final String counterparty; final String description; final String? externalId; final TxnStatus status; final FlowHint flowHint; final int rowIndex; }`
  - `enum Direction { inflow, outflow }`、`enum TxnStatus { ok, refunded, closed }`、`enum FlowHint { none, transfer, yieldIncome, investmentIn, investmentOut }`、`enum AccountType { wechatWallet, alipayWallet, bankCard, creditCard, huabei, investment, cash, other }`
  - `final class ParseIssue { final int rowIndex; final String field; final String message; }`

- [x] **Step 1: 写失败测试**

```dart
test('每种 Op 都能 JSON 往返', () {
  final ops = <Op>[
    RawCaptured(id: 'a', deviceId: 'd', recordedAt: t, source: CaptureKind.bankSms,
        payload: '【招商银行】…', occurredAt: t, meta: {'balance': '1234.56'}),
    Parsed(id: 'b', deviceId: 'd', recordedAt: t, rawId: 'a', parserVersion: 1,
        drafts: [draft()], issues: const []),
    // …其余每个子类各一条
  ];
  for (final op in ops) {
    expect(Op.fromJson(op.toJson()).toJson(), op.toJson(), reason: op.kind.name);
  }
});

test('未知 kind 抛 FormatException', () {
  expect(() => Op.fromJson({'kind': 'nope'}), throwsFormatException);
});
```

- [x] **Step 2: 运行确认失败**

Run: `flutter test test/domain/op_test.dart`
Expected: FAIL，`Op isn't defined`。

- [x] **Step 3: 实现**

`toJson` 输出 `{format: 1, kind: <name>, id, deviceId, recordedAt: ISO8601, ...}`；金额字段输出 `cents`（int）；`TxnDraft` 里 `occurredAt` 也输出 ISO8601。`fromJson` 按 `kind` 分派，未知值抛 `FormatException`。

- [x] **Step 4: 运行确认通过**

Run: `flutter test test/domain/op_test.dart`
Expected: 2 tests pass.

- [x] **Step 5: 提交**

```bash
git add lib/domain/model/op.dart lib/domain/model/draft.dart test/domain/op_test.dart
git commit -m "feat(domain): 证据 op 模型与 json codec"
```

---

### Task 4: 证据折叠

**Files:**
- Create: `lib/domain/model/evidence.dart`、`lib/domain/fold.dart`
- Test: `test/domain/fold_test.dart`

**Interfaces:**
- Consumes: Task 3 的 `Op` 家族。
- Produces:
  - `final class Evidence { const Evidence({required Map<String, RawCaptured> raws, required Map<String, Parsed> parsedByRaw, required List<UserDecision> decisions, required List<ImportBatchRecorded> batches}); factory Evidence.empty(); Evidence apply(Op op); }`
  - `sealed class UserDecision`（`FieldLocked`/`TransferConfirmed`/`TransferRejected`/`AccountClaimed`/`AccountMerged`/`TxnDeleted`/`AdjustmentAdded` 的公共父类）
  - `Evidence fold(Iterable<Op> ops)`

- [x] **Step 1: 写失败测试**

```dart
test('同一 raw 的 Parsed 取最高 parserVersion', () {
  final e = fold([parsed('b', rawId: 'a', version: 1, amount: 100),
                  parsed('c', rawId: 'a', version: 2, amount: 200)]);
  expect(e.parsedByRaw['a']!.drafts.single.amountCents, 200);
});

test('重复投递同一个 op 不产生副作用', () {
  final op = parsed('b', rawId: 'a', version: 1, amount: 100);
  expect(fold([op, op]).parsedByRaw['a']!.drafts.single.amountCents, 100);
});

test('fold 等价于逐个 apply', () {
  final ops = generateOps(seed: 7, count: 200);   // 测试内生成器，覆盖全部 Op 类型
  final oneShot = fold(ops);
  final increment = ops.fold(Evidence.empty(), (e, op) => e.apply(op));
  expect(increment.toJson(), oneShot.toJson());
});
```

- [x] **Step 2: 运行确认失败**

Run: `flutter test test/domain/fold_test.dart`
Expected: FAIL。

- [x] **Step 3: 实现**

`apply` 是纯函数：`RawCaptured` 按 id 存；`Parsed` 仅当 `parserVersion` 高于已有值时替换；其余子类按到达顺序追加进 `decisions`（`AccountMerged` 也进 decisions，由派生层处理重映射）；`ImportBatchRecorded` 追加进 `batches`。`fold` 用 `fold<Evidence>` 逐条调用 `apply`。

- [x] **Step 4: 运行确认通过**

Run: `flutter test test/domain/fold_test.dart`
Expected: 3 tests pass.

- [x] **Step 5: 提交**

```bash
git add lib/domain test/domain/fold_test.dart
git commit -m "feat(domain): 证据折叠 fold 与增量 apply 等价"
```

---

### Task 5: 派生骨架

**Files:**
- Create: `lib/domain/model/ledger_view.dart`、`lib/domain/derive.dart`
- Test: `test/domain/derive_test.dart`

**Interfaces:**
- Consumes: `Evidence`、`TxnDraft`。
- Produces:
  - `final class Account { final String id; final String displayName; final AccountType type; final bool claimed; final int openingBalanceCents; final bool countsAsAsset; }`
  - `final class Txn { final String id; final String accountId; final DateTime occurredAt; final int amountCents; final Direction direction; final String counterparty; final String? externalId; final TxnStatus status; final FlowKind flow; final Set<TxnSource> sources; final String? groupId; }`
  - `enum TxnSource { csv, sms, notify, manual }`、`enum FlowKind { income, expense, transfer, investmentIn, investmentOut, yieldIncome, adjustment }`
  - `final class TransferGroup { final String id; final List<String> txnIds; final double confidence; }`
  - `final class PendingItem { final PendingKind kind; final String? txnId; final String message; }`（`enum PendingKind { transferCandidate, parseIssue, unclaimedAccount, unparsedRaw }`）
  - `final class Gap { final String accountId; final DateTime day; final GapKind kind; final String message; }`（`enum GapKind { noData, balanceMismatch }`)
  - `final class LedgerView { final List<Account> accounts; final List<Txn> txns; final List<TransferGroup> groups; final List<PendingItem> pending; final List<Gap> gaps; final Map<String, int> balancesCents; final Map<String, int> netInvestedCents; int incomeCents(DateTime month); int expenseCents(DateTime month); }`
  - `final class DerivationConfig { const DerivationConfig({Duration mergeWindow = const Duration(minutes: 10), Duration pairWindow = const Duration(minutes: 10), Duration repayWindow = const Duration(hours: 2), double autoThreshold = 0.8, double pendingThreshold = 0.5}); }`
  - `LedgerView derive(Evidence evidence, [DerivationConfig config = const DerivationConfig()])`

- [x] **Step 1: 写失败测试**

```dart
test('一个 Parsed 产出一笔流水与一个待认领账户', () {
  final view = derive(evidenceWith(drafts: [draft(account: '微信零钱', amount: 1200)]));
  expect(view.txns.single.amountCents, 1200);
  expect(view.accounts.single.claimed, isFalse);
  expect(view.accounts.single.countsAsAsset, isFalse);
  expect(view.pending.where((p) => p.kind == PendingKind.unclaimedAccount), hasLength(1));
});

test('收支只统计 flow=income/expense', () {
  final view = derive(evidenceWith(drafts: [
    draft(amount: 1200, direction: Direction.outflow),
    draft(amount: 500, direction: Direction.inflow),
    draft(amount: 999, direction: Direction.outflow, hint: FlowHint.transfer),
  ]));
  expect(view.expenseCents(DateTime(2026, 11)), 1200);
  expect(view.incomeCents(DateTime(2026, 11)), 500);
});

test('派生与证据顺序无关', () {
  final ops = generateOps(seed: 3, count: 60);
  final a = derive(fold(ops));
  final b = derive(fold(ops.reversed));
  expect(b.txns.map((t) => t.id).toList(), a.txns.map((t) => t.id).toList());
});
```

- [x] **Step 2: 运行确认失败**

Run: `flutter test test/domain/derive_test.dart`
Expected: FAIL。

- [x] **Step 3: 实现**

`derive` 顺序：账户归并（含 `AccountMerged` 重映射）→ 流水生成 → 合并/配对/分类（后续任务接入，本步先返回空实现）→ 余额 → 待处理 → 缺口。流水 id 用 `'txn:${rawId}:${rowIndex}'` 保证跨重算稳定；账户 id 用 `'acct:' + accountHint` 的稳定哈希。所有输出列表按 `(occurredAt, id)` 排序。

- [x] **Step 4: 运行确认通过**

Run: `flutter test test/domain/derive_test.dart`
Expected: 3 tests pass.

- [x] **Step 5: 提交**

```bash
git add lib/domain test/domain/derive_test.dart
git commit -m "feat(domain): 派生骨架与稳定 id"
```

---

### Task 6: 去重与多来源合并

**Files:**
- Create: `lib/domain/rules/dedupe.dart`
- Modify: `lib/domain/derive.dart`（在流水生成后接入）
- Test: `test/domain/dedupe_test.dart`

**Interfaces:**
- Produces: `final class MergeOutcome { final List<Txn> txns; }`、`MergeOutcome mergeTxns(List<Txn> txns, {Duration window = const Duration(minutes: 10)})`

- [x] **Step 1: 写失败测试**

```dart
test('通知与账单同笔合并，账单为准', () {
  final merged = mergeTxns([
    txn(id: 'n1', account: '微信零钱', amount: 1200, at: DateTime(2026, 11, 5, 12, 0),
        source: TxnSource.notify, externalId: null, counterparty: null),
    txn(id: 'c1', account: '微信零钱', amount: 1200, at: DateTime(2026, 11, 5, 12, 3),
        source: TxnSource.csv, externalId: '4200001234', counterparty: '便利店'),
  ]);
  expect(merged.txns, hasLength(1));
  expect(merged.txns.single.id, 'c1');
  expect(merged.txns.single.externalId, '4200001234');
  expect(merged.txns.single.sources, {TxnSource.csv, TxnSource.notify});
});

test('金额不同不合并', () { … expect(merged.txns, hasLength(2)); });
test('同一笔但时间超出窗口不合并', () { … hasLength(2); });
test('不同账户不合并', () { … hasLength(2); });
test('方向相反不合并', () { … hasLength(2); });
```

- [x] **Step 2: 运行确认失败**

Run: `flutter test test/domain/dedupe_test.dart`
Expected: FAIL。

- [x] **Step 3: 实现**

按 `(accountId, direction, amountCents)` 建索引，桶内按时间排序后做双指针扫描；窗口内候选按来源优先级 `csv > sms > notify > manual` 选主，主记录 id 不变，`sources` 取并集，`externalId`/`counterparty` 取非空且优先级更高者。单桶内多对多时按时间最近配对，配不上的保留。

- [x] **Step 4: 运行确认通过**

Run: `flutter test test/domain/dedupe_test.dart`
Expected: 5 tests pass.

- [x] **Step 5: 提交**

```bash
git add lib/domain test/domain/dedupe_test.dart
git commit -m "feat(domain): 同笔合并与来源优先级"
```

---

### Task 7: 转账配对

**Files:**
- Create: `lib/domain/rules/pairing.dart`
- Modify: `lib/domain/derive.dart`
- Test: `test/domain/pairing_test.dart`

**Interfaces:**
- Produces: `final class PairingResult { final List<TransferGroup> groups; final List<PendingItem> pending; }`、`PairingResult pairTransfers(List<Txn> txns, DerivationConfig config)`

- [x] **Step 1: 写失败测试**

```dart
test('同额反向、十分钟内、唯一候选：自动配对并剔除收支', () {
  final r = pairTransfers([
    txn(account: '微信零钱', direction: outflow, amount: 10000, at: t0),
    txn(account: '招商银行储蓄卡(1234)', direction: inflow, amount: 10000, at: t0.add(const Duration(minutes: 2))),
  ], const DerivationConfig());
  expect(r.groups, hasLength(1));
  expect(r.groups.single.confidence, greaterThanOrEqualTo(0.8));
  expect(r.pending, isEmpty);
});

test('同额但两个候选：不自动配对，转待确认', () {
  final r = pairTransfers([outflow100, inflow100a, inflow100b], …);
  expect(r.groups, isEmpty);
  expect(r.pending.where((p) => p.kind == PendingKind.transferCandidate), isNotEmpty);
});

test('同一天同额的两笔独立消费不配对', () {
  // 两个不同银行账户各 12 元支出，方向相同
  expect(r.groups, isEmpty);
});

test('还款类放宽到两小时', () {
  final r = pairTransfers([花呗还款 out, 银行 in 差 90 分钟], config);
  expect(r.groups, hasLength(1));
  expect(r.groups.single.txnIds, hasLength(2));
});

test('组不变量：组内必须金额相等、方向相反、至少两条', () {
  for (final g in r.groups) { /* 断言三个条件 */ }
});
```

- [x] **Step 2: 运行确认失败**

Run: `flutter test test/domain/pairing_test.dart`
Expected: FAIL。

- [x] **Step 3: 实现**

按 `(amountCents)` 建桶，桶内按时间排序，反向方向两两评分：
`0.5`（金额相等）+ `0.2`（时间窗内接近度，线性衰减）+ `0.2`（任一侧描述含关键词：提现/转入/还款/充值/余额宝/零钱通/申购/赎回）+ `0.1`（候选唯一）。
≥ `autoThreshold` 且候选唯一 → 成组；`pendingThreshold…autoThreshold` → 待确认；候选不唯一一律待确认，**不猜**。组 id 用组内最小 txn id。

- [x] **Step 4: 运行确认通过**

Run: `flutter test test/domain/pairing_test.dart`
Expected: 5 tests pass.

- [x] **Step 5: 提交**

```bash
git add lib/domain test/domain/pairing_test.dart
git commit -m "feat(domain): 转账配对评分与待确认"
```

---

### Task 8: 理财分类

**Files:**
- Create: `lib/domain/rules/classify.dart`
- Modify: `lib/domain/derive.dart`
- Test: `test/domain/classify_test.dart`

**Interfaces:**
- Produces: `FlowKind classify(Txn txn)`、`bool isInvestmentHint(String accountHint)`

- [x] **Step 1: 写失败测试**

```dart
test('余额转余额宝是转账不是支出', () {
  expect(classify(txn(account: '支付宝余额', desc: '余额宝-单笔转入', direction: outflow)),
      FlowKind.transfer);
});
test('余额宝收益是收入', () {
  expect(classify(txn(account: '余额宝', desc: '余额宝-收益发放', direction: inflow)),
      FlowKind.yieldIncome);
});
test('余额宝申购基金是投资转出', () {
  expect(classify(txn(account: '余额宝', desc: '基金申购', direction: outflow)),
      FlowKind.investmentOut);
});
test('基金赎回回卡是投资转入', () {
  expect(classify(txn(account: '招商银行储蓄卡(1234)', desc: '基金赎回', direction: inflow)),
      FlowKind.investmentIn);
});
test('理财相关流水一律不计入消费', () {
  final view = derive(evidenceWith(drafts: [申购1000, 收益3, 转入2000]));
  expect(view.expenseCents(DateTime(2026, 11)), 0);
  expect(view.incomeCents(DateTime(2026, 11)), 3);
  expect(view.netInvestedCents['acct:余额宝'], 1000);
});
```

- [x] **Step 2: 运行确认失败**

Run: `flutter test test/domain/classify_test.dart`
Expected: FAIL。

- [x] **Step 3: 实现**

按关键词表（余额宝、零钱通、理财通、基金、申购、赎回、定期、黄金、收益、转入、提现、还款、充值）判定，顺序：`yieldIncome` → `investmentIn/Out` → `transfer` → `income/expense`。`netInvestedCents` 只累加 `investmentIn/Out`。

- [x] **Step 4: 运行确认通过**

Run: `flutter test test/domain/classify_test.dart`
Expected: 5 tests pass.

- [x] **Step 5: 提交**

```bash
git add lib/domain test/domain/classify_test.dart
git commit -m "feat(domain): 理财流水分类与净投入口径"
```

---

### Task 9: 微信账单 CSV 解析

**Files:**
- Create: `lib/domain/parser/wechat_csv.dart`、`test/fixtures/wechat_sample.csv`
- Test: `test/domain/wechat_csv_test.dart`

**Interfaces:**
- Consumes: `TxnDraft`、`ParseIssue`、`Money.tryParse`。
- Produces: `final class CsvParseResult { final List<TxnDraft> drafts; final List<ParseIssue> issues; final List<String> headerColumns; }`、`CsvParseResult parseWechatCsv(String text)`

- [x] **Step 1: 造 fixture**

`test/fixtures/wechat_sample.csv`（UTF-8 with BOM）：10 行前置说明 + 表头
`交易时间,交易类型,交易对方,商品,收/支,金额(元),支付方式,当前状态,交易单号,商户单号,备注` + 4 条数据，覆盖：正常支出（`零钱`）、银行卡支出、收入、`已全额退款`，另加一行金额为 `--` 的坏行。

- [x] **Step 2: 写失败测试**

```dart
test('跳过前言并定位表头', () {
  final r = parseWechatCsv(bomText);
  expect(r.drafts, hasLength(3));
  expect(r.issues, hasLength(1));
  expect(r.drafts.first.accountHint, '零钱');
  expect(r.drafts.first.externalId, '4200001234567890');
});
test('退款行保留为证据而不是被丢弃', () {
  expect(r.drafts.any((d) => d.status == TxnStatus.refunded), isTrue);
});
test('单行坏数据不拖垮整份文件', () {
  expect(r.issues.single.rowIndex, isNonNegative);
  expect(r.issues.single.field, '金额(元)');
});
```

- [x] **Step 3: 运行确认失败**

Run: `flutter test test/domain/wechat_csv_test.dart`
Expected: FAIL。

- [x] **Step 4: 实现**

按行扫描找到首个以 `交易时间` 开头且含 `交易单号` 的行作为表头（不依赖固定行号）；列名映射常量写在文件顶部；`收/支` 为 `收入` → inflow、`支出` → outflow、`/` 或空 → 产出 issue（`FlowHint.transfer` 留给支付宝的「不计收支」）；`支付方式` 作为 `accountHint`。

- [x] **Step 5: 运行确认通过并提交**

Run: `flutter test test/domain/wechat_csv_test.dart` → 3 pass

```bash
git add lib/domain/parser/wechat_csv.dart test/fixtures/wechat_sample.csv test/domain/wechat_csv_test.dart
git commit -m "feat(parser): 微信账单 csv 解析"
```

---

### Task 10: 支付宝账单 CSV 解析（GBK）

**Files:**
- Create: `lib/domain/parser/alipay_csv.dart`、`lib/infra/text/text_decoder.dart`、`test/fixtures/alipay_gbk.csv`
- Test: `test/domain/alipay_csv_test.dart`、`test/infra/text_decoder_test.dart`

**Interfaces:**
- Consumes: `parseWechatCsv` 的 `CsvParseResult` 结构。
- Produces: `CsvParseResult parseAlipayCsv(String text)`、`String decodeCsvBytes(List<int> bytes)`

- [x] **Step 1: 造 GBK fixture**

```bash
printf '%s\n' '支付宝交易记录明细查询' '账号:[xxx]' '起始日期:[2026-10-01 00:00:00]' \
  '交易时间,交易分类,交易对方,对方账号,商品说明,收/支,金额,收/付款方式,交易状态,交易订单号,商家订单号,备注' \
  '2026-11-05 12:00:00,餐饮美食,某便利店,,商品,支出,12.00,余额宝,交易成功,2026110522001,,' \
  '2026-11-05 12:30:00,投资理财,余额宝,,余额宝-单笔转入,不计收支,1000.00,账户余额,交易成功,2026110522002,,' \
  | iconv -f utf-8 -t gbk > test/fixtures/alipay_gbk.csv
```

- [x] **Step 2: 写失败测试**

```dart
test('GBK 字节解码', () {
  final text = decodeCsvBytes(File('test/fixtures/alipay_gbk.csv').readAsBytesSync());
  expect(text, contains('不计收支'));
});
test('不计收支映射为转账提示而不是报错', () {
  final r = parseAlipayCsv(text);
  expect(r.drafts[1].flowHint, FlowHint.transfer);
  expect(r.drafts[1].accountHint, '账户余额');
  expect(r.issues, isEmpty);
});
test('余额宝作为账户提示', () {
  expect(r.drafts[0].accountHint, '余额宝');
  expect(r.drafts[0].externalId, '2026110522001');
});
```

- [x] **Step 3: 运行确认失败**

Run: `flutter test test/infra/text_decoder_test.dart test/domain/alipay_csv_test.dart`
Expected: FAIL。

- [x] **Step 4: 实现**

`decodeCsvBytes`：有 UTF-8 BOM 去 BOM 解 UTF-8；能按 UTF-8 严格解码就用 UTF-8；否则用 `GbkCodec().decode`。解析器表头锚点 `交易时间` + `交易订单号`，逻辑与微信共用一份私有 `_parseCsvRows`（同一函数里参数化列名，**不做通用配置引擎**）。

- [x] **Step 5: 运行确认通过并提交**

Run: `flutter test test/infra/text_decoder_test.dart test/domain/alipay_csv_test.dart` → 3 pass

```bash
git add lib/domain/parser/alipay_csv.dart lib/infra/text/text_decoder.dart test/ test/fixtures/alipay_gbk.csv
git commit -m "feat(parser): 支付宝账单 csv 解析与 gbk 解码"
```

---

### Task 11: 支付通知解析

**Files:**
- Create: `lib/domain/parser/notify.dart`
- Test: `test/domain/notify_test.dart`

**Interfaces:**
- Produces: `CsvParseResult parseNotify(CaptureKind kind, String payload)`

- [x] **Step 1: 写失败测试**

```dart
test('微信支付凭证：付款', () {
  final r = parseNotify(CaptureKind.wechatNotify,
      '微信支付凭证 付款金额 ¥12.00 收款方 便利店 支付方式 零钱');
  expect(r.drafts.single.amountCents, 1200);
  expect(r.drafts.single.direction, Direction.outflow);
  expect(r.drafts.single.accountHint, '零钱');
  expect(r.drafts.single.counterparty, '便利店');
});
test('微信收款到账是流入', () {
  final r = parseNotify(CaptureKind.wechatNotify, '微信支付 收款到账 ¥5.00 付款方 张三');
  expect(r.drafts.single.direction, Direction.inflow);
});
test('无法识别的通知产出 issue 而不是崩溃', () {
  final r = parseNotify(CaptureKind.alipayNotify, '你的快递已到驿站');
  expect(r.drafts, isEmpty);
  expect(r.issues.single.message, contains('未识别'));
});
```

- [x] **Step 2: 运行确认失败**

Run: `flutter test test/domain/notify_test.dart`
Expected: FAIL。

- [x] **Step 3: 实现**

按 `¥`/`元` 后的数字取金额（复用 `Money.tryParse`），按关键词（付款/支付/消费 vs 收款/到账/退款）定方向，`支付方式`/`付款方式` 后取账户；所有提取都容忍多余空格与换行。识别失败一律 issue，不猜。

- [x] **Step 4: 运行确认通过并提交**

Run: `flutter test test/domain/notify_test.dart` → 3 pass

```bash
git add lib/domain/parser/notify.dart test/domain/notify_test.dart
git commit -m "feat(parser): 微信/支付宝支付通知解析"
```

---

### Task 12: 银行短信解析

**Files:**
- Create: `lib/domain/parser/sms.dart`
- Test: `test/domain/sms_test.dart`

**Interfaces:**
- Consumes: `RawCaptured.recordedAt`（年份推断的唯一依据）。
- Produces: `CsvParseResult parseBankSms(String payload, {required DateTime recordedAt})`，产出的 `TxnDraft.accountHint` 形如 `招商银行储蓄卡(1234)`，余额写入 `TxnDraft.description` 之外的旁路：`parseBankSms` 同时返回 `int? balanceCents`（放在 `CsvParseResult.balanceCents`）。

- [x] **Step 1: 写失败测试**

```dart
test('支出短信', () {
  final r = parseBankSms('【招商银行】您账户1234于11月06日12:30向某某支付12.00元，余额1,234.56元。',
      recordedAt: DateTime(2026, 11, 6, 12, 31));
  expect(r.drafts.single.amountCents, 1200);
  expect(r.drafts.single.direction, Direction.outflow);
  expect(r.drafts.single.accountHint, '招商银行储蓄卡(1234)');
  expect(r.balanceCents, 123456);
});
test('跨年：1 月收到 12 月 31 日的短信归上一年', () {
  final r = parseBankSms('【招商银行】您账户1234于12月31日23:10消费8.00元，余额100.00元。',
      recordedAt: DateTime(2026, 1, 1, 0, 5));
  expect(r.drafts.single.occurredAt.year, 2025);
});
test('非银行短信不解析', () {
  final r = parseBankSms('【验证码】您的验证码是 123456', recordedAt: DateTime(2026, 11, 6));
  expect(r.drafts, isEmpty);
});
```

- [x] **Step 2: 运行确认失败**

Run: `flutter test test/domain/sms_test.dart`
Expected: FAIL。

- [x] **Step 3: 实现**

匹配 `【<银行名>】`、`账户(\d{4})`、`MM月DD日HH:mm`、金额、可选 `余额…元`。年份：先填 `recordedAt.year`，若推得时间晚于 `recordedAt` 超过 1 天则回退一年。银行名 → 账户类型映射表写在文件内（招行/工行/建行/中行/农行/交行 + `other`）。

- [x] **Step 4: 运行确认通过并提交**

Run: `flutter test test/domain/sms_test.dart` → 3 pass

```bash
git add lib/domain/parser/sms.dart test/domain/sms_test.dart
git commit -m "feat(parser): 银行短信解析与跨年年份推断"
```

---

### Task 13: 单写者会话与内存仓储

**Files:**
- Create: `lib/ports/ledger_store.dart`、`lib/application/session/ledger_session.dart`、`lib/infra/store/memory_store.dart`
- Test: `test/application/ledger_session_test.dart`

**Interfaces:**
- Consumes: `Op`、`Evidence`、`derive`、`Clock`、`IdGen`。
- Produces:
  - `final class AppendOutcome { final int version; final List<String> opIds; }`
  - `sealed class AppendResult`，`AppendAccepted(AppendOutcome outcome)` / `AppendRejected(int currentVersion)`
  - `abstract interface class LedgerStore { Future<int> version(); Future<List<Op>> readAll(); Future<AppendResult> append(List<Op> ops, {required int base}); }`
  - `final class LedgerSession { LedgerSession({required LedgerStore store, required Clock clock, required IdGen idGen, required String deviceId, DerivationConfig config}); Evidence get evidence; LedgerView get view; Future<T> run<T>(Future<T> Function(LedgerTx tx) body); }`
  - `final class LedgerTx { Evidence get evidence; LedgerView get view; void append(Op Function(String id, DateTime now) build); int get base; }`

- [x] **Step 1: 写失败测试**

```dart
test('并发写入串行化，不丢更新', () async {
  final s = session();
  await Future.wait([
    s.run((tx) async { tx.append((id, now) => raw(id, now, 'A')); }),
    s.run((tx) async { tx.append((id, now) => raw(id, now, 'B')); }),
  ]);
  expect((await store.readAll()), hasLength(2));
});

test('版本过期返回拒绝，用例可重试一次', () async {
  final s = session();
  await s.run((tx) async { tx.append((id, now) => raw(id, now, 'A')); });
  final stale = await store.append([raw('x', DateTime(2026), 'C')], base: 0);
  expect(stale, isA<AppendRejected>());
});

test('投递失败时整批不写入', () async {
  final store = MemoryStore(failOn: (ops) => ops.length > 1);
  await expectLater(session(store: store).run((tx) async {
    tx.append((id, now) => raw(id, now, 'A'));
    tx.append((id, now) => raw(id, now, 'B'));
  }), throwsA(isA<StoreFailure>()));
  expect(await store.readAll(), isEmpty);
});
```

- [x] **Step 2: 运行确认失败**

Run: `flutter test test/application/ledger_session_test.dart`
Expected: FAIL。

- [x] **Step 3: 实现**

`run` 用一个 `Future` 链做互斥（`_tail = _tail.then(...)`），进入时记 `base = await store.version()`，`body` 执行完把收集到的 op 一次性 `append`；被拒则重跑 `body` 一次，再拒则抛 `AppendRejected`。成功后重新 `fold` 并 `derive`。`tx.append` 接收构造闭包，id 用 `idGen`、时间用 `clock`，保证 Op 的 id 与时间都由注入产生。

- [x] **Step 4: 运行确认通过并提交**

Run: `flutter test test/application/ledger_session_test.dart` → 3 pass

```bash
git add lib/ports lib/application lib/infra/store test/application
git commit -m "feat(app): 单写者会话与内存仓储"
```

---

### Task 14: 导入用例

**Files:**
- Create: `lib/application/usecases/import_bill.dart`、`lib/application/views/import_report.dart`、`lib/domain/parser/registry.dart`
- Test: `test/application/import_bill_test.dart`

**Interfaces:**
- Consumes: `LedgerSession`、`decodeCsvBytes`、`parseWechatCsv` / `parseAlipayCsv`。
- Produces:
  - `enum BillSource { wechatCsv, alipayCsv }`
  - `final class ImportReport { final String batchId; final int rows; final int newTxns; final int merged; final int issues; final List<ParseIssue> issueList; final bool rejected; final String? rejectionReason; final bool formatUnverified; }`
  - `final class ImportBillUseCase { ImportBillUseCase({required LedgerSession session, bool firstRun = false}); Future<ImportReport> call({required List<int> bytes, required BillSource source, required DateTime rangeStart, required DateTime rangeEnd}); }`

- [x] **Step 1: 写失败测试**

```dart
test('同一份账单导入两次不产生重复', () async {
  final r1 = await useCase(bytes: wechatFixture, source: BillSource.wechatCsv, …);
  final r2 = await useCase(bytes: wechatFixture, source: BillSource.wechatCsv, …);
  expect(r1.newTxns, 3);
  expect(r2.newTxns, 0);
  expect(r2.merged, 3);
  expect(session.view.txns, hasLength(3));
});

test('坏行超阈值整批拒绝，但批次被记录', () async {
  // fixture：4 行数据里 2 行金额坏掉，>20%
  final r = await useCase(bytes: badFixture, …);
  expect(r.rejected, isTrue);
  expect(r.newTxns, 0);
  final batch = session.evidence.batches.single;
  expect(batch.rejectedReason, contains('坏行'));
});

test('首次回填按绝对条数判定阈值', () async {
  // 300 行里 21 行坏 → 首次回填被拒；同样比例在日常导入下也超 20%，两者都拒
  // 30 行里 4 行坏 → 日常导入接受（13%），首次回填接受（4 < 20）
  expect((await firstRunUseCase(bytes: thirtyRowFixture)).rejected, isFalse);
});

test('格式不匹配时报出列名差异且不写入流水', () async {
  final r = await useCase(bytes: wrongHeaderFixture, …);
  expect(r.formatUnverified, isTrue);
  expect(r.rejectionReason, contains('交易单号'));
  expect(session.view.txns, isEmpty);
});
```

- [x] **Step 2: 运行确认失败**

Run: `flutter test test/application/import_bill_test.dart`
Expected: FAIL。

- [x] **Step 3: 实现**

流程：解码 → 表头校验（缺列即返回 rejected，`rejectionReason` 内含缺失列名）→ 解析 → 阈值判定（`firstRun` 用 20 条绝对数，否则 20%）→ `session.run` 内追加 `RawCaptured`（`payload` 只存文件哈希与行数，不存全文）、`Parsed`、`ImportBatchRecorded` → 报告取提交后的实际结果（对比提交前后的 `view.txns.length` 与 `sources` 变化）。

- [x] **Step 4: 运行确认通过并提交**

Run: `flutter test test/application/import_bill_test.dart` → 4 pass

```bash
git add lib/application lib/domain/parser/registry.dart test/application/import_bill_test.dart
git commit -m "feat(app): 账单导入用例与阈值判定"
```

---

### Task 15: 漏笔与余额差

**Files:**
- Create: `lib/domain/rules/gap.dart`
- Modify: `lib/domain/derive.dart`
- Test: `test/domain/gap_test.dart`

**Interfaces:**
- Produces: `List<Gap> detectGaps({required List<Txn> txns, required List<Account> accounts, required Map<String, int> lastSmsBalance, required DateTime rangeStart, required DateTime rangeEnd, required Set<String> parsedRawIds, required List<String> allRawIds})`

- [x] **Step 1: 写失败测试**

```dart
test('未解析的原文进入待处理', () {
  final view = derive(evidenceWithUnparsedRaw('r1'));
  expect(view.pending.any((p) => p.kind == PendingKind.unparsedRaw), isTrue);
});
test('余额与短信不一致产出 balanceMismatch', () {
  final view = derive(evidence(balance: 10000), smsBalance: 9000);
  expect(view.gaps.single.kind, GapKind.balanceMismatch);
});
test('账单覆盖区间内整天无流水产出 noData', () {
  final view = derive(evidenceWithGapDay(DateTime(2026, 11, 3)));
  expect(view.gaps.any((g) => g.kind == GapKind.noData && g.day.day == 3), isTrue);
});
```

- [x] **Step 2: 运行确认失败**

Run: `flutter test test/domain/gap_test.dart`
Expected: FAIL。

- [x] **Step 3: 实现**

三类判定写成分函数；`noData` 只在「已有导入批次覆盖该日」且「该日无任何流水」时产出，避免把没数据的日子全报出来。

- [x] **Step 4: 运行确认通过并提交**

Run: `flutter test test/domain/gap_test.dart` → 3 pass

```bash
git add lib/domain test/domain/gap_test.dart
git commit -m "feat(domain): 漏笔与余额差检测"
```

---

### Task 16: CLI 验收

**Files:**
- Create: `bin/ledger.dart`
- Test: `test/cli/ledger_cli_test.dart`

**Interfaces:**
- Consumes: `ImportBillUseCase`、`LedgerSession`、`MemoryStore`。
- Produces: `dart run bin/ledger.dart import <file> --source wechat\|alipay --start <yyyy-MM-dd> --end <yyyy-MM-dd>` 与 `dart run bin/ledger.dart summary`。

- [x] **Step 1: 写失败测试**

```dart
test('import 后 summary 输出金额', () async {
  final out = await runCli(['import', 'test/fixtures/wechat_sample.csv',
      '--source', 'wechat', '--start', '2026-10-01', '--end', '2026-11-30']);
  expect(out, contains('新增 3'));
  final s = await runCli(['summary']);
  expect(s, contains('支出'));
});
```

- [x] **Step 2: 运行确认失败**

Run: `flutter test test/cli/ledger_cli_test.dart`
Expected: FAIL。

- [x] **Step 3: 实现**

`bin/ledger.dart` 只做参数解析、装配（`MemoryStore` + 系统时钟 + UUIDv7 生成器）、调用用例、打印中文报告。金额用 `Money.toString()`。M1 的存储是进程内的，CLI 单次调用只跑 `import` 一条命令即打印完整报告；`summary` 用于测试内注入共享 store 的场景，CLI 直接调用时提示「M2 接入持久化后可用」。

- [x] **Step 4: 运行确认通过并全量回归**

Run: `flutter test`
Expected: 全部通过（含 boundary）。

- [x] **Step 5: 提交**

```bash
git add bin test/cli
git commit -m "feat(cli): 导入与摘要的命令行验收入口"
```

---

### Task 17: 解析失败诊断包

**Files:**
- Create: `lib/domain/rules/mask.dart`、`lib/application/diagnostics/diagnostic_bundle.dart`、`test/fixtures/wechat_bad_row.csv`
- Modify: `lib/domain/parser/csv_result.dart`（`ParseFormatException` 带实际表头）、`lib/domain/parser/wechat_csv.dart`、`lib/domain/parser/alipay_csv.dart`、`lib/application/views/import_report.dart`、`lib/application/usecases/import_bill.dart`、`lib/application/session/ledger_session.dart`、`bin/ledger.dart`
- Test: `test/domain/mask_test.dart`、`test/application/diagnostics_test.dart`、`test/cli/ledger_cli_test.dart`

**Interfaces:**
- Consumes: `ParseIssue`、`ParseFormatException`、`CsvParseResult`、`ImportBillUseCase`。
- Produces:
  - `String maskDigits(String text)`：连续 ≥ 6 位数字保留后 4 位，其余打 `*`。
  - `String maskSecrets(String text)`：先把 `验证码|动态码|校验码` 后 4–8 位数字整段打码，再套 `maskDigits`。
  - `String maskCsvLine(String line, List<String> header)`：先 `maskSecrets`，再按表头把 `交易对方`、`对方账号`、`付款方`、`收款方`、`备注` 五列的单元格裁成「首字 + 若干个 `*`」；表头为空时只做 `maskSecrets`。
  - `ParseFormatException` 增加 `final List<String> actualColumns`（默认 `const []`），两个解析器抛异常时传入已切出的表头。
  - `const diagnosticFormatVersion = 'diag-1'`
  - `final class DiagnosticSample { const DiagnosticSample({required int rowIndex, required String text}); Map<String, Object?> toJson(); }`
  - `final class DiagnosticBundle { final String format; final DateTime generatedAt; final String batchId; final String source; final int parserVersion; final String? fileName; final String fileSha256; final int fileBytes; final int rows; final int badRows; final bool rejected; final String? rejectionReason; final bool formatUnverified; final List<String> missingColumns; final List<String> seenColumns; final List<DiagnosticSample> samples; final int samplesOmitted; Map<String, Object?> toJson(); String toPrettyJson(); }`
  - `DiagnosticBundle? buildParseFailureBundle({required String text, required BillSource source, required String batchId, required DateTime generatedAt, required String fileSha256, required int fileBytes, required String? fileName, required int rows, required List<ParseIssue> issues, required bool rejected, required String? rejectionReason, required bool formatUnverified, List<String> missingColumns = const [], List<String> seenColumns = const []})`：`issues` 为空且未拒绝时返回 `null`。
  - `ImportReport.diagnostics`（`DiagnosticBundle?`）；`ImportBillUseCase.call` 增加 `String? fileName`。
  - `LedgerSession.now`（`DateTime get now => _clock.now()`），诊断包时间戳只能从注入的 Clock 来。

- [x] **Step 1: 造坏行 fixture 并写 mask 失败测试**

`test/fixtures/wechat_bad_row.csv`：10 行前言 + 第 11 行表头（列名同 `wechat_sample.csv`）+ 第 12–16 行五条数据，不留空行。前四行正常；第 16 行金额为 `--`（坏行），`交易对方` 为 `张三`，`支付方式` 为 `招商银行储蓄卡(6222021234567890123)`（19 位），`备注` 为 `验证码123456`。坏行固定在第 16 行，比例为 1/5 = 20%，不超过日常阈值，因此走「接受但带 issue」这条路径，而不是整批拒绝。

```dart
test('卡号只留后四位', () {
  expect(maskDigits('账号6222021234567890123'), '账号${'*' * 15}0123');
});

test('验证码整段打码，不保留后四位', () {
  expect(maskSecrets('验证码123456，5分钟内有效'), '验证码******，5分钟内有效');
});

test('按列遮蔽对方姓名与卡号，金额与时间保留', () {
  const header = ['交易时间','交易类型','交易对方','商品','收/支','金额(元)','支付方式','当前状态','交易单号','商户单号','备注'];
  final masked = maskCsvLine(
      '2026-11-05 12:00:00,转账,张三,借款,收入,200.00,招商银行储蓄卡(6222021234567890123),已收款,4200001234567892,,', header);
  expect(masked, contains('张*'));
  expect(masked, contains('200.00'));
  expect(masked, isNot(contains('6222021234567890123')));
  expect(masked, isNot(contains('4200001234567892')));
});
```

- [x] **Step 2: 运行确认失败，然后实现 mask**

Run: `flutter test test/domain/mask_test.dart`
Expected: FAIL，`maskDigits isn't defined`。

实现顺序固定为「先整段打码验证码 → 再按列遮蔽 → 最后 `maskDigits`」，保证单元格遮蔽不会把已经打码的 `*` 又切碎。`maskDigits` 用 `RegExp(r'\d{6,}')` + `replaceAllMapped`，全程字符串拼接，不引入依赖。完成后 `flutter test test/domain/mask_test.dart` → 3 pass。

- [x] **Step 3: 写诊断包与用例接入的失败测试**

```dart
test('坏行原文进包，卡号与验证码已遮蔽', () {
  final bundle = buildParseFailureBundle(
    text: File('test/fixtures/wechat_bad_row.csv').readAsStringSync(),
    source: BillSource.wechatCsv,
    batchId: 'batch:x',
    generatedAt: DateTime(2026, 11, 6, 13),
    fileSha256: 'deadbeef',
    fileBytes: 256,
    fileName: 'wechat_bad_row.csv',
    rows: 5,
    issues: const [ParseIssue(rowIndex: 16, field: '金额(元)', message: '金额无法解析')],
    rejected: false,
    rejectionReason: null,
    formatUnverified: false,
    seenColumns: const ['交易时间', '交易对方', '金额(元)', '支付方式'],
  )!;
  final json = bundle.toPrettyJson();
  expect(bundle.format, 'diag-1');
  expect(bundle.samples.single.rowIndex, 16);
  expect(json, contains('2026-11-05'));                  // 时间留着才定位得到那一行
  expect(json, isNot(contains('6222021234567890123')));
  expect(json, isNot(contains('123456')));
});

test('坏行超过 5 条只带前 5 条并计数', () {
  final issues = [for (var i = 1; i <= 7; i++) ParseIssue(rowIndex: i, field: '金额(元)', message: '坏')];
  final b = buildParseFailureBundle(text: 'a\nb\nc\nd\ne\nf\ng\n', issues: issues, …)!;
  expect(b.samples, hasLength(5));
  expect(b.samplesOmitted, 2);
});

test('格式漂移时报告带诊断包，含实际表头与缺失列', () async {
  final r = await useCase(bytes: wrongHeaderFixture, …);
  expect(r.diagnostics, isNotNull);
  expect(r.diagnostics!.missingColumns, contains('交易单号'));
  expect(r.diagnostics!.seenColumns, isNotEmpty);
  expect(r.diagnostics!.formatUnverified, isTrue);
});

test('干净导入不产出诊断包', () async {
  final r = await useCase(bytes: wechatFixture, …);
  expect(r.diagnostics, isNull);
});
```

- [x] **Step 4: 运行确认失败，然后实现诊断包并接入导入用例**

Run: `flutter test test/application/diagnostics_test.dart`
Expected: FAIL，`buildParseFailureBundle isn't defined`。

装配规则（`buildParseFailureBundle` 内，纯函数）：按 `ParseIssue.rowIndex`（1-based 文件行）取原文行，同一行多个 issue 只取一次；按行号升序取前 5 条，每行 `maskCsvLine` 后截到 200 字符；`samplesOmitted = 行数 - samples.length`。`toJson` 里 `format` 固定 `diag-1`，时间输出 ISO8601，`fileSha256` 由调用方传入。

`ImportBillUseCase.call` 流程改为：`pubspec.yaml` 已有 `crypto`，且 `call` 里已经算过一次 `sha256` 摘要，直接复用这个 `digest`，不重复计算；`fileName` 只保留文件名（CLI 传 `File(path).uri.pathSegments.last`，**不传完整路径**）；表头不匹配（`formatUnverified`）、坏行超阈值、有坏行但被接受，这三种情况都把 `text` 与 `issues` 交给 `buildParseFailureBundle`，结果塞进 `ImportReport.diagnostics`；没有坏行且未拒绝时为 `null`。

`wechat_csv.dart` / `alipay_csv.dart` 抛 `ParseFormatException` 时补传 `actualColumns: columns`；`_reject` 增加 `DiagnosticBundle? diagnostics` 参数原样透传。

- [x] **Step 5: 运行确认通过，接 CLI 导出与预览**

Run: `flutter test test/application/diagnostics_test.dart test/domain/mask_test.dart`
Expected: 7 pass。

`bin/ledger.dart` / `lib/app/cli.dart`（`_import`）新增 `--diagnostics <路径>` 与 `--diagnostics -`：

- `-` → 把 `report.diagnostics!.toPrettyJson()` 直接打到输出，不写文件（导出前预览）；
- 路径 → 写 UTF-8 文件并打印 `诊断包已写入：<路径>`；
- 没有诊断包时打印 `本次没有可导出的诊断包（没有解析失败）`；
- 未带该参数但存在诊断包时，追加一行 `有 N 行没进来。诊断包已生成：--diagnostics -（预览）或 --diagnostics <文件>`。

```dart
test('--diagnostics - 输出脱敏预览', () async {
  final out = await runCli(['import', 'test/fixtures/wechat_bad_row.csv', '--source', 'wechat',
      '--start', '2026-10-01', '--end', '2026-11-30', '--diagnostics', '-']);
  expect(out, contains('"format": "diag-1"'));
  expect(out, contains('"badRows": 1'));
  expect(out, isNot(contains('6222021234567890123')));
});
```

- [x] **Step 6: 全量回归并提交**

Run: `flutter test`
Expected: 全部通过（含 boundary，`mask.dart` 只依赖 `dart:core`）。

```bash
git add lib/domain/rules/mask.dart lib/application/diagnostics lib/application/views/import_report.dart \
  lib/application/usecases/import_bill.dart lib/domain/parser lib/app/cli.dart bin test
git commit -m "feat(app): 解析失败诊断包与脱敏导出"
```

**边界说明：** M1 只有 CSV 导入这一条失败路径，诊断包也只覆盖它；短信与通知的失败行要等 M3 采集侧有入口后复用同一份 `mask` 与 `DiagnosticBundle`，不另起一套格式。

---

### Task 18: 资产口径（余额 / 理财 / 小荷包）

**Goal:** 支付宝里存钱的三处——余额、理财（余额宝/基金/黄金/定期）、小荷包——各自是独立账户，认领后都进「资产合计」；理财的收益既进余额也进收入；花呗与信用卡是负债，不进资产。

**Files:**
- Modify: `lib/domain/model/draft.dart`、`lib/domain/model/ledger_view.dart`、`lib/domain/derive.dart`、`lib/app/cli.dart`
- Test: `test/domain/assets_test.dart`

**Interfaces:**
- `AccountType` 新增 `savingsPouch`；`accountTypeOf` 识别 `小荷包`，并把 `理财`、`黄金`、`定期`、`帮你投` 归入 `investment`，`信用卡` 归入 `creditCard`（必须排在 `卡` 之前）。
- `Account` 新增 `DateTime? openingBalanceAt`、`bool get isLiability`（花呗/信用卡）。
- `Account.countsAsAsset = claimed && type ∈ {wechatWallet, alipayWallet, bankCard, investment, savingsPouch, cash}`。未认领仍不计入，避免认领前后总资产跳变。
- `LedgerView.assetsCents`：所有 `countsAsAsset` 账户的 `balancesCents` 之和。
- `LedgerView.yieldCents(month)`；`incomeCents(month)` 纳入 `FlowKind.yieldIncome`（与 spec「收益计为收入」对齐）。
- `balancesCents` 覆盖全部账户（含理财）；理财余额 = 期初 + 流水（含收益），`netInvestedCents` 口径不变。
- 余额锚点：`openingBalanceAt = claim.recordedAt`，只累加**晚于**锚点的流水。

- [x] **Step 1: 写资产口径测试**

`test/domain/assets_test.dart` 七条：小荷包与理财关键词的类型；三个位置认领后合计；未认领不计入；理财余额含收益而净投入不含；收益计入收入并可单查；期初锚点不重复计流水；花呗认领后仍是负债。

- [x] **Step 2: 运行确认失败**

Run: `flutter test test/domain/assets_test.dart`
Expected: FAIL，`assetsCents` / `yieldCents` / `isLiability` 未定义。

- [x] **Step 3: 实现类型、资产判定与余额口径**

按上面的 Interfaces 改三处域文件，`_assetTypes` 常量放在 `accountTypeOf` 上方；`AdjustmentAdded` 建账户时同样按类型判定是否计资产。

- [x] **Step 4: 运行确认通过并接 CLI**

Run: `flutter test test/domain/assets_test.dart` → 7 pass。

`summary` 增加「资产合计」，并带上「（N 个账户待认领，暂不计入）」；收入行标出「其中理财收益」。

- [x] **Step 5: 全量回归并提交**

Run: `flutter test`
Expected: 115 pass（原 108 + 新增 7）。

```bash
git add lib/domain lib/app/cli.dart test/domain/assets_test.dart
git commit -m "feat(domain): 资产口径覆盖余额、理财与小荷包"
```

**边界说明：** 金额不是账单里带的，只能来自认领时的期初余额；M1 没有认领入口，导入后三类账户都显示「待认领」，要等 M2 的认领/校准界面把数额录进来。理财「当前金额」是校准额加流水，不是市值，界面必须写明「截至上次校准」。

---

### Task 19: 临时挪用与补回提醒

**Goal:** 预留的钱被临时挪到别处用时，记一张**双边欠条**：被挪用的一侧待收回（+），占用的一侧待归还（−），两侧合计为零；到期前 3 天、当天、逾期都会提醒该还给谁。

**Files:**
- Create: `lib/domain/rules/reminders.dart`
- Modify: `lib/domain/model/op.dart`、`lib/domain/model/ledger_view.dart`、`lib/domain/derive.dart`、`lib/app/cli.dart`
- Test: `test/domain/borrow_test.dart`

**Interfaces:**
- `OpKind.borrowed` / `OpKind.borrowRepaid`；`final class Borrowed extends Op { String fromAccountId; String? toAccountId; int amountCents; DateTime dueAt; String reason; }`（`to` 为空表示挪去花了、没有入账方向）；`final class BorrowRepaid extends Op { String borrowId; int amountCents; }`（`borrowId` 指向 `Borrowed` 的 op id，允许分次补回）。
- `final class Borrow { String id; String fromAccountId; String? toAccountId; int amountCents; DateTime borrowedAt; DateTime dueAt; String reason; int repaidCents; int get outstandingCents; bool get isSettled; }`，`outstandingCents` 下限为 0。
- `LedgerView.borrows`（按 `dueAt` 升序）、`LedgerView.borrowedOutstandingCents`、`LedgerView.borrowPositionsCents`（正数＝待收回，负数＝待归还，同一笔两侧抵消）。
- `enum BorrowReminderKind { dueSoon, dueToday, overdue }`、`final class BorrowReminder { String borrowId; String fromAccountId; String? toAccountId; int outstandingCents; DateTime dueAt; BorrowReminderKind kind; int days; }`、`List<BorrowReminder> borrowReminders(Iterable<Borrow> borrows, DateTime now, {int aheadDays = 3})`。

- [x] **Step 1: 写欠条与提醒的失败测试**

`test/domain/borrow_test.dart` 十一条：部分补回、全额结清、超额补回不为负、证据顺序无关、账户合并后两侧都跟随、欠条不动余额与资产、提醒三档与结清不提醒、三个 op 的 JSON 往返、两侧位置一正一负合计为零、部分补回两侧同步减少、无入账方向时只有应收。

- [x] **Step 2: 运行确认失败**

Run: `flutter test test/domain/borrow_test.dart`
Expected: FAIL，`Borrowed isn't defined`。

- [x] **Step 3: 实现 op、派生与提醒规则**

op 侧：`OpKind` 加两个值、`fromJson` 分派、两个类各自的 `fields()` 与 `fromJson`。派生侧：先收齐 `Borrowed`，再按 `borrowId` 累加 `BorrowRepaid`（两遍扫描，保证顺序无关），`from` 与 `to` 都走 `resolve()`。位置表 `borrowPositionsCents` 由未结清欠条实时算出：`from += outstanding`、`to -= outstanding`。提醒按日粒度比较：`days < 0` 逾期、`== 0` 当天、`<= aheadDays` 即将到期，结清跳过，按 `dueAt` 排序。

- [x] **Step 4: 运行确认通过并接 CLI**

Run: `flutter test test/domain/borrow_test.dart` → 11 pass。

`summary` 有未结清欠条时追加「待补回：水电 +300.00｜生活费 -300.00」，并逐条打印提醒：`提醒：生活费 需归还 水电 300.00，还有 2 天到期`。CLI 不创建欠条（无持久化），欠条来自 M4 的界面。

- [x] **Step 5: 全量回归并提交**

Run: `flutter test`
Expected: 126 pass（原 115 + 新增 11），`flutter analyze` 无新增告警。

```bash
git add lib/domain lib/app/cli.dart test/domain/borrow_test.dart
git commit -m "feat(domain): 临时挪用双边欠条与补回提醒"
```

**边界说明：** 账本层只算「该提醒什么」，真正的推送走 `Scheduler` 端口（M4 接本地通知）。欠条是备忘，不生成流水、不改余额与资产——钱真的转走了由转账流水体现，重复记会重复计算。到期日到「日」为止，不做小时级提醒。

---

## Self-Review

**Spec coverage**

| 设计要求 | 覆盖任务 |
|---|---|
| 整数分、金额清洗 | T2 |
| op 只追加、折叠幂等 | T3、T4 |
| 派生纯函数、稳定 id、顺序无关 | T5 |
| 多来源合并、来源优先级 | T6 |
| 转账配对、三档置信度、不猜歧义 | T7 |
| 理财三类分类、净投入口径、不计消费 | T8 |
| 微信 CSV、前言跳过、退款不作过滤 | T9 |
| 支付宝 CSV、GBK、不计收支 | T10 |
| 通知解析、识别失败不猜 | T11 |
| 短信解析、跨年年份推断、余额 | T12 |
| 单写者、版本前置、整批回滚 | T13 |
| 导入幂等、阈值、报告来自实际结果、格式校验 | T14 |
| 漏笔与余额差 | T15 |
| 命令行验收 | T16 |
| 解析失败诊断包、脱敏、导出前预览 | T17 |
| 资产口径：余额/理财/小荷包、收益、期初锚点、负债不计入 | T18 |
| 临时挪用双边欠条（待收回/待归还）、补回进度、到期与逾期提醒 | T19 |
| 分层守卫 | T1 |

**Step scan**：每个实现步骤都给了文件、签名与判定依据；没有「处理边界情况」「补测试」这类不决定任何事的行。T14 的 `ImportReport` 字段与 T13 的 `AppendOutcome` 在类型上对齐。

**Type consistency**：`Direction`、`TxnStatus`、`FlowHint`、`AccountType` 在 T3 定义，T5/T6/T7/T8 只引用不重定义；`DerivationConfig` 在 T5 定义、T7 使用；`CsvParseResult` 在 T9 定义、T10/T11/T12 复用（T12 额外带 `balanceCents`，已在 T12 接口块注明）。

**Review Focus 落点**：金额边界 → T2；跨年跨月 → T12、T5；配对误伤 → T7；重复导入 → T14；格式漂移 → T9、T10、T14；诊断包脱敏 → T17。

**已知缺口（M1 明确不做）**：快照持久化与启动校验、SQLite 迁移、加密、UI、采集、IMAP、备份、`Diagnostics.log` 与日志轮转。这些在 architecture §5–§11 有设计，留给 M2–M5。T17 只交付诊断包的**内容与脱敏**，落盘方式在 CLI 里是临时实现，M2 换成 `Diagnostics.exportBundle()`。

**后续里程碑待办（不属于 M1 交付，但不许再漏）**

| 待办 | 里程碑 | 内容 | 为什么不能拖 |
|---|---|---|---|
| D1 采集侧诊断快照 | M3 | 机型、ROM、系统版本、App 版本、通知使用权/监听权限状态、电池优化与自启动白名单、最后一次成功捕获时间、各通道（短信/通知）最近失败原因 | 这一半的故障是「根本没收到数据」，不是解析失败；没有这些字段，用户只能描述「它就是不行」，远程无法定位 |
| D2 `Diagnostics` 端口落地 | M2 | `log()` 落本地环形日志、`exportBundle()` 打包 T17 的 bundle 与最近日志、保留期与体积上限 | M1 的 CLI 直接写文件只是验收通道；真实设备上需要权限、路径与清理策略 |
