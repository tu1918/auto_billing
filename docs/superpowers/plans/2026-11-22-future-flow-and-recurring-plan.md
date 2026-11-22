# 未来现金流与周期收支 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 在不改变实际流水、余额和现有报表口径的前提下，增加未来现金流、周期规则、实际流水结算关联与按账户的未来余额预测，并提供一个可创建和查看未来收支的最小页面。

**Architecture:** 实际账本继续由 `Txn` / `LedgerView` 负责；未来计划使用独立 `PlannedFlowSpec`、`RecurringRule`、`FutureFlow` 和 `PlanningView`。所有计划写入继续走追加式 `Op` 与 `LedgerSession`，由 `derivePlanning` 生成未来实例，`deriveForecast` 只做真实账户余额与未结算未来流水的组合投影。

**Tech Stack:** Flutter / Dart 3、现有 `Op` / `Evidence` / `derive` 架构、Material 3、`flutter_test`；无新增第三方依赖。

**Spec:** `docs/superpowers/specs/2026-11-22-future-flow-and-budget-model-design.md`

## Scope

本计划交付第一份可独立使用的未来计划切片：

- 实际流水统一统计效果；
- 一次性未来收入与支出；
- 周、月、每 N 月、半年和年周期；
- 周期规则按生效日期版本化；
- 日期未知、跳过、取消和实际流水结算；
- 未来 30 天总收支和账户预测；
- “设置 → 未来收支”的查看与创建入口。

`BudgetEnvelope`、预算占用和 `ClaimObligation` 统一视图不在本计划内。它们分别作为后续独立计划，避免第一版同时改实际账本、周期、预算和往来四套语义。

系统提醒、订阅签约/解约通知识别和年付折算展示也不在本计划内；本计划先把可重算的计划
事实和页面入口做稳。

## Global Constraints

- `opFormatVersion` 保持 `1`；只新增 `OpKind`、子类和可缺省字段，不改已有 op 的语义。
- 证据层只追加；计划修订、跳过、取消和结算关联都写新 op，不改旧 op。
- 未来计划永不生成真实 `TxnAdded`；只有用户确认实际发生或采集到真实证据时才产生 `Txn`。
- 预期流水、计划金额和预算/预测值不进入 `balancesCents`、`assetsCents` 或现有 `LedgerReport`。
- 金额统一使用整数分，禁止浮点金额。
- 周期日期按本地日历推进，边界左闭右开；月底锚定日保留，29–31 日的短期月份落到月末。
- 规则修订必须带 `effectiveFrom`，默认不回溯修改已发生实例。
- 同一规则同一 `occurrenceStart` 只能有一个未来实例；修订后的未结算实例原地更新，已结算实例保留。
- 没有账户的未来流水进入总现金流预测，不进入单账户预测。
- 结算关联不修改真实流水的金额、时间、方向、账户或收支口径。
- 未来页面文案使用中文；金额通过现有 `Money` 格式化为两位小数。
- 每个任务结束必须跑该任务测试并通过 `flutter analyze`，然后按中文 conventional commits 提交。
- 全量回归命令：`flutter test`。

## Review Focus

- **计划污染实际账本**：任意周期、预期流水或结算操作后，`view.txns`、`balancesCents`、`assetsCents` 与 `LedgerReport` 不得变化，Task 5 和 Task 8 都要断言。
- **修订制造重复实例**：同一规则、同一到期日的金额从 15 元改到 20 元时，只能保留一个未来实例，Task 5 必须覆盖。
- **月末锚定日漂移**：每月 31 日经过 2 月后，3 月必须回到 31 日，Task 3 必须覆盖。
- **时区与自然日**：日、周、月和区间边界只使用本地 `DateTime`，不能用固定毫秒近似自然月。
- **结算超额**：实际付款 5200 元结算预计 5000 元的流水时允许建立关联，状态为已结算，差额显示为实际超出 200 元。
- **多条真实流水分摊**：一条实际流水可关联多条未来流水，但所有分摊金额之和不得超过实际流水金额。
- **日期未知**：应收应付等无日期未来流水必须显示在“日期未定”区，不能消失，也不能计入 30 天账户预测。
- **歧义不自动确认**：同金额、同方向有多条候选真实流水时，只显示候选，不自动建立结算关联。
- **旧数据兼容**：旧 op JSON、旧完整账本和旧页面测试不需要迁移；新增字段缺失时使用安全默认值。

---

### Task 1: 统一实际流水的财务效果

**Files:**
- Create: `lib/domain/model/financial_effect.dart`
- Modify: `lib/domain/model/ledger_view.dart:15-57`
- Modify: `lib/domain/model/ledger_view.dart:137-335`
- Modify: `lib/domain/rules/report.dart:168-254`
- Test: `test/domain/financial_effect_test.dart`
- Test: `test/domain/report_test.dart`

**Interfaces:**

- Produces:

```dart
enum StatsBasis { economic, cashFlow }

final class TxnEffects {
  const TxnEffects({
    required this.accountDeltaCents,
    required this.economicIncomeCents,
    required this.economicExpenseCents,
    required this.cashIncomeCents,
    required this.cashExpenseCents,
  });

  final int accountDeltaCents;
  final int economicIncomeCents;
  final int economicExpenseCents;
  final int cashIncomeCents;
  final int cashExpenseCents;

  int incomeUnder(StatsBasis basis) => switch (basis) {
    StatsBasis.economic => economicIncomeCents,
    StatsBasis.cashFlow => cashIncomeCents,
  };

  int expenseUnder(StatsBasis basis) => switch (basis) {
    StatsBasis.economic => economicExpenseCents,
    StatsBasis.cashFlow => cashExpenseCents,
  };
}

TxnEffects txnEffectsOf(Txn txn);
```

- `Txn` 保留现有 `countsAsIncome`、`countedIncomeCentsUnder`、`countedExpenseCentsUnder` 方法名，但它们只委托给 `txnEffectsOf(this)`，后续报表和预算不再自行组合 `flow`、`statFlow`、`affectsBalance`。

- [ ] **Step 1: 写失败测试**

创建 `test/domain/financial_effect_test.dart`：

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/financial_effect.dart';
import 'package:flowledger/domain/model/ledger_view.dart';

final at = DateTime(2026, 11, 22, 12);

Txn txn({
  required int amountCents,
  required FlowKind flow,
  Direction direction = Direction.outflow,
  int personalExpenseCents = 0,
  AdvanceRole advanceRole = AdvanceRole.none,
  int advanceSettledCents = 0,
  bool affectsBalance = true,
}) => Txn(
  id: 'txn:test',
  accountId: 'acct:零钱',
  occurredAt: at,
  amountCents: amountCents,
  direction: direction,
  counterparty: '测试',
  description: '测试',
  externalId: null,
  status: TxnStatus.ok,
  flow: flow,
  sources: const {TxnSource.manual},
  groupId: null,
  rawId: '',
  rowIndex: 0,
  personalExpenseCents: personalExpenseCents,
  advanceRole: advanceRole,
  advanceSettledCents: advanceSettledCents,
  affectsBalance: affectsBalance,
);

void main() {
  test('FE-01 普通支出同时产生账户和统计效果', () {
    final effects = txnEffectsOf(
      txn(amountCents: 1200, flow: FlowKind.expense),
    );
    expect(effects.accountDeltaCents, -1200);
    expect(effects.economicExpenseCents, 1200);
    expect(effects.cashExpenseCents, 1200);
  });

  test('FE-02 资金转移只改变账户，不计个人收支', () {
    final effects = txnEffectsOf(
      txn(amountCents: 5000, flow: FlowKind.transfer),
    );
    expect(effects.accountDeltaCents, -5000);
    expect(effects.economicExpenseCents, 0);
    expect(effects.cashExpenseCents, 0);
  });

  test('FE-03 垫付经济实质按个人承担额，现金口径按实际流出', () {
    final effects = txnEffectsOf(
      txn(
        amountCents: 10000,
        flow: FlowKind.expense,
        personalExpenseCents: 4000,
        advanceRole: AdvanceRole.origin,
      ),
    );
    expect(effects.accountDeltaCents, -10000);
    expect(effects.economicExpenseCents, 4000);
    expect(effects.cashExpenseCents, 10000);
  });

  test('FE-04 收回垫付只把溢余算经济收入', () {
    final effects = txnEffectsOf(
      txn(
        amountCents: 6000,
        flow: FlowKind.income,
        direction: Direction.inflow,
        advanceRole: AdvanceRole.settlement,
        advanceSettledCents: 6000,
      ),
    );
    expect(effects.accountDeltaCents, 6000);
    expect(effects.economicIncomeCents, 0);
    expect(effects.cashIncomeCents, 6000);
  });

  test('FE-05 不计入且不影响余额的备忘记录没有任何效果', () {
    final effects = txnEffectsOf(
      txn(
        amountCents: 3000,
        flow: FlowKind.excluded,
        affectsBalance: false,
      ),
    );
    expect(effects.accountDeltaCents, 0);
    expect(effects.economicExpenseCents, 0);
    expect(effects.cashExpenseCents, 0);
  });
}
```

- [ ] **Step 2: 跑测试确认失败**

Run: `flutter test test/domain/financial_effect_test.dart`

Expected: FAIL，`financial_effect.dart` 或 `txnEffectsOf` 不存在。

- [ ] **Step 3: 实现财务效果**

创建 `financial_effect.dart`，把 `StatsBasis` 从 `ledger_view.dart` 移入该文件。`ledger_view.dart` 增加：

```dart
import 'financial_effect.dart';

export 'financial_effect.dart';
```

在 `ledger_view.dart` 中实现：

```dart
TxnEffects txnEffectsOf(Txn txn) {
  final effective = txn.isEffective;
  final balanceAffects =
      !txn.isClosed && !txn.isAccountUnread && txn.affectsBalance;
  final accountDelta = balanceAffects
      ? (txn.direction == Direction.inflow
            ? txn.amountCents
            : -txn.amountCents)
      : 0;

  final incomeAfterSettlement = txn.amountCents - txn.advanceSettledCents;
  final countedIncome = txn.advanceRole != AdvanceRole.settlement
      ? txn.amountCents
      : incomeAfterSettlement < 0
      ? 0
      : incomeAfterSettlement;
  final countedExpense = txn.advanceRole == AdvanceRole.origin
      ? txn.personalExpenseCents
      : txn.amountCents;

  final economicIncome =
      effective &&
          !(txn.advanceRole == AdvanceRole.origin &&
              txn.advanceKind == AdvanceKind.debt) &&
          (txn.flow == FlowKind.income || txn.flow == FlowKind.yieldIncome) &&
          countedIncome > 0
      ? countedIncome
      : 0;
  final economicExpense =
      effective && txn.flow == FlowKind.expense && countedExpense > 0
      ? countedExpense
      : 0;
  final cashIncome =
      effective &&
          txn.affectsBalance &&
          (txn.flow == FlowKind.income || txn.flow == FlowKind.yieldIncome)
      ? txn.amountCents
      : 0;
  final cashExpense =
      effective && txn.affectsBalance && txn.flow == FlowKind.expense
      ? txn.amountCents
      : 0;

  return TxnEffects(
    accountDeltaCents: accountDelta,
    economicIncomeCents: economicIncome,
    economicExpenseCents: economicExpense,
    cashIncomeCents: cashIncome,
    cashExpenseCents: cashExpense,
  );
}
```

`Txn` 的现有统计 getter 改为使用该结果，例如：

```dart
TxnEffects get effects => txnEffectsOf(this);

bool get countsAsIncome => effects.economicIncomeCents > 0;
bool get countsAsExpense => effects.economicExpenseCents > 0;
int countedIncomeCentsUnder(StatsBasis basis) => effects.incomeUnder(basis);
int countedExpenseCentsUnder(StatsBasis basis) => effects.expenseUnder(basis);
```

保留 `countedIncomeCents` 和 `countedExpenseCents` 字段 getter，避免其他调用点同时迁移。`buildLedgerReport` 改用：

```dart
income += txn.effects.incomeUnder(StatsBasis.economic);
expense += txn.effects.expenseUnder(StatsBasis.economic);
```

`LedgerView.incomeCents`、`expenseCents` 和 `signedDelta` 同样改用 `effects.accountDeltaCents` / `effects.incomeUnder` / `effects.expenseUnder`。

- [ ] **Step 4: 跑目标与回归测试**

Run:

```bash
flutter test test/domain/financial_effect_test.dart test/domain/report_test.dart test/domain/advance_test.dart
flutter analyze
```

Expected: 全部 PASS，analyze 无问题。

- [ ] **Step 5: 提交**

```bash
git add lib/domain/model/financial_effect.dart lib/domain/model/ledger_view.dart \
  lib/domain/rules/report.dart test/domain/financial_effect_test.dart
git commit -m "refactor: 统一流水财务效果口径"
```

---

### Task 2: 未来计划值对象

**Files:**
- Create: `lib/domain/model/planning.dart`
- Test: `test/domain/planning_model_test.dart`

**Interfaces:**

- Produces:

```dart
enum PlanDirection { inflow, outflow }
enum TimingCertainty { fixed, likely, unknown }
enum AmountCertainty { fixed, range, unknown }
enum CommitmentKind { committed, discretionary }
enum RecurrenceUnit { week, month, year }
enum FutureFlowState {
  planned,
  due,
  partiallySettled,
  settled,
  skipped,
  cancelled,
  superseded,
}

final class RecurrenceSpec {
  const RecurrenceSpec({required this.interval, required this.unit});
  final int interval;
  final RecurrenceUnit unit;
}

final class AmountPolicy {
  const AmountPolicy.fixed(int cents)
      : expectedCents = cents,
        minCents = cents,
        maxCents = cents,
        certainty = AmountCertainty.fixed;

  const AmountPolicy.range({
    required this.expectedCents,
    required this.minCents,
    required this.maxCents,
  }) : certainty = AmountCertainty.range;

  final int expectedCents;
  final int minCents;
  final int maxCents;
  final AmountCertainty certainty;
}

final class PlannedFlowSpec {
  const PlannedFlowSpec({
    required this.id,
    required this.direction,
    required this.title,
    required this.amount,
    required this.timingCertainty,
    required this.commitment,
    this.categoryId,
    this.accountId,
    this.counterparty = '',
    this.expectedAt,
    this.expectedWindow,
    this.sourceRuleId,
    this.occurrenceKey,
  });
}

final class RecurringRuleVersion {
  const RecurringRuleVersion({
    required this.effectiveFrom,
    required this.direction,
    required this.title,
    required this.amount,
    required this.recurrence,
    required this.timingCertainty,
    required this.commitment,
    this.categoryId,
    this.accountId,
    this.counterparty = '',
    this.autoDebit = false,
    this.endDate,
  });
}

final class RecurringRule {
  const RecurringRule({
    required this.id,
    required this.anchorDate,
    required this.versions,
    this.stoppedFrom,
  });
}

final class FutureFlow {
  const FutureFlow({
    required this.spec,
    required this.state,
    this.settledCents = 0,
  });

  final PlannedFlowSpec spec;
  final FutureFlowState state;
  final int settledCents;
}
```

所有类提供 `toJson()` / `fromJson()`；金额字段名为 `*Cents`。`FutureFlowState` 不从 JSON 读取，它由派生层按当前时间和结算 op 计算。

- [ ] **Step 1: 写模型往返测试**

```dart
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/domain/model/time_window.dart';

void main() {
  test('PM-01 未来流水规格完整往返', () {
    final flow = PlannedFlowSpec(
      id: 'plan:rent:2026-12',
      direction: PlanDirection.outflow,
      title: '房租',
      amount: AmountPolicy.fixed(500000),
      timingCertainty: TimingCertainty.fixed,
      commitment: CommitmentKind.committed,
      categoryId: 'cat:expense.housing',
      accountId: 'acct:招商银行',
      counterparty: '房东',
      expectedAt: null,
      expectedWindow: TimeWindow(
        DateTime(2026, 12, 5),
        DateTime(2026, 12, 6),
      ),
    );
    final decoded = PlannedFlowSpec.fromJson(
      jsonDecode(jsonEncode(flow.toJson())) as Map<String, Object?>,
    );
    expect(decoded.id, flow.id);
    expect(decoded.amount.expectedCents, 500000);
    expect(decoded.expectedWindow!.from, DateTime(2026, 12, 5));
  });

  test('PM-02 周期版本与工具方法', () {
    final rule = RecurringRule(
      id: 'rule:rent',
      anchorDate: DateTime(2026, 11, 5),
      versions: [
        RecurringRuleVersion(
          effectiveFrom: DateTime(2026, 11, 1),
          direction: PlanDirection.outflow,
          title: '房租',
          amount: const AmountPolicy.fixed(500000),
          recurrence: const RecurrenceSpec(
            interval: 1,
            unit: RecurrenceUnit.month,
          ),
          timingCertainty: TimingCertainty.fixed,
          commitment: CommitmentKind.committed,
        ),
      ],
    );
    expect(rule.versionAt(DateTime(2026, 12, 10)).title, '房租');
  });
}
```

- [ ] **Step 2: 跑测试确认失败**

Run: `flutter test test/domain/planning_model_test.dart`

Expected: FAIL，`planning.dart` 不存在。

- [ ] **Step 3: 实现模型**

实现约束：

```dart
AmountPolicy.fromJson(Map<String, Object?> json)
  // certainty 缺失时：min == max ? fixed : range

RecurringRule.versionAt(DateTime at) =>
  versions.lastWhere(
    (version) => !version.effectiveFrom.isAfter(at),
    orElse: () => versions.first,
  );

String recurringOccurrenceKey(String ruleId, DateTime occurrenceStart) =>
  '$ruleId@${occurrenceStart.toIso8601String()}';

String recurringFlowId(String ruleId, DateTime occurrenceStart) =>
  'future:${recurringOccurrenceKey(ruleId, occurrenceStart)}';
```

`AmountPolicy` 构造后必须满足：

- `expectedCents > 0`；
- `minCents <= expectedCents <= maxCents`。

使用 `ArgumentError` 表达非法金额，测试验证 `AmountPolicy.range(expectedCents: 5, minCents: 10, maxCents: 20)` 抛错。

- [ ] **Step 4: 跑测试并提交**

```bash
flutter test test/domain/planning_model_test.dart
flutter analyze
git add lib/domain/model/planning.dart test/domain/planning_model_test.dart
git commit -m "feat: 新增未来收支值对象"
```

---

### Task 3: 本地日历周期引擎

**Files:**
- Create: `lib/domain/rules/recurrence.dart`
- Test: `test/domain/recurrence_test.dart`

**Interfaces:**

- Consumes: `RecurrenceSpec`、`RecurrenceUnit`。
- Produces:

```dart
DateTime occurrenceAt(
  DateTime anchor,
  int index,
  RecurrenceSpec spec,
);

List<DateTime> occurrencesBetween({
  required DateTime anchor,
  required RecurrenceSpec spec,
  required DateTime start,
  required DateTime end,
  int maxOccurrences = 1000,
});
```

`index == 0` 是锚定首期；`occurrencesBetween` 的 `start` 包含、`end` 不包含。

- [ ] **Step 1: 写周期测试**

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/domain/rules/recurrence.dart';

void main() {
  test('RC-01 每月 31 日短期月份落到月末，下月恢复锚定日', () {
    final anchor = DateTime(2027, 1, 31, 9, 30);
    const spec = RecurrenceSpec(interval: 1, unit: RecurrenceUnit.month);
    expect(occurrenceAt(anchor, 1, spec), DateTime(2027, 2, 28, 9, 30));
    expect(occurrenceAt(anchor, 2, spec), DateTime(2027, 3, 31, 9, 30));
  });

  test('RC-02 每 3 个月、每半年和每年按日历月推进', () {
    final anchor = DateTime(2026, 8, 31, 12);
    expect(
      occurrenceAt(
        anchor,
        1,
        const RecurrenceSpec(interval: 3, unit: RecurrenceUnit.month),
      ),
      DateTime(2026, 11, 30, 12),
    );
    expect(
      occurrenceAt(
        anchor,
        1,
        const RecurrenceSpec(interval: 6, unit: RecurrenceUnit.month),
      ),
      DateTime(2027, 2, 28, 12),
    );
    expect(
      occurrenceAt(
        anchor,
        1,
        const RecurrenceSpec(interval: 1, unit: RecurrenceUnit.year),
      ),
      DateTime(2027, 8, 31, 12),
    );
  });

  test('RC-03 周规则按本地星期推进', () {
    final anchor = DateTime(2026, 11, 2, 8);
    const spec = RecurrenceSpec(interval: 2, unit: RecurrenceUnit.week);
    expect(occurrenceAt(anchor, 1, spec), DateTime(2026, 11, 16, 8));
  });

  test('RC-04 区间左闭右开', () {
    final values = occurrencesBetween(
      anchor: DateTime(2026, 11, 5, 9),
      spec: const RecurrenceSpec(interval: 1, unit: RecurrenceUnit.month),
      start: DateTime(2026, 12, 5, 9),
      end: DateTime(2027, 2, 5, 9),
    );
    expect(values, [DateTime(2026, 12, 5, 9), DateTime(2027, 1, 5, 9)]);
  });
}
```

- [ ] **Step 2: 跑测试确认失败**

Run: `flutter test test/domain/recurrence_test.dart`

Expected: FAIL，`occurrenceAt` 不存在。

- [ ] **Step 3: 实现日历推进**

```dart
DateTime occurrenceAt(DateTime anchor, int index, RecurrenceSpec spec) {
  if (index < 0 || spec.interval <= 0) throw ArgumentError('周期参数无效');
  switch (spec.unit) {
    case RecurrenceUnit.week:
      return anchor.add(Duration(days: 7 * spec.interval * index));
    case RecurrenceUnit.month:
      return _addMonthsClamped(anchor, spec.interval * index);
    case RecurrenceUnit.year:
      return _addMonthsClamped(anchor, 12 * spec.interval * index);
  }
}

DateTime _addMonthsClamped(DateTime anchor, int months) {
  final first = DateTime(anchor.year, anchor.month + months, 1);
  final lastDay = DateTime(first.year, first.month + 1, 0).day;
  final day = anchor.day > lastDay ? lastDay : anchor.day;
  return DateTime(
    first.year,
    first.month,
    day,
    anchor.hour,
    anchor.minute,
    anchor.second,
    anchor.millisecond,
    anchor.microsecond,
  );
}
```

`occurrencesBetween` 从 `index = 0` 迭代到 `maxOccurrences`，收集 `!value.isBefore(start) && value.isBefore(end)`；遇到超过 `end` 后停止。

- [ ] **Step 4: 跑测试并提交**

```bash
flutter test test/domain/recurrence_test.dart
flutter analyze
git add lib/domain/rules/recurrence.dart test/domain/recurrence_test.dart
git commit -m "feat: 新增本地日历周期引擎"
```

---

### Task 4: 未来计划的追加式 op

**Files:**
- Modify: `lib/domain/model/op.dart:9-46`
- Modify: `lib/domain/model/op.dart:73-128`
- Modify: `test/domain/op_test.dart`
- Test: `test/domain/planning_op_test.dart`

**Interfaces:**

- Produces `OpKind`：

```dart
recurringRuleCreated,
recurringRuleRevised,
recurringRuleStopped,
futureFlowAdded,
futureFlowSkipped,
futureFlowCancelled,
futureFlowSettlementLinked,
futureFlowSettlementUnlinked,
```

- Produces op 类：

```dart
final class RecurringRuleCreated extends Op {
  const RecurringRuleCreated({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.ruleId,
    required this.version,
  });
}

final class RecurringRuleRevised extends Op {
  const RecurringRuleRevised({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.ruleId,
    required this.version,
  });
}

final class RecurringRuleStopped extends Op {
  const RecurringRuleStopped({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.ruleId,
    required this.effectiveFrom,
  });
}

final class FutureFlowAdded extends Op {
  const FutureFlowAdded({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.spec,
  });
}

final class FutureFlowSkipped extends Op {
  const FutureFlowSkipped({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.futureFlowId,
  });
}

final class FutureFlowCancelled extends Op {
  const FutureFlowCancelled({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.futureFlowId,
  });
}

final class FutureFlowSettlementLinked extends Op {
  const FutureFlowSettlementLinked({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.futureFlowId,
    required this.txnId,
    required this.amountCents,
  });
}

final class FutureFlowSettlementUnlinked extends Op {
  const FutureFlowSettlementUnlinked({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.futureFlowId,
    required this.txnId,
  });
}
```

- [ ] **Step 1: 写 op 往返测试**

创建 `test/domain/planning_op_test.dart`：

```dart
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/planning.dart';

final at = DateTime(2026, 11, 22, 12);

void main() {
  test('PO-01 周期创建与修订可往返', () {
    final version = RecurringRuleVersion(
      effectiveFrom: DateTime(2026, 12, 1),
      direction: PlanDirection.outflow,
      title: '房租',
      amount: const AmountPolicy.fixed(500000),
      recurrence: const RecurrenceSpec(
        interval: 1,
        unit: RecurrenceUnit.month,
      ),
      timingCertainty: TimingCertainty.fixed,
      commitment: CommitmentKind.committed,
    );
    final op = RecurringRuleCreated(
      id: 'op:rule',
      deviceId: 'dev',
      recordedAt: at,
      ruleId: 'rule:rent',
      version: version,
    );
    final decoded =
        Op.fromJson(jsonDecode(jsonEncode(op.toJson())) as Map<String, Object?>);
    expect(decoded, isA<RecurringRuleCreated>());
    expect((decoded as RecurringRuleCreated).version.title, '房租');
  });

  test('PO-02 未来流水与结算关联可往返', () {
    final spec = PlannedFlowSpec(
      id: 'plan:rent',
      direction: PlanDirection.outflow,
      title: '房租',
      amount: const AmountPolicy.range(
        expectedCents: 500000,
        minCents: 480000,
        maxCents: 520000,
      ),
      timingCertainty: TimingCertainty.likely,
      commitment: CommitmentKind.committed,
      expectedAt: DateTime(2026, 12, 5),
    );
    final flow = FutureFlowAdded(
      id: 'op:flow',
      deviceId: 'dev',
      recordedAt: at,
      spec: spec,
    );
    expect(Op.fromJson(flow.toJson()), isA<FutureFlowAdded>());

    final link = FutureFlowSettlementLinked(
      id: 'op:link',
      deviceId: 'dev',
      recordedAt: at,
      futureFlowId: spec.id,
      txnId: 'txn:r1:0',
      amountCents: 500000,
    );
    expect(
      (Op.fromJson(link.toJson()) as FutureFlowSettlementLinked).amountCents,
      500000,
    );
  });
}
```

- [ ] **Step 2: 跑测试确认失败**

Run: `flutter test test/domain/planning_op_test.dart`

Expected: FAIL，新 `OpKind` 和子类不存在。

- [ ] **Step 3: 实现 op**

所有 `fields()` 统一保存嵌套对象：

```dart
{
  'ruleId': ruleId,
  'version': version.toJson(),
}
```

`FutureFlowAdded.fields()` 使用 `'spec': spec.toJson()`。所有 `fromJson` 都把
`json['version']! as Map<String, Object?>` 或 `json['spec']! as Map<String, Object?>`
交给值对象解析。

把新 case 加入 `Op.fromJson` switch，并在 `test/domain/op_test.dart` 的 `allOps()` 末尾加入：

```dart
RecurringRuleCreated(
  id: 'plan-rule-created',
  deviceId: 'dev',
  recordedAt: t,
  ruleId: 'rule:rent',
  version: RecurringRuleVersion(
    effectiveFrom: DateTime(2026, 12, 1),
    direction: PlanDirection.outflow,
    title: '房租',
    amount: const AmountPolicy.fixed(500000),
    recurrence: const RecurrenceSpec(
      interval: 1,
      unit: RecurrenceUnit.month,
    ),
    timingCertainty: TimingCertainty.fixed,
    commitment: CommitmentKind.committed,
  ),
),
FutureFlowAdded(
  id: 'plan-flow-added',
  deviceId: 'dev',
  recordedAt: t,
  spec: PlannedFlowSpec(
    id: 'future:one',
    direction: PlanDirection.inflow,
    title: '奖金',
    amount: const AmountPolicy.fixed(100000),
    timingCertainty: TimingCertainty.likely,
    commitment: CommitmentKind.discretionary,
    expectedAt: DateTime(2026, 12, 20),
  ),
),
```

`opFormatVersion` 不变。创建 `RecurringRuleCreated` 时，`ruleId` 与 op `id` 使用同一个值，保证跨设备可复现。

- [ ] **Step 4: 跑测试并提交**

```bash
flutter test test/domain/planning_op_test.dart test/domain/op_test.dart test/domain/fold_test.dart
flutter analyze
git add lib/domain/model/op.dart test/domain/op_test.dart test/domain/planning_op_test.dart
git commit -m "feat: 新增未来计划 op"
```

---

### Task 5: 派生未来实例并处理规则修订

**Files:**
- Create: `lib/domain/model/planning_view.dart`
- Create: `lib/domain/derive_planning.dart`
- Modify: `lib/domain/derivation_config.dart`
- Test: `test/domain/planning_derive_test.dart`

**Interfaces:**

- Consumes: `Evidence`、`RecurringRuleVersion`、`recurrence.dart`、Task 4 的 op。
- Produces:

```dart
final class PlanningView {
  const PlanningView({
    required this.rules,
    required this.flows,
  });

  static const empty = PlanningView(rules: [], flows: []);

  final List<RecurringRule> rules;
  final List<FutureFlow> flows;

  RecurringRule? ruleById(String id);
  List<FutureFlow> flowsBetween(DateTime start, DateTime end);
}

PlanningView derivePlanning(
  Evidence evidence, {
  required DateTime now,
  int pastMonths = 12,
  int aheadMonths = 24,
});
```

- [ ] **Step 1: 写派生测试**

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/derive_planning.dart';
import 'package:flowledger/domain/fold.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/planning.dart';

final now = DateTime(2026, 11, 22, 12);

RecurringRuleVersion rentVersion(
  DateTime effectiveFrom,
  int cents,
) => RecurringRuleVersion(
  effectiveFrom: effectiveFrom,
  direction: PlanDirection.outflow,
  title: '房租',
  amount: AmountPolicy.fixed(cents),
  recurrence: const RecurrenceSpec(
    interval: 1,
    unit: RecurrenceUnit.month,
  ),
  timingCertainty: TimingCertainty.fixed,
  commitment: CommitmentKind.committed,
);

void main() {
  test('PD-01 周期规则生成稳定实例，同一期不重复', () {
    final view = derivePlanning(
      fold([
        RecurringRuleCreated(
          id: 'rule:rent',
          deviceId: 'dev',
          recordedAt: now,
          ruleId: 'rule:rent',
          version: rentVersion(DateTime(2026, 12, 5), 500000),
        ),
      ]),
      now: now,
    );
    final december = view.flows.where(
      (flow) => flow.spec.occurrenceKey ==
          recurringOccurrenceKey('rule:rent', DateTime(2026, 12, 5)),
    );
    expect(december, hasLength(1));
    expect(december.single.spec.amount.expectedCents, 500000);
  });

  test('PD-02 金额修订只更新生效后的未结算实例', () {
    final view = derivePlanning(
      fold([
        RecurringRuleCreated(
          id: 'rule:rent',
          deviceId: 'dev',
          recordedAt: now,
          ruleId: 'rule:rent',
          version: rentVersion(DateTime(2026, 12, 5), 500000),
        ),
        RecurringRuleRevised(
          id: 'rev:1',
          deviceId: 'dev',
          recordedAt: now,
          ruleId: 'rule:rent',
          version: rentVersion(DateTime(2027, 1, 1), 550000),
        ),
      ]),
      now: now,
    );
    final byMonth = {
      for (final flow in view.flows)
        if (flow.spec.expectedAt != null)
          '${flow.spec.expectedAt!.year}-${flow.spec.expectedAt!.month}':
              flow.spec.amount.expectedCents,
    };
    expect(byMonth['2026-12'], 500000);
    expect(byMonth['2027-1'], 550000);
  });

  test('PD-03 跳过和取消优先于日期状态', () {
    final view = derivePlanning(
      fold([
        FutureFlowAdded(
          id: 'flow:report',
          deviceId: 'dev',
          recordedAt: now,
          spec: PlannedFlowSpec(
            id: 'flow:report',
            direction: PlanDirection.inflow,
            title: '报销',
            amount: const AmountPolicy.fixed(80000),
            timingCertainty: TimingCertainty.unknown,
            commitment: CommitmentKind.committed,
          ),
        ),
        FutureFlowSkipped(
          id: 'skip:report',
          deviceId: 'dev',
          recordedAt: now,
          futureFlowId: 'flow:report',
        ),
      ]),
      now: now,
    );
    expect(view.flows.single.state, FutureFlowState.skipped);
    expect(view.flows.single.spec.expectedAt, isNull);
  });

  test('PD-04 排期改变时旧未来实例标为 superseded', () {
    final view = derivePlanning(
      fold([
        RecurringRuleCreated(
          id: 'rule:rent',
          deviceId: 'dev',
          recordedAt: now,
          ruleId: 'rule:rent',
          version: rentVersion(DateTime(2026, 12, 5), 500000),
        ),
        RecurringRuleRevised(
          id: 'rev:2',
          deviceId: 'dev',
          recordedAt: now,
          ruleId: 'rule:rent',
          version: RecurringRuleVersion(
            effectiveFrom: DateTime(2027, 1, 1),
            direction: PlanDirection.outflow,
            title: '房租',
            amount: const AmountPolicy.fixed(500000),
            recurrence: const RecurrenceSpec(
              interval: 2,
              unit: RecurrenceUnit.month,
            ),
            timingCertainty: TimingCertainty.fixed,
            commitment: CommitmentKind.committed,
          ),
        ),
      ]),
      now: now,
    );
    expect(
      view.flows
          .where(
            (flow) =>
                flow.spec.expectedAt == DateTime(2027, 1, 5) &&
                flow.state == FutureFlowState.superseded,
          )
          .length,
      1,
    );
    expect(
      view.flows.any(
        (flow) =>
            flow.spec.expectedAt == DateTime(2027, 2, 5) &&
            flow.state == FutureFlowState.planned,
      ),
      isTrue,
    );
  });
}
```

- [ ] **Step 2: 跑测试确认失败**

Run: `flutter test test/domain/planning_derive_test.dart`

Expected: FAIL，派生函数不存在。

- [ ] **Step 3: 实现派生**

`derivePlanning` 按以下顺序折叠 `evidence.decisions`：

1. 收集 `RecurringRuleCreated` 和 `RecurringRuleRevised` 的版本，按 `effectiveFrom` 排序；同一时间戳按 op 到达顺序以后者为准。
2. 收集 `RecurringRuleStopped`，记录每个规则的 `stoppedFrom`。
3. 收集 `FutureFlowAdded`、跳过、取消和结算关联。
4. 对每个规则按版本分段生成实例：

```dart
final anchor = versions.first.effectiveFrom;
for (var versionIndex = 0; versionIndex < versions.length; versionIndex++) {
  final version = versions[versionIndex];
  final segmentEnd = versionIndex + 1 < versions.length
      ? versions[versionIndex + 1].effectiveFrom
      : windowEnd;
  final hardEnd = [
    segmentEnd,
    windowEnd,
    version.endDate,
    stoppedFrom,
  ].whereType<DateTime>().reduce((a, b) => a.isBefore(b) ? a : b);
  final dates = occurrencesBetween(
    anchor: anchor,
    spec: version.recurrence,
    start: windowStart,
    end: hardEnd,
  ).where((date) => !date.isBefore(version.effectiveFrom));
  for (final date in dates) {
    final key = recurringOccurrenceKey(rule.id, date);
    generated[key] = PlannedFlowSpec(
      id: recurringFlowId(rule.id, date),
      direction: version.direction,
      title: version.title,
      amount: version.amount,
      timingCertainty: version.timingCertainty,
      commitment: version.commitment,
      categoryId: version.categoryId,
      accountId: version.accountId,
      counterparty: version.counterparty,
      expectedAt: date,
      sourceRuleId: rule.id,
      occurrenceKey: key,
    );
  }
}
```

由于 `generated` 以 `occurrenceKey` 为键，后生效版本会覆盖同一期尚未结算的预测字段，不会产生第二条实例。

同时为每个版本在自身有效区间内生成一个 `candidate` 集合。当前排期没有产出、但仍落在
预测窗口且未结算的候选，使用旧版本的 `PlannedFlowSpec` 生成
`FutureFlowState.superseded`；同一 `occurrenceKey` 已在当前排期中出现时不再添加旧实例。

5. 状态优先级：

```dart
FutureFlowState stateOf(PlannedFlowSpec spec, int settled) {
  if (cancelled.contains(spec.id)) return FutureFlowState.cancelled;
  if (skipped.contains(spec.id)) return FutureFlowState.skipped;
  if (settled >= spec.amount.expectedCents) return FutureFlowState.settled;
  if (settled > 0) return FutureFlowState.partiallySettled;
  final at = spec.expectedAt;
  return at != null && !at.isAfter(now)
      ? FutureFlowState.due
      : FutureFlowState.planned;
}
```

6. 按 `expectedAt` 升序排列，日期未知的按 `id` 排在最后；输出不可变列表。

在 `DerivationConfig` 增加：

```dart
this.planningPastMonths = 12,
this.planningAheadMonths = 24,

final int planningPastMonths;
final int planningAheadMonths;
```

并把二者加入 `copyWith`。

- [ ] **Step 4: 跑测试并提交**

```bash
flutter test test/domain/planning_derive_test.dart
flutter analyze
git add lib/domain/model/planning_view.dart lib/domain/derive_planning.dart \
  lib/domain/derivation_config.dart test/domain/planning_derive_test.dart
git commit -m "feat: 派生周期未来流水"
```

---

### Task 6: 结算关联与账户预测

**Files:**
- Create: `lib/domain/model/forecast_view.dart`
- Create: `lib/domain/forecast.dart`
- Test: `test/domain/forecast_test.dart`
- Modify: `test/domain/planning_derive_test.dart`

**Interfaces:**

- Consumes: `LedgerView`、`PlanningView`、`FutureFlowSettlementLinked`、`FutureFlowSettlementUnlinked`。
- Produces:

```dart
final class AccountForecast {
  const AccountForecast({
    required this.accountId,
    required this.currentBalanceCents,
    required this.endingBalanceCents,
    required this.minimumBalanceCents,
  });
}

final class ForecastView {
  const ForecastView({
    required this.from,
    required this.to,
    required this.expectedIncomeCents,
    required this.expectedExpenseCents,
    required this.unplacedIncomeCents,
    required this.unplacedExpenseCents,
    required this.accounts,
  });

  final DateTime from;
  final DateTime to;
  final int expectedIncomeCents;
  final int expectedExpenseCents;
  final int unplacedIncomeCents;
  final int unplacedExpenseCents;
  final List<AccountForecast> accounts;
}

ForecastView deriveForecast({
  required LedgerView ledger,
  required PlanningView planning,
  required DateTime from,
  required DateTime to,
});
```

- [ ] **Step 1: 写结算与预测测试**

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/derive.dart';
import 'package:flowledger/domain/derive_planning.dart';
import 'package:flowledger/domain/fold.dart';
import 'package:flowledger/domain/forecast.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/planning.dart';

final now = DateTime(2026, 11, 22, 12);

test('FC-01 预计支出不改变实际余额，只改变未来预测', () {
  final ledger = derive(fold([
    AccountClaimed(
      id: 'claim',
      deviceId: 'dev',
      recordedAt: now,
      accountId: 'acct:招商银行',
      name: '招商银行',
      type: AccountType.bankCard,
      openingBalanceCents: 1000000,
    ),
  ]));
  final planning = derivePlanning(
    fold([
      FutureFlowAdded(
        id: 'rent',
        deviceId: 'dev',
        recordedAt: now,
        spec: PlannedFlowSpec(
          id: 'rent',
          direction: PlanDirection.outflow,
          title: '房租',
          accountId: 'acct:招商银行',
          amount: const AmountPolicy.fixed(500000),
          timingCertainty: TimingCertainty.fixed,
          commitment: CommitmentKind.committed,
          expectedAt: DateTime(2026, 12, 5),
        ),
      ),
    ]),
    now: now,
  );
  final forecast = deriveForecast(
    ledger: ledger,
    planning: planning,
    from: now,
    to: DateTime(2027, 1, 1),
  );
  expect(ledger.balancesCents['acct:招商银行'], 1000000);
  expect(forecast.expectedExpenseCents, 500000);
  expect(forecast.accounts.single.endingBalanceCents, 500000);
  expect(forecast.accounts.single.minimumBalanceCents, 500000);
});

test('FC-02 实际流水结算后移出预测并支持超额', () {
  final planning = derivePlanning(
    fold([
      FutureFlowAdded(
        id: 'rent',
        deviceId: 'dev',
        recordedAt: now,
        spec: PlannedFlowSpec(
          id: 'rent',
          direction: PlanDirection.outflow,
          title: '房租',
          amount: const AmountPolicy.fixed(500000),
          timingCertainty: TimingCertainty.fixed,
          commitment: CommitmentKind.committed,
          expectedAt: DateTime(2026, 12, 5),
        ),
      ),
      FutureFlowSettlementLinked(
        id: 'link',
        deviceId: 'dev',
        recordedAt: now,
        futureFlowId: 'rent',
        txnId: 'txn:rent',
        amountCents: 520000,
      ),
    ]),
    now: now,
  );
  expect(planning.flows.single.settledCents, 520000);
  expect(planning.flows.single.state, FutureFlowState.settled);
});
```

- [ ] **Step 2: 跑测试确认失败**

Run: `flutter test test/domain/forecast_test.dart`

Expected: FAIL，`deriveForecast` 不存在。

- [ ] **Step 3: 实现结算与预测**

结算关联先按 `(futureFlowId, txnId)` 应用，`FutureFlowSettlementUnlinked` 删除同一键。`FutureFlow.settledCents` 等于所有正向关联金额之和，允许大于预计金额。

`deriveForecast` 只读取以下状态的流水：

```dart
const countedStates = {
  FutureFlowState.planned,
  FutureFlowState.due,
  FutureFlowState.partiallySettled,
};
```

未结算余额：

```dart
final remaining = flow.spec.amount.expectedCents - flow.settledCents;
if (remaining <= 0) continue;
```

日期未知的流水只累加 `unplacedIncomeCents` / `unplacedExpenseCents`。有日期的流水限定在 `[from, to)`，按 `accountId` 加入对应账户预测；账户初始余额取 `ledger.balancesCents`，逐笔应用方向后计算最低余额。

- [ ] **Step 4: 跑测试并提交**

```bash
flutter test test/domain/forecast_test.dart test/domain/planning_derive_test.dart
flutter analyze
git add lib/domain/model/forecast_view.dart lib/domain/forecast.dart \
  test/domain/forecast_test.dart test/domain/planning_derive_test.dart
git commit -m "feat: 增加结算关联与账户预测"
```

---

### Task 7: 会话加载计划视图

**Files:**
- Modify: `lib/application/session/ledger_session.dart`
- Create: `test/support/planning_test_support.dart`
- Test: `test/application/planning_session_test.dart`

**Interfaces:**

- `LedgerSession` 新增：

```dart
PlanningView get planning;
ForecastView forecast(DateTime from, DateTime to);
```

- `PlanningView` 与实际 `LedgerView` 在同一次 `load()` / `reload()` 中重算。

- [ ] **Step 1: 写会话测试**

创建 `test/support/planning_test_support.dart`：

```dart
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/infra/store/memory_store.dart';

final class PlanningTestClock implements Clock {
  PlanningTestClock(this.value);
  DateTime value;

  @override
  DateTime now() => value;
}

final class PlanningTestIdGen implements IdGen {
  var _next = 0;

  @override
  String newId() => 'id-${_next++}';
}

Future<(LedgerSession, PlanningTestClock)> planningSession({
  DateTime? now,
}) async {
  final clock = PlanningTestClock(now ?? DateTime(2026, 11, 22, 12));
  final session = LedgerSession(
    store: MemoryStore(),
    clock: clock,
    idGen: PlanningTestIdGen(),
    deviceId: 'test',
  );
  await session.load();
  return (session, clock);
}
```

创建 `test/application/planning_session_test.dart`：

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/planning.dart';

import '../support/planning_test_support.dart';

final now = DateTime(2026, 11, 22, 12);

test('PS-01 追加未来流水后实际账本不变且计划刷新', () async {
  final (session, _) = await planningSession(now: now);
  final beforeTxns = session.view.txns.length;
  final beforeAssets = session.view.assetsCents;

  await session.run((tx) async {
    tx.append(
      (id, recordedAt) => FutureFlowAdded(
        id: id,
        deviceId: tx.deviceId,
        recordedAt: recordedAt,
        spec: PlannedFlowSpec(
          id: id,
          direction: PlanDirection.inflow,
          title: '奖金',
          amount: const AmountPolicy.fixed(100000),
          timingCertainty: TimingCertainty.likely,
          commitment: CommitmentKind.discretionary,
          expectedAt: DateTime(2026, 12, 20),
        ),
      ),
    );
  });

  expect(session.view.txns.length, beforeTxns);
  expect(session.view.assetsCents, beforeAssets);
  expect(session.planning.flows.single.spec.title, '奖金');
  expect(
    session.forecast(now, DateTime(2027, 1, 1)).expectedIncomeCents,
    100000,
  );
});
```

- [ ] **Step 2: 跑测试确认失败**

Run: `flutter test test/application/planning_session_test.dart`

Expected: FAIL，`PlanningView`、`planning` 或 `forecast` 未定义。

- [ ] **Step 3: 实现会话集成**

```dart
PlanningView _planning = PlanningView.empty();

PlanningView get planning => _planning;

ForecastView forecast(DateTime from, DateTime to) => deriveForecast(
  ledger: _view,
  planning: _planning,
  from: from,
  to: to,
);

void _rebuildViews() {
  final now = _clock.now();
  _view = derive(_evidence, _config);
  _planning = derivePlanning(
    _evidence,
    now: now,
    pastMonths: _config.planningPastMonths,
    aheadMonths: _config.planningAheadMonths,
  );
}
```

把 `load()`、`reload()`、`rewriteStore()` 和 `run()` 成功后的 `_view = derive(...)` 替换为 `_rebuildViews()`。

- [ ] **Step 4: 跑 analyze**

Run: `flutter analyze`

Expected: 通过；测试跳过状态在本任务接受，最终提交留到 Task 8。

---

### Task 8: 计划写用例与歧义结算候选

**Files:**
- Create: `lib/application/usecases/planning.dart`
- Create: `lib/domain/rules/plan_match.dart`
- Modify: `test/support/planning_test_support.dart`
- Test: `test/application/planning_test.dart`
- Test: `test/domain/plan_match_test.dart`
- Modify: `test/application/planning_session_test.dart`

**Interfaces:**

- `PlanningUseCase`：

```dart
final class PlanningUseCase {
  const PlanningUseCase({required this.session});
  final LedgerSession session;

  Future<String> addFutureFlow({
    required PlanDirection direction,
    required String title,
    required int amountCents,
    DateTime? expectedAt,
    DateTime? expectedFrom,
    DateTime? expectedTo,
    String? categoryId,
    String? accountId,
    String counterparty = '',
    TimingCertainty timingCertainty = TimingCertainty.likely,
    CommitmentKind commitment = CommitmentKind.discretionary,
  });

  Future<String> createRecurring({
    required PlanDirection direction,
    required String title,
    required int amountCents,
    required DateTime firstDueAt,
    required RecurrenceSpec recurrence,
    DateTime? endDate,
    String? categoryId,
    String? accountId,
    String counterparty = '',
    bool autoDebit = false,
    TimingCertainty timingCertainty = TimingCertainty.fixed,
    CommitmentKind commitment = CommitmentKind.committed,
  });

  Future<void> reviseRecurring({
    required String ruleId,
    required DateTime effectiveFrom,
    required PlanDirection direction,
    required String title,
    required int amountCents,
    required RecurrenceSpec recurrence,
    DateTime? endDate,
    String? categoryId,
    String? accountId,
    String counterparty = '',
    bool autoDebit = false,
    TimingCertainty timingCertainty = TimingCertainty.fixed,
    CommitmentKind commitment = CommitmentKind.committed,
  });

  Future<void> stopRecurring(String ruleId, {required DateTime effectiveFrom});
  Future<void> skipFutureFlow(String futureFlowId);
  Future<void> cancelFutureFlow(String futureFlowId);
  Future<void> linkSettlement({
    required String futureFlowId,
    required String txnId,
    required int amountCents,
  });
  Future<void> unlinkSettlement({
    required String futureFlowId,
    required String txnId,
  });
}
```

- 匹配规则：

```dart
final class SettlementCandidate {
  const SettlementCandidate({
    required this.txn,
    required this.sameAccount,
    required this.sameAmount,
    required this.dayDistance,
  });
}

List<SettlementCandidate> settlementCandidates({
  required FutureFlow flow,
  required Iterable<Txn> txns,
});
```

- [ ] **Step 1: 写用例测试**

在 `test/support/planning_test_support.dart` 追加：

```dart
Future<(LedgerSession, PlanningTestClock)> planningSessionWithExpense(
  int amountCents,
) async {
  final (session, clock) = await planningSession();
  await AddTxnUseCase(session: session).call(
    accountHint: '零钱',
    amountCents: amountCents,
    flow: FlowKind.expense,
    direction: Direction.outflow,
    occurredAt: DateTime(2026, 12, 5),
    counterparty: '房东',
    description: '房租',
  );
  await PlanningUseCase(session: session).addFutureFlow(
    direction: PlanDirection.outflow,
    title: '房租',
    amountCents: 500000,
    expectedAt: DateTime(2026, 12, 5),
    counterparty: '房东',
  );
  return (session, clock);
}
```

该 helper 需要增加导入：

```dart
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/planning.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/planning.dart';
```

创建 `test/application/planning_test.dart`：

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/usecases/planning.dart';
import 'package:flowledger/domain/model/planning.dart';

import '../support/planning_test_support.dart';

test('PU-01 创建个人计划不改实际账本，类别方向必须一致', () async {
  final (session, _) = await planningSession();
  final usecase = PlanningUseCase(session: session);
  await usecase.addFutureFlow(
    direction: PlanDirection.outflow,
    title: '保险',
    amountCents: 120000,
    expectedAt: DateTime(2026, 12, 20),
    categoryId: 'cat:expense.other',
  );
  expect(session.planning.flows.single.spec.title, '保险');
  expect(session.view.txns, isEmpty);
  expect(session.view.balancesCents, isEmpty);

  expect(
    () => usecase.addFutureFlow(
      direction: PlanDirection.outflow,
      title: '错误',
      amountCents: 100,
      expectedAt: DateTime(2026, 12, 21),
      categoryId: 'cat:income.salary',
    ),
    throwsArgumentError,
  );
});

test('PU-02 周期创建、修订和停止', () async {
  final (session, clock) = await planningSession();
  final usecase = PlanningUseCase(session: session);
  final id = await usecase.createRecurring(
    direction: PlanDirection.outflow,
    title: '房租',
    amountCents: 500000,
    firstDueAt: DateTime(2026, 12, 5),
    recurrence: const RecurrenceSpec(
      interval: 1,
      unit: RecurrenceUnit.month,
    ),
  );
  expect(session.planning.ruleById(id), isNotNull);
  clock.value = DateTime(2026, 12, 10);
  await usecase.reviseRecurring(
    ruleId: id,
    effectiveFrom: DateTime(2027, 1, 1),
    direction: PlanDirection.outflow,
    title: '房租',
    amountCents: 550000,
    recurrence: const RecurrenceSpec(
      interval: 1,
      unit: RecurrenceUnit.month,
    ),
  );
  final january = session.planning.flows.singleWhere(
    (flow) => flow.spec.expectedAt == DateTime(2027, 1, 5),
  );
  expect(january.spec.amount.expectedCents, 550000);
});

test('PU-03 结算金额不能超过真实流水', () async {
  final (session, _) = await planningSessionWithExpense(520000);
  final usecase = PlanningUseCase(session: session);
  final flowId = session.planning.flows.single.spec.id;
  final txnId = session.view.txns.single.id;
  expect(
    () => usecase.linkSettlement(
      futureFlowId: flowId,
      txnId: txnId,
      amountCents: 520001,
    ),
    throwsArgumentError,
  );
  await usecase.linkSettlement(
    futureFlowId: flowId,
    txnId: txnId,
    amountCents: 520000,
  );
  expect(session.planning.flows.single.state, FutureFlowState.settled);
  expect(session.planning.flows.single.settledCents, 520000);
});
```

- [ ] **Step 2: 写歧义候选测试**

```dart
test('PMT-01 同金额同账户同方向两笔不自动选唯一候选', () {
  final flow = futureRent(expectedCents: 500000, at: DateTime(2026, 12, 5));
  final candidates = settlementCandidates(
    flow: flow,
    txns: [
      expense('a', DateTime(2026, 12, 5), 500000),
      expense('b', DateTime(2026, 12, 6), 500000),
    ],
  );
  expect(candidates, hasLength(2));
  expect(candidates.every((candidate) => candidate.sameAmount), isTrue);
});
```

- [ ] **Step 3: 跑测试确认失败**

```bash
flutter test test/application/planning_test.dart
flutter test test/domain/plan_match_test.dart
```

Expected: FAIL，`PlanningUseCase` 与 `settlementCandidates` 不存在。

- [ ] **Step 4: 实现用例**

所有写入走 `session.run`，并在 append 前完成校验：

```dart
if (title.trim().isEmpty) throw ArgumentError('名称不能为空');
if (amountCents <= 0) throw ArgumentError('金额必须大于 0');
if (recurrence.interval <= 0) throw ArgumentError('周期必须大于 0');
final category = session.view.categories.byId(categoryId);
if (categoryId != null &&
    (category == null || session.view.categories.isArchived(categoryId))) {
  throw ArgumentError('类目不存在或已停用');
}
if (categoryId != null) {
  final expected = direction == PlanDirection.inflow
      ? CategoryKind.income
      : CategoryKind.expense;
  if (category!.kind != expected) throw ArgumentError('类目方向不一致');
}
if (accountId != null &&
    !session.view.accounts.any((account) => account.id == accountId)) {
  throw ArgumentError('账户不存在');
}
```

`createRecurring` 的 `ruleId` 取新建 op 的 id：

```dart
late String ruleId;
await session.run((tx) async {
  tx.append((id, now) {
    ruleId = id;
    return RecurringRuleCreated(
      id: id,
      deviceId: tx.deviceId,
      recordedAt: now,
      ruleId: id,
      version: RecurringRuleVersion(
        effectiveFrom: firstDueAt,
        direction: direction,
        title: title.trim(),
        amount: AmountPolicy.fixed(amountCents),
        recurrence: recurrence,
        timingCertainty: timingCertainty,
        commitment: commitment,
        categoryId: categoryId,
        accountId: accountId,
        counterparty: counterparty.trim(),
        autoDebit: autoDebit,
        endDate: endDate,
      ),
    );
  });
});
return ruleId;
```

`linkSettlement` 必须检查：

- 未来流水存在且不是跳过/取消/已结清；
- 真实流水存在、未删除且方向一致；
- 不限制关联总额是否超过 `expectedCents` / `maxCents`；超过预计金额是预测偏差，不禁止；
- 同一条真实流水的所有关联金额之和不超过 `txn.amountCents`；
- 同一 `(futureFlowId, txnId)` 已存在时抛 `ArgumentError('已建立结算关联')`。

`settlementCandidates`：

- 同方向；
- `flow.accountId == null || flow.accountId == txn.accountId`；
- 日期差不超过 3 天；
- 金额差额不超过 `max(10000 分, expectedCents * 5%)`；优先精确等于
  `expectedCents`。因此 5000 元预计房租与 5200 元实际扣款仍能成为候选；
- 标题或对方与 `counterparty/title` 有交集时提高排序，但不参与硬过滤。

- [ ] **Step 5: 跑测试并提交**

```bash
flutter test test/application/planning_test.dart \
  test/application/planning_session_test.dart \
  test/domain/plan_match_test.dart
flutter analyze
git add lib/application/usecases/planning.dart lib/domain/rules/plan_match.dart \
  test/application/planning_test.dart test/application/planning_session_test.dart \
  test/domain/plan_match_test.dart lib/application/session/ledger_session.dart
git commit -m "feat: 增加未来计划写入与结算关联"
```

---

### Task 9: 未来收支页面

**Files:**
- Create: `lib/ui/pages/planning_page.dart`
- Create: `lib/ui/widgets/planning_entry_dialog.dart`
- Modify: `lib/ui/pages/settings_page.dart:270-292`
- Test: `test/ui/planning_page_test.dart`

**Interfaces:**

- Consumes: `LedgerSession.planning`、`LedgerSession.forecast(from, to)`、`PlanningUseCase`。
- Produces:

```dart
final class PlanningPage extends StatefulWidget {
  const PlanningPage({
    super.key,
    required this.session,
    this.onChanged,
  });
}

final class PlanningEntryInput {
  const PlanningEntryInput({
    required this.direction,
    required this.title,
    required this.amountCents,
    required this.firstDueAt,
    required this.repeat,
    required this.recurrence,
    this.endDate,
    this.categoryId,
    this.accountId,
  });
}

Future<PlanningEntryInput?> showPlanningEntryDialog(
  BuildContext context, {
  required LedgerView view,
  required DateTime now,
});
```

页面布局：

- AppBar：`未来收支`；
- 顶部汇总：未来 30 天预计收入、预计支出、“日期未定”数量；
- 顶部汇总同时显示未来 30 天最低账户余额及对应账户名；
- 分区：`即将发生`、`日期未定`、`已结算/已跳过`；
- 行：标题、日期或“日期未定”、账户/类目、金额、状态；
- FAB：`添加未来收支`；
- 条目菜单：`跳过`、`取消`、`关联流水`（Task 10 接匹配候选，本任务先显示可用候选数量，无候选时禁用）。

- [ ] **Step 1: 写页面测试**

```dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/usecases/planning.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/ui/pages/planning_page.dart';
import 'package:flowledger/ui/pages/settings_page.dart';
import 'package:flowledger/infra/device/unsupported_device_bridge.dart';

import '../support/planning_test_support.dart';

testWidgets('PP-01 设置页可进入未来收支并显示预计流水', (tester) async {
  final (session, _) = await planningSession();
  await PlanningUseCase(session: session).addFutureFlow(
    direction: PlanDirection.outflow,
    title: '下月房租',
    amountCents: 500000,
    expectedAt: DateTime(2026, 12, 5),
  );

  await tester.pumpWidget(
    MaterialApp(home: PlanningPage(session: session)),
  );
  await tester.pumpAndSettle();

  expect(find.text('未来收支'), findsOneWidget);
  expect(find.text('下月房租'), findsOneWidget);
  expect(find.textContaining('5000.00'), findsWidgets);
  expect(find.byKey(const ValueKey('planning-add')), findsOneWidget);
});
```

在同一测试文件增加“设置入口”测试，直接 pump `SettingsPage`：

```dart
testWidgets('PP-02 设置账本区显示未来收支入口', (tester) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SettingsPage(
          opCount: 0,
          dataDirectory: '/tmp/ledger',
          device: const UnsupportedDeviceBridge(),
          session: session,
          showAppBar: false,
        ),
      ),
    ),
  );
  await tester.scrollUntilVisible(
    find.byKey(const ValueKey('settings-planning')),
    300,
  );
  expect(find.text('未来收支'), findsOneWidget);
});
```

- [ ] **Step 2: 跑测试确认失败**

Run: `flutter test test/ui/planning_page_test.dart`

Expected: FAIL，页面与设置入口不存在。

- [ ] **Step 3: 实现页面和对话框**

页面使用现有 `LedgerGlassCard` / `LedgerListTile` / `Money`，不新增主题组件。核心数据：

```dart
final forecast = widget.session.forecast(
  widget.session.now,
  widget.session.now.add(const Duration(days: 30)),
);
final flows = widget.session.planning.flows;
```

设置页“账本”区在“收支类型”之后插入：

```dart
LedgerGlassCard(
  child: LedgerListTile(
    key: const ValueKey('settings-planning'),
    leading: const Icon(Icons.event_repeat_outlined),
    title: Text('未来收支', style: theme.settingsCardTitle),
    subtitle: Text('周期账单、预计收入与未来现金流', style: theme.settingsCaption),
    trailing: const Icon(Icons.chevron_right),
    onTap: () => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PlanningPage(
          session: session!,
          onChanged: onChanged,
        ),
      ),
    ),
  ),
),
```

对话框字段与默认值：

- 方向：支出 / 收入；
- 名称；
- 金额；
- 日期；
- 账户下拉，含“暂不指定”；
- 类目选择，沿用 `CategoryGrid`；
- 是否重复；
- 重复选项：每周、每月、每 3 个月、每半年、每年；
- 重复结束日可选。

保存时：

```dart
if (input.repeat) {
  await usecase.createRecurring(
    direction: input.direction,
    title: input.title,
    amountCents: input.amountCents,
    firstDueAt: input.firstDueAt,
    recurrence: input.recurrence,
    endDate: input.endDate,
    categoryId: input.categoryId,
    accountId: input.accountId,
  );
} else {
  await usecase.addFutureFlow(
    direction: input.direction,
    title: input.title,
    amountCents: input.amountCents,
    expectedAt: input.firstDueAt,
    categoryId: input.categoryId,
    accountId: input.accountId,
  );
}
```

操作完成后必须执行：

```dart
setState(() {});
widget.onChanged?.call();
```

- [ ] **Step 4: 跑 UI 与回归**

```bash
flutter test test/ui/planning_page_test.dart test/app/app_navigation_test.dart
flutter analyze
```

Expected: 全部 PASS。

- [ ] **Step 5: 提交**

```bash
git add lib/ui/pages/planning_page.dart lib/ui/widgets/planning_entry_dialog.dart \
  lib/ui/pages/settings_page.dart test/ui/planning_page_test.dart
git commit -m "feat: 增加未来收支页面"
```

---

### Task 10: 结算候选与手动关联

**Files:**
- Modify: `lib/ui/pages/planning_page.dart`
- Modify: `lib/application/usecases/planning.dart`
- Test: `test/ui/planning_page_test.dart`
- Test: `test/application/planning_test.dart`

**Interfaces:**

- Consumes: `settlementCandidates`、`PlanningUseCase.linkSettlement`。
- Produces page-level method:

```dart
Future<void> _chooseSettlement(FutureFlow flow);
```

- [ ] **Step 1: 写候选 UI 测试**

```dart
testWidgets('PP-03 到期流水显示匹配候选，点击后建立关联', (tester) async {
  final session = await planningSessionWithExpense(520000);
  await tester.pumpWidget(
    MaterialApp(home: PlanningPage(session: session)),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('planning-flow-menu:f1')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('关联流水'));
  await tester.pumpAndSettle();
  expect(find.text('房租 · 5200.00'), findsOneWidget);
  await tester.tap(find.text('确认关联'));
  await tester.pumpAndSettle();
  expect(find.text('已结算'), findsOneWidget);
  expect(session.view.txns.single.amountCents, 520000);
});
```

- [ ] **Step 2: 跑测试确认失败**

Run: `flutter test test/ui/planning_page_test.dart --plain-name "PP-03"`

Expected: FAIL，菜单或候选弹层不存在。

- [ ] **Step 3: 实现候选弹层**

对选中的未来流水：

```dart
final candidates = settlementCandidates(
  flow: flow,
  txns: widget.session.view.txns,
);
```

候选弹层每个条目显示日期、流水标题、账户、金额和“同额/差额”提示。只有一个候选时仍需用户点“确认关联”；多个候选全部列出，不默认选中。默认关联金额：

```dart
final amount = txn.amountCents;
```

金额输入框默认使用整笔真实流水金额，允许用户改成更小的分摊金额，上限为真实流水金额；
默认值不截到预计余额，因此 5200 元实际付款关联 5000 元预计支出时仍保留完整的 200
元预测偏差。用户确认后调用 `linkSettlement`，并刷新页面。无候选时菜单项禁用并显示
“没有匹配的真实流水”。

- [ ] **Step 4: 跑测试并提交**

```bash
flutter test test/ui/planning_page_test.dart test/application/planning_test.dart
flutter analyze
git add lib/ui/pages/planning_page.dart lib/application/usecases/planning.dart \
  test/ui/planning_page_test.dart test/application/planning_test.dart
git commit -m "feat: 支持关联实际流水结算计划"
```

---

### Task 11: 文档、回归与收尾

**Files:**
- Modify: `README.md`
- Modify: `TODO.md`
- Test: full suite

**Interfaces:**

- README 增加未来收支能力说明；
- TODO 的 P2.7 标记已完成的基础范围，并链接设计规格与本计划；
- 全量测试和 analyze 必须通过。

- [ ] **Step 1: 更新 README**

在功能列表中增加：

```markdown
- **未来收支**：可记录一次性预计收入和支出，也可设置每周、每月、每 3 个月、每半年或每年的周期项目；未来计划独立于实际余额与报表，实际流水出现后可手动关联结算，并可按账户查看未来 30 天预测。
```

在操作说明中增加：

```markdown
9. 设置 → 未来收支可以添加预计收支或周期项目；到期的实际流水在“关联流水”里确认，未匹配时不会自动计入已发生。
```

- [ ] **Step 2: 更新 TODO**

把 P2.7 前三条改成已完成，并保留后续范围：

```markdown
- 已完成基础模型、周期规则、未来流水、结算关联和最小查看页，见
  `docs/superpowers/specs/2026-11-22-future-flow-and-budget-model-design.md`
  与 `docs/superpowers/plans/2026-11-22-future-flow-and-recurring-plan.md`。
- 剩余：预算封套、应收应付统一视图、订阅通知自动识别、提醒调度与年付折算展示。
```

不删除 TODO 中尚未交付的详细条目；只把已经实现的部分移到“已完成基础模型”说明。

- [ ] **Step 3: 全量回归**

```bash
flutter test
flutter analyze
git diff --check
```

Expected:

- 全部测试 PASS；
- analyze 无 warning/error；
- diff check 无空白错误。

- [ ] **Step 4: 最终提交**

```bash
git add README.md TODO.md
git commit -m "docs: 更新未来收支能力说明"
```

---

## Spec Coverage for This Plan

| 规格章节 | 本计划任务 |
|---|---|
| 实际账本与未来计划分离 | Task 1、5、6、7 |
| `FutureFlow` 与日期未定 | Task 2、5、9 |
| `RecurringRule` 与版本 | Task 2、4、5、8 |
| 本地日历推进与月末 | Task 3 |
| 规则修订、跳过、取消 | Task 5、8 |
| 结算关联与部分/超额结算 | Task 6、8、10 |
| 账户预测 | Task 6、7、9 |
| 实际报表不受计划影响 | Task 1、5、6、7 |
| 追加式 op 与重放 | Task 4、5、7 |
| 最小用户入口 | Task 9、10 |

`BudgetEnvelope`、预算视图和 `ClaimObligation` 统一视图由后续计划覆盖。本计划中的
`PlanningView` 与 `ForecastView` 接口必须保持可扩展，不能把预算字段提前塞入
`FutureFlow` 或 `Txn`。
