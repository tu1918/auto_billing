# iOS 数据来源适配计划

- 日期：2026-11-15
- 状态：M0 基础功能已实现，模拟器验收完成；真实快捷指令自动化与第三方 App 支付页仍待真机验收
- 范围：只覆盖「数据来源层」与「用户引导」。账本、派生、解析规则、导入、备份不动；Flutter 工程与 UI 适配只作为前置依赖列出，不展开。
- 前置条件：macOS + Xcode 26、真机 iPhone（模拟器验证不了快捷指令自动化）、Apple Developer 账号。目前没有 iOS 环境；§6 的 L0 可以先行，不需要这些。

## 0. 结论与原则

1. iOS 没有通知监听、短信读取、无障碍读其他 App 这三件事的公开 API。数据来源必须换成：**快捷指令触发 + 截图 OCR + 账单导入**。
2. 截图 OCR 的文本结果与 Android 无障碍读到的文本同构，解析链路可以复用；识别结果由 Dart 的 `RecognitionRegistry` 统一判定；原生层不再生成 `pageKind`。
3. iOS 没有后台常驻。采集发生在两个时刻：**快捷指令调用 App Intent 时**（系统后台拉起 App）和**用户回到 App 时**（补 drain）。
4. 用户必须手动建快捷指令自动化，App 不能代建。引导是产品的一部分，不是设置页的脚注；所有渠道都必须可跳过、可降级。
5. 不做的方案：读通知、读短信收件箱、后台读屏、ReplayKit 持续录屏、越狱、私有 API。

## 1. 能力对照：每一层在 iOS 的替代

| Android 层 | Android 实现 | iOS 替代 | 行为差异 |
|---|---|---|---|
| 通知采集 | `NotificationListenerService` | **无**。不提供假入口 | 微信/支付宝支付通知在 iOS 完全拿不到 |
| 短信采集 | `SMS_RECEIVED` 广播 | 快捷指令「信息」自动化 → `LogBankSmsIntent` | 需要用户建自动化；只处理触发的那一条；正文送达 App |
| 页面采集 | `AccessibilityService` 读节点树 | 快捷指令「截屏」→ `RecordPaymentScreenshotIntent`；或相册/分享导入 | 用户主动截屏；只有一帧；没有 Activity/窗口/隐藏节点 |
| 页面入口守卫 | `PageGate.kt` + `PageIngressGate.kt`（来源/Activity/可编辑/截断/隐私词） | Swift `PageIngressGuard`（隐私词/行数上限/字符上限） | 没有包名，只能做技术检查；成功词和数字判断移到识别器 |
| 页面补充证据 | 详情页 5 分钟窗口 | 同一订单号/金额在短窗口内出现两次 → 第二次标 enrichment | 由截图时间与内容判断 |
| 解压码读取 | 无障碍悬浮球 `PasswordBall.kt`：点一下截当前窗口 + 设备端 OCR | 快捷指令「截屏」→ App Intent → Vision OCR，绑定轻点背面 | 同为手动触发；都写 `passwordPage` 事件，Dart 侧统一取码、不进流水 |
| 队列与 ack | `CaptureStore` 按来源分目录 | 同一套文件队列，Swift 写入，Dart drain/ack | 目录结构可完全复用 |
| 落盘唤醒 | `CaptureQueueListener` + EventChannel | App 在前台时由 Intent 发信号；挂起时回前台补 drain | 后台不保证实时；Intent 执行本身即时 |
| 保活/权限 | 无障碍、电池优化、自启动、任务锁定 | **无**。改为「渠道是否收到过事件」 | 设置页不再出现保活卡 |
| 新流水提醒 | `NotificationManager` | `UNUserNotificationCenter` | 需要通知权限；本地通知可覆盖同一条 |
| 文件保存/分享 | `FileProvider` + 系统面板 | `UIDocumentPickerViewController` / `UIActivityViewController` | 等价 |
| 系统设置入口 | 无障碍/电池/厂商自启动 intent | 只能跳本 App 设置页；其余靠图文引导 | 不能深链到快捷指令编辑器或轻点背面 |

## 2. 数据通路

```
银行短信 ──快捷指令「信息」自动化──▶ LogBankSmsIntent ─┐
支付截图 ──快捷指令「截屏」+双击背面──▶ RecordPaymentScreenshotIntent ──▶ Vision OCR ─┤
相册/分享 ──App 内导入──────────────▶ 同一条 OCR 管线 ────────────────┤
                                                              ▼
                                         capture/<source>/pending/*.json
                                                              │
                                         IosFileBillingWatcher.drain()
                                                              ▼
                                   CaptureEventsUseCase → RawCaptured → Domain
```

- 队列格式与 Android 一致，字段见 §5；`source` 字段写 `CaptureKind` 名（支付截图统一写 `page`；短信写 `bankSms`）。
- Swift 侧只做「取事件、OCR、技术守卫、写队列」，不做支付语义和业务结论判断。
- 两条分支在 `RawCaptured` 汇合，Domain 与派生层不感知平台。

## 3. 各层实现要点

### 3.1 队列与端口

新增 `lib/infra/capture/ios_file_billing_watcher.dart`，实现 `BillingWatcher`：

- 队列路径：`Application Support/capture/<source>/pending/`、`processed/`。
- `drain()` 只读完整文件；`ack()` 把本轮文件移到 `processed/`，保留最近 200 条。
- `status()` 返回 `running: true`（渠道可接收）、`pending`、`lastEventAt` 与 `setupHint`（新增字段，见 §4.4；`lastEventAt == null` 表示从未收到事件）。
- 与 Android 共用 `WatcherRegistry`、`CaptureRunner`，不改 `CaptureEventsUseCase`。

`bootstrap.dart` 的装配改为：

```dart
final watcher = Platform.isAndroid
    ? AndroidBillingWatcher(...)
    : Platform.isIOS
        ? IosFileBillingWatcher(...)
        : UnsupportedBillingWatcher(...);
```

### 3.2 Swift 侧三个 App Intent

| Intent | 参数 | 行为 |
|---|---|---|
| `LogBankSmsIntent` | `text`、`sender`、`at` | 检查同意与空内容 → 写 `capture/sms/pending/`，`source=bankSms` |
| `RecordPaymentScreenshotIntent` | `image: IntentFile`、`at`、可选 `hint` | 裁状态栏 → Vision OCR → 技术守卫 → 写 `capture/page/pending/`，`package=ios.manual` |
| `LogAppActivityIntent`（M1） | `app: PlatformApp`、`event: open/close`、`at` | 追加 `activity.jsonl`，供截图归属使用 |

- OCR：`VNRecognizeTextRequest`，`recognitionLevel = .accurate`，语言 `zh-Hans`、`en`；按 bounding box 中心点排序成行。
- 截图不落盘：识别完立即释放；队列里只放文本与元数据。
- 入口守卫与 Android 只保留同一类技术检查：隐私词（密码/验证码/解压密码）整页丢弃；行数上限 400、字符上限 8000。任何没有关键词的文本都进入识别。
- 隐私词、平台关键词、页面识别提示由 Dart 生成 `page_words_ios.json`（构建脚本）；`successWords` 不再作为入口字段。
- Intent 返回 `ProvidesDialog`：`已记录 ¥23.00，待确认`；解析失败返回原因，用户能在快捷指令里看到。

### 3.3 页面类型（pageKind）与来源 key

**不新增 `platform`。** 核心层已有的业务概念是渠道（`PageSource.channel`：`wechat` / `alipay` / `douyin` / …），再加一个平台字段是重复的；而 Android 的包名、Activity 本来就是系统适配层拿来判定页面类型的材料，不应该变成核心语义。

新增一个通用字段 `pageKind`，由适配层判定后写进事件 meta：

| pageKind | 含义 | Android 判定材料 | iOS 判定材料 |
|---|---|---|---|
| `result` | 支付结果页 | Dart 识别器按页面结构和金额判定 | 页面结构 + 金额 |
| `transferDetail` | 微信转账/红包详情 | `.remittance.` / `.luckymoney.` Activity | `转账给`、`收款时间`、`待你收款`、`已存入零钱` |
| `detail` | 单笔账单/交易详情 | 详情 Activity 或详情标题 | `账单详情`、`交易详情`、单号 + 时间 |
| `history` | 历史账单列表 | `detail\|orderinfo\|billhistory\|transactionrecord` | Activity 列表特征 |
| `unknown` | 判断不出 | 其它 | 其它 |

- **判定放在适配层**：Android 在 `PageWatcher` / `PageGate` 里根据 package + Activity 填 `meta.pageKind`；iOS 在 Swift 里根据 OCR 文本判定 `pageKind`。核心层只消费 `pageKind`，不再用 Activity 正则推断页面类型。
- **iOS 手动截图没有前台应用上下文**：Swift 只 OCR 并写 `ios.manual` 事件，`sourceHint` 原样交给 Dart；来源映射和无来源兜底都在通用解析器里，不能因来源不明拒绝整页信息。自动采集的 Android 仍用真实包名。
- **渠道关键词**（iOS 词表历史字段；Swift 不再消费，来源提示统一交给 Dart）：

| 渠道 | 关键词 |
|---|---|
| wechat | 微信支付、零钱、微信转账、转账给、收款时间、微信红包、已存入零钱 |
| alipay | 支付宝、余额宝、花呗、小荷包、交易号、提现到 |
| douyin | 抖音支付、抖音 |

归因规则（M1，activity.jsonl，只影响来源 key 的置信度，不影响 pageKind）：

1. 截图时刻落在 `open→close` 区间内 → 该 App，置信度高。
2. 只有 open、没有 close → open 后 30 分钟 TTL 内算该 App。
3. 多个区间重叠 / 无区间 → 未知，交给内容识别。
4. hint 与 OCR 内容冲突 → 以内容为准，`hintConfidence` 降为低，进待确认。

### 3.4 解析层适配（Domain）

改动集中在边界：**只加 `pageKind`，并把页面类型判断从核心挪到适配层。**

- `PaymentPageText` 增加可选 `pageKind`。`packageName` / `activity` 降级为**不透明键**：只用于来源查表、适配文件匹配和诊断，核心不再据此推断页面类型。
- `parsePaymentPage` 的历史页判断改用 `pageKind == history`，不再跑 `detail|orderinfo|...` 正则。
- `parseWechatTransferPage` 的门槛从「包名 + `.remittance.` / 结果页 Activity」改为「来源渠道 == `wechat` 且 `pageKind` 为 `transferDetail` 或 `result`」。渠道仍从来源配置里取，核心不硬编码 Android 包名；`result` 页进来后由状态机按内容决定是发起、终态还是交给通用解析。
- **旧数据兼容**：`pageKind` 为空时，解析器回退到现有 Activity/包名判断，Android 历史队列重放行为不变；新版 Kotlin 开始填 `meta.pageKind`。
- **history 不进队**：Android 现有 `PageGate` 已拒收；iOS 在 Swift 丢弃，只写 `capture.page_rejected` 元数据。
- **detail 是可信识别输入**：详情页文本先过技术守卫再交给识别器；能识别为完整主证据就生成流水，只能补字段时由业务提交入口按派生规则合并，不再要求必须紧跟结果页。
- `PageExtensionMatch` 增加可选 `sources: []` 与 `pageKinds: []`；`package` / `activityContains` 保留为 Android 兼容字段。内置文件补 `sources`：
  - 微信三份（`wechat_transfer_in/out`、`wechat_luckymoney_in`）：`["com.tencent.mm", "ios.wechat"]`
  - 支付宝四份：`["com.eg.android.AlipayGphone", "ios.alipay"]`
  - 抖音一份：`["com.ss.android.ugc.aweme", "ios.douyin"]`
- `pageSources` 保留为业务配置（渠道、默认账户、余额充值规则），iOS 只新增三个数据条目 `ios.wechat` / `ios.alipay` / `ios.douyin`，不写任何平台判断逻辑。
- 结果：适配层负责「这页是什么类型、来自哪个来源」，核心负责「这页文字代表什么交易」；Android 与 iOS 共用同一套语义。

### 3.5 通知、设备能力与界面

- `IosTxnNotifier`：`UNUserNotificationCenter`，只报条数；权限状态进 `WatcherStatus`。
- `IosDeviceBridge`：`health()` 全部返回不支持；`openSettings()` 打开本 App 设置；`openShortcuts()` 用 `shortcuts://`。
- `IosCaptureSignals`：App 在前台时，Intent 完成写盘后通过 MethodChannel 发一次信号；挂起时靠 `CaptureRunner` 的回前台 `poll()`。
- 设置页：隐藏保活卡；采集卡换成「支付截图 / 银行短信 / 来源提示」三行，显示最近事件时间与「去设置」。
- 不影响账本的其他部分。

## 4. 用户引导

### 4.1 原则

- 首屏先讲清 iOS 的边界，再要权限：**不承诺后台自动采集**。
- 每一步可跳过；跳过时明确说「还能怎么用」（手动记账、导入账单）。
- 不伪造状态：自动化是否配置无法查询，只用「最近一次收到事件」判断，并给出「测试解析」入口。
- 完成标记持久化；设置页提供「重新查看」。

### 4.2 步骤

| 步骤 | 内容 | 检测/验证 |
|---|---|---|
| 1. 能力说明 | 「iOS 不允许 App 读取其他 App 的通知或屏幕。支付截图和银行短信需要你授权系统把它们交给本 App。」 | 无 |
| 2. 通知权限 | 新流水提醒需要通知权限 | `UNUserNotificationCenter` 状态 |
| 3. 支付截图 | ① 添加快捷指令「记录支付截图」（提供图文/iCloud 链接）；② 设置 → 辅助功能 → 触控 → 轻点背面 → 轻点两下 → 选该快捷指令；③ 截一张支付页试一次 | 「最近一次截图事件」时间；「测试解析」用相册图片验证 OCR |
| 4. 银行短信（可选） | 快捷指令 → 自动化 → 信息 → 发件人/关键词过滤 → 添加「记录银行短信」→ 关闭「运行前询问」 | 「最近一次短信事件」时间；诊断里看 `sms_ignored` 原因 |
| 5. 来源提示（可选，M1） | 为微信、支付宝各建一条「App」自动化（打开/关闭），调用「记录应用活动」 | `activity.jsonl` 是否有行；截图归属是否命中 |
| 6. 第一条流水 | 三选一：去截一张支付页 / 手动记一笔 / 导入账单 | `CaptureReport.newTxns > 0` 或账本非空 |

### 4.3 文案要点

- 「这个开关 iOS 没有，不需要设置」——不要在 iOS 上出现无障碍、电池优化、自启动字样。
- 「图片只在本机识别，不保存、不上传；账本和日志也只存在本机。」
- 「截图里可能有聊天或通知内容；App 只保留识别出的文本行，并在 30 天后删除原文。」（与现有保留策略一致）
- 引导页承担解释，设置页卡片只留状态与一行操作。

### 4.4 状态模型

`WatcherStatus` 增加两个可选字段，Android 保持默认值：

| 字段 | 含义 |
|---|---|
| `lastEventAt` | 该渠道最近一次收到事件的时间；`null` 表示从未收到 |
| `setupHint` | 给界面的引导类型：`screenshot` / `sms` / `hint` / `none` |

界面规则：从未收到 → 显示「还没收到过事件」+「去设置」；收到过 → 显示时间，不再重复引导；超过 30 天无事件 → 提示「可能被系统关闭」。

## 5. 队列与元数据

`capture/page/pending/<occurredAtMs>-<id>.json`（文件名与写入方式对齐 Android `CaptureStore.fileNameOf`）：

```json
{
  "id": "01JCG...",
  "source": "page",
  "payload": "微信支付\n支付成功\n¥23.00\n付款方式 零钱\n支付时间 2026-11-15 14:32:05",
  "occurredAtMs": 1763182927000,
  "meta": {
    "package": "ios.manual",
    "pageKind": "result",
    "sourceHint": "wechat",
    "manual": "true",
    "hintConfidence": "high",
    "capturedAt": "2026-11-15T14:32:07+08:00",
    "imageSha256": "…",
    "enrichment": "false"
  }
}
```

- `occurredAtMs` 是采集时刻；页面里有显式时间时由解析器覆盖 `occurredAt` 并置 `timeExplicit`。
- 去重：`imageSha256 + pageKind` 在 10 分钟内视为同一张；同单号/金额的第二次截图标 `enrichment=true`。
- `activity.jsonl` 独立存放，7 天保留，不进 `op_log`、不进备份、不进诊断导出。

## 6. 里程碑与验收

### L0 先行：不需要 iOS 环境（3–5 天）

目前没有 macOS / Xcode / iPhone，下面这些可以在当前 WSL 环境完成并验证：

- Domain：`pageKind` 字段、解析分支、`pageKind` 为空时的 Activity 回退、fixture 测试。
- Android：Kotlin 在 `PageWatcher` / `PageGate` 填 `meta.pageKind`，先让新契约在现有平台跑起来。
- Infra：`IosFileBillingWatcher` + 文件队列 + ack/去重/坏文件跳过，用临时目录造队列做单测。
- 端口：`WatcherStatus.lastEventAt` / `setupHint`，用 fake watcher 在现有 UI 上跑通状态卡。
- 词表：`page_words_ios.json` 生成脚本，隐私词/渠道关键词/识别提示只保留 Dart 一份。
- 引导：步骤、文案、完成标记、跳过路径；纯 Flutter，不依赖 iOS。
- 验收：`flutter test` 全绿；Android 行为与测试不变；桌面用 fake watcher 看到三行渠道状态。
- **做不了**：编译 iOS、验证快捷指令自动化、真机 OCR、App Intent 行为。这些留到 M0。

2026-11-15 已落地：`PageKind` 与解析回退、适配文件 `sources`/`pageKinds`、`IosFileBillingWatcher`、Kotlin `meta.pageKind`、iOS 引导页与完成标记、`page_words_ios.json` 生成脚本。`flutter test` 679 通过，`compileDebugKotlin` 通过；iOS 工程与真机验证仍待 M0。

### M0 iOS 基础可跑（需要 Mac + 真机，1.5–2.5 周）

- [x] iOS 工程；Swift 侧填 `meta.pageKind`，Flutter 通过 `IosFileBillingWatcher` drain/ack。
- [x] `RecordPaymentScreenshotIntent` + Vision OCR + 技术入口守卫；App 内「从相册导入截图」。
- [x] `LogBankSmsIntent` 与可选的 `LogAppActivityIntent`。
- [x] 本地通知、设置页渠道状态（最小版）、快捷指令/本 App 设置入口。
- [x] 模拟器验收：iOS fixture 从 `capture/page/pending` 移入 `processed`，诊断记录 `newTxns: 1`，账本生成 2300 分待确认流水；App 包包含三个 App Intent 的元数据。
- [ ] 真机验收：截一张微信支付成功页 → 快捷指令运行 → 通知「已记录 1 笔」→ 账本出现待确认流水；同一张重复截图不重复入账；密码页不产生任何正文。
- 真机验收必须装 Release 包（`tool/install_ios.sh`）；debug 真机包用不了，不能作为验收依据。

2026-12-13 链路日志：Swift 侧在分享、快捷意图、导入、OCR、过滤、事件入队和通知各写
JSONL 到 App Group 的 `Library/diagnostics/capture.log`；Dart 侧记录队列读取、
坏事件、幂等跳过、事务写入和 ack。日志随诊断包的 `captureLogs` 导出，用 `imageSha256`、`traceId`
和 `eventId` 关联。

2026-11-21 实现验证：Flutter 3.50.1 / Xcode 27.2 下 `flutter test` 全绿，iOS 模拟器 debug 构建与启动通过；`tool/ios_capture_self_check.swift` 覆盖页面分类、隐私拦截、队列格式与 10 分钟图片去重。`flutter analyze` 无 error/warning，仍有仓库既有 `material.dart` / `cupertino.dart` 弃用 info。

剩余真机项：真实快捷指令与短信自动化、通知权限弹窗与点击回流、微信/支付宝真机截图 OCR 准确率、强退后的 Intent 行为和锁屏回前台补 drain。模拟器不能证明这些系统集成行为。

### M1 引导与来源提示（1–1.5 周）

- 引导 6 步 + 完成标记 + 重新查看。
- `LogAppActivityIntent`、`activity.jsonl`、归属规则与置信度。
- 渠道状态（`lastEventAt` / `setupHint`）、快捷指令 iCloud 链接与图文教程。
- 验收：新建一台干净设备，按引导从零配好截图渠道；跳过短信渠道时账本仍可用；删除自动化后状态卡显示「从未/超 30 天未收到」。

### M2 打磨（约 1 周）

- 分享扩展（从相册直接分享到 App）、邮件账单保留手动导入。
- 保留期清理、诊断事件、真机矩阵（微信/支付宝/云闪付/银行 App 截图各 10 张）。
- 验收：解析 fixtures 全绿；真机 40 张截图金额提取率与错例清单。

## 7. 测试

- **Domain**：`pageKind` 各分支的 fixture 测试；旧 JSON 适配文件不带 `sources` / `pageKinds` 时仍按包名匹配；`pageKind` 为空时回退 Activity 判断的兼容测试；微信转账状态机在 iOS 页面类型下行为与 Android 一致。
- **Infra**：文件队列 drain/ack/去重/损坏文件跳过。
- **引导**：完成标记、跳过路径、状态文案。
- **真机清单**：双击背面截屏是否截到目标 App（而不是快捷指令浮层）、锁屏后回前台 drain、强制退出后 Intent 是否执行、通知权限拒绝后的降级。

## 8. 风险

| 风险 | 影响 | 处置 |
|---|---|---|
| 快捷指令自动化需要用户手动建，很多人不会建 | 采用率低 | 引导前置、图文/视频、iCloud 链接；全部可跳过 |
| 自动化在系统更新/重装后失效 | 静默停止采集 | 状态卡按「最近事件时间」提示；诊断记录 |
| 截图带聊天/通知内容 | 隐私 | 只存文本行、隐私词拦截、30 天保留、截图不落盘 |
| OCR 误字（已收款→你己收款） | 解析错误 | 只登记稳定字面词；冲突进待确认，不猜 |
| 无法知道前台 App | 来源误判 | 内容优先；activity 提示仅作置信度加权 |
| 强退后 Intent 不执行 | 事件丢失 | 文档写明；回前台补扫相册截图（可选） |
| 没有 Mac/真机 | 无法验证 | 计划前置条件；模拟器只跑单元测试 |

## 9. 明确不做

- 读其他 App 的通知、短信收件箱、界面。
- 后台常驻或定时截屏。
- ReplayKit 广播录屏 + OCR。
- 越狱、私有 API、企业证书绕过审核。
- 两端同步/合并（沿用架构 §13 方案 A，另立计划）。

## 10. 假设

- 最低 iOS 17（App Intents、交互式片段、Vision 中文识别都满足）。
- 首版只做 iPhone，不做 iPad 分栏与 Apple Watch。
- 用户愿意为「支付截图」建一条快捷指令并绑定轻点背面；不愿意的用户走手动记账与账单导入。
- 解析适配按 §3.4 的字段扩展实现，不改 Android 解析行为。
