# SCS 联机公网部署准备

对应 `docs/SCS联机-M4上线手册.md` 第 8 节；拿到服务器 SSH 后按下面顺序执行即可。

> 现网首版已部署：`216-144-231-134.sslip.io`（服务器 `216.144.231.134`，临时域名，正式域名待替换）。
> 详细状态、自检结果与玩家接入步骤见 `docs/SCS联机-公网部署记录.md`；玩家用 `lobby_info.json` 副本在 `_工作文件/公网大厅_lobby_info_216-144-231-134.sslip.io.json`。

## 需要准备

- Ubuntu 22.04/24.04 服务器（首次按 4 房放量），公网 IP 与已解析到该 IP 的域名 A 记录
- 云安全组/防火墙放行：`80/tcp`、`443/tcp`、`7800-7899/tcp`、SSH
- 证书邮箱（Let's Encrypt 通知用）

## 步骤

1. 在 Windows 仓库根目录按当前提交打包（只含版本库文件）：
   ```powershell
   powershell -ExecutionPolicy Bypass -File deploy\package_server_bundle.ps1
   ```
   产物在 `_工作文件\scs-src-<commit>.zip`。
2. 上传代码包（SSH 到位后）：
   ```powershell
   scp _工作文件\scs-src-<commit>.zip root@<服务器IP>:/tmp/scs-src.zip
   scp -r deploy root@<服务器IP>:/tmp/scs-deploy
   ```
3. 登录服务器执行首次部署：
   ```bash
   ssh root@<服务器IP>
   DOMAIN=你的域名 EMAIL=你的邮箱 bash /tmp/scs-deploy/install_linux.sh /tmp/scs-src.zip
   ```
   脚本会安装依赖/Caddy/certbot/Godot 4.7.2，写 `/opt/scs/config/lobby.json`、systemd
   `scs-lobby.service`、部署续期钩子，并运行一次自检。
4. 自检：
   ```bash
   /opt/scs/bin/scs-verify 你的域名
   journalctl -u scs-lobby -n 50 --no-pager
   ```
   应看到 `LOBBY_READY {"port":443,"listenPort":7788}`；`/opt/scs/data/lobby_info.json`
   发给玩家导入。
5. 在游戏内建测试房，双方入席并打完一个回合，确认 `域名:7800` 裁判端口可连。

## 运维

- 停服备份：`systemctl stop scs-lobby`，确认 `pgrep -af server/match_main.gd` 为空，
  再运行 `/opt/scs/bin/scs-backup`（保留最近 14 份，默认在 `/var/backups/scs`）。
- 续期：certbot 续期钩子会同步 `/etc/scs/certs/fullchain.pem`、reload Caddy 并重启
  `scs-lobby`，让 `lobby_info.json` 内嵌的新证书生效。
- 升级：先停新局、等活动局收尾，重新打包上传，按 `install_linux.sh` 解包并重启大厅。
  内容包摘要变化会让在途旧局 `PACK_MISMATCH`，需保留旧构建或先封存。
- 裁判端口段：首版仍是 `7800-7899` 直连；若要求玩家只连 443，需要另做 443 多局路由
  （手册第 7 节未完成项）。