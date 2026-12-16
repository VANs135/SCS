#!/bin/sh
# certbot deploy hook：续期后同步代理证书并重启大厅（lobby_info.json 内嵌 PEM）。
set -eu
DOMAIN="__DOMAIN__"
install -m 644 "/etc/letsencrypt/live/${DOMAIN}/fullchain.pem" /etc/scs/certs/fullchain.pem
install -m 640 -g caddy "/etc/letsencrypt/live/${DOMAIN}/privkey.pem" /etc/scs/certs/privkey.pem
systemctl reload caddy || true
systemctl restart scs-lobby || true