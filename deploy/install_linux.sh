#!/usr/bin/env bash
# SCS 联机 Linux 首次部署 / 升级脚本（对齐 docs/SCS联机-M4上线手册.md 第 8 节）。
#
# 用法（root）：
#   DOMAIN=scs.example.com EMAIL=admin@example.com \
#     bash deploy/install_linux.sh /tmp/scs-src.zip
#
# 可选环境变量：
#   GODOT_URL   覆盖默认 Godot 下载地址
#   MATCH_PORT_END  裁判端口段末端口（默认 7899）
#   SKIP_UFW=1  不添加 ufw 规则（只打印提示）
set -euo pipefail

if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
  echo "请用 root 运行（sudo -E bash $0 <scs-src.zip>）" >&2
  exit 1
fi

DOMAIN="${DOMAIN:-}"
EMAIL="${EMAIL:-}"
MATCH_PORT_BASE=7800
MATCH_PORT_END="${MATCH_PORT_END:-7899}"
GODOT_URL="${GODOT_URL:-https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip}"

# 位置参数兼容：install_linux.sh <bundle> [domain] [email]
FIRST_ARG="${1:-}"
if [[ -n "$FIRST_ARG" && -f "$FIRST_ARG" ]]; then
  BUNDLE="$FIRST_ARG"
  DOMAIN="${DOMAIN:-${2:-}}"
  EMAIL="${EMAIL:-${3:-}}"
else
  BUNDLE="${BUNDLE:-/tmp/scs-src.zip}"
fi

if [[ -z "$DOMAIN" || -z "$EMAIL" ]]; then
  echo "缺少域名或邮箱：DOMAIN=你的域名 EMAIL=证书邮箱 bash $0 $BUNDLE" >&2
  exit 1
fi
if [[ ! "$DOMAIN" =~ ^[A-Za-z0-9.-]+$ ]]; then
  echo "域名不合法：$DOMAIN" >&2
  exit 1
fi
if [[ ! "$MATCH_PORT_END" =~ ^[0-9]+$ ]] || (( MATCH_PORT_END < MATCH_PORT_BASE || MATCH_PORT_END > 65535 )); then
  echo "MATCH_PORT_END 不合法：$MATCH_PORT_END（需为 ${MATCH_PORT_BASE}–65535 的整数）" >&2
  exit 1
fi
if [[ ! -f "$BUNDLE" ]]; then
  echo "找不到代码包：$BUNDLE" >&2
  echo "先在 Windows 仓库根目录运行 deploy/package_server_bundle.ps1，再 scp 上传。" >&2
  exit 1
fi

if ! command -v apt-get >/dev/null 2>&1; then
  echo "本脚本面向 Ubuntu/Debian（apt）；其他发行版请按手册手动部署。" >&2
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# 代码目录替换后若任一步失败，自动回滚到 game.prev 并恢复原大厅，避免留下半套升级。
GAME_BACKED_UP=0
GAME_SWAPPED=0
LOBBY_WAS_ACTIVE=0
LOBBY_STARTED=0
rollback_on_failure() {
  local rc=$?
  if [[ $rc -ne 0 && "$LOBBY_STARTED" == 0 ]]; then
    if [[ "$GAME_SWAPPED" == 1 ]]; then
      rm -rf /opt/scs/game
      if [[ "$GAME_BACKED_UP" == 1 ]]; then
        mv /opt/scs/game.prev /opt/scs/game
        echo "部署失败，已恢复上一版 /opt/scs/game" >&2
      fi
    fi
    if [[ "$LOBBY_WAS_ACTIVE" == 1 ]]; then
      systemctl start scs-lobby >/dev/null 2>&1 || true
    fi
  fi
  exit $rc
}
trap rollback_on_failure EXIT

echo "== 1/9 安装系统依赖 =="
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y unzip curl ufw libfontconfig1 gnupg apt-transport-https \
  debian-keyring debian-archive-keyring ca-certificates certbot

if ! command -v caddy >/dev/null 2>&1; then
  echo "== 安装 Caddy =="
  curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/gpg.key' \
    | gpg --batch --yes --dearmor -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
  curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt' \
    > /etc/apt/sources.list.d/caddy-stable.list
  apt-get update
  apt-get install -y caddy
fi
getent group caddy >/dev/null || groupadd --system caddy

echo "== 2/9 放行防火墙（须早于 ACME 证书校验）=="
if [[ "${SKIP_UFW:-0}" == "1" ]]; then
  echo "SKIP_UFW=1，跳过 ufw；请确认云安全组放行 80/tcp、443/tcp、${MATCH_PORT_BASE}:${MATCH_PORT_END}/tcp。"
else
  if ufw status 2>/dev/null | grep -q 'Status: active'; then
    # 只补大厅与裁判所需端口，不主动添加 OpenSSH（服务器可能使用非 22 端口）。
    ufw allow 80/tcp >/dev/null
    ufw allow 443/tcp >/dev/null
    ufw allow "${MATCH_PORT_BASE}:${MATCH_PORT_END}/tcp" >/dev/null
    echo "已确保 ufw 放行 80/tcp、443/tcp、${MATCH_PORT_BASE}:${MATCH_PORT_END}/tcp（SSH 规则保持原样）。"
  else
    echo "ufw 当前未启用；请确认云安全组放行 80/tcp、443/tcp、${MATCH_PORT_BASE}:${MATCH_PORT_END}/tcp（以及 SSH）。"
  fi
fi

echo "== 3/9 创建服务账号与目录 =="
if ! id -u scs >/dev/null 2>&1; then
  adduser --system --group --home /opt/scs --shell /usr/sbin/nologin scs
fi
install -d -o scs -g scs -m 755 /opt/scs /opt/scs/bin /opt/scs/game /opt/scs/config
install -d -o scs -g scs -m 750 /opt/scs/data /opt/scs/data/saves
install -d -o root -g scs -m 755 /etc/scs /etc/scs/certs
install -d -o root -g root -m 700 /var/backups/scs

echo "== 4/9 安装 Godot 4.7.2 =="
if [[ ! -x /opt/scs/bin/godot ]] || ! /opt/scs/bin/godot --version 2>/dev/null | grep -q '4\.7\.2'; then
  rm -f /tmp/godot.zip
  curl -fL --retry 3 -o /tmp/godot.zip "$GODOT_URL"
  rm -rf /tmp/godot_extract
  mkdir -p /tmp/godot_extract
  unzip -q -o /tmp/godot.zip -d /tmp/godot_extract
  BIN="$(find /tmp/godot_extract -maxdepth 1 -type f -name 'Godot_v4.7.2-stable_linux.x86_64' | head -n 1)"
  if [[ -z "$BIN" ]]; then
    BIN="$(find /tmp/godot_extract -maxdepth 1 -type f -name 'Godot_v4.7.2-stable_linux.x86_64*' ! -name '*.sha256' | head -n 1)"
  fi
  if [[ -z "$BIN" ]]; then
    echo "压缩包中找不到 Godot 可执行文件" >&2
    exit 1
  fi
  install -m 755 "$BIN" /opt/scs/bin/godot
fi
if ldd /opt/scs/bin/godot 2>/dev/null | grep -q 'not found'; then
  echo "补给 Godot 运行库..."
  if apt-cache show libasound2t64 >/dev/null 2>&1; then
    apt-get install -y libasound2t64
  else
    apt-get install -y libasound2
  fi
fi
/opt/scs/bin/godot --version

echo "== 5/9 签发证书 =="
if [[ ! -f "/etc/letsencrypt/live/${DOMAIN}/fullchain.pem" ]]; then
  systemctl stop caddy >/dev/null 2>&1 || true
  certbot certonly --standalone -d "$DOMAIN" --agree-tos -m "$EMAIL" -n \
    --pre-hook "systemctl stop caddy || true" \
    --post-hook "systemctl start caddy || true"
fi
install -m 644 "/etc/letsencrypt/live/${DOMAIN}/fullchain.pem" /etc/scs/certs/fullchain.pem
install -m 640 -g caddy "/etc/letsencrypt/live/${DOMAIN}/privkey.pem" /etc/scs/certs/privkey.pem

echo "== 6/9 解包游戏代码并导入 Godot 缓存 =="
rm -rf /opt/scs/game.new
mkdir -p /opt/scs/game.new
unzip -q -o "$BUNDLE" -d /opt/scs/game.new
if [[ ! -f /opt/scs/game.new/project.godot ]]; then
  echo "代码包里没有 project.godot：$BUNDLE" >&2
  exit 1
fi
# 先停旧大厅再换目录，避免运行中的进程读到半套新旧混合脚本；升级前应先让活动局收尾。
if systemctl is-active --quiet scs-lobby 2>/dev/null; then
  LOBBY_WAS_ACTIVE=1
  systemctl stop scs-lobby
fi
if [[ -d /opt/scs/game ]] && [[ -n "$(ls -A /opt/scs/game 2>/dev/null || true)" ]]; then
  rm -rf /opt/scs/game.prev
  mv /opt/scs/game /opt/scs/game.prev
  GAME_BACKED_UP=1
fi
mv /opt/scs/game.new /opt/scs/game
GAME_SWAPPED=1
chown -R scs:scs /opt/scs/game

# 发布包不含 .godot 缓存；不先导入，class_name 全局类（如 WorkRegistry）会解析失败。
if ! runuser -u scs -- env HOME=/opt/scs /opt/scs/bin/godot --headless --path /opt/scs/game --import >/tmp/scs-godot-import.log 2>&1; then
  tail -n 40 /tmp/scs-godot-import.log >&2 || true
  echo "Godot 项目导入失败，见 /tmp/scs-godot-import.log" >&2
  exit 1
fi
if [[ ! -f /opt/scs/game/.godot/global_script_class_cache.cfg ]]; then
  echo "Godot 导入后仍缺少 global_script_class_cache.cfg" >&2
  exit 1
fi

echo "== 7/9 写入大厅配置、Caddy 与续期钩子 =="
install -m 644 "$SCRIPT_DIR/lobby.json.template" /etc/scs/lobby.json.tmp
sed -i "s|__DOMAIN__|${DOMAIN}|g" /etc/scs/lobby.json.tmp
install -m 640 -g scs /etc/scs/lobby.json.tmp /opt/scs/config/lobby.json
rm -f /etc/scs/lobby.json.tmp

install -m 644 "$SCRIPT_DIR/Caddyfile.template" /etc/caddy/Caddyfile.tmp
sed -i "s|__DOMAIN__|${DOMAIN}|g" /etc/caddy/Caddyfile.tmp
install -m 644 /etc/caddy/Caddyfile.tmp /etc/caddy/Caddyfile
rm -f /etc/caddy/Caddyfile.tmp
systemctl enable caddy >/dev/null
systemctl restart caddy

install -d -m 755 /etc/letsencrypt/renewal-hooks/deploy
install -m 755 "$SCRIPT_DIR/renew-hook-scs.sh" /tmp/scs-renew-hook.sh
sed -i "s|__DOMAIN__|${DOMAIN}|g" /tmp/scs-renew-hook.sh
install -m 755 /tmp/scs-renew-hook.sh /etc/letsencrypt/renewal-hooks/deploy/scs.sh
rm -f /tmp/scs-renew-hook.sh

echo "== 8/9 安装 systemd 与运维脚本 =="
install -m 644 "$SCRIPT_DIR/scs-lobby.service" /etc/systemd/system/scs-lobby.service
install -m 755 "$SCRIPT_DIR/backup_scs.sh" /opt/scs/bin/scs-backup
install -m 755 "$SCRIPT_DIR/verify_install.sh" /opt/scs/bin/scs-verify
systemctl daemon-reload
systemctl enable scs-lobby >/dev/null
systemctl restart scs-lobby
LOBBY_STARTED=1

echo "== 9/9 启动自检 =="
sleep 2
systemctl --no-pager --full status scs-lobby || true
journalctl -u scs-lobby -n 15 --no-pager || true
if [[ -x /opt/scs/bin/scs-verify ]]; then
  if ! /opt/scs/bin/scs-verify "$DOMAIN"; then
    echo "自检未通过，请按上面提示排查后再重新运行。" >&2
    exit 1
  fi
fi
echo
echo "部署完成。把 /opt/scs/data/lobby_info.json 发给玩家导入；"
echo "并在游戏内建一间测试房，验证 inviteHost:${MATCH_PORT_BASE} 的裁判端口可连。"
