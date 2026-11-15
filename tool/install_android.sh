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

PACKAGE="com.tuxjie.flowledger"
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
  "$adb" install -r -d "$(wslpath -w "$win_apk")"
  rm -f "$win_apk"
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
  "$adb" install --no-streaming -r -d "$APK"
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
if [ "${USE_WSL_ADB:-}" = "1" ]; then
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
build_apk

if [ "${USE_WSL_ADB:-}" = "1" ]; then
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
