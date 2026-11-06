# M1 测试样例清单

- 日期：2026-11-06
- 状态：待确认（**先于代码存在**，实现阶段逐条 RED→GREEN）
- 配套：`docs/superpowers/plans/2026-11-06-m1-ledger-core.md`

这份清单是 M1 的验收标准。每条用例一个测试，测试名与用例 ID 对应；`Expected` 一栏是断言里出现的字面值，实现不得改测试来迁就代码。

---

## 0. Fixture

| 文件 | 字节特征 | 内容 |
|---|---|---|
| `test/fixtures/wechat_sample.csv` | UTF-8 **带 BOM**，LF | 11 行前言 + 表头（第 13 行）+ 5 行数据（第 14–18 行） |
| `test/fixtures/alipay_gbk.csv` | **GBK**，无 BOM | 4 行前言 + 表头 + 3 行数据 |

微信数据行：

| 文件行 | 时间 | 收/支 | 金额 | 支付方式 | 状态 | 单号 |
|---|---|---|---|---|---|---|
| 14 | 2026-11-05 12:00 | 支出 | ¥12.00 | 零钱 | 支付成功 | 4200001234567890 |
| 15 | 2026-11-05 13:20 | 支出 | ¥88.50 | 招商银行储蓄卡(1234) | 支付成功 | 4200001234567891 |
| 16 | 2026-11-06 09:00 | 收入 | ¥200.00 | 零钱 | 已收款 | 4200001234567892 |
| 17 | 2026-11-04 18:00 | 支出 | ¥45.00 | 零钱 | 已全额退款 | 4200001234567893 |
| 18 | 2026-11-03 10:00 | 支出 | `--` | 零钱 | 支付成功 | 4200001234567894 |

支付宝数据行：

| 时间 | 分类 | 收/支 | 金额 | 收付款方式 | 说明 | 单号 |
|---|---|---|---|---|---|---|
| 2026-11-05 12:00 | 餐饮美食 | 支出 | 12.00 | 余额宝 | 商品 | 2026110522001 |
| 2026-11-05 12:30 | 投资理财 | 不计收支 | 1000.00 | 账户余额 | 余额宝-单笔转入 | 2026110522002 |
| 2026-11-06 08:00 | 投资理财 | 收入 | 0.35 | 余额宝 | 余额宝-收益发放 | 2026110622003 |

用例里出现的通知与短信文本直接在测试文件中内联，不单独建文件。

**基准时间**：`t0 = DateTime(2026, 11, 5, 12, 0)`。

---

## 1. Money（`test/core/money_test.dart`）

| ID | 输入 | Expected |
|---|---|---|
| M-01 | `'¥1,234.56'` | `cents == 123456` |
| M-02 | `'1,234.56'` | `cents == 123456` |
| M-03 | `'-12.00'` | `cents == -1200` |
| M-04 | `'12'` | `cents == 1200` |
| M-05 | `'0.00'` | `cents == 0` |
| M-06 | `'12.345'` `'1,23.4'` `''` `'¥'` `'abc'` `'１２.００'` | 全部 `isNull` |
| M-07 | `Money(5)` | `toString() == '0.05'` |
| M-08 | `Money(123456)` | `toString() == '1234.56'` |
| M-09 | `Money(-5)` | `toString() == '-0.05'` |
| M-10 | `Money(10050)` | `toString() == '100.50'` |
| M-11 | `Money(1) + Money(2)` | `cents == 3` |

## 2. Op 与序列化（`test/domain/op_test.dart`）

| ID | 输入 | Expected |
|---|---|---|
| O-01 | 10 种 Op 各一条 | `Op.fromJson(op.toJson()).toJson()` 与原 `toJson()` 深度相等 |
| O-02 | `{'kind': 'nope'}` | 抛 `FormatException` |
| O-03 | `Op.fromJson` 未带 `format` 字段 | 抛 `FormatException` |
| O-04 | `RawCaptured.toJson()` | 含 `format: 1`，金额字段以 `cents` 整数出现 |

## 3. 折叠（`test/domain/fold_test.dart`）

| ID | 输入 | Expected |
|---|---|---|
| F-01 | 同一 rawId 的 `Parsed` v1(100 分) 与 v2(200 分) | `parsedByRaw[rawId].drafts.single.amountCents == 200` |
| F-02 | 同一个 op 投递两次 | 折叠结果与投递一次相同 |
| F-03 | 200 条随机 op（种子 7，覆盖全部类型） | `fold(ops).toJson() == ops.fold(empty, apply).toJson()` |
| F-04 | 用户决定序列 | `decisions` 保持到达顺序 |

## 4. 派生骨架（`test/domain/derive_test.dart`）

| ID | 输入 | Expected |
|---|---|---|
| D-01 | 一条 `Parsed`（微信 12.00 支出） | `txns.length == 1`；`accounts.single.claimed == false`；`countsAsAsset == false`；`pending` 含 `unclaimedAccount` |
| D-02 | 支出 1200、收入 500、转账 999 | `expenseCents(2026-11) == 1200`；`incomeCents == 500` |
| D-03 | 同一批 op 正序与倒序折叠后派生 | `txns` 的 id 列表完全一致 |
| D-04 | 流水 id | `'txn:<rawId>:<rowIndex>'` 形式，重算两次 id 不变 |

## 5. 多来源合并（`test/domain/dedupe_test.dart`）

| ID | 输入 | Expected |
|---|---|---|
| U-01 | 通知 12.00 @12:00 + 账单 12.00 @12:03，同账户同向 | 1 条；id 取账单那条；`externalId == '4200001234567890'`；`sources == {csv, notify}` |
| U-02 | 同上但金额 1200 / 1201 | 2 条 |
| U-03 | 同上但相差 11 分钟 | 2 条 |
| U-04 | 同上但账户不同 | 2 条 |
| U-05 | 同上但方向相反 | 2 条 |

## 6. 转账配对（`test/domain/pairing_test.dart`）

**评分规则（测试按此断言）**：

```
base = 0.6                       // 金额相等 + 方向相反 + 在窗口内
proximity = 0.3 * (1 - Δ/窗口)
score = base + proximity
若关键词命中且候选唯一 → score = max(score, 0.9)
若候选不唯一           → score = min(score, 0.5)
```

| ID | 输入 | Expected |
|---|---|---|
| P-01 | 微信零钱出 10000（提现）@12:00；招行入 10000 @12:02 | 1 组；`confidence == 0.9`；两条 `flow == transfer`；`expenseCents == 0` |
| P-02 | 出 10000 + 两个不同账户各入 10000 | `groups` 为空；`pending` 含 2 条 `transferCandidate` |
| P-03 | 同额 1200 的两笔支出（不同账户，同向） | `groups` 为空；无 `transferCandidate` |
| P-04 | 招行出 30000（还款）@12:00；花呗入 30000 @13:30 | 1 组（还款窗口 2 小时）；`confidence == 0.9` |
| P-05 | P-01/P-04 的组 | 每组 ≥2 条、金额全等、方向相反 |
| P-06 | 相差 11 分钟、窗口 10 分钟 | `groups` 为空 |
| P-07 | 待确认的配对 | 两条流水都不计入 `expenseCents` |

## 7. 理财分类（`test/domain/classify_test.dart`）

| ID | 输入（账户 / 说明 / 方向） | Expected |
|---|---|---|
| C-01 | 支付宝余额 / `余额宝-单笔转入` / 出 | `transfer` |
| C-02 | 余额宝 / `余额宝-收益发放` / 入 | `yieldIncome` |
| C-03 | 余额宝 / `基金申购` / 出 | `investmentOut` |
| C-04 | 招商银行储蓄卡(1234) / `基金赎回` / 入 | `investmentIn` |
| C-05 | 零钱 / `矿泉水` / 出 | `expense` |
| C-06 | 零钱 / `转账备注` / 入 | `income`（**「转账」不是关键词**） |
| C-07 | 微信账单 fixture 整份 | `expenseCents(2026-11) == 10050`（退款 4500 不计）；`incomeCents == 20000` |
| C-08 | 余额宝：转入 2000、申购 1000、收益 3 | `netInvestedCents['acct:余额宝'] == 1000` |

## 8. 微信 CSV（`test/domain/wechat_csv_test.dart`）

| ID | 输入 | Expected |
|---|---|---|
| W-01 | fixture | `drafts.length == 4`；`issues.length == 1` |
| W-02 | 第 14 行 | `amountCents == 1200`；`accountHint == '零钱'`；`counterparty == '某某便利店'`；`externalId == '4200001234567890'` |
| W-03 | 第 15 行 | `accountHint == '招商银行储蓄卡(1234)'`；`amountCents == 8850` |
| W-04 | 第 17 行 | `status == refunded`，**仍然是一条 draft** |
| W-05 | 第 18 行 | `issues.single.rowIndex == 18`；`field == '金额(元)'` |
| W-06 | 表头被替换成缺 `交易单号` 的版本 | 抛 `ParseFormatException`，`missingColumns` 含 `'交易单号'` |

## 9. 支付宝 CSV（`test/domain/alipay_csv_test.dart`、`test/infra/text_decoder_test.dart`）

| ID | 输入 | Expected |
|---|---|---|
| A-01 | GBK 字节 | 解码后 `contains('不计收支')` |
| A-02 | 第 1 行 | `accountHint == '余额宝'`；`amountCents == 1200`；`externalId == '2026110522001'`；`direction == outflow` |
| A-03 | 第 2 行（不计收支） | `flowHint == transfer`；`accountHint == '账户余额'`；`issues` 为空 |
| A-04 | 第 3 行 | `flowHint == yieldIncome`；`amountCents == 35` |
| A-05 | UTF-8 编码的同一份内容 | 与 GBK 版本产出相同结果（编码自动探测） |

## 10. 支付通知（`test/domain/notify_test.dart`）

| ID | 输入 | Expected |
|---|---|---|
| N-01 | `微信支付凭证 付款金额 ¥12.00 收款方 便利店 支付方式 零钱` | 出 1200；`accountHint == '零钱'`；`counterparty == '便利店'` |
| N-02 | `微信支付 收款到账 ¥5.00 付款方 张三` | 入 500 |
| N-03 | `支付宝 你已成功付款 12.00元 收款方 某某` | 出 1200 |
| N-04 | `你的快递已到驿站` | `drafts` 为空；`issues.single.message` 含 `'未识别'` |
| N-05 | `微信支付凭证`（无金额） | `drafts` 为空；1 条 issue |

## 11. 银行短信（`test/domain/sms_test.dart`）

| ID | 输入 | Expected |
|---|---|---|
| S-01 | `【招商银行】您账户1234于11月06日12:30向某某支付12.00元，余额1,234.56元。`，`recordedAt = 2026-11-06 12:31` | 出 1200；`accountHint == '招商银行储蓄卡(1234)'`；`balanceCents == 123456`；`occurredAt == 2026-11-06 12:30` |
| S-02 | 同上换成 `12月31日23:10`，`recordedAt = 2026-01-01 00:05` | `occurredAt == 2025-12-31 23:10` |
| S-03 | `【工商银行】您尾号5678的账户于11月06日09:00收入工资5,000.00元，余额9,000.00元。` | 入 500000；`balanceCents == 900000` |
| S-04 | `【验证码】您的验证码是 123456` | `drafts` 为空 |
| S-05 | 同一年内 `11月06日`，`recordedAt = 2026-11-06 12:31` | `occurredAt.year == 2026` |

## 12. 单写者会话（`test/application/ledger_session_test.dart`）

| ID | 输入 | Expected |
|---|---|---|
| L-01 | 两个 `run` 并发各写一条 | 存储里恰好 2 条，无覆盖 |
| L-02 | 用过期 `base` 直接调 `store.append` | 返回 `AppendRejected` |
| L-03 | 一批 2 条 op，存储在第 2 条失败 | 存储里 0 条；抛 `StoreFailure` |
| L-04 | `run` 成功后 | `session.view` 已包含新流水（派生已重跑） |
| L-05 | `run` 内抛异常 | 不写入任何 op；`view` 不变 |

## 13. 导入用例（`test/application/import_bill_test.dart`）

| ID | 输入 | Expected |
|---|---|---|
| I-01 | 微信 fixture 导两次 | 第一次 `newTxns == 4`；第二次 `newTxns == 0`、`merged == 4`；`view.txns.length == 4` |
| I-02 | 200 行数据、21 行金额坏（10.5%） | 日常导入：`rejected == false`；首次回填：`rejected == true`（绝对值 21 > 20） |
| I-03 | 10 行数据、3 行坏（30%） | 日常导入：`rejected == true`，`rejectionReason` 含 `'坏行'`；首次回填：`rejected == false`（3 ≤ 20） |
| I-04 | 200 行 21 行坏被拒后 | `evidence.batches` 恰有 1 条 `rejectedReason != null`；`view.txns` 为空 |
| I-05 | 表头缺 `交易单号` | `rejected == true`；`rejectionReason` 含 `'交易单号'`；`view.txns` 为空 |
| I-06 | 正常导入后 | `report.issues == 1`；`report.issueList.single.field == '金额(元)'` |

## 14. 漏笔与余额差（`test/domain/gap_test.dart`）

| ID | 输入 | Expected |
|---|---|---|
| G-01 | 有 `RawCaptured` 无 `Parsed` | `pending` 含 `unparsedRaw` |
| G-02 | 招行派生余额 10000，短信余额 9000 | `gaps.single.kind == balanceMismatch` |
| G-03 | 导入批次覆盖 11-03 至 11-05，11-04 无任何流水 | `gaps` 含 `day == 2026-11-04` 的 `noData` |
| G-04 | 导入批次覆盖 11-03 至 11-05，某日有流水 | 该日不产 `noData` |

## 15. CLI（`test/cli/ledger_cli_test.dart`）

| ID | 输入 | Expected |
|---|---|---|
| CLI-01 | `import test/fixtures/wechat_sample.csv --source wechat --start 2026-10-01 --end 2026-11-30` | 输出含 `新增 4` |
| CLI-02 | 同一进程内接着 `summary` | 输出含 `支出 100.50` |

---

## 16. 与实施计划的偏差（已裁决）

| 编号 | 计划原文 | 改为 | 为什么 |
|---|---|---|---|
| R1 | T9 `drafts` 长度 3 | 4 | 退款行是证据，必须保留；丢它就等于永远少一笔真实交易 |
| R2 | 评分 0.5/0.2/0.2/0.1 | 0.6 + 0.3×接近度，关键词且唯一置 0.9 | 原权重下相差 2 分钟的唯一候选只有 0.76，永远进不了自动配对 |
| R3 | 退款按状态过滤 | `status=refunded` 与含「退款」的流入都不计收支 | 两行净额为零；只过滤一行会让账多出一笔支出 |
| R4 | 关键词含「转账」 | 不含 | 「转给好友 200」是真实支出，判成内部转账会让收支同时少 200 |
| R5 | `rowIndex` 未定义 | 文件 1-based 行号 | 用户报告坏行时要能直接定位 |

**代价**：R2 的阈值是拍的，没有真实数据标定；R3 在「部分退款」下会多算（只认全额退款），这部分留给 M2 的差异报告兜。

---

## 17. 需要真实样本才能补齐的

- 微信/支付宝实际导出的表头列名与顺序（现在按公开资料推断）
- 微信退款是否另有一行「退款」记录
- 支付宝「不计收支」的确切取值集合
- 银行短信模板：目前只按招行/工行两种写法覆盖
- 通知文本的真实拼接形式（不同 ROM 会插入空格/换行）
