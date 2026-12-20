# 流水账本 · 架构设计

- 日期：2026-11-06
- 版本：v1.1（v1 经独立评审后修订，处置见 §19）
- 状态：待评审
- 配套文档：`docs/superpowers/specs/2026-11-06-auto-billing-design.md`（讲做什么、为什么；本文讲怎么组织代码）

---

## 1. 架构目标

这套分层要同时满足四件事，后面每条规则都是为了它们：

1. **核心逻辑能被无痛验证。** 配对、合并、解析是这个产品的全部风险所在，必须能在不启动模拟器、不接数据库的情况下单测。
2. **平台可替换。** 一期只有 Android，iOS 与小程序延后。延后不等于将来重构，所以平台能力全部藏在接口后面，领域核心不认识 Android。
3. **证据可追溯。** 每一笔流水都要能回答「你凭什么认为有这笔钱」。
4. **单人可维护。** 不拆 monorepo、不引框架、不做用不上的抽象。边界靠 lint 和一个守卫测试守住。

## 2. 分层

```
┌──────────────────────────────────────────────────────────┐
│  Platform Shell（Kotlin：通知、短信、无障碍、前台服务）      │  只搬运字节
├──────────────────────────────────────────────────────────┤
│  Presentation（Flutter Widget / 页面状态）                 │  只调 Use Case
├──────────────────────────────────────────────────────────┤
│  Application（用例编排、LedgerSession、事务边界）           │  唯一写入口
├──────────────────────────────────────────────────────────┤
│  Domain（实体、规则、解析器、折叠、派生）                    │  纯 Dart，无 IO
├──────────────────────────────────────────────────────────┤
│  Ports（仓储与外部能力接口）                                │  只声明，不实现
├──────────────────────────────────────────────────────────┤
│  Infrastructure（SQLite、IMAP、WebDAV、Crypto、Channel）   │  实现 Ports
└──────────────────────────────────────────────────────────┘
```

依赖方向只有一个：**外层依赖内层，内层不知道外层存在**。

### 2.1 Domain

放什么：

- 实体与值对象：`Account`、`Txn`、`TransferGroup`、`Money`（整数分）、`TxnSource`、`FlowKind`。
- 规则（纯函数）：去重指纹、多来源合并、转账与理财配对、理财分类、漏笔检测、脱敏。
- 解析器：CSV / 通知 / 短信 / 支付页面 → `TxnDraft`，只依赖字符串。
- 折叠：`Evidence fold(List<Op>)`；派生：`LedgerView derive(Evidence, DerivationConfig)`。

禁止：

- `import 'package:flutter/*'`、`drift`、`http`、`dart:io`、任何插件。
- 读时钟、取随机数、写日志。时间与 ID 从外部注入，否则规则不可复现。
- 用异常表达业务结果。解析问题、配对不确定都是**数据**。

### 2.2 Ports

只有接口，没有实现，没有逻辑。

```dart
abstract interface class Clock { DateTime now(); }
abstract interface class IdGen { String newId(); }   // 时间有序（UUIDv7 一类）

abstract interface class LedgerStore {
  Future<SnapshotHeader?> loadSnapshot();
  Future<List<Op>> readOpsAfter(Seq cursor);
  Future<AppendOutcome> append(List<Op> ops, {required Seq base}); // 单事务
  Future<void> putSnapshot(SnapshotHeader header, List<int> payload);
}

abstract interface class BillingWatcher {          // 通知 / 短信 / 支付页面，一个来源一个实现
  TxnSource get source;                            // 来源并列，没有优先级
  int get parserVersion;                           // 写进 Parsed，解析器升级后可重放
  BillingEventParser get parser;
  Future<WatcherStatus> status();                  // 这个来源为什么不工作，要能说清
  Future<List<CapturedEvent>> drain();             // 只拉这个来源的队列
  Future<void> ack();                              // 确认已落库；没 ack 下次还能拿到
  Future<void> start();
  Future<void> stop();
  Future<void> requestPermission();
}

final class WatcherStatus {                        // 界面与诊断只读这一层
  final TxnSource source;
  final bool running;
  final bool permissionGranted;
  final int pending;                               // 尚未写入账本的事件数
  final String? lastError;
}

abstract interface class DeviceBridge {            // 与采集无关的系统能力
  Future<bool> saveFile(String path);              // 导出交给系统保存面板
  Future<DeviceHealthStatus> health();             // 无障碍、电池优化、两项人工确认
  Future<void> openAccessibilitySettings();
  Future<void> openBatteryOptimizationSettings();
  Future<void> openAutoStartSettings();
  Future<void> confirmAutoStart();
  Future<void> confirmRecentTaskLocked();
}

abstract interface class TxnNotifier {             // 识别到新流水时发系统通知
  Future<NotifyState> status();                    // granted / denied / unsupported
  Future<bool> requestPermission();                // Android 13+ 弹权限框
  Future<void> openSettings();                     // 去系统通知设置
  Future<bool> notifyNewTxns(int count);           // 只报条数，不带金额
}

abstract interface class MailboxSource {          // IMAP 收账单
  Future<void> verify(MailAccount account);       // 连接与登录自检
  Future<List<MailAttachment>> fetchBillAttachments({
    required MailAccount account,
    required DateTime since,                      // 搜索窗口
  });
}

abstract interface class ExternalNavigator {      // 跳转微信/支付宝导出页
  Future<StepResult> runStep(NavStep step);       // 步骤由 Dart 下发，Kotlin 哑执行
}

abstract interface class SecureStore {            // 系统加密存储（凭据）
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

abstract interface class RemoteVault {            // 备份：WebDAV 或文件
  Future<VaultEntry?> latest();
  Future<List<VaultEntry>> list();
  Future<void> put(String key, List<int> bytes);
  Future<List<int>?> get(String key);
  Future<void> delete(String key);
  Future<VaultProbe> probe();                     // 未配置 / 配额 / 授权失败
}

abstract interface class CryptoBox {
  Future<KeyHandle> deriveKey(String passphrase, List<int> salt);
  Future<List<int>> seal(KeyHandle key, List<int> plain);
  Future<List<int>> open(KeyHandle key, List<int> sealed);
}

abstract interface class Scheduler {              // 定时校准、收信、解析重试
  Future<void> ensure(String taskId, SchedulePolicy policy);
  Future<void> cancel(String taskId);
}

abstract interface class Diagnostics {            // 本地日志，用户决定是否导出
  void log(LogLevel level, String event, [Map<String, Object?>? fields]);
  Future<FileRef> exportBundle();
}

/// 读端口：页面要什么就声明什么，返回不可变 DTO，定义在 application/views
abstract interface class LedgerQueries {
  Future<HomeSummary> home();
  Future<PagedTxns> txns(TxnFilter filter, PageCursor cursor);
  Future<List<PendingItem>> pending();
  Future<List<AccountView>> accounts();
  Future<ReconcileReport> reconcilePreview();
}
```

`ExternalNavigator` 的形状是刻意的：**无障碍导航是多步、可中断、会随对方 App 改版失效的流程**，一个方法一个布尔表达不了「预填成功但用户中途退出」「选择器没找到」。所以步骤是 Dart 侧的数据，Kotlin 侧只做哑执行并逐步回报结果。

采集端口拆成「一个来源一个 `BillingWatcher`」，而不是一个端口管全部来源：每个来源有自己的队列目录、自己的 ack、自己的权限与失败（见 §9）。一轮 drain 的结果是 `WatchBatch`（watcher + 本批事件），汇总给界面的是 `CaptureOverview`。

`WatcherStatus.lastError` 是为了让「这个来源为什么不工作」能显示出来，而不是让界面猜。`DeviceHealthStatus` 里只有无障碍与电池优化是系统状态；自启动与最近任务锁定没有可查询的接口，只记用户点「我已设置 / 我已锁定」的时间。`openAutoStartSettings` 用 `startActivity` + `try/catch` 逐个尝试厂商入口，不用 `resolveActivity` 预判——Android 11 的包可见性会把它过滤成 null，把本来能打开的入口误判掉；`keepalive.open_failed` 记录全部入口都失败的情况。

### 2.3 Application

- 一个用例一个类，负责编排、事务边界、副作用顺序。
- 用例不写 UI 文案，只返回结构化结果。
- 用例之间不互相调用，共享逻辑下沉 Domain。
- **唯一的共享可变对象是 `LedgerSession`（见 §4）。**

### 2.4 Infrastructure

`db/`、`crypto/`、`vault/`、`mail/`、`capture/`、`nav/`。可以脏，但不能有业务判断。能问「这笔算不算收入」的代码一律不许出现在这里。

### 2.5 Presentation

- 只调 Use Case 与 `LedgerQueries`，不碰 Repository、不碰 DB、不做金额运算。
- 三个必须显式呈现的东西：来源标记、推断标记（自动配对 vs 待确认）、口径提示（理财是净投入，不是余额）。
- 不缓存业务状态，页面重建后从读数端口读回。

### 2.6 Platform Shell（Kotlin）

- 只做三件事：接收系统事件、把原始字节写进自己的持久表、返回结果。
- **不做语义判断**：不认识「收入」「转账」，不决定账户与收支方向；语义解析全在 Domain。
- **允许传输层过滤**，只回答「这条事件值不值得入队」，规则按来源各写一套：
  - 通知：只放行微信（`com.tencent.mm`）与支付宝（`com.eg.android.AlipayGphone`）里带金额和支付关键词的通知。其他通知只记长度与脱敏预览（数字串替换成 `#`，标题只记长度），不保存正文；预览是为了判断某种通知值不值得补规则。
  - 短信：只放行看起来像银行通知的短信；其他短信只记脱敏发送方与长度，不保存正文。
  - 支付页面：见下。
- **页面采集分四层**：触发适配器只生成 `CapturedEvent`；`PageGate` + `PageIngressGate` 只做技术入口检查；`RecognitionRegistry` 按事件 kind 选择识别器；识别结果只能通过 `CaptureCommitGateway.submit()` 进入账本。

```text
Share / Shortcut / Picker / Accessibility / Notification / SMS
                              |
                              v
              CapturedEvent (capture envelope)
                              |
                     CaptureIngressGuard
        consent / decode / size / privacy / hash dedupe
                              |
                    RecognitionRegistry
          page / notify / sms / transfer / manual text
                              |
                      RecognitionResult
                              |
                  CaptureCommitGateway.submit(batch)
                              |
                    RawCaptured + Parsed -> derive
```

  - 规则不写在 Kotlin：包名、Activity 白名单/黑名单、隐私词来自 Dart；内置来源在 `lib/domain/parser/page_rules.dart`，已启用页面适配文件声明的包名与 Activity 一并合并进来，App 启动时通过 `flowledger/capture` 注入并落盘。导入、编辑、删除或按方式启停页面后不热替换，重启应用时重新加载再注入。注入前 Dart 按 `disabledTree` / `disabledOcr` 裁剪来源与 Activity，停用页的独有 Activity 进 `blocked`。守卫只读注入结果，不再维护第二份词表。
  - 包名由内置 `pageSources` 或适配文件配置：每个来源给 Activity 精确名或子串提示，配了阻塞片段的先排除（微信结果页白名单；支付宝首页、消息、聊天）。新增来源可以登记 package 与规则，也可以直接导入一份适配文件。
  - 入口守卫只拒绝：来源/Activity 不在触发范围、可编辑输入框、截断、隐私词、未同意或未注入规则。`支付成功`、金额数字、详情标题、以及「详情页必须紧跟结果页」都不是入口条件。
  - **用户主动提交的截图**（Android 系统分享 `SharedImageCapture`、iOS 分享扩展与快捷指令）走同一条链路：原生只解码、跑本机中文 OCR、按注入的隐私词过滤并做短窗口图片哈希去重，图片不落盘；入队时写 `manual=true`、`entry=share`、`ocr=true`、`imageSha256` 与来源线索（Android 用分享来源包名，iOS 用「记录应用活动」）。这类事件没有前台 Activity，Dart 侧不套用 Activity 白名单；渠道先按线索、再按 `channelKeywords` 从页面文字推断，都推不出才退回 `manualPageSource`（待确认账户）。是不是支付页仍由识别器判断，识别不出只产生 `unrecognized` 诊断。
  - 同一窗口的内容变化归到一次页面停留（visit）：页面文字不变不进队；订单号、时间、付款方式等字段真的多出来时（例如用户点了「展开」），再入队一次带 `enrichment=true` 的补充事件。详情页也参与同一识别入口。
  - 不可见节点（折叠、被遮挡、滚动区外）的文字单独放进 `hidden`，只用于补订单号与时间，不参与金额、方向、对方判断；密码、验证码行在 Kotlin 侧就被剔除。
  - 业务性的「支付失败」「待支付」和页面类型判断全部留给识别器；识别器返回 issues / 空草稿时由业务提交入口记录诊断。
  - 拒绝只写 `capture.page_rejected`（包名、Activity、原因、节点数），不写页面正文：被拒的可能是密码页或别人的聊天页。
  - 页面渲染是异步的：窗口出现与内容变化都读整页，读取本身按窗口合并并有 500 ms 技术限流；是否值得入账由识别器判断。
- 采集回调必须毫秒级返回。在通知回调里跑正则匹配是本项目最容易犯的性能错误；页面读取放在后台协程里，通知与短信回调只做字符串粗筛。

## 3. 核心决策：证据与派生分离

这是全篇最重要的一条，其余设计围着它转。

账本里有两种东西，重放语义完全相反：

| | 证据层（Evidence） | 派生层（View） |
|---|---|---|
| 内容 | 原始捕获、解析结果、用户决定 | 合并后的流水、转账分组、分类、余额、漏笔 |
| 存哪 | `op_log`，只追加 | 不写日志，`derive()` 现算，结果缓存为快照 |
| 何时变 | 新证据到来；解析器升级（追加新版 `Parsed`） | 代码或 `DerivationConfig` 变化；证据变化 |
| 重放 | `fold`，必须 `replay == incremental` | 全量重跑，必须 `derive(同证据) == derive(同证据)` |

```
RawCaptured ──parse──▶ Parsed(v1) ─┐
                          │        ├─fold─▶ Evidence ──derive(config)──▶ LedgerView
Parsed(v2, 升级后) ───────┘        │                                     │
UserDecision（锁定/确认/作废/合并）──┘                                     └─▶ 快照缓存
```

为什么必须分开：

- 如果配对结果写进日志，它按「语义永不改变」就不能被推翻，配对调参等于造一堆覆盖 op，`user_locked` 与覆盖 op 的优先级立刻变成一团。
- 如果配对只在 `apply` 里增量跑，晚到的账单会让早先基于通知的配对结论过时；增量不回访历史，全量重放结果不同——**而这恰好是本产品的主场景（先通知后账单）**。

于是「重算」分成两件不同的事，各有各的触发条件，不需要任何合成 op：

- **解析器升级** = 对历史原文追加新版 `Parsed`，`fold` 取每个 raw 的最高版本 → 证据变了。
- **配对阈值调参** = 换 `DerivationConfig` 重跑 `derive` → 证据不变。

`DerivationConfig` 带 `derivationVersion`，写进快照头；版本不一致时视为缓存失效，重算。

### 3.1 账单类型、统计口径与类目

每笔资金移动按三个维度分类：**类型**（转移 / 收支 / 往来）、**时间**（已发生 / 计划）、**方式**（一次性 / 周期）。已发生的进证据层、动余额；计划只在派生层，不动余额。

- **账单类型**：普通收支、资金流转、投资申赎、收益、校准，以及「垫付 / 应收」。垫付包括外部报销（公司 / 保险 / 个人）与内部需补回的资金流转，两者共用 `Borrow`：原始流出、可多次收回、或结束垫付。
- **统计口径**：账本固定按「经济实质」，两侧对称——垫付原始流出不计消费支出、收回流入只把溢余计收入；借入本金不计收入、还款只把利息计支出（冲本金不进支出）。结束垫付时，未收回部分在结束月份确认损失，不改写原支出月份。跨月退款保留原月支出，并在退款月冲减支出。手动「不计入」只留记录，不进收支统计，也不改变账户余额。账户视图始终是现金流，不提供手动切换。
- **计划层**：计划对象带 `kind`（支出 / 收入 / 转移 / 应收 / 应付），方向由类型推出；周期是方式，叠加在每个格子上。期次时间支持「首日 + 浮动天数」的范围，`due` 之后分出「待确认」（`overdue`），只标记不转往来。转移与归还的本金不进收支合计；归还腿挂欠条，与 `BorrowRepaid` 一起结算，欠条结清后剩余期次派生为已取消。完整口径见 `docs/superpowers/specs/2026-12-11-business-model-refactor-design.md`。
- **往来视图**：待收 / 待还两个页签，都能手动添加。待收按对外垫付、借出与账户间待补回分组，支持批量收回或结束；待还汇总账户欠款（信贷与「他人垫付」账户）、对外借入与账户间待归还，欠条行显示归还计划摘要，可记一笔计划归还或设分期计划；账户间欠条用真实转移腿逐期记补回。手动添加时可选择出账 / 到账账户（借出记支出、借入记收入，再由往来标记把本金排除出个人收支），也可以只记欠条。内部往来两侧成对出现，合并看净资产时抵消。
- **账户类型**：新增「他人垫付」——别人替我先垫着的钱。记支出选它，支出进报表、账户欠款增加；还钱是一笔转到它的资金转移，不计支出，可分多次。该类型不参与账户名关键词推断。
- **消费类目**：支出 / 收入的大类与小类，只回答「钱花在哪」。自动归类顺序为 用户锁 → 商户记忆 → 账单原始分类 → 关键词；旧数据没有类目时保持「未分类」。

派生层给流水标 `advanceRole`（原始支出 / 结算）与 `personalExpenseCents`、`advanceSettledCents`；结束垫付不新增流水，只把未收回金额挂回原始支出。`Borrow` 的 `kind` 区分外部报销、内部垫付与借入，`state` 由收回金额与是否结束派生。



所有写都经过 `LedgerSession`——Application 层唯一的共享可变对象，持有当前证据、当前派生视图和一个串行写队列。

```dart
abstract interface class LedgerSession {
  Future<T> run<T>(Future<T> Function(LedgerTx tx) body);
}

abstract interface class LedgerTx {
  Evidence get evidence;              // 只读视图
  LedgerView get view;                // 当前派生结果
  void append(Op op);                 // 收集，提交时统一写
  Seq get base;                       // 进入时的版本
}
```

规则：

- 变更类用例必须走 `run`，排队执行，同一时刻只有一个写者。
- 提交时校验 `base` 与当前 `Seq` 一致，不一致返回 `AppendRejected`（业务结果，不抛异常），用例可重试一次。
- 一批 op 在**一个事务**里写入 `op_log`，随后重算派生视图并更新快照。
- 解析放在工作 isolate，只做纯计算（字符串 → `TxnDraft`），结果回主 isolate 再写。**状态不跨 isolate。**
- 数据库访问只在主 isolate 的存储适配器里发生。

为什么单独提这件事：至少三条并发路径会真的撞上——采集流写 `Parsed` 的同时用户在导入账单、用户双击、定时任务与手动导入重叠。撞上的后果不是崩溃，是静默重复入账。

## 5. 存储：op_log + 快照，不建投影表

| 表 | 内容 |
|---|---|
| `op_log` | `(device_id, seq)` 主键，op payload（msgpack/json），`op_format_version`，`recorded_at` |
| `snapshot` | 单行：`last_seq`、`evidence_hash`、`derivation_version`、`config_version`、派生视图 payload |

> 2026-12-20 修订：核心读取侧已引入状态投影，见
> `docs/state-projection-architecture.md`。本节保留为旧设计的决策记录；事件日志
> 仍是权威事实，SQLite 投影是可重建的读模型。

- **不建 drift 投影表。** M1/M2 阶段派生字段一定会改（配对规则、`flow_kind`、锁定粒度），投影表的迁移成本是纯负担；而 drift 生成类一旦被当 `LedgerState` 用，drift 类型就会漏出 infra。
- 读路径：内存里的 `LedgerView`。启动时加载快照 → 校验 → 重放 `last_seq` 之后的 op → 派生一次。
- 量级判断：两万笔以内的派生是几十毫秒级。若某次派生超过 300ms，再考虑加 SQL 投影表——到那时再加，不提前。
- 快照是**缓存**，删掉只影响启动速度，不影响数据。

## 6. 重建与重算

启动时按顺序校验，任一不符即重建：

1. `snapshot.last_seq` 与 `op_log` 尾部不一致 → 重放尾部。
2. `derivation_version` / `config_version` 与当前代码不符 → 全量重派生。
3. `evidence_hash` 与 `op_log` 前缀哈希不符 → 证据损坏，拒绝服务并引导从备份恢复。

重建期间：

- 写入仍然只进 `op_log`（证据层），派生视图标记为陈旧。
- UI 显示「正在重算」，只读旧视图并标注；**不接受新的导入**。
- 重建结果以单行 `snapshot` 替换的方式原子生效，不做原地覆盖。
- 重建中途被杀是安全的：快照还是旧的，下次启动重新校验再来一次。

`ReplayParserUseCase`（解析器升级）不另开路径，就是「追加新版 `Parsed` → 触发重派生」。

## 7. 目录结构

单包，不拆 monorepo。

```
lib/
  core/                 # Money、Result、Failure、时间工具（纯）
  domain/
    model/              # Account、Txn、Op、Evidence、LedgerView
    rules/              # dedupe、merge、pairing、classify、gap、mask
    parser/             # csv/notify/sms 解析器；页面适配 JSON 解释器
    fold.dart  derive.dart
  ports/                # §2.2
  application/
    session/            # LedgerSession
    usecases/
    views/              # 读模型 DTO
  infra/
    db/ crypto/ vault/ mail/ capture/ nav/ diag/
  ui/
    pages/ widgets/ state/
  app/                  # 组合根：注入实现、路由、启动校验
android/app/src/main/kotlin/...   # Platform Shell
test/
  domain/ application/ infra/ boundary/
```

## 8. 导入链路

```
用户选文件
  → LedgerSession.run
      → CsvDecoder（infra：编码探测、BOM、跳过前言）
      → BillParser（domain：输出 TxnDraft + List<ParseIssue>）
      → 追加 RawCaptured（CSV 行）+ Parsed + ImportBatchRecorded
      → 提交（单事务）→ 重派生
  → ImportReport{ 新增 / 合并 / 待确认 / 坏行 / 格式未验证 }
```

硬规则：

- **一行都不静默丢弃。** 每行要么成为 `TxnDraft`，要么成为 `ParseIssue`；`ParseIssue` 与 `ImportBatchRecorded` 都落 op，所以「待处理」有持久来源，不靠返回值记忆。
- `ImportReport` 来自提交后的实际结果（`AppendOutcome.appliedOpIds` + 派生统计），不是提交前预估。
- 解析器带 `verified: false` 与列名指纹。列名集合不符时报告「格式已变」，保留原始 CSV，不半途写入。
- 坏行阈值：日常导入按比例（默认 20%，分母为数据行）；**首次历史回填按绝对条数**（默认 20 条）并要求人工确认——一年账单用比例判会一上来就整批被拒。
- 阈值判定是 Domain 的策略，落不落库是 Application 的决定。
- 原始 CSV 在解析成功后保留 7 天，由 `RetentionUseCase` 清理；收件箱索引保留文件名、体积、内容哈希与路径，文件没了也能说清来源。
- 由此定死一条：**CSV 的证据是「解析结果 + 文件哈希」，不留全文**。所以解析器升级对通知/短信是重放原文，对 CSV 是重新导入（文件还在保留期内可直接重放，过期需用户重新导出）。这条写清楚，免得实现者以为 CSV 也能凭空重放。

## 9. 采集链路

```
系统事件 ──Kotlin──▶ 每个来源一个队列（capture/<source>/pending/<ts>-<id>.json）
  ──写盘成功──▶ CaptureQueueListener（进程内）──EventChannel──▶ Dart 唤醒
  ──drain──▶ WatchBatch{watcher, events}
  → LedgerSession.run
      → 追加 RawCaptured（原文 + 来源 + recordedAt）
      → 按该来源的解析器解析 → 追加 Parsed（或 Parsed{issues}）
  → 只 ack 拿到事件的那个来源（本轮文件移到 capture/<source>/processed/）
```

- **端口是拉取加确认，不是内存流。** `NotificationListenerService` 跑在 App 进程里，Flutter engine 可能没起来；流里的事件一死就没。Kotlin 侧只负责落自己的持久表，Dart 拉取、落 op、确认。进程被杀是安全路径，不是边缘情况。
- **落盘成功后再唤醒，不监听文件。** 事件写完临时文件并 rename 到 `pending/` 后，`CaptureStore` 通过进程内 `CaptureQueueListener` 发出信号，`EventChannel('flowledger/capture_events')` 把它交给 Dart；`CaptureRunner` 去抖 150ms 后立即 drain，不再等 20 秒。信号不带正文；没有 Dart 订阅方（engine 未起来）时只落盘不发信号，20 秒定时器与回到前台时的 `poll()` 负责补齐。
- **每个来源独立队列、独立 ack、独立状态。** 通知（`notify`）、短信（`sms`）、支付页面（`page`）各一个 `BillingWatcher`，Kotlin 侧按来源分目录（`capture/notify/`、`capture/sms/`、`capture/page/`）。事件一条一个文件，落在 `pending/`；写盘先写同目录临时文件再 rename，drain 只读完整文件。ack 把本轮 drain 到的文件移到 `processed/`（每来源保留最近 200 条供本机排障），drain 之后新写入的文件不受影响；旧版 `pending.jsonl` / `draining.jsonl` 会在 drain 或查状态时自动迁移，未 ack 的事件继续作为待处理。一个来源 drain 抛错只影响它自己：其他来源照常入库，失败来源不 ack、下一轮重试。
- **页面采集只读节点文本。** 无障碍事件把页面上的可见文字按行拼成 payload，meta 带 `package`、`activity`、`windowId`、`orderId`、`truncated`、`hidden`、`visitId`、`pageKind`、`enrichment`。不保存截图、不读输入框内容（页面上有可编辑控件就直接拒绝）。页面停留期间的内容变化由窗口与时间限流控制，不再按成功词决定是否读取。
- **空树页走设备端 OCR。** 节点数 ≤ 1 的页面（微信 `RemittanceDetailUI`、`luckymoney.*`）文字根本没有进无障碍树；这类页面不再等 6 次「没有成功词」重试，只要 Activity 在 Dart 注入的 `ocrActivities` 里就直接用 `AccessibilityService.takeScreenshotOfWindow` 截当前窗口，在本机跑 ML Kit 中文识别（`PageOcr.kt`），按行框中心点重排成阅读顺序的行，再包成普通页面文本走技术守卫、识别注册表与业务提交入口。图片识别完立即释放、不落盘；同一窗口 3 秒内只截一次，上一次没返回就跳过。`capture.page_ocr` 只记 `ok` / `used` / `lines` / `chars` / `visitId`。
- **页面补充证据不生成流水。** `enrichment=true` 的 Parsed 产出 `enrichmentOnly` 草稿，派生时按 `visitId`、同单号或「金额 + 方向 + 渠道 + 10 分钟窗」找唯一目标，只补订单号、显式时间、更具体的账户/对方/说明；找不到或有歧义就不动。展开后的同一页、从结果页点进的详情页都走这条路。
- **一轮结束按来源记数。** `CaptureReport.perSource` 给出每个来源本轮 drain 到的事件数（没事件的来源也在，值为 0，用来区分「这个来源没跑」和「跑了但没有事件」）；`capture.watcher_drained` 按来源记 `received` / `stored` / `skipped`。
- **新增流水提醒。** `CaptureReport.newTxns` 用本轮前后的派生视图差集判断，只有真的多出流水才发一条系统通知；已经入过账、合并进已有流水的事件不提醒。通知只报条数，不带金额、商户与账户，锁屏按 PRIVATE 隐藏正文。Android 13+ 需要 `POST_NOTIFICATIONS`，设置页提供开启与系统设置入口；手动导入与手动补记属前台操作，不提醒。微信转账另发一条「已发起 / 已确认」通知：本轮派生视图里新出现的 initiated、confirmed 转账各发一次，切换状态时覆盖同一条系统通知；正文带对方与金额（便于辨认是哪笔），缺出账账户时追加提示。
- **诊断事件名**：`capture.watcher_drained`、`capture.watcher_failed`（`phase` 为 `drain` 或 `parse`，带来源、错误与堆栈）、`capture.page_rejected`（Kotlin 侧拒绝页面时只记包名 / Activity / 原因 / 节点数）、`capture.page_ocr`（空树页截图 OCR 的结果：`ok` / `used` / `lines` / `chars` / `visitId`）、`keepalive.open_failed`（系统设置入口全部打不开）。唤醒链路另有 `capture.signal_listener_attached` / `capture.signal_listener_detached`（Kotlin）、`capture.signalled` 与 `capture.signal_failed`（Dart）；旧队列迁移记 `capture.legacy_migrated`。解析抛异常时事件仍照常入库并挂 `ParseIssue`，同时记一条 `capture.watcher_failed`。
- **未解析的 `RawCaptured` 是一等状态。** 它会在派生结果的「待处理」里列出（`PendingKind.unparsedRaw`），不会因为一次后台失败就静默消失；启动时自动重试解析尚未接入（见 §17）。
- 原始文本原样保存（含空格、引号），因为解析器会升级，而通知不会再发一次；但受 §10 的保留策略约束。
- 三个来源共用同一套入库与出错策略，区别只在来源、队列与解析器；队列与 ack 是按来源分开的，来源之间没有优先级。
- 采集可关闭。关闭后账本仍可用，只是校准频率变高。
- **OCR 只作为空树页的替补通道。** 覆盖面限于注入侧登记的 Activity：内置来源在 `page_rules.dart` 的 `ocrActivityHints` 里登记（微信转账、红包）；适配文件用 `match.ocrActivityContains` 声明，并注入到 `ocrGated`——OCR 结果只过技术守卫，语义判断交给识别器。识别结果仍是纯文本行，解析链路与无障碍文本完全相同。OCR 会误字（实测「已收款」读成「你己收款」、「余额」读成「余額」），所以微信转账页面不再由适配文件决定状态，而是先走 `parseWechatTransferPage` 的状态机分支（见下一条）；未重放的历史 raw 仍可回退 `wechat_transfer_out.json`，昵称用受限的行正则提取。未领取的「待你收款」页没有 `收款时间` 行，由状态机直接跳过，不会被误记成收入。
- **微信转账走独立状态机。** `com.tencent.mm` 且 Activity 含 `.remittance.` 的页面先经过 `parseWechatTransferPage`：出账/终态页产出 `WechatTransferEvent` 证据（状态、转账时间、金额、账户、对方），退还/过期/待收款等对方转入页返回 skip 并写 0 drafts 的 `Parsed`；已确认的对方转入由这条线直接生成收入草稿（账户零钱，时间取两条时间里较晚的收款时间，不再委托 `wechat_transfer_in.json`）。微信转账终态通知先经过 `parseWechatTransferNotify`（`[转账] 已被接收` 也是 confirmed），只产出 `confirmed / refunded / expired` 观察，不生成流水。三个桶（待确认、对方已收款、已退还/过期）与退款反向腿由派生层 `resolveWechatTransfers` 实时计算，不新增转账相关 `PendingKind`；匹配不唯一时留在桶里等用户指认或忽略；支付成功页的观察时刻只是占位（`timeInferred`），对方收款/退还页带来真实转账时间后按金额 + 1 分钟窗校正成同一笔。显式重放历史转账只在设置页手动触发；按适配版本自动重放旧 Parsed 时会跳过微信转账 raw，避免把历史转出覆盖成 0 drafts。状态词漏读且页面已是账单详情时按 skip 处理，不凭「有转账时间」冒充发起页。微信支付成功页共用 `UIPageFragmentActivity`：在最近一次 `.remittance.` 页面后 2 分钟内允许 OCR，只认「待 XX 收款 / 待 XX 确认收款」的转账结果；该页没有转账时间，先用观察时刻进入待确认桶，详情页带真实转账时间到达后按「对方 + 金额 + 10 分钟窗」校正为同一条。

## 10. 隐私与原文保留

这是唯一可能造成真实伤害的地方，必须在入口而不是事后处理。

- **同意前置与原生门禁**：首次启动先过隐私政策与敏感个人信息单独同意；同意、撤回与页面能力开关写入 `support/privacy_consent.json`。通知监听、短信接收、无障碍服务与悬浮球在读取内容前检查 `PrivacyGate`，未同意不读、不入队；Android 的页面节点读取与截图 OCR 还要各自的开关。iOS 截屏分享和相册导入都是用户主动触发，只检查整体同意，写入标记时把两个原生能力位镜像成同意状态。Android 从系统分享面板送进来的支付截图属于同一类：只检查整体同意，`pageRead` / `pageOcr` 两个开关只管后台无障碍采集（含空树页截屏），关掉它们不影响用户主动分享的截图识别。
- **页面能力默认关闭**：无障碍服务只是系统授权，不等同于同意读屏。`readPageEnabled` 与 `pageOcrEnabled` 默认 false，分别在权限引导和「设置 → 高级 → 无障碍识别管理」逐项打开；关闭读节点会同时关闭 OCR。管理页还可以按应用或按页面细分停用，不改变这两个总开关的默认关闭语义。
- **传输层过滤在 Kotlin 侧**：通知只放行微信 / 支付宝的支付类通知，短信只放行疑似银行通知，页面只放行支付结果页（§2.6）。规则写在 Kotlin 代码里，不是用户可编辑的配置；没命中的事件只记脱敏元数据，不保存正文。
- **入库前脱敏**（Domain 纯函数，可测）：验证码、完整卡号、身份证号。原文命中即遮蔽，`raw_event` 不留明文。
- **保留期**：`raw_event` 原文默认 30 天（覆盖解析器升级窗口），到期只留哈希与解析结果；账单附件在解析成功后 7 天清理（见 §8）。`RetentionUseCase` 在每次启动、解析器重放与归档密码恢复之后执行：先追加 `RawPurged` 墓碑让折叠结果立即脱敏，再在写入锁内重写 `op_log`，把 `RawCaptured` 的正文与元数据替换成原文字节数的 SHA-256。重写保持 op 数量与批次边界不变，折叠、重放与诊断不依赖已清理的正文；`ReplayParsedUseCase` 与微信转账重放会跳过已清理的 raw。
- **支付页面原文与通知、短信同一条保留线**：页面可见文本以 `RawCaptured.payload` 入账，不可见节点文本放在 `meta.hidden`，同样默认 30 天，到期只留哈希与解析结果；页面事件不单开一种保留策略。`meta.hidden` 只用于补订单号与时间，诊断日志不记录它。
- **被拒页面只留元数据**：密码页、历史列表页、聊天页等在 `PageGate` 就被挡住，只写 `capture.page_rejected`（包名、Activity、原因、节点数），**不写页面正文**；这条元数据随 `capture.log` 进诊断导出，正文不会。
- **诊断日志不含通知/短信正文**：`NotificationWatcher` 与 `SmsWatcher` 只记长度、关键词、是否含金额与脱敏发送方；导出诊断前界面会告知可能包含页面文字样本。
- **页面 OCR 不留像素**：截图只活在识别过程里，不写文件、不进诊断包；诊断只记成功与否、行数与字符数。识别出的行文本与无障碍节点文本同一条保留线（`RawCaptured.payload`，默认 30 天），入库前同样过验证码 / 卡号脱敏。
- **凭据不进账本**：IMAP 密码、账单压缩包密码只存 `SecureStore`，不写 `op_log`，不进快照。
- **保活确认只在本机**：自启动与最近任务锁定的「已确认时间」存在系统偏好设置里，不进账本、不进备份。
- **导出与删除**：用户可导出全量（含证据），可一键清空；两个操作都必须明确告知后果。

## 11. 错误模型

| 类别 | 处理 |
|---|---|
| 用户输入问题（文件坏了、列名不符、密码错） | 返回 `Failure`，界面可读 |
| 单行解析失败 | 记 `ParseIssue` op，继续处理其余行 |
| 整批不可信（坏行超阈值） | 不写本批数据，但写 `ImportBatchRecorded{rejected}`，让「被拒」这件事在账本里有痕迹 |
| 版本冲突（并发写） | `AppendRejected`，用例重试一次后提示 |
| 外部依赖失败（网盘、IMAP、权限被回收） | 局部降级，界面给原因与修复入口；`WatcherStatus` 与 `DeviceHealthStatus` 负责说清「为什么不工作」 |
| 证据损坏（哈希不符、op 无法解释） | 抛异常并停止写入，引导从备份恢复 |

最后一行是硬要求：**账本宁可拒绝服务，也不能悄悄写错。**

## 12. 测试策略

- **Domain**：解析器 fixture（含格式不匹配的反向用例）；配对（真实链路 + 误配反例）；折叠 `replay == incremental`（随机 op 序列属性测试）；派生 `增量维护 == 全量重跑`（若做增量优化）。
- **Application**：Fake 端口；验证事务边界、幂等（同账单导入两次不重复）、版本冲突重试、坏行阈值。
- **Infrastructure**：DB 迁移、WebDAV/IMAP 对本地 fake、加解密往返、快照恢复。
- **Boundary**：守卫测试扫四层 import——`domain`/`ports` 禁一切外部；`application` 禁 `infra`、`ui`；`ui` 禁 `infra`、`domain/rules`；`infra` 之外禁止出现 platform channel 调用。**最可能退化的两条边是 `ui → infra` 和 `application → infra`**，只扫 domain 等于没扫。
- **UI**：只测关键路径，不做像素级。

## 13. 扩展点

| 要加的东西 | 只改这里 |
|---|---|
| 新数据源（云闪付、券商对账单） | 新 `BillingWatcher` 实现 + 新解析器 + 注册；不改 `CaptureEventsUseCase` |
| 新账单格式变体 | 新解析器（规则写代码里），fixture 补齐 |
| iOS 端 | 新 UI + `BillingWatcher` 桩（`UnsupportedBillingWatcher`，`status()` 返回不支持）+ 组合根换实现；数据来源与用户引导的细化方案见 `docs/ios-adaptation-plan.md` |
| 小程序端 | 新 UI + `RemoteVault` 换成 HTTP 实现（服务端只存密文） |
| 新同步方式 | 新 `RemoteVault` 实现 |

判据：要改 Domain 去适配平台，说明边界漏了。

**iOS 的派生归属现在就定（方案 A）**：只有一台「权威设备」（Android）做派生，其他端同步派生结果 + 自己的用户决定 op（手动补记作为 op 上行）。快照带 `derivationVersion`，与设备当前配置不一致时显式报错并重算，不静默合并。理由是 B 方案（各端都能派生）要求全网配置版本严格一致，恢复时会变成一类难查的数据问题，而单用户场景不需要。

## 14. 版本与兼容

- `schemaVersion`：SQLite 迁移。
- `opFormatVersion`：op 结构版本，只增不改语义。
- `parserVersion`：写进每条 `Parsed`，`fold` 取每个 raw 的最高版本。
- `derivationVersion` / `configVersion`：写进快照头，不一致即重算。
- 备份文件带全部版本号，恢复前校验。

**备份与恢复的语义定死**：备份 = 全量 `op_log` + 末尾快照；恢复 = **替换**本地数据，不做合并。合并留到第二端接入时再设计。

## 15. 业务规则里容易被忽略的几条

- **op 全序**：`(recordedAt, deviceId, seq)`。单设备时即 `seq`。`IdGen` 用时间有序 id，省掉一次排序讨论。
- **跨月归属**：按 `occurredAt` 的本地时区归月；补录流水归发生月，报表标注「补录」。这是用户最容易当场质疑的口径，先定死。
- **短信没有年份**：`MM-DD HH:mm`，解析时用 `RawCaptured.recordedAt` 推断年份（若推得的日期晚于 `recordedAt` 则回退一年）。所以 `recordedAt` 是 op 的必备字段，不是可选。
- **`transfer_group` 不变量**：组内至少两条、方向相反、金额相等、时间差在窗内。不满足的组降级为独立流水并标记，否则两条同额流水被误合成一组会破坏两端收支。
- **资金转移的收支口径**：转账两端在流水行分别显示为支出与收入（用户标记的转出 / 转入优先，导入方向与声明相反时按声明摆正这条腿）。账本合计（当日、当月、筛选汇总）不计资金转移；只在账户详情里按方向计入该账户自己的收支合计。账户串联经过的中间腿只作路径证据。没有对侧证据、未成组的转账流水同样不计。理财申赎与余额校准不计收支。
- **作废与退款**：账单里的「已退款 / 交易关闭」是证据，不是过滤条件。原笔保留，状态按账单更新，退款本身作为一条流水进账；派生层负责让二者抵消。
- **合并只看匹配键，不看来源。** 通知、短信、页面、账单互为证据，来源并列，没有谁更权威，Domain 里没有来源优先级。强键：同一 `externalId` 必定同一组，不受时间窗限制；同一单号的成员账户、金额或方向不一致时整组标「待确认」。弱键：同账户、同金额、同方向，且与组内最早一条的时间差在合并窗内。组里出现同一个非空单号两次且账户、金额、方向一致，就是同一笔被读了两遍（结果页重复读取、服务重绑后重报），合并为一笔；没有共享单号的组里同一来源出现两次，说明是两笔真实的同额交易，不自动合并，产出「疑似同一笔」待确认项。账单同一行拆出的转账两条腿（同 `rawId`、同单号、方向相反）原样保留但不报待确认；支付宝主账单与小荷包明细用同一个单号各记一侧（同额、方向相反、账户不同）也属于转账两条腿，同样不报待确认，并按单号直接成组为转账。
- **显式交易时间是紧键，通知到达时间不是。** 两边都有 `timeExplicit` 时，`occurredAt` 差超过 1 秒视为两笔，不再用宽合并窗；通知没有交易时间（`timeExplicit=false`），仍按宽窗口加金额、账户、对方兜底。补充证据的弱匹配同此口径。
- **字段冲突看显式程度，不按来源挑。** 合并组里的时间、商户、描述取「显式给出」的那个（页面或账单里写明的字段）；两条都显式且商户不同，就不合并、标「疑似同一笔」。
- **跨单号自动合并只有「账单 + 小荷包明细」和「平台订单 + 支付渠道账单」这两组**：支付宝主账单与它的小荷包明细会用不同单号记录同一笔；京东/美团订单与微信/支付宝账单也会用不同单号记录同一次付款。这两组仍要求同账户、同额、同向、在合并窗内，只是允许单号不同。其他来源组合单号不同就各自成组。历史京东流水由旧解析器写成 `leg` 层、接不上支付路径时，也靠这条规则合并。
- **账户合并**：未注册队列里必然出现「工商银行储蓄卡(1234)」与「工行(1234)」是同一张卡。卡号尾号的空格与全/半角括号在派生层归一。未注册账户可以「暂时忽略」，只影响列表展示。`AccountMerged(from, into)` 是证据；派生层做 id 重映射，`user_locked` 跟随逻辑实体而非物理 id，合并后锁不丢。
- **账户删除只隐藏账户，不删流水**：`AccountDeleted` 把账户标记为已删除并从账户列表隐藏，相关流水保留、账户名仍用于展示，收支统计照常计算。派生层按证据顺序处理，删除之后同名账户再次注册会被新的 `AccountClaimed` 复活。
- **未注册账户默认不计入资产**，注册时要求确认期初余额（可为 0），避免总资产在注册前后跳变。
- **报表口径**：总资产包含未删除的资金 / 投资账户余额、信用账户溢缴款和应收预计可收回金额；总负债包含信用账户欠款与对外借入；净资产 = 总资产 − 总负债。未登记账户仍显示提示，但不再从净资产中排除。理财余额目前是「校准额 + 之后的流水（含收益）」的成本口径，不是市值。期初余额带时刻，注册之前的流水已在期初里，不重复计入。完整约定见 [accounting-model.md](accounting-model.md)。
- **临时挪用是双边欠条，不是流水**：`borrowed.from` 记待收回（+），`borrowed.to` 记待归还（−），同一笔两侧合计为零；`borrowRepaid` 两侧同步消减。它只进 `decisions`，不动余额、资产与收支。对外借入用 `AdvanceKind.debt`，`from` 为空、`to` 是到账账户；借出 / 借入若指定账户，另补一条 `excluded` 流水让余额跟着变。提醒规则固定为到期前 3 天、当天、逾期每日，结清即停；账户合并后两侧都跟随新账户。
- **待确认转账已扣款，仍算支出与余额**：微信转账发起后状态为 `pending`，`isEffective` 为真，计入支出合计与账户余额；只在流水行多一个「待对方确认」标记。对方确认后改 `ok`，不产生第二条流水。
- **退款必须成对，否则余额少一笔**：退款行与原笔通过 `RefundLink` 关联并在流水页折叠，两条余额方向相反。原购买保留在原发生期间，退款腿在退款期间作为负支出；不能因为后续退款删除历史期间的消费或现金流事实。
- **支付成功页没有转账时间**：微信转账成功页只写「待 XX 确认收款」，没有转账时间。先用观察时刻创建待确认转账（`timeInferred`），详情页读到真实转账时间后按对方、金额与 10 分钟窗校正；发现不到详情页时，单笔待确认仍可被收款/退还通知匹配。
- **没有过期证据不改状态**：只有收到页面或通知的过期事件，才按「转账时间 + 24 小时 ± 30 秒」匹配并标记；超过 24 小时不会自动推定过期，避免把已收款但漏通知的转账误标为退还。
- **页面与通知的重复终态只应用一次**：同一笔转账同时被页面和通知确认/退还时，后到的同终态事件视为重复证据消费；页面按转账时间匹配成功后，会消费桶里更早的同终态无身份通知。未匹配通知不会因为等待桶变小而改配另一笔。
- **微信转账的三个桶是派生视图**：待确认、对方已收款、已退还/过期都由 `resolveWechatTransfers` 每次派生实时计算，匹配成功即消费事件，桶不持久化，也不新增 op 或转账相关 `PendingKind`。

## 16. 明确不做的事

- 不拆 monorepo / melos：边界用 lint + 守卫测试守。
- 不把 SQL 投影作为权威事实；核心读模型已引入可重建的 SQLite 状态投影，见 `docs/state-projection-architecture.md`。
- 不做通用解析配置引擎：第二个格式变体出现之前，抽象是纯成本。规则写在代码里，列名集中在每解析器顶部的一处常量。
- 不做 `readOpsSince` / 增量同步游标：一期备份是整包，没有调用方。
- 不做事件总线：用例直接返回值。
- 不做通用规则引擎：配置化到「阈值 + 关键词表」为止。
- 不做 CRDT。

## 17. 启动顺序（组合根）

当前实现（`lib/app/bootstrap.dart`）：

1. 打开仓储，`LedgerSession.load()` 重放 `op_log` 并派生视图（§6 的启动校验：快照与证据哈希校验尚未接入，目前每次启动全量重放）。
2. 装配端口实现：`FileDiagnostics`、`FileStore`、IMAP 收信、`FlutterSecureStore`、`DeviceBridge`（Android 走通道，其他平台用 `UnsupportedDeviceBridge`）。
3. 注册采集来源：`notify`、`sms`、`page` 各一个 `BillingWatcher`，装进 `WatcherRegistry`，再交给 `CaptureEventsUseCase` 与 `CaptureRunner`。通知监听、短信广播与无障碍服务由系统拉起，通道上的 `start()` / `stop()` 只是显式开关。
4. 首页出现时 `CaptureRunner.start()` 订阅落盘信号并立即补一次 drain；之后每次事件写入 `pending/` 都会唤醒一轮，20 秒定时器只作兜底（停留在设置页时从后台切回来也会立即补一次）。设置页按来源读 `WatcherStatus`：每个来源一行，已开启只显示状态图标，缺权限时给「去开启」并写清是哪个系统设置，同时显示待写入条数；页面来源的权限就是无障碍服务是否启用，不静默失败。
5. 保活卡另行读 `DeviceHealthStatus`：无障碍与电池优化直接读系统状态；自启动与最近任务锁定只能记用户确认的时间（`openAutoStartSettings` 逐个尝试厂商入口，`keepalive.open_failed` 记录全部失败）。
6. 尚未接入：未解析 `RawCaptured` 的自动重试解析、`Scheduler`（收信 / 漏笔检测 / 提醒）。未解析记录目前以「待处理」显示在派生结果里。

调试包（`kDebugMode`）在首页提供「重新处理流水」：重新读全部 op、重新 fold 与 derive，规则调整后不必重启就能让历史流水按新规则重算。设置页的「重新解析历史微信转账」与「本地数据」同样只在 debug 包显示，release 包只保留自动记账、页面适配、数据管理与一句隐私说明。

## 18. 评审关注点

1. `LedgerView` 一次全量派生 vs 增量维护：一期先全量，够快；加增量必须先有等价的属性测试。
2. `LedgerSession` 是唯一共享可变对象，这是对「用例不共享可变状态」的明确例外——写在文档里，比让人偷偷共享好。
3. `user_locked` 字段级而非整条记录级；且跟随逻辑实体，合并后要重映射（§15）。

## 19. v1 评审处置

| 评审意见 | 处置 |
|---|---|
| 证据与派生混在一起（P0-1） | **采纳**，§3 重写为两层，`Op` 只装证据，派生不写日志 |
| 无单写者、幂等无机制（P0-2） | **采纳**，§4 `LedgerSession` + 版本前置 |
| 「可重建」无组件、无崩溃恢复（P0-3） | **采纳**，§6 启动校验 + 单行快照原子替换 |
| 缺作废/退款/删除/账户合并（P0-4） | **采纳**，§15 补四类证据与不变量 |
| op 无全序、快照无水位（P0-5） | **采纳**，§5/§14/§15 |
| 读侧无端口、守卫测试只扫一半（P1-6） | **采纳**，`LedgerQueries` + 四层守卫 |
| `append` 返回 void、报告与坏行无处落地（P1-7） | **采纳**，`AppendOutcome` + `ImportBatchRecorded` |
| 缺凭据、能力状态、定时器、备份列举端口（P1-8） | **采纳**，§2.2 补齐 |
| `CaptureSource` 应为拉取-确认（P1-9） | **采纳**，§9 |
| iOS「只换 UI」与手动补记冲突（P1-10） | **采纳方案 A**，§13 |
| 原文留存无边界（P1-11） | **采纳**，§10；「Kotlin 不做判断」收敛为「不做语义判断，允许按配置做传输层过滤」 |
| 投影表一期不值得（P2-12） | **采纳**，§5 改为 op_log + 快照 |
| 砍 `readOpsSince`、解析配置引擎、`Navigator2External` 布尔返回（P2-13） | **采纳**，§16 / §2.2 |
| 短信年份、CSV 回收、孤儿组、待认领默认值、跨月归属（P2-14） | **采纳**，§15 |

**未采纳**：无。评审的四条 P0 都是开工前必须定的，其余为成本可控的补强。
