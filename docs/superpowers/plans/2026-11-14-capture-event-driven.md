# 采集队列事件化改造 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 采集事件落盘后立即处理，不再等 20 秒轮询；写入方在文件完整写完后主动发出事件，Dart 收到就 drain。队列目录拆成 `pending/`（待处理）与 `processed/`（已处理），旧 JSONL 队列自动迁移。

**Architecture:**

```
PageWatcher / SmsWatcher / NotificationWatcher
        │ CaptureStore.enqueue
        │   1. 临时文件 + rename，事件完整落盘
        │   2. 写成功后通知 CaptureQueueListener
        ▼
capture/<queue>/pending/<occurredAtMs>-<eventId>.json
        │
        ▼
CaptureEventsChannel ──EventChannel('flowledger/capture_events')──▶ AndroidCaptureSignals
                                                                        │ 150ms 去抖
                                                                        ▼
                                                              CaptureRunner.poll() 立即 drain
        │ ack：只归档本轮 drain 到的文件
        ▼
capture/<queue>/processed/（每队列保留最近 200 个）
```

- 不监听文件系统。事件由写入方在落盘成功后直接发出，因此不存在「文件没写完就被读」的窗口；临时文件 + rename 还保证进程被杀时不会留下半个 JSON。
- 事件只是「有新的待处理事件」的唤醒信号，不携带正文；正文仍由 Dart 从 pending 文件读取，端口保持 pull + ack。
- 信号丢失是无害路径：20 秒定时器与前台恢复时的 `poll()` 会补上。

**Tech Stack:** Flutter / Dart、Kotlin Android（进程内 listener + `EventChannel`）、现有 `flutter_test`；不新增第三方依赖。

**Spec:** `docs/architecture.md` §9（采集链路）。

## Global Constraints

- `BillingWatcher` 端口签名不变：`drain()` / `ack()` 仍按来源队列操作。
- 不新增 Android 依赖；不引入 `FileObserver` 或其他文件监听。
- 信号只能在事件完整写盘成功后发出；写失败不发信号。
- 事件文件必须原子写入（同目录临时文件 + rename），drain 只读完整文件。
- 信号在 `CaptureStore` 锁外发出，避免监听器阻塞后续入队。
- 旧 `pending.jsonl` / `draining.jsonl` 必须迁移，未 ack 的事件不能丢。
- 不改变采集、解析、去重、通知与 UI 的业务逻辑。
- 队列名单从 `WatcherRegistry.all` 读取，不写第二份。
- 每个任务结束跑 `flutter test` 与 `flutter analyze`；Kotlin 改动额外跑 `cd android && ./gradlew :app:compileDebugKotlin`。

## Review Focus

- 信号时序：先落盘、后发信号；Dart 收到信号时事件文件一定可读。
- Flutter engine 不在时不能崩溃：没有注册监听器就只落盘、不发事件，等下次打开 App 再 poll。
- 处理中又落盘：`CaptureRunner` 不能丢信号，当前轮结束后必须补一轮。
- ack 只归档本轮 drain 到的文件；drain 之后新写入的事件不能被误标成已处理。
- 迁移幂等：文件名由 `occurredAtMs + eventId` 决定，迁移中途被杀后可安全重跑。
- `processed/` 有上限，避免事件文件无限增长。
- 两个来源同时落盘：唤醒一次即可，不要求按来源分别 drain。

---

### Task 1: 队列拆成 `pending/` 与 `processed/`

**Files:**
- Modify: `android/app/src/main/kotlin/com/tuxjie/flowledger/capture/CaptureStore.kt`

**Interfaces:**
- 对外方法签名不变：`enqueue` / `drain` / `ack` / `pendingCount`。
- Task 2 会在本文件加入 `CaptureQueueListener` 与 `setListener`，本任务先只改存储。

- [ ] `enqueue`：先迁移旧队列；事件写成 `pending/<13 位 occurredAtMs>-<id>.json`，先写同目录 `.tmp` 再 `renameTo` 目标文件；失败记 `capture.enqueue_failed`；成功时暂存「待发信号」标记，留给 Task 2 在锁外通知。
- [ ] `drain`：迁移旧队列；按文件名排序读取 `pending/*.json`；记录本轮文件列表，供 ack 使用；坏文件记 `capture.bad_event` 后跳过；`capture.drained` 同时记录文件数与队列。
- [ ] `ack`：只把本轮 drain 记录的文件移到 `processed/`；rename 失败时 `copyTo + delete`；随后按文件名排序删除超出 `MAX_PROCESSED = 200` 的最旧文件；日志记归档数量。
- [ ] `pendingCount`：只数 `pending/*.json`；drain 后未 ack 的仍算待处理。
- [ ] 旧队列迁移：`pending.jsonl` 与 `draining.jsonl` 逐行转成 pending 文件，文件名由 `occurredAtMs + id` 决定；全部写成功才删旧文件，失败保留待下次重试；日志 `capture.legacy_migrated`。
- [ ] 运行 `cd android && ./gradlew :app:compileDebugKotlin`，确认编译通过。

### Task 2: 写成功后主动发出待处理事件

**Files:**
- Create: `android/app/src/main/kotlin/com/tuxjie/flowledger/capture/CaptureEventsChannel.kt`
- Modify: `android/app/src/main/kotlin/com/tuxjie/flowledger/capture/CaptureStore.kt`
- Modify: `android/app/src/main/kotlin/com/tuxjie/flowledger/MainActivity.kt`

**Interfaces:**
- Produces: `CaptureQueueListener { fun onPending(queue: String) }` 与 `CaptureStore.setListener(listener: CaptureQueueListener?)`。
- Produces: Kotlin → Dart 事件 `{ "queue": "notify" | "sms" | "page" }`，通道名 `flowledger/capture_events`。

- [ ] `CaptureStore.enqueue` 在锁内完成写盘并记录是否成功；退出锁后、且写成功时调用当前 listener；写失败不调用。
- [ ] listener 用 `@Volatile` 保存；重复设置覆盖旧值，传 `null` 注销。
- [ ] `CaptureEventsChannel(context)` 实现 `EventChannel.StreamHandler` 与 `CaptureQueueListener`：`onListen` 保存 sink 并注册自身，`onCancel` 注销并清空 sink。
- [ ] `onPending` 切到主线程后 `sink.success(mapOf("queue" to queue))`；sink 为空或已 detach 时静默返回，异常记 `capture.signal_failed`。
- [ ] 注册与注销各记一条诊断 `capture.signal_listener_attached` / `capture.signal_listener_detached`。
- [ ] `MainActivity.configureFlutterEngine` 注册 `EventChannel` 并持有 channel 实例；`cleanUpFlutterEngine` 中注销。
- [ ] 运行 `cd android && ./gradlew :app:compileDebugKotlin`，确认编译通过。

### Task 3: Dart 信号端口与立即 drain

**Files:**
- Create: `lib/ports/capture_signals.dart`
- Create: `lib/infra/capture/android_capture_signals.dart`
- Create: `lib/infra/capture/unsupported_capture_signals.dart`
- Modify: `lib/application/capture/capture_runner.dart`
- Modify: `lib/app/bootstrap.dart`

**Interfaces:**
- Produces:
```dart
abstract interface class CaptureSignals {
  /// 值是来源队列名：notify / sms / page。
  Stream<String> get pending;
}
```
- `CaptureRunner` 新增可选 `signals` 与 `wakeupDelay`（默认 150ms）。

- [ ] `AndroidCaptureSignals` 用 `EventChannel('flowledger/capture_events')`，把 `{'queue': ...}` 映射成队列名；无法识别的事件返回空字符串。构造可注入 `EventChannel`，便于测试。
- [ ] `UnsupportedCaptureSignals` 返回 `Stream.empty()`。
- [ ] `CaptureRunner.start()` 订阅信号：每次收到先取消上一次去抖，再在 `wakeupDelay` 后调用 `poll()`；诊断记 `capture.signalled`。
- [ ] `CaptureRunner.stop()` 取消信号订阅与去抖定时器；订阅错误记 `capture.signal_failed`，不影响 20 秒兜底。
- [ ] 并发保护：`poll()` 发现 `_busy` 时置 `_repeat`；当前轮 `finally` 里立即补一轮，避免处理中落盘的事件等 20 秒。
- [ ] `bootstrap` 按平台注入 `AndroidCaptureSignals` / `UnsupportedCaptureSignals`；20 秒 `Timer.periodic` 保留为兜底。

### Task 4: 测试

**Files:**
- Create: `test/application/capture_wakeup_test.dart`
- Create: `test/infra/android_capture_signals_test.dart`

- [ ] `FakeSignals` + `CountingWatcher`：`interval` 设为 1 小时排除定时器；启动后发一次信号，等去抖，断言 `drain` 次数增加。
- [ ] 连续发两次信号只多 drain 一次（去抖合并）。
- [ ] `stop()` 之后发信号不再 drain。
- [ ] 处理中收到信号时，当前轮结束后补一轮。
- [ ] EventChannel mock：`{'queue': 'page'}` → `pending.first == 'page'`；非 Map 事件容错为空字符串。
- [ ] 运行 `flutter test test/application/capture_wakeup_test.dart test/infra/android_capture_signals_test.dart`。

### Task 5: 文档与全量验证

**Files:**
- Modify: `docs/architecture.md`（§9 采集链路）

- [ ] 更新队列图：一条事件一个 pending 文件、写成功后进程内发事件、`EventChannel → 立即 drain`、`processed/` 归档上限 200、20 秒兜底、旧 JSONL 迁移；明确不监听文件系统。
- [ ] 运行 `flutter analyze`。
- [ ] 运行 `flutter test`。
- [ ] 运行 `cd android && ./gradlew :app:compileDebugKotlin`。

## Assumptions

- `processed/` 只用于本机排障与审计，账本里的 `RawCaptured` / `Parsed` 仍是事实来源；每队列保留最近 200 个事件文件。
- 唤醒信号不带正文；丢一次信号不影响数据，只影响延迟。
- 不做后台唤醒：Flutter engine 不在时没有监听器，只落盘不发事件；等下次打开 App 或前台恢复时 poll，与现有「端口是拉取加确认」的模型一致。
- 旧 `pending.jsonl` 与 `draining.jsonl` 都迁入 `pending/`，即已 drain 但未 ack 的事件继续作为待处理。
- 事件由写入方发出，只覆盖本进程内的通知、短信与页面采集；跨进程写入不在本次范围。
