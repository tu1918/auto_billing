# 新支付页面适配规范

面向要新增或修复「支付结果页识别」的开发者。读完应当知道：一页文字怎么变成一笔流水、改哪里、怎么验证、坏了怎么查。

> 现状：页面规则与解析器都在代码里，改完需要重新打包。P6 计划把它们变成可导入的声明式扩展（见 `TODO.md`），届时本文第 3、4 节的步骤会换成写一份 JSON，其余规范不变。

## 1. 一页怎么变成一笔流水

```
无障碍事件
  → 包名是否已配置（PageGateWords）
  → 读取该窗口的可见文字（PageProbe，最多 400 节点 / 16000 字）
  → 粗筛 PageGate：输入控件、截断、历史页、Activity、提示词、数字
  → 入队（capture 队列，按单号或窗口 10 分钟内去重）
  → App 每 20 秒 drain 一次（前台），或手动「立即采集」
  → Dart parsePaymentPage：拒绝词、金额唯一性、方向、账户、时间、单号
  → TxnDraft → derive → 流水
```

两个关键分工：

- **传输层（Kotlin）只回答「这页值不值得读」**，不判断收入、支出、转账、账户。
- **语义（Dart）只回答「读到的文字是什么交易」**，不关心 Android 事件机制。

任何一边越界，都会在改版时出现「Dart 能收、Kotlin 先扔」或反过来的漂移。

## 2. 规则与解析器在哪

| 内容 | 位置 |
|---|---|
| 包名、Activity 白名单/黑名单、提示词、隐私词 | `lib/domain/parser/page_rules.dart`（唯一来源，启动时注入 Kotlin） |
| 金额/对方/时间/单号/付款方式/营销词等字段词表 | `lib/domain/parser/payment_page.dart` |
| 余额充值判定 | `lib/domain/parser/alipay_balance_recharge.dart` |
| 支付宝出资账户拆分 | `lib/domain/parser/alipay_payment_method.dart` |
| 注入通道 | `lib/infra/capture/page_words_channel.dart` → `MainActivity` → `PageGateWords` |
| 传输层规则消费 | `android/.../capture/PageGate.kt`、`PageWatcher.kt` |

改 Kotlin 里任何一份词表都是错的——那份必须来自 Dart 注入。

## 3. 要改哪里：按场景选

### 3.1 新平台（新的 App 包）

在 `page_rules.dart` 的 `pageSources` 加一条：

```dart
PageSource(
  packageName: 'com.example.pay',
  channel: '示例支付',          // wechat / alipay 有专门语义；其它写展示名
  label: '示例支付',            // 说明文案变成「示例支付页面」
  defaultAccount: '示例余额',    // 没有付款方式时的兜底账户
  activityHints: ['.cashier.'], // 不填则整个包放行
  blockedActivityHints: ['home', 'chat', 'message'],
)
```

不需要新增 `CaptureKind`：非微信/支付宝的包统一走 `CaptureKind.page`，`sourceOf` 已映射到 `TxnSource.page`。平台徽标暂时为空。

### 3.2 同平台的新结果页

只要页面上的提示词已在 `pagePrompts` 里（如 `充值成功`、`收款到账`），且 Activity 能被现有规则匹配，通常不用改代码。先按第 4 节抓样本确认。

Activity 不同就往对应来源的 `activities`（精确）或 `activityHints`（子串）里补一条。

### 3.3 新提示词

加进 `pagePrompts`。它同时决定：

- Kotlin 是否读取该页面（内容变化事件的触发词）；
- Dart 是否认为「这是结果页」；
- 成功词同行的金额是否作为最强证据。

业务拒绝词（「支付失败」「待支付」）只写在 `payment_page.dart` 的 `_rejectWords`，**不要**加到传输层。

### 3.4 页面语义不同

以下情况需要改 `payment_page.dart`：

- 金额标签不同：往 `_amountLabels` 加；原价、商品金额这类往 `_originalAmountLabels`。
- 新的噪声（当前余额、手续费、立减）：往 `_marketingWords` 或 `_isNoiseAmountLine` 的处理里加。
- 新的收款方/付款方标签：`_outflowCounterpartyLabels` / `_inflowCounterpartyLabels`。
- 新付款方式：`_paymentMethodLabels` 或 `_knownPayMethods`。
- 方向判断：`_inflowWords`，或 `PageSource.appliesBalanceRecharge` 这类来源级开关。
- 特殊出资账户（花呗、小荷包拆分）：`alipay_payment_method.dart`。

## 4. 适配步骤

1. **抓样本**。真机打开该页面，点「设置 → 采集状态卡 → 导出诊断」；或在终端看
   `adb logcat -s FlowLedger`（Kotlin 采集日志）与 `capture.log`。
2. **记下三样东西**：`package`、`activity`、页面文字（按无障碍节点顺序，一行一个节点）。注意节点顺序不等于视觉顺序，`¥` 和数字可能被拆成两行。
3. **判断卡在哪一层**：
   - `capture.page_rejected` 的 `reason` 说明传输层拒绝原因（见第 8 节）；
   - 有 `capture.event` 但 `drafts=0`，说明已入队、Dart 拒绝，看同一行的 `issues`。
4. **改规则**：按第 3 节选择改哪一处。优先只加数据，不动解析逻辑。
5. **加测试**。在 `test/domain/payment_page_test.dart` 追加 P-xx，用真实节点顺序；至少覆盖：
   - 金额唯一（有原价/优惠/余额时仍取实付）；
   - 方向与账户（充值、提现、收款、组合支付）；
   - 标签与值分行的写法；
   - 该页的拒绝场景（如果是历史页或首页）。
6. **跑验证**：`flutter analyze`、`flutter test`、`flutter build apk --debug`。
7. **真机复测**：装包后**先打开一次 App**（规则在启动时注入），再操作支付页面；确认诊断里出现 `capture.page_words_injected`（带 `version` 与 `sources` 数量），随后有 `capture.event` 且 `drafts=1`。
8. **需要重放历史**：如果改的是解析语义（而不是新增页面），把 `paymentPageParserVersion` 加一。启动时 `ReplayParsedUseCase` 会用新版本重放旧原文，旧流水会被更高版本替换。

## 5. 解析器写作规范

- **金额必须唯一**。取数优先级：成功词同行 > 标签金额 > 成功词邻行 > 全页；任一档出现多个不同金额就报「金额不唯一」，不猜。
- **不按行位置写模板**。真实样本里同一个收银台页有三种节点顺序：

  ```
  完成 完成 完成 支付成功￥2.00 支付成功 2.00 ￥2.00 商户 付款方式 账户
  完成 杭州深度求索 ¥ 49.92 付款成功 回首页 返回商家 花呗 支付成功￥49.92 …
  完成 完成 回首页 返回商家 支付成功￥1548.92 支付成功 1548.92 ￥1549.00 商户 …
  ```

  用标签和提示词锚定，不要依赖第几行。
- **容忍拆行**：标签与值分行、`¥` 与数字分行、`元` 在数字后面。
- **容忍全角/半角**：`（）` 与 `()`、`￥` 与 `¥`、`：` 与 `:`。
- **方向不由成功词决定**：「充值成功」「收款到账」「提现到」各有自己的规则。
- **付款方式 ≠ 入账账户**：余额充值时，卡只是资金来源，入账目标是 `PageSource.defaultAccount`。
- **组合支付只取第一段**：`账户余额 12.36` 这种节点只取 `账户余额`，避免同一方式拆成两个账户。
- **不要把「账单详情」「交易详情」当拒绝词**：它们是结果页上的入口链接；历史页靠 Activity 和 `detail|orderinfo|billhistory|transactionrecord` 排除。
- **文案不要带实现细节**：说明字段用页面上的商户/商品名，没有就给平台名。

## 6. 拒绝词与包含拒绝词的页面

### 6.1 所有拒绝词

| 词 | 定义位置 | 生效位置 | 命中后 |
|---|---|---|---|
| `密码`、`验证码` | `page_rules.dart` 的 `pagePrivacyWords` | 启动时注入 Kotlin，`PageGate` 整页拒绝 | 不入队，记 `reject_word` |
| `请输入支付密码` | `payment_page.dart` 的 `_rejectWords` | Dart 整页逐行 | 不记账 |
| `确认支付`、`确认付款` | 同上 | 同上 | 不记账 |
| `支付失败`、`交易关闭`、`已退还`、`退款中`、`待支付` | 同上 | 同上 | 不记账 |
| `全部账单` | 同上 | 同上 | 不记账 |

几点约定：

- 传输层只有隐私词，没有业务拒绝词；业务判断只留在 Dart，避免两边规则漂移。
- `请输入支付密码` 在 Kotlin 侧也会被 `密码` 覆盖，Dart 保留它是为了让解析器可以独立运行（重放与单测不依赖平台状态）。
- 这些**不是**拒绝词：`支付成功`、`充值成功` 等提示词（见 `pagePrompts`）；`账单详情`、`交易详情` 是结果页上的入口链接；历史页靠 Activity 的 `detail|orderinfo|billhistory|transactionrecord` 排除。
- 当前顺序是**先拒绝后成功**：任一拒绝词命中就丢页，即使同页还有成功词。

### 6.2 合法页面里确实出现拒绝词

先判断这个词的角色，再按对应办法处理，不要上来就删词：

1. **导航/按钮词**（`确认支付`、`确认付款`、`全部账单`）：从 `_rejectWords` 删掉。它们不是页面状态，只是按钮或入口；删完补一个测试，证明目标页面能正常解析。
2. **状态词误伤**（商户名、商品说明、帮助文案、部分退款）：按代价从小到大处理：
   - 收窄匹配：把「整页任意位置包含」改成状态行判断——整行等于该词、该行以该词开头，或该行同时带金额（改 `_rejectWordOf`）。
   - 页面级例外：只对某个来源或页面族忽略该词（`PageSource` 加字段，或 P6 画像里的 `ignore`）。
   - 全局删除：只有确认所有平台都不该把它当拒绝词时才做，并且必须保留「真正的失败页仍然被拒」的测试。
3. **隐私词**（`密码`、`验证码`）：不放宽。如果结果页带这类字样，先确认它是不是密码控件页；是正文文案就把判断收窄到控件或标题，不要从词表里删。
4. **成功词与拒绝词同时出现**：当前实现会静默丢页。正确的处理是记为「页面矛盾」——不记账，但把 `issues` 写清楚，便于发现新页面；在改实现之前，先把该页样本加进测试当作待修复用例。

删改拒绝词属于解析语义变化，要同时递增 `paymentPageParserVersion`，否则已入库的原文不会重放。

### 6.3 判断一个词该不该拒绝

| 问题 | 是 | 否 |
|---|---|---|
| 它是输入控件或密码页的标题吗？ | 隐私词，保留 | 继续下一问 |
| 它只出现在按钮、入口链接或说明文案里吗？ | 导航词，删除或收窄 | 继续下一问 |
| 它描述的是这一页的结果状态吗？ | 状态词，保留并考虑收窄 | 只是页面内容，收窄或加页面例外 |

任何增删都要配两条测试：一条证明目标页面能解析，一条证明真正的失败页或密码页仍然被拒。

## 7. 传输层规则写作规范

- 只做「值不值得读」，不加任何收支语义。
- 包名必须登记在 `pageSources`；Activity 默认整包放行，靠 `blockedActivityHints` 排除首页、聊天、消息列表。
- 提示词和隐私词只维护在 `page_rules.dart`；Kotlin 不得再出现第二份列表。
- 规则未注入（装完没打开过 App）时一律拒收，诊断里是 `words_not_injected`——这是刻意的，宁可晚采集也不放宽隐私边界。
- 内容变化事件只在自带文本含提示词时才读整页，避免整棵树被频繁遍历。

## 8. 排查表

| 诊断里的现象 | 原因 | 处理 |
|---|---|---|
| `page_rejected`，`reason=words_not_injected` | 规则还没注入 | 打开一次 App |
| `reason=unsupported_package` | 包名没登记 | 加 `PageSource` |
| `reason=history_activity` | Activity 命中历史页正则 | 正常排除；若误判，收窄正则 |
| `reason=not_result_activity` | 被 `blockedActivityHints` 排除，或不在 hints 里 | 调 Activity 规则 |
| `reason=no_success_word` | 页面提示词未登记 | 加进 `pagePrompts` |
| `reason=no_currency` | 整页没有一个数字 | 页面不含金额，通常无需处理 |
| `reason=editable` / `truncated` | 密码/输入页，或节点超预算 | 正常；节点超预算可检查页面是否嵌套过深 |
| `capture.event` 有 payload，但 `drafts=0` | Dart 拒绝 | 看该事件 `issues`：金额不唯一、拒绝词、无成功提示、Activity 不符合 |
| `issues` 是「出现「某词」」，但这页确实该记 | 拒绝词按整页 substring 误伤 | 按第 6 节判断词的角色并收窄，不要直接放宽全局 |
| 同一笔出现两次 | 采集去重没覆盖（单号变化/窗口变化） | 检查 `PageClaim` 的 10 分钟窗口与单号读取 |
| 页面根本没进队列 | 事件没触发（页面无变化）或服务未连上 | 看 `capture.page_service_connected` 与权限状态 |

## 9. 版本与重放

| 改动 | 要动版本吗 |
|---|---|
| 新增来源、Activity、提示词 | 不用 |
| 注入 payload 的字段结构变化 | 加 `PageWordsChannel.version` |
| 解析结果会变（金额、方向、账户、时间、单号） | 加 `paymentPageParserVersion` |
| 只改日志、文案、注释 | 不用 |

重放只作用于已存原文，不改原始证据；旧版本解析结果保留，折叠时以更高版本为准。

## 10. 隐私与安全

- 密码、验证码页不采正文；`pagePrivacyWords` 命中即拒绝。
- 被拒页面只记包名、Activity、原因、节点数，不记正文。
- 诊断导出包含页面正文，交给别人前先确认内容。
- 将来的声明式扩展不允许写正则或代码：数据只能声明匹配与取值，防止 ReDoS 与任意逻辑。

## 11. 示例：支付宝余额充值页

**现象**：充值成功页始终不记账。

**定位**：`page_rejected` 显示 `no_success_word`。页面只有「充值成功」，而 Kotlin 的旧词表里没有这四个字（Dart 有），页面在传输层就被扔掉。

**修复**：

1. `pagePrompts` 加入 `充值成功`（现在由 Dart 注入 Kotlin，两边只此一份）。
2. `PageSource(appliesBalanceRecharge: true)` 让「充值成功 + 无话费/油卡等外部充值词」按入账、资金转移、账户「支付宝余额」记账，付款卡只当资金来源。
3. 测试 P-27、P-28 覆盖 `付款方式` 与 `支付方式`、半角与全角卡号两种写法。

**验证**：诊断里 `capture.event` 的 `drafts=1`，流水方向为入账、账户为支付宝余额、不计支出。
