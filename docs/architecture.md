# 流水账本 · 架构设计

- 日期：2026-11-06
- 状态：待评审
- 配套文档：`docs/superpowers/specs/2026-11-06-auto-billing-design.md`（讲做什么、为什么；本文讲怎么组织代码）

---

## 1. 架构目标

这套分层要同时满足四件事，后面每条规则都是为了它们：

1. **核心逻辑能被无痛验证。** 配对、合并、解析是这个产品的全部风险所在，必须能在不启动模拟器、不接数据库的情况下单测。
2. **平台可替换。** 一期只有 Android，iOS 与小程序延后。延后不等于将来重构，所以平台能力（通知、短信、邮件、网盘）全部藏在接口后面，域名核心不认识 Android。
3. **数据可追溯。** 每一笔流水都要能回答「你凭什么认为有这笔钱」。所以原始证据与用户决定都是源数据，账本是源数据的投影。
4. **单人可维护。** 不拆 monorepo、不引框架、不做用不上的抽象。边界靠 lint 和一个守卫测试守住，而不是靠目录纪律的口头约定。

## 2. 分层

```
┌──────────────────────────────────────────────────────────┐
│  Platform Shell（Kotlin：通知、短信、无障碍、前台服务）      │  只搬运字节
├──────────────────────────────────────────────────────────┤
│  Presentation（Flutter Widget / 页面状态）                 │  只调 Use Case
├──────────────────────────────────────────────────────────┤
│  Application（用例编排：导入、采集入库、校准、备份、恢复）    │  事务边界在这层
├──────────────────────────────────────────────────────────┤
│  Domain（实体、规则、解析器、投影器）                        │  纯 Dart，无 IO
├──────────────────────────────────────────────────────────┤
│  Ports（仓储与外部能力接口）                                │  只声明，不实现
├──────────────────────────────────────────────────────────┤
│  Infrastructure（SQLite、IMAP、WebDAV、Crypto、Channel）   │  实现 Ports
└──────────────────────────────────────────────────────────┘
```

依赖方向只有一个：**外层依赖内层，内层不知道外层存在**。Domain 对 Presentation、Infrastructure、Flutter、Android 一无所知。

### 2.1 Domain（核心域）

放什么：

- 实体与值对象：`Account`、`Txn`、`TransferGroup`、`Money`（整数分）、`TxnSource`、`FlowKind`。
- 规则（纯函数，无状态）：去重指纹、多来源合并、转账与理财配对、理财流水分类、漏笔检测。
- 解析器：CSV / 通知 / 短信 → `TxnDraft`。解析器只依赖字符串与配置，不碰文件与网络。
- 投影器：`LedgerState apply(LedgerState, Op)`，以及 `LedgerState replay(List<Op>)`。

禁止：

- `import 'package:flutter/*'`、`drift`、`http`、`dart:io`、任何插件。
- 读时钟、取随机数、写日志——时间与 ID 必须从外部注入，否则规则不可复现。
- 抛异常表达业务结果。解析问题、配对不确定都是**数据**，不是异常。

### 2.2 Ports（端口）

只有接口，没有实现，没有逻辑。所有与外界打交道的能力都在这里声明一次：

```dart
abstract interface class Clock { DateTime now(); }
abstract interface class IdGen { String newId(); }

/// 源数据的唯一写入方：追加 op 并原子更新投影。
abstract interface class LedgerStore {
  Future<void> append(List<Op> ops);          // 单事务：op_log + 投影
  Future<List<Op>> readOpsSince(OpCursor c);
  Future<LedgerSnapshot> loadSnapshot();
}

abstract interface class CaptureSource {      // 通知 / 短信 / 邮件
  Stream<RawEvent> events();
  Future<void> start();
  Future<void> stop();
}

abstract interface class RemoteVault {        // 备份：WebDAV 或文件
  Future<void> put(String key, List<int> encryptedBytes);
  Future<List<int>?> get(String key);
}

abstract interface class CryptoBox {          // 口令派生 + 加解密
  Future<KeyHandle> deriveKey(String passphrase, List<int> salt);
  Future<List<int>> seal(KeyHandle key, List<int> plain);
  Future<List<int>> open(KeyHandle key, List<int> sealed);
}

abstract interface class Navigator2External { // 跳转到微信/支付宝导出页
  Future<JumpResult> openBillExportPage(BillChannel channel);
}
```

`Navigator2External` 一期只有 Android 实现，iOS 给一个返回「不支持」的桩。这是刻意的：**能力缺失要显式表达，不要用 `try/catch` 吞掉。**

### 2.3 Application（应用层）

放什么：一个用例一个类，负责编排、事务边界、权限与副作用顺序。

- `ImportBillUseCase`：解码 → 解析 → 去重 → 合并 → 配对 → 一次性写 op → 返回 `ImportReport`。
- `IngestCaptureUseCase`：原始事件 → 追加 `RawCaptured` op → 异步解析 → 追加 `Parsed` op。
- `ConfirmTransferUseCase` / `CorrectFieldUseCase`：写用户决定，置 `user_locked`。
- `ReconcileUseCase`：算疑似漏笔、与账单做差异。
- `ReplayParserUseCase`：解析器升级后对历史原文重放，产出建议。
- `BackupUseCase` / `RestoreUseCase`：快照加密上传、换机拉回。
- `ClaimAccountUseCase`：认领待认领账户。

规则：

- 用例是**唯一的事务边界**。一个用例内的多条 op 一次提交，要么全成要么全不成。
- 用例不写 UI 文案，只返回结构化结果；文案归 Presentation。
- 用例之间不互相调用，共享逻辑下沉到 Domain 或私有协作对象。

### 2.4 Infrastructure（适配器）

- `db/`：drift schema、迁移、`LedgerStore` 实现、投影表。
- `crypto/`：Argon2id 派生、AES-GCM 封装。
- `vault/`：WebDAV 最小客户端（PROPFIND/PUT/GET）、本地文件实现。
- `mail/`：IMAP 最小子集（登录、按条件收信、取附件）、zip 解密。
- `capture/`：platform channel 桥，把 Kotlin 推上来的通知/短信包装成 `RawEvent`。
- `nav/`：无障碍导航的 channel 调用。

规则：**这里可以脏，但不能有业务判断。** 能问「这笔算不算收入」的代码一律不许出现在 Infrastructure。

### 2.5 Presentation（表现层）

- 页面 + 状态管理，只调 Use Case，不碰 Repository、不碰 DB、不做金额运算。
- 三个必须显式呈现的东西：来源标记（账单 / 通知 / 短信 / 手动）、推断标记（自动配对 vs 待确认）、口径提示（理财是净投入，不是余额）。
- 展示层不缓存业务状态，页面重建后从用例读回。

### 2.6 Platform Shell（Kotlin）

- 只做三件事：接收系统事件、把原始文本推给 Dart、返回结果。
- **不做任何解析、不做任何判断、不认识「收入」「转账」这些概念。**
- 采集回调必须毫秒级返回：落本地队列即返回，解析在 Dart 侧异步进行。通知回调里做正则匹配是本项目最容易犯的性能错误。

## 3. 目录结构

单包，不拆 monorepo。分层靠目录 + lint + 守卫测试。

```
lib/
  core/                 # Money、Result、Failure、时间工具（纯）
  domain/
    model/              # Account、Txn、TransferGroup、Op
    rules/              # dedupe、merge、pairing、classify、gap
    parser/             # csv/notify/sms 解析器 + ParserConfig
    projector/          # apply / replay
  ports/                # §2.2 的接口
  application/
    usecases/
    services/           # 协作对象，不跨用例共享可变状态
  infra/
    db/ crypto/ vault/ mail/ capture/ nav/
  ui/
    pages/ widgets/ state/
  app/                  # 组合根：注入实现、路由、启动恢复
android/app/src/main/kotlin/...   # Platform Shell
test/
  domain/ application/ infra/ boundary/
```

## 4. 真源与投影

这是全局最重要的约束，其余设计都围着它转。

**写模型 = `op_log`（只追加）。读模型 = 投影表（可重建）。**

```
RawCaptured ──parse──▶ Parsed(suggestion) ──merge/pair──▶ Txn / TransferGroup 投影
                                    ▲
UserConfirmed / FieldSet ───────────┘（置 user_locked，之后不可被覆盖）
```

- `Op` 一旦写入，语义永不改变。要改语义就新增 op 类型，由投影器解释，历史 op 不动。
- 投影是 `apply(state, op)` 的折叠。因此 `replay(全部 ops)` 与 `增量 apply` 必须得到同一个状态——这条用属性测试守住，它是整个数据可信度的地基。
- 用户决定优先于解析器建议。解析器重放、新账单导入、配对算法调参，都不能改 `user_locked` 字段。
- 快照是投影的序列化缓存，**不是真源**。删掉快照只会更慢，不会丢数据。

## 5. 一次导入的完整链路

```
用户选文件
  → ImportBillUseCase
      → CsvDecoder（infra：编码探测、BOM、跳过前言）
      → BillParser（domain：配置驱动，输出 TxnDraft + List<ParseIssue>）
      → Dedupe（domain：对投影做指纹匹配）
      → Merge（domain：与已捕获的通知合并）
      → Pairing（domain：转账与理财候选）
      → LedgerStore.append(ops)   ← 唯一写入口，单事务
  → ImportReport{ 新增 / 合并 / 待确认 / 坏行 / 格式未验证 }
```

硬规则：

- **一行都不能静默丢弃。** 每行要么成为 `TxnDraft`，要么成为 `ParseIssue`，并在报告里可见。
- 解析器有 `verified` 与「列名指纹」。列名集合不符时报告「格式已变」，保留原始 CSV 路径，不半途写入。
- 坏行超过阈值（默认 20%）时整批回滚，避免用一份错账单污染账本。

## 6. 采集链路

```
系统事件 ──Kotlin──▶ 本地队列 ──channel──▶ RawEvent(原始文本)
  → IngestCaptureUseCase
      → append(RawCaptured)      立即返回，UI 无感
      → 后台解析 → append(Parsed)  解析失败也落一条 ParseIssue op
```

- 原始文本必须原样保存（含空格、标点、包裹的引号），因为解析器会升级，而通知不会再发一次。
- 通知、短信、邮件三种来源共用一条管道，区别只在 `RawEvent.kind` 与对应解析器。
- 采集层可被关闭。关闭后账本仍然可用，只是校准频率变高——这是产品允诺的降级路径。

## 7. 依赖注入与组合根

- 全部依赖在 `app/` 里一次性装配：`LedgerStore`、`CryptoBox`、`RemoteVault`、`CaptureSource`、`Clock`、`IdGen`。
- 面向接口取用，页面拿不到具体实现类型。
- 测试用手写 Fake，不引 mock 框架：Fake 能让「重复导入幂等」这类性质被直接断言。
- 不使用全局单例。`Clock`/`IdGen` 注入是可复现测试的前提。

## 8. 错误模型

| 类别 | 处理 |
|---|---|
| 用户输入问题（文件坏了、列名不符、密码错） | 返回 `Failure`，界面可读，不抛异常 |
| 单行解析失败 | 记 `ParseIssue`，继续处理其余行 |
| 整批不可信（坏行超阈值、格式未验证且清空字段） | 整批回滚，保留原始文件供回溯 |
| 外部依赖失败（网盘未配置、IMAP 掉线、权限被回收） | 功能局部降级，界面给出明确原因与修复入口 |
| 不变量被破坏（投影对不上、op 无法解释） | 抛异常并停止写入，宁可停摆也不写脏数据 |

最后一行是硬要求：**账本宁可拒绝服务，也不能悄悄写错。**

## 9. 测试策略（按层）

- **Domain**：纯单测；重点三组——解析器（fixture 驱动，含格式不匹配的反向用例）、配对（真实链路 + 误配反例）、投影（`replay == incremental` 属性测试，随机 op 序列）。
- **Application**：Fake 端口，验证事务边界、幂等（同一份账单导入两次不产生重复）、回滚。
- **Infrastructure**：DB 迁移从空库到最新版；WebDAV/IMAP 对本地 fake server；加密往返。
- **Boundary**：一个守卫测试扫描 `lib/domain` 与 `lib/ports` 的 import，出现 flutter/drift/http/dart:io 即失败。这条测试比任何文档都有效。
- **UI**：只测关键路径（流水列表标记、认领队列、校准入口），不做像素级。

## 10. 扩展点

| 要加的东西 | 只改这里 |
|---|---|
| 新数据源（如云闪付、券商对账单） | 新 `CaptureSource` 实现 + 新 `ParserConfig` + 注册 |
| 新账单格式变体 | `ParserConfig`（列名、编码、偏移、状态白名单），必要时一个小解析器 |
| iOS 端 | 新 UI + `CaptureSource` 桩（返回空流）+ 组合根换实现；domain/application 不动 |
| 小程序端 | 新 UI + `RemoteVault` 换成 HTTP 服务实现（服务端只存密文）；domain 不动 |
| 新同步方式 | 新 `RemoteVault` 实现 |
| 新增一个配对规则 | `domain/rules/pairing` 加规则 + 权重，不动编排 |

判据：如果一个需求要改到 Domain 去适配平台，说明分层有漏，先修边界再加功能。

## 11. 版本与兼容

- `schemaVersion`：drift 迁移，逐版本可回退到快照。
- `parserVersion`：解析器与规则表的版本，写进每条 `Parsed` op；`import_batch` 记录本次用哪版解析。
- `opFormatVersion`：op 结构的版本，只增不改语义。
- 备份文件带三者版本号，恢复时先校验再导入。

## 12. 明确不做的事

- 不做多模块 / melos 拆包：单人项目，拆包的成本高于收益，边界用 lint + 测试守。
- 不做状态管理框架选型先行：先按页面局部状态写，出现跨页共享再加。
- 不做事件总线：用例之间直接返回值，不广播。
- 不做通用规则引擎：配对与分类是固定领域规则，配置化到「阈值 + 关键词表」为止。
- 不在 Kotlin 侧做解析，不在 Presentation 做金额计算，不在 Infrastructure 做业务判断。

## 13. 评审关注点

1. 「投影 = op 折叠」是否值得？代价是多一层间接与重放成本，换来的是可追溯、可重算、可审计。若嫌重，替代方案是直接改表 + 保留审计字段，但「解析器升级后重算」这个需求会变得很难做。
2. 单包多目录 vs 多包：建议单包，除非将来有第二个人加入或要单独发布核心库。
3. `user_locked` 的粒度：建议字段级（金额、时间、对方、归属账户各自可锁），不是整条记录级。整条锁会让「账单补全对方名称」这类低风险修正也被拒绝。
