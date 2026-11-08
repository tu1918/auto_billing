# 邮箱导入（M2）设计

- 日期：2026-11-08
- 状态：已定稿（自动模式下按默认决策开工，决策见 §8）
- 范围：M2 导入链路的第一个入口：从用户自己的邮箱收微信/支付宝账单
- 关联：`docs/architecture.md` §2.2 / §8 / §10，`docs/superpowers/specs/2026-11-06-auto-billing-design.md` §6

## 1. 为什么做

微信和支付宝都不提供个人流水接口，唯一合规的完整账单路径是「App 内申请导出 → 发送到邮箱」。
这份邮件是账本里可信度最高的证据，比通知和短信完整。M2 先把这条路径跑通，用户就能在首次启动时回填一年账单、之后按月校准。

## 2. 目标与非目标

**目标**

- 用户在 App 内配置一个 IMAP 邮箱，一键收取最近的账单邮件。
- 自动识别微信/支付宝的压缩包附件，解压、解密、解析、入库，并给出导入报告。
- 凭据只进系统加密存储，不进 `op_log`，不上传任何第三方。
- 重复收取同一封邮件是幂等的（沿用现有批次哈希 + `externalId` 去重）。
- 没有可用密码、密码错误、附件损坏、IMAP 登录失败都给出可读原因和下一步。

**非目标（本期）**

- 不做后台定时收信（M4 再做）；本期只有用户手动触发。
- 不做 OAuth / Gmail 网页授权；只用邮箱服务商提供的 IMAP + 授权码/应用专用密码。
- 不做「自动把邮件转发到某个服务邮箱」——那需要服务端，违反本地优先。
- 不做邮件列表管理、已读状态、删除邮件。
- 不做系统分享/文件选择器导入（以后可以加，见 §3）。

## 3. 方案选择

| 方案 | 做法 | 结论 |
|---|---|---|
| A. App 直连 IMAP | 用户填邮箱地址 + 授权码，App 用 TLS 连邮箱，按日期搜索账单邮件，下载附件 | **采用**。唯一能本地完成「邮箱导入」的路径；凭据和账单都不经过第三方 |
| B. 系统分享 / 文件选择器 | 用户在邮件 App 里把附件分享到本 App | 放弃作为本期主路径。更简单、不碰凭据，但用户要先把邮件下载到本地，跨过了「邮箱导入」这一步；可以以后作为补充入口 |
| C. 服务端代收 | 用户把账单转发到自建邮箱，App 从服务端拉 | 放弃。需要服务器、账号体系与备案，和「无服务端」的硬约束冲突 |

选 A 的代价是：需要保存 IMAP 凭据、依赖对方邮箱服务商的 IMAP 可用性。前者用系统加密存储解决，后者在界面上把失败原因说清楚（授权码错误、未开启 IMAP、网络不通）。

## 4. 用户流程

1. 首页 →「导入账单」→ 邮箱导入页。
2. 第一次进入：选邮箱服务商（QQ / 163 / 126 / Gmail / Outlook / iCloud / 自定义），填邮箱地址与授权码，可选填微信/支付宝账单的解压密码；点「测试连接」。
3. 连接成功后保存，页面显示「最近 N 天」选择（30 / 90 / 180 / 365，默认 90）与「立即收取」。
4. 收取时依次完成：连接 → 搜索账单邮件 → 下载附件 → 解压（需要时用已保存的密码）→ 识别来源与日期区间 → 调用现有导入用例。
5. 结果按邮件列出：新增 / 合并 / 坏行 / 被拒 / 需要解压密码 / 不是账单附件。
6. 需要密码的条目点「输入密码」，填入后重试。密码按来源记住最后一次成功的值（微信、支付宝各一个）。
7. 已导入过的账单再次收取时显示「合并 N 笔」，不产生重复流水。

## 5. 技术设计

### 5.1 分层与端口

新增端口（只声明，不实现）：

```dart
// lib/ports/mailbox.dart
final class MailAttachment {
  final String messageId;
  final String subject;
  final DateTime receivedAt;
  final String fileName;
  final List<int> bytes;
}

abstract interface class MailboxSource {
  Future<void> verify(MailAccount account);
  Future<List<MailAttachment>> fetchBillAttachments({
    required MailAccount account,
    required DateTime since,
  });
}
```

```dart
// lib/ports/secure_store.dart
abstract interface class SecureStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}
```

```dart
// lib/ports/bill_unpacker.dart
final class UnpackedBill {
  final String fileName;
  final List<int> bytes;
}

abstract interface class BillUnpacker {
  /// 非压缩包直接原样返回；压缩包只返回其中的 CSV。
  Future<List<UnpackedBill>> unpack(List<int> bytes, {String? password});
}
```

实现放在 `lib/infra/mail/`、`lib/infra/secure/`：

- `ImapMailboxSource`：`enough_mail` 的 `ImapClient`，TLS 993。
- `ZipBillUnpacker`：`archive` 的 `ZipDecoder`，支持 ZipCrypto 与 AES。
- `FlutterSecureStore`：`flutter_secure_storage`。

### 5.2 邮件搜索与附件识别

- 搜索窗口由用户选择（默认最近 90 天）。
- 服务端搜索用 ASCII 条件，避免中文搜索在部分 IMAP 服务端不可用：
  - `SINCE dd-Mon-yyyy FROM "wechatpay"`
  - `SINCE dd-Mon-yyyy FROM "alipay"`
  - `SINCE dd-Mon-yyyy SUBJECT "账单"`（失败时忽略这一路）
- 结果按 UID/序列去重，再下载完整邮件。
- 本地识别附件（纯函数，Domain）：
  - 文件名含 `微信支付账单` → 微信；
  - 文件名含 `支付宝` 且含 `交易明细` 或 `账单` → 支付宝；
  - 其余忽略，并在结果里标为「不是账单附件」。
- 日期区间优先从附件名里的 `(YYYYMMDD-YYYYMMDD)` 提取；提取不到时由解析出的流水时间取最小/最大值。

### 5.3 解压与密码

- 微信/支付宝账单是加密 ZIP，解压密码由对方在导出时给出，可能每次不同。
- 设置页可预填「微信解压密码」「支付宝解压密码」，存在系统加密存储里。
- 解压失败时区分：没有密码 / 密码错误 / 压缩包损坏。前两种在结果里给出「输入密码」入口，重试成功后把该来源的密码更新为最后一次成功的值。
- 压缩包里只取 `.csv` 文件；一个包里有多份 CSV 时逐份导入并分别报告。

### 5.4 导入与幂等

- 解压出的 CSV 直接交给现有的 `ImportBillUseCase`；不新增第二条写入路径。
- 日期区间优先从附件名里的 `(YYYYMMDD-YYYYMMDD)` 提取；取不到时，邮箱用例先用同一解析器算最早/最晚流水时间，再把区间交给 `ImportBillUseCase`（不改动 M1 的用例契约）。
- 幂等沿用现有机制：批次 ID 与原始证据用文件 SHA-256，流水用 `externalId` 去重。重复收取只会得到 `merged`，不会重复入账。
- 不保存邮件原文或附件全文；`op_log` 里仍然只有 CSV 的哈希与解析结果，符合架构 §8/§10。

### 5.5 凭据

- 一个 JSON 条目 `mail_settings`：服务商、IMAP 主机端口、邮箱地址、授权码、区间天数、两个来源的最后一次解压密码。
- 只写 `SecureStore`，不写 `op_log`、不进快照、不进诊断包。
- 界面上的密码字段默认遮蔽；提供「清除配置」。
- 连接失败时诊断只记录事件名与错误类型，不记录授权码。

### 5.6 界面

- `ImportPage`：
  - 未配置：表单 +「测试连接」。
  - 已配置：账户卡片 + 区间选择 +「立即收取」+「修改配置」+「清除配置」。
  - 收取结果：按邮件分组的卡片；被拒、需要密码用醒目颜色；每项可展开看坏行摘要。
- 首页 AppBar 增加「导入」入口；空账本卡片也放一个同样的入口。
- 首页保持只读，所有写操作仍在 `LedgerSession` 里串行执行。

### 5.7 网络与平台

- Android 主 manifest 增加 `INTERNET` 权限。
- 不做明文 IMAP（993 隐式 TLS）；不支持 143 端口。
- 读超时、连接超时（各 20 秒）与取消按钮在本期做连接超时；收取过程串行，一次只连一个邮箱。

## 6. 隐私与安全

- 邮箱凭据是「凭据」不是「账本数据」：只存系统加密存储，导出/备份都不包含。
- 账单附件只在内存中存在，解析后即释放；不写临时文件。
- 网络只连用户配置的 IMAP 主机，没有中转、没有遥测。
- README 的「不联网」改为「不连第三方服务器；邮箱导入只直连你配置的邮箱」。

## 7. 测试

- Domain：附件识别、附件名日期区间、来源分类（正向 + 反向）。
- Infra：ZIP 解密（正确密码 / 错误密码 / 无密码 / 非 ZIP），使用仓库内的加密 ZIP fixture。
- Application：假邮箱 + 假解压器，验证多附件导入、幂等、密码错误、非账单附件、部分失败不中断。
- UI：未配置表单、连接失败提示、结果卡片渲染（全部用假服务）。
- 不做真实 IMAP 集成测试（需要账号与网络）；IMAP 适配层只测 MIME 解析与附件提取。

## 8. 默认决策（自动模式下由实现者代选）

1. 采用方案 A（IMAP 直连），因为只有它能满足「邮箱导入」且不引入服务端。
2. 本期只做手动收取，不做后台定时；M4 再补。
3. 搜索窗口默认 90 天，可选 30/90/180/365。
4. 邮箱密码只支持「授权码 / 应用专用密码」，不做 OAuth。
5. 解压密码按来源记住最后一次成功值，不按每封邮件分别存。
6. 附件识别以文件名为准，主题与发件人只用于搜索和兜底。
7. 重复收取不做邮件游标，靠导入幂等吸收；以后量大再加 UID 游标。

## 9. 已知限制

- Gmail 需要开启两步验证并创建应用专用密码；未开启时登录会失败。
- QQ/163 需要在网页版开启 IMAP 并生成授权码；直接用登录密码会失败。
- 微信/支付宝的账单邮件发件人地址可能调整；搜索条件失配时用户会看到「没有找到账单邮件」，此时需要更新搜索条件（后续可做成可配置）。
- 微信部分账单导出会把解压密码发到微信服务通知，而不是邮件正文；用户需要手工抄到设置里。
