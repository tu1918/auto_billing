# iOS Android-Parity Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a runnable iOS Flutter app that preserves the shared ledger and import features and exposes iOS-equivalent capture through App Intents, Vision OCR, local notifications, and document/share panels.

**Architecture:** Keep all business logic in shared Dart. Add iOS-only implementations behind the existing `DeviceBridge`, `TxnNotifier`, `BillPasswordNotifier`, `CaptureSignals`, and `BillingWatcher` ports. App Intents perform capture in Swift, write the existing JSON queue format under Application Support, and Dart drains that queue through `IosFileBillingWatcher`.

**Tech Stack:** Flutter 3.50.1, Dart 3, Swift/AppIntents, Vision, UserNotifications, UniformTypeIdentifiers, PHPicker, Xcode 27.2.

**Spec:** `docs/ios-adaptation-plan.md`

## Global Constraints

- Minimum iOS version is 17.0.
- Bundle identifier is `com.tuxjie.flowledger`; first release targets iPhone only.
- Do not read another app's notifications, SMS inbox, or screen. Capture only user-supplied screenshots, Shortcuts invocation, or bill imports.
- Screenshots are OCRed in memory and are never written to the capture queue or diagnostics.
- The capture queue format remains `{id, source, payload, occurredAtMs, meta}`.
- Privacy/password pages must not enqueue page text.
- Shared Dart must not import iOS-specific APIs.
- New Dart behavior requires a failing test first.
- Every task ends only after its stated tests/builds pass and the change is committed.

---

### Task 1: Flutter iOS Host Baseline

**Files:**
- Create: `ios/Runner.xcodeproj/project.pbxproj`
- Create: `ios/Runner/AppDelegate.swift`
- Create: `ios/Runner/Info.plist`
- Create: `ios/Podfile`
- Modify: `.metadata`

**Interfaces:**
- Consumes: existing Flutter entrypoint `lib/main.dart`.
- Produces: a launchable iOS simulator app with bundle id `com.tuxjie.flowledger`.

- [x] Install Flutter 3.50.1 and run `flutter doctor -v`.
- [x] Generate only the iOS platform files without replacing existing Dart/Android files.
- [x] Set deployment target 17.0 and iPhone-only target family.
- [x] Set display name `流水账本` and bundle id `com.tuxjie.flowledger`.
- [x] Run `flutter pub get`, full `flutter test`, and `flutter build ios --simulator --debug`.
- [x] Commit as `chore(ios): scaffold Flutter iOS host`.

### Task 2: Dart iOS Platform Bridge

**Files:**
- Create: `lib/infra/device/ios_device_bridge.dart`
- Create: `lib/infra/notify/ios_txn_notifier.dart`
- Create: `lib/infra/notify/ios_bill_password_notifier.dart`
- Create: `lib/infra/capture/ios_capture_signals.dart`
- Modify: `lib/app/bootstrap.dart`
- Test: `test/infra/ios_device_bridge_test.dart`
- Test: `test/infra/ios_txn_notifier_test.dart`
- Test: `test/infra/ios_capture_signals_test.dart`

**Interfaces:**
- `IosDeviceBridge({MethodChannel? channel})` implements `DeviceBridge`.
- `IosTxnNotifier({MethodChannel? channel})` implements `TxnNotifier`.
- `IosBillPasswordNotifier({MethodChannel? channel})` implements `BillPasswordNotifier`.
- `IosCaptureSignals({EventChannel? channel})` implements `CaptureSignals`.
- Native channels: `flowledger/ios_device`, `flowledger/ios_notification`, `flowledger/capture_events`.

- [x] Write failing MethodChannel tests for document save/share, JSON/theme/image selection, settings/Shortcuts opens, notification status/request/send, notification taps, and capture events.
- [x] Run each new test and confirm the missing implementation is the failure.
- [x] Implement the four Dart adapters with no platform branching outside `bootstrap.dart`.
- [x] Inject iOS adapters when `Platform.isIOS`, retaining unsupported adapters elsewhere.
- [x] Run the focused tests, then full `flutter test`.
- [x] Commit as `feat(ios): add platform bridges`.

### Task 3: Native App Intents and Capture Queue

**Files:**
- Create: `ios/Runner/CaptureEventStore.swift`
- Create: `ios/Runner/PageWordRules.swift`
- Create: `ios/Runner/VisionTextRecognizer.swift`
- Create: `ios/Runner/PageCaptureService.swift`
- Create: `ios/Runner/FlowLedgerIntents.swift`
- Modify: `ios/Runner/AppDelegate.swift`
- Modify: `ios/Runner/Info.plist`
- Modify: `ios/Runner.xcodeproj/project.pbxproj`

**Interfaces:**
- `CaptureEventStore.enqueue(source:payload:occurredAt:meta:)` writes a JSON file compatible with `IosFileBillingWatcher`.
- `RecordPaymentScreenshotIntent` accepts an image file and invokes in-memory Vision OCR.
- `LogBankSmsIntent` accepts text, sender, and date.
- `LogAppActivityIntent` appends `activity.jsonl` for optional source hints.
- App Intent metadata is discoverable in Shortcuts as three actions.

- [x] Add a Swift command-line self-check or XCTest target for queue serialization, privacy rejection, source attribution, and page-kind inference.
- [x] Run the self-check first and confirm it fails before implementation.
- [x] Implement the queue writer, Dart-generated word loading, OCR ordering, content gate, and source/page-kind inference.
- [x] Register App Intents and a small `AppShortcutsProvider`; use non-opening actions that complete in place.
- [x] Add `NSUserNotificationsUsageDescription` only where required; provide notification authorization and notification-tap callbacks.
- [x] Build the simulator target and fix Swift compile/link errors.
- [x] Commit as `feat(ios): add capture intents and OCR`.

### Task 4: iOS Settings and Onboarding Parity

**Files:**
- Modify: `lib/ui/pages/ios_onboarding_page.dart`
- Modify: `lib/ui/pages/settings_page.dart`
- Modify: `lib/ui/widgets/capture_status_card.dart`
- Test: `test/ui/ios_onboarding_page_test.dart`
- Test: `test/ui/ios_settings_parity_test.dart`

**Interfaces:**
- Onboarding can open Shortcuts and this app's settings through `DeviceBridge`.
- Capture status shows iOS source hints and latest event presence without claiming automation is configured.
- Android-only keep-alive copy and actions are absent on iOS.

- [x] Write failing widget tests for “打开快捷指令”, settings navigation, screenshot/SMS source status, and absence of Android keep-alive controls.
- [x] Run the tests and confirm they fail for missing behavior.
- [x] Implement the minimum UI actions and status presentation.
- [x] Run focused tests and full `flutter test`.
- [x] Commit as `feat(ios): complete capture onboarding`.

### Task 5: End-to-End Simulator Verification

**Files:**
- Modify: `docs/ios-adaptation-plan.md` with verified status and any device-only gaps.
- Test: existing full suite and iOS build.

**Interfaces:**
- Consumes all prior tasks.
- Produces a simulator-installable app and an evidence-backed completion matrix.

- [x] Boot an iPhone simulator and install the debug app.
- [x] Launch the app and inspect the first screen for runtime crashes.
- [x] Verify an iOS queue fixture from Application Support drains into the ledger, or document the exact simulator access blocker.
- [x] Run `flutter analyze`, full `flutter test`, `flutter build ios --simulator --debug`, and an app launch check.
- [x] Update the iOS plan with completed items and device-only items, especially real SMS automation and real payment-page OCR.
- [x] Commit as `test(ios): verify simulator integration`.

## Self-Review

- Spec coverage: host, queue, screenshot OCR, bank SMS, local notification, device document interfaces, onboarding, source attribution, and simulator verification each map to a task.
- Device-only gap: real iPhone Shortcuts automation and live payment app screenshots cannot be claimed from simulator tests; Task 5 must record them explicitly.
- Type consistency: all adapters implement existing ports; native queue JSON is consumed by the existing `IosFileBillingWatcher` contract.
