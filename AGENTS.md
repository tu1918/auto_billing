# AGENTS.md

## 本机调试环境（WSL2）

Android 设备连在 **Windows 侧**，WSL 里的 `adb` 看不到 USB 设备；无线调试走 TCP，可以直接用 WSL 里的 Linux adb 连接。不要用 `adb devices` 为空来判断手机没连上。

- Windows adb（USB）：`/mnt/d/apps/pcsuite/adb/adb.exe`（vivo pcsuite 自带，协议版本 41）
- 设备：iQOO V2536A，序列号 `10AG173AUF0024Z`
- 截图：
  ```bash
  cd /mnt/d/apps/pcsuite/adb && ./adb.exe exec-out screencap -p > /tmp/now.png
  ```
- 安装 APK：
  ```bash
  cd /mnt/d/apps/pcsuite/adb && ./adb.exe install -r <apk 路径>
  ```
- 点击 / 输入：`./adb.exe shell input tap <x> <y>`、`./adb.exe shell input text <text>`
- adb server 版本不匹配（client 40 / server 41）时它自己会重启 server，忽略即可。
- 确实连不上时先检查 USB 与开发者调试；不要直接回复「设备没连上」。

### 无线调试（荣耀 Magic4 Pro）

手机与 Windows 在同一 Wi-Fi 时可用无线调试。pcsuite 的 `adb.exe` 版本太旧，没有 `pair` 子命令，改用 SDK 自带的 Linux adb：

```bash
ADB=/home/tutu/Android/Sdk/platform-tools/adb
```

手机上「无线调试」页会分别给出 **配对端口 + 配对码** 和 **连接端口**，两个端口不同：

```bash
$ADB pair <手机 IP>:<配对端口> <六位配对码>
$ADB connect <手机 IP>:<连接端口>
$ADB devices -l
```

当前示例（2026-11-15）：

```bash
$ADB pair 192.168.0.107:37693 650109
$ADB connect 192.168.0.107:41485
```

- 设备型号 `LGE-AN10`（Honor Magic4 Pro）。操作时用 `-s <IP>:<端口>` 指定，避免和 USB 上的 iQOO 混淆。
- 每次关闭再打开无线调试，端口和配对码都会变，IP 换网络也会变；以手机页面显示为准。
- 荣耀上装的是 debug 签名包，正式 release APK 无法 `install -r` 覆盖。要保留数据验证 release 形态，先用 debug 证书重签 release APK：
  ```bash
  /home/tutu/Android/Sdk/build-tools/36.0.0/apksigner sign \
    --ks ~/.android/debug.keystore --ks-pass pass:android \
    --key-pass pass:android --ks-key-alias androiddebugkey \
    --in app-release.apk --out app-release-debugsigned.apk
  ```
- 大包用 `adb push` 到 `/data/local/tmp/` 再 `pm install -r`，比 `adb install` 流式传输快很多。
- 覆盖安装（同签名）**不会**掉无障碍授权，会掉的是 `am force-stop`、签名变化（debug ↔ release 互装）、以及 ROM 清理进程。`tool/install_android.sh` 会在装完按「force-stop → 写回两条 settings → 启动」自动恢复，并打印服务是否真的绑定。
- 手动恢复（脚本不可用时）要先停再写，否则可能停在「设置里有、实际没绑定」：
  ```bash
  $ADB -s <IP>:<端口> shell \
    "am force-stop com.tuxjie.flowledger; \
     settings put secure enabled_accessibility_services com.tuxjie.flowledger/com.tuxjie.flowledger.capture.PaymentPageCaptureService; \
     settings put secure accessibility_enabled 1"
  ```
  校验看 `dumpsys accessibility` 的 `Bound services` 里有没有 `PaymentPageCaptureService`，只看设置值不够。

Flutter 不在默认 `PATH` 里，用绝对路径 `/home/tutu/flutter/bin/flutter`。

## 工作区

仓库有多个 worktree，UI 改动可能不在当前目录：

- `auto_billing`：master
- `auto_billing-account-mgmt`：`feature/account-management`
- `auto_billing-wechat-transfer`：`feature/wechat-transfer-state-machine`（微信转账状态机与相关弹层）
