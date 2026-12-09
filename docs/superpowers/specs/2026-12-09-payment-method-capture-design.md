# 支付方式自动识别设计

- 日期：2026-12-09
- 状态：已评审，待实现
- 关联：`docs/superpowers/specs/2026-11-06-auto-billing-design.md`、`docs/page-adaptation.md`

## 1. 为什么

当前自动记账能从支付结果页、通知、短信里解析交易金额与账户，但在部分收银台页面里，**付款方式只在用户切换付款方式的瞬间最稳定**。整页文本读取在微信密码页会被安全策略挡住，截图 OCR 也不可靠；支付宝 / 淘宝收银台则会在点击付款方式时发出带完整文本的 Accessibility 事件。

本设计把“付款方式”提升为一种独立观察，而不是强行塞进现有支付结果页解析器里。

## 2. 目标

- 在用户切换付款方式时，自动识别当前选中的付款方式。
- 保留多软件各自实现的抽象，不把微信 / 支付宝规则写死在核心解析器里。
- 同一平台后续支付结果页缺失付款方式时，可以用最近一次识别结果补 `accountHint`。
- 只记录证据，不自动生成新流水。
- 不读取密码、验证码或输入框内容。

## 3. 非目标

- 不自动切换付款方式。
- 不做截图 OCR 兜底。
- 不尝试解析加密通信或私有接口。
- 不在第一期引入新的持久化表；先以 op / raw 证据方式落盘。

## 4. 实验过程与结论

### 4.1 微信支付密码页

设备：iQOO V2536A，Android。

观察到的页面特征：

- 前台 Activity：`com.tencent.mm/.framework.app.UIPageFragmentActivity`
- Window flags：
  - `SECURE`
  - `HIDE_NON_SYSTEM_OVERLAY_WINDOWS`
- 输入法状态：`state=always_hidden`，说明使用微信 / TenPay 自绘键盘。
- `uiautomator dump` 返回空根节点。
- `dumpsys activity top` 能看到：
  - `com.tenpay.android.wechat.TenpaySecureEditText`
  - `app:id/pbn`
  - `com.tenpay.android.wechat.MyKeyboardWindow`
  - `app:id/tenpay_num_keyboard`
  - `tenpay_keyboard_0` … `tenpay_keyboard_9`

结论：**微信密码页不能靠整页控件树稳定读取付款方式**。安全窗口与自绘键盘让普通 UIAutomator / OCR 通道失效。

### 4.2 支付宝 / 淘宝收银台

设备：iQOO V2536A，Android。

页面：

- 包名：`com.taobao.taobao`
- Activity：`com.alipay.android.msp.ui.views.MspContainerActivity`

切换付款方式时观察到：

1. 点击原付款方式行
   - `TYPE_VIEW_CLICKED`
   - 事件文本包含：
     - `工商银行`
     - `储蓄卡(5590)`
     - `优先使用此方式，按支付顺序完成付款`
2. 弹出付款方式选择 Dialog
   - `TYPE_WINDOW_STATE_CHANGED`
   - class：`android.app.Dialog`
3. 点击新付款方式
   - `TYPE_VIEW_CLICKED`
   - 事件文本包含：
     - `招商银行信用卡(8388)`
4. Dialog 关闭，收银台刷新
   - `TYPE_WINDOW_STATE_CHANGED`
   - `TYPE_WINDOW_CONTENT_CHANGED`

结论：**付款方式切换本身没有专用语义事件，但 `TYPE_VIEW_CLICKED` 的文本足够稳定，适合作为识别入口**。

## 5. 总体设计

### 5.1 新增事件链路

```
Accessibility 事件
  → PaymentMethodWatcher（Android）
      只监听支付 / 收银台相关窗口
  → PaymentMethodRecognizer（Dart）
      按软件分别解析事件文本
  → PaymentMethodObservation
  → CaptureEventsUseCase
      记录证据，不生成流水
```

### 5.2 核心抽象

新增 `PaymentMethodRecognizer`：

```dart
abstract interface class PaymentMethodRecognizer {
  PaymentMethodPlatform get platform;
  bool matches(String packageName, String activity);
  PaymentMethodObservation? recognize(PaymentMethodEvent event);
}
```

新增 `PaymentMethodObservation`：

```dart
final class PaymentMethodObservation {
  final PaymentMethodPlatform platform;
  final String method;
  final DateTime occurredAt;
  final String packageName;
  final String activity;
}
```

### 5.3 软件各自实现

- `WechatPaymentMethodRecognizer`
  - 匹配 `com.tencent.mm`
  - 识别微信收银台 / 转账页的事件文本
- `AlipayPaymentMethodRecognizer`
  - 匹配 `com.eg.android.AlipayGphone` / `com.taobao.taobao`
  - 识别支付宝 / 淘宝收银台的事件文本
- 未来新增软件时，只需新增 recognizer，不改核心流程

## 6. 数据流

1. `PaymentPageCaptureService` 继续负责无障碍服务。
2. 新增 `PaymentMethodWatcher`：
   - 监听 `TYPE_VIEW_CLICKED`
   - 监听 `TYPE_WINDOW_STATE_CHANGED`
   - 只在付款方式选择页或已识别的收银台触发
3. 事件文本进入 Dart 后，由对应 recognizer 解析。
4. 解析成功后生成 `PaymentMethodObservation`。
5. `CaptureEventsUseCase` 将其作为证据写入 op log，不生成 `TxnDraft`。
6. 后续同平台支付结果页缺账户时，使用最近一次 observation 补 `accountHint`，并标记 `accountInferred = true`。

## 7. 错误处理

- 无法识别时不生成 observation，也不产生 issue，避免噪声。
- 事件文本为空时直接跳过。
- 识别到多个候选付款方式时，取第一个并记录 `ambiguous=true`；不确定时宁可跳过。
- Observation 只保留付款方式文本，不保存整页截图或原始像素。

## 8. 测试策略

- 单元测试：
  - 支付宝 `TYPE_VIEW_CLICKED` 文本识别出银行与卡号
  - 微信转账页文本识别出零钱 / 银行卡
  - 不同 recognizer 之间互不误判
  - 后续结果页缺失账户时能补 `accountHint`
- 集成测试：
  - Android Accessibility 事件进入 Dart 侧后能生成 observation
  - op log 中能落盘并重放
- 回归测试：
  - 原有支付结果页解析不受影响
  - 不把密码页 / 普通页面误判成付款方式

## 9. 交付边界

- 本设计只实现“识别付款方式”。
- 不引入新的 UI 配置项。
- 不改变现有账单导入与流水生成规则。
- 不做自动化操作，不代用户点击付款方式。
