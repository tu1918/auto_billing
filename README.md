# flowledger

本地离线的自动记账应用（Android / Flutter）。从微信、支付宝账单以及支付通知、银行短信还原流水，按「证据 + 派生」分离的方式计算账户与资产，数据不出设备。

> **状态**：M1 账本内核已完成（126 个测试通过，`flutter analyze` 无告警）。M2 起的界面、持久化与采集尚未开始。

## 现在能做什么

- 解析微信 CSV、支付宝 CSV（GBK 自动识别）、支付通知与银行短信，格式不匹配时显式报错而不是猜
- 多来源合并去重、转账配对（三档置信度，歧义不自动配对）、理财三类分类
- 漏笔与余额差检测、导入幂等、整批回滚、解析失败诊断包（导出前脱敏）
- 资产口径：微信零钱、支付宝余额、理财（余额宝/基金/黄金/定期）、小荷包；花呗与信用卡作负债不计入
- 临时挪用双边欠条（待收回 / 待归还）与到期、逾期提醒

## 快速开始

需要 Flutter SDK（Dart `^3.13.7`）：

```bash
flutter pub get
flutter test          # 126 个测试
flutter analyze       # 应显示 No issues found!
```

### 命令行（M1 的验收通道）

```bash
dart run bin/ledger.dart import test/fixtures/wechat_sample.csv \
  --source wechat --start 2026-10-01 --end 2026-11-30
```

解析失败时可导出脱敏诊断包，`-` 表示直接打印预览：

```bash
dart run bin/ledger.dart import test/fixtures/wechat_bad_row.csv \
  --source wechat --start 2026-10-01 --end 2026-11-30 --diagnostics -
```

> **注意**：当前仓储是内存实现（`MemoryStore`），进程结束即丢。`import` 与 `summary` 必须在同一进程内才看得到数据；分两次运行 `ledger summary` 会显示空账本。持久化在 M2。

## 架构

分五层，依赖方向由 `test/boundary/imports_test.dart` 守卫：

| 目录 | 职责 |
|---|---|
| `lib/domain` | 纯函数：op 证据折叠、派生视图、解析与规则 |
| `lib/ports` | 端口接口（存储等） |
| `lib/application` | 用例与单写者 `LedgerSession` |
| `lib/infra` | 内存仓储、编码探测、诊断导出 |
| `lib/app` | CLI 组合根 |

完整设计见 [`docs/architecture.md`](docs/architecture.md)。

## 文档

- 设计规格：[`docs/superpowers/specs/2026-11-06-auto-billing-design.md`](docs/superpowers/specs/2026-11-06-auto-billing-design.md)
- 架构：[`docs/architecture.md`](docs/architecture.md)
- M1 实现计划：[`docs/superpowers/plans/2026-11-06-m1-ledger-core.md`](docs/superpowers/plans/2026-11-06-m1-ledger-core.md)
- 测试用例：[`docs/superpowers/plans/2026-11-06-m1-test-cases.md`](docs/superpowers/plans/2026-11-06-m1-test-cases.md)

## 路线图

| 里程碑 | 内容 | 状态 |
|---|---|---|
| M1 账本内核 | 证据/派生、解析器、配对、导入、CLI 验收 | 完成 |
| M2 Android 查看端 | Flutter 界面、账户认领与校准、持久化（快照 + op_log）、`Diagnostics` 端口 | 未开始 |
| M3 Android 采集 | 通知与短信采集、`raw_event`、保活引导、采集侧诊断快照 | 未开始 |
| M4 校准闭环 | 漏笔处理、无障碍导航到导出页、IMAP 收信、本地通知（含欠条提醒） | 未开始 |
| M5 备份与发布 | 加密快照、换机恢复、隐私政策、权限引导、备案与上架 | 未开始 |

## 隐私与限制

- 数据仅存本机，不联网；诊断包默认脱敏，原文保留策略见架构 §10。
- 解析器规则尚未与真实导出样本核对，导入报告会标出 `verified: false`。
- Release 构建当前仍用 debug 签名，上架前必须替换。
