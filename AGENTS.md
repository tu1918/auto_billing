# AGENTS.md

## 本机调试环境（WSL2）

Android 设备连在 **Windows 侧**，WSL 里的 `adb` 看不到设备。不要用 `adb devices` 为空来判断手机没连上。

- Windows adb：`/mnt/d/apps/pcsuite/adb/adb.exe`（vivo pcsuite 自带，协议版本 41）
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

Flutter 不在默认 `PATH` 里，用绝对路径 `/home/tutu/flutter/bin/flutter`。

## 工作区

仓库有多个 worktree，UI 改动可能不在当前目录：

- `auto_billing`：master
- `auto_billing-account-mgmt`：`feature/account-management`
- `auto_billing-wechat-transfer`：`feature/wechat-transfer-state-machine`（微信转账状态机与相关弹层）
