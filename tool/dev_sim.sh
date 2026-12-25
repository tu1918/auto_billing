#!/usr/bin/env bash
# iPhone 模拟器唯一入口：用常驻 `flutter run`（debug）构建、安装、启动 App，
# 改完代码热重载秒级生效。覆盖安装走 `simctl install`，**不卸载 App、不清数据容器**；
# 只有显式 `fresh` 才会先卸载（会清空模拟器内数据）。
#
# 用法：
#   tool/dev_sim.sh [start] [附加的 flutter run 参数...]   # 构建 → 安装 → 启动 → 截图，并保持常驻
#   tool/dev_sim.sh reload                                # 热重载（SIGUSR1），成功后自动截图
#   tool/dev_sim.sh restart                               # 热重启（SIGUSR2），成功后自动截图
#   tool/dev_sim.sh shot [png 路径]                        # 手动截图
#   tool/dev_sim.sh status                                # 查看常驻进程状态
#   tool/dev_sim.sh stop                                  # 停止常驻进程
#   tool/dev_sim.sh fresh                                 # 卸载 App 后干净重装（会清空模拟器内数据）
#
# 环境变量：
#   SIMULATOR_NAME   模拟器名字，默认 "iPhone 17"
#   SIMULATOR_UDID   模拟器 UDID（优先于名字）
#   BUNDLE_ID        App Bundle ID，默认 online.jjji.flowledger
#   FLUTTER          flutter 可执行文件，默认自动查找
#   SCREENSHOT       截图输出路径；默认 /tmp/ios-sim-<name>.png
#   NO_SHOT          设为 1 时 start/reload/restart 后不自动截图
#   DEV_SIM_BOOT_WAIT  等待首次构建并启动的秒数，默认 600
#   DEV_SIM_WAIT       等待热重载/热重启完成的秒数，默认 60
#   DEV_SIM_SETTLE     启动后等首帧再截图的秒数，默认 5
#   DEV_SIM_EXTRA_ARGS 追加给 flutter run 的参数（例如 --dart-define=FOO=1）
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

SIMULATOR_NAME="${SIMULATOR_NAME:-iPhone 17}"
SCREENSHOT="${SCREENSHOT:-/tmp/ios-sim-${SIMULATOR_NAME// /-}.png}"
NO_SHOT="${NO_SHOT:-0}"
BOOT_WAIT="${DEV_SIM_BOOT_WAIT:-600}"
RELOAD_WAIT="${DEV_SIM_WAIT:-60}"
DEV_SIM_EXTRA_ARGS="${DEV_SIM_EXTRA_ARGS:-}"
BUNDLE_ID="${BUNDLE_ID:-online.jjji.flowledger}"
SETTLE="${DEV_SIM_SETTLE:-5}"

STATE_DIR="$ROOT/.dart_tool/dev_sim"
PID_FILE="$STATE_DIR/flutter.pid"
UDID_FILE="$STATE_DIR/udid"
LOG="$STATE_DIR/run.log"

# Dart 编译错误/热重载失败：编译错误形如 lib/xxx.dart:12:3: Error: ...
DART_FAIL_RE='\.dart:[0-9]+:[0-9]+: Error:|Reload rejected|Reload failed|Try again after fixing|Failed to hot reload|Compilation failed'
# 首次启动时构建失败：除了上面的编译错误，还可能是 Xcode/Gradle 构建失败。
BUILD_FAIL_RE="$DART_FAIL_RE"'|Xcode build failed|Could not build|Error launching application|Failed to build'

FLUTTER="${FLUTTER:-flutter}"
if ! command -v "$FLUTTER" >/dev/null 2>&1; then
  for candidate in \
    "$HOME/flutter/bin/flutter" \
    /opt/homebrew/bin/flutter \
    /usr/local/bin/flutter; do
    if [ -x "$candidate" ]; then
      FLUTTER="$candidate"
      break
    fi
  done
fi
if ! command -v "$FLUTTER" >/dev/null 2>&1; then
  echo "找不到 flutter；设置 FLUTTER 或把 flutter 放进 PATH。" >&2
  exit 1
fi
if ! command -v xcrun >/dev/null 2>&1; then
  echo "找不到 xcrun；请先安装 Xcode 并执行 xcode-select --install。" >&2
  exit 1
fi

find_udid() {
  xcrun simctl list devices available --json |
    /usr/bin/python3 -c '
import json, sys

name = sys.argv[1]
devices = json.load(sys.stdin)["devices"]
for runtime, items in devices.items():
    for item in items:
        if item.get("name") == name and item.get("isAvailable", True):
            print(item["udid"])
            raise SystemExit(0)
raise SystemExit(1)
' "$1"
}

resolve_udid() {
  if [ -n "${SIMULATOR_UDID:-}" ]; then
    printf '%s\n' "$SIMULATOR_UDID"
    return 0
  fi
  find_udid "$SIMULATOR_NAME"
}

# 读取当前常驻进程 PID；进程已不在（或 pid 文件已被 flutter 删除）时返回 1。
running_pid() {
  [ -f "$PID_FILE" ] || return 1
  local pid
  pid="$(cat "$PID_FILE" 2>/dev/null | tr -d '[:space:]')"
  [ -n "$pid" ] || return 1
  kill -0 "$pid" 2>/dev/null || return 1
  printf '%s\n' "$pid"
}

# 等待日志从 from_line 之后命中成功/失败正则；输出新增日志。返回 0 成功 / 1 失败 / 2 超时。
# 失败先判、成功后判；失败/成功都用 grep -E 整行匹配，避免被设备 syslog 噪声误触发。
wait_log() {
  local from_line="$1" timeout="$2" ok_re="$3" fail_re="$4"
  local deadline=$(( $(date +%s) + timeout )) chunk="" hit=""
  while [ "$(date +%s)" -le "$deadline" ]; do
    chunk="$(tail -n "+$((from_line + 1))" "$LOG" 2>/dev/null || true)"
    if [ -n "$chunk" ] && [ -n "$fail_re" ]; then
      hit="$(printf '%s\n' "$chunk" | grep -E -m 1 "$fail_re" || true)"
      if [ -n "$hit" ]; then printf '%s\n' "$chunk"; return 1; fi
    fi
    if [ -n "$chunk" ]; then
      hit="$(printf '%s\n' "$chunk" | grep -E -m 1 "$ok_re" || true)"
      if [ -n "$hit" ]; then printf '%s\n' "$chunk"; return 0; fi
    fi
    sleep 0.3
  done
  printf '%s\n' "$chunk"
  return 2
}

# 从日志片段里筛出有用的行（过滤设备 syslog 噪声）。
log_digest() {
  printf '%s\n' "$1" |
    grep -E 'Reloaded|Restarted|Performing hot reload|Reload rejected|Reload failed|Try again|\.dart:[0-9]+:[0-9]+: (Error|Warning)|Error:|Exception|Failed|Could not build|Xcode build failed' |
    tail -n 30 || true
}

take_shot() {
  local out="${1:-$SCREENSHOT}" udid
  udid="$(cat "$UDID_FILE" 2>/dev/null || true)"
  [ -n "$udid" ] || udid="$(resolve_udid)"
  xcrun simctl io "$udid" screenshot "$out" >/dev/null
  printf '%s\n' "$out"
}

cmd_start() {
  local pid
  if pid="$(running_pid)"; then
    echo "已有常驻进程在运行（PID ${pid}）。改完代码直接：tool/dev_sim.sh reload"
    return 0
  fi
  mkdir -p "$STATE_DIR"
  rm -f "$PID_FILE"

  local udid
  udid="$(resolve_udid || true)"
  if [ -z "$udid" ]; then
    echo "找不到名为「${SIMULATOR_NAME}」的可用模拟器；用 xcrun simctl list devices available 查看，或设置 SIMULATOR_UDID。" >&2
    return 1
  fi
  printf '%s\n' "$udid" > "$UDID_FILE"

  echo "==> 模拟器: $SIMULATOR_NAME ($udid)"
  local state
  state="$(xcrun simctl list devices available --json |
    /usr/bin/python3 -c '
import json, sys

udid = sys.argv[1]
for items in json.load(sys.stdin)["devices"].values():
    for item in items:
        if item["udid"] == udid:
            print(item.get("state", "Unknown"))
            raise SystemExit(0)
' "$udid")"
  if [ "$state" != "Booted" ]; then
    echo "==> 启动模拟器"
    xcrun simctl boot "$udid" >/dev/null 2>&1 || true
  fi
  xcrun simctl bootstatus "$udid" -b >/dev/null

  echo "==> flutter run -d ${udid}（首次构建需要几分钟，之后热重载是秒级）"
  : > "$LOG"
  # shellcheck disable=SC2086
  nohup "$FLUTTER" run -d "$udid" --pid-file "$PID_FILE" $DEV_SIM_EXTRA_ARGS "$@" \
    >>"$LOG" 2>&1 </dev/null &
  disown 2>/dev/null || true

  local from_line=0 rc=0
  wait_log "$from_line" "$BOOT_WAIT" 'Flutter run key commands' "$BUILD_FAIL_RE" >/dev/null || rc=$?
  if [ "$rc" -ne 0 ]; then
    echo "启动失败或超时，日志尾部（完整日志：${LOG}）：" >&2
    tail -n 40 "$LOG" >&2 || true
    exit 1
  fi
  echo "==> 已启动并在运行，PID $(cat "$PID_FILE" 2>/dev/null || echo '?')"
  echo "    日志: $LOG"
  if [ "$NO_SHOT" != "1" ]; then
    sleep "$SETTLE"
    local shot
    shot="$(take_shot)"
    echo "==> 截图: $shot"
  fi
  echo "    后续：改代码 → tool/dev_sim.sh reload → 看截图；详见 tool/dev_sim.sh status"
}

signal_and_wait() {
  local sig="$1" ok_re="$2" fail_re="$3" label="$4"
  local pid
  if ! pid="$(running_pid)"; then
    echo "没有在运行的常驻进程；先执行：tool/dev_sim.sh" >&2
    exit 1
  fi
  local from_line start_ts rc=0 chunk
  from_line="$(wc -l < "$LOG" | tr -d '[:space:]')"
  start_ts="$(date +%s)"
  kill -"$sig" "$pid"
  chunk="$(wait_log "$from_line" "$RELOAD_WAIT" "$ok_re" "$fail_re")" || rc=$?
  local elapsed=$(( $(date +%s) - start_ts ))
  if [ "$rc" -ne 0 ]; then
    echo "==> ${label}失败（${elapsed}s），相关日志：" >&2
    log_digest "$chunk" >&2
    echo "完整日志: $LOG" >&2
    exit 1
  fi
  echo "==> ${label}完成（${elapsed}s）"
  log_digest "$chunk" | grep -E 'Reloaded|Restarted|Performing' | tail -n 2 || true
  if [ "$NO_SHOT" != "1" ]; then
    local shot
    shot="$(take_shot)"
    echo "==> 截图: $shot"
  fi
}

cmd_reload() {
  signal_and_wait USR1 'Reloaded ([0-9]+ of [0-9]+ libraries|[0-9]+ libraries)' "$DART_FAIL_RE" "热重载"
}

cmd_restart() {
  signal_and_wait USR2 'Restarted application in [0-9]+' "$DART_FAIL_RE" "热重启"
}

cmd_shot() {
  local out="${1:-$SCREENSHOT}"
  if ! running_pid >/dev/null; then
    echo "没有在运行的常驻进程；截图仅能拍到模拟器当前画面。" >&2
  fi
  local shot
  shot="$(take_shot "$out")"
  echo "==> 截图: $shot"
}

cmd_status() {
  local pid udid
  udid="$(cat "$UDID_FILE" 2>/dev/null || true)"
  [ -n "$udid" ] || udid="$(resolve_udid || true)"
  if pid="$(running_pid)"; then
    echo "运行中：PID ${pid}，模拟器 $SIMULATOR_NAME ($udid)"
    echo "日志: $LOG"
    echo "最近输出："
    tail -n 5 "$LOG" | sed 's/^/  /'
  else
    echo "未运行。启动：tool/dev_sim.sh"
    if [ -f "$LOG" ]; then
      echo "上次日志尾部（${LOG}）："
      tail -n 5 "$LOG" | sed 's/^/  /'
    fi
  fi
}

cmd_stop() {
  local pid
  if ! pid="$(running_pid)"; then
    echo "没有在运行的常驻进程。"
    rm -f "$PID_FILE"
    return 0
  fi
  echo "==> 停止常驻进程 PID $pid"
  kill -TERM "$pid" 2>/dev/null || true
  local i=0
  while [ "$i" -lt 50 ] && kill -0 "$pid" 2>/dev/null; do
    sleep 0.2
    i=$((i + 1))
  done
  if kill -0 "$pid" 2>/dev/null; then
    kill -KILL "$pid" 2>/dev/null || true
  fi
  rm -f "$PID_FILE"
  echo "==> 已停止"
}

cmd_fresh() {
  local udid
  if running_pid >/dev/null; then
    echo "==> 先停掉常驻进程"
    cmd_stop
  fi
  udid="$(resolve_udid || true)"
  if [ -z "$udid" ]; then
    echo "找不到名为「${SIMULATOR_NAME}」的可用模拟器；用 xcrun simctl list devices available 查看，或设置 SIMULATOR_UDID。" >&2
    return 1
  fi
  echo "==> fresh：卸载 ${BUNDLE_ID}（会清空模拟器内数据）"
  xcrun simctl terminate "$udid" "$BUNDLE_ID" >/dev/null 2>&1 || true
  xcrun simctl uninstall "$udid" "$BUNDLE_ID" >/dev/null 2>&1 || true
  cmd_start "$@"
}

action="${1:-start}"
case "$action" in
  start) shift || true; cmd_start "$@" ;;
  fresh) shift || true; cmd_fresh "$@" ;;
  reload) cmd_reload ;;
  restart) cmd_restart ;;
  shot) shift || true; cmd_shot "$@" ;;
  status) cmd_status ;;
  stop) cmd_stop ;;
  -h|--help|help)
    awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "${BASH_SOURCE[0]}"
    ;;
  *)
    echo "未知动作：$action" >&2
    echo "用法：tool/dev_sim.sh [start|reload|restart|shot|status|stop|fresh]" >&2
    exit 1
    ;;
esac
