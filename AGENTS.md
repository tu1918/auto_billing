# AGENTS.md

`auto_billing` 是 Flutter 项目（iOS + Android），主开发机是 macOS，Android 真机调试在 WSL2 侧。

## 页面规范

- 新增或改动页面前先读 [`docs/ui-page-guidelines.md`](docs/ui-page-guidelines.md)：仓库级页面规范，定义统一的全局布局（L0 背景 / L1 内容 / L2 液态玻璃操作层 / L3 临时浮层）、页面类型结构与页面按钮规范。
- 页面按钮硬规则：液态玻璃操作层独立一层、与底部内容页隔离；按钮的变换效果（按压膨胀、形变、展开/收起、更多操作开合等）只在操作层实现和渲染；这一层只管主体液态玻璃组件，不管卡片/弹层里的小控件；页面级操作统一复用首页同款组件与行为（`LedgerAppBar` + `PageToolbar` + `GlassButtonGroupItem.menu`），不得用 Material `PopupMenuButton` / `IconButton` / FAB 另起一套。
- 落地顺序：先统一全局布局，再迁移页面按钮/更多操作；规范第 1.4 节列了当前代码的偏差与迁移目标。
- 细化文档 [`docs/ios-liquid-glass-settings-design.md`](docs/ios-liquid-glass-settings-design.md) 仅作材质、设置行与选择行参考；涉及页面外壳、全局布局与页面按钮时以 `ui-page-guidelines.md` 为准。

## 子代理模型

- 所有子代理默认使用 `qwen/qwen3.5-9b`（本地 LM Studio 上的 Qwen 3.5）。
- 启动子代理时不要主动传 `model` 覆盖；省略 `model`，让 `~/.codex/config.toml` 中的 `[agents] default_subagent_model` 生效。
- 只有用户在具体任务中明确指定其他模型时，才传 `model` 和 `reasoning_effort` 覆盖。
- 不要仅因为任务复杂就自行升级到 `deepseek-v4-pro`。

## 测试规范（每个需求 / bug fix 都要落成用例）

**硬规则：任何需求或 bug fix，交付前都必须把它拆成若干条可断言的测试用例；只写实现不补用例，视为没做完。** 用例是这次改动的「效果快照」，防止后续迭代把已经修好的行为改回去。

### 拆用例的顺序

1. **先拆后写**：拿到需求 / bug 描述后，先把「用户能感知的行为」逐条列出来（例：切换托盘页签后图标播放激活动画、动画中途处于未播完状态、动画结束后停在完整轮廓），每条行为对应一个断言点。
2. **再定层级**：按行为性质选目录，不要把所有断言都塞进一个文件。
3. **最后实现**：让实现去满足这些断言，而不是先写实现再补测。

### 用例分层与放置位置

| 行为性质 | 放哪 | 写法要点 |
| --- | --- | --- |
| 领域模型、金额/日期/状态推导 | `test/domain/`、`test/application/` | 纯函数式断言，不依赖 Flutter 绑定 |
| 页面、组件、交互与状态流转 | `test/ui/` | `testWidgets`，用 `find.byKey(ValueKey(...))` 定位 |
| 跨页面端到端链路（导入、记账、托盘、权限） | `integration_test/` | 在 iPhone 17 模拟器上跑，用 `tool/sim_test.sh` |

### 覆盖要求

- 每个需求 / bug fix **至少 2 条用例**，并且必须包含：
  - **主路径**：需求描述的那件事确实生效；
  - **回归保护**：这次修掉的 bug（或改动的关键行为）被钉住，改回去就红。
- 边界 / 异常分支（空数据、极值、失败重试、权限拒绝）能覆盖就覆盖；实在覆盖不到，在最终说明里写清原因。
- **bug fix 必须是「先红后绿」**：先写一条在修复前会失败的用例，确认它确实能复现这个 bug，再改实现让它变绿。
- 涉及动画、时长、手势的用例，用 `tester.pump(Duration(...))` 精确推进时间点断言中间态（如「200ms 时进度在 0 与 1 之间」），不要只断言最终态，也不要用 `pumpAndSettle` 掩盖时长。
- 一个用例只钉一件事；同一批行为可以放在同一个 `testWidgets` 里，但断言之间要互相独立、失败信息能定位到具体行为。

### 命名与位置

- 测试文件名跟被测对象一致：`test/ui/home_page_test.dart`、`test/domain/budget_model_test.dart`。
- 用例名用中文描述行为（例：`托盘页签激活时播放图标动画`），别用 `test1` / `works`。
- 新增集成测试文件名带场景词（例：`integration_test/tray_glyph_timing_test.dart`）。

### 与开发链路的关系

- 静态检查前先跑一遍**本次新增/受影响的用例**，确认是绿的，再跑全量 `flutter test`。
- 模拟器验收里手动点过、并且能自动化的链路，尽量顺手固化成 `integration_test` 用例，下次回归就不用再手动点。
- 提交时**实现与用例在同一个 commit**，一次提交只对应一件事。
- 最终汇报里要写清：这次新增了哪几个用例文件、分别钉住什么行为。

## 开发流程规范

标准链路：**基线确认 → 拆用例 → 开发 → 静态检查 → iPhone 17 模拟器验收 → 提交 → 回归 master**。

其中「拆用例」不能省：先按上面的《测试规范》把需求 / bug 拆成可断言的行为清单，再动手改实现。

### 1. 开始前确认基线

```bash
git status --short --branch
git worktree list
```

- 工作区干净：继续在当前基线上开发。
- 工作区不干净：先询问用户如何处理未提交改动（提交还是暂存/搁置），再询问本次开发用新工作树还是直接在当前分支上做，得到答复后再开始。
- 不要在别人正在使用的分支或工作树上直接改代码。

### 2. 拆用例（不可跳过）

按《测试规范》把这次需求 / bug 拆成行为清单，并落成用例文件：

```bash
# 领域 / 应用层
flutter test test/domain/xxx_test.dart
# 页面 / 交互层
flutter test test/ui/xxx_test.dart
```

- 每个需求 / bug fix 至少 2 条用例，且必须含「主路径」+「回归保护」。
- **bug fix 先写会失败的用例**，确认它能复现问题，再改实现（先红后绿）。
- 只写实现、没写用例，就回到这一步补齐，不要留到以后。

### 3. 开发

- UI / 交互 / 业务逻辑改动默认在独立分支或独立 worktree 上做，分支名用 `feature/xxx` 或 `codex/xxx`。
- 只改当前任务需要的文件，不顺手重构无关代码。
- 改动完成后先跑静态检查：

  ```bash
  flutter analyze   # 不能有新增的 error / warning
  flutter test      # 必须全绿
  ```

  仓库现存一批 `info` 级别提示（`material.dart` 弃用等），`flutter analyze` 因此退出码非 0，判定标准是**本次改动没有引入新的 error / warning**，不要顺手去清理历史提示。`flutter test` 有失败必须修到全绿；确实无法通过时，在最终说明里写清是哪一项、为什么失败。

### 4. iPhone 17 模拟器验收（必须）

**不允许只靠代码或 `flutter analyze` 判断效果。** 任何涉及界面、交互、数据展示的改动，都要在 iPhone 17 模拟器上实际跑一遍，确认和需求一致（布局不错位、交互可用、数据正确、没有红屏/报错）。

```bash
tool/dev_sim.sh             # 构建 → 安装 → 启动 → 截图，并保持常驻热重载
```

模拟器只有 `tool/dev_sim.sh` 这一个入口：它用 `flutter run` 覆盖安装（`simctl install`，**不卸载 App、不清数据容器**），启动后截图到 `/tmp/ios-sim-iPhone-17.png`。改完代码不用重新构建安装，`reload` 即可。随后：

- 打开截图逐屏确认：`open /tmp/ios-sim-iPhone-17.png`
- 需要真实交互时：`open -a DeviceHub`（Xcode 27 起已没有 `Simulator.app`，模拟器画面在 Device Hub 窗口里），在模拟器里手动点按；重新截图用
  ```bash
  xcrun simctl io A5067DAC-5131-4EC0-8F09-B5F386E7C883 screenshot /tmp/now.png
  ```
- 有报错先看日志：
  ```bash
  xcrun simctl spawn A5067DAC-5131-4EC0-8F09-B5F386E7C883 log show --last 2m --predicate 'process == "Runner"'
  ```

验收标准（全部满足才算通过）：

- 改动涉及的页面都能打开，没有红屏、报错弹窗、布局溢出；
- 交互链路能走通（点击、筛选、增删改、保存后回读）；
- 数据展示符合预期（金额、日期、分类、状态等）；
- 深浅色 / 大字体等边界情况若受影响，也要看一眼。

验收不通过时：改代码 → `tool/dev_sim.sh reload`（Dart 改动）/ `tool/dev_sim.sh restart`（需要重跑 main）/ 原生或资源改动 `tool/dev_sim.sh stop && tool/dev_sim.sh` → 再看截图，不要凭想象宣布完成。

```bash
tool/dev_sim.sh             # 启动常驻 flutter run（debug），没有常驻进程时构建安装并截图
tool/dev_sim.sh reload      # 改完代码执行：秒级热重载，成功后自动截图到 /tmp/ios-sim-iPhone-17.png
tool/dev_sim.sh restart     # 热重启
tool/dev_sim.sh shot [png]  # 手动截图
tool/dev_sim.sh status      # 查看常驻进程与最近日志
tool/dev_sim.sh stop        # 停止常驻进程
tool/dev_sim.sh fresh       # 卸载 App 后干净重装（会清空模拟器内数据，仅在需要时用）
```

编译/热重载错误会在 1 秒内报出行号并返回非 0 退出码。`dev_sim.sh` 既是开发期热重载工具，也是模拟器验收的唯一流程，不再有单独的「安装脚本」；常驻进程还在时重复执行 start 只会提示 PID，不会重新装。

### 5. 提交

- 验收通过后再提交，提交信息用中文 + Conventional Commits 前缀，与仓库既有风格一致：
  - `feat(ui): 流水筛选改为下拉菜单`
  - `fix(capture): 复核过的合并组不再把待入账卡片钉住`
  - `docs(agents): 补充 iPhone 17 模拟器验收流程`
- 一次提交只对应一件事；不要把无关文件（构建产物、临时脚本、日志）带进提交。
- **实现与配套用例在同一个 commit**；没有用例的需求 / bug fix 不允许提交。
- 提交前再确认一次 `git status`，确认待提交内容就是本次改动（含用例文件）。
- 提交信息里带上用例影响面，方便回归时定位（例：`fix(ui): 托盘动画时长过长（新增 tray_glyph_timing_test）`）。


### 6. 回归 master

提交完成后，把改动合并回 master，并在 master 上再验一次。

```bash
# 1) 回到 master，先确认干净
git checkout master
git status --short --branch

# 2) 合并功能分支（有冲突先解决，解决后重跑第 3 ~ 4 步）
git merge --no-ff <feature-branch>

# 3) 在 master 上复验：静态检查 + 用例 + 模拟器验收
flutter analyze
flutter test
tool/dev_sim.sh
open /tmp/ios-sim-iPhone-17.png

# 有新增集成用例时，在 master 上再跑一次
tool/sim_test.sh integration_test/xxx_test.dart

# 4) 验收通过再推送
git push origin master
```

- master 上验收失败：不要推送，回到功能分支修，重新走第 2 ~ 6 步（补用例 → 改实现 → 复验）。
- 用完的工作树及时清理，避免堆积：
  ```bash
  git worktree remove <worktree 路径>
  ```
- 回归完成后，向用户汇报：改了什么、新增了哪几个用例文件（分别钉住什么行为）、在 iPhone 17 模拟器上确认了哪些页面、master 提交号。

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

Flutter 不在默认 `PATH` 里：WSL 侧用 `/home/tutu/flutter/bin/flutter`，macOS 侧一般是 `/opt/homebrew/bin/flutter`。`tool/install_*.sh` 会自动查找，找不到时用 `FLUTTER=<路径>` 指定。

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

仓库用 worktree 并行开分支，UI 改动可能不在当前目录。以 `git worktree list` 的输出为准，常见的有：

- `auto_billing`：`master`（主线）
- `~/.codex/worktrees/<name>/auto_billing`：各类功能分支的工作树

约定：

- master 只接受已验收的合并结果，不在 master 上直接开发。
- 新功能优先开新 worktree，避免和其他任务互相污染。

## iOS 模拟器验收流程（iPhone 17）

本机可用模拟器（iOS 27.2）：

```bash
xcrun simctl list devices available
```

- `iPhone 17`：`A5067DAC-5131-4EC0-8F09-B5F386E7C883`（**默认验收机型**）
- `iPhone 18 Pro`：`A758E4CD-47BD-4D64-A3AA-2D8DACBD854E`
- 其他机型按需切换，脚本支持 `SIMULATOR_NAME` / `SIMULATOR_UDID`。

一条命令完成「构建 → 安装 → 启动 → 截图」（`flutter run` 覆盖安装，不卸载 App、不清数据容器）：

```bash
tool/dev_sim.sh
```

常用变体：

```bash
SIMULATOR_NAME="iPhone 18 Pro" tool/dev_sim.sh
SIMULATOR_UDID=A5067DAC-5131-4EC0-8F09-B5F386E7C883 tool/dev_sim.sh
SCREENSHOT=/tmp/flow.png tool/dev_sim.sh
tool/dev_sim.sh reload                                     # 改完代码秒级热重载 + 截图
tool/dev_sim.sh fresh                                      # 卸载清数据后重装（仅在确实需要时）
```

把实体 iPhone 上的账本数据搬到模拟器（`Library/Application Support` + UserDefaults）：

```bash
tool/migrate_ios_to_sim.sh          # 自动选唯一已连接真机；多台时加 --device <UDID>
```

模拟器里装的就是当前代码，先跑一次 `tool/dev_sim.sh` 再迁移；迁移后 `reload` 之外的重装都不会清掉这些数据。钥匙串里的 IMAP 授权码不随容器搬家，需要时在模拟器里重新填。

在模拟器上跑 `integration_test` 一律走 `tool/sim_test.sh`：

```bash
tool/sim_test.sh integration_test/rule_pages_tour_test.dart
```

`flutter drive` 和裸的 `flutter test integration_test/xxx.dart -d <模拟器>` 在 iOS 模拟器收尾时会把 App 整个卸载，数据容器一起被删（模拟器里的真实账本会丢）；`tool/sim_test.sh` 会先快照 App 数据，跑完发现 App 被卸了就装回来并还原数据，再用 `dev_sim.sh` 启动正常 debug 构建。

手动操作：

```bash
open -a DeviceHub                                   # 打开设备/模拟器窗口（Xcode 27 无 Simulator.app）
xcrun simctl boot A5067DAC-5131-4EC0-8F09-B5F386E7C883 # 启动（已启动会忽略）
xcrun simctl io A5067DAC-5131-4EC0-8F09-B5F386E7C883 screenshot /tmp/now.png
```

模拟器只是验收环境，不用来做签名相关的验证；签名/真机问题看上面的「iPhone 安装流程（macOS）」。
