#!/usr/bin/env bash
# 部署后自检：进程、端口、lobby_info.json 与 HTTPS 入口。
set -euo pipefail

DOMAIN="${1:-}"
if [[ -z "$DOMAIN" ]]; then
  DOMAIN="$(python3 - <<'PY' 2>/dev/null || true
import json
try:
    print(json.load(open('/opt/scs/data/lobby_info.json')).get('commonName',''))
except Exception:
    pass
PY
)"
fi
if [[ -z "$DOMAIN" || "$DOMAIN" == "__DOMAIN__" ]]; then
  echo "用法：scs-verify <域名>" >&2
  exit 1
fi

fail=0
ok() { echo "OK   $*"; }
bad() { echo "FAIL $*" >&2; fail=1; }

if systemctl is-active --quiet scs-lobby; then
  ok "scs-lobby 运行中"
else
  bad "scs-lobby 未运行（journalctl -u scs-lobby）"
fi

if ss -ltn 2>/dev/null | grep -q '127\.0\.0\.1:7788\b'; then
  ok "大厅后端 127.0.0.1:7788 在监听"
else
  bad "未见 127.0.0.1:7788 监听（大厅不应直接暴露在公网）"
fi

if [[ -f /opt/scs/data/lobby_info.json ]]; then
  python3 - "$DOMAIN" <<'PY' || fail=1
import json, sys
domain = sys.argv[1]
info = json.load(open('/opt/scs/data/lobby_info.json'))
errs = []
if int(info.get('port', 0)) != 443: errs.append('port != 443')
if str(info.get('commonName', '')) != domain: errs.append('commonName 不符')
if not str(info.get('certPem', '')).startswith('-----BEGIN CERTIFICATE-----'):
    errs.append('certPem 不是 PEM 证书')
if errs:
    print('FAIL lobby_info.json: ' + '; '.join(errs), file=sys.stderr)
    sys.exit(1)
print('OK   lobby_info.json 字段正确')
PY
else
  bad "缺少 /opt/scs/data/lobby_info.json"
fi

WS_CODE="$(curl -sS --http1.1 -o /dev/null -w '%{http_code}' --max-time 5 \
  -H 'Connection: Upgrade' -H 'Upgrade: websocket' \
  -H 'Sec-WebSocket-Version: 13' -H 'Sec-WebSocket-Key: SGVsbG9XU2NhbGxBQUFBQQ==' \
  "https://${DOMAIN}/" 2>/dev/null || true)"
case "$WS_CODE" in
  101) ok "HTTPS/WSS 入口可达（WebSocket 握手 101）" ;;
  000) bad "HTTPS ${DOMAIN} 连接失败（DNS/证书/Caddy）" ;;
  *) bad "HTTPS 握手返回 HTTP ${WS_CODE}（期望 101；检查 Caddy 到 127.0.0.1:7788 转发）" ;;
esac

if [[ "$fail" -ne 0 ]]; then
  exit 1
fi
echo "自检通过。接着在游戏内建一间测试房并确认 ${DOMAIN}:7800 可连。"