# 实时采集与识别边界重构 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 把实时采集改成“可信触发入口 → 技术性入口守卫 → 多种识别器 → 唯一业务提交入口”，取消原生层用 OCR 关键词代替图片过滤的语义粗筛。

**Architecture:** 触发适配器只提交现有 `CapturedEvent`，由它充当本阶段的统一 capture envelope；`RecognitionRegistry` 按输入类型和来源选择识别器并返回统一 `RecognitionResult`；`CaptureCommitGateway.submit()` 是唯一采集业务入口，负责证据落库、去重、补全和最终结果。原生层只保留同意、隐私、大小、解码、频率和短窗口重复图片等技术守卫，不再判断“是否像支付页”。

**Tech Stack:** Flutter / Dart、Swift / Vision、Kotlin / Accessibility、Flutter test、RunnerTests、Gradle Kotlin unit tests。

**Spec:** `docs/superpowers/plans/2026-12-14-live-capture-recognition-boundary.md#设计决策`

## 当前架构评估

`master` 已有较强的证据层和派生层：

- `RawCaptured`、`Parsed`、用户决策 op 相互分离，支持重放和审计。
- `LedgerSession` 是唯一持久化写者，事务串行并有版本冲突处理。
- 去重、合并、待确认、删除恢复集中在 derive，不依赖具体入口。
- Watcher 队列有 drain/ack、坏事件隔离和单来源失败隔离。

实时采集边界仍存在以下问题：

1. `BillingWatcher` 同时负责队列和 parser，来源与识别方式被硬绑定。
2. iOS `PageCaptureLogic` 和 Android `PageGate` 在 OCR 后使用成功词、数字、详情字段等语义规则决定是否入队。
3. 原生层和 Dart 层同时判断成功词、页面类型和“是否值得识别”，规则漂移会直接造成漏采。
4. 分享扩展和快捷指令在业务提交前提示“已放入待入账”或“流水已记录”，入口反馈可能早于真实业务结果。
5. 当前 `CsvParseResult` 被所有识别方式共用，但命名和接口仍以 CSV 为中心，不是通用识别契约。
6. `CaptureEventsUseCase` 同时承担 drain 协调、识别后处理、删除恢复、密码本副作用和账本提交，职责过多。

## 设计决策

### 触发层

- 分享、快捷指令、相册、Android 页面监听、通知、短信和文件入口都属于触发适配器。
- 触发层可以声明来源和置信度，但不能决定识别结果的最终业务状态。
- Android 配置的包名、Activity 和用户开关属于触发范围判断，不是支付语义过滤。

### 入口守卫

只允许以下条件阻止输入进入识别：

- 用户未同意隐私政策；
- 输入类型不支持或无法解码；
- 文件或文本超过硬限制；
- 页面是可编辑输入框；
- 内容命中密码、验证码等必须立即丢弃的隐私词；
- 同一输入在极短时间内的技术性重复；
- 用户关闭了对应触发通道。

“支付成功”“账单详情”“金额数字”“详情页必须跟随结果页”等条件不得作为入口拒绝理由。

### 识别层

- 每个识别器实现同一个 `CaptureRecognizer` 接口。
- 页面 OCR、通知、短信、微信转账状态和手工文本可以有不同实现。
- 识别器只返回草稿、观察、问题和版本，不写账本、不决定是否新建或合并、不发送最终业务通知。
- `pageKind` 是识别提示或结果，不是入口闸门。

### 业务层

- 所有实时识别结果通过 `CaptureCommitGateway.submit()` 进入业务层。
- 去重、新建、补全、待确认、通知和 UI 刷新只消费 `CaptureCommit`。
- `LedgerSession` 继续作为唯一持久化写者；业务入口负责决定何时调用它。

## 目标数据流

```text
Share / Shortcut / Picker / Accessibility / Notification / SMS
                              │
                              ▼
              CapturedEvent (capture envelope)
          id + kind + payload + source + time + meta
                              │
                              ▼
                     CaptureIngressGuard
        consent / decode / size / privacy / rate / hash dedupe
                              │
                              ▼
                    RecognitionRegistry
          page / notify / sms / transfer / manual text
                              │
                              ▼
                      RecognitionResult
          drafts / observations / issues / version
                              │
                              ▼
             CaptureCommitGateway.submit(batch)
                              │
                              ▼
                    RawCaptured + Parsed
                              │
                              ▼
                  derive / dedupe / review / notify
```

## 文件结构

**新增：**

- `lib/domain/recognition/recognition_result.dart`
  - 与输入格式无关的识别结果契约。
- `lib/application/recognition/capture_recognizer.dart`
  - 识别器接口与 `RecognizedCapture`。
- `lib/application/recognition/recognition_registry.dart`
  - 按事件类型选择识别器。
- `lib/application/capture/capture_commit_gateway.dart`
  - 唯一业务提交接口及提交结果。
- `lib/application/capture/capture_commit_service.dart`
  - 从现有 `CaptureEventsUseCase` 抽出的业务提交实现。
- `test/application/recognition_result_test.dart`
- `test/application/recognition_registry_test.dart`
- `test/application/capture_commit_service_test.dart`
- `android/app/src/test/kotlin/online/jjji/flowledger/capture/PageIngressGateTest.kt`
- `ios/RunnerTests/PageIngressGuardTests.swift`

**修改：**

- `lib/domain/parser/csv_result.dart`
- `lib/ports/billing_watcher.dart`
- `lib/application/capture/watcher_parsers.dart`
- `lib/application/capture/watcher_registry.dart`
- `lib/application/capture/capture_runner.dart`
- `lib/application/usecases/capture_events.dart`
- `lib/app/bootstrap.dart`
- `lib/infra/capture/android_billing_watcher.dart`
- `lib/infra/capture/ios_file_billing_watcher.dart`
- `lib/infra/capture/unsupported_billing_watcher.dart`
- `ios/Runner/PageCaptureLogic.swift`
- `ios/Shared/SharedPreparedCapture.swift`
- `ios/Runner/ScreenshotCaptureService.swift`
- `ios/ScreenshotShare/ShareViewController.swift`
- `android/app/src/main/kotlin/online/jjji/flowledger/capture/PageWatcher.kt`
- `android/app/src/main/kotlin/online/jjji/flowledger/capture/PageGate.kt`
- `android/app/src/main/kotlin/online/jjji/flowledger/capture/PageGateWords.kt`
- `docs/ios-adaptation-plan.md`
- `docs/architecture.md`

## Global Constraints

- 语义入队过滤不能继续存在于 Swift、Kotlin 或 JSON 规则中。
- 触发层只提交输入，不返回“已入账”“待入账”等业务结论。
- `CaptureRecognizer` 不直接调用 `LedgerSession.run()`。
- `CaptureCommitGateway.submit()` 是实时采集唯一业务入口。
- `RawCaptured` 仍保留原文，解析失败和未识别结果都不能丢失诊断信息。
- 现有密码、验证码内容不得落盘。
- 同一图片短窗口去重可以保留，但不得使用 OCR 成功词做图片过滤。
- `pageKind` 只能作为识别提示或结果，不能作为入口拒绝条件。
- 业务通知只能在 `CaptureCommit` 完成后发送。
- 每个任务结束运行 `flutter test`。
- Swift 改动运行：

```bash
xcodebuild test \
  -workspace ios/Runner.xcworkspace \
  -scheme Runner \
  -destination 'platform=iOS Simulator,id=A758E4CD-47BD-4D64-A3AA-2D8DACBD854E' \
  CODE_SIGNING_ALLOWED=NO
```

- Kotlin 改动运行：

```bash
cd android && ./gradlew :app:testDebugUnitTest :app:compileDebugKotlin
```

- 完整回归额外运行：

```bash
flutter test
flutter analyze
```

---

### Task 1: 建立通用识别结果契约

**Files:**
- Create: `lib/domain/recognition/recognition_result.dart`
- Modify: `lib/domain/parser/csv_result.dart`
- Test: `test/application/recognition_result_test.dart`

**Interfaces:**
- Produces: `RecognitionResult`
- `RecognitionResult` 暴露 `drafts`、`issues`、`balanceCents`、`wechatTransfer`、`paymentMethod`、`paymentOutcome`
- `CsvParseResult implements RecognitionResult`

- [ ] **Step 1: 写失败测试**

创建 `test/application/recognition_result_test.dart`：

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/parser/csv_result.dart';
import 'package:flowledger/domain/recognition/recognition_result.dart';

void main() {
  test('CsvParseResult 通过通用识别结果契约暴露草稿和问题', () {
    final at = DateTime(2026, 12, 14, 10);
    final draft = TxnDraft(
      accountHint: '零钱',
      occurredAt: at,
      amountCents: 1200,
      direction: Direction.outflow,
      counterparty: '便利店',
      description: '微信支付页面',
      externalId: null,
      status: TxnStatus.ok,
      flowHint: FlowHint.none,
      rowIndex: 0,
    );
    final RecognitionResult result = CsvParseResult(drafts: [draft]);

    expect(result.drafts.single.amountCents, 1200);
    expect(result.issues, isEmpty);
  });
}
```

- [ ] **Step 2: 运行测试并确认失败**

Run:

```bash
flutter test test/application/recognition_result_test.dart
```

Expected: 编译失败，提示找不到 `RecognitionResult`。

- [ ] **Step 3: 添加最小接口并实现**

创建 `lib/domain/recognition/recognition_result.dart`：

```dart
import '../model/draft.dart';
import '../model/payment_method.dart';
import '../parser/wechat_transfer.dart';

abstract interface class RecognitionResult {
  List<TxnDraft> get drafts;
  List<ParseIssue> get issues;
  int? get balanceCents;
  WechatTransferObservation? get wechatTransfer;
  PaymentMethodObservation? get paymentMethod;
  PaymentOutcomeObservation? get paymentOutcome;
}
```

修改 `CsvParseResult`：

```dart
import '../recognition/recognition_result.dart';

final class CsvParseResult implements RecognitionResult {
  // 保留现有构造函数和字段，为六个 getter 加 @override。
}
```

- [ ] **Step 4: 验证测试通过**

Run:

```bash
flutter test test/application/recognition_result_test.dart
```

Expected: PASS。

- [ ] **Step 5: 提交**

```bash
git add lib/domain/recognition/recognition_result.dart \
  lib/domain/parser/csv_result.dart \
  test/application/recognition_result_test.dart
git commit -m "refactor: introduce generic recognition result"
```

---

### Task 2: 建立识别器接口与注册表

**Files:**
- Create: `lib/application/recognition/capture_recognizer.dart`
- Create: `lib/application/recognition/recognition_registry.dart`
- Modify: `lib/application/capture/watcher_parsers.dart`
- Test: `test/application/recognition_registry_test.dart`

**Interfaces:**
- Produces:

```dart
final class RecognitionRequest {
  const RecognitionRequest({
    required this.event,
  });

  final CapturedEvent event;
}

abstract interface class CaptureRecognizer {
  String get id;
  int get version;
  bool supports(CapturedEvent event);
  Future<RecognitionResult> recognize(RecognitionRequest request);
}

final class RecognizedEvent {
  const RecognizedEvent({
    required this.recognizerId,
    required this.parserVersion,
    required this.result,
  });

  final String recognizerId;
  final int parserVersion;
  final RecognitionResult result;
}
```

- Produces:

```dart
final class RecognitionRegistry {
  RecognitionRegistry(List<CaptureRecognizer> recognizers);

  Future<RecognizedEvent> recognize(RecognitionRequest request);
}
```

- `parseNotifyEvent`、`parseSmsEvent`、`parsePaymentPageEvent`、`parsePaymentMethodEvent` 继续作为识别器内部的纯函数。

- [ ] **Step 1: 写注册表失败测试**

创建 `test/application/recognition_registry_test.dart`：

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/capture/watcher_parsers.dart';
import 'package:flowledger/application/recognition/capture_recognizer.dart';
import 'package:flowledger/application/recognition/recognition_registry.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/parser/sms.dart';
import 'package:flowledger/domain/recognition/recognition_result.dart';
import 'package:flowledger/ports/billing_watcher.dart';

final class _SmsRecognizer implements CaptureRecognizer {
  @override
  String get id => 'sms';

  @override
  int get version => smsParserVersion;

  @override
  bool supports(CapturedEvent event) => event.kind == CaptureKind.bankSms;

  @override
  Future<RecognitionResult> recognize(RecognitionRequest request) async =>
      parseSmsEvent(request.event);
}

void main() {
  test('注册表按事件类型选择短信识别器', () async {
    final registry = RecognitionRegistry([_SmsRecognizer()]);
    final event = CapturedEvent(
      id: 'sms-1',
      kind: CaptureKind.bankSms,
      payload: '【招商银行】您账户尾号1234于11月09日10:30支出12.00元，余额1000.00元',
      occurredAt: DateTime(2026, 11, 9, 10, 30),
      meta: const {'sender': '95555'},
    );

    final recognized = await registry.recognize(
      RecognitionRequest(event: event),
    );

    expect(recognized.recognizerId, 'sms');
    expect(recognized.result.drafts.single.amountCents, 1200);
    expect(recognized.result.drafts.single.direction, Direction.outflow);
  });

  test('没有识别器时返回可诊断问题而不是抛异常', () async {
    final registry = RecognitionRegistry(const []);
    final event = CapturedEvent(
      id: 'page-1',
      kind: CaptureKind.page,
      payload: '任意页面',
      occurredAt: DateTime(2026, 12, 14),
    );

    final recognized = await registry.recognize(
      RecognitionRequest(event: event),
    );

    expect(recognized.result.drafts, isEmpty);
    expect(recognized.result.issues.single.message, contains('没有可用的识别器'));
  });
}
```

- [ ] **Step 2: 运行测试并确认失败**

Run:

```bash
flutter test test/application/recognition_registry_test.dart
```

Expected: 编译失败，提示缺少 `CaptureRecognizer` 和 `RecognitionRegistry`。

- [ ] **Step 3: 实现接口和注册表**

创建 `lib/application/recognition/capture_recognizer.dart`：

```dart
import '../../domain/recognition/recognition_result.dart';
import '../../ports/billing_watcher.dart';

final class RecognitionRequest {
  const RecognitionRequest({
    required this.event,
  });

  final CapturedEvent event;
}

abstract interface class CaptureRecognizer {
  String get id;
  int get version;
  bool supports(CapturedEvent event);
  Future<RecognitionResult> recognize(RecognitionRequest request);
}

final class RecognizedEvent {
  const RecognizedEvent({
    required this.recognizerId,
    required this.parserVersion,
    required this.result,
  });

  final String recognizerId;
  final int parserVersion;
  final RecognitionResult result;
}
```

创建 `lib/application/recognition/recognition_registry.dart`，单次遍历注册器，首个 `supports == true` 的实现负责该事件：

```dart
final class RecognitionRegistry {
  RecognitionRegistry(List<CaptureRecognizer> recognizers)
    : _recognizers = List.unmodifiable(recognizers);

  final List<CaptureRecognizer> _recognizers;

  Future<RecognizedEvent> recognize(RecognitionRequest request) async {
    for (final recognizer in _recognizers) {
      if (!recognizer.supports(request.event)) continue;
      return RecognizedEvent(
        recognizerId: recognizer.id,
        parserVersion: recognizer.version,
        result: await recognizer.recognize(request),
      );
    }
    return RecognizedEvent(
      recognizerId: 'unavailable',
      parserVersion: 0,
      result: CsvParseResult(
        issues: [
          ParseIssue(
            rowIndex: 0,
            field: '识别',
            message: '没有可用的识别器：${request.event.kind.name}',
          ),
        ],
      ),
    );
  }
}
```

- [ ] **Step 4: 让现有解析函数实现适配器**

在 `lib/application/capture/watcher_parsers.dart` 增加可复用的具体识别器，不在 `CaptureEventsUseCase` 中按 kind 分支：

```dart
final class LegacyCaptureRecognizer implements CaptureRecognizer {
  LegacyCaptureRecognizer({
    required this.id,
    required int Function() version,
    required this.kinds,
    required this.parse,
  }) : _version = version;

  @override
  final String id;
  final int Function() _version;
  @override
  int get version => _version();
  final Set<CaptureKind> kinds;
  final CsvParseResult Function(CapturedEvent event) parse;

  @override
  bool supports(CapturedEvent event) => kinds.contains(event.kind);

  @override
  Future<RecognitionResult> recognize(RecognitionRequest request) async =>
      parse(request.event);
}
```

- [ ] **Step 5: 运行测试并提交**

Run:

```bash
flutter test test/application/recognition_registry_test.dart
```

Expected: PASS。

```bash
git add lib/application/recognition \
  lib/application/capture/watcher_parsers.dart \
  test/application/recognition_registry_test.dart
git commit -m "refactor: add capture recognizer registry"
```

---

### Task 3: 建立唯一采集业务提交入口

**Files:**
- Create: `lib/application/capture/capture_commit_gateway.dart`
- Create: `lib/application/capture/capture_commit_service.dart`
- Modify: `lib/application/usecases/capture_events.dart`
- Modify: `lib/application/capture/capture_runner.dart`
- Modify: `lib/app/bootstrap.dart`
- Test: `test/application/capture_commit_service_test.dart`
- Modify: `test/application/capture_events_test.dart`

**Interfaces:**
- Produces:

```dart
final class RecognizedCapture {
  const RecognizedCapture({
    required this.event,
    required this.source,
    required this.recognizerId,
    required this.parserVersion,
    required this.result,
  });

  final CapturedEvent event;
  final TxnSource source;
  final String recognizerId;
  final int parserVersion;
  final RecognitionResult result;
}

final class CaptureSubmission {
  const CaptureSubmission(this.captures);
  final List<RecognizedCapture> captures;
}

final class CaptureCommit {
  const CaptureCommit({
    required this.stored,
    required this.drafts,
    required this.issues,
    required this.newTxnIds,
  });

  final int stored;
  final int drafts;
  final int issues;
  final List<String> newTxnIds;
}

abstract interface class CaptureCommitGateway {
  Future<CaptureCommit> submit(CaptureSubmission submission);
}
```

- Produces: `CaptureCommitService implements CaptureCommitGateway`
- `CaptureEventsUseCase` 保留队列 drain 协调职责，并把识别结果交给 `CaptureCommitGateway`
- `CaptureRunner` 依赖 `CaptureEventsUseCase` 协调器；协调器内部只能通过 `CaptureCommitGateway` 提交业务

- [ ] **Step 1: 写失败测试**

创建 `test/application/capture_commit_service_test.dart`，用真实 `LedgerSession` 和 `MemoryStore`：

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/capture/capture_commit_gateway.dart';
import 'package:flowledger/application/capture/capture_commit_service.dart';
import 'package:flowledger/application/capture/watcher_parsers.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/parser/sms.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/ports/billing_watcher.dart';
import 'package:flowledger/ports/diagnostics.dart';

final _at = DateTime(2026, 11, 9, 10, 30);

final class _FixedClock implements Clock {
  @override
  DateTime now() => _at;
}

final class _SeqIdGen implements IdGen {
  int _next = 0;

  @override
  String newId() => 'id-${_next++}';
}

final class _SilentDiagnostics implements Diagnostics {
  @override
  void log(LogLevel level, String event, [Map<String, Object?>? fields]) {}

  @override
  Future<FileRef> exportBundle({Map<String, Object?>? payload}) async =>
      const FileRef('/tmp/diagnostics.json');
}

test('业务提交入口只写一次 raw 和 parsed 并返回新增流水', () async {
  final session = LedgerSession(
    store: MemoryStore(),
    clock: _FixedClock(),
    idGen: _SeqIdGen(),
    deviceId: 'dev',
  );
  await session.load();
  final service = CaptureCommitService(
    session: session,
    diagnostics: _SilentDiagnostics(),
  );
  final event = CapturedEvent(
    id: 'sms-1',
    kind: CaptureKind.bankSms,
    payload: '【招商银行】您账户尾号1234于11月09日10:30支出12.00元，余额1000.00元',
    occurredAt: _at,
  );
  final result = parseSmsEvent(event);

  final commit = await service.submit(
    CaptureSubmission([
      RecognizedCapture(
        event: event,
        source: TxnSource.sms,
        recognizerId: 'sms',
        parserVersion: smsParserVersion,
        result: result,
      ),
    ]),
  );

  expect(commit.stored, 1);
  expect(commit.drafts, 1);
  expect(commit.newTxnIds, hasLength(1));
  expect(session.evidence.raws, hasLength(1));
  expect(session.evidence.parsedByRaw, hasLength(1));
});
```

- [ ] **Step 2: 运行测试并确认失败**

Run:

```bash
flutter test test/application/capture_commit_service_test.dart
```

Expected: 编译失败，提示缺少 `CaptureCommitService`。

- [ ] **Step 3: 抽取现有业务提交代码**

把 `CaptureEventsUseCase.call()` 中以下职责移动到 `CaptureCommitService.submit()`：

- 删除恢复判断；
- 密码页跳过和密码本更新；
- 新解压码回调；
- 付款方式上下文重放；
- `RecognitionPostProcessor` 执行；
- `RawCaptured`、`Parsed`、`WechatTransferEvent` 写入；
- 新增流水 id 计算；
- 业务诊断记录。

`CaptureEventsUseCase` 只负责 drain 队列、调用识别器并组装 `CaptureSubmission`：

```dart
final batches = await registry.drainAll();
final captures = <RecognizedCapture>[];
for (final batch in batches) {
  for (final event in batch.events) {
    final recognized = await recognizers.recognize(
      RecognitionRequest(event: event),
    );
    captures.add(
      RecognizedCapture(
        event: event,
        source: batch.watcher.source,
        recognizerId: recognized.recognizerId,
        parserVersion: recognized.parserVersion,
        result: recognized.result,
      ),
    );
  }
}
final commit = await commitGateway.submit(CaptureSubmission(captures));
```

- [ ] **Step 4: 让 Runner 只消费统一提交结果**

保留 `CaptureRunner.capture` 对 `CaptureEventsUseCase` 的依赖，但把其返回值改为协调器汇总后的 `CaptureCommit`。`CaptureEventsUseCase` 只能通过注入的 `CaptureCommitGateway` 写业务，Runner 不直接调用 `LedgerSession`，通知逻辑只使用 `CaptureCommit.newTxnIds`。

Run:

```bash
flutter test test/application/capture_commit_service_test.dart \
  test/application/capture_events_test.dart \
  test/application/capture_notify_test.dart
```

Expected: PASS。

- [ ] **Step 5: 提交**

```bash
git add lib/application/capture/capture_commit_gateway.dart \
  lib/application/capture/capture_commit_service.dart \
  lib/application/usecases/capture_events.dart \
  lib/application/capture/capture_runner.dart \
  lib/app/bootstrap.dart \
  test/application/capture_commit_service_test.dart \
  test/application/capture_events_test.dart
git commit -m "refactor: route live capture through one commit gateway"
```

---

### Task 4: 让 Watcher 只负责队列和传输

**Files:**
- Modify: `lib/ports/billing_watcher.dart`
- Modify: `lib/application/capture/watcher_registry.dart`
- Modify: `lib/infra/capture/android_billing_watcher.dart`
- Modify: `lib/infra/capture/ios_file_billing_watcher.dart`
- Modify: `lib/infra/capture/unsupported_billing_watcher.dart`
- Modify: `lib/app/bootstrap.dart`
- Test: `test/application/capture_events_test.dart`
- Test: `test/application/recognition_registry_test.dart`

**Interfaces:**
- `BillingWatcher` 删除 `parserVersion` 和 `parser`。
- `TxnSource` 到 parser version 的映射只存在于 `RecognitionRegistry` 装配处。
- Watcher 只保留 `source`、`drain()`、`ack()`、状态与启停方法。

- [ ] **Step 1: 写一个编译期行为测试**

在 `test/application/recognition_registry_test.dart` 增加一个只实现队列职责的 Watcher：

```dart
final class _QueueOnlyWatcher implements BillingWatcher {
  @override
  TxnSource get source => TxnSource.page;

  @override
  Future<List<CapturedEvent>> drain() async => const [];

  @override
  Future<void> ack() async {}

  @override
  Future<WatcherStatus> status() async =>
      const WatcherStatus(
        source: TxnSource.page,
        running: true,
        permissionGranted: true,
      );

  @override
  Future<void> start() async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> requestPermission() async {}
}

test('Watcher 不再需要携带 parser', () {
  final watcher = _QueueOnlyWatcher();
  expect(watcher.source, TxnSource.page);
});
```

在 `test/application/recognition_registry_test.dart` 增加测试：同一来源的两个事件可以由不同识别器处理，证明识别不再由 Watcher 绑定。

```dart
test('同一页面队列可按事件类型选择不同识别器', () async {
  final registry = RecognitionRegistry([
    LegacyCaptureRecognizer(
      id: 'payment-method',
      version: () => 1,
      kinds: {CaptureKind.paymentMethod},
      parse: parsePaymentMethodEvent,
    ),
    LegacyCaptureRecognizer(
      id: 'page',
      version: () => 1,
      kinds: {CaptureKind.page},
      parse: parsePaymentPageEvent,
    ),
  ]);
  final methodEvent = CapturedEvent(
    id: 'method',
    kind: CaptureKind.paymentMethod,
    payload: '付款方式 零钱',
    occurredAt: DateTime(2026, 12, 14),
  );

  final recognized = await registry.recognize(
    RecognitionRequest(event: methodEvent),
  );

  expect(recognized.result.drafts, isEmpty);
});
```

- [ ] **Step 2: 运行测试并确认当前行为**

Run:

```bash
flutter test test/application/recognition_registry_test.dart
```

Expected: 编译失败，`_QueueOnlyWatcher` 缺少当前 `BillingWatcher` 的 `parserVersion` 和 `parser` getter。删除这两个 getter 后测试通过。

- [ ] **Step 3: 删除 Watcher 的 parser 字段**

修改 `BillingWatcher`：

```dart
abstract interface class BillingWatcher {
  TxnSource get source;
  Future<WatcherStatus> status();
  Future<List<CapturedEvent>> drain();
  Future<void> ack();
  Future<void> start();
  Future<void> stop();
  Future<void> requestPermission();
}
```

从三个 Dart Watcher 实现和 `bootstrap.dart` 删除 parser 构造参数。

- [ ] **Step 4: 在组合根装配识别器**

`bootstrap.dart` 创建：

```dart
final recognizers = RecognitionRegistry([
  LegacyCaptureRecognizer(
    id: 'notify',
    version: () => notifyParserVersion,
    kinds: {CaptureKind.wechatNotify, CaptureKind.alipayNotify},
    parse: parseNotifyEvent,
  ),
  LegacyCaptureRecognizer(
    id: 'sms',
    version: () => smsParserVersion,
    kinds: {CaptureKind.bankSms},
    parse: parseSmsEvent,
  ),
  LegacyCaptureRecognizer(
    id: 'page',
    version: () => pageExtensions.parserVersion,
    kinds: {CaptureKind.wechatPage, CaptureKind.alipayPage, CaptureKind.page},
    parse: pageExtensions.parser,
  ),
  LegacyCaptureRecognizer(
    id: 'payment-method',
    version: () => 1,
    kinds: {CaptureKind.paymentMethod},
    parse: parsePaymentMethodEvent,
  ),
]);
```

- [ ] **Step 5: 运行测试并提交**

Run:

```bash
flutter test test/application/capture_events_test.dart \
  test/application/recognition_registry_test.dart
```

Expected: PASS。

```bash
git add lib/ports/billing_watcher.dart \
  lib/application/capture/watcher_registry.dart \
  lib/infra/capture \
  lib/app/bootstrap.dart \
  test/application/recognition_registry_test.dart
git commit -m "refactor: decouple capture queues from recognizers"
```

---

### Task 5: 移除 iOS 语义预过滤

**Files:**
- Modify: `ios/Runner/PageCaptureLogic.swift`
- Create: `ios/RunnerTests/PageIngressGuardTests.swift`
- Modify: `ios/Shared/SharedPreparedCapture.swift`
- Modify: `ios/Runner/ScreenshotCaptureService.swift`
- Modify: `ios/ScreenshotShare/ShareViewController.swift`
- Modify: `ios/Runner/FlowLedgerIntents.swift`
- Modify: `ios/Runner.xcodeproj/project.pbxproj`

**Interfaces:**
- `PageIngressGuard.inspect(lines:rules:) -> PageIngressDecision`
- `PageIngressDecision` 只包含 `allowed`、`reason`、`payload`
- 删除 `hasNumber`、成功词、`pageKind` 和“不是支付页”判定
- 分享和快捷指令允许所有通过技术守卫的 OCR 文本进入业务识别

- [ ] **Step 1: 写 iOS 失败测试**

创建 `ios/RunnerTests/PageIngressGuardTests.swift`：

```swift
import Testing
@testable import Runner

struct PageIngressGuardTests {
  private let rules = PageWordRules(
    version: 1,
    successWords: [],
    privacyWords: ["密码", "验证码", "解压密码"],
    channels: [:],
    pageKinds: [:]
  )

  @Test
  func ordinaryTextWithNoPaymentKeywordStillPassesIngress() {
    let decision = PageIngressGuard.inspect(
      lines: ["今天天气 22 度", "最高 25 度"],
      rules: rules
    )

    #expect(decision.allowed)
    #expect(decision.payload.contains("22 度"))
  }

  @Test
  func passwordPageIsRejectedForPrivacy() {
    let decision = PageIngressGuard.inspect(
      lines: ["请输入支付密码", "123456"],
      rules: rules
    )

    #expect(!decision.allowed)
    #expect(decision.reason == .privacy)
  }
}
```

- [ ] **Step 2: 运行测试并确认失败**

Run:

```bash
xcodebuild test \
  -workspace ios/Runner.xcworkspace \
  -scheme Runner \
  -destination 'platform=iOS Simulator,id=A758E4CD-47BD-4D64-A3AA-2D8DACBD854E' \
  CODE_SIGNING_ALLOWED=NO
```

Expected: 编译失败，提示缺少 `PageIngressGuard`。

- [ ] **Step 3: 实现纯技术入口守卫**

把 `PageCaptureLogic` 改为等价于：

```swift
enum PageIngressGuard {
    static func inspect(
        lines rawLines: [String],
        rules: PageWordRules
    ) -> PageIngressDecision {
        let lines = rawLines
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let payload = lines.joined(separator: "\n")
        guard !lines.isEmpty else {
            return .rejected(.empty, payload: payload)
        }
        guard lines.count <= 400, payload.utf8.count <= 8_000 else {
            return .rejected(.tooLarge, payload: payload)
        }
        guard !rules.privacyWords.contains(where: { word in
            lines.contains(where: { $0.contains(word) })
        }) else {
            return .rejected(.privacy, payload: payload)
        }
        return .allowed(payload)
    }
}
```

删除 `CaptureRejectReason.noNumber`。

- [ ] **Step 4: 移除原生页面分类和提前业务提示**

- `SharedPageCaptureProcessor.prepare()` 使用 `PageIngressGuard`。
- `ScreenshotCaptureService.recordScreenshot()` 使用同一守卫。
- App Group JSON 的 `package` 固定写 `ios.manual`，`sourceHint` 和 `hintConfidence` 保留。
- 删除原生写入的 `pageKind`，由 Dart 识别器根据 OCR 文本判断。
- 分享完成文案改为 `已收到截图`。
- 快捷指令成功文案改为 `截图已收到，打开 App 后处理`。
- 删除 `CaptureNotificationService.postCapture(title: "流水已记录")`。

- [ ] **Step 5: 运行 iOS 测试并提交**

Run:

```bash
xcodebuild test \
  -workspace ios/Runner.xcworkspace \
  -scheme Runner \
  -destination 'platform=iOS Simulator,id=A758E4CD-47BD-4D64-A3AA-2D8DACBD854E' \
  CODE_SIGNING_ALLOWED=NO
```

Expected: `PageIngressGuardTests` PASS，现有 RunnerTests PASS。

```bash
git add ios/Runner/PageCaptureLogic.swift \
  ios/RunnerTests/PageIngressGuardTests.swift \
  ios/Shared/SharedPreparedCapture.swift \
  ios/Runner/ScreenshotCaptureService.swift \
  ios/ScreenshotShare/ShareViewController.swift \
  ios/Runner/FlowLedgerIntents.swift \
  ios/Runner.xcodeproj/project.pbxproj
git commit -m "refactor(ios): trust capture triggers before recognition"
```

---

### Task 6: 移除 Android 语义预过滤

**Files:**
- Create: `android/app/src/test/kotlin/online/jjji/flowledger/capture/PageIngressGateTest.kt`
- Modify: `android/app/src/main/kotlin/online/jjji/flowledger/capture/PageGate.kt`
- Modify: `android/app/src/main/kotlin/online/jjji/flowledger/capture/PageGateWords.kt`
- Modify: `android/app/src/main/kotlin/online/jjji/flowledger/capture/PageWatcher.kt`
- Modify: `lib/infra/capture/page_words_channel.dart`
- Modify: `lib/domain/parser/page_rules.dart`

**Interfaces:**
- Android 入口守卫只返回：`editable`、`truncated`、`privacy`。
- 包名与 Activity 范围判断留在触发层。
- 删除 `REASON_SUCCESS_WORD`、`REASON_CURRENCY`、`REASON_DETAIL_NO_VISIT` 和 `REASON_DETAIL_NO_FIELDS`。
- OCR 结果不再经过成功词闸门。

- [ ] **Step 1: 写 Kotlin 失败测试**

创建 `PageIngressGateTest.kt`：

```kotlin
package online.jjji.flowledger.capture

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class PageIngressGateTest {
    @Test
    fun ordinaryTextWithoutPaymentSuccessWordPassesTechnicalGate() {
        val reason = PageIngressGate.rejectReason(
            editable = false,
            truncated = false,
            lines = listOf("今天天气", "22 度"),
            privacyWords = listOf("密码", "验证码"),
        )

        assertNull(reason)
    }

    @Test
    fun passwordPageIsRejected() {
        val reason = PageIngressGate.rejectReason(
            editable = false,
            truncated = false,
            lines = listOf("请输入支付密码", "123456"),
            privacyWords = listOf("密码", "验证码"),
        )

        assertEquals(PageIngressGate.REASON_PRIVACY, reason)
    }
}
```

- [ ] **Step 2: 运行测试并确认失败**

Run:

```bash
cd android && ./gradlew :app:testDebugUnitTest
```

Expected: 编译失败，提示缺少 `PageIngressGate`。

- [ ] **Step 3: 添加纯技术守卫**

创建 `PageIngressGate.kt`：

```kotlin
object PageIngressGate {
    const val REASON_EDITABLE = "editable"
    const val REASON_TRUNCATED = "truncated"
    const val REASON_PRIVACY = "privacy"

    fun rejectReason(
        editable: Boolean,
        truncated: Boolean,
        lines: List<String>,
        privacyWords: List<String>,
    ): String? {
        if (editable) return REASON_EDITABLE
        if (truncated) return REASON_TRUNCATED
        if (lines.any { line -> privacyWords.any(line::contains) }) {
            return REASON_PRIVACY
        }
        return null
    }
}
```

- [ ] **Step 4: 删除 OCR 成功词闸门和详情页门槛**

修改 `PageWatcher.checkOnce()`：

- 包名和 Activity 不在允许范围时，仅在触发层返回；
- 允许范围内读到页面后直接交给技术守卫；
- `TYPE_WINDOW_CONTENT_CHANGED` 不再调用 `PageGate.looksRelevant()`；
- 详情页不再要求最近访问过结果页；
- OCR 页不再调用 `PageGate.rejectReason()` 检查成功词；
- `enrichment` 由识别器根据证据自行决定，不由触发层阻塞。

修改 `PageGateWords`，删除 `prompts`、`detailTitles`、`historyActivity` 的业务过滤用途。保留来源、Activity、隐私词和技术限制。

修改 `page_words_channel.dart` 和 `page_rules.dart`，不再向 Kotlin 注入成功词和详情标题过滤规则。

- [ ] **Step 5: 运行测试并提交**

Run:

```bash
cd android && ./gradlew :app:testDebugUnitTest :app:compileDebugKotlin
cd .. && flutter test test/domain/page_recognition_test.dart \
  test/application/page_recognition_view_test.dart
```

Expected: PASS。

```bash
git add android/app/src/test/kotlin/online/jjji/flowledger/capture/PageIngressGateTest.kt \
  android/app/src/main/kotlin/online/jjji/flowledger/capture/PageGate.kt \
  android/app/src/main/kotlin/online/jjji/flowledger/capture/PageGateWords.kt \
  android/app/src/main/kotlin/online/jjji/flowledger/capture/PageWatcher.kt \
  lib/infra/capture/page_words_channel.dart \
  lib/domain/parser/page_rules.dart
git commit -m "refactor(android): trust capture triggers before recognition"
```

---

### Task 7: 只在业务提交后给出最终反馈

**Files:**
- Modify: `lib/application/capture/capture_runner.dart`
- Modify: `lib/application/usecases/capture_events.dart`
- Modify: `lib/ui/pages/home_page.dart`
- Modify: `ios/ScreenshotShare/ShareViewController.swift`
- Modify: `ios/Runner/ScreenshotCaptureService.swift`
- Modify: `ios/Shared/SharedPreparedCapture.swift`
- Test: `test/application/capture_notify_test.dart`
- Test: `test/ui/home_page_refresh_test.dart`

**Interfaces:**
- `CaptureCommit` 包含 `newTxnIds`、`drafts`、`issues`、`stored`。
- `CaptureRunner` 只在 `CaptureCommit` 返回后发系统通知和更新 UI。
- 原生触发入口只返回“已收到截图”或“提交失败”。

- [ ] **Step 1: 写失败测试**

在 `test/application/capture_notify_test.dart` 增加测试：无草稿的识别结果不能触发“新流水”通知。

```dart
test('没有业务草稿时入口不发送新流水通知', () async {
  final session = LedgerSession(
    store: MemoryStore(),
    clock: FixedClock(),
    idGen: SeqIdGen(),
    deviceId: 'dev',
  );
  await session.load();
  final notifier = RecordingNotifier();
  final recognizers = RecognitionRegistry([
    LegacyCaptureRecognizer(
      id: 'unrecognized-page',
      version: () => 1,
      kinds: const {CaptureKind.page},
      parse: (_) => const CsvParseResult(),
    ),
  ]);
  final watcher = FakeWatcher(
    source: TxnSource.page,
    events: [
      CapturedEvent(
        id: 'unrecognized-page',
        kind: CaptureKind.page,
        payload: '今天天气 22 度',
        occurredAt: t0,
      ),
    ],
  );
  final runner = await runnerWith(
    session,
    watcher,
    notifier,
    recognizers: recognizers,
  );

  final commit = await runner.poll();

  expect(commit?.newTxnIds, isEmpty);
  expect(notifier.counts, isEmpty);
});
```

- [ ] **Step 2: 运行测试并确认失败**

Run:

```bash
flutter test test/application/capture_notify_test.dart
```

Expected: 编译失败，因为 `runnerWith` 尚未接受 `RecognitionRegistry`，`FakeWatcher` 仍暴露旧的 parser 字段。

修改 `FakeWatcher` 时完整实现新的 Watcher 接口：

```dart
final class FakeWatcher implements BillingWatcher {
  FakeWatcher({
    required this.events,
    this.source = TxnSource.notify,
  });

  final List<CapturedEvent> events;
  final TxnSource source;

  @override
  Future<List<CapturedEvent>> drain() async => events;

  @override
  Future<void> ack() async {}

  @override
  Future<WatcherStatus> status() async =>
      WatcherStatus(source: source, running: true, permissionGranted: true);

  @override
  Future<void> start() async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> requestPermission() async {}
}
```

同时把测试辅助改成由协调器执行识别和业务提交：

```dart
Future<CaptureRunner> runnerWith(
  LedgerSession session,
  BillingWatcher watcher,
  TxnNotifier notifier, {
  required RecognitionRegistry recognizers,
  UiPrefsUseCase? prefs,
}) async {
  final queues = WatcherRegistry([watcher]);
  final commit = CaptureCommitService(
    session: session,
    diagnostics: SilentDiagnostics(),
  );
  final capture = CaptureEventsUseCase(
    session: session,
    registry: queues,
    recognizers: recognizers,
    commitGateway: commit,
    diagnostics: SilentDiagnostics(),
  );
  return CaptureRunner(
    registry: queues,
    capture: capture,
    diagnostics: SilentDiagnostics(),
    device: const UnsupportedDeviceBridge(),
    notifier: notifier,
    uiPrefs: prefs,
  );
}
```

- [ ] **Step 3: 统一 Runner 返回值和通知条件**

修改 `CaptureRunner.poll()`：

```dart
final commit = await capture.submit(submission);
if (commit.newTxnIds.isNotEmpty) {
  await _notify(commit);
}
```

删除基于 `CaptureReport.received`、`stored` 或原生 OCR 成功提前发通知的分支。

- [ ] **Step 4: 调整分享和快捷指令文案**

- 分享扩展：`识别完成\n已放入待入账` 改为 `截图已收到\n打开 App 后处理`。
- 快捷指令：`已记录 1 笔，待确认` 改为 `截图已收到，打开 App 后处理`。
- 重复图片：仍返回 `这张截图已收到过`，不声称已经入账。
- 业务通知仍由主 App 的 `CaptureRunner` 发送。

Run:

```bash
flutter test test/application/capture_notify_test.dart \
  test/ui/home_page_refresh_test.dart
```

Expected: PASS。

- [ ] **Step 5: 提交**

```bash
git add lib/application/capture/capture_runner.dart \
  lib/application/usecases/capture_events.dart \
  lib/ui/pages/home_page.dart \
  ios/ScreenshotShare/ShareViewController.swift \
  ios/Runner/ScreenshotCaptureService.swift \
  ios/Shared/SharedPreparedCapture.swift \
  test/application/capture_notify_test.dart \
  test/ui/home_page_refresh_test.dart
git commit -m "fix: report capture outcomes only after commit"
```

---

### Task 8: 清理旧规则、兼容旧队列并更新架构文档

**Files:**
- Modify: `lib/app/bootstrap.dart`
- Modify: `lib/application/usecases/replay_parses.dart`
- Modify: `lib/infra/capture/ios_file_billing_watcher.dart`
- Modify: `lib/infra/capture/page_words_channel.dart`
- Modify: `assets/ios/page_words.json`
- Modify: `assets/pages/alipay_bill_detail.json`
- Modify: `tool/gen_ios_page_words.dart`
- Modify: `docs/ios-adaptation-plan.md`
- Modify: `docs/architecture.md`
- Test: `test/application/replay_parses_test.dart`
- Test: `test/application/watcher_registry_test.dart`
- Test: `test/domain/ios_page_words_test.dart`

**Interfaces:**
- 旧事件缺少 `trigger` 元数据时仍由现有 `CapturedEvent.kind` 进入统一识别入口。
- 旧事件继续由 `RecognitionRegistry` 根据 `CaptureKind` 识别。
- 页面词表只保留隐私、来源和识别字段规则，不再包含入口成功词。

- [ ] **Step 1: 写旧队列兼容失败测试**

在 `test/application/watcher_registry_test.dart` 增加：

```dart
test('旧队列事件没有 trigger 元数据时仍进入统一识别入口', () async {
  final event = CapturedEvent(
    id: 'legacy-1',
    kind: CaptureKind.page,
    payload: '支付成功\n-12.00\n支付时间 2026-12-14 10:00:00\n付款方式 零钱',
    occurredAt: DateTime(2026, 12, 14, 10),
    meta: const {
      'package': 'ios.manual',
      'manual': 'true',
    },
  );
  final registry = RecognitionRegistry([
    LegacyCaptureRecognizer(
      id: 'legacy-page',
      version: () => 1,
      kinds: const {CaptureKind.page},
      parse: parsePaymentPageEvent,
    ),
  ]);

  final recognized = await registry.recognize(
    RecognitionRequest(event: event),
  );

  expect(recognized.recognizerId, 'legacy-page');
  expect(recognized.result.drafts.single.amountCents, 1200);
});
```

- [ ] **Step 2: 运行测试并确认失败**

Run:

```bash
flutter test test/application/watcher_registry_test.dart
```

Expected: PASS；在删除 Watcher parser 后再次运行时仍必须 PASS。

- [ ] **Step 3: 完成队列兼容层**

确保：

- 旧 `pending/` 文件仍可读取；
- `RawCaptured` 的 `source` 和 `meta` 不丢；
- `ReplayParsedUseCase` 通过新的识别注册表而不是 Watcher parser；
- 解析器版本继续随 `Parsed` 保存。

- [ ] **Step 4: 删除残留的业务语义词**

从以下位置删除“决定是否入队”的用途：

- `assets/ios/page_words.json` 的 `successWords`
- `assets/pages/alipay_bill_detail.json` 中仅用于入口的 `successWords`
- `PageGateWords.prompts`
- `PageGateWords.detailTitles`
- `PageGateWords.historyActivity`

识别器自己的成功词或页面结构规则可以保留，但必须位于 `lib/domain/parser/` 的识别逻辑中，并通过测试证明它们不再控制触发入口。

- [ ] **Step 5: 更新文档、跑完整回归并提交**

更新 `docs/ios-adaptation-plan.md`：

- 删除“detail 只作补充证据”；
- 删除 OCR 成功词粗筛作为入口条件；
- 写明“触发层可信、入口守卫只做技术检查、识别结果由统一业务入口提交”。

更新 `docs/architecture.md` 的采集章节，加入本计划的四层图。

Run:

```bash
flutter test
flutter analyze
cd android && ./gradlew :app:testDebugUnitTest :app:compileDebugKotlin
```

Expected:

- `flutter test` 全部通过；
- `flutter analyze` 没有新增 error 或 warning；
- Kotlin 单元测试与编译通过。

```bash
git add assets/ios/page_words.json \
  assets/pages/alipay_bill_detail.json \
  tool/gen_ios_page_words.dart \
  lib/app/bootstrap.dart \
  lib/application/usecases/replay_parses.dart \
  lib/infra/capture/ios_file_billing_watcher.dart \
  lib/infra/capture/page_words_channel.dart \
  test/application/replay_parses_test.dart \
  test/application/watcher_registry_test.dart \
  test/domain/ios_page_words_test.dart \
  docs/ios-adaptation-plan.md \
  docs/architecture.md
git commit -m "docs: codify trusted capture ingress architecture"
```

---

## 不在本计划内的后续工作

历史账单 CSV、PDF、邮件附件的批量导入仍保留独立事务语义。下一份计划应在实时采集边界稳定后，再完成：

- `ImportBillUseCase` 通过通用 `RecognitionResult` 接收文件识别结果；
- 文件批量导入和实时采集共享同一证据提交策略；
- 移除 `ImportBillUseCase` 内部重复的 raw/parsed 构造代码；
- 保留批量坏行阈值、自动合并和导入报告，不把它硬塞进实时单事件入口。

## 验收标准

- 分享一张不含“支付成功”等关键词的页面，图片仍会进入识别；识别失败只产生 `unrecognized` 诊断。
- 支付结果页、账单详情页、通知、短信都可作为独立主证据创建流水。
- 同一笔已有流水再次到达时，由统一业务入口决定合并和补充，不产生第二条。
- 原生 Swift 和 Kotlin 中不再根据支付成功词、金额数字或详情页是否存在原流水拒绝输入。
- 同一来源可以配置多个识别器，Watcher 不再持有 parser。
- `CaptureCommitGateway.submit()` 是实时采集唯一业务入口。
- 业务通知只在 `CaptureCommit` 完成后发送。
- 旧队列事件仍可读取、重放和诊断。
- 完整 Flutter、Swift 和 Kotlin 测试通过。

## 风险与控制

| 风险 | 控制 |
|---|---|
| 信任触发后 OCR 次数增加 | 入口保留频率限制、短窗口图片哈希去重和通道开关 |
| 非支付图片进入业务层 | 识别器返回 `unrecognized`，业务层记录诊断后结束，不写 raw 正文 |
| 旧队列字段缺失 | `CapturedEvent.kind` 继续选择识别器，未知 `trigger` 只作为诊断元数据 |
| 原生与 Dart 规则再次漂移 | 删除原生语义规则，只允许技术守卫和来源范围判断 |
| 重构影响密码本、删除恢复和转账状态 | 按任务逐步迁移，每个任务运行对应现有测试，完整回归放在最后 |
| 通知提前或重复 | 删除原生业务通知，只由 `CaptureRunner` 消费 `CaptureCommit` |

