# AGENTS.md

## 子代理模型

- 所有子代理默认使用 `qwen/qwen3.5-9b`（本地 LM Studio 上的 Qwen 3.5）。
- 启动子代理时不要主动传 `model` 覆盖；省略 `model`，让 `~/.codex/config.toml` 中的 `[agents] default_subagent_model` 生效。
- 只有用户在具体任务中明确指定其他模型时，才传 `model` 和 `reasoning_effort` 覆盖。
- 不要仅因为任务复杂就自行升级到 `deepseek-v4-pro`。

## 本机调试环境（WSL2）

Android 设备连在 **Windows 侧**，WSL 里的 `adb` 看不到 USB 设备；无线调试走 TCP，可以直接用 WSL 里的 Linux adb 连接。不要用 `adb devices` 为空来判断手机没连上。

- Windows adb（USB）：`/mnt/d/apps/pcsuite/adb/adb.exe`（vivo pcsuite 自带，协议版本 41）
- 设备：iQOO V2536A，序列号 `10AG173AUF0024Z`（日常机，尽量不要在它上面反复装包）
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

### 专用调试截图设备（USB，荣耀 Magic4 Pro）

这台是专门留给 agent 调试、看效果的设备；装包、截图、点按优先用它。

- 型号：Honor Magic4 Pro（`LGE-AN10`），序列号 `AXGE022504000238`
- 系统：Android 15（SDK 35），物理分辨率 1312x2848，当前 override 1148x2492，density 490
- 连接：USB 连 Windows，用 `-s` 指定设备：
  ```bash
  ADB='/mnt/d/apps/pcsuite/adb/adb.exe -s AXGE022504000238'
  $ADB shell getprop ro.product.model
  ```
- 截图：
  ```bash
  cd /mnt/d/apps/pcsuite/adb && \
    ./adb.exe -s AXGE022504000238 exec-out screencap -p > /tmp/now.png
  ```
- 安装：Windows 侧 adb **读不到 WSL 路径**，直接传 `/mnt/d/...` 或 `D:/...` 都可能失败。先把 APK 复制到 adb 目录，再用相对文件名：
  ```bash
  cp build/app/outputs/flutter-apk/app-release.apk /mnt/d/apps/pcsuite/adb/flow.apk
  cd /mnt/d/apps/pcsuite/adb && \
    ./adb.exe -s AXGE022504000238 install -r flow.apk
  ```
  大包可 `adb push flow.apk /data/local/tmp/flow.apk` 后 `pm install -r`。
- 这台机器装的是 **debug 签名包**，直接装 release 包会因签名不一致失败；要保留数据，先把 release APK 用 debug 证书重签（命令见下面的无线调试小节）。
- 该设备上旧的 `com.tuxjie.flowledger` 已有本地数据；重命名为 `online.jjji.flowledger` 后属于另一个应用，调试时不要卸载旧包。
- 荣耀息屏后会掉 USB adb（`adb devices` 在 `device` 和 `connecting` 之间抖）。安装前要打开「充电时保持亮屏」：
  ```bash
  ./adb.exe -s AXGE022504000238 shell \
    "input keyevent KEYCODE_WAKEUP; svc power stayon true; \
     settings put global stay_on_while_plugged_in 7"
  ```
  `tool/install_android.sh` 会在安装前自动执行这一步。
- 荣耀安装 APK 会弹「继续」「继续安装」两个确认框。`tool/install_android.sh` 会后台跑 `adb install`，同时用 `uiautomator dump` 找到按钮文字并自动点掉；不用再手点。
- `adb devices` 显示 `unauthorized` 时，看手机上的「允许 USB 调试」弹窗，勾选始终允许后重试。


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
- 大包用 `adb push` 到 `/data/local/tmp/` 再 `pm install -r`，比 `adb install` 流式传输快很多。**但无线 adb 连接累计约 16MB 后会断开**（报 `failed to read copy response: EOF`，随后端口被关闭）；大包改走下面的 Tailscale 下载。
- 无线调试端口在锁屏 / 空闲后会关闭。连续操作时保持屏幕常亮，或先执行：
  ```bash
  $ADB -s <IP>:<端口> shell "input keyevent KEYCODE_WAKEUP; \
    settings put system screen_off_timeout 2147483647"
  ```
- 覆盖安装（同签名）**不会**掉无障碍授权，会掉的是 `am force-stop`、签名变化（debug ↔ release 互装）、以及 ROM 清理进程。`tool/install_android.sh` 会在装完按「force-stop → 写回两条 settings → 启动」自动恢复，并打印服务是否真的绑定。
- 手动恢复（脚本不可用时）要先停再写，否则可能停在「设置里有、实际没绑定」：
  ```bash
  $ADB -s <IP>:<端口> shell \
    "am force-stop online.jjji.flowledger; \
     settings put secure enabled_accessibility_services online.jjji.flowledger/online.jjji.flowledger.capture.PaymentPageCaptureService; \
     settings put secure accessibility_enabled 1"
  ```
  校验看 `dumpsys accessibility` 的 `Bound services` 里有没有 `PaymentPageCaptureService`，只看设置值不够。

### 远程安装大 APK（Tailscale）

手机和开发机在同一个 tailnet 时，大 APK 不要走 adb 传输（尤其无线 adb 可能复制约 16MB 后断连），改让手机浏览器从开发机下载。adb 只负责唤起浏览器和安装后校验；覆盖安装必须保持签名一致，数据会保留。

1. 在最新 APK 所在目录启动只监听本机回环地址的 HTTP 服务，并保持该进程运行。macOS / Linux：
   ```bash
   cd build/app/outputs/flutter-apk
   python3 -m http.server 8000 --bind 127.0.0.1
   ```
   WSL 中如果由 Windows 的 Tailscale 转发，则保持原来的：
   ```bash
   python3 -m http.server 8000 --bind 0.0.0.0
   ```
2. 用 Tailscale Serve 把本机端口以 HTTP 暴露到 tailnet，并记下输出中的 MagicDNS URL：
   macOS / Linux：
   ```bash
   tailscale serve --bg --http=8000 http://127.0.0.1:8000
   tailscale serve status
   ```
   Windows 侧：
   ```bash
   TS='/mnt/c/Program Files/Tailscale/tailscale.exe'
   "$TS" serve --bg --http=8000 http://127.0.0.1:8000
   "$TS" serve status
   ```
   下载地址必须使用 `serve status` 打印的 `http://<开发机 MagicDNS 名>:8000/`，不要改成 `100.x.x.x` 形式的 Tailscale IP；Serve 按主机名匹配，当前版本直接用 IP 可能返回 404。后端必须写 `127.0.0.1`，不要写 WSL 的 `172.x` 地址：Serve 会接受配置但不转发数据。
3. 确认手机在 tailnet 且 `adb devices -l` 能看到无线调试连接，然后用系统浏览器 Intent 直接打开 APK：
   ```bash
   ADB_SERIAL=<手机 Tailscale IP>:<无线调试连接端口>
   DOWNLOAD_URL=http://<开发机 MagicDNS 名>:8000/app-release.apk
   adb -s "$ADB_SERIAL" shell am start -W \
     -a android.intent.action.VIEW \
     -c android.intent.category.BROWSABLE \
     -d "$DOWNLOAD_URL"
   ```
   手机浏览器会下载 APK，部分 ROM 下载完会自动进入安装器。确认覆盖安装并启动应用后，核对手机内 APK 与本机产物的 SHA-256：
   ```bash
   shasum -a 256 build/app/outputs/flutter-apk/app-release.apk
   adb -s "$ADB_SERIAL" shell \
     'p=$(pm path online.jjji.flowledger | head -1 | cut -d: -f2); sha256sum "$p"'
   ```
   两个哈希必须一致；`dumpsys package online.jjji.flowledger` 中的 `lastUpdateTime` 应已刷新。
4. 用完停掉第 1 步的 Python 进程，并删除临时 Serve 配置：
   ```bash
   tailscale serve --http=8000 off
   ```

Tailscale Serve 走 tailnet 内部转发，不需要额外开放防火墙端口。

Flutter 不在默认 `PATH` 里，用绝对路径 `/home/tutu/flutter/bin/flutter`。

### iPhone 安装流程（macOS）

实体 iPhone 的安装和验收按下面顺序执行；重点是先确认设备通道，再只用仓库脚本安装。

1. 确认安装基线和设备：
   ```bash
   git status --short --branch
   xcrun devicectl list devices
   ```
   实体 iPhone 需要处于 `physical` 且 `State: connected`。多台 iPhone 时必须显式传 `IOS_DEVICE_ID`。
2. 如果设备显示 `available (paired)` 但不是 `connected`，先用只读信息命令唤醒/建立通道，并检查开发者模式：
   ```bash
   xcrun devicectl device info details --device <UDID>
   ```
   确认 `Developer Mode Status: Enabled`、`Device State: connected`。必要时解锁手机、信任电脑或检查 USB 连接后重试。
3. 安装一律使用仓库脚本：
   ```bash
   tool/install_ios.sh
   # 或
   IOS_DEVICE_ID=<UDID> tool/install_ios.sh
   ```
   需要覆盖签名时才加：
   ```bash
   IOS_TEAM_ID=<team-id> tool/install_ios.sh
   ```
4. 标准流程是：`flutter build ios --release --no-codesign` → Xcode 自动签名 → `xcrun devicectl device install app` 覆盖安装 → 启动 App。不要手动重复这些步骤。
5. 验收时至少确认脚本输出 `App installed` 和 `Launched application`；如果只是要更新 App，不要执行卸载、重置、清理沙盒或删除 App Group 的操作。
6. **禁止对实体 iPhone 使用 `flutter install`**。它可能打印 `Uninstalling old version...` 并先卸载旧版本，导致 iOS 沙盒数据丢失。如果已经看到该输出，应立即停止，不要继续用其他命令“补救”。

## 工作区

仓库有多个 worktree，UI 改动可能不在当前目录：

- `auto_billing`：master
- `auto_billing-account-mgmt`：`feature/account-management`
- `auto_billing-wechat-transfer`：`feature/wechat-transfer-state-machine`（微信转账状态机与相关弹层）
- `auto_billing-retention-report`：`feature/retention-reports`（采集保留期与报表页）

## 开发流程规范

- 开始开发前，先用 `git status` 确认工作区状态是否干净。
- 工作区干净：继续在当前基线上开发。
- 工作区不干净：先询问用户如何处理未提交改动（提交还是暂存/搁置），再询问本次开发是用新工作树，还是直接在主线上进行，得到答复后再开始。
- 开发完成并验收通过后，提交本次改动。
