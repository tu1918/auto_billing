#!/usr/bin/env bash
# 构建最新 release 包，并通过 Tailscale Serve 交给 Android 手机浏览器下载安装。
#
# 用法：
#   ANDROID_SERIAL=<Tailscale 地址>:<无线调试端口> tool/install_android.sh
#   ANDROID_SERIAL=100.95.34.47:43687 BUILD_NUMBER=2010 tool/install_android.sh
#
# 环境变量：
#   ANDROID_SERIAL  无线 adb 设备；未设置时自动选择唯一已连接的 TCP 设备
#   BUILD_NUMBER    传给 flutter 的 --build-number
#   SERVE_PORT      Tailscale Serve 使用端口；默认自动选择未占用端口
#   WAIT_SECONDS    等待手机确认安装的时间，默认 900 秒
#   FLUTTER / ADB / TAILSCALE / PYTHON  指定工具路径
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

PACKAGE="online.jjji.flowledger"
ACCESSIBILITY_SERVICE="$PACKAGE/$PACKAGE.capture.PaymentPageCaptureService"
APK="build/app/outputs/flutter-apk/app-release.apk"
APK_DIR="$(dirname "$APK")"
WAIT_SECONDS="${WAIT_SECONDS:-900}"

die() {
  echo "错误：$*" >&2
  exit 1
}

FLUTTER="${FLUTTER:-flutter}"
if ! command -v "$FLUTTER" >/dev/null 2>&1 && [ -x "$HOME/flutter/bin/flutter" ]; then
  FLUTTER="$HOME/flutter/bin/flutter"
fi
command -v "$FLUTTER" >/dev/null 2>&1 || die "找不到 flutter；设置 FLUTTER。"

ADB="${ADB:-adb}"
command -v "$ADB" >/dev/null 2>&1 || die "找不到 adb；设置 ADB。"

TAILSCALE="${TAILSCALE:-tailscale}"
command -v "$TAILSCALE" >/dev/null 2>&1 || die "找不到 tailscale；设置 TAILSCALE。"

PYTHON="${PYTHON:-python3}"
command -v "$PYTHON" >/dev/null 2>&1 || die "找不到 python3；设置 PYTHON。"

sha256_file() {
  if command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | awk '{print $1}'
  else
    sha256sum "$1" | awk '{print $1}'
  fi
}

adb_state() {
  "$ADB" -s "$1" get-state 2>/dev/null | tr -d '\r' || true
}

resolve_device() {
  if [ -z "${ANDROID_SERIAL:-}" ]; then
    local candidates=() serial
    while IFS= read -r serial; do
      [ -n "$serial" ] && candidates+=("$serial")
    done < <(
      "$ADB" devices 2>/dev/null | tr -d '\r' |
        awk 'NR > 1 && $2 == "device" && $1 ~ /:/ {print $1}'
    )
    if [ "${#candidates[@]}" -eq 1 ]; then
      ANDROID_SERIAL="${candidates[0]}"
    elif [ "${#candidates[@]}" -gt 1 ]; then
      die "发现多个 TCP adb 设备：${candidates[*]}；用 ANDROID_SERIAL 指定目标。"
    else
      die "没有已连接的无线 adb 设备；先 adb connect <Tailscale 地址>:<端口>，或设置 ANDROID_SERIAL。"
    fi
  fi

  case "$ANDROID_SERIAL" in
    *:*) ;;
    *) die "ANDROID_SERIAL 必须是无线调试的 <地址>:<端口>，不能使用 USB 序列号。" ;;
  esac

  if [ "$(adb_state "$ANDROID_SERIAL")" != "device" ]; then
    echo "==> 连接无线 adb：$ANDROID_SERIAL"
    "$ADB" connect "$ANDROID_SERIAL" >/dev/null 2>&1 || true
  fi
  [ "$(adb_state "$ANDROID_SERIAL")" = "device" ] ||
    die "无法连接 Android 设备：$ANDROID_SERIAL"
  export ANDROID_SERIAL
}

device_apk_hash() {
  "$ADB" -s "$ANDROID_SERIAL" shell \
    "p=\$(pm path $PACKAGE | head -1 | cut -d: -f2); [ -n \"\$p\" ] && sha256sum \"\$p\"" \
    2>/dev/null | tr -d '\r' |
    awk 'NF {value=$1} END {if (value) print value}'
}

device_update_time() {
  "$ADB" -s "$ANDROID_SERIAL" shell "dumpsys package $PACKAGE 2>/dev/null" |
    tr -d '\r' |
    awk -F= '/lastUpdateTime=/ {value=$2} END {if (value) print value}'
}

build_release() {
  local args=(build apk --release --target-platform android-arm64)
  if [ -n "${BUILD_NUMBER:-}" ]; then
    args+=("--build-number=$BUILD_NUMBER")
  fi

  # 删除旧产物，保证后面提供的文件一定来自这一次构建。
  rm -f "$APK"
  echo "==> flutter ${args[*]}"
  "$FLUTTER" "${args[@]}"
  [ -s "$APK" ] || die "构建结束后仍找不到 ${APK}。"

  APK_SHA256="$(sha256_file "$APK")"
  [ "${#APK_SHA256}" -eq 64 ] || die "无法计算 APK SHA-256。"
  echo "==> 最新 release：$APK"
  echo "==> SHA-256：$APK_SHA256"
}

port_is_available() {
  "$PYTHON" - "$1" <<'PY'
import socket
import sys

sock = socket.socket()
try:
    sock.bind(("127.0.0.1", int(sys.argv[1])))
except OSError:
    raise SystemExit(1)
finally:
    sock.close()
PY
}

choose_serve_port() {
  local status="$($TAILSCALE serve status 2>&1 || true)"
  local candidate
  local candidates=()
  if [ -n "${SERVE_PORT:-}" ]; then
    candidates=("$SERVE_PORT")
  else
    candidates=(8000 8766 8767 8768 8769)
  fi

  for candidate in "${candidates[@]}"; do
    if printf '%s\n' "$status" |
      grep -Eq "(^|[:/])${candidate}([^0-9]|$)"; then
      if [ "$candidate" = "${SERVE_PORT:-}" ]; then
        die "Tailscale Serve 端口 $candidate 已被现有配置使用。"
      fi
      continue
    fi
    if port_is_available "$candidate"; then
      SERVE_PORT="$candidate"
      return 0
    fi
  done

  die "找不到可用的 Tailscale Serve 端口；用 SERVE_PORT 指定一个未被配置的端口。"
}

tailnet_dns_name() {
  "$TAILSCALE" status --json |
    "$PYTHON" -c 'import json, sys; print(json.load(sys.stdin)["Self"]["DNSName"].rstrip("."))'
}

HTTP_PID=""
SERVER_LOG=""
SERVE_CONFIGURED=0

cleanup() {
  trap - EXIT INT TERM HUP
  if [ -n "$HTTP_PID" ]; then
    kill "$HTTP_PID" 2>/dev/null || true
    wait "$HTTP_PID" 2>/dev/null || true
  fi
  if [ "$SERVE_CONFIGURED" = "1" ]; then
    "$TAILSCALE" serve --http="$SERVE_PORT" off >/dev/null 2>&1 || true
  fi
  [ -z "$SERVER_LOG" ] || rm -f "$SERVER_LOG"
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP

wait_for_install() {
  local deadline=$((SECONDS + WAIT_SECONDS))
  local current_hash="" current_update="" last_notice=0

  echo "==> 请在手机上确认系统安装提示；最多等待 ${WAIT_SECONDS} 秒。"
  while [ "$SECONDS" -lt "$deadline" ]; do
    current_hash="$(device_apk_hash || true)"
    current_update="$(device_update_time || true)"
    if [ "$current_hash" = "$APK_SHA256" ] &&
      [ -n "$current_update" ] &&
      [ "$current_update" != "$BEFORE_UPDATE" ]; then
      return 0
    fi

    if [ $((SECONDS - last_notice)) -ge 30 ]; then
      echo "==> 等待手机完成安装（${SECONDS}s）"
      last_notice="$SECONDS"
    fi
    sleep 2
  done

  echo "==> 超时：手机 APK 哈希=${current_hash}，更新时间=${current_update}" >&2
  echo "==> 期望哈希=${APK_SHA256}，安装前更新时间=${BEFORE_UPDATE}" >&2
  return 1
}

restore_accessibility() {
  echo "==> 恢复页面识别授权"
  "$ADB" -s "$ANDROID_SERIAL" shell am force-stop "$PACKAGE" >/dev/null 2>&1 || true
  "$ADB" -s "$ANDROID_SERIAL" shell settings put secure \
    enabled_accessibility_services "$ACCESSIBILITY_SERVICE" >/dev/null 2>&1 || true
  "$ADB" -s "$ANDROID_SERIAL" shell settings put secure accessibility_enabled 1 \
    >/dev/null 2>&1 || true
}

report_accessibility() {
  local granted bound
  granted="$(
    "$ADB" -s "$ANDROID_SERIAL" shell settings get secure accessibility_enabled \
      2>/dev/null | tr -d '\r'
  )"
  bound="$(
    "$ADB" -s "$ANDROID_SERIAL" shell dumpsys accessibility 2>/dev/null |
      tr -d '\r' |
      sed -n '/Bound services/,/Enabled services/p' |
      grep -c 'PaymentPageCaptureService' || true
  )"
  if [ "$granted" = "1" ] && [ "${bound:-0}" -gt 0 ]; then
    echo "==> 页面识别：已开启并绑定"
  else
    echo "==> 页面识别未就绪（授权=${granted:-?}，绑定=${bound:-0}）；" \
      "在系统「无障碍」里重新打开一次" >&2
  fi
}

resolve_device
echo "==> 设备：$ANDROID_SERIAL"

build_release

BEFORE_UPDATE="$(device_update_time || true)"
choose_serve_port
SERVER_LOG="$(mktemp "${TMPDIR:-/tmp}/flowledger-http.XXXXXX")"
"$PYTHON" -m http.server "$SERVE_PORT" --bind 127.0.0.1 \
  --directory "$APK_DIR" >"$SERVER_LOG" 2>&1 &
HTTP_PID=$!
sleep 1
kill -0 "$HTTP_PID" 2>/dev/null || die "临时 HTTP 服务启动失败：$SERVER_LOG"

echo "==> 启动临时 Tailscale Serve（端口 ${SERVE_PORT}）"
if ! "$TAILSCALE" serve --bg --http="$SERVE_PORT" "http://127.0.0.1:$SERVE_PORT"; then
  die "Tailscale Serve 配置失败。"
fi
SERVE_CONFIGURED=1

MAGIC_DNS="$(tailnet_dns_name)"
[ -n "$MAGIC_DNS" ] || die "无法读取当前设备的 Tailscale MagicDNS 名称。"
DOWNLOAD_URL="http://$MAGIC_DNS:$SERVE_PORT/app-release.apk?v=$APK_SHA256"

echo "==> 在手机浏览器中打开：$DOWNLOAD_URL"
"$ADB" -s "$ANDROID_SERIAL" shell am start -W \
  -a android.intent.action.VIEW \
  -c android.intent.category.BROWSABLE \
  -d "$DOWNLOAD_URL" >/dev/null

wait_for_install
echo "==> 安装校验通过：APK SHA-256 一致，更新时间已刷新"

sleep 2
restore_accessibility
echo "==> 启动 $PACKAGE"
"$ADB" -s "$ANDROID_SERIAL" shell monkey \
  -p "$PACKAGE" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
sleep 2
"$ADB" -s "$ANDROID_SERIAL" shell dumpsys package "$PACKAGE" 2>/dev/null |
  tr -d '\r' | grep -E 'versionCode|versionName|lastUpdateTime' | head -3 || true
report_accessibility
echo "==> 安装完成"
