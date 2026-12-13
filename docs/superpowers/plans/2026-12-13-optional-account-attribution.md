# Optional Account Attribution Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make account tracking an optional startup module so account-less transactions remain fully usable, while preserving existing account behavior when enabled.

**Architecture:** A persisted startup feature snapshot controls whether the composition root injects account recognition and account UI. Account matching moves out of `CaptureEventsUseCase` into an injected post-processor chain; the ledger derives transaction-keyed account attributions instead of treating account recognition as a prerequisite for transaction validity.

**Tech Stack:** Flutter, Dart, existing op-log evidence/fold/derive architecture, Flutter test.

**Spec:** `docs/superpowers/specs/2026-12-13-optional-account-attribution-design.md`

## Global Constraints

- Account tracking changes take effect on the next app start.
- A transaction with no account remains valid for save, display, category, report and planning.
- Automatic account attribution is a derived candidate, not an op.
- Existing account data is never deleted when account tracking is disabled.
- The UI reads one startup capability snapshot; it does not perform runtime module swapping.
- Keep `Txn.accountId` as a transitional compatibility projection in this phase.
- Use `/opt/homebrew/bin/flutter` through the `flutter` command already on `PATH`.

---

### Task 1: Persist the account feature decision

**Files:**
- Modify: `lib/ports/ui_prefs.dart`
- Modify: `lib/application/usecases/ui_prefs.dart`
- Modify: `lib/infra/store/file_ui_prefs_store.dart`
- Create: `lib/app/app_features.dart`
- Test: `test/application/ui_prefs_test.dart`

**Interfaces:**
- Produces: `UiPrefsStore.loadAccountTrackingEnabled() -> Future<bool?>`
- Produces: `UiPrefsStore.saveAccountTrackingEnabled(bool) -> Future<void>`
- Produces: `UiPrefsUseCase.accountTrackingPreference -> bool?`
- Produces: `UiPrefsUseCase.ensureAccountTrackingEnabled({required bool hasAccountEvidence}) -> Future<bool>`
- Produces: `UiPrefsUseCase.setAccountTrackingEnabled(bool) -> Future<void>`
- Produces: `AppFeatures({required bool accountTrackingEnabled})`

- [ ] **Step 1: Write the failing preference test**

Add to `test/application/ui_prefs_test.dart`:

```dart
test('账户功能首次按已有账户证据决定并持久化', () async {
  final store = MemoryUiPrefsStore();
  final prefs = UiPrefsUseCase(store: store);
  await prefs.load();

  expect(prefs.accountTrackingPreference, isNull);
  expect(
    await prefs.ensureAccountTrackingEnabled(hasAccountEvidence: true),
    isTrue,
  );
  expect(prefs.accountTrackingPreference, isTrue);

  final reopened = UiPrefsUseCase(store: store);
  await reopened.load();
  expect(reopened.accountTrackingPreference, isTrue);

  await reopened.setAccountTrackingEnabled(false);
  final disabled = UiPrefsUseCase(store: store);
  await disabled.load();
  expect(disabled.accountTrackingPreference, isFalse);
});
```

- [ ] **Step 2: Run the test and verify it fails**

Run: `flutter test test/application/ui_prefs_test.dart`

Expected: compile failure because `accountTrackingPreference` does not exist.

- [ ] **Step 3: Add the nullable preference**

Add to `UiPrefsStore`:

```dart
Future<bool?> loadAccountTrackingEnabled();

Future<void> saveAccountTrackingEnabled(bool enabled);
```

Add to `UiPrefsUseCase`:

```dart
bool? _accountTrackingEnabled;

bool? get accountTrackingPreference => _accountTrackingEnabled;

Future<bool> ensureAccountTrackingEnabled({
  required bool hasAccountEvidence,
}) async {
  final existing = _accountTrackingEnabled;
  if (existing != null) return existing;
  final resolved = hasAccountEvidence;
  await store.saveAccountTrackingEnabled(resolved);
  _accountTrackingEnabled = resolved;
  return resolved;
}

Future<void> setAccountTrackingEnabled(bool enabled) async {
  await store.saveAccountTrackingEnabled(enabled);
  _accountTrackingEnabled = enabled;
}
```

Load with `_accountTrackingEnabled = await store.loadAccountTrackingEnabled();`.
Implement the file store using a nullable `_readBoolOrNull` helper and persist key
`accountTrackingEnabled`. Implement it in `MemoryUiPrefsStore` with
`bool? accountTrackingEnabled`.

- [ ] **Step 4: Add the startup feature snapshot**

Create `lib/app/app_features.dart`:

```dart
final class AppFeatures {
  const AppFeatures({required this.accountTrackingEnabled});

  static const noAccounts = AppFeatures(accountTrackingEnabled: false);

  final bool accountTrackingEnabled;
}
```

- [ ] **Step 5: Run the test and verify it passes**

Run: `flutter test test/application/ui_prefs_test.dart`

Expected: all tests pass.

- [ ] **Step 6: Commit**

```bash
git add lib/ports/ui_prefs.dart lib/application/usecases/ui_prefs.dart \
  lib/infra/store/file_ui_prefs_store.dart lib/app/app_features.dart \
  test/application/ui_prefs_test.dart
git commit -m "feat: persist optional account tracking"
```

---

### Task 2: Move account matching into a recognition post-processor chain

**Files:**
- Create: `lib/application/recognition/recognition_post_processor.dart`
- Create: `lib/application/recognition/account_recognition_post_processor.dart`
- Modify: `lib/application/usecases/capture_events.dart`
- Modify: `lib/app/bootstrap.dart`
- Test: `test/application/recognition_post_processor_test.dart`

**Interfaces:**
- Consumes: `CsvParseResult`, `CapturedEvent`, `List<Account>`
- Produces: `RecognitionContext({event, parsed, accounts})`
- Produces: `RecognitionPostProcessor.process(RecognitionContext) -> Future<CsvParseResult>`
- Produces: `AccountRecognitionPostProcessor({joinDiagnostics})`

- [ ] **Step 1: Write failing post-processor tests**

Create `test/application/recognition_post_processor_test.dart` with a recording
processor and an account processor test:

```dart
test('后处理器按注册顺序执行且异常不阻断流水', () async {
  final processors = <RecognitionPostProcessor>[
    const _ReplaceDescription('first'),
    const _ThrowingProcessor(),
    const _ReplaceDescription('last'),
  ];
  final result = await runRecognitionPostProcessors(
    processors: processors,
    context: _context(parsed: _parsed('original')),
  );
  expect(result.drafts.single.description, 'last');
});

test('账户处理器把页面付款文本规范到已登记账户', () async {
  final processor = AccountRecognitionPostProcessor();
  final result = await processor.process(
    _context(
      parsed: _parsed('工商银行'),
      accounts: [
        _account('acct:工商银行储蓄卡(5590)', '工商银行储蓄卡(5590)'),
      ],
      payload: '付款方式\n工商银行\n储蓄卡(5590)',
    ),
  );
  expect(result.drafts.single.accountHint, '工商银行储蓄卡(5590)');
  expect(result.drafts.single.accountInferred, isFalse);
});
```

`_context` builds a `CapturedEvent` and a one-row `CsvParseResult`.

- [ ] **Step 2: Run the tests and verify they fail**

Run: `flutter test test/application/recognition_post_processor_test.dart`

Expected: compile failure because the recognition package does not exist.

- [ ] **Step 3: Add the processor interface and error-isolating runner**

Create `recognition_post_processor.dart`:

```dart
final class RecognitionContext {
  const RecognitionContext({
    required this.event,
    required this.parsed,
    this.accounts = const [],
  });

  final CapturedEvent event;
  final CsvParseResult parsed;
  final List<Account> accounts;
}

abstract interface class RecognitionPostProcessor {
  String get id;
  int get version;
  Future<CsvParseResult> process(RecognitionContext context);
}

Future<CsvParseResult> runRecognitionPostProcessors({
  required Iterable<RecognitionPostProcessor> processors,
  required RecognitionContext context,
  Diagnostics? diagnostics,
}) async {
  var parsed = context.parsed;
  for (final processor in processors) {
    try {
      parsed = await processor.process(
        RecognitionContext(
          event: context.event,
          parsed: parsed,
          accounts: context.accounts,
        ),
      );
    } catch (error, stack) {
      diagnostics?.log(LogLevel.error, 'recognition.post_processor_failed', {
        'processor': processor.id,
        'version': processor.version,
        'eventId': context.event.id,
        'error': '$error',
        'stack': '$stack',
      });
    }
  }
  return parsed;
}
```

- [ ] **Step 4: Move `_withAccountNames` into the account module**

Create `AccountRecognitionPostProcessor`. Reuse the existing greedy matching
logic from `CaptureEventsUseCase._withAccountNames`, including:

- updating `parsed.paymentMethod`;
- updating non-enrichment page drafts;
- keeping `accountInferred = false` when a registered account wins.

Give the processor `id = 'account_attribution'` and `version = 1`.

- [ ] **Step 5: Inject processors into capture**

Add this constructor field to `CaptureEventsUseCase`:

```dart
this.postProcessors = const [],

final List<RecognitionPostProcessor> postProcessors;
```

Replace the direct `_withAccountNames` call with:

```dart
parsed = await runRecognitionPostProcessors(
  processors: postProcessors,
  context: RecognitionContext(
    event: event,
    parsed: parsed,
    accounts: session.view.accounts,
  ),
  diagnostics: diagnostics,
);
```

Delete `_withAccountNames`, `_replaceParsed` and the `AccountNameMatcher`
construction from `CaptureEventsUseCase`.

- [ ] **Step 6: Run the focused tests**

Run:

```bash
flutter test test/application/recognition_post_processor_test.dart
flutter test test/application/capture_events_test.dart
```

Expected: all pass.

- [ ] **Step 7: Commit**

```bash
git add lib/application/recognition lib/application/usecases/capture_events.dart \
  test/application/recognition_post_processor_test.dart
git commit -m "refactor: inject account recognition post-processor"
```

---

### Task 3: Allow transactions without account attribution

**Files:**
- Modify: `lib/domain/model/ledger_view.dart`
- Modify: `lib/domain/model/op.dart`
- Modify: `lib/domain/model/draft.dart`
- Modify: `lib/domain/derivation_config.dart`
- Modify: `lib/domain/derive.dart`
- Modify: `lib/application/session/ledger_session.dart`
- Modify: `lib/application/usecases/add_txn.dart`
- Modify: `lib/ui/widgets/add_txn_dialog.dart`
- Test: `test/domain/optional_accounts_test.dart`

**Interfaces:**
- Changes: `Txn.accountId -> String?`
- Changes: `TxnAdded.accountHint -> String?`
- Changes: `DerivationConfig.accountTrackingEnabled -> bool`
- Produces: `LedgerSession.setAccountTrackingEnabled(bool) -> Future<void>`
- Changes: `AddTxnUseCase.call(accountHint: String?)`

- [ ] **Step 1: Write failing accountless derive tests**

Create `test/domain/optional_accounts_test.dart`:

```dart
test('账户关闭时普通流水没有账户但仍计入报表', () {
  final view = derive(
    Evidence.empty(),
    const DerivationConfig(accountTrackingEnabled: false),
  );
  final txn = Txn(
    id: 'txn:manual:1',
    accountId: null,
    occurredAt: DateTime(2026, 12, 13),
    amountCents: 1250,
    direction: Direction.outflow,
    counterparty: '便利店',
    description: '午饭',
    externalId: null,
    status: TxnStatus.ok,
    flow: FlowKind.expense,
    sources: const {TxnSource.manual},
    platforms: const {TxnPlatform.manual},
    groupId: null,
    rawId: '',
    rowIndex: 0,
  );

  expect(txn.accountId, isNull);
  expect(txn.effects.accountDeltaCents, 0);
  expect(txn.effects.economicExpenseCents, 1250);
  expect(view.accounts, isEmpty);
});
```

Add an application test that calls:

```dart
await AddTxnUseCase(session: session)(
  accountHint: null,
  amountCents: 1250,
  flow: FlowKind.expense,
  direction: Direction.outflow,
  occurredAt: t0,
  description: '午饭',
);
```

and asserts one expense remains with `accountId == null`.

- [ ] **Step 2: Run the tests and verify they fail**

Run: `flutter test test/domain/optional_accounts_test.dart`

Expected: compile failures for nullable `accountId`, nullable `accountHint`, and
`accountTrackingEnabled`.

- [ ] **Step 3: Make account references nullable**

Change:

```dart
final String? accountId;
```

in `Txn` and:

```dart
final String? accountHint;
```

in `TxnDraft` and `TxnAdded`.

Update JSON parsing to use `json['accountHint'] as String?` and the manual
write path to omit `accountHint` when it is null. Keep old non-null JSON valid.

- [ ] **Step 4: Add account tracking to derivation**

Add to `DerivationConfig`:

```dart
this.accountTrackingEnabled = true,
final bool accountTrackingEnabled;
```

Include it in `copyWith`.

In `derive`, when `accountTrackingEnabled` is false:

- do not create accounts from drafts;
- set parsed transaction `accountId` to null;
- skip manual/transfer account materialization;
- produce empty `accounts`, `balancesCents`, `netInvestedCents` and
  `borrowPositionsCents`;
- keep income, expense, category and planning effects unchanged.

In `txnEffectsOf`, account delta is zero whenever `txn.accountId == null`.

- [ ] **Step 5: Add a session reload switch**

Add:

```dart
Future<void> setAccountTrackingEnabled(bool enabled) async {
  if (_config.accountTrackingEnabled == enabled) return;
  _config = _config.copyWith(accountTrackingEnabled: enabled);
  await reload();
}
```

- [ ] **Step 6: Remove the manual-entry requirement**

Allow `AddTxnUseCase.call(accountHint: null)` for non-transfer flows. Reject a
non-null account hint only when account tracking is enabled and the hint is an
empty string. Transfers still require both endpoints.

- [ ] **Step 7: Hide account input when account tracking is off**

Add `accountTrackingEnabled` to `showAddTxnDialog` and `_AddTxnDialog`, defaulting
to `true`. When false:

- omit account and open-item account sections;
- omit the transfer variant;
- save `ManualTxnInput.accountHint` as null.

Change `ManualTxnInput.accountHint` to `String?`.

- [ ] **Step 8: Run focused tests**

Run:

```bash
flutter test test/domain/optional_accounts_test.dart
flutter test test/ui/add_txn_dialog_defaults_test.dart
```

Expected: all pass.

- [ ] **Step 9: Commit**

```bash
git add lib/domain/model lib/domain/derivation_config.dart lib/domain/derive.dart \
  lib/application/session/ledger_session.dart \
  lib/application/usecases/add_txn.dart lib/ui/widgets/add_txn_dialog.dart \
  test/domain/optional_accounts_test.dart
git commit -m "refactor: allow transactions without accounts"
```

---

### Task 4: Derive transaction-keyed account attributions

**Files:**
- Create: `lib/domain/model/account_attribution.dart`
- Modify: `lib/domain/model/ledger_view.dart`
- Modify: `lib/domain/derive.dart`
- Test: `test/domain/account_attribution_test.dart`

**Interfaces:**
- Produces: `AccountAttributionRole { funding, destination, liability }`
- Produces: `AccountAttributionStatus { candidate, confirmed, rejected }`
- Produces: `AccountAttribution({id, txnId, accountId, role, status, origin, confidence})`
- Produces: `LedgerView.accountAttributions -> List<AccountAttribution>`
- Produces: `LedgerView.attributionOf(String txnId) -> AccountAttribution?`

- [ ] **Step 1: Write failing attribution tests**

Create `test/domain/account_attribution_test.dart`:

```dart
test('账户开启时从账户提示派生候选归因', () {
  final view = _deriveOneDraft(accountHint: '零钱');
  expect(view.accountAttributions, hasLength(1));
  expect(view.accountAttributions.single.txnId, startsWith('txn:'));
  expect(view.accountAttributions.single.accountId, 'acct:零钱');
  expect(
    view.accountAttributions.single.status,
    AccountAttributionStatus.candidate,
  );
});

test('账户关闭时不产生归因', () {
  final view = _deriveOneDraft(
    accountHint: '零钱',
    config: const DerivationConfig(accountTrackingEnabled: false),
  );
  expect(view.accountAttributions, isEmpty);
});
```

- [ ] **Step 2: Run the test and verify it fails**

Run: `flutter test test/domain/account_attribution_test.dart`

Expected: compile failure because `AccountAttribution` does not exist.

- [ ] **Step 3: Add the attribution model**

Create `lib/domain/model/account_attribution.dart`:

```dart
enum AccountAttributionRole { funding, destination, liability }

enum AccountAttributionStatus { candidate, confirmed, rejected }

final class AccountAttribution {
  const AccountAttribution({
    required this.id,
    required this.txnId,
    required this.accountId,
    required this.role,
    required this.status,
    required this.origin,
    required this.confidence,
  });

  final String id;
  final String txnId;
  final String accountId;
  final AccountAttributionRole role;
  final AccountAttributionStatus status;
  final String origin;
  final double confidence;
}
```

- [ ] **Step 4: Add the derived view**

Add `accountAttributions` to `LedgerView` with a default of `const []` and add:

```dart
AccountAttribution? attributionOf(String txnId) {
  for (final attribution in accountAttributions) {
    if (attribution.txnId == txnId) return attribution;
  }
  return null;
}
```

In `derive`, after survivors and final transaction transformations, generate one
candidate `funding` attribution for each effective transaction with a non-null
compatibility `accountId`. Use origin `recognizer:legacy_account_projection@1`
and confidence `1`.

- [ ] **Step 5: Run the tests**

Run: `flutter test test/domain/account_attribution_test.dart`

Expected: pass.

- [ ] **Step 6: Commit**

```bash
git add lib/domain/model/account_attribution.dart \
  lib/domain/model/ledger_view.dart lib/domain/derive.dart \
  test/domain/account_attribution_test.dart
git commit -m "feat: derive transaction account attributions"
```

---

### Task 5: Wire the startup module and account feature snapshot

**Files:**
- Modify: `lib/app/bootstrap.dart`
- Modify: `lib/app/app.dart`
- Modify: `lib/application/usecases/capture_events.dart`
- Modify: `lib/ui/pages/home_page.dart`
- Test: `test/app/app_navigation_test.dart`

**Interfaces:**
- Consumes: `UiPrefsUseCase.ensureAccountTrackingEnabled`
- Consumes: `AccountRecognitionPostProcessor`
- Produces: `BootData.features -> AppFeatures`
- Produces: `HomePage.accountTrackingEnabled -> bool`

- [ ] **Step 1: Write failing startup/module tests**

Add to `test/app/app_navigation_test.dart` a boot data test where
`features.accountTrackingEnabled` is false. Pump `FlowLedgerApp` with that boot
data and assert the account tab is absent while home, transactions and settings
remain present.

Add a capture test that proves no account post-processor is injected when the
feature is false:

```dart
expect(capture.postProcessors.whereType<AccountRecognitionPostProcessor>(), isEmpty);
```

For the enabled case:

```dart
expect(capture.postProcessors.whereType<AccountRecognitionPostProcessor>(), hasLength(1));
```

- [ ] **Step 2: Run the test and verify it fails**

Run: `flutter test test/app/app_navigation_test.dart`

Expected: compile failure because `BootData.features` does not exist.

- [ ] **Step 3: Resolve and persist the feature at startup**

After `session.load()` in `bootstrap`:

```dart
final accountTrackingEnabled = await uiPrefs.ensureAccountTrackingEnabled(
  hasAccountEvidence: session.evidence.decisions.any(
    (op) => op is AccountClaimed,
  ),
);
await session.setAccountTrackingEnabled(accountTrackingEnabled);
final features = AppFeatures(
  accountTrackingEnabled: accountTrackingEnabled,
);
```

Pass `features` into `BootData`, `FlowLedgerApp`, and `HomePage`.

- [ ] **Step 4: Conditionally register account recognition**

Build `CaptureEventsUseCase` with:

```dart
postProcessors: accountTrackingEnabled
    ? const [AccountRecognitionPostProcessor()]
    : const [],
```

Do not register account defaults or account UI callbacks as a second runtime
mode.

- [ ] **Step 5: Run the focused tests**

Run:

```bash
flutter test test/app/app_navigation_test.dart
flutter test test/application/capture_events_test.dart
```

Expected: pass.

- [ ] **Step 6: Commit**

```bash
git add lib/app lib/application/usecases/capture_events.dart \
  test/app/app_navigation_test.dart
git commit -m "feat: compose optional account module at startup"
```

---

### Task 6: Gate account UI through the startup snapshot

**Files:**
- Modify: `lib/ui/pages/home_page.dart`
- Modify: `lib/ui/pages/settings_page.dart`
- Modify: `lib/ui/pages/planning_page.dart`
- Modify: `lib/ui/widgets/add_txn_dialog.dart`
- Test: `test/ui/home_page_test.dart`
- Test: `test/ui/settings_page_test.dart`

**Interfaces:**
- Consumes: `HomePage.accountTrackingEnabled`
- Produces: `SettingsPage.accountTrackingEnabled`
- Produces: `showAddTxnDialog(accountTrackingEnabled: bool)`

- [ ] **Step 1: Write failing UI tests**

Add:

```dart
testWidgets('账户关闭时首页没有账户页且待收入口仍存在', (tester) async {
  final session = await sessionWith(sampleOps());
  await pumpHome(tester, session, accountTrackingEnabled: false);
  expect(find.text('账户'), findsNothing);
  expect(find.text('流水'), findsOneWidget);
  expect(find.text('设置'), findsOneWidget);
});

testWidgets('账户关闭时记一笔不显示账户和资金转移', (tester) async {
  final session = await sessionWith(sampleOps());
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => FilledButton(
          onPressed: () => showAddTxnDialog(
            context,
            view: session.view,
            now: t0,
            accountTrackingEnabled: false,
          ),
          child: const Text('open'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  expect(find.text('账户'), findsNothing);
  expect(find.byKey(const ValueKey('entry-variant-transfer')), findsNothing);
});

testWidgets('设置页账户开关提示重启', (tester) async {
  final prefs = UiPrefsUseCase(store: MemoryUiPrefsStore());
  await prefs.load();
  await tester.pumpWidget(
    settings(
      showMaintenance: false,
      prefs: prefs,
      accountTrackingEnabled: false,
    ),
  );
  await scrollToSettingsRow(tester, find.text('账户与余额管理'));
  await tester.tap(find.byKey(const ValueKey('settings-account-tracking')));
  await tester.pumpAndSettle();
  expect(find.textContaining('重启后生效'), findsOneWidget);
});
```

Use the existing helpers in those test files where possible.

- [ ] **Step 2: Run the tests and verify they fail**

Run:

```bash
flutter test test/ui/home_page_test.dart
flutter test test/ui/settings_page_test.dart
```

Expected: compile failure or missing widgets.

- [ ] **Step 3: Generate tabs from enabled pages**

Replace the global `_tabPageKinds` constant with:

```dart
late final List<ThemePageKind> _tabPageKinds =
    _enabledPageKinds(widget.accountTrackingEnabled);

static List<ThemePageKind> _enabledPageKinds(bool accountsEnabled) => [
  ThemePageKind.home,
  ThemePageKind.transactions,
  if (accountsEnabled) ThemePageKind.accounts,
  ThemePageKind.reports,
  ThemePageKind.planning,
  ThemePageKind.settings,
];
```

Initialize `_tabs` in `initState` with `_tabPageKinds.length`.

Add:

```dart
int _indexOf(ThemePageKind kind) => _tabPageKinds.indexOf(kind);
```

Replace every hard-coded page index with `_indexOf(...)`.

- [ ] **Step 4: Generate pages and navigation items from the same list**

Build page children in the same order as `_tabPageKinds`. Omit `AccountsView`
when account tracking is off. Build tray, iOS and top tabs from
`_tabPageKinds`, with a shared icon/label mapping. Remove the standalone account
tray action when the page is absent.

- [ ] **Step 5: Gate settings and planning**

When `accountTrackingEnabled` is false:

- hide app default account settings;
- show one “账户与余额管理” switch in the advanced section;
- hide account forecast blocks in planning.

When true, keep existing account settings and show the switch for future changes.
The switch action calls `uiPrefs.setAccountTrackingEnabled` and shows
“重启后生效”.

- [ ] **Step 6: Run the focused UI tests**

Run:

```bash
flutter test test/ui/home_page_test.dart
flutter test test/ui/settings_page_test.dart
flutter test test/ui/open_items_page_test.dart
```

Expected: pass.

- [ ] **Step 7: Commit**

```bash
git add lib/ui/pages/home_page.dart lib/ui/pages/settings_page.dart \
  lib/ui/pages/planning_page.dart lib/ui/widgets/add_txn_dialog.dart \
  test/ui/home_page_test.dart test/ui/settings_page_test.dart
git commit -m "feat: gate account UI behind startup feature"
```

---

### Task 7: Full regression and release-shape verification

**Files:**
- Modify only if regression tests reveal a defect in files already touched.

**Interfaces:**
- Consumes all prior tasks.

- [ ] **Step 1: Format**

Run:

```bash
dart format lib test
```

Expected: no formatting errors.

- [ ] **Step 2: Analyze**

Run: `flutter analyze`

Expected: no errors or warnings.

- [ ] **Step 3: Run all tests**

Run: `flutter test`

Expected: all tests pass.

- [ ] **Step 4: Build the Android debug APK**

Run: `flutter build apk --debug`

Expected: build succeeds.

- [ ] **Step 5: Commit any regression fixes**

```bash
git add lib test
git commit -m "test: cover optional account tracking"
```

If there are no changes after formatting, skip this commit.
