# Payment Method Capture Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Automatically recognize the payment method selected in WeChat / Alipay cashier pages and use it to fill missing account hints.

**Architecture:** Add a `PaymentMethodRecognizer` abstraction with one implementation per app, capture payment-method clicks through the existing Android accessibility service, and persist observations through the existing page capture pipeline. Later page parses can use the latest observation for the same platform.

**Tech Stack:** Flutter / Dart, Android Accessibility Service, existing op-log evidence pipeline.

**Spec:** `docs/superpowers/specs/2026-12-09-payment-method-capture-design.md`

## Global Constraints

- Do not screenshot or OCR.
- Do not read password, verification-code, or input-field contents.
- Do not auto-generate a transaction from a payment-method event.
- Keep WeChat / Alipay rules in separate recognizer implementations.
- Keep the existing `page` source; do not add a new `TxnSource`.

---

### Task 1: Domain model and recognizers

**Files:**

- Create: `lib/domain/model/payment_method.dart`
- Create: `lib/domain/parser/payment_method.dart`
- Create: `lib/infra/capture/alipay_payment_method_recognizer.dart`
- Create: `lib/infra/capture/wechat_payment_method_recognizer.dart`
- Test: `test/domain/payment_method_test.dart`

**Interfaces:**

- Produces:

```dart
enum PaymentMethodPlatform { wechat, alipay }

final class PaymentMethodEvent {
  const PaymentMethodEvent({
    required this.packageName,
    required this.activity,
    required this.lines,
    required this.occurredAt,
  });
}

final class PaymentMethodObservation {
  const PaymentMethodObservation({
    required this.platform,
    required this.method,
    required this.occurredAt,
    required this.packageName,
    required this.activity,
  });
}

abstract interface class PaymentMethodRecognizer {
  PaymentMethodPlatform get platform;
  bool matches(String packageName, String activity);
  PaymentMethodObservation? recognize(PaymentMethodEvent event);
}

PaymentMethodObservation? recognizePaymentMethod(
  PaymentMethodEvent event, {
  required List<PaymentMethodRecognizer> recognizers,
});
```

- [ ] **Step 1: Write the failing tests**

Create `test/domain/payment_method_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/model/payment_method.dart';
import 'package:flowledger/domain/parser/payment_method.dart';
import 'package:flowledger/infra/capture/alipay_payment_method_recognizer.dart';
import 'package:flowledger/infra/capture/wechat_payment_method_recognizer.dart';

void main() {
  test('Alipay recognizer parses a payment-method click event', () {
    final event = PaymentMethodEvent(
      packageName: 'com.taobao.taobao',
      activity: 'com.alipay.android.msp.ui.views.MspContainerActivity',
      lines: [
        '工商银行',
        '储蓄卡(5590)',
        '优先使用此方式，按支付顺序完成付款',
      ],
      occurredAt: DateTime(2026, 12, 9, 18, 36),
    );

    final observation = recognizePaymentMethod(
      event,
      recognizers: const [
        WechatPaymentMethodRecognizer(),
        AlipayPaymentMethodRecognizer(),
      ],
    );

    expect(observation?.platform, PaymentMethodPlatform.alipay);
    expect(observation?.method, '工商银行储蓄卡(5590)');
  });

  test('WeChat recognizer parses a labeled payment-method line', () {
    final event = PaymentMethodEvent(
      packageName: 'com.tencent.mm',
      activity: 'com.tencent.mm.plugin.remittance.ui.RemittanceUI',
      lines: [
        '转账给 方晶',
        '1.00',
        '付款方式',
        '零钱通',
      ],
      occurredAt: DateTime(2026, 12, 9, 18, 36),
    );

    final observation = recognizePaymentMethod(
      event,
      recognizers: const [
        WechatPaymentMethodRecognizer(),
        AlipayPaymentMethodRecognizer(),
      ],
    );

    expect(observation?.platform, PaymentMethodPlatform.wechat);
    expect(observation?.method, '零钱通');
  });

  test('Unmatched package returns null', () {
    final event = PaymentMethodEvent(
      packageName: 'com.example.app',
      activity: 'com.example.MainActivity',
      lines: const ['工商银行', '储蓄卡(5590)'],
      occurredAt: DateTime(2026, 12, 9, 18, 36),
    );

    expect(
      recognizePaymentMethod(
        event,
        recognizers: const [
          WechatPaymentMethodRecognizer(),
          AlipayPaymentMethodRecognizer(),
        ],
      ),
      isNull,
    );
  });
}
```

- [ ] **Step 2: Run the tests and verify they fail**

Run:

```bash
flutter test test/domain/payment_method_test.dart
```

Expected: compilation fails because `payment_method.dart` does not exist.

- [ ] **Step 3: Implement the minimal model and recognizers**

Create `lib/domain/model/payment_method.dart` with the types above.

Create `lib/domain/parser/payment_method.dart`:

```dart
import '../model/payment_method.dart';

PaymentMethodObservation? recognizePaymentMethod(
  PaymentMethodEvent event, {
  required List<PaymentMethodRecognizer> recognizers,
}) {
  for (final recognizer in recognizers) {
    if (!recognizer.matches(event.packageName, event.activity)) continue;
    final observation = recognizer.recognize(event);
    if (observation != null) return observation;
  }
  return null;
}
```

Create `lib/infra/capture/alipay_payment_method_recognizer.dart` and
`lib/infra/capture/wechat_payment_method_recognizer.dart` with app-specific text parsing.

- [ ] **Step 4: Run the tests and verify they pass**

Run:

```bash
flutter test test/domain/payment_method_test.dart
```

Expected: all three tests pass.

- [ ] **Step 5: Commit**

```bash
git add lib/domain/model/payment_method.dart \
  lib/domain/parser/payment_method.dart \
  lib/infra/capture/alipay_payment_method_recognizer.dart \
  lib/infra/capture/wechat_payment_method_recognizer.dart \
  test/domain/payment_method_test.dart
git commit -m "feat: add payment method recognizers"
```

---

### Task 2: Parser and persistence integration

**Files:**

- Modify: `lib/domain/model/draft.dart`
- Modify: `lib/domain/model/page_text.dart`
- Modify: `lib/domain/parser/csv_result.dart`
- Modify: `lib/domain/model/op.dart`
- Modify: `lib/application/capture/watcher_parsers.dart`
- Modify: `lib/application/usecases/capture_events.dart`
- Test: `test/application/payment_method_capture_test.dart`
- Test: `test/domain/page_extension_test.dart`

**Interfaces:**

- Adds to `CaptureKind`:

```dart
paymentMethod,
```

- Adds to `CsvParseResult`:

```dart
final PaymentMethodObservation? paymentMethod;
```

- Adds to `Parsed`:

```dart
final PaymentMethodObservation? paymentMethod;
```

- Adds to `PaymentPageText`:

```dart
final PaymentMethodObservation? paymentMethodHint;
```

- [ ] **Step 1: Write the failing parser and persistence tests**

Create `test/application/payment_method_capture_test.dart` with tests for:

1. A `CaptureKind.paymentMethod` event parses into a `PaymentMethodObservation`.
2. A later Alipay result page uses the latest payment-method observation to fill `accountHint`.
3. `Parsed` serializes and deserializes `paymentMethod`.
4. A payment-method event does not create a transaction draft.

- [ ] **Step 2: Run the tests and verify they fail**

Run:

```bash
flutter test test/application/payment_method_capture_test.dart
```

Expected: compilation fails because `CaptureKind.paymentMethod` does not exist.

- [ ] **Step 3: Implement the parser and persistence integration**

- Add `CaptureKind.paymentMethod`.
- Add `paymentMethod` to `CsvParseResult` and `Parsed`.
- Extend `PaymentPageText` with `paymentMethodHint`.
- Update `parsePaymentPageEvent` to call `recognizePaymentMethod`.
- Update `CaptureEventsUseCase` to:
  - parse `paymentMethod` events,
  - append `RawCaptured` and `Parsed`,
  - keep the latest observation per platform in memory,
  - pass the latest hint into later page parses.

- [ ] **Step 4: Run the tests and verify they pass**

Run:

```bash
flutter test test/application/payment_method_capture_test.dart \
  test/domain/page_extension_test.dart
```

Expected: all tests pass.

- [ ] **Step 5: Commit**

```bash
git add lib/domain/model/draft.dart \
  lib/domain/model/page_text.dart \
  lib/domain/parser/csv_result.dart \
  lib/domain/model/op.dart \
  lib/application/capture/watcher_parsers.dart \
  lib/application/usecases/capture_events.dart \
  test/application/payment_method_capture_test.dart \
  test/domain/page_extension_test.dart
git commit -m "feat: persist payment method observations"
```

---

### Task 3: Android payment-method watcher

**Files:**

- Create: `android/app/src/main/kotlin/online/jjji/flowledger/capture/PaymentMethodWatcher.kt`
- Modify: `android/app/src/main/kotlin/online/jjji/flowledger/capture/PaymentPageCaptureService.kt`
- Modify: `android/app/src/main/kotlin/online/jjji/flowledger/capture/PageWatcher.kt`
- Test: `android/app/src/test/kotlin/online/jjji/flowledger/capture/PaymentMethodWatcherTest.kt`

**Interfaces:**

- Produces:

```kotlin
object PaymentMethodWatcher {
    fun onEvent(service: AccessibilityService, event: AccessibilityEvent)
}
```

- [ ] **Step 1: Write the failing Android test**

Create `PaymentMethodWatcherTest.kt` with tests for:

1. A payment-method click event is enqueued as `paymentMethod`.
2. A password-page event is ignored.
3. An unrelated click event is ignored.

- [ ] **Step 2: Run the Android test and verify it fails**

Run:

```bash
cd android
./gradlew testDebugUnitTest --tests \
  'online.jjji.flowledger.capture.PaymentMethodWatcherTest'
```

Expected: compilation fails because `PaymentMethodWatcher` does not exist.

- [ ] **Step 3: Implement the Android watcher**

- Listen to `TYPE_VIEW_CLICKED`.
- Extract `event.text`.
- Filter to payment-method-like text:
  - bank / card names,
  - `付款方式` / `支付方式`,
  - known wallet tokens.
- Enqueue through the existing page queue with:
  - `kind = "paymentMethod"`
  - `payload = event.text.joinToString("\n")`
  - meta containing package, activity, windowId, and `pageKind = "paymentMethod"`.

- [ ] **Step 4: Run the Android test and verify it passes**

Run:

```bash
cd android
./gradlew testDebugUnitTest --tests \
  'online.jjji.flowledger.capture.PaymentMethodWatcherTest'
```

Expected: all tests pass.

- [ ] **Step 5: Commit**

```bash
git add android/app/src/main/kotlin/online/jjji/flowledger/capture/PaymentMethodWatcher.kt \
  android/app/src/main/kotlin/online/jjji/flowledger/capture/PaymentPageCaptureService.kt \
  android/app/src/main/kotlin/online/jjji/flowledger/capture/PageWatcher.kt \
  android/app/src/test/kotlin/online/jjji/flowledger/capture/PaymentMethodWatcherTest.kt
git commit -m "feat: capture payment method clicks on Android"
```

---

### Task 4: End-to-end verification

**Files:**

- Modify: `docs/page-adaptation.md`
- Test: existing Dart and Android tests

- [ ] **Step 1: Add documentation**

Document:

- how payment-method events are captured,
- how recognizers are added per app,
- how latest observations fill missing account hints.

- [ ] **Step 2: Run the full Dart suite**

Run:

```bash
flutter test
```

Expected: all tests pass.

- [ ] **Step 3: Run the full Android unit suite**

Run:

```bash
cd android
./gradlew testDebugUnitTest
```

Expected: all tests pass.

- [ ] **Step 4: Commit documentation and final fixes**

```bash
git add docs/page-adaptation.md
git commit -m "docs: explain payment method capture"
```
