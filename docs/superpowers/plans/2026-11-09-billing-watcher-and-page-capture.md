# BillingWatcher 来源层与支付页面采集 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 把通知、短信、支付页面统一成并列的 `BillingWatcher` 来源，新增无障碍支付页面采集，并把去重从“来源优先级”改成“匹配键 + 字段显式性”；同时给用户一条可操作的保活引导，避免无障碍服务被系统或厂商杀掉。

**Architecture:** 采集层每个来源一个 watcher，各自有队列、状态与权限入口，统一由 `WatcherRegistry` 驱动 `drain → parse → RawCaptured/Parsed → ack`。页面 watcher 只读无障碍节点文本并做传输层粗筛，语义解析仍在 Domain。合并层按交易号强键或账户+金额+方向+时间窗分组，字段取值看“是否显式”，来源只作为证据集合；显示优先级只留在 UI。保活引导通过独立 `DeviceBridge` 端口暴露无障碍、电池优化、自启动与最近任务锁定的状态和跳转。

**Tech Stack:** Dart / Flutter、Kotlin Android、现有 `flutter_test`、现有文件仓储；不新增第三方依赖。

**Spec:** `docs/architecture.md`（分层与采集链路）、`docs/superpowers/specs/2026-11-08-payment-path-model-design.md`（匹配与待确认）、以及本计划的“来源层决策”一节（目前没有单独的 watcher spec）。

## Global Constraints

- 金额一律整数分，禁止浮点。
- `lib/domain` 保持纯 Dart：禁止 `package:flutter/*`、`dart:io`、`drm`、网络插件；不读时钟、不写日志。
- 来源层（watcher）一律并列，Domain 不得出现“通知比短信权威”这类来源排序。
- 页面采集只读无障碍节点文本；本计划不截图、不做 OCR。截图与 OCR 放到后续独立计划。
- 无障碍服务不得读取密码或可编辑控件；节点树不完整、出现密码控件、页面含敏感词时整页拒绝。
- 不新增 Xposed、Root、Shizuku 或第三方采集依赖。
- 不申请 `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`；电池优化只跳系统设置列表，避免上架审核风险。
- 所有采集原文与诊断只存本机；采集日志继续走现有环形裁剪。
- 旧 `op_log` 必须能继续加载：`TxnDraft` 新增字段必须有默认值，`CaptureKind` 只增不改语义。
- 每个任务结束必须通过 `flutter test` 与 `flutter analyze`；涉及 Kotlin 的任务额外通过 `cd android && ./gradlew :app:compileDebugKotlin`。

## Review Focus

- 通知和页面抓到同一笔支付：只能生成一条流水，`sources` 取并集，不能重复计支出。
- 两条同额真实支付 + 一条同额页面：不能自动塌缩成一笔，必须进 `mergeCandidate` 让用户选。
- 页面上的红包、优惠、积分、返现金额：不能被当成实付金额入账。
- 无障碍服务被系统重绑、进程被杀后重启：队列不能丢，同一页面不能重复入账。
- 电池优化、自启动、最近任务锁定无法可靠查询：UI 必须显示“上次确认”，不能假装已开启。

---

## Task 1: `BillingWatcher` 端口、注册表与按来源队列

**Files:**
- Create: `lib/ports/billing_watcher.dart`
- Create: `lib/ports/device_bridge.dart`
- Create: `lib/application/capture/watcher_registry.dart`
- Create: `lib/infra/capture/android_billing_watcher.dart`
- Create: `lib/infra/capture/unsupported_billing_watcher.dart`
- Create: `lib/infra/device/android_device_bridge.dart`
- Create: `lib/infra/device/unsupported_device_bridge.dart`
- Create: `test/application/watcher_registry_test.dart`
- Modify: `lib/application/capture/capture_runner.dart`
- Modify: `lib/application/usecases/capture_events.dart`
- Modify: `lib/ui/widgets/capture_status_card.dart`
- Modify: `lib/app/bootstrap.dart`
- Modify: `test/application/capture_events_test.dart`
- Modify: `test/ui/capture_status_card_test.dart`
- Modify: `test/app/app_navigation_test.dart`
- Modify: `android/app/src/main/kotlin/com/tuxjie/flowledger/capture/CaptureStore.kt`
- Modify: `android/app/src/main/kotlin/com/tuxjie/flowledger/MainActivity.kt`
- Delete after migration: `lib/ports/capture_source.dart`, `lib/infra/capture/android_capture_source.dart`, `lib/infra/capture/unsupported_capture_source.dart`

**Interfaces:**
- Produces:
```dart
final class CapturedEvent {
  const CapturedEvent({
    required this.id,
    required this.kind,
    required this.payload,
    required this.occurredAt,
    this.meta = const {},
  });
  final String id;
  final CaptureKind kind;
  final String payload;
  final DateTime occurredAt;
  final Map<String, String> meta;
}

final class WatcherStatus {
  const WatcherStatus({
    required this.source,
    required this.running,
    required this.permissionGranted,
    this.pending = 0,
    this.lastError,
  });
  final TxnSource source;
  final bool running;
  final bool permissionGranted;
  final int pending;
  final String? lastError;
}

typedef BillingEventParser = CsvParseResult Function(CapturedEvent event);

abstract interface class BillingWatcher {
  TxnSource get source;
  int get parserVersion;
  BillingEventParser get parser;

  Future<WatcherStatus> status();
  Future<List<CapturedEvent>> drain();
  Future<void> ack();
  Future<void> start();
  Future<void> stop();
  Future<void> requestPermission();
}

final class WatchBatch {
  const WatchBatch({required this.watcher, required this.events});
  final BillingWatcher watcher;
  final List<CapturedEvent> events;
}

final class CaptureOverview {
  const CaptureOverview(this.watchers);
  final List<WatcherStatus> watchers;
  int get pending => watchers.fold(0, (sum, item) => sum + item.pending);
  bool get anyRunning => watchers.any((item) => item.running);
}

final class WatcherRegistry {
  WatcherRegistry(Iterable<BillingWatcher> watchers);
  List<BillingWatcher> get all;
  Future<List<WatchBatch>> drainAll();
  Future<void> ackAll(Iterable<WatchBatch> batches);
  Future<List<WatcherStatus>> statusAll();
  BillingWatcher? bySource(TxnSource source);
}

abstract interface class DeviceBridge {
  Future<bool> saveFile(String path);
}
```
- Kotlin channel `flowledger/capture` 方法改为带 `queue` 参数：
  - `status(queue)` → `{running, permissionGranted, pending, lastError?}`
  - `drain(queue)` → 事件数组
  - `ack(queue)`
  - `requestPermission(queue)`
  - `start(queue)` / `stop(queue)`
  - `saveFile(path)` 不变
- `queue` 取值：`notify`、`sms`、`page`；事件里 `source` 仍是 `CaptureKind.name`。

- [ ] **Step 1: 写失败测试 `W-01 注册表按来源 drain，只确认有事件的来源`**

```dart
test('W-01 注册表按来源 drain，只确认有事件的来源', () async {
  final notify = FakeWatcher(
    source: TxnSource.notify,
    events: [notification()],
  );
  final sms = FakeWatcher(source: TxnSource.sms, events: const []);
  final registry = WatcherRegistry([notify, sms]);

  final batches = await registry.drainAll();
  expect(batches, hasLength(1));
  expect(batches.single.watcher.source, TxnSource.notify);
  expect(batches.single.events, hasLength(1));

  await registry.ackAll(batches);
  expect(notify.ackCount, 1);
  expect(sms.ackCount, 0);
});
```

- [ ] **Step 2: 跑测试确认失败**

Run: `flutter test test/application/watcher_registry_test.dart --plain-name 'W-01'`
Expected: FAIL，`billing_watcher.dart` / `watcher_registry.dart` 不存在。

- [ ] **Step 3: 实现端口、注册表与 Android 适配器**

`WatcherRegistry.drainAll()` 顺序调用每个 `watcher.drain()`；单个 watcher 抛错时记录诊断并继续。`ackAll` 只 ack `batches` 里出现过的 watcher。`statusAll` 逐个取状态，失败时返回 `permissionGranted: false` 的 `WatcherStatus`，不抛异常。

`AndroidBillingWatcher` 构造参数 `source`、`parserVersion`、`parser`，channel 默认 `MethodChannel('flowledger/capture')`。`status` 读 `raw['permissionGranted'] == true`、`raw['running'] == true`、`pending`；`drain` 用 `CaptureKind.values.asNameMap()` 还原 `kind`，坏事件跳过。

- [ ] **Step 4: 跑测试确认通过**

Run: `flutter test test/application/watcher_registry_test.dart`
Expected: PASS。

- [ ] **Step 5: 把 `CaptureEventsUseCase` 改成按 watcher 解析**

签名改为：

```dart
final class CaptureEventsUseCase {
  const CaptureEventsUseCase({
    required this.session,
    required this.registry,
    required this.diagnostics,
  });
  final LedgerSession session;
  final WatcherRegistry registry;
  final Diagnostics diagnostics;
  Future<CaptureReport> call();
}
```

`call()` 先 `registry.drainAll()`，对每个批次用 `batch.watcher.parser(event)` 解析；写入 `RawCaptured` 与 `Parsed` 时 `parserVersion` 取 `batch.watcher.parserVersion`；提交成功后 `registry.ackAll(freshBatches)`。解析异常仍写 `ParseIssue`，原文不丢。

- [ ] **Step 6: 更新 `CaptureRunner` 与 bootstrap**

`CaptureRunner` 构造改为 `registry`、`capture`、`diagnostics`、`device`；`status()` 返回 `CaptureOverview`；`Future<bool> saveFile(String path) => device.saveFile(path)`。`bootstrap()` 构造 `AndroidDeviceBridge` 并注入。通知与短信两个 `AndroidBillingWatcher`（非 Android 用 `UnsupportedBillingWatcher`）也在这里构造，并注入对应的解析函数与版本。解析函数集中放在 `lib/application/capture/watcher_parsers.dart`（`parseNotifyEvent` / `parseSmsEvent`），避免 use case 里出现 `switch (kind)`。

- [ ] **Step 7: Kotlin 队列改成按来源分目录**

`CaptureStore` 的 `enqueue` 增加 `queue: String`；`drain(context, queue)`、`ack(context, queue)`、`pendingCount(context, queue)` 都按 `capture/<queue>/pending.jsonl` 与 `draining.jsonl` 操作。`MainActivity` 所有采集方法读取 `call.argument<String>("queue")`，缺省 `notify`。

`status(queue)` 暂时保留旧权限判断：`notify` 看通知使用权，`sms` 看 `RECEIVE_SMS`，`page` 返回未授权；`running` 与权限一致；`requestPermission(queue)` 分别打开通知设置、请求短信权限、打开无障碍设置。

- [ ] **Step 8: 更新现有测试并跑全量**

`test/application/capture_events_test.dart` 改用 `FakeWatcher` + `WatcherRegistry`；`test/ui/capture_status_card_test.dart` 与 `test/app/app_navigation_test.dart` 改用 registry + fake device，保持旧文案断言（Task 7 再改成按来源列表）。`lib/ui/widgets/capture_status_card.dart` 先只把 `status.ready` / `pending` 换成 `CaptureOverview.anyRunning` / `pending`，布局不动。跑：

Run: `flutter test test/application/watcher_registry_test.dart test/application/capture_events_test.dart`
Expected: PASS。

Run: `flutter analyze`
Expected: `No issues found!`

Run: `cd android && ./gradlew :app:compileDebugKotlin`
Expected: BUILD SUCCESSFUL。

- [ ] **Step 9: 提交**

```bash
git add lib/ports lib/application lib/infra/capture lib/infra/device lib/app/bootstrap.dart test/application test/ui android/app/src/main/kotlin/com/tuxjie/flowledger
git commit -m "refactor: introduce billing watcher registry and per-source queues"
```

---

## Task 2: Kotlin watcher 类，通知与短信迁移到 daemon 注册表

**Files:**
- Create: `android/app/src/main/kotlin/com/tuxjie/flowledger/capture/BillingWatcher.kt`
- Create: `android/app/src/main/kotlin/com/tuxjie/flowledger/capture/WatcherRegistry.kt`
- Create: `android/app/src/main/kotlin/com/tuxjie/flowledger/capture/NotificationWatcher.kt`
- Create: `android/app/src/main/kotlin/com/tuxjie/flowledger/capture/SmsWatcher.kt`
- Modify: `android/app/src/main/kotlin/com/tuxjie/flowledger/capture/NotificationCaptureService.kt`
- Modify: `android/app/src/main/kotlin/com/tuxjie/flowledger/capture/SmsReceiver.kt`
- Modify: `android/app/src/main/kotlin/com/tuxjie/flowledger/MainActivity.kt`

**Interfaces:**
- Produces:
```kotlin
interface BillingWatcher {
    val id: String
    fun status(context: Context): Map<String, Any?>
    fun requestPermission(context: Context)
    fun start(context: Context) {}
    fun stop(context: Context) {}
    fun enqueue(
        context: Context,
        kind: String,
        payload: String,
        occurredAtMs: Long,
        meta: Map<String, String?>,
    )
}

object WatcherRegistry {
    val notification: NotificationWatcher
    val sms: SmsWatcher
    val all: List<BillingWatcher>
    fun byId(id: String): BillingWatcher?
}
```

- [ ] **Step 1: 把通知过滤搬进 `NotificationWatcher`**

`NotificationWatcher.enqueue` 保持现有 `looksLikePayment` 行为：只放行微信/支付宝、含金额与支付关键词的通知；非命中只写 `capture.notification_ignored`。`NotificationCaptureService.handleNotification` 改为组装 `kind`、`payload`、`meta` 后调用 `WatcherRegistry.notification.enqueue(...)`，不再直接调用 `CaptureStore`。

- [ ] **Step 2: 把短信过滤搬进 `SmsWatcher`**

`SmsWatcher.enqueue` 保持现有 `looksLikeBankSms`；`SmsReceiver` 只负责取短信、脱敏发送方、调用 watcher。

- [ ] **Step 3: `WatcherRegistry` 与 `MainActivity` 接线**

`byId("notify")` 返回 `notification`，`byId("sms")` 返回 `sms`。页面 watcher 在 Task 4 再注册进 `all` 与 `byId`。`MainActivity.status/requestPermission/start/stop` 改为 `WatcherRegistry.byId(queue)?.status(this)` 等，不再写 `when (queue)`。

- [ ] **Step 4: 编译与手工回归**

Run: `cd android && ./gradlew :app:compileDebugKotlin`
Expected: BUILD SUCCESSFUL。

手工验证：微信支付通知仍能入队；银行短信仍能入队；`capture/notify` 与 `capture/sms` 目录各自出现 `pending.jsonl`。

- [ ] **Step 5: 提交**

```bash
git add android/app/src/main/kotlin/com/tuxjie/flowledger
git commit -m "refactor: move notification and sms capture behind watcher daemons"
```

---

## Task 3: 页面解析器与字段显式性

**Files:**
- Create: `lib/domain/model/page_text.dart`
- Create: `lib/domain/parser/payment_page.dart`
- Modify: `lib/domain/model/draft.dart`
- Modify: `lib/domain/model/ledger_view.dart`
- Modify: `lib/domain/derive.dart`
- Modify: `lib/domain/rules/dedupe.dart`
- Modify: `lib/domain/parser/notify.dart`
- Modify: `lib/domain/parser/sms.dart`
- Modify: `lib/domain/parser/wechat_csv.dart`
- Modify: `lib/domain/parser/alipay_csv.dart`
- Modify: `lib/domain/parser/pouch_csv.dart`
- Modify: `lib/domain/parser/jd_csv.dart`
- Modify: `lib/domain/parser/meituan_csv.dart`
- Test: `test/domain/payment_page_test.dart`
- Test: `test/domain/op_test.dart`

**Interfaces:**
- Produces:
```dart
enum CaptureKind {
  // ...现有值
  wechatPage,
  alipayPage,
}

final class TxnDraft {
  const TxnDraft({
    // ...现有参数
    this.timeExplicit = false,
    this.counterpartyExplicit = false,
  });
  final bool timeExplicit;
  final bool counterpartyExplicit;
}

TxnSource 增加 `page`（定义在 `lib/domain/model/ledger_view.dart`）。

final class PaymentPageText {
  const PaymentPageText({
    required this.packageName,
    required this.activity,
    required this.lines,
    this.visitId,
    this.orderId,
  });
  final String packageName;
  final String activity;
  final List<String> lines;
  final String? visitId;
  final String? orderId;
}

CsvParseResult parsePaymentPage(
  PaymentPageText page, {
  required DateTime recordedAt,
});

const paymentPageParserVersion = 1;
```

- [ ] **Step 1: 写失败测试 `P-01 微信支付成功页解析出金额、商户、交易号与显式时间`**

```dart
test('P-01 微信支付成功页解析出金额、商户、交易号与显式时间', () {
  final result = parsePaymentPage(
    const PaymentPageText(
      packageName: 'com.tencent.mm',
      activity: 'com.tencent.mm.framework.app.UIPageFragmentActivity',
      lines: [
        '支付成功',
        '¥ 12.00',
        '商户全称：便利店',
        '支付时间 2026-11-09 10:30:12',
        '交易单号 4200001234202611091234567890',
      ],
    ),
    recordedAt: t0,
  );

  final draft = result.drafts.single;
  expect(draft.amountCents, 1200);
  expect(draft.direction, Direction.outflow);
  expect(draft.counterparty, '便利店');
  expect(draft.externalId, '4200001234202611091234567890');
  expect(draft.occurredAt, DateTime(2026, 11, 9, 10, 30, 12));
  expect(draft.accountHint, '零钱');
  expect(draft.timeExplicit, isTrue);
  expect(draft.counterpartyExplicit, isTrue);
});
```

再写其余失败测试：

- `P-02 优惠/红包金额不抢占实付金额`：页面同时有 `实付款 12.00`、`优惠 3.00`、`红包 1.00`，断言金额 1200。
- `P-03 多个实付金额不猜`：两个不同的 `实付款`，断言 `drafts` 为空且 `issues` 有 `金额`。
- `P-04 密码页/历史账单页拒绝`：含 `请输入支付密码` 或 `全部账单`，断言无 draft。
- `P-05 无交易号仍解析`：断言 draft 存在、`externalId == null`。
- `P-06 支付宝收款到账为流入`：含 `收款到账`，断言 `Direction.inflow`、`accountHint == '支付宝余额'`。
- `P-07 旧 TxnDraft JSON 没有显式性字段时默认 false`：`TxnDraft.fromJson` 断言两个字段为 `false`。
- `P-08 页面来源映射`：断言 `sourceOf(CaptureKind.wechatPage) == TxnSource.page`、`platformOf(CaptureKind.alipayPage) == TxnPlatform.alipay`。

- [ ] **Step 2: 跑测试确认失败**

Run: `flutter test test/domain/payment_page_test.dart`
Expected: FAIL，`payment_page.dart` 不存在或 `CaptureKind.wechatPage` 不存在。

- [ ] **Step 3: 实现 `parsePaymentPage`**

规则固定为：

- 成功词：`支付成功`、`付款成功`、`交易成功`、`转账成功`、`对方已收款`、`已被接收`。
- 拒绝词：`请输入支付密码`、`确认支付`、`确认付款`、`支付失败`、`交易关闭`、`已退还`、`退款中`、`待支付`、`全部账单`、`账单详情`、`交易详情`。
- 金额标签：`实付款`、`实付金额`、`实际支付`、`支付金额`、`付款金额`、`转账金额`、`收款金额`。
- 营销词：`优惠`、`红包`、`立减`、`积分`、`返现`、`优惠券`、`抵扣`。
- 有标签金额时只用标签金额；否则用全部非营销金额。最终必须恰好一个且大于 0。
- 商户标签：`商户全称`、`商户名称`、`收款方`、`付款方`、`交易对方`。
- 时间标签：`支付时间`、`付款时间`、`交易时间`、`转账时间`；没有则用 `recordedAt`，`timeExplicit = false`。
- 订单号标签：`交易单号`、`订单号`、`商户单号`；没有则读 `page.orderId`。
- 账户：`com.tencent.mm` → `零钱`；`com.eg.android.AlipayGphone` → `支付宝余额`。
- 方向：含 `收款到账` / `收款成功` → `inflow`，否则 `outflow`。
- `description`：微信 → `微信支付页面`；支付宝 → `支付宝页面`。

- [ ] **Step 4: 给 `TxnDraft` 加字段并更新现有解析器**

`TxnDraft` 增加 `timeExplicit`、`counterpartyExplicit`，`toJson` 写出，`fromJson` 缺省 `false`。现有解析器按能力标注：

- `parseNotify`：`timeExplicit: false`；`counterpartyExplicit: peer != null`。
- `parseBankSms`：`timeExplicit: timeMatch != null`；`counterpartyExplicit: false`。
- CSV / 小荷包 / 京东 / 美团：`timeExplicit: true`；`counterpartyExplicit: counterparty.trim().isNotEmpty`。
- `ledger_view.dart` 的 `TxnSource` 增加 `page`；`derive.dart` 的 `sourceOf` / `platformOf` / `canonicalAccountHint` 增加 `wechatPage` / `alipayPage`。
- 在 Task 5 删除优先级之前，`dedupe.dart` 的 `_priorityOfSource` 给 `TxnSource.page` 一个临时值 `2`，避免枚举 switch 编译失败。

- [ ] **Step 5: 跑测试并提交**

Run: `flutter test test/domain/payment_page_test.dart test/domain/op_test.dart`
Expected: PASS。

Run: `flutter test`
Expected: 全部 PASS（现有解析器测试不受默认值影响）。

```bash
git add lib/domain/parser lib/domain/model/draft.dart test/domain
git commit -m "feat: parse payment result pages and tag explicit draft fields"
```

---

## Task 4: 页面 watcher（无障碍服务，只读文本）

**Files:**
- Create: `android/app/src/main/kotlin/com/tuxjie/flowledger/capture/PageWatcher.kt`
- Create: `android/app/src/main/kotlin/com/tuxjie/flowledger/capture/PageWindowTracker.kt`
- Create: `android/app/src/main/kotlin/com/tuxjie/flowledger/capture/PageProbe.kt`
- Create: `android/app/src/main/kotlin/com/tuxjie/flowledger/capture/PageGate.kt`
- Create: `android/app/src/main/kotlin/com/tuxjie/flowledger/capture/PageClaim.kt`
- Create: `android/app/src/main/kotlin/com/tuxjie/flowledger/capture/PaymentPageCaptureService.kt`
- Create: `android/app/src/main/res/xml/accessibility_service.xml`
- Create: `android/app/src/main/res/values/strings.xml`
- Modify: `android/app/src/main/AndroidManifest.xml`
- Modify: `android/app/src/main/kotlin/com/tuxjie/flowledger/MainActivity.kt`
- Modify: `lib/app/bootstrap.dart`

**Interfaces:**
- `PaymentPageCaptureService : AccessibilityService`，`onServiceConnected` 设置 flags/eventTypes，`onAccessibilityEvent` 委托 `WatcherRegistry.page.onEvent(this, event)`。
- `PageWatcher` 实现 `BillingWatcher`，`id = "page"`。
- `PageProbe.read(service, windowId): PageSnapshot?`，`PageSnapshot(lines, editable, truncated, packageName, activity, windowId)`。
- `PageGate.accept(snapshot): Boolean`。
- `PageClaim.claim(snapshot): Boolean`。

- [ ] **Step 1: 写无障碍服务与注册**

`accessibility_service.xml`：

```xml
<accessibility-service xmlns:android="http://schemas.android.com/apk/res/android"
    android:accessibilityEventTypes="typeWindowStateChanged|typeWindowsChanged|typeWindowContentChanged"
    android:accessibilityFlags="flagRetrieveInteractiveWindows|flagIncludeNotImportantViews"
    android:accessibilityFeedbackType="feedbackGeneric"
    android:notificationTimeout="0"
    android:canRetrieveWindowContent="true"
    android:description="@string/accessibility_description"
    android:isAccessibilityTool="false" />
```

`AndroidManifest.xml` 注册：

```xml
<service
    android:name=".capture.PaymentPageCaptureService"
    android:exported="false"
    android:label="流水账本页面识别"
    android:permission="android.permission.BIND_ACCESSIBILITY_SERVICE">
    <intent-filter>
        <action android:name="android.accessibilityservice.AccessibilityService" />
    </intent-filter>
    <meta-data
        android:name="android.accessibilityservice"
        android:resource="@xml/accessibility_service" />
</service>
```

`strings.xml` 写 `accessibility_description` 与 `accessibility_label`，文案说明“只读取微信/支付宝支付结果页的可见文字，不读取密码、不截图”。

- [ ] **Step 2: 实现 `PageWindowTracker` 与 `PageProbe`**

`PageWindowTracker` 用 `ConcurrentHashMap<Int, String>` 记录 `windowId → activity`，在 `TYPE_WINDOW_STATE_CHANGED` 时更新；`TYPE_WINDOWS_CHANGED` 且 `WINDOWS_CHANGE_REMOVED` 时清理。只记录白名单包名。

`PageProbe` 从目标窗口的 root 做有界 BFS：

- 最多 400 个节点、深度 64、文本 16000 字符；
- 只读 `isVisibleToUser` 节点的 `text` 与 `contentDescription`；
- 命中 `isEditable` 或 `isPassword` 立即返回 `editable = true`；
- 超出预算或子节点超过 80 个时 `truncated = true`；
- 所有节点在 `finally` 里 `recycle()`。

- [ ] **Step 3: 实现 `PageGate` 与 `PageClaim`**

`PageGate.accept` 只做传输层粗筛：

- 包名必须是 `com.tencent.mm` 或 `com.eg.android.AlipayGphone`；
- 必须包含成功词之一：`支付成功`、`付款成功`、`交易成功`、`转账成功`、`对方已收款`、`已被接收`；
- 必须包含 `¥`、`￥` 或 `元`；
- 含 `密码`、`验证码`、`确认支付`、`确认付款` 时拒绝；
- `editable` 或 `truncated` 时拒绝；
- Activity 含 `detail`、`orderinfo`、`billhistory`、`transactionrecord`（忽略大小写）时拒绝。

`PageClaim` 用 `SHA-256(package|activity|windowId|normalizedText)` 生成签名，保留 256 条 LRU；同一签名已 claim 时丢弃。claim 只防事件风暴，不承担账本去重。

- [ ] **Step 4: 实现 `PageWatcher.onEvent`**

只处理白名单包名。`TYPE_WINDOW_STATE_CHANGED` 更新 tracker；`TYPE_WINDOW_CONTENT_CHANGED` 仅在 `PageGate` 可能命中时读取。读取使用一个 conflated 的 `Channel<Unit>`，每次事件只保留一个待处理检查；检查内部最多重试 6 次、每次间隔 120ms，覆盖页面异步渲染。

通过 Gate 后：

```kotlin
CaptureStore.enqueue(
    context = service,
    queue = "page",
    source = if (packageName == "com.tencent.mm") "wechatPage" else "alipayPage",
    payload = snapshot.lines.joinToString("\n"),
    occurredAtMs = System.currentTimeMillis(),
    meta = mapOf(
        "package" to packageName,
        "activity" to snapshot.activity,
        "windowId" to snapshot.windowId.toString(),
        "orderId" to extractOrderId(snapshot.lines),
        "truncated" to snapshot.truncated.toString(),
    ),
)
```

不通过时写 `capture.page_rejected`，字段包含 `package`、`activity`、`reason`、`nodes`、`truncated`，不写正文。

- [ ] **Step 5: 实现 `status` 与 `requestPermission`**

`PageWatcher.status` 先用本文件内的 `accessibilityEnabled(context)` 检查 `Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES` 是否包含 `ComponentName(context, PaymentPageCaptureService::class.java)`；`running = PaymentPageCaptureService.connected`；`pending = CaptureStore.pendingCount(context, "page")`。Task 6 再把这段检查抽到 `DeviceHealthBridge`，两边共用。

`requestPermission` 打开 `Settings.ACTION_ACCESSIBILITY_SETTINGS`。

把 `PageWatcher` 加入 `WatcherRegistry.all`，并让 `byId("page")` 返回它。

- [ ] **Step 6: 在 bootstrap 注册页面 watcher**

```dart
AndroidBillingWatcher(
  source: TxnSource.page,
  parserVersion: paymentPageParserVersion,
  parser: parsePaymentPageEvent,
)
```

`parsePaymentPageEvent` 放在 `lib/application/capture/watcher_parsers.dart`，把 `CapturedEvent` 转成 `PaymentPageText`（`payload` 按行切分，`meta` 取 `package` / `activity` / `visitId` / `orderId`），再调用 `parsePaymentPage`；只接受 `kind` 是 `wechatPage` / `alipayPage`。

- [ ] **Step 7: 编译并手工验证**

Run: `cd android && ./gradlew :app:compileDebugKotlin`
Expected: BUILD SUCCESSFUL。

手工验证（写入计划的验收记录，不提交截图）：

1. 在系统设置里开启「流水账本页面识别」。
2. 用微信扫一笔 0.01 元，停留在支付成功页。
3. 确认 `capture/page/pending.jsonl` 出现一条 `wechatPage` 事件，payload 含成功词与金额。
4. 在设置页点「立即采集」，流水出现一笔「微信支付页面」。
5. 密码页、账单详情页不产生事件。

- [ ] **Step 8: 提交**

```bash
git add android/app/src/main lib/app/bootstrap.dart lib/application/capture/watcher_parsers.dart
git commit -m "feat: capture payment result pages through accessibility text"
```

---

## Task 5: 匹配键合并，去掉 Domain 里的来源优先级

**Files:**
- Create: `lib/domain/rules/match.dart`
- Modify: `lib/domain/rules/dedupe.dart`
- Modify: `lib/domain/model/ledger_view.dart`
- Modify: `lib/domain/derive.dart`
- Modify: `lib/domain/derivation_config.dart`
- Test: `test/domain/dedupe_test.dart`
- Test: `test/domain/derive_test.dart`

**Interfaces:**
- Produces:
```dart
final class TxnGroup {
  const TxnGroup({
    required this.members,
    required this.ambiguous,
    this.strongKey,
  });
  final List<Txn> members;
  final bool ambiguous;
  final String? strongKey;
}

List<TxnGroup> groupTxns(List<Txn> txns, {required Duration window});

final class DraftProvenance {
  const DraftProvenance({
    this.timeExplicit = false,
    this.counterpartyExplicit = false,
  });
  final bool timeExplicit;
  final bool counterpartyExplicit;
}

final class MergeOutcome {
  const MergeOutcome({required this.txns, required this.pending});
  final List<Txn> txns;
  final List<PendingItem> pending;
}

MergeOutcome mergeTxns(
  List<Txn> txns, {
  DerivationConfig config = const DerivationConfig(),
  Map<String, DraftProvenance> provenance = const {},
});

enum PendingKind {
  // ...现有值
  mergeCandidate,
}

final class PendingItem {
  const PendingItem({
    // ...现有参数
    this.candidateTxnIds = const [],
  });
  final List<String> candidateTxnIds;
}
```

- [ ] **Step 1: 写失败测试 `U-20 页面 + 通知合并为一笔，来源并集`**

```dart
test('U-20 页面 + 通知合并为一笔，来源并集', () {
  final outcome = mergeTxns([
    txn(id: 'page-1', amount: 1200, at: t0, source: TxnSource.page),
    txn(id: 'notify-1', amount: 1200, at: t0, source: TxnSource.notify),
  ]);
  expect(outcome.txns, hasLength(1));
  expect(outcome.txns.single.sources, {TxnSource.page, TxnSource.notify});
  expect(outcome.pending, isEmpty);
});
```

再写：

- `U-21 页面 + 通知 + 短信合并为一笔`：三个来源各一条，断言 1 条、来源并集。
- `U-22 两条通知 + 一条页面同额不塌缩`：断言 3 条流水、1 条 `mergeCandidate`、`candidateTxnIds` 含三条 id。
- `U-23 显式商户冲突不合并`：页面与通知都显式给出不同商户，断言 2 条、1 条 `mergeCandidate`。
- `U-24 强键跨窗口合并`：两条 `externalId` 相同、时间差 1 天，断言 1 条。
- `U-25 来源顺序不影响结果`：先 notify 后 page、先 page 后 notify，断言合并结果 id 与来源集合一致。
- `U-26 金额冲突不合并`：同账户同方向、金额不同，断言 2 条且无 pending（它们本来就不是同一笔）。

- [ ] **Step 2: 跑测试确认失败**

Run: `flutter test test/domain/dedupe_test.dart --plain-name 'U-20'`
Expected: FAIL，`mergeTxns` 仍按 `priorityOf` 吸收，或 `PendingKind.mergeCandidate` 不存在。

- [ ] **Step 3: 实现 `groupTxns`**

先按强键分组：`externalId` 非空时，`externalId` 相同即同一组，不受时间窗限制。强键组内金额、方向、账户必须一致；不一致时整组标记 `ambiguous`。

无强键的流水按时间升序扫描，贪心归组：同账户、同金额、同方向、与组内锚点时间差 ≤ `window` 即入组。组内按 `TxnSource` 计数：

- 每个来源最多一条 → 可合并；
- 任一来源超过一条 → `ambiguous = true`，不自动合并。

- [ ] **Step 4: 实现 `mergeTxnGroup` 与 `mergeTxns`**

`mergeTxns` 遍历分组：

- `ambiguous` 组生成 `PendingItem(kind: mergeCandidate, txnId: members.first.id, candidateTxnIds: members.map((e) => e.id).toList(), message: '疑似同一笔：N 条同额流水')`，成员原样保留。
- 非 ambiguous 组合并成一条。survivor 取时间最早、id 最小的一条。
- 合并字段只看 `provenance`：
  - `occurredAt`：优先 `timeExplicit` 的成员；都有显式时间取最早。
  - `counterparty`：优先 `counterpartyExplicit` 的成员；都有显式且不同 → 该组降级为 `ambiguous`，在 `mergeTxns` 合并前检查（`groupTxns` 不依赖 provenance）。
  - `description`：取第一个非空。
  - `status`：任一成员 `refunded` → `refunded`；否则任一 `closed` → `closed`；否则 `ok`。
  - `externalId`：取第一个非空。
  - `sources` / `platforms`：并集。
- `derive` 先构造 `Map<String, DraftProvenance>`，key 为 `txn:${rawId}:${rowIndex}`，再调用 `mergeTxns`，把 `outcome.pending` 并入 `LedgerView.pending`。

- [ ] **Step 5: 删除 `priorityOf` 与旧窗口逻辑**

`dedupe.dart` 删除 `_priorityOfSource`、`priorityOf` 以及“只在不同优先级之间合并”的分支。`DerivationConfig` 保留 `mergeWindow`；另加 `strongKeyWindow` 不需要，强键不受窗口限制。检查全仓库不再引用 `priorityOf`。

- [ ] **Step 6: 跑测试并提交**

Run: `flutter test test/domain/dedupe_test.dart test/domain/derive_test.dart`
Expected: PASS。

Run: `flutter test`
Expected: 全部 PASS。

```bash
git add lib/domain/rules lib/domain/model/ledger_view.dart lib/domain/derive.dart lib/domain/derivation_config.dart test/domain
git commit -m "refactor: merge evidence by match keys instead of source priority"
```

---

## Task 6: `DeviceBridge` 保活状态与系统设置跳转

**Files:**
- Modify: `lib/ports/device_bridge.dart`
- Modify: `lib/infra/device/android_device_bridge.dart`
- Modify: `lib/infra/device/unsupported_device_bridge.dart`
- Create: `android/app/src/main/kotlin/com/tuxjie/flowledger/capture/DeviceHealthBridge.kt`
- Modify: `android/app/src/main/kotlin/com/tuxjie/flowledger/MainActivity.kt`
- Modify: `lib/app/bootstrap.dart`

**Interfaces:**
- Produces:
```dart
final class DeviceHealthStatus {
  const DeviceHealthStatus({
    this.accessibilityEnabled = false,
    this.batteryOptimizationIgnored = false,
    this.autoStartConfirmedAt,
    this.recentTaskLockedConfirmedAt,
  });
  final bool accessibilityEnabled;
  final bool batteryOptimizationIgnored;
  final DateTime? autoStartConfirmedAt;
  final DateTime? recentTaskLockedConfirmedAt;
}

abstract interface class DeviceBridge {
  Future<bool> saveFile(String path);
  Future<DeviceHealthStatus> health();
  Future<void> openAccessibilitySettings();
  Future<void> openBatteryOptimizationSettings();
  Future<void> openAutoStartSettings();
  Future<void> confirmAutoStart();
  Future<void> confirmRecentTaskLocked();
}
```
- Kotlin channel `flowledger/device`：`health`、`openAccessibilitySettings`、`openBatteryOptimizationSettings`、`openAutoStartSettings`、`confirmAutoStart`、`confirmRecentTaskLocked`。

- [ ] **Step 1: 实现 Kotlin `DeviceHealthBridge.status`**

- `accessibilityEnabled`：`Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES` 包含 `ComponentName(context, PaymentPageCaptureService::class.java)` 的 `flattenToString()` 或 `flattenToShortString()`。
- `batteryOptimizationIgnored`：`PowerManager.isIgnoringBatteryOptimizations(context.packageName)`。
- `autoStartConfirmedAt` / `recentTaskLockedConfirmedAt`：读 `SharedPreferences("keepalive")` 的毫秒时间戳，返回 `null` 或 ISO 字符串。

- [ ] **Step 2: 实现设置跳转**

- 无障碍：`Settings.ACTION_ACCESSIBILITY_SETTINGS`。
- 电池优化：`Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS`；打不开时回退 `Settings.ACTION_SETTINGS`。不申请 `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`。
- 自启动：按厂商依次尝试，`resolveActivity` 成功后 `startActivity`；全部失败回退 `ACTION_APPLICATION_DETAILS_SETTINGS` + `package:` URI。
  - 小米：`com.miui.securitycenter/com.miui.permcenter.autostart.AutoStartManagementActivity`
  - 华为/荣耀：`com.huawei.systemmanager/.startupmgr.ui.StartupNormalAppListActivity`
  - OPPO/一加/realme：`com.coloros.safecenter/.permission.startup.StartupAppListActivity`
  - vivo/iQOO：`com.vivo.permissionmanager/.activity.BgStartUpManagerActivity`
  - 三星：`com.samsung.android.lool/com.samsung.android.sm.ui.battery.BatteryActivity`
  - 魅族：`com.meizu.safe/.permission.SmartBGActivity`
- 自启动与最近任务锁定无法查询：`confirmAutoStart` / `confirmRecentTaskLocked` 写当前时间戳，UI 显示“上次确认”。

- [ ] **Step 3: `MainActivity` 注册 `flowledger/device`**

每个方法都捕获 `ActivityNotFoundException` / `SecurityException`，失败写 `CaptureLog.log(..., "keepalive.open_failed", ...)` 并返回 `false`，不崩。

- [ ] **Step 4: Dart 适配器与 bootstrap**

`AndroidDeviceBridge` 持有 `MethodChannel('flowledger/device')` 与 `MethodChannel('flowledger/capture')`；`saveFile` 走后者，其余走前者。`health()` 把 ISO 字符串解析成 `DateTime?`；解析失败当 `null`，不抛异常。`UnsupportedDeviceBridge` 全部返回默认值。

- [ ] **Step 5: 编译与提交**

Run: `cd android && ./gradlew :app:compileDebugKotlin`
Expected: BUILD SUCCESSFUL。

Run: `flutter analyze`
Expected: `No issues found!`。

```bash
git add lib/ports/device_bridge.dart lib/infra/device lib/app/bootstrap.dart android/app/src/main/kotlin/com/tuxjie/flowledger
git commit -m "feat: expose device keepalive status and settings intents"
```

---

## Task 7: 设置页来源列表与保活提示

**Files:**
- Modify: `lib/ui/widgets/capture_status_card.dart`
- Create: `lib/ui/widgets/background_keep_alive_card.dart`
- Modify: `lib/ui/pages/settings_page.dart`
- Modify: `lib/ui/pages/home_page.dart`
- Modify: `lib/app/app.dart`
- Modify: `lib/app/bootstrap.dart`
- Test: `test/ui/capture_status_card_test.dart`
- Test: `test/ui/background_keep_alive_card_test.dart`
- Test: `test/ui/home_page_test.dart`
- Test: `test/app/app_navigation_test.dart`

**Interfaces:**
- `CaptureStatusCard` 继续接收 `CaptureRunner`，但内部渲染 `CaptureOverview.watchers` 的每一行：
  - 通知自动记账（`TxnSource.notify`）
  - 短信自动记账（`TxnSource.sms`）
  - 支付页面记账（`TxnSource.page`）
- `BackgroundKeepAliveCard` 接收 `DeviceBridge`，四行：
  1. 无障碍服务：已开启 / 未开启 → `openAccessibilitySettings`
  2. 电池优化：已加入白名单 / 未加入 → `openBatteryOptimizationSettings`
  3. 自启动 / 后台管理：上次确认时间 / 未确认 → `openAutoStartSettings`，另有「我已设置」→ `confirmAutoStart`
  4. 最近任务锁定：上次确认时间 / 未确认 →「我已锁定」→ `confirmRecentTaskLocked`

- [ ] **Step 1: 写失败测试 `W-10 采集卡按来源列出权限与待处理数`**

```dart
testWidgets('W-10 采集卡按来源列出权限与待处理数', (tester) async {
  final registry = WatcherRegistry([
    FakeWatcher(
      source: TxnSource.notify,
      status: const WatcherStatus(
        source: TxnSource.notify,
        running: true,
        permissionGranted: true,
        pending: 1,
      ),
    ),
    FakeWatcher(
      source: TxnSource.sms,
      status: const WatcherStatus(
        source: TxnSource.sms,
        running: false,
        permissionGranted: false,
      ),
    ),
    FakeWatcher(
      source: TxnSource.page,
      status: const WatcherStatus(
        source: TxnSource.page,
        running: false,
        permissionGranted: false,
      ),
    ),
  ]);
  await tester.pumpWidget(card(runnerWith(registry)));
  await tester.pumpAndSettle();

  expect(find.text('通知自动记账'), findsOneWidget);
  expect(find.text('短信自动记账'), findsOneWidget);
  expect(find.text('支付页面记账'), findsOneWidget);
  expect(find.textContaining('1 条待写入'), findsOneWidget);
});
```

- [ ] **Step 2: 写失败测试 `W-11 保活卡显示无障碍与电池优化状态`**

```dart
testWidgets('W-11 保活卡显示无障碍与电池优化状态', (tester) async {
  final bridge = FakeDeviceBridge(
    health: const DeviceHealthStatus(
      accessibilityEnabled: true,
      batteryOptimizationIgnored: false,
    ),
  );
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(body: BackgroundKeepAliveCard(bridge: bridge)),
  ));
  await tester.pumpAndSettle();

  expect(find.text('无障碍服务'), findsOneWidget);
  expect(find.text('已开启'), findsOneWidget);
  expect(find.text('电池优化'), findsOneWidget);
  expect(find.text('未加入白名单'), findsOneWidget);

  await tester.tap(find.text('去设置'));
  await tester.pumpAndSettle();
  expect(bridge.openBatteryCount, 1);
});
```

再写 `W-12 自启动与最近任务显示上次确认`：bridge 返回两个时间戳，断言出现“上次确认”文案；点「我已设置」调用 `confirmAutoStart`。

- [ ] **Step 3: 跑测试确认失败**

Run: `flutter test test/ui/capture_status_card_test.dart test/ui/background_keep_alive_card_test.dart`
Expected: FAIL，文案与构造参数不存在。

- [ ] **Step 4: 实现采集卡来源列表**

`_refresh` 取 `CaptureOverview`；摘要为 `${runningCount}/${watchers.length} 个来源已开启 · ${pending} 条待写入`。每行图标：权限开启 `check_circle_outline`，未开启 `error_outline`；按钮调用对应 `watcher.requestPermission()`。权限齐全后自动收起，行为与现在一致。

诊断导出继续走 `widget.runner.saveFile(ref.path)`；`CaptureStatusCard` 不需要新增 `DeviceBridge`，保活卡单独接收 `DeviceBridge`。

- [ ] **Step 5: 实现保活卡**

标题「保持自动记账运行」，说明：

> 微信 / 支付宝的支付页面只在你停留的几秒内可读。系统或厂商清理后台后，页面识别会停止。请把本应用加入无障碍、电池优化与自启动白名单；最近任务锁定无法自动检测，需要你手动确认。

四行状态与按钮如上。`accessibilityEnabled == false` 或 `batteryOptimizationIgnored == false` 时默认展开；`AppLifecycleState.resumed` 时重新 `health()`，因为用户刚从系统设置返回。

- [ ] **Step 6: 接线设置页与首页**

`SettingsPage` 增加 `DeviceBridge device`，在采集卡下方插入 `BackgroundKeepAliveCard`。`HomePage` 增加 `DeviceBridge device` 并传给 `SettingsPage`。`BootData` 增加 `DeviceBridge deviceBridge`；`app.dart` 传入。`test/app/app_navigation_test.dart` 与 `test/ui/home_page_test.dart` 同步构造参数。

- [ ] **Step 7: 跑测试并提交**

Run: `flutter test test/ui/capture_status_card_test.dart test/ui/background_keep_alive_card_test.dart test/app/app_navigation_test.dart`
Expected: PASS。

Run: `flutter analyze`
Expected: `No issues found!`。

```bash
git add lib/ui lib/app test/ui test/app
git commit -m "feat: show per-source capture status and keepalive guidance"
```

---

## Task 8: 流水来源标签（支付页面记账 / 通知自动记账 / 短信自动记账）

**Files:**
- Create: `lib/ui/widgets/source_badge.dart`
- Modify: `lib/ui/widgets/txn_day_section.dart`
- Test: `test/ui/txns_view_test.dart`

**Interfaces:**
- Produces:
```dart
String sourceLabel(TxnSource source);
int sourceDisplayRank(TxnSource source);
String sourcesLabel(Set<TxnSource> sources);
```
- `TxnSource.page` → `支付页面记账`
- `TxnSource.notify` → `通知自动记账`
- `TxnSource.sms` → `短信自动记账`
- `TxnSource.csv` → `账单导入`
- `TxnSource.pouch` → `小荷包导入`
- `TxnSource.marketplace` → `平台订单`
- `TxnSource.manual` → `手动记账`

- [ ] **Step 1: 写失败测试 `V-10 多来源流水显示支付页面记账`**

```dart
testWidgets('V-10 多来源流水显示支付页面记账', (tester) async {
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: TxnDaySection(
        day: DateTime(2026, 11, 9),
        txns: [
          txnWithSources(
            id: 't1',
            sources: {TxnSource.notify, TxnSource.page},
          ),
        ],
        accountNames: const {'acct:零钱': '零钱'},
      ),
    ),
  ));

  expect(find.textContaining('支付页面记账'), findsWidgets);
  expect(find.textContaining('通知自动记账'), findsOneWidget);
});
```

再写 `V-11 只有通知时显示通知自动记账`，断言不出现“支付页面记账”。

- [ ] **Step 2: 跑测试确认失败**

Run: `flutter test test/ui/txns_view_test.dart --plain-name 'V-10'`
Expected: FAIL，当前 `_sourcesLabel` 只显示“通知/账单”。

- [ ] **Step 3: 实现 `source_badge.dart` 并替换 `_sourcesLabel`**

`sourceDisplayRank` 只用于 UI：`page` 40、`notify` 30、`sms` 20、`csv` 50、`manual` 60，其余 10。`sourcesLabel` 按 rank 降序，主标签显示 rank 最高的一条；其余用 `+N` 折叠。完整来源列表放在 subtitle 的第二行或 tooltip。

不要把这个 rank 带回 Domain 或 `mergeTxns`。

- [ ] **Step 4: 跑测试并提交**

Run: `flutter test test/ui/txns_view_test.dart`
Expected: PASS。

```bash
git add lib/ui/widgets/source_badge.dart lib/ui/widgets/txn_day_section.dart test/ui/txns_view_test.dart
git commit -m "feat: label transaction sources in the ledger list"
```

---

## Task 9: 诊断、文档与整机验收

**Files:**
- Modify: `lib/application/usecases/capture_events.dart`
- Modify: `docs/architecture.md`
- Modify: `README.md`
- Modify: `TODO.md`
- Test: `test/application/capture_events_test.dart`

**Interfaces:**
- `CaptureReport` 保持现有字段，新增 `Map<TxnSource, int> perSource`（默认空）。
- 诊断事件：`capture.watcher_drained`、`capture.watcher_failed`、`capture.page_rejected`、`keepalive.open_failed`。

- [ ] **Step 1: 补诊断测试 `C-10 每个来源单独记录 drain 结果`**

构造两个 watcher，一个返回事件、一个抛错；断言 `CaptureReport.perSource[TxnSource.notify] == 1`、`perSource[TxnSource.sms] == 0`，诊断日志里有 `capture.watcher_failed`，且成功来源仍被 ack。

- [ ] **Step 2: 跑测试确认失败并实现**

Run: `flutter test test/application/capture_events_test.dart --plain-name 'C-10'`
Expected: FAIL。

实现 `perSource` 与两条日志；失败 watcher 不 ack，下次 drain 还能拿到同一批事件。

- [ ] **Step 3: 更新文档**

- `docs/architecture.md`：
  - §2.2 增加 `BillingWatcher`、`WatcherStatus`、`DeviceBridge`。
  - §2.6 增加“页面采集的传输层过滤”说明：Kotlin 只做包名、成功词、金额符号、密码控件过滤，不判断收支。
  - §9 增加“每个来源独立队列、独立 ack、独立状态”；页面采集只读节点文本，不截图。
  - §10 增加页面原文按 30 天保留，诊断不保存密码页正文。
  - §17 启动顺序增加 watcher 注册与页面权限检查。
- `README.md`：M3 状态改为“通知 + 短信 + 支付页面文本采集”；「自动记账采集怎么用」增加无障碍、电池优化、自启动、最近任务锁定四步。
- `TODO.md`：P1 标记为进行中，注明“文本路径已完成；截图 + OCR 未做”。

- [ ] **Step 4: 全量验证**

Run: `flutter test`
Expected: 全部 PASS。

Run: `flutter analyze`
Expected: `No issues found!`。

Run: `cd android && ./gradlew :app:compileDebugKotlin`
Expected: BUILD SUCCESSFUL。

Run: `flutter build apk --debug`
Expected: `build/app/outputs/flutter-apk/app-debug.apk` 生成。

- [ ] **Step 5: 实机验收清单（iQOO / Android 16 优先）**

1. 开启无障碍服务，返回 App，设置页显示「支付页面记账 已开启」。
2. 电池优化未加入时，保活卡显示「未加入白名单」；点「去设置」能打开系统页面。
3. 自启动与最近任务锁定点「我已设置 / 我已锁定」后，显示上次确认时间；重新进入 App 仍保留。
4. 微信扫码支付 0.01 元，停留在成功页；「立即采集」后流水出现，来源显示「支付页面记账」。
5. 支付宝付款同样验证一次。
6. 同一笔支付同时产生通知与页面事件：流水只有 1 条，来源显示「支付页面记账 + 通知自动记账」。
7. 连续两笔同金额支付：不自动合并，出现「疑似同一笔」待确认。
8. 强制停止 App 后重新支付：队列事件不丢，页面服务重绑后仍能采集。
9. 在设置里关闭无障碍：采集卡变为「支付页面记账 未开启」，通知/短信不受影响。

- [ ] **Step 6: 提交**

```bash
git add lib/application/usecases/capture_events.dart docs README.md TODO.md test/application/capture_events_test.dart
git commit -m "docs: document watcher sources, page capture and keepalive guidance"
```

---

## 后续（不在本计划内）

- **截图 + OCR**：只在节点文本缺少商户/时间/订单号时补字段；截图前必须已通过成功状态检查。需要新增 `OcrEngine` 端口、`PageShot` 与图片落盘，并单独评审隐私与包体。
- **微信成功页空树兼容入口**：先在本机做 A/B 验证；不要直接把 `SelectToSpeakService` 类名技巧带进正式包。
- **页面路径模型**：把页面事件标成 `PaymentLayer.payment`，接入 11-08 计划的 `PaymentPath` 与 `pathCandidate`。
- **更多来源**：云闪付、券商对账单、抖音账单；每个来源新增一个 watcher + parser，不改 `CaptureEventsUseCase`。

## Self-Review

- Spec coverage: 来源并列（Task 1/2）、页面文本采集（Task 3/4）、无来源优先级合并（Task 5）、保活引导（Task 6/7）、来源显示（Task 8）、诊断与文档（Task 9）。
- Step scan: 每个任务都有失败测试、实现、通过测试、提交；Kotlin-only 任务用编译 + 手工验收，不新增 Android 测试框架。
- Type consistency: `BillingWatcher`、`WatcherStatus`、`WatchBatch`、`CaptureOverview` 在 Task 1 定义，Task 7 使用；`parsePaymentPage` 在 Task 3 定义，Task 4 注册；`TxnGroup`/`MergeOutcome` 在 Task 5 定义并使用；`DeviceBridge` 在 Task 1 定义 `saveFile`、Task 6 扩展健康方法，`DeviceHealthStatus` 在 Task 6 定义，Task 7 使用。
- Review Focus: 每条风险都有对应测试（U-20、U-22、P-02、W-11、Task 4 手工第 8 项）。
- Proportion: 计划以接口、测试断言和文件清单为主，没有替实现者写完整函数体。
