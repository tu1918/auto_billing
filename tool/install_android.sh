#!/usr/bin/env bash
# 把当前代码装到 Android 真机。
#
# 默认走 Windows 侧 adb：手机在 Windows 的本地 USB 上，不经过 usbip，传输最快。
# 找不到 Windows adb 时回退到 WSL 的 adb + usbip。
#
# 用法：
#   tool/install_android.sh
#   BUILD_NUMBER=2010 tool/install_android.sh
#   ADB=/mnt/c/Users/xxx/AppData/Local/Temp/platform-tools/adb.exe tool/install_android.sh
#   USE_WSL_ADB=1 BUSID=1-1 tool/install_android.sh
#
# 环境变量：
#   ADB            指定 adb 可执行文件
#   USE_WSL_ADB=1  强制使用 WSL 侧 adb（会按需 usbip attach）
#   BUSID          指定 usbipd 设备，例如 1-1；默认自动找 Android ADB 设备
#   BUILD_NUMBER   传给 flutter 的 --build-number
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

PACKAGE="online.jjji.flowledger"
ACCESSIBILITY_SERVICE="$PACKAGE/$PACKAGE.capture.PaymentPageCaptureService"
APK="build/app/outputs/flutter-apk/app-debug.apk"

FLUTTER="${FLUTTER:-flutter}"
if ! command -v "$FLUTTER" >/dev/null 2>&1 && [ -x "$HOME/flutter/bin/flutter" ]; then
  FLUTTER="$HOME/flutter/bin/flutter"
fi
if ! command -v "$FLUTTER" >/dev/null 2>&1; then
  echo "找不到 flutter；设置 FLUTTER 或把 flutter 放进 PATH。" >&2
  exit 1
fi

find_windows_adb() {
  if [ -n "${ADB:-}" ] && [ -x "$ADB" ]; then
    printf '%s\n' "$ADB"
    return 0
  fi
  local candidates=() d
  for d in \
    /mnt/d/apps/pcsuite/adb/adb.exe \
    /mnt/c/Users/*/AppData/Local/Temp/platform-tools/adb.exe \
    /mnt/c/Users/*/AppData/Local/Android/Sdk/platform-tools/adb.exe \
    /mnt/c/platform-tools/adb.exe \
    /mnt/c/Android/platform-tools/adb.exe; do
    [ -x "$d" ] && candidates+=("$d")
  done
  if [ ${#candidates[@]} -gt 0 ]; then
    ls -t "${candidates[@]}" | head -1
    return 0
  fi
  return 1
}

find_wsl_adb() {
  local d
  for d in \
    "$HOME/Android/Sdk/platform-tools/adb" \
    "$(command -v adb 2>/dev/null || true)"; do
    if [ -n "$d" ] && [ -x "$d" ]; then
      printf '%s\n' "$d"
      return 0
    fi
  done
  return 1
}

usbipd_android_busid() {
  command -v usbipd.exe >/dev/null 2>&1 || return 1
  usbipd.exe list 2>/dev/null |
    awk 'tolower($0) ~ /adb interface|android/ && $1 != "BUSID" {print $1; exit}'
}

attached_usbipd_busids() {
  command -v usbipd.exe >/dev/null 2>&1 || return 0
  usbipd.exe list 2>/dev/null | awk 'tolower($0) ~ /attached/ {print $1}'
}

first_device() {
  # Windows adb 输出 CRLF，不先去掉 \r 会把 "device" 读成 "device\r"。
  "$1" devices 2>/dev/null | tr -d '\r' |
    awk 'NR > 1 && $2 == "device" {print $1; exit}'
}

attach_to_wsl() {
  command -v usbipd.exe >/dev/null 2>&1 || return 0
  local busid="${BUSID:-$(usbipd_android_busid || true)}"
  if [ -z "$busid" ]; then
    echo "WSL adb 看不到设备，也自动找不到 usbipd BUSID；用 BUSID=1-1 指定。" >&2
    return 1
  fi
  echo "==> usbip attach $busid 到 WSL"
  usbipd.exe attach --wsl --busid "$busid"
}

build_apk() {
  local args=(build apk --debug --target-platform android-arm64)
  if [ -n "${BUILD_NUMBER:-}" ]; then
    args+=("--build-number=$BUILD_NUMBER")
  fi
  echo "==> flutter ${args[*]}"
  "$FLUTTER" "${args[@]}"
}

wait_for_device() {
  local adb="$1"
  local i
  for i in 1 2 3 4 5 6 7 8 9 10; do
    if [ -n "$(first_device "$adb")" ]; then
      return 0
    fi
    sleep 1
  done
  return 1
}

# 荣耀/华为息屏后会掉 USB adb；打开「充电时保持亮屏」。
keep_screen_awake() {
  "$adb" shell "input keyevent KEYCODE_WAKEUP; \
    svc power stayon true; \
    settings put global stay_on_while_plugged_in 7" >/dev/null 2>&1 || true
}

# 部分 ROM（荣耀/华为）在 adb install 时弹「继续」「继续安装」确认框。
# 按 uiautomator 里的按钮文字找坐标，不写死分辨率。
tap_installer_prompt() {
  local xml node bounds x1 y1 x2 y2 label
  xml="$("$adb" shell \
    'uiautomator dump /sdcard/window.xml >/dev/null 2>&1; cat /sdcard/window.xml' \
    2>/dev/null | tr -d '\r')"
  [ -n "$xml" ] || return 0
  node=""
  label=""
  for label in 继续安装 仍要安装 安装 继续; do
    node="$(printf '%s' "$xml" | tr '>' '\n' |
      grep -F "text=\"$label\"" | head -1 || true)"
    if [ -n "$node" ]; then
      break
    fi
  done
  [ -n "$node" ] || return 0
  bounds="$(printf '%s' "$node" |
    sed -n 's/.*bounds="\[\([0-9]*\),\([0-9]*\)\]\[\([0-9]*\),\([0-9]*\)\]".*/\1 \2 \3 \4/p')"
  [ -n "$bounds" ] || return 0
  read -r x1 y1 x2 y2 <<<"$bounds"
  "$adb" shell input tap "$(((x1 + x2) / 2))" "$(((y1 + y2) / 2))" \
    >/dev/null 2>&1 || true
  echo "==> 已点安装确认「${label}」"
}

# adb install 会被 ROM 的确认框挡住；后台跑安装，前台轮询并点掉弹框。
install_with_prompts() {
  local log rc pid i
  log="$(mktemp)"
  "$adb" install -r -d "$@" >"$log" 2>&1 &
  pid=$!
  for i in $(seq 1 180); do
    kill -0 "$pid" 2>/dev/null || break
    tap_installer_prompt
    sleep 1
  done
  rc=0
  wait "$pid" || rc=$?
  cat "$log"
  rm -f "$log"
  return "$rc"
}

install_with_windows_adb() {
  local adb="$1"
  # 手机若还挂在 WSL，Windows adb 看不到；先解绑回 Windows。
  local busid
  for busid in $(attached_usbipd_busids); do
    echo "==> usbip detach $busid（把手机还给 Windows）"
    usbipd.exe detach --busid "$busid" || true
  done
  if ! wait_for_device "$adb"; then
    echo "==> adb 看不到设备，重启 adb server 再试"
    "$adb" kill-server >/dev/null 2>&1 || true
    "$adb" start-server >/dev/null 2>&1 || true
  fi
  if ! wait_for_device "$adb"; then
    echo "Windows adb 看不到设备。检查 USB 调试授权，或运行：$adb devices -l" >&2
    return 1
  fi

  local win_temp win_temp_unix win_apk
  win_temp="$(powershell.exe -NoProfile -Command '[IO.Path]::GetTempPath()' | tr -d '\r')"
  win_temp_unix="$(wslpath -u "$win_temp")"
  win_apk="$win_temp_unix/flowledger-debug.apk"
  cp "$APK" "$win_apk"

  echo "==> adb install -r -d（Windows adb，本地 USB）"
  keep_screen_awake
  install_with_prompts "$(wslpath -w "$win_apk")"
  rm -f "$win_apk"
}

# 本机原生 adb（macOS / Linux 直连 USB），不经过 Windows 侧。
install_with_local_adb() {
  local adb="$1"
  if ! wait_for_device "$adb"; then
    echo "本机 adb 看不到设备：$adb devices -l" >&2
    return 1
  fi
  echo "==> adb install -r -d（本机 adb）"
  keep_screen_awake
  install_with_prompts "$APK"
}

install_with_wsl_adb() {
  local adb="$1"
  if [ -z "$(first_device "$adb")" ]; then
    attach_to_wsl || return 1
    sleep 2
  fi
  if ! wait_for_device "$adb"; then
    echo "WSL adb 看不到设备：$adb devices -l" >&2
    return 1
  fi
  echo "==> adb install --no-streaming -r -d（WSL adb / usbip）"
  keep_screen_awake
  install_with_prompts --no-streaming "$APK"
}

# 覆盖安装本身不会掉授权；会掉的是 force-stop（本脚本与部分 ROM 都会做）和
# 系统清理。先停干净再写回，否则服务可能停在「列表里有、实际没绑定」。
restore_accessibility() {
  echo "==> 恢复页面识别授权"
  "$adb" shell am force-stop "$PACKAGE" >/dev/null 2>&1 || true
  "$adb" shell settings put secure enabled_accessibility_services \
    "$ACCESSIBILITY_SERVICE" >/dev/null 2>&1 || true
  "$adb" shell settings put secure accessibility_enabled 1 >/dev/null 2>&1 || true
}

# 授权只是设置值：服务是否真的连上要看 Bound services。
report_accessibility() {
  local granted bound
  granted="$("$adb" shell settings get secure accessibility_enabled 2>/dev/null |
    tr -d '\r')"
  bound="$("$adb" shell dumpsys accessibility 2>/dev/null | tr -d '\r' |
    sed -n '/Bound services/,/Enabled services/p' |
    grep -c 'PaymentPageCaptureService' || true)"
  if [ "$granted" = "1" ] && [ "${bound:-0}" -gt 0 ]; then
    echo "==> 页面识别：已开启并绑定"
  else
    echo "==> 页面识别未就绪（授权=${granted:-?}，绑定=${bound:-0}）；" \
      "在系统「无障碍」里重新打开一次" >&2
  fi
}

adb=""
USE_LOCAL_ADB=0
if [ -n "${ADB:-}" ] && [ -x "$ADB" ] && [ "${ADB##*.}" != "exe" ]; then
  adb="$ADB"
  USE_LOCAL_ADB=1
elif [ "${USE_WSL_ADB:-}" = "1" ]; then
  adb="$(find_wsl_adb || true)"
  [ -n "$adb" ] || { echo "找不到 WSL adb。" >&2; exit 1; }
else
  adb="$(find_windows_adb || true)"
  if [ -z "$adb" ]; then
    echo "没找到 Windows adb，回退 WSL adb。"
    adb="$(find_wsl_adb || true)"
    [ -n "$adb" ] || { echo "找不到任何 adb。" >&2; exit 1; }
    USE_WSL_ADB=1
  fi
fi

echo "==> adb: $adb"
if [ -z "${ANDROID_SERIAL:-}" ]; then
  ANDROID_SERIAL="$(first_device "$adb" || true)"
  if [ -n "$ANDROID_SERIAL" ]; then
    export ANDROID_SERIAL
  fi
fi
if [ -n "${ANDROID_SERIAL:-}" ]; then
  echo "==> 设备: $ANDROID_SERIAL"
fi
build_apk

if [ "$USE_LOCAL_ADB" = "1" ]; then
  install_with_local_adb "$adb"
elif [ "${USE_WSL_ADB:-}" = "1" ]; then
  install_with_wsl_adb "$adb"
else
  install_with_windows_adb "$adb"
fi

restore_accessibility

echo "==> 启动 $PACKAGE"
"$adb" shell monkey -p "$PACKAGE" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
sleep 2
"$adb" shell dumpsys package "$PACKAGE" 2>/dev/null |
  grep -E 'versionCode|lastUpdateTime' | head -2 || true
report_accessibility
echo "==> 安装完成"
