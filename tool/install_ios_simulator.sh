#!/usr/bin/env bash
# 把当前代码装到 iOS 模拟器（默认 iPhone 17）并启动，用于开发期的视觉/交互验收。
#
# 用法：
#   tool/install_ios_simulator.sh
#   SIMULATOR_NAME="iPhone 17 Pro" tool/install_ios_simulator.sh
#   SIMULATOR_UDID=A5067DAC-5131-4EC0-8F09-B5F386E7C883 tool/install_ios_simulator.sh
#   MODE=release tool/install_ios_simulator.sh
#   SCREENSHOT=/tmp/flow.png tool/install_ios_simulator.sh
#
# 环境变量：
#   SIMULATOR_NAME  模拟器名字，默认 "iPhone 17"
#   SIMULATOR_UDID  模拟器 UDID（优先于名字）
#   MODE            debug（默认） | profile | release
#   SCREENSHOT      截图输出路径；默认 /tmp/ios-sim-<name>.png
#   BUNDLE_ID       App Bundle ID，默认 online.jjji.flowledger
#   FLUTTER         flutter 可执行文件，默认自动查找
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

BUNDLE_ID="${BUNDLE_ID:-online.jjji.flowledger}"
SIMULATOR_NAME="${SIMULATOR_NAME:-iPhone 17}"
MODE="${MODE:-debug}"
APP_PATH="$ROOT/build/ios/iphonesimulator/Runner.app"
SCREENSHOT="${SCREENSHOT:-/tmp/ios-sim-${SIMULATOR_NAME// /-}.png}"

case "$MODE" in
  debug) BUILD_FLAG="--debug" ;;
  profile) BUILD_FLAG="--profile" ;;
  release) BUILD_FLAG="--release" ;;
  *) echo "MODE 只能是 debug / profile / release" >&2; exit 1 ;;
esac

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

UDID="${SIMULATOR_UDID:-}"
if [ -z "$UDID" ]; then
  UDID="$(find_udid "$SIMULATOR_NAME" || true)"
fi
if [ -z "$UDID" ]; then
  echo "找不到名为「$SIMULATOR_NAME」的可用模拟器；用 xcrun simctl list devices available 查看，或设置 SIMULATOR_UDID。" >&2
  exit 1
fi

echo "==> 模拟器: $SIMULATOR_NAME ($UDID) / $MODE"

STATE="$(xcrun simctl list devices available --json |
  /usr/bin/python3 -c '
import json, sys
udid = sys.argv[1]
for items in json.load(sys.stdin)["devices"].values():
    for item in items:
        if item["udid"] == udid:
            print(item.get("state", "Unknown"))
            raise SystemExit(0)
' "$UDID")"
if [ "$STATE" != "Booted" ]; then
  echo "==> 启动模拟器"
  xcrun simctl boot "$UDID" >/dev/null 2>&1 || true
fi
xcrun simctl bootstatus "$UDID" -b >/dev/null

echo "==> flutter build ios --simulator $BUILD_FLAG"
"$FLUTTER" build ios --simulator $BUILD_FLAG

if [ ! -d "$APP_PATH" ]; then
  echo "构建成功但没有找到 App：$APP_PATH" >&2
  exit 1
fi

echo "==> 安装到模拟器"
xcrun simctl install "$UDID" "$APP_PATH"

echo "==> 启动 $BUNDLE_ID"
xcrun simctl terminate "$UDID" "$BUNDLE_ID" >/dev/null 2>&1 || true
xcrun simctl launch "$UDID" "$BUNDLE_ID"

sleep "${LAUNCH_WAIT:-6}"

echo "==> 截图 $SCREENSHOT"
xcrun simctl io "$UDID" screenshot "$SCREENSHOT" >/dev/null

echo "==> 完成"
echo "    模拟器 UDID: $UDID"
echo "    截图: $SCREENSHOT"
echo "    看效果: open -a Simulator   或直接查看上面的截图"
