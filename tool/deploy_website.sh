#!/usr/bin/env bash
# 把 website/ 静态站部署到云服务器（默认 jjji.online）。
#
# 做的事：rsync 上传 website/ 到服务器 /var/www/jjji/ → nginx -t → reload → curl 冒烟。
# 不包含：服务器 nginx 站点配置（/etc/nginx/conf.d/jjji.conf）和证书，这两样只在换服务器时手动改。
#
# 用法：
#   tool/deploy_website.sh                 # 上传 + 重载 nginx + 冒烟
#   tool/deploy_website.sh --dry-run       # 只看 rsync 会传什么
#   tool/deploy_website.sh --no-reload     # 只传文件，不动 nginx
#   tool/deploy_website.sh --verify        # 不上传，只跑线上冒烟检查
#
# 环境变量：
#   WEBSITE_SSH_TARGET    ssh 目标，默认自动选：ssh config 里有 hk 就用 hk（Tailscale），
#                         否则用 root@$TENCENT_CLOUDE_SERVER_HOST（密码走 sshpass + TENCENT_CLOUD_SERVER_PASSWD）
#   WEBSITE_REMOTE_DIR    远端站点目录，默认 /var/www/jjji
#   WEBSITE_URL           冒烟用的地址，默认 https://jjji.online
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

SRC_DIR="$ROOT/website"
REMOTE_DIR="${WEBSITE_REMOTE_DIR:-/var/www/jjji}"
SITE_URL="${WEBSITE_URL:-https://jjji.online}"
DRY_RUN=0
RELOAD=1
VERIFY_ONLY=0

while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY_RUN=1 ;;
    --no-reload) RELOAD=0 ;;
    --verify) VERIFY_ONLY=1 ;;
    -h|--help) awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) echo "未知参数：$1（用 --help 看用法）" >&2; exit 2 ;;
  esac
  shift
done

if [ ! -f "$SRC_DIR/index.html" ]; then
  echo "找不到 $SRC_DIR/index.html" >&2
  exit 1
fi

# 解析目标：优先显式指定 → ssh config 的 hk 别名（密钥登录）→ 环境变量里的密码登录。
resolve_target() {
  if [ -n "${WEBSITE_SSH_TARGET:-}" ]; then
    printf '%s' "$WEBSITE_SSH_TARGET"
    return
  fi
  if ssh -G hk 2>/dev/null | grep -q '^hostname '; then
    printf '%s' "hk"
    return
  fi
  local host="${TENCENT_CLOUDE_SERVER_HOST:-${TENCENT_CLOUD_SERVER_HOST:-}}"
  if [ -z "$host" ]; then
    echo "没有可用的 ssh 目标：请在 zsh 里设置 TENCENT_CLOUDE_SERVER_HOST，或配好 ~/.ssh/config 的 hk 别名。" >&2
    exit 1
  fi
  printf 'root@%s' "$host"
}

run_remote() {
  local cmd="$1"
  if [ -n "${SSHPASS:-}" ] && ! [[ "$SSH_TARGET" =~ ^[A-Za-z0-9_-]+$ ]]; then
    SSHPASS="$SSHPASS" sshpass -e ssh -o StrictHostKeyChecking=accept-new "$SSH_TARGET" "$cmd"
  else
    ssh -o BatchMode=yes -o ConnectTimeout=15 "$SSH_TARGET" "$cmd"
  fi
}

verify() {
  local failed=0 path code
  for path in / /faq.html /privacy.html /terms.html /assets/style.css /assets/icon.svg /assets/screenshots/home.png /sitemap.xml; do
    code="$(curl -sS -o /dev/null -w '%{http_code}' --max-time 15 "${SITE_URL}${path}" || echo 000)"
    printf '  %-34s %s\n' "$path" "$code"
    [ "$code" = "200" ] || failed=1
  done
  code="$(curl -sS -o /dev/null -w '%{http_code}' --max-time 15 "${SITE_URL}/__deploy_check_missing__" || echo 000)"
  printf '  %-34s %s（期望 404）\n' "/__deploy_check_missing__" "$code"
  [ "$code" = "404" ] || failed=1
  local home_html expected_title=""
  if [ -f "$SRC_DIR/index.html" ]; then
    expected_title="$(grep -m1 -o '<title>[^<]*</title>' "$SRC_DIR/index.html" | sed -e 's:<title>::' -e 's:</title>::' || true)"
  fi
  if [ -z "$expected_title" ]; then
    echo "  无法从 $SRC_DIR/index.html 读取期望标题" >&2
    failed=1
  else
    home_html="$(curl -sS --max-time 15 "${SITE_URL}/" || true)"
    case "$home_html" in
      *"<title>${expected_title}</title>"*) echo "  首页标题正常：$expected_title" ;;
      *) echo "  首页标题不对（期望「$expected_title」），检查是不是被别的站点覆盖了" >&2; failed=1 ;;
    esac
  fi
  return "$failed"
}

if [ "$VERIFY_ONLY" -eq 1 ]; then
  echo "== 线上冒烟 $SITE_URL =="
  verify
  exit 0
fi

SSH_TARGET="$(resolve_target)"
if [ -n "${TENCENT_CLOUD_SERVER_PASSWD:-}" ] && [ -z "${SSHPASS:-}" ]; then
  export SSHPASS="$TENCENT_CLOUD_SERVER_PASSWD"
fi

rsync_args=(-az --delete --exclude README.md --exclude nginx.conf.example)
if [ "$DRY_RUN" -eq 1 ]; then
  rsync_args+=(--dry-run --itemize-changes)
fi

echo "== 上传 $SRC_DIR/ → $SSH_TARGET:$REMOTE_DIR/ =="
if [ -n "${SSHPASS:-}" ] && ! [[ "$SSH_TARGET" =~ ^[A-Za-z0-9_-]+$ ]]; then
  command -v sshpass >/dev/null 2>&1 || { echo "需要 sshpass 才能用密码登录：brew install hudochenkov/sshpass/sshpass" >&2; exit 1; }
  SSHPASS="$SSHPASS" rsync "${rsync_args[@]}" -e "sshpass -e ssh -o StrictHostKeyChecking=accept-new" "$SRC_DIR/" "$SSH_TARGET:$REMOTE_DIR/"
else
  rsync "${rsync_args[@]}" -e "ssh -o BatchMode=yes -o ConnectTimeout=15" "$SRC_DIR/" "$SSH_TARGET:$REMOTE_DIR/"
fi

if [ "$DRY_RUN" -eq 1 ]; then
  echo "（dry-run，未改动服务器）"
  exit 0
fi

run_remote "chmod -R a+rX '$REMOTE_DIR'"

if [ "$RELOAD" -eq 1 ]; then
  echo "== nginx 配置检查并重载 =="
  run_remote "nginx -t && systemctl reload nginx"
fi

echo "== 线上冒烟 $SITE_URL =="
verify
echo "部署完成。"
