# 支付宝开通自动续费 + 交易提醒（真机样本）

2026-11-20 抓自 iQOO V2536A，用于订阅管理与开通通知的判定。
抓取方式：`adb shell dumpsys notification --noredact`（无线调试），再展开通知栏核对原文。

同一时刻支付宝（`com.eg.android.AlipayGphone`）发出了两条通知，归在同一个分组
`com.eg.android.AlipayGphone.POPULAR_EVENT_GROUP`，另有一条 `id=2049664768` 的
`GROUP_SUMMARY`（渠道 `IM`，无正文）把两条聚合显示。

## 开通自动续费

系统通知原文：

- 包名：`com.eg.android.AlipayGphone`
- 渠道：`ACCOUNT`（资金交易与账户安全）
- 通知 id：`-1353313404`
- 标题：`签约成功通知`
- 正文：`账户187******48在智谱开通Lite套餐每月自动续费，发生消费时商户可自动从你账户扣款，无需确认`（末尾带一个换行）
- ticker：同正文
- bigText / subText / textLines：均无
- extras：`messageKey=_sMV6S27v+A`、`android.largeIcon`（144×144 位图）
- postTime：2026-11-20 09:31:44

## 交易提醒

系统通知原文：

- 包名：`com.eg.android.AlipayGphone`
- 渠道：`ACCOUNT`（资金交易与账户安全）
- 通知 id：`1727001615`
- 标题：`交易提醒`
- 正文：`你有一笔118.00元的支出，点击领1元话费券。`
- ticker：同正文
- bigText / subText / textLines：均无
- extras：`messageKey=_sMV6S2GE0g`
- postTime：2026-11-20 09:31:43

## 解析结果

`parseNotify(CaptureKind.alipayNotify, ...)`：

- `签约成功通知` 的标题不在 `_alipayTitles`（`交易提醒` / `小荷包资金变动提醒` / `支付宝`），
  正文也不含金额，解析为 0 条草稿、1 条 issue，即被忽略。符合「开通通知只作为订阅证据、
  不生成流水」的约定。
- `交易提醒` 解析为 1 条草稿：118.00 元、`Direction.outflow`、`accountHint=支付宝余额`
  （`accountInferred=true`）、对方为空（正文没有商户名）。

## 约束

- 「签约成功通知」是订阅签约证据，不是扣款，不生成流水；服务名、商户、账号只能从正文里抄：
  商家/服务「智谱 Lite 套餐（每月自动续费）」、开通账号 `187******48`。
- 同一条签约通知在通知栏里以分组汇总的形式出现，单看分组卡片只能看到最新一条；
  两条子通知要展开分组才都拿得到。
- 交易提醒正文只有金额，没有商户，提交时需要人工补对方。
