# SCS 联机公网部署记录（首版）

> 部署日期：2026-12-16 晚—2026-12-17（UTC+8）。本记录只描述这台实际服务器的状态；正式域名到位后按同一套脚本替换并重签证书。

## 1. 现网信息

| 项 | 值 |
|---|---|
| 服务器 | `root@216.144.231.134`，SSH 端口 `18820`，hostname `ca`，Ubuntu 24.04.5 LTS，2 GB 内存，19 GB 根盘 |
| 公网入口 | `216-144-231-134.sslip.io`（临时域名，A 记录指向服务器；正式域名待替换） |
| 证书 | Let's Encrypt，`/etc/letsencrypt/live/216-144-231-134.sslip.io/`，同步到 `/etc/scs/certs/`；占位邮箱 `admin@216-144-231-134.sslip.io` |
| 部署版本 | `main` @ `790ba40` 及自检脚本修正（含 Linux 裁判存活检测、部署导入修复与部署脚本复查修复） |
| 运行服务 | `scs-lobby.service`（Godot 4.7.2 headless，`127.0.0.1:7788`）、`caddy`（`0.0.0.0:80/443`） |
| 应用目录 | `/opt/scs/game`、`/opt/scs/bin/godot`、`/opt/scs/config/lobby.json`、`/opt/scs/data/saves` |
| 玩家信息 | `/opt/scs/data/lobby_info.json`；本机副本 `_工作文件/公网大厅_lobby_info_216-144-231-134.sslip.io.json` |
| 防火墙 | ufw：`18820/tcp`（SSH）、`80/tcp`、`443/tcp`、`7800:7899/tcp`（裁判） |

说明：`/opt/scs/data/lobby_info.json` 含大厅端口 `443`、`commonName=216-144-231-134.sslip.io` 与证书 PEM，**不包含主机名**；玩家在“服务器大厅”页还要手动填地址 `216-144-231-134.sslip.io`。

## 2. 部署时修复的三个问题

1. **ufw 未放行 80/443**：certbot standalone 校验超时；放行 `80/tcp`、`443/tcp`、`7800:7899/tcp` 后重跑部署成功。
2. **发布包缺 `.godot` 类缓存**：`git archive` 不含导入缓存，直接启动会报 `WorkRegistry not declared`、无法载入 `server/lobby_main.gd`；`install_linux.sh` 已加入 `godot --headless --path /opt/scs/game --import` 并校验 `global_script_class_cache.cfg`。
3. **Linux 裁判误判大厅退出**：Godot `OS.is_process_running()` 在 Unix 上只对子进程可靠，裁判检查父进程大厅失败后退出并产生僵尸；新增 `scripts/net/process_alive.gd`（Linux 走 `/proc/<pid>` 目录存在判断），大厅与裁判共用，修复后裁判可稳定驻留。

## 3. 现网自检结果（12/17）

- `/opt/scs/bin/scs-verify 216-144-231-134.sslip.io`：全部 `OK`（`scs-lobby` 运行中、后端 `127.0.0.1:7788` 监听、`lobby_info.json` 字段正确、WSS 入口握手 `101`）。
- 公网 WSS 完整流程（服务器本机脚本）：`hello → create → join → ready → start` 成功，返回 `matchId=m_1797442767_3`、裁判端口 `7800`、席位 `{a:axis,b:allied}`；等待 5 秒后裁判仍在监听，无僵尸重启循环。
- 测试局与测试脚本已清理：`/opt/scs/data/saves` 只剩空 `lobby_index.json` 与租约文件，无残留裁判进程；清理后大厅重启并再次通过 `scs-verify`。
- 外部多节点 TCP 443 检测（check-host.net 8 个节点，含美/欧/亚）：全部连通，握手耗时约 `0.04–0.27s`。
- 本机（上海）到服务器线路：约 `255ms`，ICMP 有丢包（8 发收 6），短时 TCP 443 握手 `3/5`、7800 `4/5`；服务器网卡 `dropped=0`，外网多节点正常，属于中国到加拿大东部的跨境线路波动。若国内玩家实际对局卡顿，优先考虑更换更近的节点或加一层中转，不一定是服务器故障。

## 4. 玩家接入步骤

1. 游戏内进入“多人游戏 → 服务器大厅”。
2. 把服务器信息文件 `lobby_info.json` 放到本机 `user://lobby_info.json`，点“读取本机大厅”；或直接把文件里的 `certPem` 粘贴到“证书 PEM”，`证书名` 填 `216-144-231-134.sslip.io`，端口填 `443`。
3. “地址”填 `216-144-231-134.sslip.io`，点“连接大厅”。
4. 连接后创建房间/加入公开房或输入六位房号；进入等待室后由房主选择作品、剧本与阵营，双方准备后开局。
5. 裁判连接使用 `216-144-231-134.sslip.io:7800` 起端口段，需保证玩家侧 `7800–7899/tcp` 出站可达。

## 5. 运维速查

```bash
systemctl status scs-lobby caddy
journalctl -u scs-lobby -n 50 --no-pager
/opt/scs/bin/scs-verify 216-144-231-134.sslip.io
systemctl stop scs-lobby       # 停新局/等活动局收尾后：确认无 match_main，再备份
/opt/scs/bin/scs-backup
```

- 更换正式域名：重新跑 `deploy/install_linux.sh`（或改 `lobby.json` 的 `publicCommonName/inviteHost`、Caddyfile 并重签证书），重启后重新分发 `lobby_info.json`。
- 升级代码会改变内容摘要，在途旧局会 `PACK_MISMATCH`；先等活动局收尾并留存旧构建/旧包。

## 6. 部署脚本复查修复（12/17）

- `deploy/install_linux.sh`：ufw 放行提前到 certbot 证书校验之前；不再无条件追加 `OpenSSH`（22）规则；升级前先停旧大厅、备份 `/opt/scs/game.prev`，替换后任一步失败自动回滚并重启原大厅；自检失败不再被 `|| true` 吞掉；Godot 可执行文件匹配排除 `*.sha256`；校验 `MATCH_PORT_END` 范围。
- `deploy/verify_install.sh`：WebSocket 握手返回值不是 `101`（除连接失败外）也判为 `FAIL`，不再只打印 `WARN`；后端监听改为精确检查 `127.0.0.1:7788`，避免公网直绑被误判为正常。
- 现网已删除多余的 ufw `OpenSSH`（22）规则，只保留 `18820/tcp`、`80/tcp`、`443/tcp`、`7800:7899/tcp`；用新版脚本完成一次现网升级，`scs-verify` 全部 `OK`，`/etc/scs/certs` 与 `lobby_info.json` 字段正常，无测试局或裁判残留。