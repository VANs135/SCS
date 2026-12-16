#!/usr/bin/env bash
# 停服备份 /opt/scs/config、/opt/scs/data/saves 与证书；默认拒绝在服务运行中拷贝。
set -euo pipefail

if systemctl is-active --quiet scs-lobby 2>/dev/null; then
  echo "scs-lobby 正在运行；请先 systemctl stop scs-lobby 并确认 pgrep -af server/match_main.gd 为空。" >&2
  exit 2
fi
if pgrep -af 'server/match_main.gd' >/dev/null 2>&1; then
  echo "仍有裁判进程在写盘，请等其退出后再备份。" >&2
  pgrep -af 'server/match_main.gd' >&2 || true
  exit 2
fi

DEST="${1:-/var/backups/scs}"
STAMP="$(date +%Y%m%d-%H%M%S)"
install -d -m 700 "$DEST"
OUT="$DEST/scs-${STAMP}.tgz"
tar -czf "$OUT" /opt/scs/config /opt/scs/data/saves /etc/scs/certs
ls -1t "$DEST"/scs-*.tgz 2>/dev/null | tail -n +15 | xargs -r rm -f
echo "备份完成：$OUT"