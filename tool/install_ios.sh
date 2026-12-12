#!/usr/bin/env bash
# 把当前代码以 Release 版装到已连接的 iPhone。
#
# 用法：
#   tool/install_ios.sh
#   IOS_DEVICE_ID=00008120-000935901120C01E tool/install_ios.sh
#   IOS_TEAM_ID=R9Q779833D tool/install_ios.sh
#   BUILD_NUMBER=12 BUILD_NAME=1.0.1 tool/install_ios.sh
#
# 环境变量：
#   IOS_DEVICE_ID     指定 iPhone 的 UDID；默认自动选择唯一一台已连接真机
#   IOS_TEAM_ID       覆盖 Xcode development team；默认从 iOS 工程读取
#   IOS_BUNDLE_ID     覆盖 Bundle ID；默认 online.jjji.flowledger
#   BUILD_NUMBER      传给 flutter 的 --build-number
#   BUILD_NAME        传给 flutter 的 --build-name
#   FLUTTER           指定 flutter 可执行文件
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

BUNDLE_ID="${IOS_BUNDLE_ID:-online.jjji.flowledger}"
CONFIGURATION=Release
WORKSPACE="$ROOT/ios/Runner.xcworkspace"
PROJECT_FILE="$ROOT/ios/Runner.xcodeproj/project.pbxproj"
DERIVED_DATA="${IOS_DERIVED_DATA:-$ROOT/build/ios_signed_derived_data}"
APP_PATH="$DERIVED_DATA/Build/Products/$CONFIGURATION-iphoneos/Runner.app"
BUILD_LOG="$(mktemp -t flowledger-ios-build)"
DEVICES_JSON="$(mktemp -t flowledger-ios-devices)"

cleanup() {
  rm -f "$BUILD_LOG" "$DEVICES_JSON"
}
trap cleanup EXIT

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
if [ ! -d "$WORKSPACE" ]; then
  echo "找不到 iOS workspace：$WORKSPACE" >&2
  exit 1
fi

find_team_id() {
  sed -n 's/.*DEVELOPMENT_TEAM = \([^;]*\);.*/\1/p' "$PROJECT_FILE" |
    head -1
}

find_device_id() {
  xcrun devicectl list devices --json-output "$DEVICES_JSON" --quiet >/dev/null
  /usr/bin/python3 - "$DEVICES_JSON" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as file:
    devices = json.load(file)["result"]["devices"]

connected = []
for device in devices:
    properties = device.get("properties", {})
    hardware = properties.get("hardware", {})
    connection = properties.get("connection", {})
    state = properties.get("state", {})
    if (
        hardware.get("reality") == "physical"
        and hardware.get("deviceType") == "iPhone"
        and connection.get("state") == "connected"
    ):
        connected.append(
            {
                "udid": hardware.get("udid") or device.get("identifier"),
                "name": state.get("name") or "未命名 iPhone",
            }
        )

if len(connected) == 1:
    print(f"发现 iPhone：{connected[0]['name']}", file=sys.stderr)
    print(connected[0]["udid"])
    raise SystemExit(0)

if not connected:
    print(
        "没有发现已连接、已信任且开启开发者模式的 iPhone。",
        file=sys.stderr,
    )
    raise SystemExit(1)

print("发现多台 iPhone，请用 IOS_DEVICE_ID 指定其中一台：", file=sys.stderr)
for device in connected:
    print(f"  {device['name']}: {device['udid']}", file=sys.stderr)
raise SystemExit(2)
PY
}

TEAM_ID="${IOS_TEAM_ID:-$(find_team_id)}"
if [ -z "$TEAM_ID" ]; then
  echo "无法从工程读取 development team；用 IOS_TEAM_ID=<team-id> 指定。" >&2
  exit 1
fi

DEVICE_ID="${IOS_DEVICE_ID:-$(find_device_id)}"
if [ -z "$DEVICE_ID" ]; then
  exit 1
fi

echo "==> 设备: $DEVICE_ID"
echo "==> Team: $TEAM_ID"
echo "==> Flutter: $FLUTTER"

build_args=(build ios --release --no-codesign)
if [ -n "${BUILD_NUMBER:-}" ]; then
  build_args+=("--build-number=$BUILD_NUMBER")
fi
if [ -n "${BUILD_NAME:-}" ]; then
  build_args+=("--build-name=$BUILD_NAME")
fi

echo "==> flutter ${build_args[*]}"
"$FLUTTER" "${build_args[@]}"

echo "==> Xcode 自动签名构建"
if ! xcrun xcodebuild \
  -workspace "$WORKSPACE" \
  -scheme Runner \
  -configuration "$CONFIGURATION" \
  -destination "id=$DEVICE_ID" \
  -derivedDataPath "$DERIVED_DATA" \
  DEVELOPMENT_TEAM="$TEAM_ID" \
  CODE_SIGN_STYLE=Automatic \
  -allowProvisioningUpdates \
  build >"$BUILD_LOG" 2>&1; then
  echo "iOS 签名构建失败：" >&2
  tail -n 200 "$BUILD_LOG" >&2
  exit 1
fi

if [ ! -d "$APP_PATH" ]; then
  echo "构建成功但没有找到 App：$APP_PATH" >&2
  exit 1
fi

echo "==> 安装到 iPhone"
xcrun devicectl device install app \
  --device "$DEVICE_ID" \
  "$APP_PATH"

echo "==> 启动 $BUNDLE_ID"
xcrun devicectl device process launch \
  --device "$DEVICE_ID" \
  "$BUNDLE_ID"

echo "==> 安装完成"
