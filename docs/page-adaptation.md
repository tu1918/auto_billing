# 新支付页面适配规范（P6 声明式扩展）

面向要新增或修复「支付结果页识别」的开发者。读完应当知道：一页文字怎么变成一笔流水、适配文件怎么写、导入后怎么验证、坏了怎么查。

> 现状：页面适配是**声明式 JSON 文件**。内置文件随包发在 `assets/pages/`，用户导入的文件放在应用私有目录；启动时加载、校验，命中扩展就按文件解析，没命中退回通用解析器。新增或修正一类页面不再改解析代码，导入或编辑一份 JSON 即可（内置文件需要重新打包）。设置页的「高级 → 无障碍识别管理」按应用与页面启停识别：页面文字识别与截图识别各一个总开关，展开后可以停用整个应用或单独一页。改动保存后需要重启应用才会重新加载。

## 1. 一页怎么变成一笔流水

```
无障碍事件
  → 包名是否已配置（PageGateWords：内置来源 ∪ 已启用的适配文件）
  → 读取该窗口的可见文字（PageProbe，最多 600 节点 / 16000 字；单节点子数上限 160）
      + 不可见节点文字（最多 8000 字，只用于补订单号/时间）
  → 粗筛 PageGate：输入控件、截断、历史页、Activity、提示词、数字
      + 详情页：仅在最近 5 分钟有结果页时放行，作为补充证据
  → 入队（capture 队列，按 visit / 单号 / 窗口去重）
  → App 每 20 秒 drain 一次（前台），回到前台时再补一次
  → Dart 先找匹配的页面适配文件（page_extension_parser.dart）
      → 命中：按文件里的金额、方向、账户、对方、说明、时间、单号规则解析
      → 未命中：退回通用 parsePaymentPage
  → TxnDraft → derive → 流水
      + enrichmentOnly 草稿只贴字段，不生成自己的流水
```

两个关键分工：

- **传输层（Kotlin）只回答「这页值不值得读」**，不判断收入、支出、转账、账户。
- **适配文件/解释器只回答「读到的文字是什么交易」**，不关心 Android 事件机制。

启停页面不改变规则本身，只改变注入给传输层的来源与 Activity：停用页的独有 Activity 会进 `blocked`，同一 Activity 上还有启用页时留给 Dart 按页面文字跳过。注入规则在 Dart 侧按 `disabledTree` / `disabledOcr` 裁剪后再下发。

放行规则也来自 Dart 这一份：`page_rules.dart` 的内置来源，加上当前已启用适配文件
声明的包名、Activity 与成功词。**新页面不需要先在 `page_rules.dart` 登记**，导入
一份文件就会同时改变粗筛与解析。

页面上的「支付时间 / 交易时间」是**显式交易时间**，记为单点置信区间；「创建时间 / 下单时间」只说明钱还没动，记为从该时刻往后的区间。成功页没有时间时用采集时刻，区间是单边的 `[采集 - 10min, 采集]`：事件只可能在采集之前。合并时两边区间重叠才算同一笔，没有区间的记录退回宽窗口。

任何一边越界，都会在改版时出现「Dart 能收、Kotlin 先扔」或反过来的漂移。

## 2. 规则与解析器在哪

| 内容 | 位置 |
|---|---|
| 内置适配文件 | `assets/pages/*.json`（`builtinPageExtensionAssets` 是打包清单） |
| 导入的适配文件 | 应用私有目录 `page_extensions/*.json` |
| 文件 schema、校验 | `lib/domain/parser/page_extension.dart` |
| 解释器（匹配 + 解析） | `lib/domain/parser/page_extension_parser.dart` |
| 加载、导入、编辑、删除与启停 | `lib/infra/parser/page_extension_store.dart` |
| 启动加载与管理操作 | `lib/application/usecases/page_extensions.dart` |
| 设置页入口 | `lib/ui/widgets/page_extension_card.dart` |
| 管理页（按方式/应用/页面启停、JSON 编辑） | `lib/ui/pages/page_extension_manage_page.dart` |
| 通用解析器（未命中时的兜底） | `lib/domain/parser/payment_page.dart` |
| 内置来源、隐私词、历史页正则 | `lib/domain/parser/page_rules.dart` |
| 注入通道（内置来源 ∪ 适配文件） | `lib/infra/capture/page_words_channel.dart` → `MainActivity` |
| 传输层规则消费 | `android/.../capture/PageGate.kt`、`PageWatcher.kt` |

### 2.1 付款方式点击观察

收银台切换付款方式时，无障碍事件里的 `TYPE_VIEW_CLICKED` 比整页控件树更稳定：

- Android 侧 `PaymentMethodWatcher` 只把付款方式点击事件放进 `page` 队列，事件 kind 为 `paymentMethod`。
- Dart 侧 `PaymentMethodRecognizer` 按软件族分发：
  - `WechatPaymentMethodRecognizer`
  - `AlipayPaymentMethodRecognizer`
- recognizer 输出 `PaymentMethodObservation`，只作为证据保存，不生成流水。
- 同一个平台后到的支付结果页如果没写付款方式，会使用最近一次观察补 `accountHint`，并保持 `accountInferred = true`。

新增软件时只需要增加一个 recognizer 实现，不要把具体银行或卡号规则写进通用解析器。

改 Kotlin 里任何一份词表都是错的——那份必须来自 Dart 注入。

## 3. 写一份适配文件

最小示例（抽象掉真实商户）：

```json
{
  "schema": 1,
  "id": "example.cashier",
  "name": "示例收银台",
  "revision": 1,
  "priority": 100,
  "match": {
    "package": "com.example.pay",
    "activityContains": ["MspContainerActivity"],
    "anyLineContains": ["支付成功", "付款成功"],
    "noLineContains": []
  },
  "successWords": ["支付成功", "付款成功"],
  "rejectWords": [],
  "amount": {
    "regex": [
      "(?:支付成功|付款成功)\\s*[:：]?\\s*(?:¥|￥)([0-9][0-9,]{0,31}(?:\\.[0-9]{1,2})?)"
    ],
    "labels": ["实付款", "支付金额"],
    "originalLabels": ["订单金额"],
    "noiseWords": ["立减", "优惠", "红包"],
    "successLine": true
  },
  "direction": {
    "inflowWhenAny": ["收款方式"],
    "outflowWhenAny": [],
    "fixed": "outflow"
  },
  "account": {
    "default": "示例余额",
    "methodLabels": ["付款方式", "支付方式"],
    "knownTokens": ["示例余额", "示例卡"],
    "alipayFunding": false
  },
  "counterparty": {
    "labels": ["商户全称", "收款方"],
    "inflowLabels": [],
    "maskedLine": false,
    "merchantBeforeMethodLabel": true,
    "merchantBeforeDateTime": false
  },
  "description": {
    "labels": ["商品说明"],
    "merchantFallback": true,
    "fallback": "示例支付"
  },
  "time": { "labels": ["支付时间"] },
  "orderId": { "labels": ["订单号", "交易单号"] },
  "flow": { "transferWhenAny": [] },
  "output": { "layer": "payment", "channel": "example" }
}
```

### 3.1 字段表

| 字段 | 必填 | 说明 |
|---|---|---|
| `schema` | 是 | 固定 `1`。不认识的版本整份拒绝。 |
| `id` | 是 | 小写字母、数字、`.`、`_`、`-`，最长 64。导入写盘用它命名。 |
| `name` | 是 | 设置页显示的页面名称。 |
| `appName` | 否 | 所属应用名，≤128 字。只用于管理页分组展示；包名已在内置来源登记时优先用内置中文名。 |
| `revision` | 否 | 作者维护的修订号，默认 1；版本重放按内容指纹算，不依赖它。 |
| `priority` | 是 | 同一页命中多份时取最大；相同优先级视为冲突。0–10000。 |
| `match.package` | 是 | 未在 `page_rules.dart` 登记也可以：导入或启用后会自动并入传输层放行规则。 |
| `match.activityContains` | 否 | Activity 子串；空表示整个包。与内置来源一样受 `blockedActivityHints` 约束，但**点名的 Activity 优先于历史页正则**。 |
| `match.anyLineContains` | 否 | 页面文字里至少出现其中一个词才匹配。 |
| `match.noLineContains` | 否 | 出现任意一个词就不匹配。 |
| `match.ocrActivityContains` | 否 | 无障碍树为空的页面：对这些 Activity 截图 OCR。识别的文字仍要过传输层粗筛（成功词 + 数字）才入队；点名的 Activity 同时自动并入放行规则。 |
| `successWords` | 是 | 结果页提示词；页面里一个都没有就拒绝。 |
| `rejectWords` | 否 | 额外拒绝词；解释器还会始终应用内置业务拒绝词与隐私词。 |
| `amount.regex` | 否 | 页面专属金额正则；声明后**只**按这些正则取数，不再回退成功词、标签或全页。每条正则必须且只能有一个捕获组，该组只放金额文本；加载规则时编译一次。单条 ≤256 字，单页共享 50ms 预算。 |
| `amount.labels` | 否 | 实付金额标签；仅在未声明 `amount.regex` 时使用。 |
| `amount.originalLabels` | 否 | 原价/订单金额，不参与实付。 |
| `amount.noiseWords` | 否 | 优惠、立减、积分等营销词；命中行不当金额。 |
| `amount.successLine` | 否 | 是否信任「支付成功￥12.00」同行金额，默认 `true`。 |
| `direction.inflowWhenAny` | 否 | 出现这些词算收入。 |
| `direction.outflowWhenAny` | 否 | 出现这些词算支出；优先于 `fixed`。 |
| `direction.fixed` | 否 | 都没命中时用 `inflow` / `outflow`，默认 `outflow`。 |
| `account.default` | 是 | 读不到付款方式时的账户。 |
| `account.methodLabels` | 否 | 付款方式/收款方式标签。 |
| `account.knownTokens` | 否 | 页面上不带标签的已知账户名。 |
| `account.alipayFunding` | 否 | 支付宝组合支付只取第一个真实出资账户，优惠项不算。 |
| `counterparty.labels` | 否 | 对方标签，按顺序取第一个有值的。 |
| `counterparty.regex` | 否 | 整行取昵称的正则，按顺序取第一个有值的；如「XX的红包」「转账给 XX」。有捕获组取第一组，没有则取整段匹配。单条 ≤64 字，单页累计 50ms 后放弃。 |
| `counterparty.inflowLabels` | 否 | 收入页换一份标签；空则沿用 `labels`。 |
| `counterparty.maskedLine` | 否 | 允许把单独一行的打码账号（`t*********5`）当对方。 |
| `counterparty.merchantBeforeMethodLabel` | 否 | 收银台结果页：商户名在「付款方式」上一行。 |
| `counterparty.merchantBeforeDateTime` | 否 | 账单详情摘要块：商户名在时间行上一行。 |
| `counterparty.merchantBeforeAmount` | 否 | 账单详情：商户名在单独一行的金额上一行（抖音账单详情）。 |
| `description.labels` | 否 | 商品说明、转账备注等说明字段。 |
| `description.merchantFallback` | 否 | 没有说明时用商户名，默认 `true`。 |
| `description.fallback` | 否 | 最终兜底文案；内置文件写「支付宝页面」。 |
| `time.labels` | 否 | 支付时间、交易时间等；值是事件发生的点，最多向后拼两行。 |
| `time.createdLabels` | 否 | 创建时间、下单时间；付款在之后，区间只往后延伸。 |
| `orderId.labels` | 否 | 订单号/交易号；页面没有时用采集侧从 URL 读到的单号。 |
| `flow.transferWhenAny` | 否 | 出现这些词标为资金转移（提现、余额充值）。 |
| `output.layer` | 否 | `order` / `payment` / `leg`，默认 `payment`。 |
| `output.channel` | 否 | 渠道标识（`alipay` / `wechat` …），空则用来源渠道。 |

### 3.2 金额取数

如果声明了 `amount.regex`，金额只来自这些页面专属正则；没有命中就报「未识别到金额」，不会退回通用读法。这样「支付成功后的金额在付款方式上方」这类页面特征可以显式声明，而不是让通用解析器猜。规则文件在启动加载或导入后重新加载时完成校验与编译，解析过程直接复用已编译的正则。

正则在**压缩文本**上执行：每一行先去掉空白，再用 `\n` 连接。`\s*` 可以跨行匹配「实付款 / ¥12.00」；`[^\n]` 可以把匹配限制在同一行。因为行边界仍在，不会把上一行结尾的「交易」和下一行开头的「金额」凭空拼成一个标签。

没有声明 `amount.regex` 时，固定优先级是：**成功词同行 > 标签金额 > 成功词邻行 > 全页**。任一档出现两个不同金额就报「金额不唯一」，不猜。

- 只认带货币符号或「元」的金额；标签值紧邻的数字也算。
- 单独一行的金额可以带正负号，`-19.88` 与 `+19.88` 都按 19.88 取；方向仍由 `direction` 决定。
- `-￥0.08`、优惠行、原价行不进入实付。
- 无障碍把 `¥` 和数字拆成两行时会先拼回去。

### 3.3 方向与账户

- 方向不由成功词决定，看 `direction` 规则。支付宝转账收款页的「收款方式」表示钱进了我的账户；付款页则是「付款方式」。
- 付款方式 ≠ 入账账户：充值页的卡只是出资来源，入账目标是 `account.default`。
- 组合支付只取第一段账户，避免同一方式被拆成多个账户。

### 3.4 对方与说明

- 先按 `counterparty.labels` 找标签；收入页可用 `inflowLabels` 换一份。
- 没有标签时再试 `counterparty.regex`：只匹配 ≤64 字的行，取第一个捕获组（没有捕获组取整段），值超过 40 字或为空就跳过。同一页所有正则共享 50ms 预算，超时后不再尝试剩余行。
- 正则也不命中时才用三种兜底：打码账号行、付款方式上一行的商户、时间上一行的商户。
- 说明只取 `description.labels` 的值；「查看购物详情」「立即领取」这类按钮文案会被跳过。

### 3.5 空树页与 OCR 文本

微信转账详情（`RemittanceDetailUI`）、红包详情（`luckymoney.*`）的文字不进无障碍树，由 Kotlin 侧截图 + ML Kit 中文识别后按行送进来。节点数 ≤1 且 Activity 在 Dart 注入的 `ocrActivities` 里时直接截图，不再先按 `no_success_word` 重试 6 次。

内置来源用 `page_rules.dart` 的 `ocrActivityHints` 登记无条件 OCR；适配文件用 `match.ocrActivityContains` 声明受门控的 OCR——识别文字必须命中成功词（含文件里的 `successWords`）并带数字才入队。微信小程序容器（`AppBrandPluginUI`）就属于这一类：所有小程序共用这个 Activity，所以只能靠成功词把非支付页挡在外面，别把它写进 `ocrActivityHints`。

微信 OCR 文本在进入解析前会过 `normalizeWechatOcr`（`lib/domain/parser/wechat_transfer.dart`），已覆盖「己/已」「商戶/商户」「储蓋卡、储盖卡/储蓄卡」等实测误字；新增误字映射加在这个函数里，别写进 JSON。

适配这类页面要注意三点：

- **只登记识别后稳定的字面词。** 实测「已收款」被读成「你己收款」、「资金」读成「资全」、「余额」读成「余額」，所以别把「已收款」当匹配词，改用页面结构里更稳的一行，例如收款页的 `收款时间`、红包页的 `已存入零钱`。
- **方向直接写死。** 这类页面的方向在页面上是确定的（收款页 = 入账），`direction.fixed` 比 `inflowWhenAny` 可靠，误字不会把方向读反。
- **用 `noLineContains` 挡住相邻状态。** 未领取的「待你收款」页没有 `收款时间` 行，出账页有「转账给」；把这些写进 `noLineContains`，就不会把未到账的钱记成收入。

**微信转账页面（2026-11-14 起）不再由适配文件决定状态。** `com.tencent.mm` + Activity 含 `.remittance.` 的页面先经过 `parseWechatTransferPage`：

- 出账页（「转账给」，含「待对方收款 / 已收款 / 已退还 / 已过期」）产出状态事件，由状态机生成待确认支出或退款反向腿；
- 对方转入的待收款 / 已退还 / 已过期页直接跳过，不生成流水，也不落 `unparsedRaw`；
- 已确认的对方转入（「你已收款，资金已存入零钱」）由转账线直接生成一笔收入，不再委托 JSON；
- 转账前确认页（「转账给」+ 金额/付款方式、无转账时间）只记账户与意图，不生成流水；
- 终态页读不到「转账时间」时跳过，不拿采集时刻冒充匹配键；
- 收款页同时写转账时间和收款时间：两条都读，早的是转账时间、晚的是收款时间，流水时间取收款时间（钱进零钱的时刻）。OCR 可能把值排到标签上面，所以判断只看先后，不看标签和值的行序。

`wechat_transfer_out.json` 只保留给未重放的历史 raw；新采集在 JSON 之前就走状态机。转账成功页复用 `com.tencent.mm.framework.app.UIPageFragmentActivity`，文字同样不进无障碍树；Kotlin 只在最近一次 `.remittance.` 页面后的 2 分钟窗内对它放行 OCR，Dart 只认「待 XX 收款 / 待 XX 确认收款」并跳过「待你收款」；对方收款页只认「XXX已收款」，并排除「你已收款，资金已存入零钱」。该页没有转账时间，状态机先用观察时刻建待确认转账，详情页到达后再校正。真机微信 8.0.80 把支付成功页标成 secure window，`takeScreenshotOfWindow` 返回 6，实际以 `RemittanceDetailUI` 详情页为可靠来源。微信转账终态通知的 Kotlin 闸门放行「微信转账 + 已收款 / 已退还 / 已退回 / 已过期」，不要求金额；`待收款`、`收到转账`、`收款到账` 不放行到状态机；`[转账] 已被接收`（无金额、无对方）视为对方已收款。

## 4. 匹配、优先级与冲突

1. 先过来源与 Activity：包名可以来自内置来源，也可以来自已启用的适配文件；`blockedActivityHints` 命中的页面（如支付宝首页 `AlipayLogin`）不会匹配任何扩展，扩展也不能绕过它。
2. 再过历史页正则 `pageHistoryActivityPattern`；适配文件在 `activityContains` 里点名的 Activity 不受这条正则限制，因为「这页算哪类结果页」已经由文件声明。
3. 再按 `match` 条件筛；`anyLineContains` 是「至少一个」，`noLineContains` 是「一个都不能有」。
4. 命中多份时取 `priority` 最大的；前两名优先级相同则整页报「页面匹配到多个扩展」，不记账。

没写适配的平台可以继续在 `page_rules.dart` 里整包放行（`allowAnyActivity: true`）：只靠传输层的「提示词 + 数字」粗筛收集样本。也可以直接把样本写成一份适配文件导入——文件里的包名、Activity 与成功词会同时进入粗筛，不需要先发版。常见消费平台（美团、京东、淘宝、拼多多、小红书、饿了么、携程、12306、B 站等）目前仍处于整包放行阶段。

导入前会按 **`match` 描述的页面**检查重复（包名、Activity 与页面文字约束；不看文件名或 `id`）：已有规则处理同一页时先弹确认框，确认后才写盘。`id` 必须全局唯一：与内置文件重复时直接拒绝，不写盘，避免留下每次加载都报错的孤儿文件；与已有导入文件同 id 视为更新，覆盖原文件。加载期还会做一次冲突检查：**匹配条件完全相同**的多份扩展，只有在优先级也相同时才整组停用并报错；有明确更高优先级时按高优先级那份解析，导入文件因此可以通过更高的 `priority` 覆盖内置规则。管理页按应用聚合，不显示内部 id 或文件名；应用名优先内置中文名，其次文件里的 `appName`，最后包名。

### 4.1 管理页的启停

管理页顶部是「页面文字识别」与「截图识别」两个可展开区块，各带一个总开关；区块内按应用分组，应用行可以批量启停该应用这一种方式，展开后按页面逐页启停。没有登记具体页、只整包放行的应用显示为「其他页面」一行。微信转账收款与付款两页共用同一状态机，合并成「微信转账」一行管理。

页面归属按文件声明计算：有 `match.ocrActivityContains`，或普通 `activityContains` 命中所属包在内置 `ocrActivityHints` 里的片段，就算截图识别；其余算页面文字识别。停用状态按页面键保存：普通页面用 `id`，微信转账用 `@group:wechat.transfer`，整包放行应用用 `@package:<包名>`。

停用后该页不再进入解析；如果它的 Activity 没有被同包其它启用页面共用，注入时还会放进 `blocked`，传输层直接不读。共享 Activity 的页面仍可能被读到，但解析会按页面文字跳过，不生成流水。

## 5. 导入与真机验证

1. **抓样本**。真机打开该页面，点「设置 → 采集状态卡 → 导出诊断 / 分享诊断」；或在终端看 `adb logcat -s FlowLedger`（Kotlin 采集日志）与 `capture.log`。导出的 JSON 里有 `logs`、`captureLogs` 和 `pageSamples`：`pageSamples` 是传输层拒绝、但形态像单笔账单的页面，每条带 `at`、`package`、`app`、`activity`、`reason` 与 `lines`，用户直接发这份文件即可。「分享诊断」走系统分享面板，可以直接发微信或邮件。
2. **记下三样东西**：`package`、`activity`、页面文字（按无障碍节点顺序，一行一个节点）。注意节点顺序不等于视觉顺序，`¥` 和数字可能被拆成两行。
3. **判断卡在哪一层**：
   - `capture.page_rejected` 的 `reason` 说明传输层拒绝原因（见第 8 节）；
   - 有 `capture.event` 但 `drafts=0`，说明已入队、Dart 拒绝，看同一行的 `issues`；
   - 用户主动分享进来的截图看 `capture.share_image`：`reason` 为 `not_image` / `read_failed` / `decode_failed` / `duplicate` / `empty` 时说明卡在原生技术守卫，`used=true` 表示已按 `page` 事件入队，之后与页面采集同一条链路（`manual=true`，不套 Activity 白名单，渠道按文字推断）。这类截图只在本机识别，不会因为出现「密码 / 验证码」词被丢弃。
4. **写文件**：复制一份内置文件改 `id`、`match`、标签与方向；优先只加数据，昵称一类后缀文本再用 `counterparty.regex`。
5. **导入**：设置 → 高级 → 无障碍识别管理 → 导入适配文件，选 JSON。文件里的包名、Activity 与成功词会在下次启动时并入传输层；不需要重装 App，也不用先改 `page_rules.dart`。已有规则处理同一页时会先要求确认。
6. **看结果**：管理页会按应用列出内置与导入的页面、状态与错误；新规则不会改写历史流水，重启应用后按新规则解析。导入或编辑失败不会动现有规则。导入文件可以再次编辑或删除，内置规则只能启停。
7. **加测试**：在 `test/domain/page_extension_test.dart` 追加 X-xx，用真实节点顺序覆盖金额唯一、方向、账户、对方、说明与拒绝场景。内置文件还要在 `test/integration`（真机样本回归）里过一遍。

内置文件（随包发）的步骤相同，只是把 JSON 放进 `assets/pages/`，并在 `builtinPageExtensionAssets` 与 `pubspec.yaml` 的 assets 里各加一行。内置变更需要重新打包。

## 6. 校验与安全边界

- 文件 ≤ 64KB；只接受 UTF-8 JSON。
- `schema` 必须为 1；未知字段、未知枚举、空 `successWords`、非法 `id` 整份拒绝。
- 字符串 ≤ 64 字（`name` 等 ≤ 128，`amount.regex` 单条 ≤256 字），数组 ≤ 64 项。
- 文件里**没有脚本、没有网络与文件路径**；只有 `amount.regex` 与 `counterparty.regex` 允许写正则。加载期校验语法、捕获组与嵌套量词（`(a+)+`），解析时单页共享 50ms 预算；其余仍是字面量、行首、金额与标签匹配。
- `match.ocrActivityContains` 是截屏能力声明：只对点名的 Activity 生效，识别结果先过成功词 + 数字粗筛，不入队的文字不落盘。文件本身无法回传或读取账本数据。
- 导入只读用户选中的文件，复制到应用私有目录，不改系统原文件；编辑与删除只作用于应用私有目录里的副本。
- 页面启停状态保存在同一目录的 `settings.json`：`disabledTree` 记页面文字识别停用的页面键，`disabledOcr` 记截图识别停用的页面键。旧版的 `disabledBuiltins` 只在新字段都缺失时读取，并同时并入两种方式。
- 管理页的导入、编辑、删除与启停都只写盘，重启应用后才重新加载并注入；校验失败的文件不会覆盖原文件。
- 未识别页面样本只写本机 `diagnostics/page_samples.jsonl`：最多 20 条，仅收录带金额、支付词、单笔账单特征且不含隐私词的页面；不联网、不自动上传，只有用户主动导出诊断时才随文件带走。
- 非 Android 平台没有导入入口（`DeviceBridge.pickJsonFile` 返回 `null`）。
- 扩展不能绕过隐私词与 Activity 黑名单；传输层仍然先拒密码页、首页、聊天页。适配文件能让新包名、新 Activity 进得来，也能让点名的 Activity 跳过历史页正则，但这两条底线不动。

## 7. 什么时候才改通用解析器

扩展覆盖「已经能收到、但字段读错」的页面，也覆盖「新包名、新 Activity、新提示词」的页面——这些放行信息随文件一起注入。以下情况仍要动代码：

- 页面需要整包放行或需要新的隐私词、黑名单（`page_rules.dart` 的全局规则）。
- 出现现有原语表达不了的页面结构（例如新的金额层级、整页表格）→ 先给解释器加原语，再写进 JSON；不要为单页在解释器里写特例。
- 非结果页的语义（账单 PDF/CSV）不属于页面适配。

通用解析器 `parsePaymentPage` 仍是未命中扩展时的兜底：新平台没写适配文件也能先用它记账，之后再按真机样本补 JSON。

## 8. 排查表

| 诊断里的现象 | 原因 | 处理 |
|---|---|---|
| `page_rejected`，`reason=words_not_injected` | 规则还没注入 | 打开一次 App |
| `reason=unsupported_package` | 包名既不在 `page_rules.dart`，也没有适配文件声明 | 写一份适配文件导入；或在大范围内置一条 `PageSource` |
| `reason=history_activity` | Activity 命中历史页正则 | 正常排除；若该页其实是结果页，在适配文件 `activityContains` 里点名这个 Activity |
| `reason=not_result_activity` | 被 `blockedActivityHints` 排除，或不在 hints 里 | 黑名单不能绕过；放行靠适配文件 `activityContains` |
| `reason=no_success_word` | 提示词既不在 `pagePrompts`，也不在任何适配文件的 `successWords` | 页面会进 `pageSamples`；写适配文件时把该页的成功词放进 `successWords` |
| `reason=no_currency` | 整页没有一个数字 | 页面不含金额，通常无需处理 |
| `reason=editable` / `truncated` | 密码/输入页，或节点超预算（日志里的 `truncatedBy` 指出是 nodes / depth / children / chars） | 列表页正常；单笔支付页被截断就调预算或收窄读取窗口 |
| `capture.event` 有 payload，但 `drafts=0` | Dart 拒绝 | 看该事件 `issues`：金额不唯一、拒绝词、没有成功提示、Activity 不符合 |
| 设置页报「出现未知字段」 | JSON 里有 schema 不认识的键 | 删掉未知键，或升级解释器后再用 |
| 设置页报「匹配条件重复，已停用」 | 两份文件匹配条件相同且优先级也相同 | 调 `priority` 或收窄 `match` |
| `issues` 是「页面匹配到多个扩展」 | 多份不同文件同时命中且优先级相同 | 调 `priority` 或收窄 `match` |
| 同一笔出现两次 | 采集去重没覆盖（单号变化/窗口变化） | 检查 PageClaim 的 10 分钟窗口与单号读取 |
| 页面根本没进队列 | 事件没触发（页面无变化）或服务未连上 | 看 `capture.page_service_connected` 与权限状态 |

## 9. 版本与重放

| 改动 | 要动版本吗 |
|---|---|
| 导入/修改/删除适配文件、按方式启停页面 | 不推进版本，也不重放历史；重启应用后只影响之后采集的页面 |
| 新增内置适配文件 | 不用手写；打包后内容指纹变化，同样触发重放 |
| 解释器行为变化（金额、方向、账户规则） | 加 `paymentPageParserVersion` |
| 注入 payload 的字段结构变化 | 加 `PageWordsChannel.version` |
| 只改日志、文案、注释 | 不用 |

启动时 `PageExtensionService` 先加载文件，再由 bootstrap 用 `paymentPageParserVersion × 10^12 + revision` 重放旧页面原文。`revision` 只跟内置适配文件的内容指纹走，所以导入或编辑用户文件不会触发重放；旧版本解析结果保留在证据层，折叠时以更高版本为准。放行规则仍然随文件变化：启动时先注入内置来源，文件加载完成后再注入一次（内置 ∪ 文件）。导入、编辑、删除或启停后界面显示「重启应用」，重启时重新加载并注入，不在运行中热替换。

## 10. 内置文件清单

| 文件 | 匹配页面 | 关键规则 |
|---|---|---|
| `alipay_transfer.json` | 支付宝转账成功页 | 「收款方式」算入账；打码账号当对方；「转账备注」当说明 |
| `alipay_withdraw.json` | 支付宝提现页 | 「提现到」的银行当对方；标为资金转移 |
| `alipay_cashier.json` | 收银台支付成功页 | 金额正则锚定「支付成功 + 货币金额」或「货币金额 + 付款方式」；商户在付款方式上一行；立减/原价与推荐位金额不参与 |
| `alipay_bill_detail.json` | 支付宝账单详情页 | 收款方全称、商品说明、付款方式；提现/余额充值算资金转移 |
| `douyin_bill_detail.json` | 抖音账单详情页（`BulletContainerActivity`） | 带符号大金额取实付；商户在金额上一行；「商品订单」下一行当说明；交易单号当外部单号 |
| `wechat_transfer_in.json` | 微信转账收款详情（`RemittanceDetailUI`，空树页 OCR） | 只服务未重放的历史 raw 与页面放行；新采集由微信转账线直接出收入（流水时间取较晚的收款时间）。`收款时间` 行才认；方向固定入账；「转账给」「对方已收款」挡出账页 |
| `wechat_transfer_out.json` | 微信转账付款详情（`remittance.*`，空树页 OCR） | 只服务未重放的历史 raw；新采集先走微信转账状态机。`转账给` 行才认；方向固定支出；`counterparty.regex` 从「转账给 XX」取昵称 |
| `wechat_luckymoney_in.json` | 微信红包详情（`luckymoney.*`，空树页 OCR） | `已存入零钱` 才认；方向固定入账；`counterparty.regex` 从「XX的红包」取昵称；未领取 / 已发出的页不匹配 |
| `wechat_appbrand_bill_detail.json` | 微信小程序里的微信支付交易详情（`AppBrandPluginUI`，空树页 OCR） | `ocrActivityContains` 受门控：要求「支付成功」+ 数字；大金额单独一行取实付；「商户全称」「商品」「支付方式」「支付时间」「交易单号」按标签取值；方向固定支出 |
