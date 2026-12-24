#!/usr/bin/env bash
# 在 iPhone 模拟器上跑 integration_test / flutter drive 的安全入口：跑完不会把 App 和数据删掉。
#
# 背景：`flutter test integration_test/xxx.dart -d <模拟器>` 与 `flutter drive` 在 iOS 模拟器
# 上收尾时会把被测 App（online.jjji.flowledger）整个卸载，数据容器一起被删——模拟器里的
# 真实账本会一起没掉。本脚本在开跑前快照 App 数据，跑完发现 App 被卸了就重新装回
# `build/ios/iphonesimulator/Runner.app` 并还原数据；App 还在时也把快照还原（用例可能改
# 过托盘、隐私开关这类偏好）。最后用 dev_sim.sh 覆盖安装正常 debug 构建并启动 App
# （flutter test 留下的 Runner.app 是测试构建，直接启动会白屏）。
#
# 用法：
#   tool/sim_test.sh integration_test/rule_pages_tour_test.dart
#   tool/sim_test.sh integration_test/xxx_test.dart --dart-define=FOO=1
#
# 环境变量：
#   SIMULATOR_NAME   模拟器名字，默认 "iPhone 17"
#   SIMULATOR_UDID   模拟器 UDID（优先于名字）
#   BUNDLE_ID        App Bundle ID，默认 online.jjji.flowledger
#   FLUTTER          flutter 可执行文件，默认自动查找
#   KEEP_TEST_DATA   设为 1 时不还原数据快照（默认还原）
#   NO_RESTART       设为 1 时跑完不重新启动 App / dev_sim 常驻进程
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

SIMULATOR_NAME="${SIMULATOR_NAME:-iPhone 17}"
BUNDLE_ID="${BUNDLE_ID:-online.jjji.flowledger}"
KEEP_TEST_DATA="${KEEP_TEST_DATA:-0}"
NO_RESTART="${NO_RESTART:-0}"
WORK="$ROOT/.dart_tool/sim_test"

if [ $# -lt 1 ]; then
  echo "用法：tool/sim_test.sh <integration_test/xxx_test.dart> [flutter test 参数...]" >&2
  exit 2
fi

case "$1" in
  -h|--help)
    awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "${BASH_SOURCE[0]}"
    exit 0
    ;;
esac

TARGET="$1"
shift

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
  echo "找不到 xcrun；请先安装 Xcode。" >&2
  exit 1
fi

resolve_udid() {
  if [ -n "${SIMULATOR_UDID:-}" ]; then
    printf '%s\n' "$SIMULATOR_UDID"
    return 0
  fi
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
' "$SIMULATOR_NAME"
}

UDID="$(resolve_udid || true)"
if [ -z "$UDID" ]; then
  echo "找不到名为「$SIMULATOR_NAME」的可用模拟器；用 xcrun simctl list devices available 查看，或设置 SIMULATOR_UDID。" >&2
  exit 1
fi

state="$(xcrun simctl list devices available --json |
  /usr/bin/python3 -c '
import json, sys

udid = sys.argv[1]
for items in json.load(sys.stdin)["devices"].values():
    for item in items:
        if item["udid"] == udid:
            print(item.get("state", "Unknown"))
            raise SystemExit(0)
' "$UDID")"
if [ "$state" != "Booted" ]; then
  echo "==> 启动模拟器"
  xcrun simctl boot "$UDID" >/dev/null 2>&1 || true
fi
xcrun simctl bootstatus "$UDID" -b >/dev/null

# ---------- 停掉 dev_sim 常驻进程（跑完再拉起） ----------
DEV_SIM_PID_FILE="$ROOT/.dart_tool/dev_sim/flutter.pid"
if [ -f "$DEV_SIM_PID_FILE" ]; then
  dev_sim_pid="$(tr -d '[:space:]' < "$DEV_SIM_PID_FILE" 2>/dev/null || true)"
  if [ -n "$dev_sim_pid" ] && kill -0 "$dev_sim_pid" 2>/dev/null; then
    echo "==> 停掉 dev_sim 常驻进程（跑完再拉起）"
    "$ROOT/tool/dev_sim.sh" stop >/dev/null
  fi
fi

# ---------- 快照 App 数据 ----------
echo "==> 快照 App 数据"
rm -rf "$WORK"
mkdir -p "$WORK/snapshot"
HAD_APP=0
SIM_CONTAINER="$(xcrun simctl get_app_container "$UDID" "$BUNDLE_ID" data 2>/dev/null || true)"
if [ -n "$SIM_CONTAINER" ] && [ -d "$SIM_CONTAINER/Library/Application Support" ]; then
  HAD_APP=1
  rsync -a "$SIM_CONTAINER/Library/Application Support/" "$WORK/snapshot/app-support/"
  PREFS="$SIM_CONTAINER/Library/Preferences/$BUNDLE_ID.plist"
  if [ -f "$PREFS" ]; then
    cp "$PREFS" "$WORK/snapshot/prefs.plist"
  fi
  echo "    已保存到 $WORK/snapshot"
else
  echo "    模拟器里没有可快照的 App 数据（未安装或首次安装）"
fi
xcrun simctl terminate "$UDID" "$BUNDLE_ID" >/dev/null 2>&1 || true

restore_app() {
  local container new_container
  container="$(xcrun simctl get_app_container "$UDID" "$BUNDLE_ID" data 2>/dev/null || true)"
  if [ -z "$container" ]; then
    if [ ! -d "$ROOT/build/ios/iphonesimulator/Runner.app" ]; then
      echo "!! App 已被卸载，且找不到 build/ios/iphonesimulator/Runner.app" >&2
      echo "   先执行 tool/dev_sim.sh 装回来，再手工恢复 $WORK/snapshot 里的数据。" >&2
      return 1
    fi
    echo "==> App 被测试卸载，重新安装 build/ios/iphonesimulator/Runner.app"
    xcrun simctl install "$UDID" "$ROOT/build/ios/iphonesimulator/Runner.app"
    container="$(xcrun simctl get_app_container "$UDID" "$BUNDLE_ID" data 2>/dev/null || true)"
  fi
  if [ -z "$container" ]; then
    echo "!! 重新安装后仍找不到 App 数据容器，数据没有还原" >&2
    return 1
  fi
  if [ "$HAD_APP" = "1" ] && [ "$KEEP_TEST_DATA" != "1" ]; then
    echo "==> 还原 App 数据"
    mkdir -p "$container/Library/Application Support"
    rsync -a --delete "$WORK/snapshot/app-support/" "$container/Library/Application Support/"
    # 派生索引不留在快照里：和迁移脚本一样交给 App 启动时按 op_log 重建。
    rm -f "$container/Library/Application Support/ledger/projection.sqlite3" \
          "$container/Library/Application Support/ledger/projection.sqlite3-wal" \
          "$container/Library/Application Support/ledger/projection.sqlite3-shm"
    if [ -f "$WORK/snapshot/prefs.plist" ]; then
      xcrun simctl spawn "$UDID" defaults import "$BUNDLE_ID" "$WORK/snapshot/prefs.plist" >/dev/null 2>&1 ||
        echo "    警告：UserDefaults 还原失败（不影响账本数据）" >&2
    fi
  fi
  return 0
}

# ---------- 跑测试 ----------
echo "==> flutter test $TARGET -d $UDID"
rc=0
"$FLUTTER" test "$TARGET" -d "$UDID" "$@" || rc=$?

restore_app || true

if [ "$NO_RESTART" != "1" ] && [ "$HAD_APP" = "1" ]; then
  # flutter test 留下的 Runner.app 是测试构建，直接 simctl launch 会白屏；
  # 用 dev_sim 覆盖安装一份正常 debug 构建（不卸载，数据容器保留）。
  echo "==> 用 dev_sim.sh 覆盖安装并启动 App"
  "$ROOT/tool/dev_sim.sh" || true
fi

if [ "$rc" -ne 0 ]; then
  echo "==> 测试未通过（exit $rc）；App 与数据已还原" >&2
else
  echo "==> 测试通过；App 与数据已还原"
fi
exit "$rc"
