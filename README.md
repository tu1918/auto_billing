# flowledger

本地离线的自动记账应用（Android / Flutter）。从微信、支付宝账单以及支付通知、银行短信还原流水，按「证据 + 派生」分离的方式计算账户与资产，数据不出设备。

> **状态**：M1 账本内核已完成。M2 的 op_log 持久化、`Diagnostics` 端口、Flutter 启动壳（只读首页）与邮箱导入（IMAP 直连收微信/支付宝账单）已就绪；流水列表与账户认领界面尚未开始。

## 现在能做什么

- 解析微信 CSV、支付宝 CSV（GBK 自动识别）、支付通知与银行短信，格式不匹配时显式报错而不是猜
- 多来源合并去重、转账配对（三档置信度，歧义不自动配对）、理财三类分类
- 漏笔与余额差检测、导入幂等、整批回滚、解析失败诊断包（导出前脱敏）
- 资产口径：微信零钱、支付宝余额、理财（余额宝/基金/黄金/定期）、小荷包；花呗与信用卡作负债不计入
- 临时挪用双边欠条（待收回 / 待归还）与到期、逾期提醒
- 追加式 op_log 文件仓储（崩溃留下的半行启动时截断，损坏行拒绝服务）；本地诊断环形日志与导出
- 邮箱导入：配置 QQ / 163 / 126 / Gmail / Outlook / iCloud 或自定义 IMAP，按时间范围搜索微信/支付宝账单邮件，自动解压解密、识别来源、导入并给出报告

## 快速开始

需要 Flutter SDK（Dart `^3.13.7`）：

```bash
flutter pub get
flutter test          # 152 个测试
flutter analyze       # 应显示 No issues found!
```

### 邮箱导入怎么用

1. 在微信/支付宝里申请账单导出，选择发送到自己的邮箱。
2. 在首页右上角点「导入账单」，选邮箱服务商，填邮箱地址与**授权码**（不是网页登录密码）。
3. 保存后选时间范围（默认最近 90 天），点「立即收取账单」。
4. 微信/支付宝的压缩包密码每次导出可能不同；提示需要密码时填进去重试即可。

QQ / 163 / 126 需要在网页版邮箱开启 IMAP 并生成授权码；Gmail / iCloud 需要应用专用密码（Gmail 还需先开启两步验证）。App 只直连你配置的 IMAP 服务器，不经过第三方后端。

### 实机调试

需要 Android SDK（`platform-tools`、`platforms;android-36`、`build-tools;36.0.0`、`ndk;28.2.13676358`）并设置 `ANDROID_HOME`。设备要求 Android 7.0+（`minSdk 24`）；无线调试需 Android 11+。

**设备侧**：开发者选项里打开「USB 调试」和「USB 安装」；插线后把 USB 用途改成「传输文件」；弹出「允许 USB 调试」时勾选始终允许。`adb shell svc power stayon true` 可避免调试时锁屏。

**WSL2 透传（二选一）**：

- USB：Windows 侧 `usbipd bind --busid <id>`、`usbipd attach --wsl --busid <id>`。设备重新枚举（开启调试、切换 USB 模式、重新插拔）后需要重新 attach。
- 无线：`adb pair <ip>:<配对端口>`、`adb connect <ip>:<连接端口>`。

WSL 里设备节点默认属于 `root:root`，首次使用要加 udev 规则，否则 `adb devices` 会报 `no permissions (missing udev rules?)`：

```bash
sudo tee /etc/udev/rules.d/51-android.rules >/dev/null <<'EOF'
SUBSYSTEM=="usb", ATTR{idVendor}=="339b", MODE="0666", GROUP="plugdev"
SUBSYSTEM=="usb", ATTR{idVendor}=="18d1", MODE="0666", GROUP="plugdev"
EOF
sudo udevadm control --reload-rules
sudo udevadm trigger
```

`adb devices` 显示 `device` 后：

```bash
flutter run -d <deviceId>          # 带热重载
# 或直接安装
adb install --no-streaming -r build/app/outputs/flutter-apk/app-debug.apk
```

> usbipd 透传时流式安装容易在传输中断链，所以这里用 `--no-streaming`。

运行后可确认持久化是否落盘：

```bash
adb shell run-as com.tuxjie.flowledger ls files/ledger files/diagnostics
adb shell run-as com.tuxjie.flowledger cat files/diagnostics/diagnostics.log
```

首页底部显示 op 条数与数据目录（`/data/user/0/com.tuxjie.flowledger/files/ledger`）。已在荣耀 Magic4 Pro（Android 15）上验证。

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

> **注意**：CLI 仍接内存仓储（`MemoryStore`），进程结束即丢。文件仓储要等 M2 组合根接入；在那之前 `import` 与 `summary` 必须在同一进程内才看得到数据。

## 架构

分五层，依赖方向由 `test/boundary/imports_test.dart` 守卫：

| 目录 | 职责 |
|---|---|
| `lib/domain` | 纯函数：op 证据折叠、派生视图、解析与规则 |
| `lib/ports` | 端口接口（存储、诊断、邮箱、解压、凭据存储等） |
| `lib/application` | 用例与单写者 `LedgerSession` |
| `lib/infra` | 内存/文件仓储、编码探测、诊断日志与导出、IMAP 收信、ZIP 解密、系统加密存储 |
| `lib/app` | 组合根：CLI 与 Flutter 启动装配 |

完整设计见 [`docs/architecture.md`](docs/architecture.md)。

## 文档

- 设计规格：[`docs/superpowers/specs/2026-11-06-auto-billing-design.md`](docs/superpowers/specs/2026-11-06-auto-billing-design.md)
- 邮箱导入设计：[`docs/superpowers/specs/2026-11-08-m2-email-import-design.md`](docs/superpowers/specs/2026-11-08-m2-email-import-design.md)
- 架构：[`docs/architecture.md`](docs/architecture.md)
- M1 实现计划：[`docs/superpowers/plans/2026-11-06-m1-ledger-core.md`](docs/superpowers/plans/2026-11-06-m1-ledger-core.md)
- 测试用例：[`docs/superpowers/plans/2026-11-06-m1-test-cases.md`](docs/superpowers/plans/2026-11-06-m1-test-cases.md)

## 路线图

| 里程碑 | 内容 | 状态 |
|---|---|---|
| M1 账本内核 | 证据/派生、解析器、配对、导入、CLI 验收 | 完成 |
| M2 Android 查看端 | Flutter 界面、账户认领与校准、持久化、`Diagnostics`、邮箱导入 | 进行中：持久化、诊断、启动壳与邮箱导入已就绪，流水列表/认领未开始 |
| M3 Android 采集 | 通知与短信采集、`raw_event`、保活引导、采集侧诊断快照 | 未开始 |
| M4 校准闭环 | 漏笔处理、无障碍导航到导出页、定时收信、本地通知（含欠条提醒） | 未开始 |
| M5 备份与发布 | 加密快照、换机恢复、隐私政策、权限引导、备案与上架 | 未开始 |

## 隐私与限制

- 数据仅存本机；邮箱导入只直连你在 App 里配置的 IMAP 服务器，不经过任何第三方后端。
- IMAP 授权码与账单解压密码只存在系统加密存储，不写 `op_log`、不进备份、不进诊断包。
- 解析器规则尚未与真实导出样本核对，导入报告会标出 `verified: false`。
- 微信/支付宝的账单邮件发件人或主题调整时，邮箱搜索可能找不到账单；当前需要等搜索规则更新。
- Release 签名读取 `android/key.properties`（已被 gitignore）。`android/app/upload-keystore.jks` 与密码一旦丢失，将无法对已安装用户发布覆盖升级，请自行备份。
