#!/usr/bin/env bash
# 从 Android 设备拉取 op_log.jsonl 到本机，用于本地测试。
# 用法: tool/pull_ledger.sh [设备序列号] [输出目录]
#
# 示例（iQOO，Windows 侧 adb）:
#   tool/pull_ledger.sh 10AG173AUF0024Z ./migrate
#
# 示例（荣耀调试机）:
#   tool/pull_ledger.sh AXGE022504000238 ./migrate
set -euo pipefail

ADB='/mnt/d/apps/pcsuite/adb/adb.exe'
PKG='online.jjji.flowledger'
SERIAL="${1:-AXGE022504000238}"
OUT="${2:-./migrate}"

if [[ "$OSTYPE" == darwin* ]]; then
  ADB="$(command -v adb || echo adb)"
fi

ADB_CMD=("$ADB")
[[ "$SERIAL" != "-" ]] && ADB_CMD+=(-s "$SERIAL")

# 确认设备在线
"${ADB_CMD[@]}" shell getprop ro.product.model >/dev/null 2>&1 || {
  echo "错误：设备 $SERIAL 不可用" >&2; exit 1;
}
echo "设备: $("${ADB_CMD[@]}" shell getprop ro.product.model | tr -d '\r\n')"

# 远端路径（debug 包可用 run-as）
REMOTE="files/ledger/op_log.jsonl"

mkdir -p "$OUT"
LOCAL="$OUT/op_log.jsonl"

if "${ADB_CMD[@]}" shell run-as "$PKG" test -f "$REMOTE" 2>/dev/null; then
  "${ADB_CMD[@]}" shell run-as "$PKG" cat "$REMOTE" > "$LOCAL"
  echo "已拉取: $LOCAL ($(wc -c < "$LOCAL") bytes)"
else
  echo "错误：无法通过 run-as 读取 $PKG 的 $REMOTE" >&2
  echo "可能是 release 包（run-as 需要 debuggable），或者文件不存在。" >&2
  echo "调试机（荣耀）上装的 debug 签名包可以用这个脚本。" >&2
  exit 1
fi
