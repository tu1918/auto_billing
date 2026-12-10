# Home Toolbar and Batch Mode Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a configurable dropdown/flat home toolbar and batch operations for transactions, accounts, and report classification.

**Architecture:** Persist toolbar configuration in `UiPrefsUseCase`; render it from a dedicated widget on `HomePage`. Each page owns its own selection state while `HomePage` toggles batch mode and supplies action callbacks. Account merging uses a batch use case that appends multiple `AccountMerged` ops in one ledger transaction.

**Tech Stack:** Flutter/Material, Dart, existing `LedgerSession`, JSON UI prefs, widget tests.

**Spec:** `docs/superpowers/specs/2026-12-10-home-toolbar-batch-mode-design.md`

## Global Constraints

- Default toolbar order is `notifications, themeEdit, recurring, batch`.
- Default toolbar layout is `dropdown`.
- Theme editing is never started by long press.
- Report classification only changes `categoryId`; it does not change accounts, amounts, direction, or flow state.
- Dangerous batch actions require confirmation.
- Batch account merge must write all merge ops in one transaction and fail without partial writes.

---

### Task 1: Toolbar preference model and storage

**Files:**
- Create: `lib/domain/model/home_toolbar.dart`
- Modify: `lib/ports/ui_prefs.dart`
- Modify: `lib/application/usecases/ui_prefs.dart`
- Modify: `lib/infra/store/file_ui_prefs_store.dart`
- Test: `test/application/ui_prefs_test.dart`

**Interfaces:**
- Produces:
  - `enum HomeToolbarItem { notifications, themeEdit, recurring, batch }`
  - `enum HomeToolbarLayout { dropdown, flat }`
  - `final class HomeToolbarSettings { final List<HomeToolbarItem> items; final HomeToolbarLayout layout; toJson(); fromJson(); }`
  - `UiPrefsUseCase.homeToolbar`, `setHomeToolbar(...)`

- [ ] **Step 1: Write failing tests**

```dart
test('toolbar defaults are ordered dropdown items', () async {
  final prefs = UiPrefsUseCase(store: MemoryUiPrefsStore());
  await prefs.load();
  expect(prefs.homeToolbar.items, HomeToolbarItem.values);
  expect(prefs.homeToolbar.layout, HomeToolbarLayout.dropdown);
});

test('toolbar saves visibility, order, and layout', () async {
  final prefs = UiPrefsUseCase(store: MemoryUiPrefsStore());
  await prefs.load();
  const settings = HomeToolbarSettings(
    items: [HomeToolbarItem.batch, HomeToolbarItem.notifications],
    layout: HomeToolbarLayout.flat,
  );
  await prefs.setHomeToolbar(settings);
  final reloaded = UiPrefsUseCase(store: prefs.store);
  await reloaded.load();
  expect(reloaded.homeToolbar, settings);
});
```

- [ ] **Step 2: Run test**

Run: `/home/tutu/flutter/bin/flutter test test/application/ui_prefs_test.dart`
Expected: FAIL before implementation, PASS after.

- [ ] **Step 3: Implement model and storage**

Create `HomeToolbarSettings` with JSON names and validation. Reject duplicate/empty items. Add store methods `loadHomeToolbar()` and `saveHomeToolbar(...)`. Store JSON under `homeToolbar` with `items` and `layout`; malformed values fall back to defaults. Extend `UiPrefsUseCase` load/save.

- [ ] **Step 4: Run tests**

Run: `/home/tutu/flutter/bin/flutter test test/application/ui_prefs_test.dart`
Expected: PASS

---

### Task 2: Home toolbar widget and theme entry

**Files:**
- Create: `lib/ui/widgets/home_toolbar.dart`
- Modify: `lib/ui/pages/home_page.dart`
- Modify: `lib/ui/pages/settings_page.dart`
- Test: `test/ui/home_toolbar_test.dart`

**Interfaces:**
- Consumes: `HomeToolbarSettings`
- Produces:
  - `HomeToolbarAction` values for `notifications`, `themeEdit`, `recurring`, `batch`
  - `HomeToolbar(settings: ..., unreadCount: ..., onAction: ...)`
  - `HomeToolbarSettingsEditor(...)`

- [ ] **Step 1: Write widget test**

```dart
testWidgets('dropdown toolbar opens configured actions', (tester) async {
  final actions = <HomeToolbarAction>[];
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      appBar: AppBar(actions: [
        HomeToolbar(
          settings: const HomeToolbarSettings(items: HomeToolbarItem.values),
          unreadCount: 2,
          onAction: actions.add,
        ),
      ]),
    ),
  ));
  await tester.tap(find.byKey(const ValueKey('home-toolbar-trigger')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('通知'));
  expect(actions, [HomeToolbarAction.notifications]);
});

testWidgets('flat toolbar exposes actions directly', (tester) async {
  final actions = <HomeToolbarAction>[];
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(appBar: AppBar(actions: [
      HomeToolbar(
        settings: const HomeToolbarSettings(
          items: [HomeToolbarItem.notifications, HomeToolbarItem.themeEdit],
          layout: HomeToolbarLayout.flat,
        ),
        onAction: actions.add,
      ),
    ])),
  ));
  await tester.tap(find.byKey(const ValueKey('home-toolbar-flat-themeEdit')));
  expect(actions, [HomeToolbarAction.themeEdit]);
});
```

- [ ] **Step 2: Implement toolbar**

Use a badge around the trigger. Dropdown uses `MenuAnchor` or `PopupMenuButton<HomeToolbarAction>`. Flat mode uses compact `IconButton`s plus an overflow menu when needed. Labels: `通知`, `主题编辑`, `本月周期性收支`, `批量操作`.

- [ ] **Step 3: Wire HomePage and remove long-press entry**

Replace the existing todo `IconButton` with `HomeToolbar`. Map actions to `_openReconcileTodos`, `_enterThemeEdit`, `_openMonthlyRecurring`, and batch-mode toggle. Remove the `ThemeCustomizeScope` wrapper and `entryEnabled` logic from HomePage. Remove the settings-page long-press switch. Keep old storage keys ignored for compatibility.

- [ ] **Step 4: Update settings editor**

Add a visible/order/layout editor under 外观. The first version can use switches and up/down buttons; layout uses a segmented control. Every change saves through `setHomeToolbar`.

- [ ] **Step 5: Run tests**

Run: `/home/tutu/flutter/bin/flutter test test/ui/home_toolbar_test.dart test/ui/home_page_test.dart test/ui/settings_page_test.dart`
Expected: PASS

---

### Task 3: Monthly recurring sheet

**Files:**
- Create: `lib/ui/widgets/monthly_recurring_sheet.dart`
- Modify: `lib/ui/pages/home_page.dart`
- Test: `test/ui/monthly_recurring_sheet_test.dart`

**Interfaces:**
- Produces:
  - `Future<void> showMonthlyRecurringSheet(BuildContext context, {required LedgerSession session})`
  - Sheet groups `session.planning.flows` where `sourceRuleId != null` and occurrence falls in the current calendar month.

- [ ] **Step 1: Write widget test**

```dart
testWidgets('shows current-month recurring income and expense totals', (tester) async {
  final session = await sessionWithMonthlyRecurring();
  await showMonthlyRecurringSheet(context, session: session);
  await tester.pumpAndSettle();
  expect(find.text('本月周期性收支'), findsOneWidget);
  expect(find.text('房租'), findsOneWidget);
  expect(find.textContaining('支出 ¥'), findsOneWidget);
});
```

- [ ] **Step 2: Implement sheet**

Use `showLedgerModalBottomSheet`. Show month title, income/expense totals, empty state, direction icon, date, amount, account/category if present, and state. Add a “管理全部” button that pushes `PlanningPage`.

- [ ] **Step 3: Run tests**

Run: `/home/tutu/flutter/bin/flutter test test/ui/monthly_recurring_sheet_test.dart`
Expected: PASS

---

### Task 4: Transaction batch mode

**Files:**
- Modify: `lib/ui/widgets/txns_view.dart`
- Modify: `lib/ui/pages/home_page.dart`
- Test: `test/ui/home_page_test.dart`

**Interfaces:**
- Produces:
  - `TxnsView({ ..., required bool batchMode, required VoidCallback onBatchExit, required Future<void> Function(Set<String> ids, FlowKind flow) onBatchSetFlow, required Future<void> Function(Set<String> ids) onBatchDelete })`
  - HomePage callbacks use `EditTxnUseCase` and `DeleteTxnUseCase`.

- [ ] **Step 1: Write failing widget test**

```dart
testWidgets('transaction batch mode changes flow and deletes selections', (tester) async {
  await pumpHome(tester, session);
  await tester.tap(find.byKey(const ValueKey('home-toolbar-trigger')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('批量操作'));
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(const ValueKey('txn-batch-select-first')).first);
  await tester.tap(find.byKey(const ValueKey('txn-batch-flow')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('支出').last);
  await tester.pumpAndSettle();
  expect(session.view.txns.where((t) => t.flow == FlowKind.expense), isNotEmpty);

  await tester.tap(find.byKey(const ValueKey('txn-batch-delete')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('删除'));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('txn-batch-select-first')), findsNothing);
});
```

- [ ] **Step 2: Implement selection and action bar**

When `batchMode` is true, show checkboxes keyed `txn-batch-select-<txn.id>`, a selection summary, `全选`, `改类型`, `删除`, and `退出`. Show the action bar above existing navigation/FAB, disable actions with no selection, and confirm deletion.

- [ ] **Step 3: Implement HomePage callbacks**

`_batchSetFlow` writes each selected id with `EditTxnUseCase` inside one `session.run` if possible, otherwise sequentially, then reports count. `_batchDelete` calls `DeleteTxnUseCase` for each selected id and reports count. Exit clears selection.

- [ ] **Step 4: Run tests**

Run: `/home/tutu/flutter/bin/flutter test test/ui/home_page_test.dart`
Expected: PASS

---

### Task 5: Account batch mode and three-pane merge

**Files:**
- Modify: `lib/ui/widgets/accounts_view.dart`
- Create: `lib/ui/widgets/account_merge_dialog.dart`
- Modify: `lib/application/usecases/merge_accounts.dart`
- Test: `test/ui/accounts_view_test.dart`
- Test: `test/application/merge_accounts_test.dart`

**Interfaces:**
- Produces:
  - `AccountMergeSelection { final Set<String> fromIds; final String intoId; }`
  - `Future<AccountMergeSelection?> showAccountMergeDialog(BuildContext context, {required List<Account> accounts, Set<String> initialFromIds = const {}, String? initialIntoId})`
  - `MergeAccountsUseCase.callMany({required Set<String> fromAccountIds, required String intoAccountId})`
  - `AccountsView({ ..., required bool batchMode, required VoidCallback onBatchExit })`

- [ ] **Step 1: Write batch merge use-case test**

```dart
test('callMany merges every source into one target in one transaction', () async {
  final session = await sessionWithAccounts(['a', 'b', 'c']);
  await MergeAccountsUseCase(session: session).callMany(
    fromAccountIds: {'a', 'b'},
    intoAccountId: 'c',
  );
  final ids = session.view.accounts.where((a) => !a.deleted).map((a) => a.id);
  expect(ids, ['c']);
  expect(
    session.evidence.seen.whereType<AccountMerged>(),
    hasLength(2),
  );
});
```

- [ ] **Step 2: Implement batch use case**

Validate that `intoAccountId` is live and not in `fromAccountIds`. In one `session.run`, append one `AccountMerged` per source. Empty selection returns without writing.

- [ ] **Step 3: Write UI tests**

Test the dialog renders left, arrow, right panes, excludes the retained account from sources, and returns all selections. Test AccountsView batch mode can ignore, restore, delete, and open batch merge.

- [ ] **Step 4: Implement selection and three-pane merge UI**

Add account checkboxes and an action bar. Merge opens the three-pane dialog with left source list, center arrow, right retained-account selector. Show “将合并 N 个账户 → 保留 1 个账户”, the irreversible warning, and balance guidance. Run `callMany` and refresh.

- [ ] **Step 5: Run tests**

Run: `/home/tutu/flutter/bin/flutter test test/application/merge_accounts_test.dart test/ui/accounts_view_test.dart`
Expected: PASS

---

### Task 6: Report single-row category dropdown and batch trigger

**Files:**
- Modify: `lib/ui/pages/report_page.dart`
- Modify: `lib/ui/pages/home_page.dart`
- Test: `test/ui/report_page_test.dart`

**Interfaces:**
- Produces:
  - `ReportPage({ ..., required bool batchMode })`
  - A per-row `DropdownButton<String>` keyed `report-classify-dropdown-<txn.id>` that immediately calls `EditTxnUseCase` with only `categoryId`.

- [ ] **Step 1: Write failing tests**

```dart
testWidgets('single classification row changes only category', (tester) async {
  await pumpReportPage(tester);
  await tester.tap(find.byKey(const ValueKey('report-classify-dropdown-txn-1')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('餐饮').last);
  await tester.pumpAndSettle();
  final txn = session.view.txns.singleWhere((t) => t.id == 'txn-1');
  expect(txn.categoryId, 'category-food');
});

testWidgets('batchMode opens classification section', (tester) async {
  await pumpReportPage(tester, batchMode: true);
  await tester.pumpAndSettle();
  expect(find.textContaining('笔未分类'), findsOneWidget);
});
```

- [ ] **Step 2: Implement report changes**

When `batchMode` becomes true, switch to `_ReportSection.classify`. Keep checkbox multi-select and batch apply. Add row-level dropdown for categories filtered by current expense/income kind. On save, call `editTxn(txnId: id, categoryId: value)` and clear only that row from selection.

- [ ] **Step 3: Wire HomePage batch action**

Pass `_batchMode` to `TxnsView`, `AccountsView`, and `ReportPage`. Toolbar batch action toggles `_batchMode`; switching tabs while batch mode is active exits it.

- [ ] **Step 4: Run tests**

Run: `/home/tutu/flutter/bin/flutter test test/ui/report_page_test.dart test/ui/home_page_test.dart`
Expected: PASS

---

### Task 7: Regression and acceptance

**Files:**
- Modify: existing tests only if behavior intentionally changed

- [ ] **Step 1: Format and static analyze**

Run: `/home/tutu/flutter/bin/dart format lib test docs/superpowers/plans/2026-12-10-home-toolbar-batch-mode.md`
Expected: no formatter changes.

- [ ] **Step 2: Run full suite**

Run: `/home/tutu/flutter/bin/flutter test`
Expected: all tests PASS.

- [ ] **Step 3: Run analyzer**

Run: `/home/tutu/flutter/bin/flutter analyze`
Expected: no issues.

- [ ] **Step 4: Commit**

```bash
git add lib test docs/superpowers
git commit -m "feat: add configurable home toolbar and batch operations"
```
