# Budget Envelope Skeleton Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a usable recurring budget skeleton that derives the current day/week/month/year envelope from actual transactions and open future flows without changing real balances or reports.

**Architecture:** Persist append-only budget plan ops, derive a current-period `BudgetEnvelope` from the existing ledger and planning views, and expose it through a settings page. Actual, committed, forecast, and available amounts stay separate so settled flows are never counted twice.

**Tech Stack:** Dart, Flutter, append-only op log, in-memory and file stores, Flutter widget tests.

**Spec:** `docs/superpowers/specs/2026-11-22-future-flow-and-budget-model-design.md`

## Global Constraints

- Money is represented as integer cents.
- Budgets never change `LedgerView.balancesCents`, assets, transactions, or `LedgerReport`.
- Budget periods use local calendar boundaries and half-open ranges.
- Only `actualCents`, `committedCents`, or `forecastCents` receives a flow; they are mutually exclusive.
- Settled future flows contribute only their unsettled remainder, while the corresponding actual transaction is counted through the ledger.
- The first version supports day, week, month, and year periods, total or category scope, and `rolloverPolicy: none`.

---

### Task 1: Budget model and local calendar periods

**Files:**
- Create: `lib/domain/model/budget.dart`
- Create: `test/domain/budget_model_test.dart`

**Interfaces:**
- Produces: `BudgetPeriodUnit`, `BudgetScope`, `BudgetRolloverPolicy`, `BudgetPlanVersion`, `BudgetPlan`.
- Produces: `BudgetPeriod budgetPeriodContaining(DateTime anchor, BudgetPeriodUnit unit, DateTime at)`.
- Produces: `BudgetEnvelope` fields `actualCents`, `committedCents`, `forecastCents`, `availableCents`, and `freeAfterCommittedCents`.

- [ ] **Step 1: Write failing model and boundary tests**

```dart
test('BM-01 月预算跨年按本地日历推进', () {
  final period = budgetPeriodContaining(
    DateTime(2026, 12, 15),
    BudgetPeriodUnit.month,
    DateTime(2027, 1, 8),
  );
  expect(period.start, DateTime(2027, 1, 1));
  expect(period.end, DateTime(2027, 2, 1));
});

test('BM-02 周预算从周一开始且左闭右开', () {
  final period = budgetPeriodContaining(
    DateTime(2026, 11, 23),
    BudgetPeriodUnit.week,
    DateTime(2026, 11, 29, 23, 59),
  );
  expect(period.start, DateTime(2026, 11, 23));
  expect(period.end, DateTime(2026, 11, 30));
});
```

- [ ] **Step 2: Verify red**

Run: `flutter test test/domain/budget_model_test.dart`
Expected: FAIL because `budget.dart` does not exist.

- [ ] **Step 3: Implement the immutable model and period helper**

Use `Period` with `contains(DateTime at) => !at.isBefore(start) && at.isBefore(end)`. Normalize day to midnight, week to Monday, month to the first, and year to January 1. Return the normalized plan anchor from `budgetPlanAnchor`; reject an `at` earlier than the anchor.

- [ ] **Step 4: Verify green**

Run: `flutter test test/domain/budget_model_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/domain/model/budget.dart test/domain/budget_model_test.dart
git commit -m "feat: 新增预算周期模型"
```

### Task 2: Append-only budget operations and use case

**Files:**
- Modify: `lib/domain/model/op.dart`
- Create: `lib/application/usecases/budget.dart`
- Create: `test/domain/budget_op_test.dart`
- Create: `test/application/budget_test.dart`

**Interfaces:**
- Consumes: `BudgetPlan`, `BudgetPlanVersion`, and period helpers from Task 1.
- Produces: `BudgetPlanCreated`, `BudgetPlanRevised`, and `BudgetPlanClosed` ops.
- Produces: `BudgetUseCase.create`, `.revise`, and `.close`.

```dart
Future<String> create({
  required PlanDirection direction,
  required BudgetPeriodUnit period,
  required BudgetScope scope,
  required int allocatedCents,
  String? categoryId,
  DateTime? anchorDate,
});
```

- [ ] **Step 1: Write failing op round-trip and use-case tests**

```dart
test('BO-01 预算创建 op JSON 往返', () {
  final op = BudgetPlanCreated(
    id: 'op',
    deviceId: 'dev',
    recordedAt: DateTime(2026, 11, 23),
    planId: 'budget',
    version: BudgetPlanVersion(
      effectiveFrom: DateTime(2026, 11, 1),
      direction: PlanDirection.outflow,
      scope: BudgetScope.total,
      allocatedCents: 500000,
    ),
  );
  expect(Op.fromJson(op.toJson()).kind, OpKind.budgetPlanCreated);
});

test('BU-01 创建类目预算后当前期额度可读', () async {
  final (session, _) = await planningSession();
  final id = await BudgetUseCase(session: session).create(
    direction: PlanDirection.outflow,
    period: BudgetPeriodUnit.month,
    scope: BudgetScope.category,
    allocatedCents: 120000,
    categoryId: 'cat:expense.food',
    anchorDate: DateTime(2026, 11, 10),
  );
  expect(session.budgetNow.envelopes.single.planId, id);
  expect(session.budgetNow.envelopes.single.allocatedCents, 120000);
});
```

- [ ] **Step 2: Verify red**

Run: `flutter test test/domain/budget_op_test.dart test/application/budget_test.dart`
Expected: FAIL because budget op and use-case symbols are missing.

- [ ] **Step 3: Implement ops and validation**

Add enum values and JSON routing. `create` normalizes `anchorDate ?? session.now` through `budgetPlanAnchor`, verifies amount `>= 0`, verifies a category exists and matches `PlanDirection`, and appends `BudgetPlanCreated`. `revise` appends a complete version at the requested effective date. `close` appends `BudgetPlanClosed`.

- [ ] **Step 4: Verify green and commit**

Run: `flutter test test/domain/budget_op_test.dart test/application/budget_test.dart`
Expected: PASS.

```bash
git add lib/domain/model/op.dart lib/application/usecases/budget.dart test/domain/budget_op_test.dart test/application/budget_test.dart
git commit -m "feat: 新增预算写入与追加式 op"
```

### Task 3: Derive actual, committed, forecast, and available amounts

**Files:**
- Create: `lib/domain/model/budget_view.dart`
- Create: `lib/domain/derive_budget.dart`
- Modify: `lib/application/session/ledger_session.dart`
- Create: `test/domain/budget_derive_test.dart`

**Interfaces:**
- Consumes: budget ops, `LedgerView`, `PlanningView`, and `BudgetPlan`.
- Produces: `BudgetView budgetViewAt(Evidence evidence, LedgerView ledger, PlanningView planning, DateTime at)`.
- Produces: `LedgerSession.budgetNow`.

- [ ] **Step 1: Write failing derivation tests**

```dart
test('BD-01 实际、承诺和预计金额分桶且不重复', () async {
  // Actual expense 800, committed planned expense 500, discretionary 200.
  // Expect actual 800, committed 500, forecast 200, available 1200,
  // freeAfterCommitted 700 for a 2000 budget.
});

test('BD-02 父类目预算包含子类目实际流水', () async {
  // Budget cat:expense.food, transaction cat:expense.food.lunch.
  // Expect actualCents == transaction personal expense.
});

test('BD-03 未来计划不改变实际账本', () async {
  // Compare txns, balances, report before and after adding budget/future flow.
});
```

- [ ] **Step 2: Verify red**

Run: `flutter test test/domain/budget_derive_test.dart`
Expected: FAIL because `derive_budget.dart` is missing.

- [ ] **Step 3: Implement derivation**

Select the latest plan version effective at `at`; skip closed or ended plans. For each current period, count effective ledger effects in the matching direction, category subtree, and half-open period. Count open future flows by `commitment`: committed to `committedCents`, discretionary to `forecastCents`, using only `expected - settled`. Use `expectedAt ?? expectedWindow.from`; date-unknown flows remain outside the current envelope.

Add `BudgetView` to `LedgerSession` and recompute it after every reload.

- [ ] **Step 4: Verify green and commit**

Run: `flutter test test/domain/budget_derive_test.dart test/application/planning_session_test.dart`
Expected: PASS.

```bash
git add lib/domain/model/budget_view.dart lib/domain/derive_budget.dart lib/application/session/ledger_session.dart test/domain/budget_derive_test.dart
git commit -m "feat: 派生预算实际与预测金额"
```

### Task 4: Budget page and settings entry

**Files:**
- Create: `lib/ui/pages/budget_page.dart`
- Create: `lib/ui/widgets/budget_entry_dialog.dart`
- Modify: `lib/ui/pages/settings_page.dart`
- Create: `test/ui/budget_page_test.dart`

**Interfaces:**
- Consumes: `BudgetUseCase`, `LedgerSession.budgetNow`, category tree, and ledger accounts.
- Produces: settings key `settings-budget`, add key `budget-add`, page title `预算`, and budget row keys `budget-plan:<id>`.

- [ ] **Step 1: Write failing page tests**

```dart
testWidgets('BP-01 预算页显示四类金额', (tester) async {
  // Seed a 2000 monthly total budget, 800 actual, 500 committed, 200 forecast.
  // Expect text for 已用, 已承诺, 预计, 可用, and 扣除承诺后可用.
});

testWidgets('BP-02 设置账本区显示预算入口', (tester) async {
  // Scroll to settings-budget and expect title 预算.
});
```

- [ ] **Step 2: Verify red**

Run: `flutter test test/ui/budget_page_test.dart`
Expected: FAIL because `BudgetPage` does not exist.

- [ ] **Step 3: Implement the page and dialog**

The page groups expense and income envelopes, shows period range, progress, and the five financial values. The dialog supports direction, day/week/month/year, total/category, amount, and category selection. Closing a plan uses a confirmation dialog.

- [ ] **Step 4: Verify green and commit**

Run: `flutter test test/ui/budget_page_test.dart test/ui/planning_page_test.dart`
Expected: PASS.

```bash
git add lib/ui/pages/budget_page.dart lib/ui/widgets/budget_entry_dialog.dart lib/ui/pages/settings_page.dart test/ui/budget_page_test.dart
git commit -m "feat: 新增预算页面"
```

### Task 5: Documentation and full regression

**Files:**
- Modify: `TODO.md`
- Modify: `README.md`

**Interfaces:**
- Consumes all earlier tasks.
- Produces user-facing documentation and an accurate remaining P2.8 scope.

- [ ] **Step 1: Update P2.8 status**

Mark the skeleton complete and retain rollover, custom recurring rules, budget alerts, history adjustment, and cross-period carryover as remaining.

- [ ] **Step 2: Update README**

Document settings → 预算 and the meaning of actual, committed, forecast, and available.

- [ ] **Step 3: Run full verification**

Run: `flutter analyze`
Run: `flutter test`
Expected: zero analyzer issues and zero test failures.

- [ ] **Step 4: Commit**

```bash
git add TODO.md README.md
git commit -m "docs: 记录预算骨架"
```
