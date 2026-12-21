#!/usr/bin/env bash
# 把实体 iPhone 上的 App 数据迁移到 iOS 模拟器（默认 iPhone 17）。
#
# 迁移内容：`Library/Application Support/` 整个目录（ledger/op_log.jsonl 账本、
# 账单归档、偏好、页面扩展、采集记录、诊断日志）和 `Library/Preferences/<bundle>.plist`。
# 派生索引 projection.sqlite3* 不迁移，启动时由 App 从 op_log 自动重建。
# 不迁移：钥匙串里的 IMAP 授权码（Keychain 不随容器搬，需要时在模拟器里重新填）。
#
# 用法：
#   tool/migrate_ios_to_sim.sh                 # 迁移并启动模拟器里的 App + 截图
#   tool/migrate_ios_to_sim.sh --no-launch     # 只搬数据，不启动
#   tool/migrate_ios_to_sim.sh --device <UDID> # 指定真机（多台时必填）
#
# 环境变量：
#   SIMULATOR_NAME  模拟器名字，默认 "iPhone 17"
#   SIMULATOR_UDID  模拟器 UDID（优先于名字）
#   BUNDLE_ID       App Bundle ID，默认 online.jjji.flowledger
#   DEVICE_UDID     实体 iPhone 的 UDID（等同 --device）
#   SCREENSHOT      截图输出路径；默认 /tmp/ios-sim-<name>.png
#   NO_LAUNCH       设为 1 等同 --no-launch
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

BUNDLE_ID="${BUNDLE_ID:-online.jjji.flowledger}"
SIMULATOR_NAME="${SIMULATOR_NAME:-iPhone 17}"
SCREENSHOT="${SCREENSHOT:-/tmp/ios-sim-${SIMULATOR_NAME// /-}.png}"
DEVICE_UDID="${DEVICE_UDID:-}"
NO_LAUNCH="${NO_LAUNCH:-0}"
WORK="$ROOT/.dart_tool/ios_migration"

while [ $# -gt 0 ]; do
  case "$1" in
    --device) shift; DEVICE_UDID="${1:-}"; [ -n "$DEVICE_UDID" ] || { echo "--device 需要 UDID" >&2; exit 2; } ;;
    --no-launch) NO_LAUNCH=1 ;;
    -h|--help) awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) echo "未知参数：$1（用 --help 看用法）" >&2; exit 2 ;;
  esac
  shift
done

if ! command -v xcrun >/dev/null 2>&1; then
  echo "找不到 xcrun；请先安装 Xcode。" >&2
  exit 1
fi
if ! command -v rsync >/dev/null 2>&1; then
  echo "找不到 rsync。" >&2
  exit 1
fi

# ---------- 解析模拟器 ----------
resolve_sim_udid() {
  if [ -n "${SIMULATOR_UDID:-}" ]; then
    printf '%s\n' "$SIMULATOR_UDID"
    return 0
  fi
  xcrun simctl list devices available --json |
    /usr/bin/python3 -c '
import json, sys
name = sys.argv[1]
for items in json.load(sys.stdin)["devices"].values():
    for item in items:
        if item.get("name") == name and item.get("isAvailable", True):
            print(item["udid"]); raise SystemExit(0)
raise SystemExit(1)
' "$SIMULATOR_NAME"
}

SIM_UDID="${SIMULATOR_UDID:-$(resolve_sim_udid || true)}"
if [ -z "$SIM_UDID" ]; then
  echo "找不到名为「$SIMULATOR_NAME」的可用模拟器；用 xcrun simctl list devices available 查看。" >&2
  exit 1
fi

# ---------- 解析真机 ----------
if [ -z "$DEVICE_UDID" ]; then
  DEVICE_UDID="$(xcrun devicectl list devices --json-output - 2>/dev/null |
    /usr/bin/python3 -c '
import json, sys
devices = json.load(sys.stdin)["result"]["devices"]
hits = [
    d for d in devices
    if d.get("hardwareProperties", {}).get("reality") == "physical"
    and d.get("connectionProperties", {}).get("tunnelState") == "connected"
]
if len(hits) == 1:
    print(hits[0]["hardwareProperties"].get("udid") or hits[0]["identifier"])
elif len(hits) > 1:
    sys.stderr.write("检测到多台已连接真机，请用 --device 指定：\n")
    for d in hits:
        hw = d.get("hardwareProperties", {})
        sys.stderr.write("  %s  %s\n" % (hw.get("udid") or d["identifier"], hw.get("marketingName", "?")))
' || true)"
fi
if [ -z "$DEVICE_UDID" ]; then
  echo "找不到已连接（connected）的实体 iPhone；确认 USB 连接、已解锁并信任电脑后重试，或用 --device 指定。" >&2
  exit 1
fi

echo "==> 真机: $DEVICE_UDID"
echo "==> 模拟器: $SIMULATOR_NAME ($SIM_UDID)"

# ---------- 模拟器侧准备 ----------
SIM_CONTAINER="$(xcrun simctl get_app_container "$SIM_UDID" "$BUNDLE_ID" data 2>/dev/null || true)"
if [ -z "$SIM_CONTAINER" ]; then
  echo "模拟器里还没装 $BUNDLE_ID；先执行 tool/dev_sim.sh 装一次再迁移。" >&2
  exit 1
fi

DEV_SIM_PID_FILE="$ROOT/.dart_tool/dev_sim/flutter.pid"
if [ -f "$DEV_SIM_PID_FILE" ]; then
  dev_sim_pid="$(tr -d '[:space:]' < "$DEV_SIM_PID_FILE" 2>/dev/null || true)"
  if [ -n "$dev_sim_pid" ] && kill -0 "$dev_sim_pid" 2>/dev/null; then
    echo "==> 停掉在跑的 dev_sim 常驻进程（避免它继续写旧数据）"
    "$ROOT/tool/dev_sim.sh" stop >/dev/null
  fi
fi

SIM_STATE="$(xcrun simctl list devices available --json |
  /usr/bin/python3 -c '
import json, sys
udid = sys.argv[1]
for items in json.load(sys.stdin)["devices"].values():
    for item in items:
        if item["udid"] == udid:
            print(item.get("state", "Unknown")); raise SystemExit(0)
' "$SIM_UDID")"
if [ "$SIM_STATE" != "Booted" ]; then
  echo "==> 启动模拟器"
  xcrun simctl boot "$SIM_UDID" >/dev/null 2>&1 || true
fi
xcrun simctl bootstatus "$SIM_UDID" -b >/dev/null
xcrun simctl terminate "$SIM_UDID" "$BUNDLE_ID" >/dev/null 2>&1 || true

# ---------- 快照模拟器现有数据 + 拉取真机数据 ----------
rm -rf "$WORK"
mkdir -p "$WORK/device"

if [ -d "$SIM_CONTAINER/Library/Application Support" ]; then
  echo "==> 快照模拟器现有数据 → $WORK/backup"
  mkdir -p "$WORK/backup"
  rsync -a "$SIM_CONTAINER/Library/Application Support/" "$WORK/backup/"
fi

echo "==> 从真机拉取 Library/Application Support"
xcrun devicectl device copy from \
  --device "$DEVICE_UDID" \
  --domain-type appDataContainer \
  --domain-identifier "$BUNDLE_ID" \
  --source "Library/Application Support" \
  --destination "$WORK/device" >/dev/null

if [ ! -f "$WORK/device/ledger/op_log.jsonl" ]; then
  echo "真机数据里没有 ledger/op_log.jsonl，终止。" >&2
  exit 1
fi

# ---------- 写入模拟器 ----------
echo "==> 写入模拟器数据容器"
mkdir -p "$SIM_CONTAINER/Library/Application Support"
rsync -a --delete "$WORK/device/" "$SIM_CONTAINER/Library/Application Support/"
# 派生索引不搬：App 启动时校验 appliedOpSeq 不一致会自己重建，避免带上真机的 WAL 残留。
rm -f "$SIM_CONTAINER/Library/Application Support/ledger/projection.sqlite3" \
      "$SIM_CONTAINER/Library/Application Support/ledger/projection.sqlite3-wal" \
      "$SIM_CONTAINER/Library/Application Support/ledger/projection.sqlite3-shm"

PREFS_REMOTE="Library/Preferences/$BUNDLE_ID.plist"
if xcrun devicectl device copy from \
     --device "$DEVICE_UDID" \
     --domain-type appDataContainer \
     --domain-identifier "$BUNDLE_ID" \
     --source "$PREFS_REMOTE" \
     --destination "$WORK/prefs.plist" >/dev/null 2>&1; then
  echo "==> 导入 UserDefaults"
  if ! xcrun simctl spawn "$SIM_UDID" defaults import "$BUNDLE_ID" "$WORK/prefs.plist" >/dev/null 2>&1; then
    echo "    警告：UserDefaults 导入失败，已跳过（不影响账本数据）" >&2
  fi
else
  echo "    真机上没有 $PREFS_REMOTE，跳过 UserDefaults" >&2
fi

OPS="$(wc -l < "$SIM_CONTAINER/Library/Application Support/ledger/op_log.jsonl" | tr -d '[:space:]')"
BYTES="$(wc -c < "$SIM_CONTAINER/Library/Application Support/ledger/op_log.jsonl" | tr -d '[:space:]')"
echo "==> 迁移完成：op_log $OPS 行 / $BYTES 字节"

if [ "$NO_LAUNCH" = "1" ]; then
  exit 0
fi

echo "==> 启动 $BUNDLE_ID"
xcrun simctl launch "$SIM_UDID" "$BUNDLE_ID"
sleep "${LAUNCH_WAIT:-8}"
echo "==> 截图 $SCREENSHOT"
xcrun simctl io "$SIM_UDID" screenshot "$SCREENSHOT" >/dev/null
echo "    回滚模拟器旧数据：rsync -a --delete '$WORK/backup/' '$SIM_CONTAINER/Library/Application Support/'"
